// The usage history's Overview card (docs/design/stats-card-sketch.html, option A): seven displays (sessions, replies, tokens,
// active days, streak, peak hour, favourite model) and the 26-week activity map, for the period picked in the card. It takes
// values and a binding and draws them; the app works the numbers out (Sources/StatsFacts.swift) and hands them over.
// Nothing here reads a file, and no message text exists to show: the values are counts, a name and dates.
import CLUI
import SwiftUI

/// The periods the card's numbers are for. (The map always shows the 26 weeks.)
public enum OverviewPeriod: String, CaseIterable, Identifiable {
    case week, month, all
    public var id: String { rawValue }
    public var title: String { self == .week ? "7 d" : self == .month ? "30 d" : "All" }
}

/// One day of the map: `column` 0 is the oldest of its 26 weeks and `row` 0 the week's first day.
public struct OverviewDay: Equatable {
    public let date: Date
    public let column: Int
    public let row: Int
    public let replies: Int
    /// Before the oldest session kept on this Mac (Claude Code's clean-up removed it, or there was none yet): not a quiet day.
    public let beforeHistory: Bool
    public init(date: Date, column: Int, row: Int, replies: Int, beforeHistory: Bool = false) {
        self.date = date; self.column = column; self.row = row; self.replies = replies; self.beforeHistory = beforeHistory
    }
}

public struct OverviewValues: Equatable {
    public var sessions: Int
    public var replies: Int
    public var tokens: String                   // as the history writes them ("154.0M")
    public var activeDays: Int
    public var windowDays: Int                  // the days the period spans ("of 30")
    public var streak: Int
    public var bestStreak: Int
    public var peakHour: Int?                   // 0…23, local
    public var peakWeekday: Int?                // 1 Sunday … 7 Saturday, as Calendar counts
    public var favourite: String?               // the model with the most tokens
    public var favouriteShare: Int              // its percent of the period's tokens
    public var days: [OverviewDay]              // the map, oldest first
    public var since: Date?                     // the oldest day with a session on this Mac: "All" starts there
    public var keepDays: Int?                   // how long Claude Code's clean-up keeps the terminal's sessions

    public init(sessions: Int, replies: Int, tokens: String, activeDays: Int, windowDays: Int, streak: Int, bestStreak: Int,
                peakHour: Int?, peakWeekday: Int?, favourite: String?, favouriteShare: Int, days: [OverviewDay],
                since: Date? = nil, keepDays: Int? = nil) {
        self.sessions = sessions; self.replies = replies; self.tokens = tokens; self.activeDays = activeDays
        self.windowDays = windowDays; self.streak = streak; self.bestStreak = bestStreak; self.peakHour = peakHour
        self.peakWeekday = peakWeekday; self.favourite = favourite; self.favouriteShare = favouriteShare; self.days = days
        self.since = since; self.keepDays = keepDays
    }
}

/// Date formatters, made once for each template, locale and time zone (a formatter is slow to make, and these are asked for on
/// every redraw), so a change of the Mac's language or region is followed at the next one.
enum OverviewFormat {
    private static let formatters = MadeOnce<DateFormatter>()

    static func formatter(_ template: String, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> DateFormatter {
        let key = [template, locale.identifier, calendar.timeZone.identifier, "\(calendar.identifier)"].joined(separator: "|")
        return formatters.kept(key) {
            let f = DateFormatter()
            f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = locale
            f.setLocalizedDateFormatFromTemplate(template)
            return f
        }
    }
}

/// The words on the displays, in one place so the checks can read them.
enum OverviewText {
    /// The hour in the Mac's own hour format ("10:00", or "10:00 AM" where the clock is 12-hour) and "· Tue" (`weekday` as
    /// Calendar counts it); a dash while there is no reply.
    static func peak(hour: Int?, weekday: Int?, symbols: [String] = Calendar.autoupdatingCurrent.shortWeekdaySymbols,
                     locale: Locale = .autoupdatingCurrent) -> (String, String?) {
        guard let hour else { return ("–", nil) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!; utc.locale = locale
        let time = OverviewFormat.formatter("jmm", calendar: utc, locale: locale).string(from: Date(timeIntervalSince1970: Double(hour) * 3600))
        let day = weekday.flatMap { (1...symbols.count).contains($0) ? symbols[$0 - 1] : nil }
        return (time, day.map { "· \($0)" })
    }
    static func favourite(_ name: String?, share: Int) -> (String, String?) {
        guard let name else { return ("–", nil) }
        return (name, "· \(share)%")
    }
    static func streak(_ now: Int, best: Int) -> (String, String?) { ("\(now) d", "· best \(best)") }
    static func active(_ days: Int, of window: Int) -> (String, String?) { ("\(days)", window > 0 ? "· of \(window)" : nil) }

    /// "since 3 Nov" (with the year when it isn't this one).
    static func since(_ d: Date, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> String {
        let template = calendar.isDate(d, equalTo: now, toGranularity: .year) ? "dMMM" : "dMMMyyyy"
        return "since " + OverviewFormat.formatter(template, calendar: calendar, locale: calendar.locale ?? .autoupdatingCurrent).string(from: d)
    }

    /// How a day reads when pointed at: "Tue 9 Jun · 30 replies", or that no session is kept from it.
    static func day(_ d: OverviewDay, formatter: DateFormatter? = nil) -> String {
        let name = (formatter ?? OverviewFormat.formatter("EEEdMMM")).string(from: d.date)
        if d.beforeHistory { return "\(name) · before the oldest session kept here" }
        return "\(name) · \(d.replies == 1 ? "1 reply" : "\(d.replies.formatted()) replies")"
    }

    /// What VoiceOver says of the map: its busiest day, and where the history starts (the oldest day kept).
    static func mapValue(_ days: [OverviewDay], formatter: DateFormatter? = nil) -> String {
        let f = formatter ?? OverviewFormat.formatter("EEEdMMM")
        guard let busiest = days.filter({ $0.replies > 0 }).max(by: { ($0.replies, $0.date) < ($1.replies, $1.date) }) else {
            return "No replies in these 26 weeks"
        }
        var s = "Busiest day \(f.string(from: busiest.date)), \(busiest.replies == 1 ? "1 reply" : "\(busiest.replies.formatted()) replies")"
        if let oldest = days.first(where: { !$0.beforeHistory }) { s += ". Oldest day kept \(f.string(from: oldest.date))" }
        return s
    }
}

struct UsageOverviewCard: View {
    let values: OverviewValues?                 // nil: the session files are still being read
    let who: String                             // "All profiles", a profile's name, "2 profiles"
    @Binding var period: OverviewPeriod
    @State private var hover: OverviewDay?
    @Environment(\.face) private var face

    init(values: OverviewValues?, who: String, period: Binding<OverviewPeriod>) {
        self.values = values; self.who = who; self._period = period
    }

    private var note: String {
        var s = "\(who) · from the session files on this Mac"
        if period == .all, let since = values?.since { s += " · " + OverviewText.since(since) }
        return s
    }

    var body: some View {
        ChartCard(title: "Overview", note: note, screen: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Printed(text: "Numbers for", size: 9)
                    KeyPicker(options: OverviewPeriod.allCases, selection: $period) { $0.title }.fixedSize()
                    Spacer(minLength: 0)
                }
                tiles
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Printed(text: "Activity · 26 weeks")
                        Spacer()
                        Text(hover.map { OverviewText.day($0) } ?? "replies per day").font(.system(size: 11)).foregroundStyle(face.muted)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ActivityMap(days: values?.days ?? [], hover: $hover)
                        legend
                    }
                    .padding(10).faceWindow(radius: 6, chart: true)
                }
            }
        }
    }

    private struct Tile: Identifiable {
        let id: String
        let text: String
        let dim: String?
        let help: String
    }

    private var tileList: [Tile] {
        guard let v = values else {
            return ["Sessions", "Replies", "Tokens", "Active days", "Streak", "Peak hour", "Favourite model"].map { Tile(id: $0, text: "–", dim: nil, help: "") }
        }
        let active = OverviewText.active(v.activeDays, of: v.windowDays), streak = OverviewText.streak(v.streak, best: v.bestStreak)
        let peak = OverviewText.peak(hour: v.peakHour, weekday: v.peakWeekday), fav = OverviewText.favourite(v.favourite, share: v.favouriteShare)
        return [
            Tile(id: "Sessions", text: v.sessions.formatted(), dim: nil, help: "Claude Code sessions with a reply in the period"),
            Tile(id: "Replies", text: v.replies.formatted(), dim: nil, help: "Claude's replies in the period (the history counts replies, not your prompts)"),
            Tile(id: "Tokens", text: v.tokens, dim: nil, help: "Input + cache writes + output; cache reads are not counted"),
            Tile(id: "Active days", text: active.0, dim: active.1, help: "Days with at least one reply"),
            Tile(id: "Streak", text: streak.0, dim: streak.1, help: "Days in a row with a reply, up to today; the longest run in the period"),
            Tile(id: "Peak hour", text: peak.0, dim: peak.1, help: "The hour of the day with the most replies, and the busiest weekday"),
            Tile(id: "Favourite model", text: fav.0, dim: fav.1, help: "The model with the most tokens in the period, and its share of them"),
        ]
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], alignment: .leading, spacing: 10) {
            ForEach(tileList) { t in
                VStack(alignment: .leading, spacing: 5) {
                    Printed(text: t.id, size: 9)
                    DisplayWindow(text: t.text, dim: t.dim, height: 26, size: 10.5, fill: true, black: true)
                }
                .accessibilityElement(children: .combine)           // "Sessions 72" is one thing to VoiceOver, with its help as the hint
                .accessibilityHint(t.help)
                .help(t.help)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 4) {
            if values?.days.contains(where: \.beforeHistory) == true {
                ActivityMap.noData(light: face.light).frame(width: 11, height: 11)
                Text("no session kept").font(.system(size: 10)).foregroundStyle(face.muted)
                    .help(values?.keepDays.map { "Claude Code's clean-up deletes the terminal's sessions after \($0) days, so the history can't go back further" }
                          ?? "Before the oldest session kept on this Mac")
            }
            Spacer()
            Text("less").font(.system(size: 10)).foregroundStyle(face.muted)
            ForEach(0..<5, id: \.self) { l in
                RoundedRectangle(cornerRadius: 2).fill(ActivityMap.fill(level: l, light: face.light)).frame(width: 11, height: 11)
            }
            Text("more").font(.system(size: 10)).foregroundStyle(face.muted)
        }
    }
}

/// 26 columns of weeks by 7 rows of days; one colour, deeper with more replies. Point at a day for its count (`hover`).
struct ActivityMap: View {
    let days: [OverviewDay]
    @Binding var hover: OverviewDay?
    @Environment(\.face) private var face

    // (nonisolated: MapFrame lays the map out by them, and SwiftUI may do that off the main thread)
    nonisolated static let weeks = 26
    nonisolated static let labelWidth: CGFloat = 32, monthHeight: CGFloat = 14, gap: CGFloat = 4, maxCellHeight: CGFloat = 18

    /// The cell sizes for a width, and the height the map takes: the 26 weeks fill the width (as the sketch's do), the rows stay
    /// as tall as a square cell up to `maxCellHeight`, so a wide window gets wider cells, not a taller map.
    nonisolated static func metrics(width: CGFloat) -> (cell: CGFloat, cellHeight: CGFloat, gap: CGFloat, height: CGFloat) {
        let cell = max(4, (width - labelWidth - CGFloat(weeks - 1) * gap) / CGFloat(weeks))
        let cellHeight = min(cell, maxCellHeight)
        return (cell, cellHeight, gap, monthHeight + 7 * cellHeight + 6 * gap)
    }

    /// 0 for no replies, then 1…4 by the day's share of the busiest day's (the sketch's four steps).
    static func level(_ replies: Int, max top: Int) -> Int {
        guard replies > 0 else { return 0 }
        let f = Double(replies) / Double(Swift.max(top, 1))
        return f < 0.15 ? 1 : f < 0.4 ? 2 : f < 0.7 ? 3 : 4
    }

    static func fill(level: Int, light: Bool) -> Color {
        level == 0 ? (light ? Color.black(0.06) : Color.white(0.05)) : Color(.sRGB, red: 20 / 255, green: 184 / 255, blue: 166 / 255, opacity: [0, 0.28, 0.5, 0.74, 1][level])
    }

    /// A day with no session kept: a small dot, not an empty square.
    static func noData(light: Bool) -> some View {
        GeometryReader { g in
            Circle().fill(light ? Color.black(0.16) : Color.white(0.16)).frame(width: g.size.width * 0.3, height: g.size.height * 0.3)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }

    /// Where a month name goes: over the first column that starts it (the first column too, unless the next one starts a month).
    static func monthLabels(_ days: [OverviewDay], calendar: Calendar = .current) -> [(column: Int, name: String)] {
        let firsts = days.filter { $0.row == 0 }.sorted { $0.column < $1.column }
        var out: [(Int, String)] = []
        var last = -1
        for d in firsts {
            let m = calendar.component(.month, from: d.date)
            if m != last {
                last = m
                out.append((d.column, calendar.shortMonthSymbols[m - 1]))
            }
        }
        if out.count > 1, out[1].0 - out[0].0 < 2 { out.removeFirst() }
        return out
    }

    var body: some View {
        MapFrame() {
            GeometryReader { g in
                let m = Self.metrics(width: g.size.width)
                let top = days.map(\.replies).max() ?? 0
                let byCell = Dictionary(days.map { ($0.column * 7 + $0.row, $0) }, uniquingKeysWith: { a, _ in a })
                Canvas { ctx, _ in
                    let muted = face.muted
                    let step = m.cell + m.gap, stepY = m.cellHeight + m.gap
                    let labelFont = Font.system(size: 9.5)
                    for l in Self.monthLabels(days) {
                        let x: CGFloat = Self.labelWidth + CGFloat(l.column) * step
                        ctx.draw(Text(l.name).font(labelFont).foregroundColor(muted), at: CGPoint(x: x, y: 0), anchor: .topLeading)   // (Text.foregroundStyle is macOS 14; the module builds for 13)
                    }
                    for r in [0, 2, 4] {
                        guard let d = days.first(where: { $0.row == r }) else { continue }
                        let symbols = Calendar.current.shortWeekdaySymbols
                        let name = symbols[Calendar.current.component(.weekday, from: d.date) - 1]
                        let y: CGFloat = Self.monthHeight + CGFloat(r) * stepY + m.cellHeight / 2
                        ctx.draw(Text(name).font(labelFont).foregroundColor(muted), at: CGPoint(x: 0, y: y), anchor: .leading)
                    }
                    for d in days {
                        let x: CGFloat = Self.labelWidth + CGFloat(d.column) * step
                        let y: CGFloat = Self.monthHeight + CGFloat(d.row) * stepY
                        let rect = CGRect(x: x, y: y, width: m.cell, height: m.cellHeight)
                        if d.beforeHistory {
                            let dot = CGRect(x: rect.midX - m.cellHeight * 0.15, y: rect.midY - m.cellHeight * 0.15, width: m.cellHeight * 0.3, height: m.cellHeight * 0.3)
                            ctx.fill(Path(ellipseIn: dot), with: .color(face.light ? Color.black(0.16) : Color.white(0.16)))
                            continue
                        }
                        let path = Path(roundedRect: rect, cornerRadius: min(3, m.cellHeight / 4))
                        ctx.fill(path, with: .color(Self.fill(level: Self.level(d.replies, max: top), light: face.light)))
                        if hover?.date == d.date { ctx.stroke(path, with: .color(face.light ? Color.black(0.55) : Color.white(0.7)), lineWidth: 1) }
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        let col = Int(((p.x - Self.labelWidth) / (m.cell + m.gap)).rounded(.down))
                        let row = Int(((p.y - Self.monthHeight) / (m.cellHeight + m.gap)).rounded(.down))
                        let next = (0..<Self.weeks).contains(col) && (0..<7).contains(row) ? byCell[col * 7 + row] : nil
                        if next != hover { hover = next }
                    case .ended:
                        if hover != nil { hover = nil }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity map, 26 weeks: \(days.filter { $0.replies > 0 }.count) days with replies")
        .accessibilityValue(OverviewText.mapValue(days))
    }
}

/// Gives the map the height its width needs (cells stay square until they reach their height cap, then only get wider).
private struct MapFrame: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 520
        return CGSize(width: w, height: ActivityMap.metrics(width: w).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
