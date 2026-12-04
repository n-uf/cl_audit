// The dashboard's "Usage history": when you use Claude (heatmap), tokens per day, and where they go.

import audit_ui
import Charts
import cl_ui
import SwiftUI

enum StatsFormat {
    static func tokens(_ n: Int) -> String {
        let d = Double(n)
        return d >= 1e9 ? String(format: "%.1fB", d / 1e9) : d >= 1e6 ? String(format: "%.1fM", d / 1e6)
            : d >= 1e3 ? String(format: "%.0fK", d / 1e3) : "\(n)"
    }
}

struct StatsSection: View {
    @ObservedObject var stats: StatsModel
    @ObservedObject private var prefs = DashboardPrefs.shared
    @Environment(\.face) private var face
    // the Overview card's facts: this view owns them, and asks for them only while the card is shown (never the agent)
    @StateObject private var facts = StatsFactsModel()
    @State private var overviewPeriod = OverviewPeriod.month
    // the Limit card's jumps: asked for only while the card is shown, for the profile a card's jump line named
    @StateObject private var limit = LimitStepsModel()
    @ObservedObject private var limitFocus = LimitFocus.shared

    var names: [String: String] { Dictionary(uniqueKeysWithValues: stats.accounts.map { ($0.id, $0.name) }) }

    private var title: some View {
        HStack(spacing: 8) {
            Text("Usage history").font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text).fixedSize()
            if stats.loading { ProgressView().controlSize(.small) }
        }
    }

    /// Which charts to show (kept between launches): a key each, latched while shown.
    private var chartKeys: some View {
        HStack(spacing: 6) {
            ForEach(0..<5, id: \.self) { i in
                // (in the order the cards are drawn)
                let (name, on): (String, Bool) = [("Overview", prefs.showOverview), ("Limit", prefs.showLimit),
                                                  ("When you use Claude", prefs.showHeatmap),
                                                  (stats.range == .day ? "Tokens per hour" : "Tokens per day", prefs.showTokens),
                                                  ("Where it goes", prefs.showShares)][i]
                Button {
                    switch i {
                    case 0: prefs.showOverview.toggle()
                    case 1: prefs.showLimit.toggle()
                    case 2: prefs.showHeatmap.toggle()
                    case 3: prefs.showTokens.toggle()
                    default: prefs.showShares.toggle()
                    }
                } label: { KeyLook(latched: on, height: 22, hPad: 10) { Text(name) } }
                .buttonStyle(PressableKey())
            }
        }
        .fixedSize()
    }

    /// Replies and tokens in the period: black glass (on Silver too), like the site.
    private var totals: some View {
        Group {
            if stats.loaded {
                // the cost at API list prices, when there's anything to price; the words say it's not a bill
                let cost = stats.totalCost > 0 ? " · ≈ \(Pricing.words(stats.totalCost)) at list prices" : ""
                ViewThatFits(in: .horizontal) {
                    DisplayWindow(text: "\(stats.totalReplies.formatted()) replies",
                                  dim: "· \(StatsFormat.tokens(stats.totalTokens)) tokens" + cost, black: true)
                    DisplayWindow(text: "\(stats.totalReplies.formatted()) replies",
                                  dim: stats.totalCost > 0 ? "· ≈ \(Pricing.words(stats.totalCost))" : "· \(StatsFormat.tokens(stats.totalTokens)) tokens",
                                  black: true)
                }
                .help(costHelp)
            } else {
                DisplayWindow(text: "Reading…", dim: "session files", black: true)
            }
        }
    }

    private var costHelp: String {
        "≈ cost: an estimate at Anthropic's API list prices (\(Pricing.asOf)), not your bill. Use on a Pro, Max, Ultra or Team plan is paid for by the plan; this is what the same tokens would cost on the API."
            + (stats.unpriced > 0 ? " \(stats.unpriced.formatted()) replies of models without a published price are left out." : "")
    }

    private var period: some View {
        KeyPicker(options: StatsRange.allCases, selection: $stats.range) { $0.title }.fixedSize()
    }

    /// The period as a CSV file (Export.swift).
    private var exportKey: some View {
        Button { UsageExport.run(range: stats.range, entries: stats.accounts) } label: {
            KeyLook(height: 22, hPad: 9) {
                HStack(spacing: 4) { Image(systemName: "square.and.arrow.down").font(.system(size: 10, weight: .semibold)); Text("CSV") }
            }
        }
        .buttonStyle(PressableKey())
        .fixedSize()
        .disabled(!stats.loaded || stats.accounts.isEmpty)
        .help("Export this period as a CSV file: one row per day, profile and model, with each kind of token")
    }

    var body: some View {
        ScrollViewReader { proxy in
            content.onChange(of: limit.reveal) { _ in
                // a jump line asked for the Limit card, and it has its rows now: scroll to it (the first time, with the key off, too)
                DispatchQueue.main.async { withAnimation { proxy.scrollTo(LimitFocus.anchor, anchor: .top) } }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            // one line: the title, which charts to show, the totals, the period and the export; two lines when narrow
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; chartKeys; Spacer(minLength: 8); totals; period; exportKey }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) { title; Spacer(minLength: 8); totals; period; exportKey }
                    chartKeys
                }
            }
            if !prefs.showOverview && !prefs.showLimit && !prefs.showHeatmap && !prefs.showTokens && !prefs.showShares {
                Text("All charts are hidden; pick one above.").font(.callout).foregroundStyle(face.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                    .faceWindow(radius: 6)
            }
            if prefs.showOverview {
                UsageOverviewCard(values: facts.loaded ? facts.facts.overview(overviewPeriod) : nil, who: whose, period: $overviewPeriod)
            }
            // the week's jumps and what likely ran (the card's jump line opens it at its jump)
            if prefs.showLimit {
                LimitHistoryCard(profile: limit.profile, profiles: limit.choices, profileID: limit.profileID, rows: limit.rows,
                                 selected: limit.selected, loading: limit.loading, select: { limit.selected = $0 },
                                 choose: { limit.choose($0, entries: stats.accounts, accountsLoaded: stats.loaded) })
                    .id(LimitFocus.anchor)
            }
            if prefs.showHeatmap {
            ChartCard(title: "When you use Claude", note: "replies per hour · colour mixes the accounts") {
                Heatmap(stats: stats)
            }
            }
            if prefs.showTokens {
            ChartCard(title: stats.range == .day ? "Tokens per hour" : "Tokens per day",
                      note: "input + cache writes + output · cache reads not counted") {
                TokenChart(stats: stats, names: names)
            }
            }
            if prefs.showShares {
            ChartCard(title: "Where it goes", note: "share of tokens in the period", screen: false) {
                HStack(alignment: .top, spacing: 18) {
                    ShareList(title: "By project", rows: stats.breakdown.projects)
                    ShareList(title: "By model", rows: stats.breakdown.models)
                    ShareList(title: "By surface", rows: stats.breakdown.surfaces)
                }
            }
            }
            HStack(spacing: 14) {
                StatsLegend(entries: stats.accounts, color: stats.color)
                Spacer()
                Text("From the session files on this Mac (terminal, desktop Code tab, VS Code, SDK apps). ≈ cost: at API list prices, not your bill.")
                    .help(costHelp)
            }
            .font(.caption).foregroundStyle(face.muted)
        }
        // the period is remembered between launches
        .onAppear { if stats.range != prefs.range { stats.range = prefs.range }; overviewPeriod = OverviewPeriod(stats.range); reloadFacts(); reloadLimit() }
        .onChange(of: prefs.range) { r in if stats.range != r { stats.range = r } }
        .onChange(of: stats.range) { overviewPeriod = OverviewPeriod($0) }
        .onChange(of: stats.loading) { if !$0 { reloadFacts(); reloadLimit() } }   // each time the history was read again (a minute, a profile key)
        .onChange(of: prefs.showOverview) { if $0 { reloadFacts() } }
        .onChange(of: prefs.showLimit) { if $0 { reloadLimit() } }
        .onChange(of: limitFocus.request) { if $0 != nil { reloadLimit() } }       // (a request taken is none: nothing to read)
    }

    /// The Overview's facts are read only while the card is shown (the files' digests make a read after the first cheap).
    private func reloadFacts() { if prefs.history && prefs.showOverview { facts.reload(hidden: stats.hidden) } }

    /// The Limit card's jumps are read only while the card is shown, for the profile asked for (else the one it showed, else
    /// the first shown); a read already under way for the same is not started again.
    private func reloadLimit() {
        if prefs.history && prefs.showLimit { limit.reload(entries: stats.accounts, accountsLoaded: stats.loaded, request: limitFocus.request) }
    }

    /// Whose numbers the Overview shows: the profiles the keys above leave on, counted among the profiles there are (a hidden id
    /// of a profile that was removed leaves none out).
    private var whose: String {
        let n = facts.shown.count, all = facts.existing
        return n == 0 || n >= all ? "All profiles" : n == 1 ? facts.shown[0] : "\(n) of \(all) profiles"
    }
}

/// The charts' legend: each shown profile's own light and name; a profile with no colour of its own (its light unlit)
/// also gets a swatch of its grey in the charts, so its series is told by name.
struct StatsLegend: View {
    let entries: [AccountEntry]
    let color: (String) -> Color
    @Environment(\.face) private var face

    var body: some View {
        HStack(spacing: 14) {
            ForEach(entries) { e in
                HStack(spacing: 6) {
                    ProfileLED(color: e.ownColor)
                    if e.ownColor == nil {
                        RoundedRectangle(cornerRadius: 1.5).fill(color(e.id)).frame(width: 10, height: 6)
                            .help("\(e.name)'s grey in the charts")
                    }
                    Text(e.name).foregroundStyle(face.soft)
                }
            }
        }
    }
}

/// Days × hours; each cell's colour mixes the accounts by their share of that hour's replies,
/// its strength follows the number of replies.
struct Heatmap: View {
    @ObservedObject var stats: StatsModel
    @Environment(\.face) private var face

    var body: some View {
        let rows = stats.heat.count
        let cellH: CGFloat = rows > 10 ? 9 : 20
        let maxCount = max(stats.heat.flatMap { $0 }.map { $0.values.reduce(0, +) }.max() ?? 1, 1)
        let df: DateFormatter = { let f = DateFormatter(); f.dateFormat = rows > 10 ? "d MMM" : "EEE d"; return f }()
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Text("").frame(width: 54)
                GeometryReader { g in
                    ForEach([0, 3, 6, 9, 12, 15, 18, 21], id: \.self) { h in
                        Text(String(format: "%02d", h)).font(.system(size: 9.5)).foregroundStyle(.secondary)
                            .position(x: g.size.width * (CGFloat(h) + 0.5) / 24, y: 6)
                    }
                }
                .frame(height: 12)
            }
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 0) {
                    Text(r < stats.heatDays.count ? df.string(from: stats.heatDays[r]) : "")
                        .font(.system(size: rows > 10 ? 8.5 : 10.5)).foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .leading)
                    Canvas { ctx, size in
                        let w = size.width / 24
                        for h in 0..<24 {
                            let counts = stats.heat[r][h]
                            let total = counts.values.reduce(0, +)
                            let rect = CGRect(x: CGFloat(h) * w + 1.5, y: 1, width: w - 3, height: size.height - 2)
                            let path = Path(roundedRect: rect, cornerRadius: min(4, rect.height / 3))
                            ctx.fill(path, with: .color(face.light ? Color.black(0.06) : Color.white(0.05)))
                            guard total > 0 else { continue }
                            ctx.fill(path, with: .color(mix(counts).opacity(0.18 + 0.82 * min(1, Double(total) / Double(maxCount)))))
                        }
                    }
                    .frame(height: cellH)
                }
            }
        }
    }

    /// The accounts' colours averaged by their reply counts.
    func mix(_ counts: [String: Int]) -> Color {
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for (acc, c) in counts {
            guard let ns = NSColor(stats.color(acc)).usingColorSpace(.sRGB) else { continue }
            r += ns.redComponent * Double(c); g += ns.greenComponent * Double(c); b += ns.blueComponent * Double(c); n += Double(c)
        }
        return n > 0 ? Color(.sRGB, red: r / n, green: g / n, blue: b / n) : .gray
    }
}

struct TokenChart: View {
    @ObservedObject var stats: StatsModel
    let names: [String: String]

    var body: some View {
        let ids = stats.accounts.map(\.id)
        let known = Set(ids), rank = ProfileOrder.ranks(ids)
        // stacked in profile order, the first profile at the bottom of each bar
        let bars = stats.bars.filter { known.contains($0.account) }
            .sorted { ($0.bucket, rank[$0.account] ?? 0) < ($1.bucket, rank[$1.account] ?? 0) }
        if ids.isEmpty {
            Text(stats.loaded ? "No profile selected" : "Reading the session files…").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 190)
        } else {
            chart(bars, ids: ids)
        }
    }

    func chart(_ bars: [TokenBar], ids: [String]) -> some View {
        Chart(bars) { b in
            BarMark(x: .value("Time", b.bucket, unit: stats.range == .day ? .hour : .day),
                    y: .value("Tokens", b.tokens))
                .foregroundStyle(by: .value("Account", names[b.account] ?? b.account))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(domain: ids.map { names[$0] ?? $0 }, range: ids.map { stats.color($0) })
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks { v in
                AxisGridLine()
                AxisValueLabel { if let n = v.as(Int.self) { Text(StatsFormat.tokens(n)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: stats.range == .month ? 10 : 8)) { _ in
                AxisGridLine()
                AxisValueLabel(format: stats.range == .day ? .dateTime.hour() : .dateTime.weekday(.abbreviated).day())
            }
        }
        .frame(height: 190)
        .overlay {
            if bars.isEmpty && !stats.loading {
                Text("No Claude Code activity in this period").font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct ShareList: View {
    let title: String
    let rows: [ShareRow]
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Printed(text: title, size: 9)
            if rows.isEmpty { Text("–").foregroundStyle(.secondary) }
            ForEach(rows) { r in
                HStack(spacing: 8) {
                    Text(r.name).font(.caption).lineLimit(1).frame(width: 110, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            // a meter sunk into the plate
                            RoundedRectangle(cornerRadius: 2).fill(face.meterOff)
                            RoundedRectangle(cornerRadius: 1.5).fill(r.color.opacity(0.9)).frame(width: max(4, g.size.width * r.share))
                                .padding(1)
                        }
                    }
                    .frame(height: 8)
                    Text("\(Int((r.share * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
