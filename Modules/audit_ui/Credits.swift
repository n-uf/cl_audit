// audit_ui · Credits: usage credits, which carry a profile on past its plan limits. Read from Anthropic's usage reply ("spend",
// or the older "extra_usage"). On the card and the Dock panel a third row in the card's own look while credits are on
// (docs/design/credits-bar-sketch.html): what was spent this month, slate grey while not in use, the amount coloured by
// the share of the cap; while they're being spent (a plan limit full: Claude spends credits only then) amber, and its lamp
// and the part of its bar being spent into breathe; used up, all red. The
// agent alerts once when a profile starts spending them, and once when they run out (ProfileCore's Credits.inUse, its own
// rule).

import AppKit
import ProfileCore
import CLUI
import SwiftUI

// (Credits, the data and its rules, is ProfileCore's: Core/Limits.swift. cl_audit's words for it are here.)

extension Credits {
    /// "$4.20 spent", "$4.20 of $50.00 spent".
    public var spentWords: String? {
        guard let used else { return nil }
        return cap.map { "\(money(used)) of \(money($0)) spent" } ?? "\(money(used)) spent"
    }

    /// "Using usage credits · $4.20 spent" (the menu bar menu's line).
    public var line: String { "Using usage credits" + (spentWords.map { " · \($0)" } ?? "") }

    /// The menu bar menu's Credits bar (the card and the Dock panel have the Credits row, `row`): shown while credits are
    /// on (or have run out), never while they're off. With a cap and the amount spent, "$6.40 of $10" and the bar filled to
    /// the share spent, amber from 80% of the cap, crimson once it is reached (or passed) or the credits ran out; a cap
    /// without the amount spent, "Cap $10" and no bar; no cap, "$6.40 this month" and no bar; no amount or no known
    /// currency, "On". Never a number made up: an amount below zero or not finite counts as absent, and with no currency
    /// code no amount is said (no "$" guessed). Amounts are rounded to the currency's own minor digits first, so the words,
    /// the bar and its colour agree ($9.996 is "$10 of $10", full). The reply names no period end, so the period is "this month".
    public var bar: CreditsBar? {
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
    public func row(limitFull: Bool) -> CreditsRow? {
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
        // the help always says the month: "Spent $20.60 of $164 this month"
        let help: String = {
            switch (used, cap) {
            case let (u?, c?): return "Spent \(say(u)) of \(say(c)) this month"
            case let (u?, nil): return "Spent \(say(u)) this month"
            case let (nil, c?): return "Up to \(say(c)) this month; what's spent isn't known"
            case (nil, nil): return out ? "Out of credits this month" : "Credits on this month; what's spent isn't known"
            }
        }()
        // the amount's colour follows the share of the cap, whatever the state: grey at $0 (or none known), amber under 80%,
        // red from 80% (also while not in use); no cap, amber for anything spent
        let amountTone: CreditsRow.Tone = {
            guard let u = used, u > 0 else { return .grey }
            return (percent ?? 0) >= CreditsRow.nearFrom ? .red : .amber
        }()
        func make(_ s: CreditsRow.State, _ words: String, _ tone: CreditsRow.Tone? = nil) -> CreditsRow {
            CreditsRow(state: s, words: words, amount: amount, capWords: capWords, percent: percent, tone: tone ?? amountTone, help: help)
        }
        if out || reached {
            // used up is all red: the whole bar and the amount, also when out of credits under the cap
            var r = make(.usedUp, out && !reached ? "out of credits" : "used up this month", .red)
            if cap != nil { r.percent = 100 }
            return r
        }
        if enabled && limitFull {
            if let p = percent, p >= CreditsRow.nearFrom, let u = used, let c = cap {
                return make(.nearCap, "in use · \(say(c - u)) left")
            }
            return make(.spending, "in use now")
        }
        // the plan pays: the words say so in grey, the bar slate grey
        guard let u = used else { return make(.on, "not in use now") }
        return u > 0 ? make(.spent, "not in use now") : make(.nothingSpent, "not used this month")
    }
}

/// What the Credits row shows (Credits.row): its state, the words under "Credits", the amount on the right with the cap's
/// words before it, the share of the cap (nil: no cap, no bar) and the amount's colour (by the share of the cap).
public struct CreditsRow: Equatable {
    /// on: credits on, no amount known. nothingSpent: $0 this month. spent: spent earlier, no limit full (the plan pays).
    /// spending: a limit full, credits pay. nearCap: spending at 80% of the cap or more. usedUp: the cap reached, or out.
    public enum State: Equatable { case on, nothingSpent, spent, spending, nearCap, usedUp }
    /// slate: what was spent, on the bar, while not in use.
    public enum Tone: Equatable { case grey, slate, amber, red }
    public static let title = "Credits"
    /// From this share of the cap the amount is red (in use or not); in use, the words too, the lit segments past it, and
    /// the part that breathes there.
    static let nearFrom: Double = 80
    public var state: State
    public var words: String
    public var amount: String
    public var capWords: String?
    public var percent: Double?
    public var tone: Tone
    /// The row's help, always with the month ("Spent $20.60 of $164 this month").
    public var help: String

    public init(state: State, words: String, amount: String, capWords: String? = nil, percent: Double? = nil, tone: Tone, help: String = "") {
        self.state = state; self.words = words; self.amount = amount; self.capWords = capWords; self.percent = percent
        self.tone = tone; self.help = help
    }

    /// A row for a slot's height only (CardSlots): never shown.
    static let slotSample = CreditsRow(state: .spent, words: "not in use now", amount: "$0", capWords: "of $0", percent: 0, tone: .amber)

    /// Credits pay now: the lamp and the part of the bar being spent into breathe (only Credits ever does).
    var spending: Bool { state == .spending || state == .nearCap }
    /// The lamp before "Credits": amber (breathing) while in use, red (steady) once used up; none while the plan pays.
    var lamp: Tone? { spending ? .amber : state == .usedUp ? .red : nil }
    /// The words' colour: grey while not in use (whatever was spent), amber in use, red from 80% of the cap in use and used up.
    var wordsTone: Tone { state == .spending ? .amber : state == .nearCap || state == .usedUp ? .red : .grey }
    /// The FULL panel's last line while a limit is full: "on credits" (amber) or "credits used up" (red); nil: neither.
    var panelLine: (text: String, tone: Tone)? {
        spending ? ("on credits", .amber) : state == .usedUp ? ("credits used up", .red) : nil
    }

    /// Not in use (the plan pays: credits on, no limit full, not used up): what was spent in slate grey, solid, no glow, and
    /// the words grey; the amber bar, the glow and the breathing segment only while credits pay.
    var dimmed: Bool { !spending && state != .usedUp }
    /// The bar's lit colour before the near-cap red: red used up, slate grey not in use, amber in use.
    var barTone: Tone { state == .usedUp ? .red : dimmed ? .slate : .amber }

    /// How much of segment `i` of `count` is filled, 0 to 1: the exact share, never rounded up ($20.60 of $164 is 12.6%,
    /// 1.5 of 12: the first full, the second half).
    static func fill(_ p: Double?, _ i: Int, count: Int = 12) -> Double {
        min(max(min(max(p ?? 0, 0), 100) / 100 * Double(count) - Double(i), 0), 1)
    }
    /// Segment `i`'s colour once lit: all red used up; slate grey not in use; in use amber, red past 80% of the cap.
    func segmentTone(_ i: Int, count: Int = 12) -> Tone {
        if state == .nearCap, Double(i + 1) / Double(count) * 100 > Self.nearFrom { return .red }
        return barTone
    }
    /// What breathes while credits pay: the partly filled segment itself (`partial`), or, when the amount sits exactly on a
    /// segment boundary, the next empty one; in its own colour (red past 80% near the cap). nil: not in use, no cap, or full.
    struct Breath: Equatable { var index: Int; var tone: Tone; var partial: Bool }
    func breathing(count: Int = 12) -> Breath? {
        guard spending, let p = percent else { return nil }
        let x = min(max(p, 0), 100) / 100 * Double(count)
        let k = x.rounded()
        if abs(x - k) < 1e-6 {
            // on a boundary: the next empty segment (none past the last)
            let i = Int(k)
            return i < count ? Breath(index: i, tone: segmentTone(i, count: count), partial: false) : nil
        }
        let i = Int(x.rounded(.down))
        return Breath(index: i, tone: segmentTone(i, count: count), partial: true)
    }

    /// The amount's colour (`tone`: by the share of the cap, whatever the state).
    func textColor(_ face: FaceTheme, stale: Bool = false) -> Color { Self.color(tone, face, stale: stale) }

    /// The slate grey of what was spent while not in use: #8a93a6 on the dark faces and panels, a deeper slate on the light.
    static func slate(light: Bool) -> Color { light ? .hex(0x5f6b82) : .hex(0x8a93a6) }

    /// A tone in the panels' colours: on the cl_audit faces their level colours (darker on the light plate), else the
    /// system's; old numbers dimmed to the muted grey, as every old number (OldLook; their fills take its hatch).
    static func color(_ t: Tone, _ face: FaceTheme, stale: Bool = false) -> Color {
        if stale { return OldLook.dim(face) }
        let light = face.active && face.light
        switch t {
        case .grey: return face.active ? face.muted : .secondary
        case .slate: return slate(light: light)
        case .amber: return light ? face.levelAmber : Color(nsColor: LevelInk.amber)
        case .red: return light ? face.levelCrimson : Color(nsColor: LevelInk.crimson)
        }
    }
}

/// What the menu bar menu's Credits bar shows (Credits.bar): the value, the share of the cap (nil: no cap, no bar), its
/// level and the period under it (nil: said on the value's own line). Its money formatter is the Credits row's too.
public struct CreditsBar: Equatable {
    public enum Level: Equatable { case green, amber, crimson }
    public static let title = "Credits"
    static let period = "this month"
    public var value: String
    public var percent: Double?
    public var level: Level
    public var period: String?

    public init(value: String, percent: Double?, level: Level, period: String?) {
        self.value = value; self.percent = percent; self.level = level; self.period = period
    }

    /// The bar's fill, from the panels' own colours (grey for old numbers, as the other bars).
    public func color(stale: Bool) -> NSColor {
        if stale { return LevelInk.grey }
        switch level {
        case .green: return LevelInk.green
        case .amber: return LevelInk.amber
        case .crimson: return LevelInk.crimson
        }
    }

    /// The value's text colour, as a limit's percent is drawn: the face's level colours (darker on the light plate); old
    /// numbers dimmed (OldLook).
    public func textColor(_ face: FaceTheme, stale: Bool) -> Color {
        if stale { return OldLook.dim(face) }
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

/// Fades in and out every 1.6 s (opacity 1 → 0.35 → 1) while `on`: the Credits row's lamp and the part of its bar being
/// spent into while credits pay (only they ever breathe). Still for Reduce motion, while its window isn't visible (hidden,
/// minimised or covered), and in a render (`still`). The Dock icon's panel, which never becomes key, breathes too while it
/// shows.
public struct Breathing: ViewModifier {
    let on: Bool
    /// Its opacity while it doesn't move: a filled part whole (1); an empty segment that would breathe, a little dimmer.
    var stillOpacity: Double = 1
    /// The other way round (1 − the breath): a track-coloured veil over a filled part, so the part under it seems to breathe
    /// while the bar stays one piece (its glow and its round ends whole). Off or still: no veil.
    var inverted = false
    /// Offscreen renders: drawn still.
    nonisolated(unsafe) public static var still = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var low = false

    init(on: Bool, stillOpacity: Double = 1, inverted: Bool = false) { self.on = on; self.stillOpacity = stillOpacity; self.inverted = inverted }

    private var moving: Bool { on && !reduceMotion && visible && !Self.still }

    public func body(content: Content) -> some View {
        content
            .background(WindowVisibility(visible: $visible))
            .opacity({ let a = !on ? 1 : moving ? (low ? 0.35 : 1) : stillOpacity; return inverted ? 1 - a : a }())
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

/// The lamp before "Credits" (CreditsRow.lamp): amber and breathing while in use, red and steady once used up (the panels'
/// LED); none while the plan pays.
struct CreditsLamp: View {
    let row: CreditsRow
    var stale = false
    @Environment(\.face) private var face

    var body: some View {
        if let t = row.lamp {
            LED(color: CreditsRow.color(t, face, stale: stale), size: 6).modifier(Breathing(on: row.spending && !stale))
        }
    }
}

/// The Credits row's bar: twelve segments (Segmented) or one glowing bar (the other looks), filled to the share of the cap
/// in the row's colours (CreditsRow.segmentTone), the next bit breathing while credits pay; old numbers hatched, as every
/// old bar (OldLook). No pace mark: credits have no reset to pace against.
struct CreditsMeter: View {
    let row: CreditsRow
    var segments = false
    var height: CGFloat = 7
    var stale = false
    var glow = true
    static let count = 12
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    private func c(_ t: CreditsRow.Tone) -> Color { CreditsRow.color(t, face, stale: stale) }
    /// A lit part's fill: the tone, or the hatch for old numbers.
    private func lit(_ t: CreditsRow.Tone) -> AnyShapeStyle { stale ? AnyShapeStyle(OldLook.hatch(face, scheme)) : AnyShapeStyle(c(t)) }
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
                    let breathes = next?.index == i
                    ZStack(alignment: .leading) {
                        shape.fill(off)
                        // on a segment boundary, the next empty segment breathes where the next spending lands
                        if let n = next, breathes, !n.partial {
                            shape.fill(c(n.tone)).shadow(color: c(n.tone).opacity(0.6), radius: 2.5).modifier(Breathing(on: true, stillOpacity: 0.65))
                        }
                        if f > 0 {
                            // the exact share: a partly spent segment fills partly, the rest of it the track; in use that
                            // partly filled segment itself breathes
                            GeometryReader { g in
                                Rectangle().fill(lit(tone))
                                    .brightness(!stale && face.active && face.light ? -0.08 : 0)
                                    .frame(width: g.size.width * f)
                            }
                            .clipShape(shape)
                            .shadow(color: glows && !(face.active && face.light) ? c(tone).opacity(0.5) : .clear, radius: 2.5)
                            .modifier(Breathing(on: breathes && next?.partial == true))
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
                        // in use amber, red past 80% of the cap near it; not in use slate grey; all red once used up
                        let split = row.state == .nearCap && frac > near
                        let base = row.barTone
                        let fillW = max(height, w * frac)
                        ZStack(alignment: .leading) {
                            if split && !stale { Capsule().fill(c(.red)).frame(width: fillW) }
                            Capsule().fill(lit(base)).frame(width: max(height, w * (split && !stale ? near : frac)))
                        }
                        .shadow(color: glows ? c(base).opacity(0.5) : .clear, radius: 4)
                        // in use, the fill's last twelfth breathes (the part being spent into): a track-coloured veil
                        // over it, inside the fill's own shape, so the bar stays one piece with its glow and round end
                        let tailW = next?.partial == true ? min(fillW, w / CGFloat(Self.count)) : 0
                        if tailW > 0 {
                            Rectangle().fill(off).frame(width: tailW).offset(x: fillW - tailW)
                                .frame(width: fillW, alignment: .leading)
                                .mask(Capsule())
                                .modifier(Breathing(on: true, inverted: true))
                        }
                    }
                    // on a segment boundary: a twelfth of the bar after the fill breathes, never past the track's end
                    let gap: CGFloat = frac > 0 ? 2 : 0
                    let room = min(w / CGFloat(Self.count), max(0, w - w * frac - gap))
                    if let n = next, !n.partial, room >= 1 {
                        Capsule().fill(c(n.tone)).frame(width: room)
                            .shadow(color: c(n.tone).opacity(0.6), radius: 3)
                            .offset(x: w * frac + gap)
                            .modifier(Breathing(on: true, stillOpacity: 0.65))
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

    static let about = "Usage credits carry Claude Code on past the plan limits and are paid for. Claude spends them only once a plan limit (the 5-hour, the week or a model's own week) is used up. Anthropic's usage page has the details."
    /// The row's help in every look: what was spent this month first, then what credits are.
    static func help(_ row: CreditsRow) -> String { row.help.isEmpty ? about : row.help + ".\n" + about }

    var body: some View {
        let segments = design == .segments
        VStack(alignment: .leading, spacing: design == .pace ? 5 : segments ? 5 : 4) {
            CreditsRowHead(row: row, large: large, stale: stale, strong: design != .glow)
            CreditsMeter(row: row, segments: segments, height: segments ? (large ? 11 : 9) : design == .pace ? (large ? 10 : 8) : (large ? 9 : 7),
                         stale: stale)
                .padding(.vertical, design == .pace ? 4 : 0)
        }
        .help(Self.help(row))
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
            Text("· " + row.words).font(.caption).foregroundStyle(CreditsRow.color(row.wordsTone, face, stale: stale))
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let cap = row.capWords {
                Text(cap).font(.caption).foregroundStyle(face.active ? face.muted : .secondary).lineLimit(1).fixedSize()
            }
            Text(row.amount).font(.system(size: large ? 15 : 13, weight: stale ? .semibold : .bold, design: .rounded)).monospacedDigit()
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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let d: CGFloat = large ? 70 : 52, w: CGFloat = large ? 8 : 6
        let frac = CGFloat(min(max(row.percent ?? 0, 0), 100)) / 100
        let tint = CreditsRow.color(row.barTone, face, stale: stale)
        let next = stale ? nil : row.breathing()
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: w)
                // in use, the fill's last twelfth breathes (the part being spent into): the steady arc ends square at the
                // join (its round start drawn as a dot), so its cap never covers the breathing arc; nothing steady when the
                // whole fill is that twelfth
                let tail = next?.partial == true ? min(frac, 1 / CGFloat(CreditsMeter.count)) : 0
                let steady = frac - tail
                if steady > 0.0005 {
                    let style: AnyShapeStyle = stale ? AnyShapeStyle(OldLook.hatch(face, scheme)) : AnyShapeStyle(tint)
                    ZStack {
                        Circle().trim(from: 0, to: steady)
                            .stroke(style, style: StrokeStyle(lineWidth: w, lineCap: tail > 0 ? .butt : .round))
                            .rotationEffect(.degrees(-90))
                        if tail > 0 { Circle().fill(style).frame(width: w, height: w).offset(y: -d / 2) }
                    }
                    .shadow(color: stale || row.dimmed ? .clear : tint.opacity(0.5), radius: 4)
                }
                if tail > 0 {
                    Circle().trim(from: frac - tail, to: frac)
                        .stroke(tint, style: StrokeStyle(lineWidth: w, lineCap: .round))
                        .rotationEffect(.degrees(-90)).shadow(color: tint.opacity(0.5), radius: 4)
                        .modifier(Breathing(on: true))
                }
                if let n = next, !n.partial {
                    let to = min(frac + 1 / CGFloat(CreditsMeter.count), 1)
                    Circle().trim(from: frac + 0.01, to: to)
                        .stroke(CreditsRow.color(n.tone, face), style: StrokeStyle(lineWidth: w, lineCap: .round))
                        .rotationEffect(.degrees(-90)).modifier(Breathing(on: true, stillOpacity: 0.65))
                }
                Text(row.amount).font(.system(size: large ? 15 : 11.5, weight: stale ? .semibold : .bold, design: .rounded)).monospacedDigit()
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
        .help(CreditsRowView.help(row))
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
            Text(row.amount).font(.system(size: (large ? 42 : 30) * 0.78, weight: stale ? .semibold : .heavy, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(row.textColor(face, stale: stale))
            CreditsMeter(row: row, height: 4, stale: stale, glow: false)
            Text(row.capWords ?? row.words).font(large ? .caption : .caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(CreditsRowView.help(row))
    }
}

/// The menu bar menu's line while credits are being spent (the card and the Dock panel say it in the Credits row).
public struct CreditsLine: View {
    let credits: Credits
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(credits: Credits) { self.credits = credits }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "creditcard.fill").font(.system(size: 10.5, weight: .semibold))
            Text(credits.line).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(face.active ? face.caution : Color(nsColor: .systemOrange))
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Claude Code goes on past the plan limits with usage credits, which are paid for. Anthropic's usage page has the details.")
    }
}
