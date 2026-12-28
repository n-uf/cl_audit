// Stats: the usage history's numbers for the dashboard's charts and the launcher's dashboard card, added up from the replies
// StatsScanner reads out of Claude Code's session files.

import AppKit
import audit_ui
import Combine

// MARK: - Aggregates for the charts

// (the period, a chart's bar and the shares, StatsRange, TokenBar, ShareRow and Breakdown, are audit_ui's values: StatsViews.swift)

@preconcurrency @MainActor
final class StatsModel: ObservableObject {
    // the period, picked on the dashboard and remembered between launches
    @Published var range: StatsRange = DashboardPrefs.shared.range {
        didSet { if DashboardPrefs.shared.range != range { DashboardPrefs.shared.range = range }; reload() }
    }
    @Published var loading = false
    /// The first scan has finished: until then the charts are empty because nothing was read yet, not because
    /// no profile is selected.
    @Published private(set) var loaded = false
    @Published var bars: [TokenBar] = []
    @Published var heat: [[[String: Int]]] = []     // [day row][hour] → replies per account
    @Published var heatDays: [Date] = []
    @Published var breakdown = Breakdown()
    @Published var totalTokens = 0
    @Published var totalReplies = 0
    @Published var totalCost: Double = 0        // the period at API list prices (Pricing.swift), models with a price
    @Published var unpriced = 0                 // replies of models without a published price, left out of it
    var accounts: [AccountEntry] = []
    /// Each shown profile's chart colour (ProfileLED.series over the whole list: its own, else a neutral grey), set with `accounts`.
    private(set) var series: [String: NSColor] = [:]
    var hidden: Set<String> = []            // accounts the dashboard leaves out
    private var generation = 0
    /// One scan at a time: a reload asked for while one is under way runs once it's done. On a busy Mac a scan takes
    /// longer than the dashboard's one-minute refresh, and scans started side by side each read the same files again.
    private var scanning = false
    private var again = false
    /// When the history was last asked for (the window reads it again after a minute while it can be seen).
    private(set) var asked = Date.distantPast

    func reload() {
        generation += 1
        guard StatsScanner.enabled else { again = false; clear(); return }   // Usage history off: nothing read or shown
        asked = Date()
        loading = true
        if scanning { again = true; return }
        scanning = true
        // The accounts change together with the bars (on the main thread, below): a bar for an account the
        // chart doesn't list makes Swift Charts crash.
        let all = Store.load()
        let entries = ActiveProfiles.enabled(all).filter { !hidden.contains($0.id) }, range = self.range
        let colours = ProfileLED.series(entries, among: all)
        let gen = generation
        DispatchQueue.global(qos: .utility).async {
            let replies = StatsScanner.replies(for: entries, since: range.since)
            let result = Self.aggregate(replies, range: range)
            let costs = replies.map(Pricing.cost)
            let cost = costs.compactMap { $0 }.reduce(0, +), unpriced = costs.filter { $0 == nil }.count
            DispatchQueue.main.async {
                self.scanning = false
                if self.again { self.again = false; self.reload(); return }     // asked again meanwhile: this one is out of date
                guard gen == self.generation else { return }
                self.accounts = entries
                self.series = colours
                self.bars = result.bars
                self.heat = result.heat
                self.heatDays = result.days
                self.totalTokens = result.tokens
                self.totalReplies = replies.count
                self.totalCost = cost
                self.unpriced = unpriced
                self.breakdown = Breakdown(
                    projects: self.shares(result.byProject, top: 6, palette: nil),
                    models: self.shares(result.byModel, top: 4, palette: [.purple, .blue, .pink, .green]),
                    surfaces: self.shares(result.bySurface, top: 4, palette: [.orange, .blue, .gray, .teal]))
                self.loading = false
                self.loaded = true
            }
        }
    }

    private func clear() {
        loading = false; loaded = false
        bars = []; heat = []; heatDays = []; breakdown = Breakdown()
        totalTokens = 0; totalReplies = 0; totalCost = 0; unpriced = 0
    }

    private func shares(_ dict: [String: (Int, String)], top: Int, palette: [ShareTint]?) -> [ShareRow] {
        let total = max(dict.values.map(\.0).reduce(0, +), 1)
        let sorted = dict.sorted { $0.value.0 > $1.value.0 }
        var rows = sorted.prefix(top).enumerated().map { i, kv in
            ShareRow(name: kv.key, share: Double(kv.value.0) / Double(total),
                     tint: palette.map { $0[i % $0.count] } ?? series[kv.value.1].map { .profile($0) } ?? .gray)
        }
        let rest = sorted.dropFirst(top).map(\.value.0).reduce(0, +)
        if rest > 0 { rows.append(ShareRow(name: "other", share: Double(rest) / Double(total), tint: .gray)) }
        return rows
    }

    private struct Result: Sendable {
        var bars: [TokenBar]; var heat: [[[String: Int]]]; var days: [Date]; var tokens: Int
        var byProject: [String: (Int, String)]; var byModel: [String: (Int, String)]; var bySurface: [String: (Int, String)]
    }

    private nonisolated static func aggregate(_ replies: [Reply], range: StatsRange) -> Result {
        let cal = Calendar.current
        let start = range.since
        let dayCount = range == .day ? 2 : range.days
        let days = (0..<dayCount).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        var heat = Array(repeating: Array(repeating: [String: Int](), count: 24), count: dayCount)
        var buckets: [String: [Date: Int]] = [:]
        var byProject: [String: (Int, String)] = [:], byModel: [String: (Int, String)] = [:], bySurface: [String: (Int, String)] = [:]
        var tokens = 0
        let barSince = range == .day ? Date().addingTimeInterval(-24 * 3600) : start
        for r in replies {
            let dayIndex = cal.dateComponents([.day], from: start, to: cal.startOfDay(for: r.date)).day ?? -1
            let hour = cal.component(.hour, from: r.date)
            if (0..<dayCount).contains(dayIndex) { heat[dayIndex][hour][r.account, default: 0] += 1 }
            guard r.date >= barSince else { continue }
            let bucket = range == .day
                ? cal.date(from: cal.dateComponents([.year, .month, .day, .hour], from: r.date)) ?? r.date
                : cal.startOfDay(for: r.date)
            buckets[r.account, default: [:]][bucket, default: 0] += r.tokens
            tokens += r.tokens
            byProject[r.project, default: (0, r.account)].0 += r.tokens
            byModel[r.model, default: (0, r.account)].0 += r.tokens
            bySurface[r.surface, default: (0, r.account)].0 += r.tokens
        }
        let bars = buckets.flatMap { acc, m in m.map { TokenBar(bucket: $0.key, account: acc, tokens: $0.value) } }
            .sorted { $0.bucket < $1.bucket }
        return Result(bars: bars, heat: heat, days: days, tokens: tokens,
                      byProject: byProject, byModel: byModel, bySurface: bySurface)
    }
}

// MARK: - The launcher's dashboard card

/// The last 7 days in a nutshell (tokens per day per account, totals), for the launcher's dashboard card.
/// Independent of the dashboard's own range; leaves out the accounts the dashboard hides.
@preconcurrency @MainActor
final class WeekSummary: ObservableObject {
    @Published private(set) var result = WeekValue()
    @Published private(set) var loaded = false
    private var generation = 0

    /// `wait` computes on the spot (for rendering to an image).
    func reload(hidden: Set<String>, wait: Bool = false) {
        guard StatsScanner.enabled else { generation += 1; result = WeekValue(); loaded = false; return }   // Usage history off
        let all = Store.load()
        let entries = ActiveProfiles.enabled(all).filter { !hidden.contains($0.id) }
        if wait { result = Self.compute(entries, among: all); loaded = true; return }
        generation += 1
        let gen = generation
        DispatchQueue.global(qos: .utility).async {
            let r = Self.compute(entries, among: all)
            DispatchQueue.main.async {
                guard gen == self.generation else { return }
                self.result = r
                self.loaded = true
            }
        }
    }

    nonisolated static func compute(_ entries: [AccountEntry], among all: [AccountEntry]) -> WeekValue {
        let since = StatsRange.week.since
        let replies = StatsScanner.replies(for: entries, since: since)
        let cal = Calendar.current
        var byDay: [Date: [String: Int]] = [:]
        for r in replies { byDay[cal.startOfDay(for: r.date), default: [:]][r.account, default: 0] += r.tokens }
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: since) }.map { d -> WeekValue.Day in
            let m = byDay[d] ?? [:]
            let parts = entries.map { WeekValue.Part(account: $0.id, tokens: m[$0.id] ?? 0) }.filter { $0.tokens > 0 }
            return WeekValue.Day(id: d, parts: parts, total: parts.reduce(0) { $0 + $1.tokens })
        }
        let colors = ProfileLED.series(entries, among: all)             // each profile's own, else a neutral grey
        return WeekValue(days: days, replies: replies.count, tokens: days.reduce(0) { $0 + $1.total }, colors: colors)
    }
}

extension DashboardCard {
    /// The launcher's way to the dashboard (audit_ui's card: StatsViews.swift).
    init(week: WeekSummary, open: @escaping () -> Void) {
        let prefs = DashboardPrefs.shared
        self.init(live: LiveValue([week, prefs]) { !prefs.history ? .off : week.loaded ? .read(week.result) : .reading(week.result) }, open: open)
    }
}
