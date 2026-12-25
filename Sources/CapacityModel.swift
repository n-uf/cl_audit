// Capacity, all of it at once: the accounts, the totals, the pace, the timeline and this month's spend, worked out from the
// profiles' values and the person's prefs at one moment. Pure; `inputs(_:)` below gathers the values from the Mac (the one
// place Capacity touches the app's own records), and the checks pass made-up ones.

import Foundation
import ProfileCore

extension Capacity {
    /// Everything the capacity screens show.
    struct Model: Equatable {
        var at: Date
        var compared: ComparedPlan
        /// One line per account, in profile order (accounts left out of the totals included, with their reason).
        var lines: [Line]
        var totals: Totals
        /// Nil: the history is too short to say what you use.
        var pace: Pace?
        var timeline: Timeline
        var spend: Spend
        /// There are profiles, and every one is disabled: no line, and not for want of a profile.
        var allDisabled = false

        /// The line of an account.
        func line(_ key: String) -> Line? { lines.first { $0.key == key } }
        /// The accounts that count, in profile order.
        var counted: [Line] { lines.filter(\.counted) }
    }

    /// The model for the enabled ones of these profiles at `now`. `days`: how far the timeline looks. `all`: the disabled ones too
    /// (Settings ▸ Billing's list, and what the subscription register is told).
    static func model(_ inputs: [ProfileInput], prefs: CapacityPrefs = CapacityPrefs(), now: Date = Date(), days: Int = 7,
                      calendar: Calendar = .current, all: Bool = false) -> Model {
        let used = all ? inputs : inputs.filter(\.enabled)
        let l = lines(used, prefs: prefs, now: now, calendar: calendar)
        let p = pace(l, now: now)
        return Model(at: now, compared: prefs.compared, lines: l, totals: totals(l), pace: p,
                     timeline: timeline(l, pace: p, now: now, days: days, calendar: calendar), spend: spend(l, now: now, calendar: calendar),
                     allDisabled: used.isEmpty && !inputs.isEmpty)
    }

    // MARK: from the Mac

    /// The profiles' values from the app's own records: each folder's account and plan (Claude Code's .claude.json, through
    /// ClaudeFiles), its saved status record and its limit history. The three readers are seams for the checks. Reads files
    /// (the history of a profile not yet in memory is read once): not for a view's body.
    static func inputs(_ entries: [AccountEntry],
                       record: (AccountEntry) -> ClaudeFiles.Record? = { Account.record(configDir: $0.configDir) },
                       status: (String) -> StatusRecord? = { Store.status($0) },
                       history: (String) -> [LimitSnapshot] = { LimitHistory.load($0) }) -> [ProfileInput] {
        entries.map { e in
            let r = record(e)
            return ProfileInput(id: e.id, name: e.name, seat: r?.seat ?? e.seat, plan: r.flatMap { PlanFacts($0) }, status: status(e.id),
                                history: history(e.id), enabled: e.enabled)
        }
    }
}
