// audit_ui · a card's layout while a limit is full: the limits as rows and, beside or under them, one box for the full limit
// that holds the profile back. Nothing here reads anything or tells the time: the app hands in the words, what each colour
// means and each row's bar.
import cl_ui
import SwiftUI

/// One limit as a full limit's row shows it: its name, bar and percentage, and the words under them.
public struct FullLimitRow<Bar: View>: Identifiable {
    public let id: String
    /// "5-hour"
    public let name: String
    /// "45%"
    public let percent: String
    /// The percentage's level colour; nil: muted (no number, or old numbers).
    public let tone: LevelTone?
    /// Old numbers: the percentage semibold.
    public let stale: Bool
    /// "full", "full · resets 15:28" or "in 3 days".
    public let words: String
    /// The limit is full: its words in red.
    public let full: Bool
    public let bar: Bar

    public init(id: String, name: String, percent: String, tone: LevelTone?, stale: Bool, words: String, full: Bool, bar: Bar) {
        self.id = id; self.name = name; self.percent = percent; self.tone = tone; self.stale = stale
        self.words = words; self.full = full; self.bar = bar
    }
}

/// The box's words, about the full limit that holds the profile back.
public struct FullLimitBox {
    /// "Week full · 5-hour too"
    public let title: String
    /// "Week"
    public let name: String
    /// The other limit, when it is full too: "5-hour"
    public let other: String?
    /// "2d 9h"; nil: the reset time isn't known.
    public let countdown: String?
    /// "back Thu 21:04"
    public let back: String

    public init(title: String, name: String, other: String?, countdown: String?, back: String) {
        self.title = title; self.name = name; self.other = other; self.countdown = countdown; self.back = back
    }
}

/// The box's last line while credits pay, or when they are used up.
public struct FullLimitCredits {
    /// "on credits"
    public let words: String
    /// Used up: in red.
    public let usedUp: Bool
    /// The credits were read too long ago: the line muted, its lamp unlit.
    public let stale: Bool
    /// The lamp and words while they pay (on the Silver plate, the face's own amber).
    public let amber: Color

    public init(words: String, usedUp: Bool, stale: Bool, amber: Color) {
        self.words = words; self.usedUp = usedUp; self.stale = stale; self.amber = amber
    }
}

/// On the dashboard: each row takes a slot of its row of cards, and the box spans them.
public struct FullLimitSlots {
    /// The space between slots.
    public let spacing: CGFloat
    /// Puts a row in its slot.
    public let place: (AnyView) -> AnyView

    public init(spacing: CGFloat, place: @escaping (AnyView) -> AnyView) { self.spacing = spacing; self.place = place }
}

/// The sizes of the rows and the box. `under`: the box under the rows, their full width, instead of beside them.
private struct FullLimitMetrics {
    var pct: CGFloat; var gap: CGFloat; var box: CGFloat; var big: CGFloat; var bar: CGFloat; var under = false
    static let wide = FullLimitMetrics(pct: 40, gap: 10, box: 172, big: 21, bar: 60)
    static let narrow = FullLimitMetrics(pct: 34, gap: 6, box: 128, big: 16, bar: 40)
    static let stacked = FullLimitMetrics(pct: 34, gap: 6, box: 128, big: 16, bar: 40, under: true)
}

/// One row: the name, the bar and the percentage on one line, the words on the next, as wide as they need (under the bar
/// too), so they never run into it.
private struct FullLimitRowView<Bar: View>: View {
    let row: FullLimitRow<Bar>
    /// Every row shown: the name column is as wide as the widest name among them.
    let all: [FullLimitRow<Bar>]
    let metrics: FullLimitMetrics
    /// Offscreen renders only (FullRowMarks).
    let marked: Bool
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    // In the cl_audit window the face sets the colours. The panels by the Dock icon have no face: system colours on the
    // system's light or dark material.
    private var plateLight: Bool { face.active ? face.light : scheme == .light }
    private var text: Color { face.active ? face.text : .primary }
    private var muted: Color { face.active ? face.muted : .secondary }
    private var rowRed: Color { plateLight ? .hex(0xb42318) : .hex(0xfca5a5) }

    private func name(_ n: String) -> some View {
        Text(n).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: metrics.gap) {
                // as wide as the widest name shown (the others are there, hidden, to give it that width), so every row's
                // bar starts and ends with the others' and no name is cut; the bar gives way first
                ZStack(alignment: .leading) {
                    ForEach(all) { name($0.name).hidden() }
                    name(row.name).foregroundStyle(text).fullRowMark(marked ? "name:" + row.name : nil)
                }
                .layoutPriority(1)
                row.bar
                    .fullRowMark(marked ? "bar" : nil)
                    .frame(minWidth: metrics.bar, idealWidth: metrics.bar, maxWidth: .infinity)
                // (old numbers: hatched bars, the percent dimmed and semibold, as every row)
                Text(row.percent).font(.system(size: 12.5, weight: row.stale ? .semibold : .bold, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(row.tone.map { face.levelColor($0) } ?? muted)
                    .lineLimit(1).fixedSize()
                    .frame(width: metrics.pct, alignment: .trailing)
            }
            Text(row.words).font(.system(size: 11.5)).foregroundStyle(row.full ? rowRed : muted).lineLimit(1).fixedSize()
                .fullRowMark(marked ? "words" : nil)
        }
    }
}

/// The limits on the left (name, bar, percentage, the reset words under them) and, on the right, one box for the full
/// limit that holds the profile back: its title, how long until it's back (large) and when. In a narrow host the columns
/// are narrower, and where the box doesn't fit beside them it goes under them.
/// Drawn by the app's CardLimits: the dashboard's cards (322 pt inside at their narrowest), the panels by the Dock icon
/// (420 large, 330 compact), Settings ▸ Accounts' boxes (290) and the preview under Settings ▸ Dock icon ▸ Usage panel (274).
public struct FullLimitsView<Bar: View>: View {
    let rows: [FullLimitRow<Bar>]
    let held: FullLimitBox
    let credits: FullLimitCredits?
    let slots: FullLimitSlots?
    let marks: Bool
    @Environment(\.face) private var face

    /// `slots`: nil but on the dashboard. `marks`: offscreen renders only (FullRowMarks).
    public init(rows: [FullLimitRow<Bar>], box: FullLimitBox, credits: FullLimitCredits? = nil, slots: FullLimitSlots? = nil,
                marks: Bool = false) {
        self.rows = rows; self.held = box; self.credits = credits; self.slots = slots; self.marks = marks
    }

    /// One row, for the slots of a row of cards that has a full limit's card: a slot is at least this tall.
    public static func slotSample(_ r: FullLimitRow<Bar>) -> some View {
        FullLimitRowView(row: r, all: [r], metrics: .narrow, marked: false)
    }

    public var body: some View {
        // the first that fits: the sketch's sizes, the narrow ones (a card at its narrowest), or those with the box under
        // the rows (a long model name, or long reset words in a narrow host)
        ViewThatFits(in: .horizontal) {
            layout(.wide)
            layout(.narrow)
            layout(.stacked)
        }
    }

    private func layout(_ m: FullLimitMetrics) -> some View {
        let lines = VStack(spacing: slots?.spacing ?? 12) {
            ForEach(rows) { r in
                let line = FullLimitRowView(row: r, all: rows, metrics: m, marked: marks)
                if let slots { slots.place(AnyView(line)) } else { line }
            }
        }
        .frame(maxWidth: .infinity)
        return Group {
            if m.under {
                VStack(spacing: slots?.spacing ?? 10) { lines; box(m) }
            } else if slots == nil {
                HStack(alignment: .center, spacing: m.gap + 2) { lines; box(m) }
            } else {
                // on the dashboard the box spans the slots beside it in their height and never adds any (its words
                // tighten to fit), so what comes under stays level with the row's other cards
                HStack(spacing: m.gap + 2) { lines; Color.clear.frame(width: m.box, height: 0) }
                    .overlay(alignment: .trailing) { box(m, fit: true) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // The box keeps the dark display glass where there's no face (the panels by the Dock icon), and its colours with it.
    private var glassLight: Bool { face.active && face.light }
    private var red: Color { glassLight ? .hex(0xb42318) : .hex(0xff7b6e) }
    private var redSoft: Color { glassLight ? .hex(0xb42318) : .hex(0xfca5a5) }
    private var glassSoft: Color { face.active ? face.soft : .white(0.82) }
    private var glassMuted: Color { face.active ? face.muted : .white(0.55) }

    /// The box's words: `tight` 0 as the box draws them on its own, 1 the title on one line and closer, 2 without the
    /// "back" line and a smaller countdown, 3 the countdown alone (a one-limit plan's single slot).
    private func boxWords(_ m: FullLimitMetrics, tight: Int) -> some View {
        let big = tight >= 2 ? m.big * 0.8 : m.big
        return VStack(spacing: tight == 0 ? 5 : 2) {
            if tight < 3 {
                // on one line, or, in a narrow box, "Week full" over "5-hour too" (tightened: "Week full" alone)
                ViewThatFits(in: .horizontal) {
                    boxTitle(held.title)
                    if tight == 0 {
                        VStack(spacing: 2) {
                            boxTitle("\(held.name) full")
                            if let o = held.other { boxTitle("\(o) too") }
                        }
                    } else {
                        boxTitle("\(held.name) full")
                    }
                }
            }
            Group {
                if let left = held.countdown {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("in").font(.system(size: big * 0.57, weight: .semibold, design: .monospaced)).opacity(0.8)
                        Text(left).font(.system(size: big, weight: .semibold, design: .monospaced))
                    }
                } else {
                    Text("full").font(.system(size: big, weight: .semibold, design: .monospaced))
                }
            }
            .foregroundStyle(red).lineLimit(1).fixedSize()
            .shadow(color: face.displayGlow && !glassLight ? red.opacity(0.35) : .clear, radius: 3.5)
            if tight < 2 {
                Text(held.back).font(.system(size: m.big * 0.6, weight: .semibold, design: .monospaced))
                    .foregroundStyle(held.countdown == nil ? glassMuted : glassSoft).lineLimit(1).minimumScaleFactor(0.85)
            }
            // which one pays meanwhile: an amber lamp and "on credits", or "credits used up" in red (its last line, kept
            // longer than "back" when the box tightens)
            if tight < 3, let pays = credits {
                let c = pays.stale ? glassMuted : pays.usedUp ? red : glassLight ? face.levelAmber : pays.amber
                HStack(spacing: 5) {
                    LED(color: c, lit: !pays.stale, size: 5)
                    Text(pays.words).font(.system(size: 8.5, weight: .semibold)).tracking(1.2).textCase(.uppercase)
                        .foregroundStyle(c).lineLimit(1).fixedSize()
                }
                .padding(.top, tight == 0 ? 2 : 0)
            }
        }
        .padding(.vertical, tight == 0 ? 9 : tight == 1 ? 5 : 3)
    }

    private func boxTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 8.5, weight: .semibold)).tracking(1.2).textCase(.uppercase)
            .foregroundStyle(redSoft).lineLimit(1).fixedSize()
    }

    /// `fit`: the box is given its height (the dashboard's slots) and its words take the first form that fits it.
    private func box(_ m: FullLimitMetrics, fit: Bool = false) -> some View {
        Group {
            if fit {
                ViewThatFits(in: .vertical) {
                    boxWords(m, tight: 0)
                    boxWords(m, tight: 1)
                    boxWords(m, tight: 2)
                    boxWords(m, tight: 3)
                }
            } else {
                boxWords(m, tight: 0)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: m.under ? nil : m.box)
        .frame(maxWidth: m.under ? .infinity : nil, maxHeight: .infinity)
        .background(DisplayGlass(radius: 8))
        .fullRowMark(marks ? "box" : nil)
        // the card's Switch account key, under a box beside the rows, takes its width
        .preference(key: FullBoxWidth.self, value: m.under ? nil : m.box)
    }
}

/// Offscreen renders only (`marks`): where each full-limit row's words ("words"), bar ("bar") and name ("name:<name>") and
/// the box ("box") are, so the render can see that they stay apart, whole and inside their host.
public struct FullRowMarks: PreferenceKey {
    public static var defaultValue: [String: [CGRect]] { [:] }
    public static func reduce(value: inout [String: [CGRect]], nextValue: () -> [String: [CGRect]]) {
        value.merge(nextValue()) { $0 + $1 }
    }
}

extension View {
    @ViewBuilder fileprivate func fullRowMark(_ key: String?) -> some View {
        if let key {
            background(GeometryReader { g in Color.clear.preference(key: FullRowMarks.self, value: [key: [g.frame(in: .global)]]) })
        } else { self }
    }
}

/// The full box's width, for the key the card puts right under it (172 wide, 128 narrow); nil while the box is under the rows.
public struct FullBoxWidth: PreferenceKey {
    public static var defaultValue: CGFloat? { nil }
    public static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}
