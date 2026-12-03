// "What used my limit", the data and logic (Sources/LimitHistory.swift): the percent snapshots kept per profile (rotation, the
// plateau record, owner-only files, no address or token), the join of a window's percent change with the replies in it
// (likely drivers, ranked by token share), the pace line, and the spike alert through the reader (once per spike; none at the
// first read, none for stale numbers, none with alerts off).
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/limithistory/home (Checks/run.sh sets and guards it). Fake data
// only: example.com addresses, made-up ids and projects. Nothing here reads the real Keychain, the real session files or Terminal.
import AppKit
import Foundation
import ProfileCore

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
    let back = LimitHistory.load("p1", in: f)
    check(back.count == 2 && back[0].week == 30 && back[1].week == 31 && back[0].five == 12.5 && back[0].fiveResets == fiveEnd,
          "two readings, read back with both limits and their reset times")
    check(back[0].who?.count == 8 && back[0].who != "00000000-0000-4000-8000-000000000001", "the account is a short hash, not its id")
    let attrs = (try? fm.attributesOfItem(atPath: f.appendingPathComponent("p1.json").path)) ?? [:]
    let dirAttrs = (try? fm.attributesOfItem(atPath: f.path)) ?? [:]
    check((attrs[.posixPermissions] as? Int) == 0o600 && (dirAttrs[.posixPermissions] as? Int) == 0o700, "owner-only: the file 0600, the folder 0700")
    let text = (try? String(contentsOf: f.appendingPathComponent("p1.json"), encoding: .utf8)) ?? ""
    check(!text.isEmpty && !text.contains("@") && !text.contains("0000-4000") && !text.lowercased().contains("token"), "no address, id or token in the file: \(text)")
    check(LimitHistory.load("other", in: f).isEmpty, "a profile with no file has none")
    // a broken file is no history (and the next reading makes it again)
    try? Data("{not json".utf8).write(to: f.appendingPathComponent("p2.json"))
    check(LimitHistory.load("p2", in: f).isEmpty, "a broken file reads as nothing")
    // an id is never a path
    LimitHistory.save([snap(0, week: 1)], for: "../escape", in: f)
    check(!fm.fileExists(atPath: home + "/escape.json") && (try? fm.contentsOfDirectory(atPath: f.path))?.contains { $0.count == 13 } == true, "an odd id is hashed, never a path")
    LimitHistory.forget("p1", in: f)
    check(LimitHistory.load("p1", in: f).isEmpty, "a removed profile's history goes")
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
    check(wide != nil && wide?.points == 4, "an hour with only one reading: the last two hours are used")
    // too old, full, no reset time, a reset window that changed
    check(LimitHistory.pace(line([(0, 30), (15, 35), (30, 40)]), limit: .fiveHour, now: min(80)) == nil, "the newest reading is 50 minutes old: no pace")
    check(LimitHistory.pace(line([(0, 90), (30, 95), (60, 100)]), limit: .fiveHour, now: now) == nil, "already full: no pace")
    check(LimitHistory.pace(line([(150, 30), (165, 40), (180, 50)]), limit: .fiveHour, now: fiveEnd.addingTimeInterval(60)) == nil, "the reset has passed: no pace")
    let reset = [snap(0, five: 80, fiveResets: min(30)), snap(20, five: 90, fiveResets: min(30)), snap(40, five: 5, fiveResets: min(40) + 5 * 3600),
                 snap(50, five: 8, fiveResets: min(40) + 5 * 3600), snap(60, five: 11, fiveResets: min(40) + 5 * 3600)]
    let after = LimitHistory.pace(reset, limit: .fiveHour, now: now)
    check(after?.points == 3 && after != nil && abs(after!.perHour - 18) < 0.01, "readings before the reset are another window: only the three after it count")
    let week = LimitHistory.pace(line([(0, 10), (30, 12), (60, 14)], week: true), limit: .week, now: now)
    check(week != nil && abs(week!.perHour - 4) < 0.001 && week?.limit == .week, "the week has its own pace")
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
    // the drivers the alert names: two sessions' worth of replies in atlas on Opus, read from the "session files" (a seam)
    let real = Date()
    LimitHistory.repliesSource = { _, since in
        [Reply(account: "zz-limit", date: real.addingTimeInterval(-20 * 60), model: "Opus 5.5", project: "atlas", surface: "Terminal", tokens: 5000),
         Reply(account: "zz-limit", date: real.addingTimeInterval(-10 * 60), model: "Opus 5.5", project: "atlas", surface: "Terminal", tokens: 3000),
         Reply(account: "zz-limit", date: real.addingTimeInterval(-5 * 60), model: "Sonnet 5.5", project: "notes", surface: "Terminal", tokens: 500)]
            .filter { $0.date >= since }
    }
    var e = AccountEntry(id: "zz-limit", name: "Spike", label: "SP", configDir: dir)
    e.seat = mine; e.notify = true; e.notifyPercent = 99
    let suite = "cl-audit-plan-test-\(getpid())"
    let d = UserDefaults(suiteName: suite)!
    let r = UsageReader(e, defaults: d, startIn: 3600)
    func read(_ weekPct: Double, agoMin: Double, fetched: Double? = nil) {
        let now = real.addingTimeInterval(-agoMin * 60)
        r.apply(Usage(fiveHour: 10, fiveHourResets: real.addingTimeInterval(3600), weekly: weekPct, weeklyResets: real.addingTimeInterval(2 * 86400),
                      fetchedAt: fetched.map { real.addingTimeInterval(-$0 * 60) } ?? now, source: "Anthropic"), now: now)
    }
    func spin(_ s: TimeInterval = 1.5) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func spikes() -> [(id: String, title: String, body: String)] { got().filter { $0.title.contains("rose") } }

    read(40, agoMin: 50); spin(0.5)
    check(spikes().isEmpty && LimitHistory.load("zz-limit").count == 1, "the first reading: kept, no alert")
    read(42, agoMin: 40); read(43, agoMin: 30); spin(0.5)
    check(spikes().isEmpty, "a slow rise (40 → 43): no alert")
    read(58, agoMin: 0); spin(2)
    var s = spikes()
    check(s.count == 1, "a week up 18 points in the hour: one alert (got \(s.count))")
    check(s.first?.title == "Claude Spike's week rose 18% in the last hour", "the title: \(s.first?.title ?? "nil")")
    check(s.first?.body == "Likely: project atlas · Opus 5.5", "the body names the likely drivers: \(s.first?.body ?? "nil")")
    check(!(s.first.map { ($0.title + $0.body + $0.id).contains("@") } ?? true), "no address in it")
    read(59, agoMin: 0); read(62, agoMin: 0); spin(1.5)
    check(spikes().count == 1, "the same spike keeps rising a little: still one alert")
    read(76, agoMin: 0); spin(2)
    s = spikes()
    check(s.count == 2 && s.last?.title == "Claude Spike's week rose 18% in the last hour", "a further 18 points on from where it was told: the next spike (\(s.count): \(s.last?.title ?? "-"))")

    // alerts off: the history is kept, nothing is sent
    e.notify = false; r.update(e)
    let before = spikes().count, kept = LimitHistory.load("zz-limit").count
    read(100, agoMin: 0); spin(1.5)
    check(spikes().count == before && LimitHistory.load("zz-limit").count >= kept, "alerts off: no alert")
    // stale numbers: none kept, none alerted (a reading made two hours ago, received now)
    e.notify = true; r.update(e)
    let kept2 = LimitHistory.load("zz-limit")
    read(5, agoMin: 0, fetched: 120); spin(1)
    check(spikes().count == before && LimitHistory.load("zz-limit") == kept2, "numbers two hours old: not kept, no alert")
    r.update(e)
    UsageReader.testPoster = nil
    LimitHistory.repliesSource = { StatsScanner.replies(for: [$0], since: $1) }
    UserDefaults.standard.removePersistentDomain(forName: suite)
    UsageReader.forget("zz-limit", in: d)
    check(LimitHistory.load("zz-limit").isEmpty, "a removed profile's history goes with it")
}

// MARK: 4b. the rule itself
do {
    func at(_ m: Double, _ week: Double) -> LimitSnapshot { snap(m, week: week) }
    check(LimitHistory.spikePoints == 15 && LimitHistory.spikeWindow == 3600, "the rule: 15 points within an hour")
    check(LimitHistory.spike([at(0, 10), at(59, 25)], lastSpike: nil, now: min(59)) != nil, "15 points in 59 minutes is a spike")
    check(LimitHistory.spike([at(0, 10), at(59, 24.9)], lastSpike: nil, now: min(59)) == nil, "14.9 is not")
    check(LimitHistory.spike([at(0, 10), at(61, 30)], lastSpike: nil, now: min(61)) == nil, "20 points in 61 minutes: not within the hour")
    check(LimitHistory.spike([at(0, 10)], lastSpike: nil, now: min(0)) == nil, "one reading: nothing to compare")
    check(LimitHistory.spike([at(0, 10), at(10, 30)], lastSpike: min(10), now: min(10)) == nil, "already told")
    check(LimitHistory.spike([at(0, 60), snap(10, week: 1, weekResets: weekEnd.addingTimeInterval(7 * 86400))], lastSpike: nil, now: min(10)) == nil,
          "a reset (the week fell to 1) is no rise")
    check(LimitHistory.spike([snap(0, week: 10, who: "a"), snap(10, week: 40, who: "b")], lastSpike: nil, now: min(10)) == nil, "another account's numbers are no rise")
    // counted from the lowest reading in the hour
    let sp = LimitHistory.spike([at(0, 30), at(20, 12), at(40, 20), at(50, 28)], lastSpike: nil, now: min(50))
    check(sp?.fromPercent == 12 && sp?.toPercent == 28 && sp?.rise == 16, "counted from the hour's lowest reading")
    check(LimitHistory.alertTitle(sp!, name: "Work") == "Claude Work's week rose 16% in the last hour", "the title")
}

try? fm.removeItem(at: folder("files"))
print(failed == 0 ? "limithistory: \(passed) checks passed" : "limithistory: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
