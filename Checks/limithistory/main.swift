// "What used my limit", the data and logic (Sources/LimitHistory.swift): the percent snapshots kept per profile (rotation, the
// plateau record, owner-only files, no address or token), the join of a window's percent change with the replies in it
// (likely drivers, ranked by token share), the pace line, and the spike alert through the reader (once per spike; none at the
// first read, none for stale numbers, none with alerts off).
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/limithistory/home (Checks/run.sh sets and guards it). Fake data
// only: example.com addresses, made-up ids and projects. Nothing here reads the real Keychain, the real session files or Terminal.
import AppKit
import audit_ui
import Foundation
import ProfileCore
@testable import UsageDockChecks

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/limithistory/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func min(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }          // minutes from t0
let weekEnd = t0.addingTimeInterval(3 * 86400), fiveEnd = t0.addingTimeInterval(3 * 3600)
func snap(_ m: Double, five: Double? = nil, week: Double? = nil, fiveResets: Date? = nil, weekResets: Date? = nil, who: String? = "a") -> LimitSnapshot {
    LimitSnapshot(at: min(m), five: five, fiveResets: five == nil ? nil : (fiveResets ?? fiveEnd),
                  week: week, weekResets: week == nil ? nil : (weekResets ?? weekEnd), who: who)
}
func folder(_ n: String) -> URL { URL(fileURLWithPath: home + "/lh-" + n) }

// MARK: 1. snapshots
do {
    // rotation: the current week and the one before stay (the cut is two weeks before the newest week reset)
    var list: [LimitSnapshot] = []
    for d in stride(from: -25, through: -1, by: 1) {
        list = LimitHistory.adding(snap(Double(d) * 1440, week: Double(abs(d) % 90) + 1), to: list)
    }
    let cut = weekEnd.addingTimeInterval(-14 * 86400)
    check(list.allSatisfy { $0.at >= cut }, "no reading older than the previous week is kept")
    check(list.count == 11, "days -11…-1 stay (the cut is 11 days before the reading): \(list.count)")
    check(list.first.map { $0.at >= cut } == true && list.last?.at == min(-1440), "newest kept, oldest dropped")
    // a reading older than the cut at the front never comes back in
    list = LimitHistory.adding(snap(-30 * 1440, week: 5), to: list)
    check(list.count == 11, "a very old reading is dropped at once")
    // the plateau: the same numbers again only move the last record's time
    var q: [LimitSnapshot] = []
    for m in stride(from: 0.0, through: 50.0, by: 10) { q = LimitHistory.adding(snap(m, five: 20, week: 30), to: q) }
    check(q.count == 2 && q[0].at == min(0) && q[1].at == min(50), "a quiet stretch is two records (first and last): \(q.count)")
    q = LimitHistory.adding(snap(60, five: 21, week: 30), to: q)
    check(q.count == 3 && q[1].at == min(50), "a change is a record of its own")
    // another account's numbers are not the same plateau
    var w: [LimitSnapshot] = []
    w = LimitHistory.adding(snap(0, week: 30, who: "a"), to: w); w = LimitHistory.adding(snap(5, week: 30, who: "a"), to: w)
    w = LimitHistory.adding(snap(10, week: 30, who: "b"), to: w)
    check(w.count == 3, "another account's reading is never folded into the plateau")
    // the safety cap
    var big: [LimitSnapshot] = (0..<(LimitHistory.maxRecords + 5)).map { snap(Double($0) * 0.01, week: Double($0 % 2) + 1) }
    big = LimitHistory.adding(snap(1000, week: 50), to: big)
    check(big.count == LimitHistory.maxRecords && big.last?.at == min(1000), "the file is capped: \(big.count)")

    // the file: kept, read back, owner-only, and no address, token or text in it
    let f = folder("files")
    try? fm.removeItem(at: f)
    var u = Usage(fiveHour: 12.5, fiveHourResets: fiveEnd, weekly: 30, weeklyResets: weekEnd, fetchedAt: min(0), source: "Anthropic")
    u.credits = nil
    check(LimitHistory.record(u, profile: "p1", owner: "00000000-0000-4000-8000-000000000001", lastSpike: nil, now: min(0), in: f) == nil,
          "the first reading is no spike")
    u.fetchedAt = min(10); u.weekly = 31
    _ = LimitHistory.record(u, profile: "p1", owner: "00000000-0000-4000-8000-000000000001", lastSpike: nil, now: min(10), in: f)
    check(LimitHistory.load("p1", in: f).count == 2, "the readings are in memory at once (no file work on the reading's thread)")
    LimitHistory.flush()                                       // the write is on its own queue
    let back = LimitHistory.readFile("p1", in: f, now: min(100))
    check(back.count == 2 && back[0].week == 30 && back[1].week == 31 && back[0].five == 12.5 && back[0].fiveResets == fiveEnd,
          "two readings, read back from the file with both limits and their reset times")
    check(back[0].who?.count == 8 && back[0].who != "00000000-0000-4000-8000-000000000001", "the account is a short hash, not its id")
    let attrs = (try? fm.attributesOfItem(atPath: f.appendingPathComponent("p1.json").path)) ?? [:]
    let dirAttrs = (try? fm.attributesOfItem(atPath: f.path)) ?? [:]
    check((attrs[.posixPermissions] as? Int) == 0o600 && (dirAttrs[.posixPermissions] as? Int) == 0o700, "owner-only: the file 0600, the folder 0700")
    let text = (try? String(contentsOf: f.appendingPathComponent("p1.json"), encoding: .utf8)) ?? ""
    check(!text.isEmpty && !text.contains("@") && !text.contains("0000-4000") && !text.lowercased().contains("token"), "no address, id or token in the file: \(text)")
    check(LimitHistory.load("other", in: f).isEmpty, "a profile with no file has none")
    check(!(try? fm.contentsOfDirectory(atPath: f.path))!.contains { $0.hasSuffix(".next") || $0.hasSuffix(".tmp") }, "no staging file is left behind")
    // a broken file is no history (and the next reading makes it again)
    try? Data("{not json".utf8).write(to: f.appendingPathComponent("p2.json"))
    check(LimitHistory.load("p2", in: f).isEmpty, "a broken file reads as nothing")
    _ = LimitHistory.record(u, profile: "p2", owner: "x", lastSpike: nil, now: min(10), in: f)
    LimitHistory.flush()
    check(LimitHistory.readFile("p2", in: f, now: min(100)).count == 1, "the next reading makes the file again")
    // a file over the cap, a link, a file that isn't ours: no history
    try? Data(count: LimitHistory.maxFileBytes + 1).write(to: f.appendingPathComponent("p4.json"))
    check(LimitHistory.load("p4", in: f).isEmpty, "a file over the size cap is not read")
    try? fm.createSymbolicLink(atPath: f.appendingPathComponent("p7.json").path, withDestinationPath: f.appendingPathComponent("p1.json").path)
    check(LimitHistory.readFile("p7", in: f, now: min(100)).count == 0 && LimitHistory.readFile("p1", in: f, now: min(100)).count == 2, "a link is not followed")
    // records dated after now are a wrong clock's
    LimitHistory.save([snap(0, week: 1), snap(500, week: 2)], for: "p8", in: f)
    LimitHistory.flush()
    check(LimitHistory.readFile("p8", in: f, now: min(100)).map(\.at) == [min(0)], "a record from the future is dropped when the file is read")
    // an old folder with loose modes is made private again; a folder that is a link is never written to
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
    LimitHistory.save([snap(0, week: 1)], for: "p9", in: f); LimitHistory.flush()
    check(((try? fm.attributesOfItem(atPath: f.path))?[.posixPermissions] as? Int) == 0o700, "an existing folder is set to 0700")
    let real = folder("real"), linked = folder("linked")
    try? fm.removeItem(at: real); try? fm.removeItem(at: linked)
    try? fm.createDirectory(at: real, withIntermediateDirectories: true)
    try? fm.createSymbolicLink(atPath: linked.path, withDestinationPath: real.path)
    LimitHistory.save([snap(0, week: 1)], for: "p10", in: linked); LimitHistory.flush()
    check((try? fm.contentsOfDirectory(atPath: real.path))?.isEmpty == true, "a folder that is a link is not written through")
    try? fm.removeItem(at: real); try? fm.removeItem(at: linked)
    // a reading older than the newest kept is left out (a clock set back, a late reading); a later one is added
    var late = Usage(fiveHour: 5, fiveHourResets: fiveEnd, weekly: 50, weeklyResets: weekEnd, fetchedAt: min(30), source: "Anthropic")
    _ = LimitHistory.record(late, profile: "p11", owner: "x", lastSpike: nil, now: min(30), in: f)
    late.fetchedAt = min(20); late.weekly = 90
    check(LimitHistory.record(late, profile: "p11", owner: "x", lastSpike: nil, now: min(30), in: f) == nil
          && LimitHistory.load("p11", in: f).map(\.week) == [50], "an out-of-order reading is not kept")
    late.fetchedAt = min(40); late.weekly = 51
    _ = LimitHistory.record(late, profile: "p11", owner: "x", lastSpike: nil, now: min(40), in: f)
    check(LimitHistory.load("p11", in: f).map(\.week) == [50, 51], "a later one is added")
    // an id is never a path
    LimitHistory.save([snap(0, week: 1)], for: "../escape", in: f); LimitHistory.flush()
    check(!fm.fileExists(atPath: home + "/escape.json") && (try? fm.contentsOfDirectory(atPath: f.path))?.contains { $0.count == 13 } == true, "an odd id is hashed, never a path")
    LimitHistory.forget("p1", in: f)
    check(LimitHistory.load("p1", in: f).isEmpty && LimitHistory.readFile("p1", in: f, now: min(100)).isEmpty, "a removed profile's history goes, memory and file")
    // a reading with no numbers at all is not kept
    let empty = Usage(fetchedAt: min(0), source: "Anthropic")
    _ = LimitHistory.record(empty, profile: "p3", owner: nil, lastSpike: nil, now: min(0), in: f)
    check(LimitHistory.load("p3", in: f).isEmpty, "nothing read, nothing kept")
}

// MARK: 2. the join
do {
    func reply(_ m: Double, _ project: String, _ model: String, _ tokens: Int, _ session: String) -> (Reply, String) {
        (Reply(account: "p", date: min(m), model: model, project: project, surface: "Terminal", tokens: tokens), session)
    }
    let rows = [reply(5, "atlas", "Opus 5.5", 4000, "s1"), reply(8, "atlas", "Opus 5.5", 2000, "s2"),
                reply(12, "docs", "Sonnet 5.5", 3000, "s3"), reply(-30, "old", "Opus 5.5", 99_000, "s9"),   // before the window
                reply(80, "later", "Opus 5.5", 99_000, "s8")]                                              // after it
    let replies = rows.map(\.0)
    var byDate: [Date: String] = [:]; for (r, s) in rows { byDate[r.date] = s }
    let snaps = [snap(-10, week: 40), snap(0, week: 42), snap(15, week: 58)]
    let d = LimitHistory.drivers(limit: .week, from: min(0), to: min(15), snapshots: snaps, replies: replies, session: { byDate[$0.date] })
    check(d.fromPercent == 42 && d.toPercent == 58 && d.change == 16, "the window's change comes from the snapshots: 42 → 58")
    check(d.replies == 3 && d.tokens == 9000, "only the replies inside the window count: \(d.replies) replies, \(d.tokens) tokens")
    check(d.projects.map(\.name) == ["atlas", "docs"] && abs(d.projects[0].share - 6000.0 / 9000) < 1e-9, "projects ranked by token share")
    check(d.models.map(\.name) == ["Opus 5.5", "Sonnet 5.5"] && d.models[0].tokens == 6000, "models ranked by token share")
    check(d.sessionCount == 3 && d.sessions.first?.name == "s1" && d.sessions.first?.detail == "atlas", "sessions, with their project")
    check(d.summary == "project atlas · Opus 5.5 · 3 sessions", "the summary: \(d.summary ?? "nil")")
    check(LimitDrivers.caveat.hasPrefix("Likely drivers") && LimitDrivers.caveat.contains("won't match exactly"), "the result says it is an estimate")
    let several = replies + [Reply(account: "q", date: min(6), model: "Opus 5.5", project: "zzz", surface: "Terminal", tokens: 50_000)]
    let mine = LimitHistory.drivers(limit: .week, from: min(0), to: min(15), snapshots: snaps, replies: several, account: "p")
    check(mine.tokens == 9000 && !mine.projects.contains { $0.name == "zzz" }, "another profile's replies are no driver of this one's numbers")
    let noSessions = LimitHistory.drivers(limit: .week, from: min(0), to: min(15), snapshots: snaps, replies: replies)
    check(noSessions.sessionCount == nil && noSessions.sessions.isEmpty && noSessions.summary == "project atlas · Opus 5.5",
          "replies that know no session: no session figures, not 'no sessions'")
    let none = LimitHistory.drivers(limit: .week, from: min(20), to: min(30), snapshots: snaps, replies: replies)
    check(none.replies == 0 && none.summary == nil && none.projects.isEmpty, "no replies in the window: no drivers")
    check(LimitHistory.drivers(limit: .week, from: min(0), to: min(15), snapshots: [], replies: replies).change == nil, "no snapshots: no change, the replies still listed")
    // a reset inside the window: the count starts at 0 at the old reset
    let oldEnd = min(5), newEnd = min(5).addingTimeInterval(7 * 86400)
    let across = [snap(0, week: 90, weekResets: oldEnd), snap(20, week: 6, weekResets: newEnd)]
    let c = LimitHistory.change(across, limit: .week, from: min(0), to: min(20))
    check(c?.fromPercent == 0 && c?.toPercent == 6 && c?.from == min(5), "a reset in the window: from 0 at the reset, not 90 → 6")
    // another account's readings are not this account's change
    let mixed = [snap(0, week: 10, who: "a"), snap(10, week: 80, who: "b")]
    let m = LimitHistory.change(mixed, limit: .week, from: min(0), to: min(10))
    check(m?.fromPercent == 80 && m?.toPercent == 80, "only the newest account's readings are compared")
    // bursts: where it went up, runs merged within the gap
    let rises = [snap(0, week: 10), snap(5, week: 12), snap(10, week: 12), snap(15, week: 15), snap(90, week: 15), snap(95, week: 20), snap(100, week: 19)]
    let b = LimitHistory.bursts(rises, limit: .week)
    check(b.count == 2 && b[0].from == min(0) && b[0].to == min(15) && b[0].rise == 5 && b[1].fromPercent == 15 && b[1].toPercent == 20,
          "two bursts: \(b.map { "\($0.fromPercent)→\($0.toPercent)" })")
}

// MARK: 3. pace
do {
    func line(_ pts: [(Double, Double)], week: Bool = false) -> [LimitSnapshot] {
        pts.map { week ? snap($0.0, week: $0.1) : snap($0.0, five: $0.1) }
    }
    let now = min(60)
    check(LimitHistory.pace([], limit: .fiveHour, now: now) == nil, "no readings: no pace")
    check(LimitHistory.pace(line([(50, 30), (60, 33)]), limit: .fiveHour, now: now) == nil, "two readings: too little data")
    check(LimitHistory.pace(line([(52, 30), (56, 31), (60, 32)]), limit: .fiveHour, now: now) == nil, "readings over 8 minutes: too short a time")
    // 30 points an hour, two hours to the reset: 60% now, 100% in 80 minutes
    let steep = LimitHistory.pace(line([(0, 30), (15, 37.5), (30, 45), (45, 52.5), (60, 60)]), limit: .fiveHour, now: now)
    check(steep != nil && abs(steep!.perHour - 30) < 0.001 && steep!.points == 5 && abs(steep!.span - 3600) < 1, "a clear slope: 30 points an hour over an hour")
    check(steep?.reaches == true && abs(steep!.reachesAt!.timeIntervalSince(now) - 80 * 60) < 1, "it reaches 100% 80 minutes from now, before the reset in 2 h")
    check(abs((steep?.projectedAtReset ?? 0) - 120) < 0.01 && steep?.explain == "+30.0 points/h over the last 1h (5 readings)", "projected 120% at the reset: \(steep?.explain ?? "nil")")
    // slow: the reset comes first
    let slow = LimitHistory.pace(line([(0, 30), (30, 30.5), (60, 31)]), limit: .fiveHour, now: now)
    check(slow != nil && slow?.reaches == false && abs(slow!.perHour - 1) < 0.001 && slow!.projectedAtReset < 100, "a slow rise doesn't reach 100% before the reset")
    // flat or falling: nothing projected
    let flat = LimitHistory.pace(line([(0, 30), (30, 30), (60, 30)]), limit: .fiveHour, now: now)
    check(flat != nil && flat?.reaches == false && flat?.projectedAtReset == 30, "flat: no rise, no projection")
    // an hour with too few readings reaches back to two hours
    let wide = LimitHistory.pace(line([(-60, 20), (-30, 30), (0, 40), (60, 70)]), limit: .fiveHour, now: now)
    check(wide != nil && wide?.points == 4, "the 5-hour's line takes its window so far, not only the last hour")
    // too old, full, no reset time, a reset window that changed
    check(LimitHistory.pace(line([(0, 30), (15, 35), (30, 40)]), limit: .fiveHour, now: min(80)) == nil, "the newest reading is 50 minutes old: no pace")
    check(LimitHistory.pace(line([(0, 90), (30, 95), (60, 100)]), limit: .fiveHour, now: now) == nil, "already full: no pace")
    check(LimitHistory.pace(line([(150, 30), (165, 40), (180, 50)]), limit: .fiveHour, now: fiveEnd.addingTimeInterval(60)) == nil, "the reset has passed: no pace")
    let reset = [snap(0, five: 80, fiveResets: min(30)), snap(20, five: 90, fiveResets: min(30)), snap(40, five: 5, fiveResets: min(40) + 5 * 3600),
                 snap(50, five: 8, fiveResets: min(40) + 5 * 3600), snap(60, five: 11, fiveResets: min(40) + 5 * 3600)]
    let after = LimitHistory.pace(reset, limit: .fiveHour, now: now)
    check(after?.points == 3 && after != nil && abs(after!.perHour - 18) < 0.01, "readings before the reset are another window: only the three after it count")
    // the week's rate is the last 24 hours' (nights included); the first hours after a reset have none
    let week = LimitHistory.pace(line([(0, 10), (180, 14), (360, 18)], week: true), limit: .week, now: min(360))
    check(week != nil && abs(week!.perHour - 4.0 / 3) < 0.001 && week?.limit == .week, "the week's pace: 4 points per 3 hours = \(week?.perHour ?? -1)")
    check(LimitHistory.pace(line([(0, 10), (30, 12), (60, 14)], week: true), limit: .week, now: now) == nil, "an hour into the week: too early for a rate, no tick")
    // the 5-hour's rate is its window so far; the week's only the last 24 hours (the oldest reading here is 30 h back)
    let old = LimitHistory.pace(line([(-1800, 5), (-60, 20), (0, 22), (180, 26), (360, 30)], week: true), limit: .week, now: min(360))
    check(old != nil && old!.points == 4 && abs(old!.perHour - 1.4) < 0.001, "the week's line uses only the last 24 hours: \(old?.points ?? -1) readings, \(old?.perHour ?? -1)/h")
}

// MARK: 4. the spike alert through the reader
do {
    var posted: [(id: String, title: String, body: String)] = []
    let lock = NSLock()
    UsageReader.testPoster = { id, title, body, _, _ in lock.lock(); posted.append((id, title, body)); lock.unlock(); return 0 }
    func got() -> [(id: String, title: String, body: String)] { lock.lock(); defer { lock.unlock() }; return posted }
    let dir = home + "/.claude-zz-limit"
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let mine = Seat(account: "acct-limit", organization: "org-acct-limit", email: "limit@example.com")
    let j: [String: Any] = ["numStartups": 1, "oauthAccount": ["accountUuid": mine.account, "organizationUuid": mine.organization!, "emailAddress": mine.email!]]
    try? JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: dir + "/.claude.json"))
    // the drivers the alerts name, read from the "session files" (a seam): atlas on Opus around the first spike, docs on Sonnet
    // around the second
    let real = Date()
    func rep(_ ago: Double, _ model: String, _ project: String, _ tokens: Int, _ session: String) -> Reply {
        var r = Reply(account: "zz-limit", date: real.addingTimeInterval(-ago * 60), model: model, project: project, surface: "Terminal", tokens: tokens)
        r.session = session
        return r
    }
    LimitHistory.repliesSource = { _, since in
        [rep(178, "Opus 5.5", "atlas", 5000, "s1"), rep(170, "Opus 5.5", "atlas", 3000, "s2"), rep(166, "Sonnet 5.5", "notes", 500, "s2"),
         rep(92, "Sonnet 5.5", "docs", 2000, "s3")].filter { $0.date >= since }
    }
    var e = AccountEntry(id: "zz-limit", name: "Spike", label: "SP", configDir: dir)
    e.seat = mine; e.notify = true; e.notifyPercent = 99
    let suite = "cl-audit-plan-test-\(getpid())"
    let d = UserDefaults(suiteName: suite)!
    // a profile whose numbers' account is known (the reader adopts its saved record: the account of a reading is the one the
    // lookup of its token gave; none known, no spike)
    func saved(_ id: String) {
        var rec = StatusRecord(state: "ok"); rec.loginEmail = mine.email; rec.expectedEmail = mine.email; rec.numbersOwner = mine.email
        rec.fiveHour = 10; rec.weekly = 5; rec.updatedAt = real; rec.source = "Anthropic"
        rec.fiveHourResets = real.addingTimeInterval(3600); rec.weeklyResets = real.addingTimeInterval(2 * 86400)
        _ = Store.writeStatus(id, rec)
    }
    saved("zz-limit")
    let r = UsageReader(e, defaults: d, startIn: 3600)
    func read(_ weekPct: Double, agoMin: Double, fetched: Double? = nil) {
        let now = real.addingTimeInterval(-agoMin * 60)
        r.apply(Usage(fiveHour: 10, fiveHourResets: real.addingTimeInterval(3600), weekly: weekPct, weeklyResets: real.addingTimeInterval(2 * 86400),
                      fetchedAt: fetched.map { real.addingTimeInterval(-$0 * 60) } ?? now, source: "Anthropic"), now: now)
    }
    func spin(_ s: TimeInterval = 1.5) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func spikes() -> [(id: String, title: String, body: String)] { got().filter { $0.title.contains("rose") } }

    // the first spike: 10 → 13 slowly, then 28 (18 points from the hour's lowest reading)
    read(10, agoMin: 180); spin(0.5)
    check(spikes().isEmpty && LimitHistory.load("zz-limit").count == 1, "the first reading: kept, no alert")
    check(LimitHistory.load("zz-limit").first?.who == Account.sha8("limit@example.com"), "the reading names its account by a hash of its address, always the address (never flipping to an id)")
    read(12, agoMin: 175); read(13, agoMin: 170); spin(0.5)
    check(spikes().isEmpty, "a slow rise (10 → 13): no alert")
    read(28, agoMin: 165); spin(2)
    var s = spikes()
    check(s.count == 1, "a week up 18 points in the hour: one alert (got \(s.count))")
    check(s.first?.title == "Claude Spike's week rose 18 points in the last hour", "the title: \(s.first?.title ?? "nil")")
    check(s.first?.body == "Likely: project atlas · Opus 5.5 · 2 sessions", "the body names the likely drivers: \(s.first?.body ?? "nil")")
    check(!(s.first.map { ($0.title + $0.body + $0.id).contains("@") } ?? true), "no address in it")
    // it goes on rising, a long way: still that one spike
    read(29, agoMin: 163); read(32, agoMin: 161); read(36, agoMin: 159); spin(1.5)
    check(spikes().count == 1, "the same spike goes on rising (28 → 36, 26 points since it began): still one alert")
    // quiet for 20 minutes or more, then a second, new spike: 36 → 52
    read(36, agoMin: 120); read(36, agoMin: 100); spin(0.5)
    read(40, agoMin: 95); spin(0.5)
    check(spikes().count == 1, "a few points after a quiet spell: no alert")
    read(52, agoMin: 90); spin(2)
    s = spikes()
    check(s.count == 2 && s.last?.title == "Claude Spike's week rose 16 points in the last hour", "a new spike after a quiet spell: a second alert (\(s.count): \(s.last?.title ?? "-"))")
    check(s.last?.body == "Likely: project docs · Sonnet 5.5 · 1 session", "its own drivers: \(s.last?.body ?? "nil")")
    // alerts off: the history is kept and the spike is marked, nothing is sent
    e.notify = false; r.update(e)
    let kept = LimitHistory.load("zz-limit").count
    read(52, agoMin: 40); read(56, agoMin: 35); read(70, agoMin: 30); spin(1.5)
    check(spikes().count == 2 && LimitHistory.load("zz-limit").count > kept, "alerts off: the readings are kept, no alert")
    e.notify = true; r.update(e)
    read(72, agoMin: 20); spin(1.5)
    check(spikes().count == 2, "alerts back on: that spike was marked, it isn't told late")
    // the file got it all, in order, with no address
    LimitHistory.flush()
    let onDisk = LimitHistory.readFile("zz-limit", now: real)
    let inMemory = LimitHistory.load("zz-limit")
    // (times go through seconds since 1970, which a Date holds to within a microsecond: compared to a millisecond)
    check(onDisk.count == inMemory.count && onDisk.count >= 10
          && zip(onDisk, inMemory).allSatisfy { abs($0.at.timeIntervalSince($1.at)) < 0.001 && $0.week == $1.week && $0.five == $1.five && $0.who == $1.who },
          "memory and file agree (\(onDisk.count) records, \(inMemory.count) in memory)")
    UsageReader.testPoster = nil
    LimitHistory.repliesSource = { StatsScanner.replies(for: [$0], since: $1) }
    UserDefaults.standard.removePersistentDomain(forName: suite)
    UsageReader.forget("zz-limit", in: d)
    check(LimitHistory.load("zz-limit").isEmpty && LimitHistory.readFile("zz-limit", now: real).isEmpty, "a removed profile's history goes with it")

    // stale numbers on a profile of their own: a reading made two hours before it is received is kept by no one, never alerted
    let dir2 = home + "/.claude-zz-limit2"
    try? fm.createDirectory(atPath: dir2, withIntermediateDirectories: true)
    try? JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: dir2 + "/.claude.json"))
    var e2 = AccountEntry(id: "zz-limit2", name: "Stale", label: "ST", configDir: dir2)
    e2.seat = mine; e2.notify = true; e2.notifyPercent = 99
    let suite2 = "cl-audit-plan-test-b-\(getpid())"
    saved("zz-limit2")
    let r2 = UsageReader(e2,defaults: UserDefaults(suiteName: suite2)!, startIn: 3600)
    r2.apply(Usage(fiveHour: 10, fiveHourResets: real.addingTimeInterval(3600), weekly: 20, weeklyResets: real.addingTimeInterval(2 * 86400),
                   fetchedAt: real.addingTimeInterval(-120 * 60), source: "Anthropic"), now: real)
    r2.apply(Usage(fiveHour: 10, fiveHourResets: real.addingTimeInterval(3600), weekly: 60, weeklyResets: real.addingTimeInterval(2 * 86400),
                   fetchedAt: real.addingTimeInterval(-110 * 60), source: "Anthropic"), now: real)
    spin(1.5)
    check(LimitHistory.load("zz-limit2").isEmpty && spikes().count == 2, "numbers two hours old: not kept, no alert")
    UserDefaults.standard.removePersistentDomain(forName: suite2)
    UsageReader.forget("zz-limit2", in: UserDefaults(suiteName: suite2)!)
}

// MARK: 4b. the rule itself
do {
    func at(_ m: Double, _ week: Double) -> LimitSnapshot { snap(m, week: week) }
    check(LimitHistory.spikePoints == 15 && LimitHistory.spikeWindow == 3600, "the rule: 15 points within an hour")
    check(LimitHistory.spike([at(0, 10), at(59, 25)], lastSpike: nil, now: min(59)) != nil, "15 points in 59 minutes is a spike")
    check(LimitHistory.spike([at(0, 10), at(59, 24.9)], lastSpike: nil, now: min(59)) == nil, "14.9 is not")
    check(LimitHistory.spike([at(0, 10), at(61, 30)], lastSpike: nil, now: min(61)) == nil, "20 points in 61 minutes: not within the hour")
    check(LimitHistory.spike([at(0, 10)], lastSpike: nil, now: min(0)) == nil, "one reading: nothing to compare")
    check(LimitHistory.spike([at(0, 10), at(10, 30)], lastSpike: min(0), now: min(10)) == nil, "already told (the run that began at 0)")
    check(LimitHistory.spike([at(0, 10), at(5, 30), at(10, 50), at(15, 70)], lastSpike: min(0), now: min(15)) == nil, "a run that goes on rising is the same spike")
    check(LimitHistory.spike([at(0, 10), at(5, 30), at(40, 30), at(45, 50)], lastSpike: min(0), now: min(45))?.burst == min(40),
          "after a quiet spell a new run is a new spike")
    check(LimitHistory.spike([at(0, 10), at(10, 30)], lastSpike: min(500), now: min(10)) != nil, "a mark from the future (a clock set back) silences nothing")
    // an account that isn't known: kept, but never a spike (two unknown accounts can't be told apart)
    check(LimitHistory.spike([snap(0, week: 10, who: nil), snap(10, week: 40, who: nil)], lastSpike: nil, now: min(10)) == nil, "no account: no spike")
    check(LimitHistory.spike([snap(0, week: 10, who: nil), snap(5, week: 12, who: "a"), snap(10, week: 40, who: "a")], lastSpike: nil, now: min(10))?.fromPercent == 12,
          "an unknown account's older reading is not a baseline for a known one")
    check(LimitHistory.spike([at(0, 60), snap(10, week: 1, weekResets: weekEnd.addingTimeInterval(7 * 86400))], lastSpike: nil, now: min(10)) == nil,
          "a reset (the week fell to 1) is no rise")
    check(LimitHistory.spike([snap(0, week: 10, who: "a"), snap(10, week: 40, who: "b")], lastSpike: nil, now: min(10)) == nil, "another account's numbers are no rise")
    // counted from the lowest reading in the hour
    let sp = LimitHistory.spike([at(0, 30), at(20, 12), at(40, 20), at(50, 28)], lastSpike: nil, now: min(50))
    check(sp?.fromPercent == 12 && sp?.toPercent == 28 && sp?.rise == 16, "counted from the hour's lowest reading")
    check(LimitHistory.alertTitle(sp!, name: "Work") == "Claude Work's week rose 16 points in the last hour", "the title")
}

// MARK: 5. what the card draws: the paces and the jump in the record, and their words
do {
    // the paces: a steep 5-hour reaches 100% before its reset (the tick red), a slow week doesn't (the tick short of the end)
    let readings = [snap(0, five: 30, week: 20), snap(30, five: 45, week: 20.5), snap(60, five: 60, week: 21)]
    let steepFive = LimitHistory.paceMarks(readings, now: min(60))
    check(steepFive.five?.reaches != nil && steepFive.five!.projected > 100, "the card's 5-hour pace: past the end, with when it fills")
    check(steepFive.week == nil, "the week has no rate from an hour of readings: no tick")
    let w = LimitJumpWords.pace(steepFive.five!, now: min(60))
    check(w.over && w.words.hasPrefix("100% by "), "the words for a pace over: \(w.words)")
    let u = LimitJumpWords.pace(PaceMark(projected: 61.2), now: min(60))
    check(!u.over && u.words == "≈61% at reset", "the words for a pace under: \(u.words)")
    check(LimitJumpWords.pace(PaceMark(projected: 99.9), now: min(60)).words == "≈99% at reset", "just under 100 is never shown as 100")

    // the jump: the newest run of the week's rises of 5 points or more, while it is under six hours old
    let run = [snap(0, week: 10), snap(5, week: 14), snap(10, week: 25)]
    check(LimitHistory.latestJump(run, now: min(60))?.rise == 15, "the newest jump of the week: 10 → 25")
    check(LimitHistory.latestJump(run, now: min(10 + 6 * 60 + 1)) == nil, "a jump over six hours old is no longer shown")
    check(LimitHistory.latestJump([snap(0, week: 10), snap(5, week: 13)], now: min(30)) == nil, "a rise under five points is folded away")

    // the record: a mark from the drivers, its words, the codec
    let reps = [Reply(account: "p", date: min(3), model: "Opus 5.5", project: "atlas", surface: "Terminal", tokens: 6000),
                Reply(account: "p", date: min(8), model: "Haiku 5.5", project: "notes", surface: "Terminal", tokens: 4000)]
    let drivers = LimitHistory.drivers(limit: .week, from: min(0), to: min(10), snapshots: run, replies: reps, session: { _ in "s" })
    let mark = JumpMark(drivers, run: LimitHistory.latestJump(run, now: min(60))!)!
    check(JumpMark(drivers, run: LimitBurst(limit: .week, from: min(0), to: min(5), fromPercent: .nan, toPercent: 4), historyOff: false) == nil,
          "a number that isn't finite never makes a mark")
    check(mark.points == 15 && mark.projects.first == JumpShare(name: "atlas", share: 0.6) && mark.models.count == 2 && mark.sessions == 1, "the jump mark: 10 → 25, atlas 60%")
    let info = LimitJumpWords.info(mark, now: min(10))
    check(info.headline.hasPrefix("+15 points since ") && info.headline.hasSuffix(" · atlas · 1 session · Opus 5.5"), "the card's line: \(info.headline)")
    check(info.title == "The week rose 15 points" && info.change == "10% → 25%" && info.caveat == LimitDrivers.caveat, "the drivers' title, change and caveat")
    var quiet = mark; quiet.projects = []; quiet.models = []; quiet.sessions = nil
    check(LimitJumpWords.info(quiet, now: min(10)).headline.hasSuffix(" · no session on this Mac") && LimitJumpWords.info(quiet, now: min(10)).sessions == nil,
          "a jump no session on this Mac ran in says so")
    var rec = StatusRecord(state: "ok"); rec.weekly = 25
    rec.limitMarks = LimitMarks(at: min(10), five: PaceMark(projected: 130, reaches: min(100)), week: PaceMark(projected: 61), jump: mark)
    let back = StatusCodec.encode(rec).flatMap(StatusCodec.decode)
    check(back?.limitMarks == rec.limitMarks && back?.limitMarks?.pace(for: "wk")?.projected == 61 && back?.limitMarks?.pace(for: "mfable") == nil,
          "the marks go through the record's codec, none for a model's own limit")
    // a record whose marks can't be read still decodes: the marks are gone, the rest stays
    func decoded(_ marks: String) -> StatusRecord? {
        StatusCodec.decode(Data(#"{"state":"ok","weekly":25,"limitMarks":\#(marks)}"#.utf8))
    }
    for bad in [#""a string""#, "42", "[1,2]", #"{"at":"yesterday","five":{"projected":"x"}}"#, #"{"at":1800000000,"jump":{"from":"x"}}"#] {
        let r = decoded(bad)
        check(r != nil && r?.weekly == 25 && r?.state == "ok" && r?.limitMarks?.jump == nil && r?.limitMarks?.five == nil,
              "marks that can't be read leave the record and its numbers whole: \(bad)")
    }
    check(decoded(#"{"at":1800000000,"week":{"projected":"x"},"five":{"projected":70}}"#)?.limitMarks?.five?.projected == 70
          && decoded(#"{"at":1800000000,"week":{"projected":"x"},"five":{"projected":70}}"#)?.limitMarks?.week == nil, "one field that can't be read is left out, the others stay")
    check(decoded(#"{"at":"yesterday"}"#)?.limitMarks == nil, "marks with no readable time are dropped")

    // a pace is drawn only for its own reset: not for the next window, not once the reset or the fill time has passed
    let r0 = min(300)
    var pm = PaceMark(projected: 130, reaches: min(200), resets: r0)
    check(pm.holds(percent: 50, resets: r0, at: min(100)), "a pace is drawn for the reset it was worked out against")
    check(!pm.holds(percent: nil, resets: r0, at: min(100)), "none without a percent")
    check(!pm.holds(percent: 50, resets: r0.addingTimeInterval(5 * 3600), at: min(100)), "none for the next window (another reset)")
    check(!pm.holds(percent: 50, resets: r0, at: min(301)), "none once its reset has passed")
    check(!pm.holds(percent: 50, resets: r0, at: min(250)), "none once the time it named has passed")
    pm.reaches = nil
    check(pm.holds(percent: 50, resets: r0, at: min(100)) && pm.holds(percent: 50, resets: r0.addingTimeInterval(1), at: min(100)), "no fill time: held to the reset, a second's wobble allowed")
    check(!PaceMark(projected: 50).holds(percent: 50, resets: r0, at: min(100)), "a pace with no reset of its own is never drawn (an older record)")
    check(PaceMark(projected: 100).over && !PaceMark(projected: 99.9).over, "one red rule: 100% and up")
    check(LimitJumpWords.pace(PaceMark(projected: 100), now: min(0)).words == "100% at reset" && LimitJumpWords.pace(PaceMark(projected: 100), now: min(0)).over,
          "the words and the tick share the rule")

    // usage history off: no one is named, and it says so rather than "no session on this Mac"
    var offMark = mark; offMark.historyOff = true
    let offInfo = LimitJumpWords.info(offMark, now: min(10))
    check(offInfo.historyOff && offInfo.projects.isEmpty && offInfo.sessions == nil && !offInfo.headline.contains("atlas") && !offInfo.headline.contains("no session"),
          "history off: the line drops the drivers: \(offInfo.headline)")
    check(StatusCodec.encode({ var s = StatusRecord(state: "ok"); s.limitMarks = LimitMarks(at: min(1), jump: offMark); return s }()).flatMap(StatusCodec.decode)?.limitMarks?.jump?.historyOff == true,
          "the flag goes through the record")

    // a hostile record: absurd numbers and long names are cut, never drawn
    var bad = rec
    bad.limitMarks = LimitMarks(at: Date(), five: PaceMark(projected: 1e12), week: PaceMark(projected: 50),
                                jump: JumpMark(from: Date(), to: Date(), fromPercent: 10, toPercent: 20,
                                               projects: [JumpShare(name: String(repeating: "x", count: 500), share: 0.5), JumpShare(name: "huge", share: 7)],
                                               models: [], sessions: 1, replies: 1, tokens: 1))
    let cleaned = StatusCodec.encode(bad).flatMap(StatusCodec.decode)?.limitMarks
    check(cleaned?.five == nil && cleaned?.week?.projected == 50 && cleaned?.jump?.projects.count == 1 && cleaned?.jump?.projects.first?.name.count == 80,
          "a hostile record's marks: absurd paces and shares dropped, names cut")
    // the numbers go, the marks go with them
    var dropped = rec; dropped.dropNumbers()
    check(dropped.limitMarks == nil, "no numbers, no marks")

    // the marker: from a profile's readings it writes the paces at once and the jump (reading the session files) a moment later
    let id = "zz-marker"
    let entry = AccountEntry(id: id, name: "Marker", label: "MK", configDir: home + "/.claude-zz-marker")
    let now = Date()
    func at(_ m: Double, _ week: Double, five: Double) -> LimitSnapshot {
        LimitSnapshot(at: now.addingTimeInterval(-m * 60), five: five, fiveResets: now.addingTimeInterval(120 * 60), week: week,
                      weekResets: now.addingTimeInterval(2 * 86400), who: "a")
    }
    LimitHistory.save([at(60, 10, five: 30), at(30, 14, five: 45), at(20, 25, five: 52), at(0, 26, five: 60)], for: id)
    LimitHistory.repliesSource = { _, since in
        [Reply(account: id, date: now.addingTimeInterval(-25 * 60), model: "Opus 5.5", project: "atlas", surface: "Terminal", tokens: 5000)].filter { $0.date >= since }
    }
    let marker = LimitMarker()
    var told = 0
    marker.update(entry: entry, now: now) { told += 1 }
    check(marker.marks?.five != nil && marker.marks?.jump == nil, "the paces are in at once, the jump is still being read")
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    check(told == 1 && marker.marks?.jump?.projects.first?.name == "atlas" && marker.marks?.jump?.points == 16, "then the jump, and the reader is told to write the record (\(told))")
    marker.update(entry: entry, now: now.addingTimeInterval(60)) { told += 1 }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    check(told == 1 && marker.marks?.jump != nil, "the same run a minute later is not read again")
    LimitHistory.forget(id)
    LimitHistory.repliesSource = { StatsScanner.replies(for: [$0], since: $1) }
}

// MARK: 6. the Limit card: sessions from the replies' own ids, the rows, the steps the card reads
do {
    func rp(_ m: Double, _ project: String, _ model: String, _ tokens: Int, _ session: String) -> Reply {
        var r = Reply(account: "p", date: min(m), model: model, project: project, surface: "Terminal", tokens: tokens)
        r.session = session
        return r
    }
    let none = Reply(account: "p", date: min(1), model: "Opus 5.5", project: "x", surface: "Terminal", tokens: 1)
    check(LimitHistory.sessionID(none) == nil && LimitHistory.sessionID(rp(1, "x", "m", 1, "abc")) == "abc", "a reply's session is its id; none when the line gave none")
    let snaps = [snap(0, week: 10), snap(5, week: 14), snap(10, week: 25)]
    let reps = [rp(3, "atlas", "Opus 5.5", 6000, "s1"), rp(5, "atlas", "Opus 5.5", 2000, "s2"), rp(8, "notes", "Haiku 5.5", 1000, "s2")]
    let d = LimitHistory.drivers(limit: .week, from: min(0), to: min(10), snapshots: snaps, replies: reps)       // (no closure: the replies' own ids)
    check(d.sessionCount == 2 && d.summary == "project atlas · Opus 5.5 · 2 sessions", "sessions counted from the replies' own ids by default: \(d.summary ?? "nil")")
    let run = LimitHistory.bursts(snaps, limit: .week, minRise: 5).last!
    let row = LimitJumpWords.row(d, run: run, now: min(10))!
    check(row.id == String(Int(min(0).timeIntervalSince1970)) && row.points == "+15" && row.summary == "atlas · 2 sessions · Opus 5.5" && row.tokens == "≈ 9K",
          "the Limit card's row: \(row.points) · \(row.summary) · \(row.tokens)")
    check(row.info.title == "The week rose 15 points" && row.info.caveat == LimitDrivers.caveat, "its drivers carry the caveat")
    let quietRow = LimitJumpWords.row(LimitHistory.drivers(limit: .week, from: min(0), to: min(10), snapshots: snaps, replies: []), run: run, now: min(10))!
    check(quietRow.summary == "No session on this Mac" && quietRow.tokens.isEmpty, "a jump nothing here ran in says so")

    // the steps the card reads: the profile's jumps of 5 points or more, newest first, the one a request names selected
    let id = "zz-steps"
    let entry = AccountEntry(id: id, name: "Steps", label: "ST", configDir: home + "/.claude-zz-steps")
    let now = Date()
    func at(_ m: Double, _ week: Double) -> LimitSnapshot {
        LimitSnapshot(at: now.addingTimeInterval(-m * 60), five: 10, fiveResets: now.addingTimeInterval(120 * 60), week: week,
                      weekResets: now.addingTimeInterval(2 * 86400), who: "a")
    }
    // two jumps: 5 → 22 (from 200 to 130 minutes ago) and, after a quiet half hour, 22 → 44 (from 100 to 10 minutes ago)
    // (and a jump of the week before, another reset window: not this week's, never in the card)
    func before(_ m: Double, _ week: Double) -> LimitSnapshot {
        LimitSnapshot(at: now.addingTimeInterval(-m * 60), five: 10, fiveResets: now.addingTimeInterval(120 * 60), week: week,
                      weekResets: now.addingTimeInterval(-5 * 86400), who: "a")
    }
    LimitHistory.save([before(9000, 40), before(8990, 70), at(200, 5), at(150, 10), at(130, 22), at(100, 22), at(60, 25), at(30, 30), at(10, 44)], for: id)
    LimitHistory.repliesSource = { _, since in
        var a = Reply(account: id, date: now.addingTimeInterval(-140 * 60), model: "Opus 5.5", project: "atlas", surface: "Terminal", tokens: 4000)
        a.session = "s1"
        var b = Reply(account: id, date: now.addingTimeInterval(-15 * 60), model: "Sonnet 5.5", project: "docs", surface: "Terminal", tokens: 2000)
        b.session = "s2"
        return [a, b].filter { $0.date >= since }
    }
    let model = LimitStepsModel()
    // nothing to read for yet (the history's profiles aren't loaded): "Reading…", then none once they are
    model.reload(entries: [], accountsLoaded: false, request: nil)
    check(model.loading && model.rows.isEmpty, "no profiles loaded yet: still reading")
    model.reload(entries: [], accountsLoaded: true, request: nil)
    check(!model.loading && model.rows.isEmpty && model.profileID == nil, "no profile at all: not reading, no rows")
    // with Usage history off a jump line has nothing to open
    DashboardPrefs.shared.history = false
    LimitFocus.shared.open(profile: id, from: now)
    check(LimitFocus.shared.request == nil, "Usage history off: the jump line asks for nothing")
    DashboardPrefs.shared.history = true
    // the request is a little off the run's start (a read a few minutes either side): the nearest jump is the one selected
    LimitFocus.shared.open(profile: id, from: now.addingTimeInterval(-97 * 60))
    check(LimitFocus.shared.request != nil, "a request is held until the card takes it")
    model.reload(entries: [entry], accountsLoaded: true, request: LimitFocus.shared.request)
    model.reload(entries: [entry], accountsLoaded: true, request: LimitFocus.shared.request)          // (the same read isn't started twice)
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    check(LimitFocus.shared.request == nil && model.reveal != nil, "the card took the request (it never comes back) and asks to be scrolled to")
    model.reload(entries: [entry], accountsLoaded: true, request: LimitFocus.shared.request)
    RunLoop.main.run(until: Date().addingTimeInterval(1.0))
    check(model.profile == "Steps" && !model.loading && model.rows.count == 2, "the card reads the profile's jumps, this week's only (\(model.rows.count))")
    check(model.rows.first?.points == "+22" && model.rows.last?.points == "+17" && model.rows.first?.summary.hasPrefix("docs") == true, "newest first, with what ran then: \(model.rows.first?.summary ?? "nil")")
    check(model.selected == model.rows.first?.id, "the jump the card's line named is the selected one, and a later read keeps it")
    // the user picks the older one; a later read (a minute on) keeps that choice
    model.selected = model.rows.last?.id
    model.reload(entries: [entry], accountsLoaded: true, request: nil)
    RunLoop.main.run(until: Date().addingTimeInterval(1.0))
    check(model.selected == model.rows.last?.id, "a request taken once doesn't select its jump again on the next read")
    // a request for the older jump's neighbourhood selects the older one
    LimitFocus.shared.open(profile: id, from: now.addingTimeInterval(-190 * 60))
    model.reload(entries: [entry], accountsLoaded: true, request: LimitFocus.shared.request)
    RunLoop.main.run(until: Date().addingTimeInterval(1.0))
    check(model.selected == model.rows.last?.id && model.choices == [LimitProfileChoice(id: id, name: "Steps")], "the nearest jump is chosen, and the profile key's choices are known")
    check(model.rows.last?.summary.hasPrefix("atlas") == true, "the older jump has its own drivers: \(model.rows.last?.summary ?? "nil")")
    LimitHistory.forget(id)
    LimitHistory.repliesSource = { StatsScanner.replies(for: [$0], since: $1) }
}

try? fm.removeItem(at: folder("files"))
print(failed == 0 ? "limithistory: \(passed) checks passed" : "limithistory: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
