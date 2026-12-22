// When a limit is full: which limit holds the profile back and until when, in the words and times every place uses
// (the dashboard card, the details panels, the launcher, the Dock menu, the Dock icon and the alerts).
//
// Full means 100% (Anthropic's usage reply has no separate "refusing" flag; at 100% it refuses). A full limit whose
// reset time has passed no longer counts: the agent reads that profile again at the reset (Reader.swift).

import AppKit
import ProfileCore
import audit_ui
import cl_ui
import SwiftUI

// (TimeWords, FullLimit and AtLimit's rules are ProfileCore's: Core/TimeWords.swift, Core/Limits.swift. cl_audit's words for
// them and the Dock icon's countdown face are TileCountdown.swift's, which the Dock tile plug-in compiles too.)

extension AtLimit {
    /// The full limit among the panels' rows.
    static func blocker(_ limits: [Limit], now: Date = Date()) -> FullLimit? {
        let five = limits.first { $0.id == "5h" }, week = limits.first { $0.id == "wk" }
        return blocker(fiveHour: five?.p, fiveHourResets: five?.resets, weekly: week?.p, weeklyResets: week?.resets, now: now)
    }
}

// MARK: - The card's layout while a limit is full

/// The limits on the left (name, bar, percentage, the reset words under them) and, on the right, one box for the full
/// limit that holds the profile back: its title, how long until it's back (large) and when. In a narrow host the columns
/// are narrower, and where the box doesn't fit beside them it goes under them.
/// Drawn by CardLimits: the dashboard's cards (322 pt inside at their narrowest), the panels by the Dock icon (420 large,
/// 330 compact), Settings ▸ Accounts' boxes (290) and the preview under Settings ▸ Dock icon ▸ Usage panel (274).
struct FullLimitsView: View {
    let limits: [Limit]
    let design: PanelDesign
    let full: FullLimit
    var now = Date()
    /// The Credits row: the box's last line says whether credits pay ("on credits") or are used up.
    var credits: CreditsRow? = nil
    /// The credits were read too long ago: that line muted, its lamp unlit, as the row is drawn.
    var creditsStale = false
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme
    /// On the dashboard: each row takes a slot of its row of cards, and the box spans them (CardSlots).
    @Environment(\.cardSlots) private var cardSlots

    /// One of its rows, for the slots of a row of cards that has a full limit's card: a slot is at least this tall.
    @ViewBuilder static func slotSample(_ design: PanelDesign) -> some View {
        let l = Limit(id: "wk", title: "Week", name: "Week", p: 100, resets: Date().addingTimeInterval(86400), window: 7 * 86400)
        if let f = AtLimit.blocker([l]) { FullLimitsView(limits: [l], design: design, full: f).row(l, Self.narrow, marked: false) }
    }

    /// `under`: the box under the rows, their full width, instead of beside them.
    private struct Metrics { var pct: CGFloat; var gap: CGFloat; var box: CGFloat; var big: CGFloat; var bar: CGFloat; var under = false }
    private static let wide = Metrics(pct: 40, gap: 10, box: 172, big: 21, bar: 60)
    private static let narrow = Metrics(pct: 34, gap: 6, box: 128, big: 16, bar: 40)
    private static let stacked = Metrics(pct: 34, gap: 6, box: 128, big: 16, bar: 40, under: true)

    var body: some View {
        // the first that fits: the sketch's sizes, the narrow ones (a card at its narrowest), or those with the box under
        // the rows (a long model name, or long reset words in a narrow host)
        ViewThatFits(in: .horizontal) {
            layout(Self.wide)
            layout(Self.narrow)
            layout(Self.stacked)
        }
    }

    private func layout(_ m: Metrics) -> some View {
        let slots = cardSlots?.on(design)
        let rows = VStack(spacing: slots == nil ? 12 : CardSlots.spacing(design)) {
            ForEach(limits) { row($0, m).cardSlot(slots, design: design) }
        }
        .frame(maxWidth: .infinity)
        return Group {
            if m.under {
                VStack(spacing: slots == nil ? 10 : CardSlots.spacing(design)) { rows; box(m) }
            } else if slots == nil {
                HStack(alignment: .center, spacing: m.gap + 2) { rows; box(m) }
            } else {
                // on the dashboard the box spans the slots beside it in their height and never adds any (its words
                // tighten to fit), so what comes under stays level with the row's other cards
                HStack(spacing: m.gap + 2) { rows; Color.clear.frame(width: m.box, height: 0) }
                    .overlay(alignment: .trailing) { box(m, fit: true) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // In the cl_audit window the face sets the colours. The panels by the Dock icon have no face (system colours on the
    // system's light or dark material); their box keeps the dark display glass.
    private var plateLight: Bool { face.active ? face.light : scheme == .light }
    private var glassLight: Bool { face.active && face.light }
    private var text: Color { face.active ? face.text : .primary }
    private var muted: Color { face.active ? face.muted : .secondary }
    private var rowRed: Color { plateLight ? .hex(0xb42318) : .hex(0xfca5a5) }
    private var red: Color { glassLight ? .hex(0xb42318) : .hex(0xff7b6e) }
    private var redSoft: Color { glassLight ? .hex(0xb42318) : .hex(0xfca5a5) }
    private var glassSoft: Color { face.active ? face.soft : .white(0.82) }
    private var glassMuted: Color { face.active ? face.muted : .white(0.55) }

    /// Under the name: "full" for the box's limit, "full · resets 15:28" for another full one, else "in 3 days".
    private func line(_ l: Limit) -> (String, Bool) {
        if AtLimit.holding(l.p, l.resets, now: now) {
            return l.id == full.id ? ("full", true) : ("full · resets " + (l.resets.map { TimeWords.when($0, now: now) } ?? "?"), true)
        }
        return (l.resets.map { "in " + DetailsFormat.short($0, now: now) } ?? " ", false)
    }

    private func name(_ n: String) -> some View {
        Text(n).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
    }

    /// `marked`: false for the slot's hidden sample, which the render's marks leave out.
    private func row(_ l: Limit, _ m: Metrics, marked: Bool = true) -> some View {
        let (words, hot) = line(l)
        // the name, the bar and the percentage on one line, the words on the next, as wide as they need (under the bar too):
        // they never run into it
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: m.gap) {
                // as wide as the widest name shown (the others are there, hidden, to give it that width), so every row's
                // bar starts and ends with the others' and no name is cut; the bar gives way first
                ZStack(alignment: .leading) {
                    ForEach(limits) { name($0.name).hidden() }
                    name(l.name).foregroundStyle(text).fullRowMark(marked ? "name:" + l.name : nil)
                }
                .layoutPriority(1)
                Group {
                    if design == .segments { SegmentBar(p: l.p, height: 7, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 7) }
                    else { LevelBar(p: l.p, height: 6, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 6) }
                }
                .fullRowMark(marked ? "bar" : nil)
                .frame(minWidth: m.bar, idealWidth: m.bar, maxWidth: .infinity)
                // (old numbers: hatched bars, the percent dimmed and semibold, as every row)
                Text(Painter.pct(l.p)).font(.system(size: 12.5, weight: l.stale ? .semibold : .bold, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(l.p == nil || l.stale ? muted : face.levelColor(l.p))
                    .lineLimit(1).fixedSize()
                    .frame(width: m.pct, alignment: .trailing)
            }
            Text(words).font(.system(size: 11.5)).foregroundStyle(hot ? rowRed : muted).lineLimit(1).fixedSize()
                .fullRowMark(marked ? "words" : nil)
        }
    }

    /// The box's words: `tight` 0 as the box draws them on its own, 1 the title on one line and closer, 2 without the
    /// "back" line and a smaller countdown, 3 the countdown alone (a one-limit plan's single slot).
    private func boxWords(_ m: Metrics, tight: Int) -> some View {
        let big = tight >= 2 ? m.big * 0.8 : m.big
        return VStack(spacing: tight == 0 ? 5 : 2) {
            if tight < 3 {
                // on one line, or, in a narrow box, "Week full" over "5-hour too" (tightened: "Week full" alone)
                ViewThatFits(in: .horizontal) {
                    boxTitle(full.title)
                    if tight == 0 {
                        VStack(spacing: 2) {
                            boxTitle("\(full.name) full")
                            if let o = full.other { boxTitle("\(o) too") }
                        }
                    } else {
                        boxTitle("\(full.name) full")
                    }
                }
            }
            Group {
                if let r = full.resets {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("in").font(.system(size: big * 0.57, weight: .semibold, design: .monospaced)).opacity(0.8)
                        Text(TimeWords.countdown(r, now: now)).font(.system(size: big, weight: .semibold, design: .monospaced))
                    }
                } else {
                    Text("full").font(.system(size: big, weight: .semibold, design: .monospaced))
                }
            }
            .foregroundStyle(red).lineLimit(1).fixedSize()
            .shadow(color: face.displayGlow && !glassLight ? red.opacity(0.35) : .clear, radius: 3.5)
            if tight < 2 {
                Text(full.back(now)).font(.system(size: m.big * 0.6, weight: .semibold, design: .monospaced))
                    .foregroundStyle(full.resets == nil ? glassMuted : glassSoft).lineLimit(1).minimumScaleFactor(0.85)
            }
            // which one pays meanwhile: an amber lamp and "on credits", or "credits used up" in red (its last line, kept
            // longer than "back" when the box tightens)
            if tight < 3, let pays = credits?.panelLine {
                let c = creditsStale ? glassMuted : pays.tone == .red ? red : glassLight ? face.levelAmber : Color(nsColor: Painter.amber)
                HStack(spacing: 5) {
                    LED(color: c, lit: !creditsStale, size: 5)
                    Text(pays.text).font(.system(size: 8.5, weight: .semibold)).tracking(1.2).textCase(.uppercase)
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
    private func box(_ m: Metrics, fit: Bool = false) -> some View {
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
        .fullRowMark("box")
        // the card's Switch account key, under a box beside the rows, takes its width
        .preference(key: FullBoxWidth.self, value: m.under ? nil : m.box)
    }
}

/// Offscreen renders only (CardSlots.marks): where each full-limit row's words ("words"), bar ("bar") and name
/// ("name:<name>") and the box ("box") are, so the render can see that they stay apart, whole and inside their host.
struct FullRowMarks: PreferenceKey {
    static var defaultValue: [String: [CGRect]] = [:]
    static func reduce(value: inout [String: [CGRect]], nextValue: () -> [String: [CGRect]]) {
        value.merge(nextValue()) { $0 + $1 }
    }
}

extension View {
    @ViewBuilder func fullRowMark(_ key: String?) -> some View {
        if let key, CardSlots.marks {
            background(GeometryReader { g in Color.clear.preference(key: FullRowMarks.self, value: [key: [g.frame(in: .global)]]) })
        } else { self }
    }
}

/// The full box's width, for the key the card puts right under it (172 wide, 128 narrow).
struct FullBoxWidth: PreferenceKey {
    static var defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

extension View {
    /// One limit slot of a dashboard card (CardSlots): as tall as the tallest thing any card in its row puts in a slot (the
    /// style's bar row, the Credits bar, a full limit's row), whatever this one holds, from the top. Nothing without slots.
    @ViewBuilder func cardSlot(_ slots: CardSlots?, design: PanelDesign) -> some View {
        if let slots {
            ZStack(alignment: .topLeading) {
                // the samples give the slot its height only: never a width, so a narrow card keeps its narrow layout. Measured
                // at their own width, so a narrow slot (beside the full box) doesn't shrink their one-line words and end up
                // shorter than the slot beside it in the next card
                Group {
                    LimitsView(limits: [Limit(id: "slot", title: "Week", name: "Week", p: 40, resets: Date().addingTimeInterval(86400),
                                              window: 7 * 86400)], design: design, large: false)
                    if slots.credits { CreditsRowView(row: CreditsRow.slotSample, design: design) }
                    if slots.fullRows { FullLimitsView.slotSample(design) }
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity).hidden()      // no width, ideal or least
                frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .cardSlotMark(slots.card.isEmpty ? nil : slots.card)
        } else { self }
    }
}

/// The card's limits: today's design, or, while a limit is full, the rows and the box. Redrawn every 15 s, so the
/// countdown keeps time and the card goes back to today's layout at the reset.
struct CardLimits: View {
    let limits: [Limit]
    let design: PanelDesign
    var large = false
    var credits: Credits? = nil
    /// Off: the usual bars even while a limit is full (the Switch page, which shows two accounts side by side).
    var fullBox = true
    /// The credits were read longer ago than the bars' grey threshold (ProfileShow.creditsOld): their bar in grey.
    var creditsOld = false
    /// The dashboard cards' Time gone (Pace and Segmented draw it): nil outside them, the panels by the Dock icon.
    var timeGone: TimeGone? = nil
    /// On the dashboard: its row's slots (CardSlots), each limit and the Credits bar in one, the rest left blank.
    @Environment(\.cardSlots) private var cardSlots

    var body: some View {
        content.environment(\.timeGone, timeGone)
    }

    private var content: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let slots = cardSlots?.on(design)
            let now = ViewClock.now(ctx.date)
            // credits are spent only while a plan limit is full (the 5-hour, the week or a model's own week)
            let row = credits?.row(limitFull: limits.contains { AtLimit.holding($0.p, $0.resets, now: now) })
            let creditsStale = creditsOld || limits.contains { $0.stale }
            let own = limits.count + (row != nil ? 1 : 0)
            let spacing = slots == nil ? (large ? 10 : 8) : CardSlots.spacing(design)
            let full = fullBox ? AtLimit.blocker(limits, now: now) : nil
            // Twin rings and Big numbers put Credits beside the limits; the bar looks, and every look at a limit, under them
            let beside = full == nil && (design == .rings || design == .numbers)
            VStack(alignment: .leading, spacing: spacing) {
              VStack(alignment: .leading, spacing: spacing) {
                if let full {
                    FullLimitsView(limits: limits, design: design, full: full, now: now, credits: row, creditsStale: creditsStale)
                } else if let slots {
                    ForEach(limits) { LimitsView(limits: [$0], design: design, large: large).cardSlot(slots, design: design) }
                } else {
                    LimitsView(limits: limits, design: design, large: large, credits: beside ? row : nil, creditsStale: creditsStale)
                }
                // the Credits row in the card's look, the card's full width (also under a FULL panel)
                if let row, !beside {
                    CreditsRowView(row: row, design: design, large: large, stale: creditsStale)
                        .cardSlot(slots, design: design)
                }
                // the row's other cards have more: blank slots, so what comes under (and the keys) stays level
                if let slots, slots.count > own {
                    ForEach(own..<slots.count, id: \.self) { _ in Color.clear.frame(height: 0).cardSlot(slots, design: design) }
                }
              }
              // the slots' foot, level across the row however tall anything in them would be (the render's mark)
              .overlay(alignment: .bottom) {
                  Color.clear.frame(height: 0).cardSlotMark(slots.flatMap { $0.card.isEmpty ? nil : "end:" + $0.card })
              }
            }
        }
    }
}
