// The stats card's numbers (Sources/StatsFacts.swift) on fixture replies: a streak across a gap, today still empty, days of
// 23 and 25 hours (daylight saving) and a zone whose midnight doesn't exist, the peak hour in local time and its ties, the
// favourite model and its ties, sessions and messages, the 7 d / 30 d / all periods, the heatmap's shape, other accounts and
// future-dated replies left out, an empty history, the scanner's new session id field, and the time it takes on a big one.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/statsfacts/home (Checks/run.sh sets and guards it). Fake data
// only: made-up ids and project names. No session file of the Mac is read.
import Foundation
@testable import UsageDockChecks

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/statsfacts/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}

func zone(_ id: String) -> TimeZone { TimeZone(identifier: id)! }
func cal(_ tz: String, firstWeekday: Int = 2) -> Calendar {
    var c = Calendar(identifier: .gregorian); c.timeZone = zone(tz); c.firstWeekday = firstWeekday; return c
}
/// A local time in a zone.
func at(_ tz: String, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
    cal(tz).date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0) -> Date {
    cal("UTC").date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
}
func rep(_ date: Date, account: String = "a", model: String = "Opus 5.5", tokens: Int = 100, session: String = "s1") -> Reply {
    Reply(account: account, date: date, model: model, project: "p", surface: "Terminal", tokens: tokens, session: session)
}
func facts(_ rs: [Reply], now: Date, tz: String, accounts: [String] = ["a"]) -> StatsFacts {
    StatsFactsCompute.facts(replies: rs, accounts: accounts, now: now, calendar: cal(tz))
}
func daysAgo(_ n: Int, now: Date, tz: String, hour: Int = 12) -> Date {
    let c = cal(tz)
    return c.date(byAdding: .day, value: -n, to: c.date(bySettingHour: hour, minute: 0, second: 0, of: now)!)!
}

// ---------------------------------------------------------------- an empty history
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 15)
    let f = facts([], now: now, tz: tz)
    let p = f.profiles["a"]!
    for (n, r, window) in [("week", p.week, 7), ("month", p.month, 30), ("all", p.all, 0), ("combined", f.combined.all, 0)] {
        check(r.activeDays == 0 && r.currentStreak == 0 && r.longestStreak == 0 && r.replies == 0 && r.sessions == 0
              && r.tokens == 0 && r.windowDays == window, "empty \(n): zeros")
        check(r.peakHour == nil && r.favouriteModel == nil, "empty \(n): no peak hour, no favourite model")
        check(r.hourReplies == [Int](repeating: 0, count: 24), "empty \(n): 24 hours of zeros")
    }
    check(p.heatmap.count >= 26 * 7 - 6 && p.heatmap.count <= 26 * 7, "empty: the heatmap still has its 26 weeks (\(p.heatmap.count) days)")
    check(p.heatmap.allSatisfy { $0.replies == 0 && $0.tokens == 0 } && p.heatMaxReplies == 0 && p.heatMaxTokens == 0, "empty: all cells zero")
    check(f.profiles.count == 1 && StatsFactsCompute.facts(replies: [rep(now)], accounts: [], now: now, calendar: cal(tz)).profiles.isEmpty,
          "no accounts: no profiles")
    check(f.profiles["zzz"] == nil, "an account not asked for has no entry")
}

// ---------------------------------------------------------------- the heatmap's shape
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 15)            // a Thursday
    for fw in [2, 1] {                                              // Monday first, then Sunday first
        let c = cal(tz, firstWeekday: fw)
        let p = StatsFactsCompute.facts(replies: [], accounts: ["a"], now: now, calendar: c).profiles["a"]!
        let last = p.heatmap.last!, first = p.heatmap.first!
        check(last.day == c.startOfDay(for: now), "heatmap (first weekday \(fw)): ends today")
        check(last.column == 25 && first.column == 0 && first.row == 0, "heatmap (\(fw)): columns 0…25, starts at row 0")
        check(last.row == (fw == 2 ? 3 : 4), "heatmap (\(fw)): Thursday sits in row \(fw == 2 ? 3 : 4) (is \(last.row))")
        check(c.component(.weekday, from: first.day) == fw, "heatmap (\(fw)): starts on the calendar's first weekday")
        var ok = true
        for (a, b) in zip(p.heatmap, p.heatmap.dropFirst()) {
            let d = c.dateComponents([.day], from: a.day, to: b.day).day
            if d != 1 || (b.row != (a.row + 1) % 7) || (b.column != a.column + (b.row == 0 ? 1 : 0)) { ok = false }
        }
        check(ok, "heatmap (\(fw)): one cell per day, rows and columns follow")
        check(c.dateComponents([.day], from: first.day, to: last.day).day == p.heatmap.count - 1, "heatmap (\(fw)): no day dropped or doubled")
    }
    // a Gregorian day number from a non-Gregorian calendar: the same days
    var buddhist = Calendar(identifier: .buddhist); buddhist.timeZone = zone(tz); buddhist.firstWeekday = 2
    let rs = [rep(at(tz, 2026, 12, 3, 9)), rep(at(tz, 2026, 12, 2, 9))]
    let b = StatsFactsCompute.facts(replies: rs, accounts: ["a"], now: now, calendar: buddhist).profiles["a"]!
    check(b.all.currentStreak == 2 && b.all.activeDays == 2, "a Buddhist-calendar Mac: the same days (streak \(b.all.currentStreak))")
}

// ---------------------------------------------------------------- streaks
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 15)
    func f(_ ago: [Int], nowOverride: Date? = nil) -> ProfileFacts {
        facts(ago.map { rep(daysAgo($0, now: now, tz: tz)) }, now: nowOverride ?? now, tz: tz).profiles["a"]!
    }
    // today, 1, 2 ago; a gap at 3 ago; 4…9 ago (six days)
    let a = f([0, 1, 2, 4, 5, 6, 7, 8, 9])
    check(a.all.currentStreak == 3 && a.all.longestStreak == 6, "gap: all → current 3, longest 6 (\(a.all.currentStreak), \(a.all.longestStreak))")
    check(a.month.currentStreak == 3 && a.month.longestStreak == 6 && a.month.activeDays == 9, "gap: 30 d the same, 9 active days")
    check(a.week.currentStreak == 3 && a.week.longestStreak == 3 && a.week.activeDays == 6, "gap: 7 d → 3 and 3, 6 active days (\(a.week.longestStreak), \(a.week.activeDays))")
    check(a.week.windowDays == 7 && a.month.windowDays == 30 && a.all.windowDays == 10, "gap: windows 7, 30 and 10 (first reply 9 days ago, today)")
    // today still quiet: yesterday's run counts
    let b = f([1, 2, 3, 5])
    check(b.all.currentStreak == 3 && b.all.longestStreak == 3, "today empty, yesterday active: the run to yesterday (\(b.all.currentStreak))")
    // nothing yesterday or today: broken
    let c = f([2, 3, 4])
    check(c.all.currentStreak == 0 && c.all.longestStreak == 3, "two days quiet: current 0, longest kept")
    // many replies on one day are one day
    let d = facts((0..<5).map { rep(daysAgo(0, now: now, tz: tz, hour: 8 + $0)) }, now: now, tz: tz).profiles["a"]!
    check(d.all.activeDays == 1 && d.all.currentStreak == 1 && d.all.replies == 5, "five replies in one day: one active day")
    // a reply a minute after midnight and one a minute before are two days
    let m = facts([rep(at(tz, 2026, 12, 2, 23, 59)), rep(at(tz, 2026, 12, 3, 0, 1))], now: now, tz: tz).profiles["a"]!
    check(m.all.activeDays == 2 && m.all.currentStreak == 2, "23:59 and 00:01: two days")
    // a 400-day streak: the heatmap and all-time see it, 7 d and 30 d are capped
    let long = f(Array(0..<400))
    check(long.all.currentStreak == 400 && long.all.longestStreak == 400 && long.month.currentStreak == 30 && long.week.longestStreak == 7,
          "400 days: all 400, 30 d capped at 30, 7 d at 7")
    check(long.heatmap.allSatisfy { $0.replies == 1 }, "400 days: every heatmap cell has its reply")
    // a reply from a clock that was ahead is left out
    let fut = facts([rep(daysAgo(0, now: now, tz: tz)), rep(daysAgo(-3, now: now, tz: tz))], now: now, tz: tz).profiles["a"]!
    check(fut.all.replies == 1 && fut.all.activeDays == 1 && fut.heatmap.last!.replies == 1, "a reply dated after today is not counted")
}

// ---------------------------------------------------------------- daylight saving
do {
    // New York: spring forward 2027-03-14 (a 23-hour day), fall back 2026-11-01 (a 25-hour day)
    let tz = "America/New_York"
    let nowSpring = at(tz, 2027, 3, 20, 12)
    let spring = facts([rep(at(tz, 2027, 3, 13, 23, 30)), rep(at(tz, 2027, 3, 14, 0, 30)), rep(at(tz, 2027, 3, 14, 3, 30)),
                        rep(at(tz, 2027, 3, 15, 0, 10)), rep(at(tz, 2027, 3, 16, 12))], now: nowSpring, tz: tz).profiles["a"]!
    check(spring.all.activeDays == 4 && spring.all.longestStreak == 4, "spring forward: Mar 13–16 are four days, one streak (\(spring.all.activeDays), \(spring.all.longestStreak))")
    let cell = spring.heatmap.first { cal(tz).dateComponents([.month, .day], from: $0.day) == DateComponents(month: 3, day: 14) }
    check(cell?.replies == 2, "spring forward: the 23-hour day holds its two replies (\(cell?.replies ?? -1))")
    var days = Set<DateComponents>()
    for c in spring.heatmap { days.insert(cal(tz).dateComponents([.year, .month, .day], from: c.day)) }
    check(days.count == spring.heatmap.count, "spring forward: no day twice in the heatmap")
    check(spring.heatmap.last!.day == cal(tz).startOfDay(for: nowSpring), "spring forward: the heatmap ends on today")
    check(spring.heatmap.filter { $0.replies > 0 }.count == 4, "spring forward: four lit cells")
    // the day after the jump, as today: a one-hour-short day behind it
    let nowOnJump = at(tz, 2027, 3, 14, 15)
    let onJump = facts([rep(at(tz, 2027, 3, 13, 20)), rep(at(tz, 2027, 3, 14, 3, 30))], now: nowOnJump, tz: tz).profiles["a"]!
    check(onJump.all.currentStreak == 2 && onJump.week.windowDays == 7, "today is the 23-hour day: streak 2")
    // 7 d across the jump still covers seven calendar days: a reply Mar 8 is in (6 days before Mar 14), Mar 7 is out
    let w = facts([rep(at(tz, 2027, 3, 8, 12)), rep(at(tz, 2027, 3, 7, 12))], now: nowOnJump, tz: tz).profiles["a"]!
    check(w.week.replies == 1 && w.month.replies == 2, "7 d across the jump: Mar 8 in, Mar 7 out (\(w.week.replies))")

    let nowFall = at(tz, 2026, 11, 3, 12)
    let fall = facts([rep(at(tz, 2026, 10, 31, 12)),
                      rep(utc(2026, 11, 1, 4, 30)),                 // 00:30 EDT
                      rep(utc(2026, 11, 1, 5, 30)),                 // 01:30 EDT
                      rep(utc(2026, 11, 1, 6, 30)),                 // 01:30 EST: the same wall hour again
                      rep(utc(2026, 11, 2, 4, 59, 59)),             // 23:59:59 EST, still Nov 1 (the 25th hour of it)
                      rep(utc(2026, 11, 2, 5, 0, 0)),               // 00:00 EST Nov 2
                      rep(at(tz, 2026, 11, 3, 8))], now: nowFall, tz: tz).profiles["a"]!
    check(fall.all.activeDays == 4 && fall.all.longestStreak == 4 && fall.all.currentStreak == 4, "fall back: Oct 31 to Nov 3 are four days, one streak (\(fall.all.activeDays), \(fall.all.longestStreak))")
    let nov1 = fall.heatmap.first { cal(tz).dateComponents([.month, .day], from: $0.day) == DateComponents(month: 11, day: 1) }
    let nov2 = fall.heatmap.first { cal(tz).dateComponents([.month, .day], from: $0.day) == DateComponents(month: 11, day: 2) }
    check(nov1?.replies == 4 && nov2?.replies == 1, "fall back: the 25-hour day has 4 replies, Nov 2 has 1 (\(nov1?.replies ?? -1), \(nov2?.replies ?? -1))")
    check(fall.all.hourReplies[1] == 2 && fall.all.hourReplies[0] == 2 && fall.all.hourReplies[23] == 1,
          "fall back: the 1 o'clock hour that happens twice counts both (hour 1: \(fall.all.hourReplies[1]))")
    days = []
    for c in fall.heatmap { days.insert(cal(tz).dateComponents([.year, .month, .day], from: c.day)) }
    check(days.count == fall.heatmap.count, "fall back: no day twice in the heatmap")

    // a zone whose clocks skip midnight: São Paulo 2018-11-04 went from 00:00 to 01:00, so that day starts at 01:00
    let br = "America/Sao_Paulo", nowBr = at(br, 2018, 11, 8, 12)
    let sp = facts([rep(at(br, 2018, 11, 3, 23, 30)), rep(at(br, 2018, 11, 4, 1, 30)), rep(at(br, 2018, 11, 5, 9))], now: nowBr, tz: br).profiles["a"]!
    check(sp.all.activeDays == 3 && sp.all.longestStreak == 3 && sp.all.currentStreak == 0, "a day with no midnight: three days, a streak, two quiet since")
    let skip = sp.heatmap.first { cal(br).dateComponents([.month, .day], from: $0.day) == DateComponents(month: 11, day: 4) }
    check(skip?.replies == 1, "a day with no midnight: its cell is there, with its reply")
    days = []
    for c in sp.heatmap { days.insert(cal(br).dateComponents([.year, .month, .day], from: c.day)) }
    check(days.count == sp.heatmap.count, "a day with no midnight: no day twice in the heatmap")
}

// ---------------------------------------------------------------- the peak hour, in local time
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 22)
    func peak(_ hours: [Int]) -> Int? {
        facts(hours.map { rep(at(tz, 2026, 12, 2, $0, 10)) }, now: now, tz: tz).profiles["a"]!.all.peakHour
    }
    check(peak([9, 9, 9, 14, 14, 20]) == 9, "peak hour: 9 has the most")
    check(peak([14, 14, 9, 9, 20]) == 9, "peak hour: a tie goes to the earlier hour")
    check(peak([0, 0, 23]) == 0 && peak([23, 23, 0]) == 23, "peak hour: midnight and 23 o'clock")
    check(peak([]) == nil, "peak hour: none without replies")
    // local, not UTC: 23:30 UTC is 05:00 the next day in India (+5:30) and 01:30 in Kyiv (+2)
    let inKolkata = facts([rep(utc(2026, 12, 2, 23, 30))], now: at("Asia/Kolkata", 2026, 12, 3, 12), tz: "Asia/Kolkata").profiles["a"]!
    check(inKolkata.all.peakHour == 5, "peak hour is local (Kolkata: \(String(describing: inKolkata.all.peakHour)))")
    check(inKolkata.all.activeDays == 1 && inKolkata.heatmap.last!.replies == 1, "a reply from the previous UTC evening is today in Kolkata")
    let inKyiv = facts([rep(utc(2026, 12, 2, 23, 30))], now: at(tz, 2026, 12, 3, 12), tz: tz).profiles["a"]!
    check(inKyiv.all.peakHour == 1, "peak hour is local (Kyiv: \(String(describing: inKyiv.all.peakHour)))")
    // the peak hour of a period is that period's: the 7 d card ignores an old burst
    let old = (0..<5).map { _ in rep(daysAgo(20, now: now, tz: tz, hour: 3)) } + [rep(daysAgo(1, now: now, tz: tz, hour: 16))]
    let pf = facts(old, now: now, tz: tz).profiles["a"]!
    check(pf.week.peakHour == 16 && pf.month.peakHour == 3 && pf.all.peakHour == 3, "peak hour per period (7 d \(String(describing: pf.week.peakHour)), 30 d \(String(describing: pf.month.peakHour)))")
}

// ---------------------------------------------------------------- the favourite model
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 22), d = at(tz, 2026, 12, 2, 10)
    func fav(_ rs: [(String, Int)]) -> FactsModelShare? {
        facts(rs.map { rep(d, model: $0.0, tokens: $0.1) }, now: now, tz: tz).profiles["a"]!.all.favouriteModel
    }
    let a = fav([("Opus 5.5", 300), ("Sonnet 5.5", 100), ("Opus 5.5", 100)] + Array(repeating: ("Haiku 5.5", 50), count: 5))
    check(a?.name == "Opus 5.5" && a?.tokens == 400 && a?.replies == 2, "favourite: by tokens, not replies (Haiku has 5 replies) (\(String(describing: a?.name)))")
    check(abs((a?.share ?? 0) - 400.0 / 750.0) < 1e-9, "favourite: share of all tokens, 400 of 750 (\(a?.share ?? -1))")
    let t1 = fav([("Sonnet 5.5", 200), ("Opus 5.5", 100), ("Opus 5.5", 100)])
    check(t1?.name == "Opus 5.5" && t1?.share == 0.5, "tie on tokens: more replies wins (\(String(describing: t1?.name)))")
    let t2 = fav([("Sonnet 5.5", 100), ("Opus 5.5", 100)])
    check(t2?.name == "Opus 5.5", "tie on tokens and replies: the name that sorts first (\(String(describing: t2?.name)))")
    let t3 = fav([("Opus 5.5", 100), ("Sonnet 5.5", 100)])
    check(t3?.name == t2?.name, "the tie doesn't depend on the order replies came in")
    let t4 = fav([("Haiku 5.5", 0), ("Opus 5.5", 0), ("Opus 5.5", 0)])
    check(t4?.name == "Opus 5.5" && t4?.share == 2.0 / 3.0 && t4?.tokens == 0, "no tokens at all: by replies, share of replies")
    let one = fav([("Opus 5.5", 50)])
    check(one?.share == 1, "one model: 100%")
    let blank = fav([("", 50)])
    check(blank?.name == "Other", "a reply with no model is Other")
    check(fav([]) == nil, "no replies: no favourite")
    // per period
    let rs = [rep(daysAgo(1, now: now, tz: tz), model: "Sonnet 5.5", tokens: 10), rep(daysAgo(20, now: now, tz: tz), model: "Opus 5.5", tokens: 1000)]
    let pf = facts(rs, now: now, tz: tz).profiles["a"]!
    check(pf.week.favouriteModel?.name == "Sonnet 5.5" && pf.month.favouriteModel?.name == "Opus 5.5" && pf.all.favouriteModel?.name == "Opus 5.5",
          "favourite per period")
}

// ---------------------------------------------------------------- sessions, messages, periods, accounts
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 22)
    let rs = [rep(daysAgo(0, now: now, tz: tz), session: "s1"), rep(daysAgo(0, now: now, tz: tz, hour: 13), session: "s1"),
              rep(daysAgo(1, now: now, tz: tz), session: "s2"), rep(daysAgo(10, now: now, tz: tz), session: "s3"),
              rep(daysAgo(10, now: now, tz: tz, hour: 14), session: "s3"), rep(daysAgo(40, now: now, tz: tz), session: "s4"),
              rep(daysAgo(0, now: now, tz: tz), session: "")]
    let p = facts(rs, now: now, tz: tz).profiles["a"]!
    check(p.week.replies == 4 && p.week.sessions == 2, "7 d: 4 messages, 2 sessions (an empty id isn't a session) (\(p.week.replies), \(p.week.sessions))")
    check(p.month.replies == 6 && p.month.sessions == 3, "30 d: 6 messages, 3 sessions (\(p.month.replies), \(p.month.sessions))")
    check(p.all.replies == 7 && p.all.sessions == 4 && p.all.tokens == 700, "all: 7 messages, 4 sessions, 700 tokens")
    check(p.all.windowDays == 41, "all: from 40 days ago to today is 41 days (\(p.all.windowDays))")
    check(p.heatmap.reduce(0) { $0 + $1.replies } == 7, "the heatmap holds all seven (40 days is inside 26 weeks)")
    check(p.heatMaxReplies == 3 && p.heatMaxTokens == 300, "heatmap maxima: 3 replies, 300 tokens in the busiest day")
    check(p.facts(.week) == p.week && p.facts(.month) == p.month && p.facts(.all) == p.all, "facts(_:) picks the period")
    // a session that crosses days counts once per period it appears in
    let cross = facts([rep(daysAgo(1, now: now, tz: tz), session: "x"), rep(daysAgo(0, now: now, tz: tz), session: "x")], now: now, tz: tz).profiles["a"]!
    check(cross.all.sessions == 1 && cross.all.replies == 2, "one session over two days: one session, two messages")
    // 26 weeks: older replies are in all-time, not in the heatmap
    let ancient = facts([rep(daysAgo(300, now: now, tz: tz)), rep(daysAgo(0, now: now, tz: tz))], now: now, tz: tz).profiles["a"]!
    check(ancient.all.replies == 2 && ancient.heatmap.reduce(0, { $0 + $1.replies }) == 1 && ancient.all.windowDays == 301,
          "a reply 300 days ago: in all time, not in the 26 weeks")
    // two profiles and their sum; a third account's replies are ignored
    let two = facts([rep(daysAgo(0, now: now, tz: tz), account: "a", model: "Opus 5.5", session: "s1"),
                     rep(daysAgo(1, now: now, tz: tz), account: "b", model: "Sonnet 5.5", session: "s2"),
                     rep(daysAgo(0, now: now, tz: tz), account: "c", session: "s9")],
                    now: now, tz: tz, accounts: ["a", "b"])
    check(two.profiles["a"]!.all.replies == 1 && two.profiles["b"]!.all.replies == 1 && two.profiles["c"] == nil, "per profile, not leaking across")
    check(two.combined.all.replies == 2 && two.combined.all.sessions == 2 && two.combined.all.currentStreak == 2, "combined: the two profiles together, c left out")
    check(two.profiles["a"]!.all.currentStreak == 1 && two.profiles["b"]!.all.currentStreak == 1, "streaks are per profile")
    // no text is ever kept: Reply has fields for numbers and names only (the shape is the check)
    let mirror = Mirror(reflecting: rep(now)).children.map { $0.label ?? "" }
    check(!mirror.contains(where: { ["text", "content", "message", "prompt"].contains($0) }), "Reply keeps no message text field (\(mirror.joined(separator: ",")))")
}

// ---------------------------------------------------------------- the scanner reads the session id
do {
    func line(_ ts: String, _ id: String, session: String?, model: String = "claude-opus-5-5") -> String {
        var j: [String: Any] = ["type": "assistant", "timestamp": ts, "cwd": "/work/proj", "entrypoint": "cli",
                                "message": ["id": id, "model": model, "role": "assistant",
                                            "content": [["type": "text", "text": "SECRET WORDS THAT MUST NOT BE KEPT"]],
                                            "usage": ["input_tokens": 10, "output_tokens": 20, "cache_creation_input_tokens": 5]] as [String: Any]]
        if let session { j["sessionId"] = session }
        return String(data: try! JSONSerialization.data(withJSONObject: j), encoding: .utf8)!
    }
    let l1 = line("2026-12-01T10:00:00.000Z", "m1", session: "sess-1")
    let l2 = line("2026-12-01T10:01:00.000Z", "m2", session: "sess-1")
    let l3 = line("2026-12-01T10:02:00.000Z", "m3", session: "sess-2")
    let l4 = line("2026-12-01T10:03:00.000Z", "m4", session: nil)
    let user = #"{"type":"user","sessionId":"sess-1","timestamp":"2026-12-01T10:00:30.000Z"}"#
    let whole = Data((l1 + "\n" + user + "\n" + l2 + "\n" + l3 + "\n" + l4 + "\n").utf8)
    let p = StatsScanner.read(whole, account: "a", after: nil)
    check(p.replies.map(\.session) == ["sess-1", "sess-1", "sess-2", "sess-2"],
          "scanner: the session id of each reply (a line with none keeps the file's last) (\(p.replies.map(\.session)))")
    check(p.replies.map(\.tokens) == [35, 35, 35, 35] && p.replies.allSatisfy { $0.model == "Opus 5.5" }, "scanner: tokens and model as before")
    // read on from where it stopped: the new reply's session id is read too, the old ones stay
    let first = Data((l1 + "\n").utf8)
    let q = StatsScanner.read(first, account: "a", after: nil)
    let q2 = StatsScanner.read(Data((l1 + "\n" + l3 + "\n").utf8), account: "a", after: q)
    check(q.replies.count == 1 && q2.replies.map(\.session) == ["sess-1", "sess-2"], "scanner: an incremental read keeps the earlier ids and adds the new (\(q2.replies.map(\.session)))")
    // a last line not whole yet still carries its id
    let partial = StatsScanner.read(Data((l1 + "\n" + l3).utf8), account: "a", after: nil)
    check(partial.replies.map(\.session) == ["sess-1"] && partial.tail.map(\.session) == ["sess-2"], "scanner: the unfinished last line's id (\(partial.tail.map(\.session)))")
    // an incremental read seeds the session from the last reply: a line with no id after the stop keeps it
    let q3 = StatsScanner.read(Data((l1 + "\n" + l4 + "\n").utf8), account: "a", after: q)
    check(q3.replies.map(\.session) == ["sess-1", "sess-1"], "scanner: an appended line with no session id keeps the last reply's (\(q3.replies.map(\.session)))")
    // and the facts from those replies
    let f = facts(p.replies, now: utc(2026, 12, 2, 12), tz: "UTC").profiles["a"]!
    check(f.all.sessions == 2 && f.all.replies == 4 && f.all.peakHour == 10, "scanner → facts: 2 sessions, 4 messages, peak hour 10")
}

// ---------------------------------------------------------------- a big history, and no main thread
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 22)
    var rs: [Reply] = []
    rs.reserveCapacity(100_000)
    let base = now.timeIntervalSince1970
    for i in 0..<100_000 {
        rs.append(rep(Date(timeIntervalSince1970: base - Double(i) * 1_700), account: i % 2 == 0 ? "a" : "b",
                      model: i % 3 == 0 ? "Opus 5.5" : "Sonnet 5.5", tokens: 100 + i % 50, session: "s\(i / 40)"))
    }
    let t0 = Date()
    let f = facts(rs, now: now, tz: tz, accounts: ["a", "b"])
    let took = Date().timeIntervalSince(t0)
    print(String(format: "100,000 replies (two profiles and their sum): %.2f s, at -Onone", took))
    check(took < 3, "100,000 replies in under 3 s even unoptimised (\(took) s; about 1 s is usual)")
    check(f.combined.all.replies == 100_000 && f.profiles["a"]!.all.replies == 50_000, "the big history is all there")
    // the facts' work is on days, not replies: from the digests of those replies it is quick whatever their number
    let digests = ["a": StatsFactsCompute.digest(of: rs.filter { $0.account == "a" }, calendar: cal(tz)),
                   "b": StatsFactsCompute.digest(of: rs.filter { $0.account == "b" }, calendar: cal(tz))]
    let t1 = Date()
    let again = StatsFactsCompute.facts(days: digests, accounts: ["a", "b"], now: now, calendar: cal(tz))
    let tookDays = Date().timeIntervalSince(t1)
    print(String(format: "the same from their digests (%d days): %.3f s", digests["a"]!.count + digests["b"]!.count, tookDays))
    check(again == f && tookDays < 0.5, "facts from the digests are the same as from the replies, and quick (\(tookDays) s)")
    // the model works off the main thread by construction: reload() only hops to a global queue and back
    func source(_ name: String) -> String {
        (try? String(contentsOfFile: #filePath.replacingOccurrences(of: "Checks/statsfacts/main.swift", with: "Sources/\(name)"), encoding: .utf8)) ?? ""
    }
    let src = source("StatsFacts.swift"), scanSrc = source("StatsFactsScanner.swift")
    check(src.contains("DispatchQueue.global(qos: .utility).async") && src.contains("StatsFactsScanner.days(for: roots, calendar: cal, existing:"),
          "the model's scan and sums run on a background queue, through the facts scanner's digests")
    check(!src.contains("import SwiftUI") && !src.contains("import AppKit") && !scanSrc.contains("import SwiftUI") && !scanSrc.contains("import AppKit"),
          "the facts' files import no UI framework (new UI goes in audit_ui)")
    check(!src.contains(".distantPast") && !scanSrc.contains("StatsScanner.replies("), "the facts never ask the scanner for replies: none of them is kept")
    check(src.contains("Owner: the usage history's view"), "the file says who owns the model")
}

// ---------------------------------------------------------------- the weekday, the oldest day on disk, the clean-up
do {
    let tz = "Europe/Kyiv", now = at(tz, 2026, 12, 3, 22)                  // a Thursday
    // 2026-12-01 is a Tuesday: two replies there, one on Wednesday the 2nd
    let rs = [rep(at(tz, 2026, 12, 1, 9)), rep(at(tz, 2026, 12, 1, 15)), rep(at(tz, 2026, 12, 2, 9))]
    let p = facts(rs, now: now, tz: tz).profiles["a"]!
    check(p.all.peakWeekday == 3 && p.all.weekdayReplies[2] == 2 && p.all.weekdayReplies[3] == 1, "peak weekday: Tuesday (3) with 2 of 3 (\(String(describing: p.all.peakWeekday)))")
    // a tie goes to the earlier weekday in the calendar's week: Monday first, so Tuesday before Wednesday; Sunday first the same
    let tie = facts([rep(at(tz, 2026, 12, 1, 9)), rep(at(tz, 2026, 12, 2, 9))], now: now, tz: tz).profiles["a"]!
    check(tie.all.peakWeekday == 3, "peak weekday: a tie goes to the earlier day of the week")
    let sunTie = [rep(at(tz, 2026, 11, 29, 9)), rep(at(tz, 2026, 11, 30, 9))]               // a Sunday and a Monday
    check(StatsFactsCompute.facts(replies: sunTie, accounts: ["a"], now: now, calendar: cal(tz, firstWeekday: 2)).profiles["a"]!.all.peakWeekday == 2
          && StatsFactsCompute.facts(replies: sunTie, accounts: ["a"], now: now, calendar: cal(tz, firstWeekday: 1)).profiles["a"]!.all.peakWeekday == 1,
          "peak weekday: with Monday first the Monday wins a tie with Sunday, with Sunday first the Sunday does")
    check(facts([], now: now, tz: tz).profiles["a"]!.all.peakWeekday == nil, "peak weekday: none without replies")
    // the oldest day on disk, and the days before it
    let old = facts([rep(daysAgo(40, now: now, tz: tz)), rep(daysAgo(0, now: now, tz: tz))], now: now, tz: tz).profiles["a"]!
    check(old.oldestDay == cal(tz).startOfDay(for: daysAgo(40, now: now, tz: tz)), "the oldest day with a reply on disk")
    let before = old.heatmap.filter { $0.beforeHistory }
    check(!before.isEmpty && before.allSatisfy { $0.day < old.oldestDay! && $0.replies == 0 } && old.heatmap.filter { !$0.beforeHistory }.allSatisfy { $0.day >= old.oldestDay! },
          "the heatmap greys out the days before it (\(before.count) of \(old.heatmap.count)), and none from it on")
    check(old.heatmap.filter { !$0.beforeHistory && $0.replies == 0 }.count == 39, "a quiet day after it is empty, not grey (39 of them)")
    let none = facts([], now: now, tz: tz).profiles["a"]!
    check(none.oldestDay == nil && none.heatmap.allSatisfy { !$0.beforeHistory }, "no history at all: no oldest day, nothing greyed")
    // the clean-up's days are carried along; each account once in the sum
    let kept = StatsFactsCompute.facts(days: ["a": StatsFactsCompute.digest(of: [rep(now)], calendar: cal(tz))], accounts: ["a", "a"], now: now,
                                       calendar: cal(tz), retentionDays: 30)
    check(kept.retentionDays == 30 && StatsFacts.empty.retentionDays == nil, "the clean-up's days are carried along (nil when unknown)")
    check(kept.combined.all.replies == 1 && kept.profiles.count == 1, "an account named twice is counted once in the sum")
}

// ---------------------------------------------------------------- the facts scanner: digests of files, read once
do {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: home).appendingPathComponent("claudes")
    try? fm.removeItem(at: root)
    func put(_ acct: String, _ file: String, _ text: String, append: Bool = false) {
        let dir = root.appendingPathComponent(acct).appendingPathComponent("projects").appendingPathComponent("-proj")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(file)
        if append, let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
        else { try? Data(text.utf8).write(to: url) }
    }
    func line(_ ts: String, _ id: String, session: String, model: String = "claude-opus-5-5", tokens: Int = 30) -> String {
        let j: [String: Any] = ["type": "assistant", "timestamp": ts, "sessionId": session, "cwd": "/work/proj", "entrypoint": "cli",
                                "message": ["id": id, "model": model, "role": "assistant",
                                            "content": [["type": "text", "text": "WORDS THAT MUST NOT BE KEPT"]],
                                            "usage": ["input_tokens": tokens - 20, "output_tokens": 20]] as [String: Any]]
        return String(data: try! JSONSerialization.data(withJSONObject: j, options: [.sortedKeys]), encoding: .utf8)! + "\n"
    }
    func roots() -> [(id: String, projects: URL)] {
        ["a", "b"].map { (id: $0, projects: root.appendingPathComponent($0).appendingPathComponent("projects")) }
    }
    UserDefaults.standard.removeObject(forKey: DashboardPrefs.historyKey)
    StatsFactsScanner.forget()
    let kyiv = cal("Europe/Kyiv")
    // two accounts; "a" has an old file (a year back) and a new one, "b" one
    put("a", "old.jsonl", line("2025-12-01T10:00:00.000Z", "o1", session: "so"))
    put("a", "new.jsonl", line("2026-12-01T22:30:00.000Z", "n1", session: "sn") + line("2026-12-02T08:00:00.000Z", "n2", session: "sn", model: "claude-sonnet-5-5"))
    put("b", "b.jsonl", line("2026-12-02T09:00:00.000Z", "b1", session: "sb"))
    let r0 = StatsFactsScanner.filesRead, l0 = StatsFactsScanner.linesRead
    let d1 = StatsFactsScanner.days(for: roots(), calendar: kyiv)
    let day = { (y: Int, m: Int, d: Int) in StatsFactsCompute.dayNumber(y, m, d) }
    check(d1["a"]?.count == 2 && d1["b"]?.count == 1, "scanner: a's two days (a year apart) and b's one (\(d1["a"]?.count ?? -1), \(d1["b"]?.count ?? -1))")
    check(d1["a"]?[day(2026, 12, 2)]?.replies == 2 && d1["a"]?[day(2026, 12, 2)]?.hours[0] == 1 && d1["a"]?[day(2026, 12, 2)]?.hours[10] == 1,
          "scanner: 22:30 UTC on Dec 1 is Dec 2 00:30 in Kyiv, 08:00 UTC is 10:00")
    check(d1["a"]?[day(2025, 12, 1)]?.replies == 1, "scanner: the old file's reply is there, a year back, with no cut-off")
    check(StatsFactsScanner.filesRead - r0 == 3 && StatsFactsScanner.linesRead - l0 == 4, "scanner: three files and four lines read the first time (\(StatsFactsScanner.filesRead - r0), \(StatsFactsScanner.linesRead - l0))")
    check(StatsFactsScanner.kept == 3, "scanner: a digest for each file")
    // nothing changed: no file is read
    _ = StatsFactsScanner.days(for: roots(), calendar: kyiv)
    check(StatsFactsScanner.filesRead - r0 == 3 && StatsFactsScanner.linesRead - l0 == 4, "scanner: the next look reads no file (the per-file stat only)")
    // a line appended: only that line is read; a response split over two lines is one reply; a line half written waits
    put("a", "new.jsonl", line("2026-12-02T08:05:00.000Z", "n3", session: "sn") + line("2026-12-02T08:05:00.000Z", "n3", session: "sn")
        + String(line("2026-12-02T08:06:00.000Z", "n4", session: "sn").dropLast(20)), append: true)
    let d2 = StatsFactsScanner.days(for: roots(), calendar: kyiv)
    check(StatsFactsScanner.filesRead - r0 == 4 && StatsFactsScanner.linesRead - l0 == 6, "scanner: an append reads the file from where it stopped: two new lines (\(StatsFactsScanner.linesRead - l0 - 4))")
    check(d2["a"]?[day(2026, 12, 2)]?.replies == 3, "scanner: the same response twice is one reply, the half-written line isn't counted yet (\(d2["a"]?[day(2026, 12, 2)]?.replies ?? -1))")
    put("a", "new.jsonl", String(line("2026-12-02T08:06:00.000Z", "n4", session: "sn").suffix(20)), append: true)
    let d3 = StatsFactsScanner.days(for: roots(), calendar: kyiv)
    check(d3["a"]?[day(2026, 12, 2)]?.replies == 4, "scanner: once whole, the line counts (\(d3["a"]?[day(2026, 12, 2)]?.replies ?? -1))")
    check(d3["a"]?[day(2026, 12, 2)]?.sessions == ["sn"] && d3["a"]?[day(2026, 12, 2)]?.models["Sonnet 5.5"]?.replies == 1 && d3["a"]?[day(2026, 12, 2)]?.models["Opus 5.5"]?.replies == 3,
          "scanner: sessions and models per day")
    // a rewritten file (other first bytes) is read again from the start
    put("b", "b.jsonl", #"{"type":"user","sessionId":"sx","note":"another file begins differently"}"# + "\n"
        + line("2026-12-02T10:00:00.000Z", "x1", session: "sx") + line("2026-12-02T11:00:00.000Z", "x2", session: "sx") + line("2026-12-02T12:00:00.000Z", "x3", session: "sx"))
    let d4 = StatsFactsScanner.days(for: roots(), calendar: kyiv)
    check(d4["b"]?[day(2026, 12, 2)]?.replies == 3 && d4["b"]?[day(2026, 12, 2)]?.sessions == ["sx"], "scanner: a rewritten file starts again (its old digest is not added to)")
    // a time zone change: every reply bucketed again in the new zone (the known choice, StatsFacts.swift)
    let la = cal("America/Los_Angeles")
    let before = StatsFactsScanner.filesRead
    let d5 = StatsFactsScanner.days(for: roots(), calendar: la)
    check(StatsFactsScanner.filesRead - before == 3, "time zone: a change of zone reads every file again")
    check(d5["a"]?[day(2026, 12, 1)]?.replies == 1 && d5["a"]?[day(2026, 12, 1)]?.hours[14] == 1 && d5["a"]?[day(2026, 12, 2)]?.replies == 3,
          "time zone: 22:30 UTC on Dec 1 is Dec 1 14:30 in Los Angeles, not Dec 2 (\(d5["a"]?[day(2026, 12, 1)]?.replies ?? -1) on the 1st)")
    // the facts built from it follow the zone too: the same replies, a different streak
    let nowLA = at("America/Los_Angeles", 2026, 12, 2, 12)
    let fl = StatsFactsCompute.facts(days: d5, accounts: ["a"], now: nowLA, calendar: la).profiles["a"]!
    check(fl.all.currentStreak == 2 && fl.week.activeDays == 2, "time zone: the facts in Los Angeles: Dec 1 and Dec 2 are two days (\(fl.all.currentStreak))")
    // a file Claude Code's clean-up deleted loses its digest
    try? fm.removeItem(at: root.appendingPathComponent("a/projects/-proj/old.jsonl"))
    let d6 = StatsFactsScanner.days(for: roots(), calendar: la)
    check(d6["a"]?[day(2025, 12, 1)] == nil && StatsFactsScanner.kept == 2, "a file deleted by the clean-up is gone from the facts, and its digest with it (\(StatsFactsScanner.kept) kept)")
    // a digest keeps no reply and no text
    let shape = Mirror(reflecting: StatsFactsScanner.FileDigest()).children.map { $0.label ?? "" }
    check(shape == ["offset", "head", "last", "seen", "session", "days"], "a digest holds an offset, the file's first bytes and those before the stop, a ring of hashes, the last session id and days only (\(shape))")
    let dayShape = Mirror(reflecting: FactsDay()).children.map { $0.label ?? "" }
    check(dayShape == ["replies", "tokens", "hours", "models", "sessions"], "a day holds counts, model names and session ids only (\(dayShape))")
    // the facts scan holds the scan lock a file at a time: a scan asked for meanwhile is not kept waiting for the whole history
    let gate = DispatchSemaphore(value: 0)
    let big = (0..<200).map { i in line("2026-12-02T10:\(String(format: "%02d", i % 60)):00.000Z", "big\(i)", session: "sbig") }.joined()
    for n in 0..<30 { put("b", "big\(n).jsonl", big) }
    DispatchQueue.global().async {
        _ = StatsFactsScanner.days(for: roots(), calendar: la)
        gate.signal()
    }
    var gotLock = 0
    for _ in 0..<50 {
        if StatsScanner.underScanLock({ true }) { gotLock += 1 }
        usleep(2_000)
    }
    gate.wait()
    check(gotLock == 50, "the facts scan lets the scan lock go between files: 50 of 50 asks for it were served meanwhile")
    // a response whose lines are written apart: a second line of a response read before is not a new reply (the ids of the
    // last 256 responses of a file are kept for it)
    put("a", "new.jsonl", line("2026-12-02T08:00:00.000Z", "n2", session: "sn", model: "claude-sonnet-5-5"), append: true)
    let dSplit = StatsFactsScanner.days(for: [roots()[0]], calendar: la)
    check(dSplit["a"]?[day(2026, 12, 2)]?.replies == 3 && dSplit["a"]?[day(2026, 12, 2)]?.models["Sonnet 5.5"]?.replies == 1,
          "a response split across a read boundary counts once (its second line is a read later): replies stay as they were")
    // the ring: 256 ids kept, no more; an id older than that is new again, a recent one is not
    var ring = StatsFactsScanner.RecentIDs()
    for i in 0..<300 { _ = ring.insert(StatsFactsScanner.hash("r\(i)")) }
    check(ring.count == 256, "the ring of recent response ids holds 256, not one for every reply (\(ring.count))")
    check(ring.insert(StatsFactsScanner.hash("r299")) == false && ring.insert(StatsFactsScanner.hash("r100")) == false, "a recent id is still told apart")
    check(ring.insert(StatsFactsScanner.hash("r0")) == true && ring.count == 256, "an id older than the ring is new again, and the ring stays at 256")
    // a file of 1,000 responses keeps a ring of 256 and all its replies in the day
    let long = (0..<1000).map { i in line("2026-12-03T10:00:00.000Z", "L\(i)", session: "sl") }.joined()
    put("c", "long.jsonl", long)
    let dLong = StatsFactsScanner.days(for: [(id: "c", projects: root.appendingPathComponent("c").appendingPathComponent("projects"))], calendar: la)
    check(dLong["c"]?[day(2026, 12, 3)]?.replies == 1000, "a long file: all 1,000 replies are in its day")
    // a file replaced by another (a new inode) is read from the start even when it begins with the same bytes, is as long as
    // the old offset needs, and holds the same timestamps; and one written over in place is read from the start too
    func sameShape(_ model: String, _ idPrefix: String, _ stamp: String) -> String {
        line("2026-11-20T\(stamp):00.000Z", "\(idPrefix)1", session: "se", model: model) + line("2026-11-20T\(stamp):01.000Z", "\(idPrefix)2", session: "se", model: model)
    }
    let cRoot = [(id: "e", projects: root.appendingPathComponent("e").appendingPathComponent("projects"))]
    put("e", "ident.jsonl", sameShape("claude-opus-5-5", "i", "10:00"))
    _ = StatsFactsScanner.days(for: cRoot, calendar: la)
    /// Another file in the old one's place: written beside it first, so it has an inode of its own (a file made after the old
    /// one is removed could be given the same number), then moved over its name.
    func replaceFile(_ acct: String, _ name: String, with text: String) {
        put(acct, name + ".part", text)
        let dir = root.appendingPathComponent(acct).appendingPathComponent("projects").appendingPathComponent("-proj")
        try? fm.removeItem(at: dir.appendingPathComponent(name))
        try? fm.moveItem(at: dir.appendingPathComponent(name + ".part"), to: dir.appendingPathComponent(name))
    }
    replaceFile("e", "ident.jsonl", with: sameShape("claude-opus-5-4", "j", "10:00") + line("2026-11-20T10:02:00.000Z", "j3", session: "se", model: "claude-opus-5-4"))
    let dIdent = StatsFactsScanner.days(for: cRoot, calendar: la)
    let ident = dIdent["e"]?[day(2026, 11, 20)]
    check(ident?.replies == 3 && ident?.models["Opus 5.4"]?.replies == 3 && ident?.models["Opus 5.5"] == nil,
          "another file in the same place (a new inode) is read from the start, though it begins with the same bytes: nothing of the old (\(String(describing: ident?.models)))")
    put("e", "inplace.jsonl", sameShape("claude-opus-5-5", "p", "11:00"))
    _ = StatsFactsScanner.days(for: cRoot, calendar: la)
    put("e", "inplace.jsonl", sameShape("claude-opus-5-4", "q", "11:30") + line("2026-11-20T11:32:00.000Z", "q3", session: "se", model: "claude-opus-5-4"))     // over the same file
    let dIn = StatsFactsScanner.days(for: cRoot, calendar: la)["e"]?[day(2026, 11, 20)]
    check(dIn?.replies == 6 && dIn?.models["Opus 5.4"]?.replies == 6 && dIn?.models["Opus 5.5"] == nil,
          "a file written over in place (the bytes before the old stop changed) is read from the start too (\(String(describing: dIn?.models)))")
    // the same two cases in StatsScanner (the 30-day replies), which had the first-64-bytes test only
    func entry(_ id: String) -> AccountEntry { AccountEntry(id: id, name: id, label: id.uppercased(), configDir: root.appendingPathComponent(id).path) }
    put("f", "ident.jsonl", sameShape("claude-opus-5-5", "i", "10:00"))
    let f1 = StatsScanner.replies(for: [entry("f")], since: .distantPast)
    check(f1.count == 2 && f1.allSatisfy { $0.model == "Opus 5.5" }, "StatsScanner: the first look")
    replaceFile("f", "ident.jsonl", with: sameShape("claude-opus-5-4", "j", "10:00") + line("2026-11-20T10:02:00.000Z", "j3", session: "se", model: "claude-opus-5-4"))
    let f2 = StatsScanner.replies(for: [entry("f")], since: .distantPast)
    check(f2.count == 3 && f2.allSatisfy { $0.model == "Opus 5.4" }, "StatsScanner: a new inode in the same place is read from the start (\(f2.map(\.model)))")
    put("f", "inplace.jsonl", sameShape("claude-opus-5-5", "p", "11:00"))
    _ = StatsScanner.replies(for: [entry("f")], since: .distantPast)
    put("f", "inplace.jsonl", sameShape("claude-opus-5-4", "q", "11:30") + line("2026-11-20T11:32:00.000Z", "q3", session: "se", model: "claude-opus-5-4"))
    let f3 = StatsScanner.replies(for: [entry("f")], since: .distantPast).filter { $0.date >= kyiv.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 13))! }
    check(f3.count == 3 && f3.allSatisfy { $0.model == "Opus 5.4" }, "StatsScanner: a file written over in place is read from the start (\(f3.map(\.model)))")
    // digests of a profile that is no more go (those of one only left out, hidden, stay)
    let kept0 = StatsFactsScanner.kept
    _ = StatsFactsScanner.days(for: [roots()[0]], calendar: la, existing: ["a", "b", "c", "e"])
    check(StatsFactsScanner.kept == kept0, "a hidden profile's digests stay (the profile still exists)")
    _ = StatsFactsScanner.days(for: [roots()[0]], calendar: la, existing: ["a"])
    check(StatsFactsScanner.kept == 1, "profiles that are no more lose their digests: only a's one file is left (\(StatsFactsScanner.kept))")
    // usage history off: nothing is read and every digest goes
    UserDefaults.standard.set(false, forKey: DashboardPrefs.historyKey)
    check(StatsFactsScanner.days(for: roots(), calendar: la).isEmpty, "usage history off: no file is opened")
    StatsScanner.forget()
    check(StatsFactsScanner.kept == 0, "usage history off: forget() lets every digest go")
    UserDefaults.standard.removeObject(forKey: DashboardPrefs.historyKey)
    try? fm.removeItem(at: root)
}

print("statsfacts: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
