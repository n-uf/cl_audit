// audit_ui · the dashboard's "Usage history": when you use Claude (heatmap), tokens per day, and where they go; and the launcher's card
// that opens it. The numbers, the period and which charts show are the app's (Sources/Stats.swift, Sources/StatsView.swift).
import AppKit
import Charts
import CLUI
import SwiftUI

// MARK: - Values

/// The period the charts show.
public enum StatsRange: String, CaseIterable, Identifiable, Sendable {
    case day, week, month
    public var id: String { rawValue }
    public var title: String { self == .day ? "24 h" : self == .week ? "7 d" : "30 d" }
    public var days: Int { self == .day ? 1 : self == .week ? 7 : 30 }
    /// The first moment shown: midnight `days - 1` days ago (24 h shows today and yesterday by hour).
    public var since: Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return cal.date(byAdding: .day, value: self == .day ? -1 : -(days - 1), to: today) ?? today
    }
}

public enum StatsFormat {
    public static func tokens(_ n: Int) -> String {
        let d = Double(n)
        return d >= 1e9 ? String(format: "%.1fB", d / 1e9) : d >= 1e6 ? String(format: "%.1fM", d / 1e6)
            : d >= 1e3 ? String(format: "%.0fK", d / 1e3) : "\(n)"
    }
}

/// A profile's tokens in one bucket of the chart.
public struct TokenBar: Equatable, Sendable {
    public let bucket: Date          // day (or hour for 24 h)
    public let account: String
    public let tokens: Int
    public init(bucket: Date, account: String, tokens: Int) { self.bucket = bucket; self.account = account; self.tokens = tokens }
}

/// A share's colour: a profile's, or one of the charts' own.
public enum ShareTint: Equatable {
    case profile(NSColor), purple, blue, pink, green, orange, teal, gray
    var color: Color {
        switch self {
        case .profile(let c): return Color(nsColor: c)
        case .purple: return .purple
        case .blue: return .blue
        case .pink: return .pink
        case .green: return .green
        case .orange: return .orange
        case .teal: return .teal
        case .gray: return .gray
        }
    }
}

public struct ShareRow: Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let share: Double         // 0…1 of the tokens in the range
    public let tint: ShareTint
    public init(name: String, share: Double, tint: ShareTint) { self.name = name; self.share = share; self.tint = tint }
}

public struct Breakdown: Equatable {
    public var projects: [ShareRow]
    public var models: [ShareRow]
    public var surfaces: [ShareRow]
    public init(projects: [ShareRow] = [], models: [ShareRow] = [], surfaces: [ShareRow] = []) { self.projects = projects; self.models = models; self.surfaces = surfaces }
}

/// A profile in the charts: its own light (nil: none of its own) and its series' colour.
public struct ChartProfile: Equatable, Identifiable {
    public let id: String, name: String, light: NSColor?, series: NSColor
    public init(id: String, name: String, light: NSColor?, series: NSColor) { self.id = id; self.name = name; self.light = light; self.series = series }
}

/// The charts to show, a key each.
public struct ShownCharts: Equatable {
    public var overview: Bool, limit: Bool, heatmap: Bool, tokens: Bool, shares: Bool
    public init(overview: Bool, limit: Bool, heatmap: Bool, tokens: Bool, shares: Bool) {
        self.overview = overview; self.limit = limit; self.heatmap = heatmap; self.tokens = tokens; self.shares = shares
    }
    var none: Bool { !overview && !limit && !heatmap && !tokens && !shares }
}

/// The history in the period, as read last.
public struct StatsValue: Equatable {
    /// The first read has finished: until then the charts are empty because nothing was read yet, not because no profile is selected.
    public var loaded: Bool
    public var loading: Bool
    public var range: StatsRange
    /// The period remembered between launches: the charts follow it when it changes elsewhere.
    public var remembered: StatsRange
    public var shown: ShownCharts
    public var replies: Int
    public var tokens: Int
    /// The cost at list prices ("$12.40"); nil: nothing to price. `costHelp`: what it is, and isn't.
    public var cost: String?
    public var costHelp: String
    public var profiles: [ChartProfile]
    public var bars: [TokenBar]
    /// [day row][hour] → replies per profile, and each row's day.
    public var heat: [[[String: Int]]]
    public var heatDays: [Date]
    public var breakdown: Breakdown

    public init(loaded: Bool, loading: Bool, range: StatsRange, remembered: StatsRange, shown: ShownCharts, replies: Int, tokens: Int, cost: String?,
                costHelp: String, profiles: [ChartProfile], bars: [TokenBar], heat: [[[String: Int]]], heatDays: [Date], breakdown: Breakdown) {
        self.loaded = loaded; self.loading = loading; self.range = range; self.remembered = remembered; self.shown = shown; self.replies = replies
        self.tokens = tokens; self.cost = cost; self.costHelp = costHelp; self.profiles = profiles; self.bars = bars; self.heat = heat
        self.heatDays = heatDays; self.breakdown = breakdown
    }

    func color(_ profile: String) -> Color { profiles.first { $0.id == profile }.map { Color(nsColor: $0.series) } ?? .gray }
}

/// The Limit card's jumps, and which one is asked for.
public struct LimitStepsValue: Equatable {
    public var profile: String
    public var choices: [LimitProfileChoice]
    public var profileID: String?
    public var rows: [LimitStepRow]
    public var selected: String?
    public var loading: Bool
    /// A jump line asked for the card, and it has its rows now: the history scrolls to it.
    public var reveal: UUID?
    /// A jump line's request still to be shown.
    public var request: UUID?
    public init(profile: String, choices: [LimitProfileChoice], profileID: String?, rows: [LimitStepRow], selected: String?, loading: Bool, reveal: UUID?, request: UUID?) {
        self.profile = profile; self.choices = choices; self.profileID = profileID; self.rows = rows; self.selected = selected
        self.loading = loading; self.reveal = reveal; self.request = request
    }
}

/// The Overview card's numbers for a period (nil: still read), and whose they are.
public struct OverviewFacts: Equatable {
    public var values: OverviewValues?
    public var who: String
    public init(values: OverviewValues?, who: String) { self.values = values; self.who = who }
}

public struct StatsActions {
    let setRange: (StatsRange) -> Void
    let setShown: (ShownCharts) -> Void
    let export: () -> Void
    /// Reads the Overview's facts, and the Limit card's jumps, while each is shown.
    let readOverview: () -> Void
    let readLimit: () -> Void
    let selectJump: (String) -> Void
    let chooseProfile: (String) -> Void
    public init(setRange: @escaping (StatsRange) -> Void, setShown: @escaping (ShownCharts) -> Void, export: @escaping () -> Void, readOverview: @escaping () -> Void,
                readLimit: @escaping () -> Void, selectJump: @escaping (String) -> Void, chooseProfile: @escaping (String) -> Void) {
        self.setRange = setRange; self.setShown = setShown; self.export = export; self.readOverview = readOverview; self.readLimit = readLimit
        self.selectJump = selectJump; self.chooseProfile = chooseProfile
    }
}

// MARK: - The history

public struct StatsSection: View {
    @ObservedObject var live: LiveValue<StatsValue>
    /// The Overview's facts and the Limit card's jumps: this view keeps them, and asks for them only while their card is shown.
    @StateObject private var owner: LiveOwner
    let overview: (LiveOwner, OverviewPeriod) -> OverviewFacts
    let limit: (LiveOwner) -> LimitStepsValue
    let actions: (LiveOwner) -> StatsActions
    @Environment(\.face) private var face
    @State private var overviewPeriod = OverviewPeriod.month
    /// Where the history scrolls to: the Limit card's id.
    private static let limitAnchor = "limit-history"

    public init(live: LiveValue<StatsValue>, owner: @autoclosure @escaping () -> LiveOwner, overview: @escaping (LiveOwner, OverviewPeriod) -> OverviewFacts,
                limit: @escaping (LiveOwner) -> LimitStepsValue, actions: @escaping (LiveOwner) -> StatsActions) {
        self.live = live; self._owner = StateObject(wrappedValue: owner()); self.overview = overview; self.limit = limit; self.actions = actions
    }

    public var body: some View {
        let v = live.value, limit = limit(owner), actions = actions(owner)
        ScrollViewReader { proxy in
            content(v, limit, actions).onChange(of: limit.reveal) { _ in
                // a jump line asked for the Limit card, and it has its rows now: scroll to it (the first time, with the key off, too)
                DispatchQueue.main.async { withAnimation { proxy.scrollTo(Self.limitAnchor, anchor: .top) } }
            }
        }
    }

    private func title(_ v: StatsValue) -> some View {
        HStack(spacing: 8) {
            Text("Usage history").font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text).fixedSize()
            if v.loading { ProgressView().controlSize(.small) }
        }
    }

    /// Which charts to show (kept between launches): a key each, latched while shown.
    private func chartKeys(_ v: StatsValue, _ set: @escaping (ShownCharts) -> Void) -> some View {
        HStack(spacing: 6) {
            // (in the order the cards are drawn)
            chartKey("Overview", \.overview, v.shown, set)
            chartKey("Limit", \.limit, v.shown, set)
            chartKey("When you use Claude", \.heatmap, v.shown, set)
            chartKey(v.range == .day ? "Tokens per hour" : "Tokens per day", \.tokens, v.shown, set)
            chartKey("Where it goes", \.shares, v.shown, set)
        }
        .fixedSize()
    }

    private func chartKey(_ name: String, _ path: WritableKeyPath<ShownCharts, Bool>, _ shown: ShownCharts, _ set: @escaping (ShownCharts) -> Void) -> some View {
        Button { var s = shown; s[keyPath: path].toggle(); set(s) } label: { KeyLook(latched: shown[keyPath: path], height: 22, hPad: 10) { Text(name) } }
            .buttonStyle(PressableKey())
    }

    /// Replies and tokens in the period: black glass (on Silver too), like the site.
    private func totals(_ v: StatsValue) -> some View {
        Group {
            if v.loaded {
                // the cost at API list prices, when there's anything to price; the words say it's not a bill
                let cost = v.cost.map { " · ≈ \($0) at list prices" } ?? "", replies = "\(v.replies.formatted()) replies"
                ViewThatFits(in: .horizontal) {
                    DisplayWindow(text: replies, dim: "· \(StatsFormat.tokens(v.tokens)) tokens" + cost, black: true)
                    DisplayWindow(text: replies, dim: v.cost.map { "· ≈ \($0)" } ?? "· \(StatsFormat.tokens(v.tokens)) tokens", black: true)
                }
                .help(v.costHelp)
            } else {
                DisplayWindow(text: "Reading…", dim: "session files", black: true)
            }
        }
    }

    private func period(_ v: StatsValue, _ set: @escaping (StatsRange) -> Void) -> some View {
        KeyPicker(options: StatsRange.allCases, selection: Binding(get: { v.range }, set: { set($0) })) { $0.title }.fixedSize()
    }

    /// The period as a CSV file.
    private func exportKey(_ v: StatsValue, _ export: @escaping () -> Void) -> some View {
        Button(action: export) {
            KeyLook(height: 22, hPad: 9) {
                HStack(spacing: 4) { Image(systemName: "square.and.arrow.down").font(.system(size: 10, weight: .semibold)); Text("CSV") }
            }
        }
        .buttonStyle(PressableKey())
        .fixedSize()
        .disabled(!v.loaded || v.profiles.isEmpty)
        .help("Export this period as a CSV file: one row per day, profile and model, with each kind of token")
    }

    private func content(_ v: StatsValue, _ limit: LimitStepsValue, _ actions: StatsActions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // one line: the title, which charts to show, the totals, the period and the export; two lines when narrow
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    title(v); chartKeys(v, actions.setShown); Spacer(minLength: 8); totals(v); period(v, actions.setRange); exportKey(v, actions.export)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) { title(v); Spacer(minLength: 8); totals(v); period(v, actions.setRange); exportKey(v, actions.export) }
                    chartKeys(v, actions.setShown)
                }
            }
            if v.shown.none {
                Text("All charts are hidden; pick one above.").font(.callout).foregroundStyle(face.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                    .faceWindow(radius: 6)
            }
            if v.shown.overview {
                let o = overview(owner, overviewPeriod)
                UsageOverviewCard(values: o.values, who: o.who, period: $overviewPeriod)
            }
            // the week's jumps and what likely ran (the card's jump line opens it at its jump)
            if v.shown.limit {
                LimitHistoryCard(profile: limit.profile, profiles: limit.choices, profileID: limit.profileID, rows: limit.rows,
                                 selected: limit.selected, loading: limit.loading, select: actions.selectJump, choose: actions.chooseProfile)
                    .id(Self.limitAnchor)
            }
            if v.shown.heatmap {
                ChartCard(title: "When you use Claude", note: "replies per hour · colour mixes the accounts") { Heatmap(value: v) }
            }
            if v.shown.tokens {
                ChartCard(title: v.range == .day ? "Tokens per hour" : "Tokens per day",
                          note: "input + cache writes + output · cache reads not counted") { TokenChart(value: v) }
            }
            if v.shown.shares {
                ChartCard(title: "Where it goes", note: "share of tokens in the period", screen: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ShareList(title: "By project", rows: v.breakdown.projects)
                        ShareList(title: "By model", rows: v.breakdown.models)
                        ShareList(title: "By surface", rows: v.breakdown.surfaces)
                    }
                }
            }
            HStack(spacing: 14) {
                StatsLegend(profiles: v.profiles)
                Spacer()
                Text("From the session files on this Mac (terminal, desktop Code tab, VS Code, SDK apps). ≈ cost: at API list prices, not your bill.")
                    .help(v.costHelp)
            }
            .font(.caption).foregroundStyle(face.muted)
        }
        // the period is remembered between launches
        .onAppear {
            if v.range != v.remembered { actions.setRange(v.remembered) }
            overviewPeriod = OverviewPeriod(v.remembered); actions.readOverview(); actions.readLimit()
        }
        .onChange(of: v.remembered) { r in if live.value.range != r { actions.setRange(r) } }
        .onChange(of: v.range) { overviewPeriod = OverviewPeriod($0) }
        .onChange(of: v.loading) { if !$0 { actions.readOverview(); actions.readLimit() } }   // each time the history was read again (a minute, a profile key)
        .onChange(of: v.shown.overview) { if $0 { actions.readOverview() } }
        .onChange(of: v.shown.limit) { if $0 { actions.readLimit() } }
        .onChange(of: limit.request) { if $0 != nil { actions.readLimit() } }       // (a request taken is none: nothing to read)
    }
}

extension OverviewPeriod {
    /// The card starts on the dashboard's period (24 h has no overview of its own: 7 d is the shortest).
    init(_ range: StatsRange) { self = range == .month ? .month : .week }
}

/// The charts' legend: each shown profile's own light and name; a profile with no colour of its own (its light unlit)
/// also gets a swatch of its grey in the charts, so its series is told by name.
struct StatsLegend: View {
    let profiles: [ChartProfile]
    @Environment(\.face) private var face

    var body: some View {
        HStack(spacing: 14) {
            ForEach(profiles) { p in
                HStack(spacing: 6) {
                    ProfileLED(light: p.light)
                    if p.light == nil {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(nsColor: p.series)).frame(width: 10, height: 6)
                            .help("\(p.name)'s grey in the charts")
                    }
                    Text(p.name).foregroundStyle(face.soft)
                }
            }
        }
    }
}

/// Days × hours; each cell's colour mixes the accounts by their share of that hour's replies,
/// its strength follows the number of replies.
struct Heatmap: View {
    let value: StatsValue
    @Environment(\.face) private var face

    var body: some View {
        let rows = value.heat.count
        let cellH: CGFloat = rows > 10 ? 9 : 20
        let maxCount = max(value.heat.flatMap { $0 }.map { $0.values.reduce(0, +) }.max() ?? 1, 1)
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
                    Text(r < value.heatDays.count ? df.string(from: value.heatDays[r]) : "")
                        .font(.system(size: rows > 10 ? 8.5 : 10.5)).foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .leading)
                    Canvas { ctx, size in
                        let w = size.width / 24
                        for h in 0..<24 {
                            let counts = value.heat[r][h]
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
            guard let ns = NSColor(value.color(acc)).usingColorSpace(.sRGB) else { continue }
            r += ns.redComponent * Double(c); g += ns.greenComponent * Double(c); b += ns.blueComponent * Double(c); n += Double(c)
        }
        return n > 0 ? Color(.sRGB, red: r / n, green: g / n, blue: b / n) : .gray
    }
}

struct TokenChart: View {
    let value: StatsValue

    /// A bar as Swift Charts takes them, each its own.
    private struct Bar: Identifiable { let id: Int; let bar: TokenBar; let name: String }

    var body: some View {
        // stacked in profile order, the first profile at the bottom of each bar (a bar for a profile the
        // chart doesn't list makes Swift Charts crash: left out)
        let rank = Dictionary(value.profiles.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        let bars = value.bars.filter { rank[$0.account] != nil }
            .sorted { ($0.bucket, rank[$0.account] ?? 0) < ($1.bucket, rank[$1.account] ?? 0) }
            .enumerated().map { Bar(id: $0, bar: $1, name: value.profiles[rank[$1.account] ?? 0].name) }
        if value.profiles.isEmpty {
            Text(value.loaded ? "No profile selected" : "Reading the session files…").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 190)
        } else {
            chart(bars)
        }
    }

    private func chart(_ bars: [Bar]) -> some View {
        Chart(bars) { b in
            BarMark(x: .value("Time", b.bar.bucket, unit: value.range == .day ? .hour : .day),
                    y: .value("Tokens", b.bar.tokens))
                .foregroundStyle(by: .value("Account", b.name))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(domain: value.profiles.map(\.name), range: value.profiles.map { Color(nsColor: $0.series) })
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks { v in
                AxisGridLine()
                AxisValueLabel { if let n = v.as(Int.self) { Text(StatsFormat.tokens(n)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: value.range == .month ? 10 : 8)) { _ in
                AxisGridLine()
                AxisValueLabel(format: value.range == .day ? .dateTime.hour() : .dateTime.weekday(.abbreviated).day())
            }
        }
        .frame(height: 190)
        .overlay {
            if bars.isEmpty && !value.loading {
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
                            RoundedRectangle(cornerRadius: 1.5).fill(r.tint.color.opacity(0.9)).frame(width: max(4, g.size.width * r.share))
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

// MARK: - The launcher's dashboard card

/// The last 7 days in a nutshell: tokens per day per profile, and the totals.
public struct WeekValue: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public let account: String, tokens: Int
        public init(account: String, tokens: Int) { self.account = account; self.tokens = tokens }
    }
    public struct Day: Equatable, Identifiable, Sendable {
        public let id: Date, parts: [Part], total: Int
        public init(id: Date, parts: [Part], total: Int) { self.id = id; self.parts = parts; self.total = total }
    }
    public var days: [Day]
    public var replies: Int
    public var tokens: Int
    /// Each profile's colour in the bars.
    public var colors: [String: NSColor]
    public init(days: [Day] = [], replies: Int = 0, tokens: Int = 0, colors: [String: NSColor] = [:]) {
        self.days = days; self.replies = replies; self.tokens = tokens; self.colors = colors
    }
}

/// Seven tiny stacked bars, one per day, coloured by account.
struct WeekSpark: View {
    let week: WeekValue
    var height: CGFloat = 26

    var body: some View {
        let top = CGFloat(max(week.days.map(\.total).max() ?? 0, 1))
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(week.days) { d in
                Group {
                    if d.total == 0 {
                        RoundedRectangle(cornerRadius: 1).fill(Color.primary.opacity(0.14)).frame(height: 2)
                    } else {
                        VStack(spacing: 0) {
                            // stacked like the dashboard's bars: the first profile at the bottom
                            ForEach(d.parts.reversed(), id: \.account) { p in
                                Rectangle().fill(week.colors[p.account].map { Color(nsColor: $0) } ?? .gray)
                                    .frame(height: max(1, height * CGFloat(p.tokens) / top))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 1.5))
                    }
                }
                .frame(width: 6, height: height, alignment: .bottom)
            }
        }
    }
}

/// The launcher's way to the dashboard: this week's tokens and a summary line; click or ⌘D opens it. With Usage
/// history off, just the way there: no week, "Limits".
public struct DashboardCard: View {
    /// What the card says of the week.
    public enum Week: Equatable { case off, reading(WeekValue), read(WeekValue) }
    @ObservedObject var live: LiveValue<Week>
    let open: () -> Void
    @State private var hover = false

    public init(live: LiveValue<Week>, open: @escaping () -> Void) { self.live = live; self.open = open }

    private func words(_ w: Week) -> String {
        switch w {
        case .off: return "Limits"
        case .reading: return "Usage history and limits"
        case .read(let w): return "\(w.replies) replies · \(StatsFormat.tokens(w.tokens)) tokens · last 7 days"
        }
    }

    public var body: some View {
        let w = live.value
        Button(action: open) {
            HStack(spacing: 12) {
                switch w {
                case .off: EmptyView()
                case .reading(let week), .read(let week): WeekSpark(week: week)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Dashboard").font(.system(size: 13, weight: .semibold))
                    Text(words(w)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                KbdBadge(text: "⌘D")
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(hover ? 0.11 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.09)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open the dashboard")
    }
}
