// The Overview card's values (Modules/audit_ui/UsageOverview.swift) from the facts (StatsFacts.swift). No view here.

import audit_ui
import Foundation

extension OverviewPeriod {
    var facts: FactsRange { self == .week ? .week : self == .month ? .month : .all }
    /// The card starts on the dashboard's period (24 h has no overview of its own: 7 d is the shortest).
    init(_ range: StatsRange) { self = range == .month ? .month : .week }
}

extension StatsFacts {
    /// The card's numbers for the profiles the history shows (`combined`), in the period picked.
    func overview(_ period: OverviewPeriod) -> OverviewValues {
        let r = combined.facts(period.facts)
        return OverviewValues(
            sessions: r.sessions, replies: r.replies, tokens: StatsFormat.tokens(r.tokens),
            activeDays: r.activeDays, windowDays: r.windowDays, streak: r.currentStreak, bestStreak: r.longestStreak,
            peakHour: r.peakHour, peakWeekday: r.peakWeekday,
            favourite: r.favouriteModel?.name, favouriteShare: Int(((r.favouriteModel?.share ?? 0) * 100).rounded()),
            days: combined.heatmap.map { OverviewDay(date: $0.day, column: $0.column, row: $0.row, replies: $0.replies, beforeHistory: $0.beforeHistory) },
            since: combined.oldestDay, keepDays: retentionDays)
    }
}
