// Credits: usage credits, which carry a profile on past its plan limits. Read from Anthropic's usage reply ("spend",
// or the older "extra_usage"). On the card and the Dock panel a third row in the card's own look while credits are on
// (docs/design/credits-bar-sketch.html, round 5): what was spent this month, amber from the first cent; while they're being
// spent (a plan limit full: Claude spends credits only then) its lamp and its next segment breathe; used up, all red. The
// agent alerts once when a profile starts spending them, and once when they run out (ProfileCore's Credits.inUse, its own
// rule).

import AppKit
import ProfileCore
import SwiftUI

// (Credits, the data and its rules, is ProfileCore's: Core/Limits.swift. cl_audit's words for it are here.)

extension Credits {
    /// "$4.20 spent", "$4.20 of $50.00 spent".
    var spentWords: String? {
        guard let used else { return nil }
        return cap.map { "\(money(used)) of \(money($0)) spent" } ?? "\(money(used)) spent"
    }

    /// "Using usage credits · $4.20 spent" (the menu bar menu's line).
    var line: String { "Using usage credits" + (spentWords.map { " · \($0)" } ?? "") }

    /// The menu bar menu's Credits bar (the card and the Dock panel have the Credits row, `row`): shown while credits are
    /// on (or have run out), never while they're off. With a cap and the amount spent, "$6.40 of $10" and the bar filled to
    /// the share spent, amber from 80% of the cap, crimson once it is reached (or passed) or the credits ran out; a cap
    /// without the amount spent, "Cap $10" and no bar; no cap, "$6.40 this month" and no bar; no amount or no known
    /// currency, "On". Never a number made up: an amount below zero or not finite counts as absent, and with no currency
    /// code no amount is said (no "$" guessed). Amounts are rounded to the currency's own minor digits first, so the words,
    /// the bar and its colour agree ($9.996 is "$10 of $10", full). The reply names no period end, so the period is "this month".
    var bar: CreditsBar? {
        guard enabled || out else { return nil }
        let level: CreditsBar.Level = out ? .crimson : .green
        let bare = CreditsBar(value: out ? "Out of credits" : "On", percent: nil, level: level, period: nil)
        guard let f = CreditsBar.formatter(currency) else { return bare }
        func valid(_ v: Double?) -> Double? {
            guard let v, v.isFinite, v >= 0 else { return nil }
            let k = pow(10, Double(f.digits))
            return (v * k).rounded() / k
        }
        let used = valid(used), cap = valid(cap)
        func say(_ v: Double) -> String { CreditsBar.say(v, f) }
        switch (used, cap) {
        case let (u?, c?) where c > 0:
            let p = u / c * 100
            let lv: CreditsBar.Level = out || p >= 100 ? .crimson : p >= 80 ? .amber : .green
            return CreditsBar(value: "\(say(u)) of \(say(c))", percent: min(p, 100), level: lv, period: CreditsBar.period)
        case let (_, c?):
            // a cap without the amount spent, or a cap of nothing: the cap alone, no bar
            return CreditsBar(value: "Cap \(say(c))", percent: nil, level: c == 0 ? .crimson : level, period: nil)
        case let (u?, nil):
            return CreditsBar(value: "\(say(u)) \(CreditsBar.period)", percent: nil, level: level, period: nil)
        case (nil, nil):
            return bare
        }
    }

    /// The Credits row: shown while credits are on (or have run out), never while they're off. `limitFull`: a plan limit is
    /// full now (the 5-hour, the week or a model's own week), the only time Claude spends credits (Claude Help Center), so
    /// the only time they're "spending". With a cap and the amount spent, "of $164" and "$20.60" and the bar filled to the
    /// share spent; a cap without the amount, "of $164" and "–", no bar; no cap, the amount alone, no bar; no amount and no
    /// known currency, "On". Never a number made up: an amount below zero or not finite counts as absent, and with no
    /// currency code no amount is said (no "$" guessed). Amounts are rounded to the currency's own minor digits first, so the
    /// words, the bar and its colour agree ($9.996 of $10 is used up). The reply names no period end: "this month".
    func row(limitFull: Bool) -> CreditsRow? {
        guard enabled || out else { return nil }
        let f = CreditsBar.formatter(currency)
        func valid(_ v: Double?) -> Double? {
            guard let f, let v, v.isFinite, v >= 0 else { return nil }
            let k = pow(10, Double(f.digits))
            return (v * k).rounded() / k
        }
        let used = valid(used), cap = valid(cap)
        func say(_ v: Double) -> String { f.map { CreditsBar.say(v, $0) } ?? "" }
        let percent: Double? = { guard let u = used, let c = cap, c > 0 else { return nil }; return min(u / c * 100, 100) }()
        let reached = cap.map { c in c == 0 || (used ?? 0) >= c && used != nil } ?? false
        let amount = used.map(say) ?? (cap == nil && !out ? "On" : "–")
        let capWords = cap.map { "of " + say($0) }
        func make(_ s: CreditsRow.State, _ words: String, _ tone: CreditsRow.Tone) -> CreditsRow {
            CreditsRow(state: s, words: words, amount: amount, capWords: capWords, percent: percent, tone: tone)
        }
        if out || reached {
            // used up is all red: the whole bar, also when out of credits under the cap
            var r = make(.usedUp, out && !reached ? "out of credits" : "used up this month", .red)
            if cap != nil { r.percent = 100 }
            return r
        }
        if enabled && limitFull {
            if let p = percent, p >= CreditsRow.nearFrom, let u = used, let c = cap {
                return make(.nearCap, "spending · \(say(c - u)) left", .amber)
            }
            return make(.spending, "spending this month", .amber)
        }
        guard let u = used else { return make(.on, "on this month", .grey) }
        return u > 0 ? make(.spent, "spent this month", .amber) : make(.nothingSpent, "none spent this month", .grey)
    }
}

/// What the Credits row shows (Credits.row): its state, the words under "Credits", the amount on the right with the cap's
/// words before it, the share of the cap (nil: no cap, no bar) and the colour the amount and the lit bar take.
struct CreditsRow: Equatable {
    /// on: credits on, no amount known. nothingSpent: $0 this month. spent: spent earlier, no limit full (the plan pays).
    /// spending: a limit full, credits pay. nearCap: spending at 80% of the cap or more. usedUp: the cap reached, or out.
    enum State: Equatable { case on, nothingSpent, spent, spending, nearCap, usedUp }
    enum Tone: Equatable { case grey, amber, red }
    static let title = "Credits"
    /// From this share of the cap, while spending, the lit segments past it are red and the next one breathes red.
    static let nearFrom: Double = 80
    var state: State
    var words: String
    var amount: String
    var capWords: String?
    var percent: Double?
    var tone: Tone

    /// A row for a slot's height only (CardSlots): never shown.
    static let slotSample = CreditsRow(state: .spent, words: "spent this month", amount: "$0", capWords: "of $0", percent: 0, tone: .amber)

    /// Credits pay now: the lamp and the next segment breathe (only Credits ever does).
    var spending: Bool { state == .spending || state == .nearCap }
    /// What stands before "Credits", always its state: parked (a blue "P": the plan pays now, credits on and no limit full,
    /// $0 spent too), spending (an amber lamp, breathing) or used up (a red lamp, steady).
    enum Mark: Equatable { case parked, spending, usedUp }
    var mark: Mark { spending ? .spending : state == .usedUp ? .usedUp : .parked }
    /// The FULL panel's last line while a limit is full: "on credits" (amber) or "credits used up" (red); nil: neither.
    var panelLine: (text: String, tone: Tone)? {
        spending ? ("on credits", .amber) : state == .usedUp ? ("credits used up", .red) : nil
    }

    /// Parked (the plan pays: credits on, no limit full, not used up): the lit part at half strength with no glow, the amount
    /// in a muted amber; full amber, the glow and the breathing segment only while credits pay.
    var dimmed: Bool { mark == .parked }

    /// How much of segment `i` of `count` is filled, 0 to 1: the exact share, never rounded up ($20.60 of $164 is 12.6%,
    /// 1.5 of 12: the first full, the second half).
    static func fill(_ p: Double?, _ i: Int, count: Int = 12) -> Double {
        min(max(min(max(p ?? 0, 0), 100) / 100 * Double(count) - Double(i), 0), 1)
    }
    /// Segment `i`'s colour once lit: all red used up; while spending near the cap, red past 80% of it; amber otherwise.
    func segmentTone(_ i: Int, count: Int = 12) -> Tone {
        if state == .usedUp { return .red }
        if state == .nearCap, Double(i + 1) / Double(count) * 100 > Self.nearFrom { return .red }
        return .amber
    }
    /// The segment that breathes while credits pay: the first one not yet full, where the next spending lands (red near the
    /// cap); nil: none.
    func breathing(count: Int = 12) -> (index: Int, tone: Tone)? {
        guard spending, let p = percent else { return nil }
        let i = Int((min(max(p, 0), 100) / 100 * Double(count)).rounded(.down))
        return i < count ? (i, state == .nearCap ? .red : .amber) : nil
    }

    /// The amount's and the words' colour: the row's tone, the amber muted while parked (#d9a54a on the dark faces).
    func textColor(_ face: FaceTheme, stale: Bool = false) -> Color {
        guard dimmed, tone == .amber, !stale else { return Self.color(tone, face, stale: stale) }
        return Self.parkedAmber(light: face.active && face.light)
    }
    static func parkedAmber(light: Bool) -> Color { light ? .hex(0x9a6b1f) : .hex(0xd9a54a) }
    /// The lit part's strength: half while parked.
    var litOpacity: Double { dimmed ? 0.5 : 1 }

    /// A tone in the panels' colours: on the cl_audit faces their level colours (darker on the light plate), else the
    /// system's; grey for old numbers.
    static func color(_ t: Tone, _ face: FaceTheme, stale: Bool = false) -> Color {
        if stale { return Color(nsColor: Painter.grey) }
        let light = face.active && face.light
        switch t {
        case .grey: return face.active ? face.muted : .secondary
        case .amber: return light ? face.levelAmber : Color(nsColor: Painter.amber)
        case .red: return light ? face.levelCrimson : Color(nsColor: Painter.crimson)
        }
    }
}

/// What the menu bar menu's Credits bar shows (Credits.bar): the value, the share of the cap (nil: no cap, no bar), its
/// level and the period under it (nil: said on the value's own line). Its money formatter is the Credits row's too.
struct CreditsBar: Equatable {
    enum Level: Equatable { case green, amber, crimson }
    static let title = "Credits"
    static let period = "this month"
    var value: String
    var percent: Double?
    var level: Level
    var period: String?

    /// The bar's fill, from the panels' own colours (grey for old numbers, as the other bars).
    func color(stale: Bool) -> NSColor {
        if stale { return Painter.grey }
        switch level {
        case .green: return Painter.green
        case .amber: return Painter.amber
        case .crimson: return Painter.crimson
        }
    }

    /// The value's text colour, as a limit's percent is drawn: the face's level colours (darker on the light plate), grey for
    /// old numbers.
    func textColor(_ face: FaceTheme, stale: Bool) -> Color {
        if stale { return Color(nsColor: Painter.grey) }
        guard face.active && face.light else { return Color(nsColor: color(stale: false)) }
        switch level {
        case .green: return face.levelGreen
        case .amber: return face.levelAmber
        case .crimson: return face.levelCrimson
        }
    }

    /// A currency's two formatters (en_US words, the currency's own sign and minor digits; and the same with none, for a
    /// whole amount), made once per code and never changed after; nil without a three-letter code: no amount is said in an
    /// unknown currency.
    struct Money {
        let full: NumberFormatter, whole: NumberFormatter
        /// The currency's minor digits (2 for USD, 0 for JPY).
        var digits: Int { full.maximumFractionDigits }
    }
    static func formatter(_ code: String?) -> Money? {
        guard let code = code?.uppercased(), code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let m = formatters[code] { return m }
        func make(whole: Bool) -> NumberFormatter {
            let f = NumberFormatter()
            f.numberStyle = .currency; f.locale = Locale(identifier: "en_US"); f.currencyCode = code
            if whole { f.minimumFractionDigits = 0; f.maximumFractionDigits = 0 }
            return f
        }
        let m = Money(full: make(whole: false), whole: make(whole: true))
        formatters[code] = m
        return m
    }
    nonisolated(unsafe) private static var formatters: [String: Money] = [:]
    private static let lock = NSLock()

    /// An amount already rounded to the currency's minor digits: whole without them ("$10", "¥1,000"), else with them.
    static func say(_ v: Double, _ m: Money) -> String {
        (v == v.rounded() ? m.whole : m.full).string(from: v as NSNumber) ?? String(v)
    }
}

/// Fades in and out every 1.6 s while `on`: the Credits row's lamp and next segment while credits pay (only they ever
/// breathe). Still for Reduce motion, while its window isn't visible (hidden, minimised or covered), and in a render
/// (`still`). The Dock icon's panel, which never becomes key, breathes too while it shows.
struct Breathing: ViewModifier {
    let on: Bool
    /// Offscreen renders: drawn still, at the breath's middle.
    nonisolated(unsafe) static var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var low = false

    private var moving: Bool { on && !reduceMotion && visible && !Self.still }

    func body(content: Content) -> some View {
        content
            .background(WindowVisibility(visible: $visible))
            .opacity(!on ? 1 : moving ? (low ? 0.25 : 1) : 0.65)
            .animation(moving ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : .default, value: low)
            .onAppear { low = moving }
            .onChange(of: moving) { low = $0 }
    }
}

/// Whether the window holding this view is visible on screen (NSWindow.occlusionState), kept up to date as it's shown,
/// hidden, minimised or covered.
struct WindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    final class Probe: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let t = token { NotificationCenter.default.removeObserver(t); token = nil }
            guard let w = window else { report(false); return }
            report(w.occlusionState.contains(.visible))
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                guard let self, let w = self.window else { return }
                self.report(w.occlusionState.contains(.visible))
            }
        }
        private func report(_ v: Bool) { DispatchQueue.main.async { [weak self] in self?.onChange(v) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let t = token { NotificationCenter.default.removeObserver(t) } }
    }

    func makeNSView(context: Context) -> Probe { let p = Probe(); p.onChange = { visible = $0 }; return p }
    func updateNSView(_ p: Probe, context: Context) { p.onChange = { visible = $0 } }
}

/// Before "Credits", its state (CreditsRow.mark): parked, a small parking-sign "P" (blue, still); spending, an amber lamp
/// breathing; used up, a red lamp, steady (the panels' LED).
struct CreditsLamp: View {
    let row: CreditsRow
    var stale = false
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    /// The parking sign's fill, letter and edge: #2f5d9a / #cfe3ff with a faint lighter edge on the dark faces and the dark
    /// panels; a deeper blue with a white letter and a faint dark edge on the light ones.
    static func parkedColors(light: Bool) -> (fill: Color, letter: Color, edge: Color) {
        light ? (.hex(0x2a5591), .hex(0xffffff), .black(0.18)) : (.hex(0x2f5d9a), .hex(0xcfe3ff), .white(0.22))
    }
    static let parkedHelp = "Parked: the plan pays now"

    var body: some View {
        switch row.mark {
        case .parked:
            let c = Self.parkedColors(light: face.active ? face.light : scheme == .light)
            RoundedRectangle(cornerRadius: 3).fill(c.fill)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(c.edge, lineWidth: 0.75))
                .overlay(Text("P").font(.system(size: 9.5, weight: .heavy, design: .rounded)).foregroundStyle(c.letter))
                .frame(width: 13, height: 13)
                .opacity(stale ? 0.55 : 1)
                .help(Self.parkedHelp)
        case .spending:
            LED(color: CreditsRow.color(.amber, face, stale: stale), size: 6).modifier(Breathing(on: !stale))
        case .usedUp:
            LED(color: CreditsRow.color(.red, face, stale: stale), size: 6)
        }
    }
}

/// Diagonal hatching over a bar's lit part: old numbers (the old-numbers sketch's hatched bars).
struct Hatch: View {
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x = -size.height
            while x < size.width {
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 4
            }
            ctx.stroke(p, with: .color(color), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

/// The Credits row's bar: twelve segments (Segmented) or one glowing bar (the other looks), filled to the share of the cap
/// in the row's colours (CreditsRow.segmentTone), the next bit breathing while credits pay; old numbers grey and hatched.
/// No pace mark: credits have no reset to pace against.
struct CreditsMeter: View {
    let row: CreditsRow
    var segments = false
    var height: CGFloat = 7
    var stale = false
    var glow = true
    static let count = 12
    @Environment(\.face) private var face

    private func c(_ t: CreditsRow.Tone) -> Color { CreditsRow.color(t, face, stale: stale) }
    private var off: AnyShapeStyle { face.active ? face.meterOff : AnyShapeStyle(Color.primary.opacity(0.12)) }

    var body: some View {
        let next = stale ? nil : row.breathing(count: Self.count)
        let glows = glow && !stale && !row.dimmed
        if segments {
            HStack(spacing: 3) {
                ForEach(0..<Self.count, id: \.self) { i in
                    let tone = row.segmentTone(i, count: Self.count)
                    let f = CreditsRow.fill(row.percent, i, count: Self.count)
                    let shape = RoundedRectangle(cornerRadius: face.active ? 1.5 : 2)
                    ZStack(alignment: .leading) {
                        shape.fill(off)
                        // where the next spending lands, under the part already filled
                        if let n = next, n.index == i {
                            shape.fill(c(n.tone)).shadow(color: c(n.tone).opacity(0.6), radius: 2.5).modifier(Breathing(on: true))
                        }
                        if f > 0 {
                            // the exact share: a partly spent segment fills partly, the rest of it the track
                            GeometryReader { g in
                                Rectangle().fill(c(tone)).opacity(row.litOpacity)
                                    .brightness(face.active && face.light ? -0.08 : 0)
                                    .frame(width: g.size.width * f)
                                    .overlay { if stale { Hatch(color: .black.opacity(0.35)) } }
                            }
                            .clipShape(shape)
                            .shadow(color: glows && !(face.active && face.light) ? c(tone).opacity(0.5) : .clear, radius: 2.5)
                        }
                    }
                }
            }
            .frame(height: height)
        } else {
            let frac = CGFloat(min(max(row.percent ?? 0, 0), 100)) / 100
            let near = CGFloat(CreditsRow.nearFrom / 100)
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(off)
                    if frac > 0 {
                        // amber, red past 80% of the cap while spending near it, all red once used up
                        let split = row.state == .nearCap && frac > near
                        let base = row.state == .usedUp ? CreditsRow.Tone.red : .amber
                        let fill = Capsule().fill(c(base)).frame(width: max(height, w * (split ? near : frac)))
                        ZStack(alignment: .leading) {
                            if split { Capsule().fill(c(.red)).frame(width: max(height, w * frac)) }
                            fill
                        }
                        .opacity(row.litOpacity)
                        .shadow(color: glows ? c(base).opacity(0.5) : .clear, radius: 4)
                        .overlay(alignment: .leading) {
                            if stale { Hatch(color: .black.opacity(0.35)).frame(width: max(height, w * frac)).clipShape(Capsule()) }
                        }
                    }
                    // where the next bit of spending lands: a twelfth of the bar after the fill, never past the track's end
                    let gap: CGFloat = frac > 0 ? 2 : 0
                    let room = min(w / CGFloat(Self.count), max(0, w - w * frac - gap))
                    if let n = next, room >= 1 {
                        Capsule().fill(c(n.tone)).frame(width: room)
                            .shadow(color: c(n.tone).opacity(0.6), radius: 3)
                            .offset(x: w * frac + gap)
                            .modifier(Breathing(on: true))
                    }
                }
            }
            .frame(height: height)
        }
    }
}

/// The Credits row in the card's look (the glow, segmented or pace bars; under a FULL panel, its compact rows' bar): the
/// lamp, "Credits" and its words; "of $164" dim, then the amount where a limit's percent sits; the bar, full width.
struct CreditsRowView: View {
    let row: CreditsRow
    var design: PanelDesign = .glow
    var large = false
    var stale = false
    @Environment(\.face) private var face

    static let help = "Usage credits carry Claude Code on past the plan limits and are paid for. Claude spends them only once a plan limit (the 5-hour, the week or a model's own week) is used up. Anthropic's usage page has the details."

    var body: some View {
        let segments = design == .segments
        VStack(alignment: .leading, spacing: design == .pace ? 5 : segments ? 5 : 4) {
            CreditsRowHead(row: row, large: large, stale: stale, strong: design != .glow)
            CreditsMeter(row: row, segments: segments, height: segments ? (large ? 11 : 9) : design == .pace ? (large ? 10 : 8) : (large ? 9 : 7),
                         stale: stale)
                .padding(.vertical, design == .pace ? 4 : 0)
        }
        .help(Self.help)
    }
}

/// The Credits row's line over its bar.
struct CreditsRowHead: View {
    let row: CreditsRow
    var large = false
    var stale = false
    var strong = false
    @Environment(\.face) private var face

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(spacing: 5) {
                CreditsLamp(row: row, stale: stale).alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 0.5 }
                Text(CreditsRow.title).font(large ? (strong ? Font.body.weight(.semibold) : .body) : strong ? .callout.weight(.semibold) : .callout.weight(.medium))
                    .lineLimit(1).fixedSize()
            }
            Text("· " + row.words).font(.caption).foregroundStyle(row.textColor(face, stale: stale))
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let cap = row.capWords {
                Text(cap).font(.caption).foregroundStyle(face.active ? face.muted : .secondary).lineLimit(1).fixedSize()
            }
            Text(row.amount).font(.system(size: large ? 15 : 13, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(row.textColor(face, stale: stale)).lineLimit(1).fixedSize()
        }
    }
}

/// Twin rings' third, smaller ring: the share of the cap spent, the amount inside, "Credits" and its words under.
struct CreditsRing: View {
    let row: CreditsRow
    var large = false
    var stale = false
    @Environment(\.face) private var face

    var body: some View {
        let d: CGFloat = large ? 70 : 52, w: CGFloat = large ? 8 : 6
        let frac = CGFloat(min(max(row.percent ?? 0, 0), 100)) / 100
        let tint = CreditsRow.color(row.state == .usedUp ? .red : .amber, face, stale: stale)
        let next = stale ? nil : row.breathing()
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: w)
                if frac > 0 {
                    Circle().trim(from: 0, to: frac).stroke(tint, style: StrokeStyle(lineWidth: w, lineCap: .round))
                        .rotationEffect(.degrees(-90)).opacity(row.litOpacity)
                        .shadow(color: stale || row.dimmed ? .clear : tint.opacity(0.5), radius: 4)
                }
                if let n = next {
                    let to = min(frac + 1 / CGFloat(CreditsMeter.count), 1)
                    Circle().trim(from: frac + 0.01, to: to)
                        .stroke(CreditsRow.color(n.tone, face), style: StrokeStyle(lineWidth: w, lineCap: .round))
                        .rotationEffect(.degrees(-90)).modifier(Breathing(on: true))
                }
                Text(row.amount).font(.system(size: large ? 15 : 11.5, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(row.textColor(face, stale: stale)).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, w + 2)
            }
            .frame(width: d, height: d)
            .padding(.bottom, 2)
            HStack(spacing: 4) {
                CreditsLamp(row: row, stale: stale)
                Text(CreditsRow.title).font((large ? Font.callout : .caption).weight(.semibold))
            }
            Text(row.capWords ?? row.words).font(large ? .caption : .caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        .help(CreditsRowView.help)
    }
}

/// Big numbers' third number: the amount spent (in the row's colour), a thin bar, the cap under it.
struct CreditsNumber: View {
    let row: CreditsRow
    var large = false
    var stale = false
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                CreditsLamp(row: row, stale: stale)
                Text(CreditsRow.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(row.amount).font(.system(size: (large ? 42 : 30) * 0.78, weight: .heavy, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(row.textColor(face, stale: stale))
            CreditsMeter(row: row, height: 4, stale: stale, glow: false)
            Text(row.capWords ?? row.words).font(large ? .caption : .caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(CreditsRowView.help)
    }
}

/// The menu bar menu's line while credits are being spent (the card and the Dock panel say it in the Credits row).
struct CreditsLine: View {
    let credits: Credits
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "creditcard.fill").font(.system(size: 10.5, weight: .semibold))
            Text(credits.line).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(face.active ? face.caution : Color(nsColor: .systemOrange))
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Claude Code goes on past the plan limits with usage credits, which are paid for. Anthropic's usage page has the details.")
    }
}
