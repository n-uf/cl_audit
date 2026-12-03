// The stats card's numbers (Sources/StatsFacts.swift) on fixture replies: a streak across a gap, today still empty, days of
// 23 and 25 hours (daylight saving) and a zone whose midnight doesn't exist, the peak hour in local time and its ties, the
// favourite model and its ties, sessions and messages, the 7 d / 30 d / all periods, the heatmap's shape, other accounts and
// future-dated replies left out, an empty history, the scanner's new session id field, and the time it takes on a big one.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/statsfacts/home (Checks/run.sh sets and guards it). Fake data
// only: made-up ids and project names. No session file of the Mac is read.
import Foundation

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
        check(r.activeDays == 0 && r.currentStreak == 0 && r.longestStreak == 0 && r.messages == 0 && r.sessions == 0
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
    check(d.all.activeDays == 1 && d.all.currentStreak == 1 && d.all.messages == 5, "five replies in one day: one active day")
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
    check(fut.all.messages == 1 && fut.all.activeDays == 1 && fut.heatmap.last!.replies == 1, "a reply dated after today is not counted")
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
    check(w.week.messages == 1 && w.month.messages == 2, "7 d across the jump: Mar 8 in, Mar 7 out (\(w.week.messages))")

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
    check(p.week.messages == 4 && p.week.sessions == 2, "7 d: 4 messages, 2 sessions (an empty id isn't a session) (\(p.week.messages), \(p.week.sessions))")
    check(p.month.messages == 6 && p.month.sessions == 3, "30 d: 6 messages, 3 sessions (\(p.month.messages), \(p.month.sessions))")
    check(p.all.messages == 7 && p.all.sessions == 4 && p.all.tokens == 700, "all: 7 messages, 4 sessions, 700 tokens")
    check(p.all.windowDays == 41, "all: from 40 days ago to today is 41 days (\(p.all.windowDays))")
    check(p.heatmap.reduce(0) { $0 + $1.replies } == 7, "the heatmap holds all seven (40 days is inside 26 weeks)")
    check(p.heatMaxReplies == 3 && p.heatMaxTokens == 300, "heatmap maxima: 3 replies, 300 tokens in the busiest day")
    check(p.facts(.week) == p.week && p.facts(.month) == p.month && p.facts(.all) == p.all, "facts(_:) picks the period")
    // a session that crosses days counts once per period it appears in
    let cross = facts([rep(daysAgo(1, now: now, tz: tz), session: "x"), rep(daysAgo(0, now: now, tz: tz), session: "x")], now: now, tz: tz).profiles["a"]!
    check(cross.all.sessions == 1 && cross.all.messages == 2, "one session over two days: one session, two messages")
    // 26 weeks: older replies are in all-time, not in the heatmap
    let ancient = facts([rep(daysAgo(300, now: now, tz: tz)), rep(daysAgo(0, now: now, tz: tz))], now: now, tz: tz).profiles["a"]!
    check(ancient.all.messages == 2 && ancient.heatmap.reduce(0, { $0 + $1.replies }) == 1 && ancient.all.windowDays == 301,
          "a reply 300 days ago: in all time, not in the 26 weeks")
    // two profiles and their sum; a third account's replies are ignored
    let two = facts([rep(daysAgo(0, now: now, tz: tz), account: "a", model: "Opus 5.5", session: "s1"),
                     rep(daysAgo(1, now: now, tz: tz), account: "b", model: "Sonnet 5.5", session: "s2"),
                     rep(daysAgo(0, now: now, tz: tz), account: "c", session: "s9")],
                    now: now, tz: tz, accounts: ["a", "b"])
    check(two.profiles["a"]!.all.messages == 1 && two.profiles["b"]!.all.messages == 1 && two.profiles["c"] == nil, "per profile, not leaking across")
    check(two.combined.all.messages == 2 && two.combined.all.sessions == 2 && two.combined.all.currentStreak == 2, "combined: the two profiles together, c left out")
    check(two.profiles["a"]!.all.currentStreak == 1 && two.profiles["b"]!.all.currentStreak == 1, "streaks are per profile")
    // no text is ever kept: Reply has fields for numbers and names only (the shape is the check)
    let mirror = Mirror(reflecting: rep(now)).children.map { $0.label ?? "" }
    check(!mirror.contains(where: { ["text", "content", "message", "prompt"].contains($0) }), "Reply keeps no message text field (\(mirror.joined(separator: ",")))")
}

// ---------------------------------------------------------------- the scanner reads the session id
do {
    func line(_ ts: String, _ id: String, session: String?, model: String = "claude-opus-5-5") -> String {
        var j: [String: Any] = ["type": "assistant", "timestamp": ts, "cwd": "/Users/x/proj", "entrypoint": "cli",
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
    // and the facts from those replies
    let f = facts(p.replies, now: utc(2026, 12, 2, 12), tz: "UTC").profiles["a"]!
    check(f.all.sessions == 2 && f.all.messages == 4 && f.all.peakHour == 10, "scanner → facts: 2 sessions, 4 messages, peak hour 10")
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
    check(took < 15, "100,000 replies in under 15 s even unoptimised (\(took) s)")
    check(f.combined.all.messages == 100_000 && f.profiles["a"]!.all.messages == 50_000, "the big history is all there")
    // the model works off the main thread by construction: reload() only hops to a global queue and back
    let src = (try? String(contentsOfFile: #filePath.replacingOccurrences(of: "Checks/statsfacts/main.swift", with: "Sources/StatsFacts.swift"), encoding: .utf8)) ?? ""
    check(src.contains("DispatchQueue.global(qos: .utility).async") && src.contains("StatsScanner.replies(for: entries, since: .distantPast)"),
          "the model's scan and sums run on a background queue, through the scanner's own cache")
    check(!src.contains("import SwiftUI") && !src.contains("import AppKit"), "StatsFacts.swift imports no UI framework (new UI goes in audit_ui)")
}

print("statsfacts: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
