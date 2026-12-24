// audit_ui · the capacity timeline (docs/design/capacity-widget-sketch.html, the widget's chart and "The Dashboard"): what was left over the
// last two days (solid), "now", and what is left over the next days at your pace (dashed), with every reset on it at its time, the line of
// one full compared plan, and what there'd be when every account is full. The compact form (`CapacitySpark`) is the same picture without
// its words, for the top panel.
//
// It draws the points it is given and does no sum of its own beyond the scale (time to across, percent to up). Names on it go through
// `CapacityLabel`: a hidden address is said as "hidden address", never drawn.
import AddressPrivacy
import CLUI
import SwiftUI

/// How a name is said in a sentence, a label or the chart: an address (the app says so: `hides`) as "hidden address" while addresses
/// are hidden, as it is while they are shown. Never the address of a hidden one, not its first letter or its length.
enum CapacityLabel {
    static func name(_ text: String, hides: Bool, blur: Bool) -> String { hides ? AddressText.sentence(address: text, blur: blur) : text }

    /// A name as a chart label draws it: the same words, a long one cut in the middle so a label never runs off the chart's edge
    /// (VoiceOver keeps `name`'s whole words).
    static func drawn(_ text: String, hides: Bool, blur: Bool) -> String { CapacityMenuName.fit(name(text, hides: hides, blur: blur)) }

    /// A sentence made of runs, as VoiceOver and the chart's labels say it.
    static func said(_ runs: [CapacityRun], blur: Bool) -> String {
        runs.map { r in if case .name(let hides) = r.kind { return name(r.text, hides: hides, blur: blur) } else { return r.text } }.joined()
    }
}

/// The scale of a timeline in a box: time across, percent up.
struct CapacityScale {
    var from: TimeInterval
    var to: TimeInterval
    var yMax: Double
    var left: CGFloat
    var right: CGFloat
    var top: CGFloat
    var base: CGFloat

    init(_ chart: CapacityChart, left: CGFloat, right: CGFloat, top: CGFloat, base: CGFloat) {
        from = chart.from.timeIntervalSinceReferenceDate
        to = max(chart.to.timeIntervalSinceReferenceDate, from + 1)
        let peak = (chart.ceiling + chart.future + chart.past).map(\.value).max() ?? 0
        yMax = max(peak, 100) * 1.06
        self.left = left; self.right = right; self.top = top; self.base = base
    }
    func x(_ d: Date) -> CGFloat {
        let f = min(max((d.timeIntervalSinceReferenceDate - from) / (to - from), 0), 1)
        return left + (right - left) * CGFloat(f)
    }
    func y(_ v: Double) -> CGFloat { base - CGFloat(min(max(v, 0), yMax) / yMax) * (base - top) }
    func path(_ pts: [CapacityPoint]) -> Path {
        var p = Path()
        for (i, q) in pts.enumerated() { let c = CGPoint(x: x(q.at), y: y(q.value)); if i == 0 { p.move(to: c) } else { p.addLine(to: c) } }
        return p
    }
    /// The line's value at a moment, as the points draw it (the last of several at that moment: after a jump).
    func value(_ pts: [CapacityPoint], at d: Date) -> Double? {
        guard let first = pts.first, let last = pts.last, d >= first.at, d <= last.at else { return nil }
        var v = first.value
        for (a, b) in zip(pts, pts.dropFirst()) {
            if d == a.at { v = a.value }
            if d > a.at, d < b.at { return a.value + (b.value - a.value) * d.timeIntervalSince(a.at) / b.at.timeIntervalSince(a.at) }
            if d == b.at { v = b.value }
        }
        return v
    }
}

/// The colours the timeline is drawn in: the plain ink and its soft one, the green of a reset that brings capacity back, the caution
/// colour of a plan's end and the blue of the 100% line. The Dashboard takes them from its face (`FaceTheme.capacityInk`); the Capacity
/// widget, which has no face, from its plate.
public struct CapacityInk: Equatable, Sendable {
    public var text: Color
    public var soft: Color
    public var back: Color
    public var caution: Color
    public var unit: Color
    public init(text: Color, soft: Color, back: Color, caution: Color, unit: Color) {
        self.text = text; self.soft = soft; self.back = back; self.caution = caution; self.unit = unit
    }
    func tick(_ k: CapacityTick.Kind) -> Color { k == .back ? back : k == .end ? caution : soft }
}

extension FaceTheme {
    /// The colour of the 100% line.
    var capacityUnit: Color { light ? .hex(0x0a6aa1) : .hex(0x38bdf8) }
    func capacityTick(_ k: CapacityTick.Kind) -> Color { k == .back ? levelGreen : k == .end ? caution : muted }
    var capacityInk: CapacityInk { CapacityInk(text: text, soft: muted, back: levelGreen, caution: caution, unit: capacityUnit) }
}

struct CapacityChartView: View {
    let chart: CapacityChart
    let blur: Bool
    var height: CGFloat = 176
    /// The colours of its own (the widget's plate); nil: the face's.
    var ink: CapacityInk? = nil
    /// `height` is the least it takes, and it takes the height it is given beyond that, up to `growthLimit` times it (the wide card's left
    /// column, which grows towards the right column's height; a tall list leaves the rest empty under the notes); false: exactly `height`.
    var grows = false
    static let growthLimit: CGFloat = 1.6
    @Environment(\.face) private var face

    init(chart: CapacityChart, blur: Bool, height: CGFloat = 176, ink: CapacityInk? = nil, grows: Bool = false) {
        self.chart = chart; self.blur = blur; self.height = height; self.ink = ink; self.grows = grows
    }

    /// What the axis takes under the plot: its day names; and, when a payment is on the chart, the "Renews" row below them.
    nonisolated static let axisOnly: CGFloat = 20
    nonisolated static let axisAndRenewals: CGFloat = 32

    /// The height to ask for so that the picture is `plot` tall (the "Renews" row takes room only when a payment is on the chart).
    static func height(plot: CGFloat, for chart: CapacityChart) -> CGFloat { plot + (!chart.hasPayRow ? axisAndRenewals - axisOnly : 0) }

    var body: some View {
        let colours = ink ?? face.capacityInk
        let least = height - (!chart.hasPayRow ? Self.axisAndRenewals - Self.axisOnly : 0)
        Canvas { ctx, size in Self.draw(&ctx, size: size, chart: chart, blur: blur, colours: colours) }
            .frame(minHeight: least, maxHeight: grows ? least * Self.growthLimit : least)
            .accessibilityElement()
            .accessibilityLabel(chart.summary)
    }

    nonisolated static func draw(_ ctx: inout GraphicsContext, size: CGSize, chart: CapacityChart, blur: Bool, colours: CapacityInk) {
        let w = size.width, h = size.height
        // (no payment on it: the "Renews" row under the axis takes no room)
        let sc = CapacityScale(chart, left: 0, right: w, top: 30, base: h - (!chart.hasPayRow ? Self.axisOnly : Self.axisAndRenewals))
        let ink = colours.text, soft = colours.soft
        let measureCtx = ctx
        func text(_ s: String, _ at: CGPoint, color: Color, weight: Font.Weight = .regular, anchor: UnitPoint = .center) {
            ctx.draw(Text(verbatim: s).font(.system(size: 10, weight: weight)).foregroundColor(color), at: at, anchor: anchor)
        }
        func width(_ s: String, weight: Font.Weight = .regular) -> CGFloat {
            measureCtx.resolve(Text(verbatim: s).font(.system(size: 10, weight: weight))).measure(in: CGSize(width: 1000, height: 40)).width
        }
        let nowX = sc.x(chart.now)

        // the resets, a line at their time (a full account's greyed and dotted) and the words over them where they fit
        // (a full account's dotted line is drawn after the labels, with gaps where one is: it is faint, but it still struck through a word)
        for t in chart.ticks where t.kind != .full {
            let x = sc.x(t.at)
            var line = Path(); line.move(to: CGPoint(x: x, y: sc.top)); line.addLine(to: CGPoint(x: x, y: sc.base))
            ctx.stroke(line, with: .color(colours.tick(t.kind).opacity(0.7)), style: StrokeStyle(lineWidth: 1))
        }
        var tickBoxes: [CGRect] = []
        let labels = chart.ticks.map { t in CapacityLabel.drawn(t.name, hides: t.nameHides, blur: blur) + " " + t.amount }
        let spots = CapacityTickRows.place(chart.ticks.enumerated().map { i, t in
            (x: sc.x(t.at), width: width(labels[i], weight: t.kind == .full ? .regular : .semibold), full: t.kind == .full)
        }, width: w)
        for (i, t) in chart.ticks.enumerated() {
            guard let s = spots[i] else { continue }
            let wd = width(labels[i], weight: t.kind == .full ? .regular : .semibold)
            text(labels[i], CGPoint(x: s.left + wd / 2, y: 10 + CGFloat(s.row) * 12), color: t.kind == .full ? soft : colours.tick(t.kind),
                 weight: t.kind == .full ? .regular : .semibold)
            tickBoxes.append(CGRect(x: s.left, y: 10 + CGFloat(s.row) * 12 - 6, width: wd, height: 12))
        }

        // what there'd be when every account is full
        ctx.stroke(sc.path(chart.ceiling), with: .color(ink.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        // one full compared plan, and two when the scale reaches them
        let unit = colours.unit
        var one = Path(); one.move(to: CGPoint(x: 0, y: sc.y(100))); one.addLine(to: CGPoint(x: w, y: sc.y(100)))
        ctx.stroke(one, with: .color(unit.opacity(0.45)), lineWidth: 1)
        let ceilingTop = chart.ceiling.map(\.value).max() ?? 0
        let showTwo = ceilingTop >= 200 && sc.yMax > 205 && abs(sc.y(200) - sc.y(ceilingTop)) > 14
        if showTwo {
            var two = Path(); two.move(to: CGPoint(x: 0, y: sc.y(200))); two.addLine(to: CGPoint(x: w, y: sc.y(200)))
            ctx.stroke(two, with: .color(unit.opacity(0.25)), lineWidth: 1)
        }
        // the labels of those lines: each on the side of its line the path doesn't cross, "100%" alone when the whole words don't fit,
        // and none at all rather than one printed over a line (CapacityLabelFit)
        var avoid = CapacityLabelFit.Obstacles()
        for pts in [chart.past, chart.future, chart.ceiling] where pts.count > 1 {
            for (a, b) in zip(pts, pts.dropFirst()) { avoid.segments.append((CGPoint(x: sc.x(a.at), y: sc.y(a.value)), CGPoint(x: sc.x(b.at), y: sc.y(b.value)))) }
        }
        avoid.verticals = [nowX] + chart.ticks.filter { $0.kind != .full }.map { sc.x($0.at) }
        avoid.boxes = tickBoxes
        func hline(_ v: Double) -> (CGPoint, CGPoint) { (CGPoint(x: 0, y: sc.y(v)), CGPoint(x: w, y: sc.y(v))) }
        func label(_ texts: [String], on v: Double, others: [Double], color: Color) {
            var o = avoid
            // (a stretch of a path lying along the label's own line is the line itself: it is the label's, not an obstacle)
            o.segments = avoid.segments.filter { abs($0.0.y - sc.y(v)) > 0.5 || abs($0.1.y - sc.y(v)) > 0.5 }
            o.segments += others.map(hline)
            guard let spot = CapacityLabelFit.place(texts, lineY: sc.y(v), width: w, top: sc.top, base: sc.base, measure: { width($0) }, avoid: o) else { return }
            avoid.boxes.append(spot.rect)
            text(spot.text, CGPoint(x: spot.trailing ? spot.rect.maxX : spot.rect.minX, y: spot.rect.midY), color: color, anchor: spot.trailing ? .trailing : .leading)
        }
        label([chart.unitLabel, chart.unitLabel.components(separatedBy: " · ")[0]], on: 100, others: showTwo ? [200] : [], color: unit)
        if showTwo { label(["200%"], on: 200, others: [100], color: unit.opacity(0.8)) }
        // (one account: the ceiling is the one-plan line itself, and its label would print over the unit's)
        if ceilingTop > 0, abs(sc.y(ceilingTop) - sc.y(100)) > 14 {
            label([chart.ceilingLabel, chart.ceilingLabel.components(separatedBy: " ")[0]], on: ceilingTop, others: [100] + (showTwo ? [200] : []), color: soft)
        }
        // the dotted lines of the full accounts, broken where a label is
        for t in chart.ticks where t.kind == .full {
            let x = sc.x(t.at)
            var y = sc.top
            let gaps = avoid.boxes.filter { x >= $0.minX - 2 && x <= $0.maxX + 2 && $0.maxY > sc.top && $0.minY < sc.base }.sorted { $0.minY < $1.minY }
            var line = Path()
            for g in gaps {
                if g.minY - 1 > y { line.move(to: CGPoint(x: x, y: y)); line.addLine(to: CGPoint(x: x, y: g.minY - 1)) }
                y = max(y, g.maxY + 1)
            }
            if sc.base > y { line.move(to: CGPoint(x: x, y: y)); line.addLine(to: CGPoint(x: x, y: sc.base)) }
            ctx.stroke(line, with: .color(colours.tick(.full).opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
        }

        // what was (solid) and what is expected at your pace (dashed)
        func fill(_ pts: [CapacityPoint], _ a: Double) {
            guard let f = pts.first, let l = pts.last else { return }
            var p = sc.path(pts)
            p.addLine(to: CGPoint(x: sc.x(l.at), y: sc.base)); p.addLine(to: CGPoint(x: sc.x(f.at), y: sc.base)); p.closeSubpath()
            ctx.fill(p, with: .color(ink.opacity(a)))
        }
        fill(chart.past, 0.10); fill(chart.future, 0.05)
        if chart.past.count > 1 { ctx.stroke(sc.path(chart.past), with: .color(ink), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)) }
        if chart.future.count > 1 { ctx.stroke(sc.path(chart.future), with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [4, 3])) }

        // now
        var nowLine = Path(); nowLine.move(to: CGPoint(x: nowX, y: sc.top)); nowLine.addLine(to: CGPoint(x: nowX, y: sc.base))
        ctx.stroke(nowLine, with: .color(ink), lineWidth: 1)
        if let v = chart.future.first?.value ?? chart.past.last?.value {
            ctx.fill(Path(ellipseIn: CGRect(x: nowX - 3, y: sc.y(v) - 3, width: 6, height: 6)), with: .color(ink))
        }
        // where a reset or an end lands on the line
        for t in chart.ticks where t.kind != .full {
            guard let v = sc.value(chart.future, at: t.at) else { continue }
            ctx.fill(Path(ellipseIn: CGRect(x: sc.x(t.at) - 2.6, y: sc.y(v) - 2.6, width: 5.2, height: 5.2)), with: .color(colours.tick(t.kind)))
        }

        // the axis: days (their midnights), now, and the payments
        var axis = Path(); axis.move(to: CGPoint(x: 0, y: sc.base)); axis.addLine(to: CGPoint(x: w, y: sc.base))
        ctx.stroke(axis, with: .color(ink.opacity(0.18)), lineWidth: 1)
        var dayEnd: CGFloat = -1000
        // ("now" is drawn bold and in the box it needs: a day's name keeps clear of that box, not of a fixed distance from the line)
        let nowWidth = width("now", weight: .bold)
        let nowAt = min(max(nowX, nowWidth / 2), w - nowWidth / 2)
        for d in chart.days {
            let wd = width(d.text), x = sc.x(d.at)
            guard abs(x - nowAt) > (wd + nowWidth) / 2 + 6, x - wd / 2 >= dayEnd + 6, x + wd / 2 <= w else { continue }
            text(d.text, CGPoint(x: x, y: sc.base + 11), color: soft)
            dayEnd = x + wd / 2
        }
        text("now", CGPoint(x: nowAt, y: sc.base + 11), color: ink, weight: .bold)
        // the payments: a tick on the axis at each one inside the window and its label under it ("Work $200"; labels that would touch say
        // both, CapacityPaymentRow); with none inside, a pointer to the next one at the right edge ("Work renews 23 Dec · $200 ›")
        let payY = sc.base + 25
        if !chart.renewals.isEmpty {
            text("Renews", CGPoint(x: 0, y: payY), color: soft, anchor: .leading)
            let items = chart.renewals.map { r in
                CapacityPaymentRow.Item(x: sc.x(r.at), name: r.name.map { CapacityLabel.drawn($0, hides: r.nameHides, blur: blur) }, amount: r.cost)
            }
            for it in items {
                var tick = Path(); tick.move(to: CGPoint(x: it.x, y: sc.base - 1)); tick.addLine(to: CGPoint(x: it.x, y: sc.base + 3))      // (the day names' tops are at base + 6: 3 pt stay clear)
                ctx.stroke(tick, with: .color(ink.opacity(0.85)), lineWidth: 1.5)
            }
            for l in CapacityPaymentRow.place(items, reserved: width("Renews") + 10, width: w, measure: { width($0) }) {
                text(l.text, CGPoint(x: l.left + l.width / 2, y: payY), color: ink.opacity(0.85))
            }
        } else if let next = chart.nextPay {
            let names = next.payments.compactMap { p in p.name.map { CapacityLabel.drawn($0, hides: p.nameHides, blur: blur) } }
            text(CapacityPaymentRow.pointer(next, names: names, width: w, measure: { width($0) }), CGPoint(x: w, y: payY), color: soft, anchor: .trailing)
        }
    }
}

/// The timeline without its words, for the top panel: one full compared plan, the days ahead at your pace, now and the resets.
struct CapacitySpark: View {
    let chart: CapacityChart
    @Environment(\.face) private var face

    init(chart: CapacityChart) { self.chart = chart }

    var body: some View {
        let face = self.face, chart = self.chart
        Canvas { ctx, size in
            let sc = CapacityScale(chart, left: 0, right: size.width, top: 2, base: size.height - 2)
            var one = Path(); one.move(to: CGPoint(x: 0, y: sc.y(100))); one.addLine(to: CGPoint(x: size.width, y: sc.y(100)))
            ctx.stroke(one, with: .color(face.capacityUnit.opacity(0.55)), lineWidth: 1)
            for t in chart.ticks where t.kind != .full {
                var l = Path(); l.move(to: CGPoint(x: sc.x(t.at), y: 1)); l.addLine(to: CGPoint(x: sc.x(t.at), y: size.height - 1))
                ctx.stroke(l, with: .color(face.capacityTick(t.kind).opacity(0.7)), lineWidth: 1)
            }
            if chart.past.count > 1 { ctx.stroke(sc.path(chart.past), with: .color(face.text), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round)) }
            if chart.future.count > 1 { ctx.stroke(sc.path(chart.future), with: .color(face.text), style: StrokeStyle(lineWidth: 1.3, lineJoin: .round, dash: [3, 2])) }
            var now = Path(); now.move(to: CGPoint(x: sc.x(chart.now), y: 1)); now.addLine(to: CGPoint(x: sc.x(chart.now), y: size.height - 1))
            ctx.stroke(now, with: .color(face.text), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// The two rows of words over the chart, for the resets and ends: a reset that brings capacity back and a plan's end are placed first
/// (oldest first), and a full account's grey one only where one of them has left room, so a grey label never pushes out a green one.
/// Pure: checked as numbers (Checks/audit_ui).
enum CapacityTickRows {
    struct Spot: Equatable { var row: Int; var left: CGFloat }
    /// Per item (its centre `x`, its text's `width`, whether it is a full account's): its row and left edge, or nil when no row has room
    /// (a label is dropped, never printed over another). `w`: the chart's width; `gap`: the room kept between two labels on a row.
    static func place(_ items: [(x: CGFloat, width: CGFloat, full: Bool)], width w: CGFloat, gap: CGFloat = 8) -> [Spot?] {
        var taken: [[ClosedRange<CGFloat>]] = [[], []]
        var out = [Spot?](repeating: nil, count: items.count)
        let order = items.indices.sorted { a, b in
            items[a].full != items[b].full ? !items[a].full : items[a].x < items[b].x
        }
        for i in order {
            let it = items[i]
            let left = min(max(it.x - it.width / 2, 0), max(w - it.width, 0))
            let box = (left - gap / 2)...(left + it.width + gap / 2)
            for r in (it.full ? [1, 0] : [0, 1]) where !taken[r].contains(where: { $0.overlaps(box) }) {
                taken[r].append(box)
                out[i] = Spot(row: r, left: left)
                break
            }
        }
        return out
    }
}

/// Where a label on the chart's edge sits so that no line runs through it. A label belongs to a horizontal line (the 100% line, the 200% one,
/// the ceiling): by default it is over its line at the left. When the path, another line, the "now" line or a reset's line crosses its box it
/// goes to the other side of its line, then to the right edge; short of room the shorter words are tried; and with no free place the label is
/// dropped, never printed over a line. Pure: the geometry is checked as numbers (Checks/audit_ui), not by eye.
enum CapacityLabelFit {
    /// What a label must stay clear of: line segments (the path, other horizontal lines), vertical lines (now, resets) and other labels.
    struct Obstacles {
        var segments: [(CGPoint, CGPoint)] = []
        var verticals: [CGFloat] = []
        var boxes: [CGRect] = []
    }
    struct Spot: Equatable {
        var text: String
        var rect: CGRect
        /// The label is against the right edge (its text ends there), not the left.
        var trailing: Bool
    }
    static let height: CGFloat = 12
    /// How far from its line a label's centre is.
    static let lift: CGFloat = 7

    /// The first free place for the first of `texts` that has one: each text over its line at the left, under it, then (for every text but
    /// the first, which is the long form) at the right edge, over and under. `top`…`base` is the plot's height; nothing is placed outside it.
    static func place(_ texts: [String], lineY: CGFloat, width w: CGFloat, top: CGFloat, base: CGFloat, measure: (String) -> CGFloat,
                      avoid: Obstacles) -> Spot? {
        for (n, text) in texts.enumerated() {
            let tw = measure(text)
            let sides: [Bool] = n == 0 && texts.count > 1 ? [false] : [false, true]
            for trailing in sides {
                for above in [true, false] {
                    let cy = lineY + (above ? -lift : lift)
                    let rect = CGRect(x: trailing ? w - 2 - tw : 2, y: cy - height / 2, width: tw, height: height)
                    guard rect.minX >= 0, rect.maxX <= w, rect.minY >= 0, rect.maxY <= base else { continue }
                    if !hits(rect, avoid) { return Spot(text: text, rect: rect, trailing: trailing) }
                }
            }
        }
        return nil
    }

    /// Whether a line or another label touches the box (one point's margin all round).
    static func hits(_ rect: CGRect, _ o: Obstacles) -> Bool {
        let box = rect.insetBy(dx: -1, dy: -1)
        if o.boxes.contains(where: { $0.intersects(box) }) { return true }
        if o.verticals.contains(where: { $0 >= box.minX && $0 <= box.maxX }) { return true }
        for (a, b) in o.segments where segment(a, b, meets: box) { return true }
        return false
    }

    /// Whether the segment a→b has a point in the rectangle (clipped to it: Liang–Barsky).
    static func segment(_ a: CGPoint, _ b: CGPoint, meets r: CGRect) -> Bool {
        var t0: CGFloat = 0, t1: CGFloat = 1
        let dx = b.x - a.x, dy = b.y - a.y
        for (p, q) in [(-dx, a.x - r.minX), (dx, r.maxX - a.x), (-dy, a.y - r.minY), (dy, r.maxY - a.y)] {
            if p == 0 { if q < 0 { return false }; continue }
            let t = q / p
            if p < 0 { if t > t1 { return false }; t0 = max(t0, t) } else { if t < t0 { return false }; t1 = min(t1, t) }
        }
        return t0 <= t1
    }
}
