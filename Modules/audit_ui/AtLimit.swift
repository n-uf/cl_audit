// audit_ui · a card's limits, and when one is full: which limit holds the profile back and until when, in the words and times
// every place uses (the dashboard card, the details panels, the launcher, the Dock menu, the Dock icon and the alerts).
//
// Full means 100% (Anthropic's usage reply has no separate "refusing" flag; at 100% it refuses). A full limit whose
// reset time has passed no longer counts: the agent reads that profile again at the reset (Reader.swift).

import AppKit
import ProfileCore
import CLUI
import SwiftUI

// (TimeWords, FullLimit and AtLimit's rules are ProfileCore's: Core/TimeWords.swift, Core/Limits.swift. cl_audit's words for
// them and the Dock icon's countdown face are the app's TileCountdown.swift's, which the Dock tile plug-in compiles too; the box's own
// few are here, since no module can reach those.)

/// The box's words for a full limit: TileCountdown.swift's, word for word (Checks/docktile holds the two to it).
enum FullLimitWords {
    /// "5-hour", "Week".
    static func name(_ k: FullLimit.Kind) -> String { k == .fiveHour ? "5-hour" : "Week" }
    /// The id of its row in the panels (Limit.id): "5h", "wk".
    static func id(_ f: FullLimit) -> String { f.kind == .fiveHour ? "5h" : "wk" }
    static func box(_ f: FullLimit, now: Date) -> FullLimitBox {
        let other = f.alsoFull.map(name)
        return FullLimitBox(title: "\(name(f.kind)) full" + (other.map { " · \($0) too" } ?? ""), name: name(f.kind), other: other,
                            countdown: f.resets.map { TimeWords.countdown($0, now: now) },
                            back: f.resets.map { TimeWords.back($0, now: now) } ?? "reset time unknown")
    }
}

extension AtLimit {
    /// The full limit among the panels' rows.
    public static func blocker(_ limits: [Limit], now: Date = Date()) -> FullLimit? {
        let five = limits.first { $0.id == "5h" }, week = limits.first { $0.id == "wk" }
        return blocker(fiveHour: five?.p, fiveHourResets: five?.resets, weekly: week?.p, weeklyResets: week?.resets, now: now)
    }
}

// MARK: - The card's layout while a limit is full (FullLimitsView): what it is given

/// A full limit's card: each row's words and bar, the box's words and the Credits line, from the card's limits.
@MainActor enum FullLimits {
    static func view(_ limits: [Limit], design: PanelDesign, full: FullLimit, now: Date, credits: CreditsRow?, creditsStale: Bool,
                     slots: CardSlots?) -> some View {
        FullLimitsView(
            rows: limits.map { row($0, design: design, full: full, now: now) },
            box: FullLimitWords.box(full, now: now),
            // the box's last line: whether credits pay ("on credits") or are used up
            credits: credits?.panelLine.map { FullLimitCredits(words: $0.text, usedUp: $0.tone == .red, stale: creditsStale,
                                                               amber: Color(nsColor: LevelInk.amber)) },
            slots: slots.map { s in
                FullLimitSlots(spacing: CardSlots.spacing(design)) { AnyView($0.cardSlot(s, design: design)) }
            },
            marks: CardSlots.marks)
    }

    /// One row, for the slots of a row of cards that has a full limit's card: a slot is at least this tall.
    @ViewBuilder static func slotSample(_ design: PanelDesign) -> some View {
        let now = ViewClock.now()
        let l = Limit(id: "wk", title: "Week", name: "Week", p: 100, resets: now.addingTimeInterval(86400), window: 7 * 86400)
        if let f = AtLimit.blocker([l], now: now) { FullLimitsView.slotSample(row(l, design: design, full: f, now: now)) }
    }

    /// Under the name: "full" for the box's limit, "full · resets 15:28" for another full one, else "in 3 days".
    private static func row(_ l: Limit, design: PanelDesign, full: FullLimit, now: Date) -> FullLimitRow<some View> {
        let holding = AtLimit.holding(l.p, l.resets, now: now)
        let words = !holding ? l.resets.map { "in " + DetailsFormat.short($0, now: now) } ?? " "
            : l.id == FullLimitWords.id(full) ? "full" : "full · resets " + (l.resets.map { TimeWords.when($0, now: now) } ?? "?")
        return FullLimitRow(id: l.id, name: l.name, percent: LimitWords.percent(l.p),
                            tone: l.p == nil || l.stale ? nil : LevelTone(Level.of(l.p)), stale: l.stale,
                            words: words, full: holding, bar: bar(l, design: design))
    }

    /// (old numbers: hatched bars, as every row)
    @ViewBuilder private static func bar(_ l: Limit, design: PanelDesign) -> some View {
        if design == .segments { SegmentBar(p: l.p, height: 7, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 7) }
        else { LevelBar(p: l.p, height: 6, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 6) }
    }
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
                    LimitsView(limits: [Limit(id: "slot", title: "Week", name: "Week", p: 40,
                                              resets: ViewClock.now().addingTimeInterval(86400), window: 7 * 86400)],
                               design: design, large: false)
                    if slots.credits { CreditsRowView(row: CreditsRow.slotSample, design: design) }
                    if slots.fullRows { FullLimits.slotSample(design) }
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
public struct CardLimits: View {
    let limits: [Limit]
    let design: PanelDesign
    var large = false
    var credits: Credits? = nil
    /// Off: the usual bars even while a limit is full (the Switch page, which shows two accounts side by side).
    var fullBox = true
    /// The credits were read longer ago than the bars' grey threshold (ProfileShow.creditsOld): their bar in grey.
    var creditsOld = false
    /// The dashboard cards' Time gone (Pace and Segmented draw it): nil outside them, the panels by the Dock icon.
    var timeGone: TimeGoneLook? = nil
    /// On the dashboard: its row's slots (CardSlots), each limit and the Credits bar in one, the rest left blank.
    @Environment(\.cardSlots) private var cardSlots

    public init(limits: [Limit], design: PanelDesign, large: Bool = false, credits: Credits? = nil, fullBox: Bool = true,
                creditsOld: Bool = false, look timeGone: TimeGoneLook?) {
        self.limits = limits; self.design = design; self.large = large; self.credits = credits; self.fullBox = fullBox
        self.creditsOld = creditsOld; self.timeGone = timeGone
    }

    public var body: some View {
        content.environment(\.timeGone, timeGone)
    }

    private var content: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let slots = cardSlots?.on(design)
            let now = ViewClock.now(ctx.date)
            // credits are spent only while a plan limit is full (the 5-hour, the week or a model's own week)
            let row = credits?.row(limitFull: limits.contains { AtLimit.holding($0.p, $0.resets, now: now) })
            // (one limit seen longer ago than the others says nothing about the credits)
            let creditsStale = creditsOld || (!limits.isEmpty && limits.allSatisfy { $0.stale })
            let own = limits.count + (row != nil ? 1 : 0)
            let spacing = slots == nil ? (large ? 10 : 8) : CardSlots.spacing(design)
            let full = fullBox ? AtLimit.blocker(limits, now: now) : nil
            // Twin rings and Big numbers put Credits beside the limits; the bar looks, and every look at a limit, under them
            let beside = full == nil && (design == .rings || design == .numbers)
            VStack(alignment: .leading, spacing: spacing) {
              VStack(alignment: .leading, spacing: spacing) {
                if let full {
                    FullLimits.view(limits, design: design, full: full, now: now, credits: row, creditsStale: creditsStale, slots: slots)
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
