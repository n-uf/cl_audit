// StatsFacts: the numbers of the stats card (a 26-week activity heatmap, streaks, active days, peak hour and weekday, favourite
// model, sessions and replies), per profile, for 7 days, 30 days and everything on disk, worked out from the session files
// Claude Code writes: time, model, token counts and session id of each reply. No message text is read or kept, and nothing
// leaves the Mac. No view here (new UI goes in Modules/audit_ui); the card gets `StatsFacts` values.
//
// What is kept: a small digest per session file and day (replies, tokens, 24 hour counts, tokens and replies per model, session
// ids), never the replies themselves (StatsFactsScanner). That is what lets "all" go back through every file Claude Code still
// has without holding them in memory, as the 30-day charts do (StatsScanner). The numbers (`StatsFactsCompute.facts`) are a
// pure function of the digests, the time now and a calendar; the checks run them on fixtures.
//
// Days and hours are the Mac's local ones, in the time zone it is in when the files are read: a change of zone drops the
// digests, and the next read buckets every reply again in the new one (a known choice: the facts always follow the zone the
// Mac is in, so a reply at 23:30 in Kyiv is on the next day after flying to Kolkata). A day is its calendar date (year, month,
// day) turned into a day number, never 24 hours after another, so a day of 23 or 25 hours (daylight saving) is one day.
//
// Owner: the usage history's view (StatsSection) holds the StatsFactsModel and asks for the facts only while the Overview is
// shown; the always-running agent never does.

import Combine
import Foundation

/// The three periods of the card. A period ends today: 7 days are today and the six before it, as the dashboard's 7 d.
enum FactsRange: String, CaseIterable, Identifiable {
    case week, month, all
    var id: String { rawValue }
    var title: String { self == .week ? "7 d" : self == .month ? "30 d" : "All" }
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
    /// The day is before the oldest one with a reply on disk: Claude Code's clean-up removed it, or it was before this Mac
    /// had any. Not a quiet day.
    let beforeHistory: Bool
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
    var peakWeekday: Int?           // the weekday with the most replies, as Calendar counts it (1 Sunday … 7 Saturday); on a tie the earlier in the week
    var weekdayReplies = [Int](repeating: 0, count: 7)      // by Calendar weekday − 1
    var favouriteModel: FactsModelShare?    // most tokens; a tie goes to more replies, then to the name; nil: no replies
    var sessions = 0                // distinct session ids among the replies
    var replies = 0                 // Claude's replies, one per response (the history counts replies, not your prompts)
    var tokens = 0
}

struct ProfileFacts: Equatable {
    var heatmap: [FactsHeatCell] = []       // oldest first, day by day from the first day of the week 25 weeks ago to today
    var heatMaxReplies = 0
    var heatMaxTokens = 0
    /// The oldest day with a reply on disk (local start of day), nil with none: "all" reaches back to it.
    var oldestDay: Date?
    var week = RangeFacts()
    var month = RangeFacts()
    var all = RangeFacts()
    func facts(_ r: FactsRange) -> RangeFacts { r == .week ? week : r == .month ? month : all }
}

struct StatsFacts: Equatable {
    /// By account id, one for each account asked for (empty facts for one with no replies).
    var profiles: [String: ProfileFacts] = [:]
    /// All those accounts together (each counted once).
    var combined = ProfileFacts()
    /// Claude Code's clean-up: the days it keeps the sessions of the terminal (`cleanupPeriodDays`; the smallest of the accounts
    /// asked for), nil when it isn't known. Why "all" can start only so far back.
    var retentionDays: Int?
    static let empty = StatsFacts()
}

/// A model's share in a day.
struct FactsModelTally: Equatable {
    var tokens = 0
    var replies = 0
}

/// What one local day holds, from the replies of one or more session files: all the facts need of it.
struct FactsDay: Equatable {
    var replies = 0
    var tokens = 0
    var hours = [Int](repeating: 0, count: 24)
    var models: [String: FactsModelTally] = [:]
    var sessions = Set<String>()

    mutating func add(_ r: Reply, hour: Int) {
        replies += 1
        tokens += r.tokens
        hours[hour] += 1
        let name = r.model.isEmpty ? "Other" : r.model
        models[name, default: FactsModelTally()].tokens += r.tokens
        models[name, default: FactsModelTally()].replies += 1
        if !r.session.isEmpty { sessions.insert(r.session) }
    }

    mutating func merge(_ o: FactsDay) {
        replies += o.replies
        tokens += o.tokens
        for h in 0..<24 { hours[h] += o.hours[h] }
        for (k, v) in o.models {
            models[k, default: FactsModelTally()].tokens += v.tokens
            models[k, default: FactsModelTally()].replies += v.replies
        }
        sessions.formUnion(o.sessions)
    }
}

enum StatsFactsCompute {
    static let weeks = 26

    /// The calendar the day numbers are worked out in: Gregorian, with `calendar`'s time zone and first weekday (its own era
    /// and months don't matter).
    static func gregorian(_ calendar: Calendar) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        cal.firstWeekday = calendar.firstWeekday
        return cal
    }

    /// A date's day number (days since 1970-01-01 of its local calendar date) and its local hour. `cal` is `gregorian(_:)`'s.
    static func dayAndHour(_ d: Date, _ cal: Calendar) -> (day: Int, hour: Int) {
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

    /// The replies bucketed into local days: what a session file's digest holds (StatsFactsScanner), once per reply.
    static func digest(of replies: [Reply], calendar: Calendar = .current) -> [Int: FactsDay] {
        let cal = gregorian(calendar)
        var out: [Int: FactsDay] = [:]
        for r in replies {
            let (day, hour) = dayAndHour(r.date, cal)
            out[day, default: FactsDay()].add(r, hour: hour)
        }
        return out
    }

    /// The facts of every account in `accounts` (and all together) from `replies`: a reply dated after today (a clock that was
    /// ahead) is left out, and the replies of other accounts are ignored. The same as `facts(days:)` over their digests.
    static func facts(replies: [Reply], accounts: [String], now: Date, calendar: Calendar = .current) -> StatsFacts {
        var by: [String: [Reply]] = [:]
        let wanted = Set(accounts)
        for r in replies where wanted.contains(r.account) { by[r.account, default: []].append(r) }
        var days: [String: [Int: FactsDay]] = [:]
        for (a, rs) in by { days[a] = digest(of: rs, calendar: calendar) }
        return facts(days: days, accounts: accounts, now: now, calendar: calendar)
    }

    /// The facts from the days each account's files hold (`days[account][day number]`, as `digest(of:)` and StatsFactsScanner
    /// make them). `accounts` says which are counted, each once; `retentionDays` is carried along for the card.
    static func facts(days: [String: [Int: FactsDay]], accounts: [String], now: Date, calendar: Calendar = .current,
                      retentionDays: Int? = nil) -> StatsFacts {
        let cal = gregorian(calendar)
        let today = dayAndHour(now, cal).day
        var seen = Set<String>(), unique: [String] = []
        for a in accounts where seen.insert(a).inserted { unique.append(a) }
        var out = StatsFacts()
        out.retentionDays = retentionDays
        var merged: [Int: FactsDay] = [:]
        for a in unique {
            let mine = days[a] ?? [:]
            out.profiles[a] = profile(mine, today: today, now: now, cal: cal)
            for (d, v) in mine { merged[d, default: FactsDay()].merge(v) }
        }
        out.combined = profile(merged, today: today, now: now, cal: cal)
        return out
    }

    /// What one period gathers while the days go by.
    private struct Tally {
        var days = Set<Int>()
        var hours = [Int](repeating: 0, count: 24)
        var weekdays = [Int](repeating: 0, count: 7)
        var models: [String: FactsModelTally] = [:]
        var sessions = Set<String>()
        var replies = 0
        var tokens = 0
        mutating func add(day: Int, _ d: FactsDay) {
            days.insert(day)
            for h in 0..<24 { hours[h] += d.hours[h] }
            weekdays[weekdayIndex(day)] += d.replies
            for (k, v) in d.models {
                models[k, default: FactsModelTally()].tokens += v.tokens
                models[k, default: FactsModelTally()].replies += v.replies
            }
            sessions.formUnion(d.sessions)
            replies += d.replies
            tokens += d.tokens
        }
    }

    /// 0 Sunday … 6 Saturday. Day 0 (1970-01-01) was a Thursday.
    private static func weekdayIndex(_ day: Int) -> Int { ((day % 7) + 7 + 4) % 7 }

    private static func profile(_ days: [Int: FactsDay], today: Int, now: Date, cal: Calendar) -> ProfileFacts {
        let todayRow = rowOf(today, cal)
        let heatStart = today - todayRow - (weeks - 1) * 7
        var week = Tally(), month = Tally(), all = Tally()
        var oldest = Int.max
        for (day, d) in days where day <= today && d.replies > 0 {
            oldest = min(oldest, day)
            all.add(day: day, d)
            if day > today - 30 { month.add(day: day, d) }
            if day > today - 7 { week.add(day: day, d) }
        }
        var p = ProfileFacts()
        // the heatmap: every day, a quiet one as zeros; the dates by calendar arithmetic from today (daylight saving safe)
        let todayStart = cal.startOfDay(for: now)
        func date(_ day: Int) -> Date {
            cal.startOfDay(for: cal.date(byAdding: .day, value: day - today, to: todayStart) ?? todayStart)
        }
        p.heatmap.reserveCapacity(today - heatStart + 1)
        for day in heatStart...today {
            let v = days[day]
            let replies = v?.replies ?? 0, tokens = v?.tokens ?? 0
            p.heatmap.append(FactsHeatCell(day: date(day), column: (day - heatStart) / 7, row: (day - heatStart) % 7,
                                           replies: replies, tokens: tokens, beforeHistory: oldest != .max && day < oldest))
            p.heatMaxReplies = max(p.heatMaxReplies, replies)
            p.heatMaxTokens = max(p.heatMaxTokens, tokens)
        }
        if oldest != .max { p.oldestDay = date(oldest) }
        p.week = range(week, window: 7, today: today, firstWeekday: cal.firstWeekday)
        p.month = range(month, window: 30, today: today, firstWeekday: cal.firstWeekday)
        p.all = range(all, window: oldest == .max ? 0 : today - oldest + 1, today: today, firstWeekday: cal.firstWeekday)
        return p
    }

    /// Which row of its week a day number sits in: 0 for the calendar's first weekday.
    private static func rowOf(_ day: Int, _ cal: Calendar) -> Int {
        ((weekdayIndex(day) - (cal.firstWeekday - 1)) % 7 + 7) % 7
    }

    private static func range(_ t: Tally, window: Int, today: Int, firstWeekday: Int) -> RangeFacts {
        var f = RangeFacts()
        f.windowDays = window
        f.activeDays = t.days.count
        f.hourReplies = t.hours
        f.weekdayReplies = t.weekdays
        f.replies = t.replies
        f.tokens = t.tokens
        f.sessions = t.sessions.count
        guard t.replies > 0 else { return f }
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
        // the peak weekday: the most replies, on a tie the one that comes first in the calendar's week
        var bestCount = 0
        for i in 0..<7 {
            let w = (firstWeekday - 1 + i) % 7
            if t.weekdays[w] > bestCount { bestCount = t.weekdays[w]; f.peakWeekday = w + 1 }
        }
        // the favourite model
        let total = t.tokens > 0 ? t.tokens : t.replies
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

/// The card's facts for the app: reads the session files through StatsFactsScanner (a file is read again only from where it
/// stopped, and only when it changed), works the facts out there, and publishes them on the main thread. Owned by the usage
/// history's view; `reload` is its to call, while the Overview is shown.
final class StatsFactsModel: ObservableObject {
    @Published private(set) var facts = StatsFacts.empty
    /// The first scan has finished: until then the numbers are empty because nothing was read yet.
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    /// The names of the profiles the facts are for, and how many profiles there are (as of the last read): what the card says
    /// whose numbers they are.
    @Published private(set) var shown: [String] = []
    @Published private(set) var existing = 0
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
        let all = Store.load()
        let active = ActiveProfiles.enabled(all), entries = active.filter { !hidden.contains($0.id) }
        // (a disabled profile exists: what was read of its sessions is kept for when it is on again)
        let existingIDs = Set(all.map(\.id))
        let gen = generation
        DispatchQueue.global(qos: .utility).async {
            let cal = Calendar.current
            let roots = entries.map { (id: $0.id, projects: URL(fileURLWithPath: Account($0).configDir).appendingPathComponent("projects")) }
            let days = StatsFactsScanner.days(for: roots, calendar: cal, existing: existingIDs)
            let retention = entries.compactMap { CodeCleanup.read(codeDir: Account($0).configDir).days }.min()
            let result = StatsFactsCompute.facts(days: days, accounts: entries.map(\.id), now: Date(), calendar: cal, retentionDays: retention)
            DispatchQueue.main.async {
                self.scanning = false
                if self.again { self.again = false; self.reload(hidden: self.hiddenNow); return }   // asked again meanwhile
                guard gen == self.generation else { return }
                self.facts = result
                self.shown = entries.map(\.name)
                self.existing = active.count
                self.loading = false
                self.loaded = true
            }
        }
    }
}
