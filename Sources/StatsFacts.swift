// StatsFacts: the numbers of the stats card (a 26-week activity heatmap, streaks, active days, peak hour, favourite model,
// sessions and messages), per profile, for 7 days, 30 days and everything, worked out from the replies StatsScanner already
// reads (time, model, token counts, session id): no message text is read or kept, and nothing leaves the Mac. No view here
// (new UI goes in Modules/audit_ui); the card gets `StatsFacts` values.
//
// Days and hours are the Mac's local ones. A day is counted as its calendar date (year, month, day) turned into a day number,
// never as 24 hours after another, so a day of 23 or 25 hours (daylight saving) is one day, and a streak across it holds.
//
// The numbers (`StatsFactsCompute.facts`) are a pure function of the replies, the time now and a calendar: the checks run it
// on fixture replies. `StatsFactsModel` is the app's way to get them: it reads the scanner's incremental results (no file is
// read again) on a background queue and publishes the facts on the main one.

import Combine
import Foundation

/// The three periods of the card. A period ends today: 7 days are today and the six before it, as the dashboard's 7 d.
enum FactsRange: String, CaseIterable, Identifiable {
    case week, month, all
    var id: String { rawValue }
    var title: String { self == .week ? "7 d" : self == .month ? "30 d" : "All time" }
    /// How many days it spans, `nil` for everything on disk.
    var days: Int? { self == .week ? 7 : self == .month ? 30 : nil }
}

/// One day of the heatmap. `column` 0 is the oldest of its 26 weeks, `row` 0 the week's first day (the calendar's first weekday).
struct FactsHeatCell: Equatable, Identifiable {
    var id: Date { day }
    let day: Date               // the day's start, local time
    let column: Int             // 0…25
    let row: Int                // 0…6
    let replies: Int
    let tokens: Int
}

struct FactsModelShare: Equatable {
    let name: String            // "Opus 5.5"
    let tokens: Int
    let replies: Int
    /// 0…1: of the period's tokens (of its replies when it has no tokens at all).
    let share: Double
}

/// What one period holds. Streaks count days with at least one reply and stay inside the period: the 7 d card's longest
/// streak is at most 7.
struct RangeFacts: Equatable {
    var windowDays = 0              // the days the period spans: 7, 30, or first reply's day to today for all (0: no replies)
    var activeDays = 0
    var currentStreak = 0           // the run ending today, or yesterday while today has no reply yet; else 0
    var longestStreak = 0
    var peakHour: Int?              // the local hour (0…23) with the most replies; the earlier hour on a tie; nil: no replies
    var hourReplies = [Int](repeating: 0, count: 24)
    var favouriteModel: FactsModelShare?    // most tokens; a tie goes to more replies, then to the name; nil: no replies
    var sessions = 0                // distinct session ids among the replies
    var messages = 0                // the replies counted (one per response; no text is read)
    var tokens = 0
}

struct ProfileFacts: Equatable {
    var heatmap: [FactsHeatCell] = []       // oldest first, day by day from the first day of the week 25 weeks ago to today
    var heatMaxReplies = 0
    var heatMaxTokens = 0
    var week = RangeFacts()
    var month = RangeFacts()
    var all = RangeFacts()
    func facts(_ r: FactsRange) -> RangeFacts { r == .week ? week : r == .month ? month : all }
}

struct StatsFacts: Equatable {
    /// By account id, one for each account asked for (empty facts for one with no replies).
    var profiles: [String: ProfileFacts] = [:]
    /// All those accounts together.
    var combined = ProfileFacts()
    static let empty = StatsFacts()
}

enum StatsFactsCompute {
    static let weeks = 26

    /// The facts of every account in `accounts` (and all together) from `replies`. Pure: the replies of other accounts are
    /// ignored, a reply dated after today (a clock that was ahead) is left out, and `calendar` brings the time zone and the
    /// first weekday (its own era and months don't matter: the Gregorian ones are used for the day numbers).
    static func facts(replies: [Reply], accounts: [String], now: Date, calendar: Calendar = .current) -> StatsFacts {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        cal.firstWeekday = calendar.firstWeekday
        var by: [String: [Reply]] = [:]
        let wanted = Set(accounts)
        for r in replies where wanted.contains(r.account) { by[r.account, default: []].append(r) }
        var out = StatsFacts()
        for a in accounts where out.profiles[a] == nil {
            out.profiles[a] = profile(by[a] ?? [], now: now, cal: cal)
        }
        out.combined = profile(accounts.flatMap { by[$0] ?? [] }, now: now, cal: cal)
        return out
    }

    /// A date's day number (days since 1970-01-01 of its local calendar date) and its local hour.
    private static func dayAndHour(_ d: Date, _ cal: Calendar) -> (day: Int, hour: Int) {
        let c = cal.dateComponents([.year, .month, .day, .hour], from: d)
        return (dayNumber(c.year ?? 1970, c.month ?? 1, c.day ?? 1), c.hour ?? 0)
    }

    /// Days since 1970-01-01 of a Gregorian date (Howard Hinnant's days-from-civil).
    static func dayNumber(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    /// What one period gathers while the replies go by.
    private struct Tally {
        var days = Set<Int>()
        var hours = [Int](repeating: 0, count: 24)
        var models: [String: (tokens: Int, replies: Int)] = [:]
        var sessions = Set<String>()
        var messages = 0
        var tokens = 0
        mutating func add(day: Int, hour: Int, _ r: Reply) {
            days.insert(day)
            hours[hour] += 1
            let name = r.model.isEmpty ? "Other" : r.model
            models[name, default: (0, 0)].tokens += r.tokens
            models[name, default: (0, 0)].replies += 1
            if !r.session.isEmpty { sessions.insert(r.session) }
            messages += 1
            tokens += r.tokens
        }
    }

    private static func profile(_ replies: [Reply], now: Date, cal: Calendar) -> ProfileFacts {
        let today = dayAndHour(now, cal).day
        let todayRow = rowOf(today, cal)
        let heatStart = today - todayRow - (weeks - 1) * 7
        var perDay: [Int: (replies: Int, tokens: Int)] = [:]
        var week = Tally(), month = Tally(), all = Tally()
        for r in replies {
            let (day, hour) = dayAndHour(r.date, cal)
            if day > today { continue }
            perDay[day, default: (0, 0)].replies += 1
            perDay[day, default: (0, 0)].tokens += r.tokens
            all.add(day: day, hour: hour, r)
            if day > today - 30 { month.add(day: day, hour: hour, r) }
            if day > today - 7 { week.add(day: day, hour: hour, r) }
        }
        var p = ProfileFacts()
        // the heatmap: every day, a quiet one as zeros; the dates by calendar arithmetic from today (daylight saving safe)
        let todayStart = cal.startOfDay(for: now)
        p.heatmap.reserveCapacity(today - heatStart + 1)
        for day in heatStart...today {
            let back = today - day
            let date = cal.startOfDay(for: cal.date(byAdding: .day, value: -back, to: todayStart) ?? todayStart)
            let v = perDay[day] ?? (0, 0)
            p.heatmap.append(FactsHeatCell(day: date, column: (day - heatStart) / 7, row: (day - heatStart) % 7,
                                           replies: v.replies, tokens: v.tokens))
            p.heatMaxReplies = max(p.heatMaxReplies, v.replies)
            p.heatMaxTokens = max(p.heatMaxTokens, v.tokens)
        }
        p.week = range(week, window: 7, today: today)
        p.month = range(month, window: 30, today: today)
        p.all = range(all, window: all.days.min().map { today - $0 + 1 } ?? 0, today: today)
        return p
    }

    /// Which row of its week a day number sits in: 0 for the calendar's first weekday. Day 0 (1970-01-01) was a Thursday.
    private static func rowOf(_ day: Int, _ cal: Calendar) -> Int {
        let weekday = ((day % 7) + 7 + 4) % 7                   // 0 Sunday … 6 Saturday
        return ((weekday - (cal.firstWeekday - 1)) % 7 + 7) % 7
    }

    private static func range(_ t: Tally, window: Int, today: Int) -> RangeFacts {
        var f = RangeFacts()
        f.windowDays = window
        f.activeDays = t.days.count
        f.hourReplies = t.hours
        f.messages = t.messages
        f.tokens = t.tokens
        f.sessions = t.sessions.count
        guard t.messages > 0 else { return f }
        // streaks over the sorted day numbers
        var longest = 0, run = 0, prev = Int.min
        for d in t.days.sorted() {
            run = d == prev + 1 ? run + 1 : 1
            prev = d
            longest = max(longest, run)
        }
        f.longestStreak = longest
        var d = t.days.contains(today) ? today : today - 1
        while t.days.contains(d) { f.currentStreak += 1; d -= 1 }
        // the peak hour: the most replies, the earlier hour on a tie
        if let top = t.hours.max(), top > 0 { f.peakHour = t.hours.firstIndex(of: top) }
        // the favourite model
        let total = t.tokens > 0 ? t.tokens : t.messages
        if let best = t.models.max(by: { a, b in
            if a.value.tokens != b.value.tokens { return a.value.tokens < b.value.tokens }
            if a.value.replies != b.value.replies { return a.value.replies < b.value.replies }
            return a.key > b.key                                // the name that sorts first wins
        }) {
            let mine = t.tokens > 0 ? best.value.tokens : best.value.replies
            f.favouriteModel = FactsModelShare(name: best.key, tokens: best.value.tokens, replies: best.value.replies,
                                               share: Double(mine) / Double(total))
        }
        return f
    }
}

/// The card's facts for the app: reads what the scanner has (a session file is read only from where it stopped last time,
/// and a first look reads every file once, in the background), works the facts out there, and publishes them on the main
/// thread. The first look goes back through all the history on disk, not only the last 26 weeks, as "all time" asks.
final class StatsFactsModel: ObservableObject {
    @Published private(set) var facts = StatsFacts.empty
    /// The first scan has finished: until then the numbers are empty because nothing was read yet.
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    private var generation = 0
    private var scanning = false
    private var again = false
    private var hiddenNow: Set<String> = []

    /// Reads again (call it when the card is shown and each minute while it can be seen). `hidden`: profiles to leave out.
    func reload(hidden: Set<String> = []) {
        hiddenNow = hidden
        generation += 1
        guard StatsScanner.enabled else { again = false; loading = false; loaded = false; facts = .empty; return }   // Usage history off
        loading = true
        if scanning { again = true; return }
        scanning = true
        let entries = Store.load().filter { !hidden.contains($0.id) }
        let gen = generation
        DispatchQueue.global(qos: .utility).async {
            let replies = StatsScanner.replies(for: entries, since: .distantPast)
            let result = StatsFactsCompute.facts(replies: replies, accounts: entries.map(\.id), now: Date())
            DispatchQueue.main.async {
                self.scanning = false
                if self.again { self.again = false; self.reload(hidden: self.hiddenNow); return }   // asked again meanwhile
                guard gen == self.generation else { return }
                self.facts = result
                self.loading = false
                self.loaded = true
            }
        }
    }
}
