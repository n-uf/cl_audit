// audit_ui · the capacity timeline (docs/design/capacity-widget-sketch.html, the widget's chart and "The Dashboard"): what was left over the
// last two days (solid), "now", and what is left over the next days at your pace (dashed), with every reset on it at its time, the line of
// one full compared plan, and what there'd be when every account is full. The compact form (`CapacitySpark`) is the same picture without
// its words, for the top panel.
//
// It draws the points it is given and does no sum of its own beyond the scale (time to across, percent to up). Names on it go through
// `CapacityLabel`: a hidden address is said as "hidden address", never drawn.
import AddressPrivacy
import cl_ui
import SwiftUI

/// How a name is said in a sentence, a label or the chart: an address (the app says so: `hides`) as "hidden address" while addresses
/// are hidden, as it is while they are shown. Never the address of a hidden one, not its first letter or its length.
enum CapacityLabel {
    static func name(_ text: String, hides: Bool, blur: Bool) -> String { hides ? AddressText.sentence(address: text, blur: blur) : text }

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

extension FaceTheme {
    /// The colour of the 100% line.
    var capacityUnit: Color { light ? .hex(0x0a6aa1) : .hex(0x38bdf8) }
    func capacityTick(_ k: CapacityTick.Kind) -> Color { k == .back ? levelGreen : k == .end ? caution : muted }
}

public struct CapacityChartView: View {
    let chart: CapacityChart
    let blur: Bool
    var height: CGFloat = 176
    @Environment(\.face) private var face

    public init(chart: CapacityChart, blur: Bool, height: CGFloat = 176) { self.chart = chart; self.blur = blur; self.height = height }

    public var body: some View {
        let face = self.face
        Canvas { ctx, size in Self.draw(&ctx, size: size, chart: chart, blur: blur, face: face) }
            .frame(height: height)
            .accessibilityElement()
            .accessibilityLabel(chart.summary)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, chart: CapacityChart, blur: Bool, face: FaceTheme) {
        let w = size.width, h = size.height
        let sc = CapacityScale(chart, left: 0, right: w, top: 30, base: h - 32)
        let ink = face.text, soft = face.muted
        func text(_ s: String, _ at: CGPoint, color: Color, weight: Font.Weight = .regular, anchor: UnitPoint = .center) {
            ctx.draw(Text(verbatim: s).font(.system(size: 10, weight: weight)).foregroundColor(color), at: at, anchor: anchor)
        }
        func width(_ s: String, weight: Font.Weight = .regular) -> CGFloat {
            ctx.resolve(Text(verbatim: s).font(.system(size: 10, weight: weight))).measure(in: CGSize(width: 1000, height: 40)).width
        }
        let nowX = sc.x(chart.now)

        // the resets, a line at their time (a full account's greyed and dotted) and the words over them where they fit
        for t in chart.ticks {
            let x = sc.x(t.at)
            var line = Path(); line.move(to: CGPoint(x: x, y: sc.top)); line.addLine(to: CGPoint(x: x, y: sc.base))
            ctx.stroke(line, with: .color(face.capacityTick(t.kind).opacity(t.kind == .full ? 0.5 : 0.7)),
                       style: StrokeStyle(lineWidth: 1, dash: t.kind == .full ? [2, 3] : []))
        }
        var rowEnd: [CGFloat] = [-1000, -1000]
        for t in chart.ticks.sorted(by: { $0.at < $1.at }) {
            let label = CapacityLabel.name(t.name, hides: t.nameHides, blur: blur) + " " + t.amount
            let wd = width(label, weight: t.kind == .full ? .regular : .semibold)
            let x = min(max(sc.x(t.at) - wd / 2, 0), w - wd)
            for r in (t.kind == .full ? [1, 0] : [0, 1]) where x >= rowEnd[r] + 8 {
                text(label, CGPoint(x: x + wd / 2, y: 10 + CGFloat(r) * 12), color: t.kind == .full ? soft : face.capacityTick(t.kind),
                     weight: t.kind == .full ? .regular : .semibold)
                rowEnd[r] = x + wd
                break
            }
        }

        // what there'd be when every account is full
        ctx.stroke(sc.path(chart.ceiling), with: .color(ink.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        // one full compared plan, and two when the scale reaches them
        let unit = face.capacityUnit
        var one = Path(); one.move(to: CGPoint(x: 0, y: sc.y(100))); one.addLine(to: CGPoint(x: w, y: sc.y(100)))
        ctx.stroke(one, with: .color(unit.opacity(0.45)), lineWidth: 1)
        text(chart.unitLabel, CGPoint(x: 2, y: sc.y(100) - 7), color: unit, anchor: .leading)
        let ceilingTop = chart.ceiling.map(\.value).max() ?? 0
        if ceilingTop >= 200, sc.yMax > 205, abs(sc.y(200) - sc.y(ceilingTop)) > 14 {
            var two = Path(); two.move(to: CGPoint(x: 0, y: sc.y(200))); two.addLine(to: CGPoint(x: w, y: sc.y(200)))
            ctx.stroke(two, with: .color(unit.opacity(0.25)), lineWidth: 1)
            text("200%", CGPoint(x: 2, y: sc.y(200) - 7), color: unit.opacity(0.8), anchor: .leading)
        }
        // (one account: the ceiling is the one-plan line itself, and its label would print over the unit's)
        if ceilingTop > 0, abs(sc.y(ceilingTop) - sc.y(100)) > 14 { text(chart.ceilingLabel, CGPoint(x: 2, y: sc.y(ceilingTop) - 7), color: soft, anchor: .leading) }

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
            ctx.fill(Path(ellipseIn: CGRect(x: sc.x(t.at) - 2.6, y: sc.y(v) - 2.6, width: 5.2, height: 5.2)), with: .color(face.capacityTick(t.kind)))
        }

        // the axis: days (their midnights), now, and the payments
        var axis = Path(); axis.move(to: CGPoint(x: 0, y: sc.base)); axis.addLine(to: CGPoint(x: w, y: sc.base))
        ctx.stroke(axis, with: .color(ink.opacity(0.18)), lineWidth: 1)
        var dayEnd: CGFloat = -1000
        for d in chart.days {
            let wd = width(d.text), x = sc.x(d.at)
            guard abs(x - nowX) > 22, x - wd / 2 >= dayEnd + 6, x + wd / 2 <= w else { continue }
            text(d.text, CGPoint(x: x, y: sc.base + 11), color: soft)
            dayEnd = x + wd / 2
        }
        text("now", CGPoint(x: min(max(nowX, 12), w - 12), y: sc.base + 11), color: ink, weight: .bold)
        if !chart.renewals.isEmpty {
            text("Renews", CGPoint(x: 0, y: sc.base + 25), color: soft, anchor: .leading)
            var end = width("Renews") + 10
            for r in chart.renewals {
                let label = r.text + (r.name.map { " " + CapacityLabel.name($0, hides: r.nameHides, blur: blur) } ?? "")
                let wd = width(label), x = sc.x(r.at)
                var tick = Path(); tick.move(to: CGPoint(x: x, y: sc.base)); tick.addLine(to: CGPoint(x: x, y: sc.base + 4))
                ctx.stroke(tick, with: .color(ink.opacity(0.5)), lineWidth: 1)
                let left = min(max(x - wd / 2, 0), w - wd)
                guard left >= end else { continue }
                text(label, CGPoint(x: left + wd / 2, y: sc.base + 25), color: soft)
                end = left + wd + 8
            }
        }
    }
}

/// The timeline without its words, for the top panel: one full compared plan, the days ahead at your pace, now and the resets.
public struct CapacitySpark: View {
    let chart: CapacityChart
    @Environment(\.face) private var face

    public init(chart: CapacityChart) { self.chart = chart }

    public var body: some View {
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
