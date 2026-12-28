// The dashboard's "Usage history", the app's side: what audit_ui's charts (StatsViews.swift) show of the history as read (Stats.swift),
// and what their keys do.

import AppKit
import audit_ui
import Combine

/// What the history keeps while it shows: the Overview card's facts and the Limit card's jumps. Asked for only while their card is
/// shown (never by the agent).
@preconcurrency @MainActor
final class StatsSectionState: ObservableObject {
    let facts = StatsFactsModel()
    /// For the profile a card's jump line named, else the one it showed, else the first shown.
    let limit = LimitStepsModel()
    private var changes: [AnyCancellable] = []

    init() {
        changes = [facts.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
                   limit.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }]
    }
}

extension StatsSection {
    init(stats: StatsModel) {
        let prefs = DashboardPrefs.shared, focus = LimitFocus.shared
        func state(_ o: LiveOwner) -> StatsSectionState { o.object as! StatsSectionState }
        self.init(
            live: LiveValue([stats, prefs, focus]) { Self.value(stats, prefs) },
            owner: LiveOwner(StatsSectionState()),
            overview: { o, period in
                let f = state(o).facts
                return OverviewFacts(values: f.loaded ? f.facts.overview(period) : nil, who: Self.whose(f))
            },
            limit: { o in
                let l = state(o).limit
                return LimitStepsValue(profile: l.profile, choices: l.choices, profileID: l.profileID, rows: l.rows, selected: l.selected,
                                       loading: l.loading, reveal: l.reveal, request: focus.request?.id)
            },
            actions: { o in
                let s = state(o)
                return StatsActions(
                    setRange: { stats.range = $0 },
                    setShown: { c in
                        if prefs.showOverview != c.overview { prefs.showOverview = c.overview }
                        if prefs.showLimit != c.limit { prefs.showLimit = c.limit }
                        if prefs.showHeatmap != c.heatmap { prefs.showHeatmap = c.heatmap }
                        if prefs.showTokens != c.tokens { prefs.showTokens = c.tokens }
                        if prefs.showShares != c.shares { prefs.showShares = c.shares }
                    },
                    // the period as a CSV file (Export.swift)
                    export: { UsageExport.run(range: stats.range, entries: stats.accounts) },
                    // read only while the card is shown (the files' digests make a read after the first cheap)
                    readOverview: { if prefs.history && prefs.showOverview { s.facts.reload(hidden: stats.hidden) } },
                    // for the profile asked for; a read already under way for the same is not started again
                    readLimit: { if prefs.history && prefs.showLimit { s.limit.reload(entries: stats.accounts, accountsLoaded: stats.loaded, request: focus.request) } },
                    selectJump: { s.limit.selected = $0 },
                    chooseProfile: { s.limit.choose($0, entries: stats.accounts, accountsLoaded: stats.loaded) })
            })
    }

    private static func value(_ stats: StatsModel, _ prefs: DashboardPrefs) -> StatsValue {
        StatsValue(
            loaded: stats.loaded, loading: stats.loading, range: stats.range, remembered: prefs.range,
            shown: ShownCharts(overview: prefs.showOverview, limit: prefs.showLimit, heatmap: prefs.showHeatmap, tokens: prefs.showTokens, shares: prefs.showShares),
            replies: stats.totalReplies, tokens: stats.totalTokens, cost: stats.totalCost > 0 ? Pricing.words(stats.totalCost) : nil,
            costHelp: "≈ cost: an estimate at Anthropic's API list prices (\(Pricing.asOf)), not your bill. Use on a Pro, Max, Ultra or Team plan is paid for by the plan; this is what the same tokens would cost on the API."
                + (stats.unpriced > 0 ? " \(stats.unpriced.formatted()) replies of models without a published price are left out." : ""),
            profiles: profiles(stats.accounts, series: stats.series), bars: stats.bars, heat: stats.heat, heatDays: stats.heatDays, breakdown: stats.breakdown)
    }

    static func profiles(_ entries: [AccountEntry], series: [String: NSColor]) -> [ChartProfile] {
        entries.map { ChartProfile(id: $0.id, name: $0.name, light: ProfileLED.lamp($0.ownColor).color, series: series[$0.id] ?? .systemGray) }
    }

    /// Whose numbers the Overview shows: the profiles the keys above leave on, counted among the profiles there are (a hidden id
    /// of a profile that was removed leaves none out).
    private static func whose(_ facts: StatsFactsModel) -> String {
        let n = facts.shown.count, all = facts.existing
        return n == 0 || n >= all ? "All profiles" : n == 1 ? facts.shown[0] : "\(n) of \(all) profiles"
    }
}
