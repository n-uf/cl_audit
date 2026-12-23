// The readings shared with other programs of this user (Sources/UsageExchange.swift over AIUsage, Sources/UsageCore.swift), and the other
// AI tools of the Mac (Sources/OtherProducts.swift): what goes into a record and what never does, whose readings are taken and how they
// are shown, a provider's busy deadline kept to, and the reader end to end with a peer beside it.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/exchange/home (Checks/run.sh sets and guards it). Fake data only:
// example.com addresses and made-up ids. The peers are folders of this home written by the library as another program would; no notice
// is posted, no network is asked and no `claude` is run.
import AppKit
import audit_ui
import Foundation
import ProfileCore

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/exchange/home") else { print("refusing: HOME is \(home)"); exit(2) }
guard Store.folder.path.hasPrefix(home) else { print("refusing: the data folder is outside the throwaway home"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
/// Runs work the facade allows only off the main thread, and waits for it.
func off<T>(_ work: @escaping () -> T) -> T {
    var out: T?
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { out = work(); done.signal() }
    done.wait()
    return out!
}
/// Lets the main thread take what was sent to it, until `ok` or a few seconds.
@discardableResult func pump(_ seconds: TimeInterval = 5, until ok: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    return ok()
}
func mode(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p))?[.posixPermissions] as? Int) ?? -1 }
func object(_ url: URL) -> [String: Any] { (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }

let owner = Store.folder
let quick = owner.deletingLastPathComponent().appendingPathComponent("cl_quick"), cli = URL(fileURLWithPath: home + "/temp/n-uf-au/v2/cli")
let address = "ann@example.com", secretToken = "made-up-token-value"
let seat = Seat(account: uuid(1), organization: uuid(2), email: address), team = Seat(account: uuid(1), organization: uuid(3), email: address)
let folder = home + "/.claude-work"
func signIn(_ s: Seat, _ dir: String = folder) {
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let j: [String: Any] = ["oauthAccount": ["accountUuid": s.account, "organizationUuid": s.organization ?? "", "emailAddress": s.email ?? "", "organizationName": "Ann's Workshop"]]
    try! JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: dir + "/.claude.json"))
}
signIn(seat)

let now = Date()
func at(_ secondsAgo: TimeInterval) -> Date { now.addingTimeInterval(-secondsAgo) }
let fiveEnd = now.addingTimeInterval(7200), weekEnd = now.addingTimeInterval(3 * 86400)
func usage(_ five: Double?, _ week: Double?, ago: TimeInterval, source: String = UsageReader.endpointSource, scoped: [ScopedLimit] = [], credits: Credits? = nil,
           noFive: Bool = false, fiveResets: Date? = fiveEnd) -> Usage {
    Usage(fiveHour: five, fiveHourResets: fiveResets, weekly: week, weeklyResets: weekEnd, fetchedAt: at(ago), source: source, scoped: scoped,
          credits: credits, noFiveHour: noFive)
}
var said = 0
let mine = UsageExchange(owner: owner, peers: [quick, cli], home: home, announce: { said += 1 })
/// Another program: the same library, its own folder.
let other = UsageExchange(owner: quick, peers: [], home: home, announce: {})
extension UsageExchange {
    /// The records of a seat over `own`, as the reader sets them (look, merged).
    func peerReading(than own: Usage, seat: Seat, folder: String, now: Date) -> Usage? {
        seen(seat, folder: folder, peersOnly: false, now: now).flatMap { Self.merged($0, over: own, now: now) }?.usage
    }
}
let key = try! off { AIUsage.seatKey(.account(vendor: "anthropic", account: seat.account, organization: seat.organization)) }.get()
func file(_ root: URL, _ k: AIUsage.SeatKey = key) -> URL { root.appendingPathComponent("readings/v2/claude/\(k.rawValue).json") }
func clear() { for u in [owner.appendingPathComponent("readings"), quick, cli] { try? fm.removeItem(at: u) }; try? fm.createDirectory(at: owner, withIntermediateDirectories: true) }

// MARK: 1. the facade
do {
    if case .failure(let f) = AIUsage.providers() { check(f.kind == .mainThread, "a call on the main thread is refused") } else { check(false, "a call on the main thread is refused") }
    if case .failure(let f) = AIUsage.peek(key, product: "claude", now: now, maxAge: 300, owner: owner, peers: []) { check(f.kind == .mainThread, "…and so is a peek") } else { check(false, "…and so is a peek") }
    let all = (try? off { AIUsage.providers() }.get()) ?? []
    check(Set(all.map(\.product)) == ["claude", "codex", "antigravity"] && all.first { $0.product == "codex" }?.passive == true
          && all.first { $0.product == "claude" }?.verifiedIdentity == true, "the providers of this library (\(all.map(\.product)))")
    let golden = try? off { AIUsage.seatKey(.account(vendor: "anthropic", account: "acct-example", organization: "org-personal")) }.get()
    check(golden?.rawValue == "anthropic/s-9de432187002a1d3", "the contract's own example of a seat key")
    if case .failure(let f) = off({ AIUsage.seatKey(.account(vendor: "anthropic", account: "acct-example", organization: nil)) }) {
        check(f.kind == .badInput && !f.words.isEmpty, "a Claude seat without its organisation has no key")
    } else { check(false, "a Claude seat without its organisation has no key") }
    let local = try? off { AIUsage.seatKey(.local(vendor: "openai", product: "codex", profile: "default")) }.get()
    check(local?.isLocal == true && !key.isLocal, "a product with no account has a key of this Mac's own")
    for t in [now, Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 1_766_480_580.25), Date(timeIntervalSince1970: -1.5)] {
        check(AIUsage.instant(t).flatMap(AIUsage.date).map { abs($0.timeIntervalSince(t)) < 0.000_002 } == true, "a time keeps its microseconds through the contract's text")
    }
    check(AIUsage.instant(Date(timeIntervalSince1970: 1_766_480_580)) == "2025-12-23T09:03:00Z" && AIUsage.instant(.distantFuture.addingTimeInterval(1e13)) == nil
          && AIUsage.date("not a time") == nil, "times as the contract writes them; none for one it can't")
    check(UsageExchange.changed.rawValue == "local.n-uf.agent-usage.changed", "the notice's name")
    let roots = UsageExchange.peerRoots()
    check(roots.count == 2 && roots[0].path == quick.path && roots[1].path.hasSuffix("/n-uf-au/v2/cli") && !fm.fileExists(atPath: quick.path) && !fm.fileExists(atPath: roots[1].path),
          "the peers' folders are named, and not made")
}

// MARK: 2. what a record says, and what it never does
do {
    clear(); said = 0
    let credits = Credits(enabled: true, used: 4.2, cap: 50, currency: "usd", out: false)
    let u = usage(61.4, 20, ago: 60, scoped: [ScopedLimit(name: "Fable 5", percent: 12.5, resets: weekEnd)], credits: credits)
    check(off { mine.publishNow(u, seat: seat, folder: folder, creditsRead: true) } && said == 1, "a reading is written, and said once")
    let f = file(owner), r = object(f)
    check(mode(f.path) == 0o600 && ["readings", "readings/v2", "readings/v2/claude", "readings/v2/claude/anthropic"].allSatisfy { mode(owner.appendingPathComponent($0).path) == 0o700 },
          "its file is 0600 and its folders 0700")
    let windows = r["windows"] as? [[String: Any]] ?? []
    func window(_ id: String, _ scope: String = "all") -> [String: Any] { windows.first { $0["id"] as? String == id && $0["scope"] as? String == scope } ?? [:] }
    func seconds(_ w: [String: Any]) -> Int? { (w["cadence"] as? [String: Any]).flatMap { $0["kind"] as? String == "fixed" ? $0["seconds"] as? Int : nil } }
    check(seconds(window("five_hour")) == 18_000 && seconds(window("weekly")) == 604_800 && seconds(window("weekly", "model:fable-5")) == 604_800, "Claude's windows are fixed: 5 hours, a week, a model's own week")
    check(window("five_hour")["used"] as? String == "61.4" && window("five_hour")["remaining"] as? String == "38.6" && window("five_hour")["limit"] as? String == "100"
          && window("five_hour")["state"] as? String == "active", "percents as exact text that adds up")
    check((window("weekly")["observedAt"] as? String).flatMap(AIUsage.date).map { abs($0.timeIntervalSince(u.fetchedAt)) < 0.001 } == true
          && window("weekly")["timeBasis"] as? String == "source" && window("weekly")["source"] as? String == "subscription_api", "observed when it was read, from Anthropic's own reply")
    let c = (r["credits"] as? [[String: Any]])?.first ?? [:]
    check(c["used"] as? String == "4.2" && c["limit"] as? String == "50" && c["remaining"] as? String == "45.8" && c["currency"] as? String == "USD" && c["enabled"] as? Bool == true, "the credits, in their currency")
    let text = String(decoding: (try? Data(contentsOf: f)) ?? Data(), as: UTF8.self)
    check(r["schemaVersion"] as? Int == 2 && r["seatKey"] as? String == key.rawValue && !text.isEmpty
          && ![address, "example.com", "Ann", seat.account, seat.organization!, folder, home, ".claude", secretToken, "Work", NSUserName()].contains { text.contains($0) },
          "no address, name, id, path or token in it")
    let allowed: Set<String> = ["schemaVersion", "producerVersion", "vendor", "product", "seatKey", "windows", "credits", "checks", "pool"]
    check(Set(r.keys).isSubset(of: allowed), "…and no member the contract doesn't name (\(r.keys.sorted()))")

    // states
    clear()
    check(off { mine.publishNow(usage(0, 5, ago: 30, fiveResets: nil), seat: seat, folder: folder, creditsRead: false) }, "an untouched 5 hours is written")
    let idle = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(idle["state"] as? String == "idle" && idle["resetsAt"] is NSNull && idle["used"] as? String == "0", "nothing used since the last reset: idle, no reset")
    clear()
    check(off { mine.publishNow(usage(nil, 5, ago: 30, credits: credits, noFive: true, fiveResets: nil), seat: seat, folder: folder, creditsRead: false) }, "a plan with no 5-hour limit is written")
    let none = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(none["state"] as? String == "inapplicable" && none["used"] == nil && (object(file(owner))["credits"] as? [Any])?.isEmpty == true,
          "…says the plan has none; credits carried on from an older reading are not this one's to say")

    // Claude Code's answer, with a limit it refuses to go past
    clear()
    let code = usage(100, 40, ago: 10, source: UsageReader.claudeSource)
    let answer = #"{"type":"control_response","response":{"subtype":"success","request_id":"u1","response":{"rate_limits":{"five_hour":{"utilization":100,"locked_reason":"five_hour_limit"},"seven_day":{"utilization":40,"locked_reason":null},"limits":[{"kind":"weekly_scoped","scope":{"model":{"display_name":"Fable 5"}},"locked_reason":"a new word"}]}}}}"#
    let refusals = ClaudeUsageAsk.refusals(in: Data(answer.utf8))
    check(refusals == [.init(id: "five_hour", scope: "all", reason: "five_hour_limit"), .init(id: "weekly", scope: "model:fable-5", reason: "a new word")]
          && ClaudeUsageAsk.refusals(in: Data(#"{"type":"control_response"}"#.utf8)).isEmpty, "the locked limits of Claude Code's answer")
    // every place a lock can be in, each limit once, and only from a successful answer (agent-usage's claude::usage::locked_windows)
    func locks(_ limits: String, subtype: String = "success", before: String = "") -> [UsageExchange.Refusal] {
        ClaudeUsageAsk.refusals(in: Data((before + #"{"type":"control_response","response":{"subtype":"\#(subtype)","request_id":"u1","response":{"rate_limits":\#(limits)}}}"#).utf8))
    }
    let listed = #"{"five_hour":{"utilization":3},"limits":[{"kind":"session","locked_reason":" five_hour_limit\n"},{"kind":"weekly","locked_reason":true},{"kind":"weekly_all","locked_reason":"late"},{"kind":"else","locked_reason":"x"}],"model_scoped":[{"display_name":"Sonnet 4.5","locked_reason":"weekly_limit"},{"display_name":"Fable 5","locked_reason":""}]}"#
    check(locks(listed) == [.init(id: "five_hour", scope: "all", reason: "five_hour_limit"), .init(id: "weekly", scope: "all", reason: nil), .init(id: "weekly", scope: "model:sonnet-4-5", reason: "weekly_limit")],
          "a lock said in the list of limits (session, weekly, weekly_all) or beside a model's name counts too, once (\(locks(listed)))")
    check(locks(listed, subtype: "error").isEmpty && locks(listed, before: #"{"type":"control_response","response":{"subtype":"error","request_id":"u1"}}"# + "\n").isEmpty
          && locks("null").isEmpty, "an answer that isn't a success says nothing is locked")
    check(off { mine.publishNow(code, seat: seat, folder: folder, creditsRead: false, refusals: refusals) }, "Claude Code's answer is written while the folder names the seat")
    let locked = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(locked["refusal"] as? String == "five_hour_limit" && locked["timeBasis"] as? String == "capture" && locked["source"] as? String == "claude_code"
          && locked["remaining"] as? String == "0", "…as a capture of Claude Code's, with why it refuses")

    // what is never written
    clear(); said = 0
    check(!off { mine.publishNow(usage(1, 1, ago: 5, source: "status line"), seat: seat, folder: folder, creditsRead: false) }, "the status line's numbers name no account: not shared")
    check(!off { mine.publishNow(usage(1, 1, ago: 5), seat: Seat(account: seat.account), folder: folder, creditsRead: false) }, "an account without its organisation: not shared")
    check(!off { mine.publishNow(usage(1, 1, ago: 5, source: UsageReader.claudeSource), seat: team, folder: folder, creditsRead: false) }, "Claude Code's answer for a folder signed in to another seat: not shared")
    check(said == 0 && !fm.fileExists(atPath: file(owner).path), "…and nothing written or said")
    // the old display records never go in
    var old = StatusRecord(state: "ok"); old.weekly = 77; old.updatedAt = at(20); old.numbersAccount = seat.account; old.numbersOrganization = seat.organization
    _ = Store.writeStatus("legacy", old)
    check(!fm.fileExists(atPath: owner.appendingPathComponent("readings").path), "a saved status record makes no shared reading")
    Store.removeStatus("legacy")
}

// MARK: 3. a peer's reading: whose, how fresh, and never one's own
do {
    clear()
    let own = usage(60, 30, ago: 400)
    check(off { mine.peerReading(than: own, seat: seat, folder: folder, now: now) } == nil && !fm.fileExists(atPath: quick.path) && !fm.fileExists(atPath: cli.path),
          "no peer: nothing found, and no folder of a peer's made")
    check(off { mine.publishNow(own, seat: seat, folder: folder, creditsRead: false) }, "its own reading, 400 s old")
    let before = try! Data(contentsOf: file(owner))
    check(off { other.publishNow(usage(72, 31, ago: 90, source: UsageReader.claudeSource), seat: seat, folder: folder, creditsRead: false) }, "a peer's, 90 s old")
    let theirs = try! Data(contentsOf: file(quick))
    said = 0
    let seen = off { mine.peerReading(than: own, seat: seat, folder: folder, now: now) }
    check(seen?.fiveHour == 72 && seen?.weekly == 31 && seen?.source == "Claude Code", "the newer reading, said to be Claude Code's")
    check(seen.map { abs($0.fetchedAt.timeIntervalSince(at(90))) < 0.001 } == true, "…with the time it was observed, not the look's")
    for later in [60.0, 240] {
        let again = off { mine.peerReading(than: own, seat: seat, folder: folder, now: now.addingTimeInterval(later)) }
        check(again?.fetchedAt == seen?.fetchedAt, "looked at \(Int(later)) s later: the same time")
    }
    check((try! Data(contentsOf: file(owner))) == before && (try! Data(contentsOf: file(quick))) == theirs && said == 0, "looking writes nothing and says nothing: a peer's reading is never one's own")
    let turned = UsageExchange(owner: owner, peers: [cli, quick], home: home, announce: {})
    check(off { turned.peerReading(than: own, seat: seat, folder: folder, now: now) } == seen, "the order of the peers changes nothing")

    check(off { mine.peerReading(than: usage(60, 30, ago: 30), seat: seat, folder: folder, now: now) } == nil, "an older reading of a peer's isn't shown over a newer one")
    check(off { mine.peerReading(than: own, seat: team, folder: folder, now: now) } == nil, "the same account in another organisation is another seat")
    signIn(team)
    check(off { mine.peerReading(than: own, seat: seat, folder: folder, now: now) } == nil, "the folder signed in to another seat: nothing is taken")
    signIn(seat)
    let past = off { mine.peerReading(than: usage(60, 30, ago: 400), seat: seat, folder: folder, now: weekEnd.addingTimeInterval(1)) }
    check(past == nil, "past its reset a reading is over, whoever measured it")

    // limit by limit: what a peer saw later is taken, the rest stays, each with its own time
    func meter(_ id: String, _ used: String, ago: TimeInterval, scope: String = "all", resets: Date? = weekEnd) -> AIUsage.Meter {
        AIUsage.Meter(id: id, scope: scope, state: "active", unit: "percent", used: used, limit: "100", remaining: nil, refusal: nil, resetsAt: resets,
                      observedAt: at(ago), source: "claude_code", fresh: true, displayOnly: false)
    }
    func merged(_ m: [AIUsage.Meter], _ own: Usage?, balances: [AIUsage.Balance] = [], creditsAt: Date? = nil) -> UsageExchange.Shown? {
        UsageExchange.merged(.init(meters: m, balances: balances), over: own, creditsAt: creditsAt, now: now)
    }
    let one = merged([meter("five_hour", "72", ago: 20)], own)
    check(one?.usage.fiveHour == 72 && one?.usage.weekly == 30 && one?.times == ["5h": at(20), "wk": at(400)] && one?.usage.fetchedAt == at(400) && one?.usage.source == "Anthropic",
          "a peer that saw one limit of two: that one is taken, the other stays, and the time said for both is the older one's")
    let two = merged([meter("five_hour", "72", ago: 20), meter("weekly", "33", ago: 50)], own)
    check(two?.usage.fiveHour == 72 && two?.usage.weekly == 33 && two?.usage.fetchedAt == at(50) && two?.usage.source == "Claude Code", "two limits seen at two times: the older of the two is the time")
    let fable = ScopedLimit(name: "Fable 5", percent: 8, resets: weekEnd)
    let scoped = usage(60, 30, ago: 400, scoped: [fable])
    let beside = merged([meter("five_hour", "72", ago: 20), meter("weekly", "33", ago: 50)], scoped)
    check(beside?.usage.scoped == [fable] && beside?.usage.fetchedAt == at(50) && beside?.times[fable.key] == at(400), "a model's own limit no peer has: it stays, with its own time beside the newer ones'")
    let single = merged([meter("five_hour", "72", ago: 20)], scoped)
    check(single?.usage.fiveHour == 72 && single?.usage.weekly == 30 && single?.usage.scoped == [fable] && single?.times == ["5h": at(20), "wk": at(400), fable.key: at(400)], "…also when the peer saw one window only")
    check(merged([meter("weekly", "9", ago: 50, scope: "model:fable-5")], scoped)?.usage.scoped == [ScopedLimit(name: "Fable 5", percent: 9, resets: weekEnd)]
          && merged([meter("weekly", "9", ago: 50, scope: "model:sonnet-4-5")], scoped)?.usage.scoped == [fable, ScopedLimit(name: "Sonnet 4.5", percent: 9, resets: weekEnd)],
          "one a peer saw later is taken under the app's name for it, and one only it saw is added")
    check(merged([meter("five_hour", "10", ago: 401), meter("weekly", "10", ago: 500)], scoped) == nil && merged([], scoped) == nil && merged([], nil) == nil, "nothing newer: nothing changes")
    let bare = merged([meter("five_hour", "72", ago: 20), meter("weekly", "33", ago: 50), meter("weekly", "9", ago: 60, scope: "model:fable-5")], nil)
    check(bare?.usage.fiveHour == 72 && bare?.usage.weekly == 33 && bare?.usage.scoped == [ScopedLimit(name: "Fable 5", percent: 9, resets: weekEnd)] && bare?.usage.fetchedAt == at(50), "no numbers of one's own: the records' alone")
    let spent = AIUsage.Balance(id: "extra_usage", scope: "all", currency: "USD", used: "7.5", limit: "50", enabled: true, exhausted: false, observedAt: at(100), source: "subscription_api")
    let mineSpent = usage(60, 30, ago: 400, credits: Credits(enabled: true, used: 4, cap: 50, currency: "USD", out: false))
    let paid = merged([], mineSpent, balances: [spent], creditsAt: at(400))
    check(paid?.usage.credits?.used == 7.5 && paid?.creditsAt == at(100) && paid?.usage.fetchedAt == at(400) && merged([], mineSpent, balances: [spent], creditsAt: at(90)) == nil
          && merged([meter("five_hour", "72", ago: 20)], mineSpent, creditsAt: at(400))?.creditsAt == at(400), "the credits go by their own time too")
    let ended = usage(60, 30, ago: 400, fiveResets: at(10))
    check(merged([meter("weekly", "33", ago: 50)], ended)?.usage.fetchedAt == at(50), "one's own limit past its reset holds no time back")

    // whether the others' records are fresh enough to leave a read of one's own out
    func covered(_ within: TimeInterval = 300, _ s: Seat = seat, noFive: Bool = false) -> Bool { off { mine.coveredByPeers(s, folder: folder, within: within, noFiveHour: noFive, now: now) } }
    check(covered() && !covered(60) && !covered(300, team), "a peer read both limits 90 s ago: covered for 5 minutes, not for one, and for no other seat")
    clear()
    check(off { mine.publishNow(usage(60, 30, ago: 5), seat: seat, folder: folder, creditsRead: false) } && !covered(), "one's own record covers nothing")
    check(off { other.publishNow(Usage(fiveHour: 72, fiveHourResets: fiveEnd, fetchedAt: at(5), source: UsageReader.claudeSource), seat: seat, folder: folder, creditsRead: false) } && !covered() && !covered(noFive: true),
          "nor does a peer that saw one window only")

    // a later capture that shows less of the same week loses to Anthropic's own figure
    clear()
    check(off { mine.publishNow(own, seat: seat, folder: folder, creditsRead: false) } && off { other.publishNow(usage(50, 20, ago: 90, source: UsageReader.claudeSource), seat: seat, folder: folder, creditsRead: false) }
          && off { mine.peerReading(than: own, seat: seat, folder: folder, now: now) } == nil, "a peer's later capture showing less use: not taken")
    // an empty check afterwards keeps the measurement
    clear()
    check(off { other.publishNow(usage(72, 31, ago: 90), seat: seat, folder: folder, creditsRead: false) }
          && off { other.publishNow(.init(outcome: "empty"), source: .claudeCode, seat: seat, folder: folder, at: at(5)) }
          && off { mine.peerReading(than: own, seat: seat, folder: folder, now: now) }?.weekly == 31, "a peer's later empty answer doesn't take its reading away")
}

// MARK: 4. a busy provider
do {
    clear()
    func until(_ s: UsageExchange.Source = .direct, _ t: Date = now) -> Date? { off { mine.blockedUntil(s, seat: seat, folder: folder, now: t) } }
    check(until() == nil, "nobody met a busy provider: ask")
    check(off { other.publishNow(.init(outcome: "busy", stage: "http", notBefore: now.addingTimeInterval(3600)), source: .direct, seat: seat, folder: folder, at: at(60)) }, "a peer was told to wait an hour, a minute ago")
    check(until().map { abs($0.timeIntervalSince(at(60).addingTimeInterval(600))) < 1 } == true, "its word counts for ten minutes from when it asked (\(until().map { "\($0)" } ?? "none"))")
    check(until(.claudeCode) == nil, "…and for the source it asked, not the other one")
    check(until(.direct, now.addingTimeInterval(541)) == nil, "…and no longer")
    check(off { mine.blockedUntil(.direct, seat: nil, folder: folder, now: now) } != nil, "before the token's account is known, the folder's own record says whose limits they are")
    check(off { mine.blockedUntil(.direct, seat: team, folder: folder, now: now) } == nil, "another seat isn't held back")
    check(off { other.publishNow(usage(5, 5, ago: 10), seat: seat, folder: folder, creditsRead: false) } && until() == nil, "the peer got an answer since: ask")
    clear()
    check(off { mine.publishNow(.init(outcome: "busy", stage: "http", notBefore: now.addingTimeInterval(3600)), source: .direct, seat: seat, folder: folder, at: at(60)) }
          && until().map { abs($0.timeIntervalSince(now.addingTimeInterval(3600))) < 1 } == true, "told so itself: the whole hour")
    let c = (object(file(owner))["checks"] as? [[String: Any]])?.first ?? [:]
    check(c["outcome"] as? String == "busy" && c["failureStage"] as? String == "http" && c["nextTryAt"] is String, "the record says busy, where, and until when")

    // the failures as the records say them
    func shared(_ f: ReaderMachine.Failure, _ h: String? = nil) -> UsageExchange.Failed? { UsageReader.shared(f, retryAfter: h, now: now) }
    check(shared(.rateLimited, "120")?.notBefore == now.addingTimeInterval(120) && shared(.rateLimited)?.notBefore == nil && shared(.rateLimited, "0")?.notBefore == nil
          && shared(.rateLimited, "soon")?.notBefore == nil, "only the provider's own Retry-After is a deadline, never this app's back-off")
    check(UsageExchange.retryAfter("Wed, 23 Dec 2026 09:10:00 GMT", now: Date(timeIntervalSince1970: 1_798_016_400)) == Date(timeIntervalSince1970: 1_798_017_000), "…also as a date")
    check(shared(.network(OldNumbers.offline))?.outcome == "offline" && shared(.network("x")) == .init(outcome: "unavailable", stage: "network") && shared(.http(500)) == .init(outcome: "unavailable", stage: "http")
          && shared(.unexpectedReply) == .init(outcome: "invalid_response", stage: "parse") && shared(.signInGone) == nil, "each failure's word and stage; none where nothing was asked")
    clear()
    check(!off { mine.publishNow(.init(outcome: "unavailable", stage: "ask"), source: .claudeCode, seat: team, folder: folder, at: now) }
          && !fm.fileExists(atPath: owner.appendingPathComponent("readings/v2/claude/anthropic").path + "/" + (try! off { AIUsage.seatKey(.account(vendor: "anthropic", account: team.account, organization: team.organization)) }.get()).rawValue.split(separator: "/")[1] + ".json"),
          "Claude Code failing on a folder that names another seat says nothing about this one")
    check(off { mine.publishNow(shared(.signInRejected)!, source: .direct, seat: seat, folder: folder, at: now) }
          && ((object(file(owner))["checks"] as? [[String: Any]])?.first?["outcome"] as? String) == "unavailable", "a rejected sign-in is this user's own matter: others read \"unavailable\"")
}

// MARK: 5. the reader with a peer beside it
do {
    clear(); said = 0
    UsageExchange.live = mine
    var alerts = 0, claudeAsked = 0
    UsageReader.testPoster = { _, _, _, _, _ in alerts += 1; return 0 }
    UsageReader.claudeUsageSeam = { _, _, done in claudeAsked += 1; done(nil, false) }
    var e = AccountEntry(id: "work", name: "Work", label: "W", configDir: folder)
    e.seat = seat; e.notify = true; e.notifyPercent = 80
    try! Store.save([e])
    let suite = "cl-audit-exchange-\(getpid())"
    let r = UsageReader(e, defaults: UserDefaults(suiteName: suite)!, startIn: 3600)
    let token = secretToken, k = Account.sha8(token)
    r.keepForChecks(token: token)
    r.profileFound(address, key: k, account: seat.account, organization: seat.organization)
    let ok = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)
    let iso = ISO8601DateFormatter()
    let body = Data("{\"five_hour\":{\"utilization\":40,\"resets_at\":\"\(iso.string(from: fiveEnd))\"},\"seven_day\":{\"utilization\":30,\"resets_at\":\"\(iso.string(from: weekEnd))\"}}".utf8)
    r.finish(data: body, response: ok, error: nil, asked: Date(), gen: r.generation, key: k)
    check(r.usage?.weekly == 30 && pump { fm.fileExists(atPath: file(owner).path) }, "a good read is shared by the reader itself")
    let ownFile = try! Data(contentsOf: file(owner)), ownTime = r.usage!.fetchedAt
    func record() -> StatusRecord? { Store.status("work") }
    r.save()
    check(record()?.weekly == 30 && record()?.source == "Anthropic", "…and shown as before")

    // a peer measures a little later, past this profile's alert level
    pump(1.2) { false }
    let newer = Usage(fiveHour: 41, fiveHourResets: fiveEnd, weekly: 92, weeklyResets: weekEnd, fetchedAt: Date(), source: UsageReader.claudeSource)
    check(off { other.publishNow(newer, seat: seat, folder: folder, creditsRead: false) }, "a peer's newer reading")
    let machineBefore = r.machine
    r.lookAtPeers()
    check(pump { record()?.weekly == 92 }, "the reader shows it")
    check(record()?.updatedAt.map { abs($0.timeIntervalSince(newer.fetchedAt)) < 0.001 } == true && record()?.source == "Claude Code", "…with the peer's time and source")
    check(r.machine == machineBefore && r.usage?.weekly == 30 && r.usage?.fetchedAt == ownTime, "the reader's own reading and schedule are untouched")
    check(alerts == 0 && (try! Data(contentsOf: file(owner))) == ownFile, "no alert from it, and its own shared record as it was")
    r.lookAtPeers(); pump(0.3) { false }
    check((try! Data(contentsOf: file(owner))) == ownFile, "…however often it looks")

    // its own next reading takes over again
    pump(0.2) { false }
    r.finish(data: body, response: ok, error: nil, asked: Date(), gen: r.generation, key: k)
    r.save()
    check(record()?.weekly == 30 && record()?.source == "Anthropic", "its own newer reading is shown again")

    // a peer met a busy provider: neither the schedule nor Refresh now asks, and nothing else is asked instead
    check(off { other.publishNow(.init(outcome: "busy", stage: "http", notBefore: Date().addingTimeInterval(480)), source: .direct, seat: seat, folder: folder, at: Date()) }, "a peer was told to wait")
    var asks = 0
    let usual = UsageReader.usageSeam
    UsageReader.usageSeam = { _, done in asks += 1; done(body, ok, nil) }
    /// A read as the reader makes it once its sign-in is in: long enough for the shared records to be looked at and the ask made.
    func read(_ event: ReaderMachine.Event) {
        r.sendForChecks(event)
        r.sendForChecks(.signInRead(.token(key: k, expiresAt: nil, plan: nil), generation: r.generation, now: Date()))
        pump(1) { false }
    }
    for (event, name) in [(ReaderMachine.Event.readNow, "a scheduled read"), (.refreshRequested, "Refresh now")] {
        read(event)
        check(asks == 0 && claudeAsked == 0 && !r.machine.inFlight, "\(name): Anthropic isn't asked, and neither is Claude Code in its place")
        check(r.state == .ok && !r.failing && r.usage?.weekly == 30, "\(name): no failure made of it (\(r.state))")
    }
    r.save()
    check(record()?.nextTry.map { $0 >= Date().addingTimeInterval(300) } == true, "the next try is said no sooner than the provider allows (\(record()?.nextTry.map { "\($0)" } ?? "none"))")
    check(off { other.publishNow(Usage(fiveHour: 41, fiveHourResets: fiveEnd, weekly: 31, weeklyResets: weekEnd, fetchedAt: Date(), source: UsageReader.endpointSource), seat: seat, folder: folder, creditsRead: false) }, "the peer got its answer")

    // the peer's reading is fresh: the scheduled reads are left out, but not for ever; one asked for now is made
    let kept = r.machine.usage, keptFile = try! Data(contentsOf: file(owner))
    read(.readNow)
    check(asks == 0 && record()?.weekly == 31 && r.state == .ok && !r.failing && !r.machine.inFlight, "a scheduled read while the peer's is fresh: Anthropic isn't asked again, and the peer's shows (\(asks))")
    check(r.machine.usage == kept && (try! Data(contentsOf: file(owner))) == keptFile && alerts == 0, "…as the peer's: not the reader's own, not written as its own, no alert")
    read(.readNow)
    check(asks == 0, "…nor at the next one")
    read(.readNow)
    check(asks == 1 && r.usage?.weekly == 30, "the third is made: alerts, history and the models' limits come from the reader's own reads (\(asks))")
    pump(1.2) { false }
    check(off { other.publishNow(Usage(fiveHour: 41, fiveHourResets: fiveEnd, weekly: 32, weeklyResets: weekEnd, fetchedAt: Date(), source: UsageReader.endpointSource), seat: seat, folder: folder, creditsRead: false) }, "a fresh one again")
    r.sendForChecks(.refreshRequested, fresh: true)
    r.sendForChecks(.signInRead(.token(key: k, expiresAt: nil, plan: nil), generation: r.generation, now: Date()))
    check(pump { asks == 2 }, "Refresh now asks, whatever a peer has (\(asks))")
    UsageReader.usageSeam = usual

    // the reader's restart takes the saved numbers up and shares nothing from them
    try! fm.removeItem(at: owner.appendingPathComponent("readings"))
    let again = UsageReader(e, defaults: UserDefaults(suiteName: suite)!, startIn: 3600)
    pump(0.5) { false }
    check(again.usage?.weekly == 30 && !fm.fileExists(atPath: file(owner).path), "a restart shows the saved numbers and shares none of them")
    again.stop(); r.stop()

    // closed: nothing is written any more
    mine.close()
    check(!off { mine.publishNow(usage(1, 1, ago: 1), seat: seat, folder: folder, creditsRead: false) } && !fm.fileExists(atPath: file(owner).path), "closed for Uninstall: nothing is written any more")
    UsageExchange.live = nil
    UserDefaults.standard.removePersistentDomain(forName: suite)
}

// MARK: 5b. a peer beside a reader with a model's limit, with none of its own, and with its sign-in gone
let ok200 = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)
func reply(_ code: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse { HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: code, httpVersion: nil, headerFields: headers)! }
/// One reader on a folder of its own seat, its sign-in kept as readSignIn keeps it.
final class Rig {
    let entry: AccountEntry, reader: UsageReader, suite: String
    var token: String
    init(_ id: String, token: String = "made-up-\(UUID().uuidString)", lookedUp: Bool = true) {
        var e = AccountEntry(id: id, name: id, label: "R", configDir: folder)
        e.seat = seat; e.notify = true; e.notifyPercent = 80
        entry = e; suite = "cl-audit-exchange-\(id)-\(getpid())"; self.token = token
        try! Store.save([e])
        reader = UsageReader(e, defaults: UserDefaults(suiteName: suite)!, startIn: 3600)
        reader.keepForChecks(token: token)
        if lookedUp { reader.profileFound(address, key: key, account: seat.account, organization: seat.organization) }
    }
    var key: String { Account.sha8(token) }
    var record: StatusRecord? { Store.status(entry.id) }
    /// A new access token of the same account, as Claude Code renews one.
    func rotate(_ new: String) { token = new; reader.keepForChecks(token: new) }
    func read(_ event: ReaderMachine.Event = .readNow, fresh: Bool = false, wait: TimeInterval = 1) {
        reader.sendForChecks(event, fresh: fresh)
        reader.sendForChecks(.signInRead(.token(key: key, expiresAt: nil, plan: nil), generation: reader.generation, now: Date()))
        pump(wait) { false }
    }
    func end() { reader.stop(); UserDefaults.standard.removePersistentDomain(forName: suite) }
}
/// `peer` writes one window or both, now.
func peerSays(_ five: Double?, _ week: Double?) -> Usage {
    let u = Usage(fiveHour: five, fiveHourResets: five == nil ? nil : fiveEnd, weekly: week, weeklyResets: week == nil ? nil : weekEnd, fetchedAt: Date(), source: UsageReader.claudeSource)
    check(off { other.publishNow(u, seat: seat, folder: folder, creditsRead: false) }, "a peer's reading written")
    return u
}
func body(_ week: Double, fable: Double? = nil) -> Data {
    let iso = ISO8601DateFormatter()
    let limits = fable.map { #", "limits":[{"kind":"session"},{"kind":"weekly_scoped","percent":\#($0),"resets_at":"\#(iso.string(from: weekEnd))","scope":{"model":{"display_name":"Fable 5"}}}]"# } ?? ""
    return Data("{\"five_hour\":{\"utilization\":40,\"resets_at\":\"\(iso.string(from: fiveEnd))\"},\"seven_day\":{\"utilization\":\(week),\"resets_at\":\"\(iso.string(from: weekEnd))\"}\(limits)}".utf8)
}
do {
    clear()
    let mine = UsageExchange(owner: owner, peers: [quick], home: home, announce: {})
    UsageExchange.live = mine
    var alerts = 0, asks = 0
    UsageReader.testPoster = { _, _, _, _, _ in alerts += 1; return 0 }
    UsageReader.claudeUsageSeam = { _, _, done in done(nil, false) }
    UsageReader.usageSeam = { _, done in asks += 1; done(body(30, fable: 8), ok200, nil) }

    let a = Rig("scoped")
    a.reader.finish(data: body(30, fable: 8), response: ok200, error: nil, asked: Date(), gen: a.reader.generation, key: a.key)
    let own = a.reader.usage!, fableKey = own.scoped.first?.key ?? "?"
    check(own.scoped.first?.percent == 8 && pump { fm.fileExists(atPath: file(owner).path) }, "an own reading with a model's limit")
    pump(1.2) { false }
    let bytes = try! Data(contentsOf: file(owner))
    let one = peerSays(55, nil)
    a.reader.lookAtPeers()
    check(pump { a.record?.fiveHour == 55 }, "a chat's word on the 5-hour window alone shows")
    let s = a.record
    func near(_ x: Date?, _ y: Date) -> Bool { x.map { abs($0.timeIntervalSince(y)) < 0.001 } ?? false }
    check(s?.weekly == 30 && s?.scoped?.first?.percent == 8 && near(s?.updatedAt, own.fetchedAt) && near(s?.limitTimes?["5h"], one.fetchedAt) && s?.limitTimes?.count == 1 && s?.source == "Anthropic" && s?.numbersShared == nil,
          "…beside the reader's own week and model's limit; the time said is theirs, and the newer one's own is kept with it")
    let both = peerSays(56, 92)
    a.reader.lookAtPeers()
    check(pump { a.record?.weekly == 92 } && a.record?.scoped?.first?.percent == 8 && near(a.record?.updatedAt, both.fetchedAt) && near(a.record?.limitTimes?[fableKey], own.fetchedAt) && a.record?.source == "Claude Code",
          "both windows a peer's: its time and source, and the model's limit stays with the reader's own time")
    let old = own.fetchedAt.addingTimeInterval(1801)
    check(a.record?.oldLimits(pollMinutes: 5, now: old) == [fableKey] && ProfileShow.load(a.entry).oldLimits(now: old) == [fableKey], "…by which its bar turns grey alone")
    a.read()
    check(asks == 0 && a.record?.scoped?.first?.percent == 8, "a scheduled read is left out for a profile with a model's limit too")
    check(a.reader.usage == own && alerts == 0 && (try! Data(contentsOf: file(owner))) == bytes, "none of it the reader's own: its numbers, alerts and shared record as they were")

    // the sign-in gone: a peer's numbers show, the sign-in's state is still said, and the reader's own old numbers don't
    a.reader.sendForChecks(.readNow)
    a.reader.sendForChecks(.signInRead(.notFound, generation: a.reader.generation, now: Date()))
    check(a.reader.state == .noLogin && pump { a.record?.state == "noLogin" && a.record?.weekly == 92 }, "no sign-in in the Keychain: a peer's reading still shows")
    let show = ProfileShow.load(a.entry)
    check(show.usage?.weekly == 92 && show.usage?.fiveHour == 56 && a.record?.numbersShared == true && a.record?.numbersAccount == seat.account && a.record?.scoped == nil, "…on the screens, for the account the folder names, without the reader's own older ones")
    check(show.display.sign == .signedOut && show.needsLogin && a.record?.needsLogin == true && UsageNotice.signInHeading(show) == "Terminal is signed out", "…and the sign-in is said to be gone all the same")
    check((try! Data(contentsOf: file(owner))) == bytes && alerts == 0, "…nothing of it written as cl_audit's, no alert")
    // a restart takes none of them for its own
    a.reader.stop()
    let again = Rig("scoped", lookedUp: false)
    check(again.reader.usage == nil && again.record?.weekly == 92, "a restart: they aren't the reader's own, and don't blank meanwhile")
    again.reader.tick()
    check(pump { again.record?.numbersShared == true && again.record?.weekly == 92 }, "…and show again from the records")
    again.end()
    try! fm.removeItem(at: quick)
    let alone = Rig("scoped", lookedUp: false)
    alone.reader.sendForChecks(.readNow)
    alone.reader.sendForChecks(.signInRead(.notFound, generation: alone.reader.generation, now: Date()))
    check(pump { alone.record?.weekly == nil } && alone.record?.state == "noLogin" && alone.record?.numbersShared == nil, "no peer and no sign-in: no numbers at all, as ever")
    alone.end()

    // a first start: a peer's numbers at once, and no read beside it
    clear(); asks = 0
    _ = peerSays(12, 34)
    let c = Rig("first", lookedUp: false)
    c.read()
    check(asks == 0 && c.reader.usage == nil && c.record?.weekly == 34 && c.record?.numbersShared == true && !fm.fileExists(atPath: file(owner).path), "a first start beside a fresh peer: its numbers show, nothing is asked, nothing is written")
    signIn(team); c.reader.save()
    check(c.record?.weekly == nil, "…and never for another seat the folder is signed in to")
    signIn(seat); c.end()
    UsageReader.testPoster = nil
}

// MARK: 5c. a deadline met before the account is looked up, after a renewed token, and kept to
do {
    clear()
    let mine = UsageExchange(owner: owner, peers: [quick], home: home, announce: {})
    UsageExchange.live = mine
    var asks = 0
    var answer: () -> (Data?, HTTPURLResponse) = { (nil, reply(429, ["Retry-After": "900"])) }
    UsageReader.usageSeam = { _, done in asks += 1; let a = answer(); done(a.0, a.1, nil) }
    func busy() -> Date? {
        ((object(file(owner))["checks"] as? [[String: Any]])?.first { $0["source"] as? String == "subscription_api" }?["nextTryAt"] as? String).flatMap(AIUsage.date)
    }
    func aboutFifteen(_ d: Date?) -> Bool { d.map { abs($0.timeIntervalSinceNow - 900) < 60 } ?? false }

    let cold = Rig("cold", lookedUp: false)
    cold.read()
    check(asks == 1 && cold.reader.usage == nil && pump { aboutFifteen(busy()) }, "a 429 at a first start, no account looked up yet: its deadline is shared for the folder's seat")
    check(off { other.blockedUntil(.direct, seat: seat, folder: folder, now: Date()) } == nil && off { UsageExchange(owner: quick, peers: [owner], home: home, announce: {}).blockedUntil(.direct, seat: seat, folder: folder, now: Date()) } != nil, "…and another program that looks keeps to it")
    cold.read(); cold.read(.refreshRequested, fresh: true)
    check(asks == 1 && cold.reader.state == .rateLimited, "neither the next scheduled read nor Refresh now asks before it (\(asks))")
    // the records gone or unwritable: the reader's own deadline holds all the same, and a new token changes nothing
    clear()
    cold.read(); cold.read(.refreshRequested, fresh: true)
    cold.rotate("made-up-renewed"); cold.read(); cold.read(.refreshRequested, fresh: true)
    check(asks == 1, "with nothing in the shared records either, and with a renewed sign-in (\(asks))")
    cold.reader.save()
    check(aboutFifteen(cold.record?.nextTry), "…and the next try is said by it (\(cold.record?.nextTry.map { "\($0)" } ?? "none"))")
    cold.end()

    // a token renewed after good reads: its 429 is the same account's, by the folder and then by the lookup
    clear(); asks = 0; answer = { (body(30), ok200!) }
    let turned = Rig("turned")
    turned.read()
    check(asks == 1 && turned.reader.usage?.weekly == 30 && pump { fm.fileExists(atPath: file(owner).path) }, "a good read")
    answer = { (nil, reply(429, ["Retry-After": "900"])) }
    turned.rotate("made-up-renewed-2"); turned.read()
    check(asks == 2 && pump { aboutFifteen(busy()) }, "a 429 with a token renewed since: shared before its own lookup is in")
    clear(); turned.end()
    let named = Rig("named")
    named.rotate("made-up-renewed-3")
    named.reader.profileFound(address, key: named.key, account: seat.account, organization: seat.organization)
    signIn(Seat(account: seat.account, organization: nil, email: address))
    named.read()
    check(asks == 3 && pump { aboutFifteen(busy()) }, "…and by the token's own lookup, whatever the folder's record leaves out")
    signIn(seat); named.end()
    // whose it is can't be told: nothing is shared, and the reader keeps to it by itself
    clear(); asks = 0
    signIn(Seat(account: seat.account, organization: nil, email: address))
    let unknown = Rig("unknown", lookedUp: false)
    unknown.read(); unknown.read(.refreshRequested, fresh: true)
    check(asks == 1 && !fm.fileExists(atPath: file(owner).path), "an account with no organisation named: not shared, and still kept to")
    signIn(seat); unknown.end()
    // stopped while the records are looked at: nothing is asked
    clear(); asks = 0; answer = { (body(30), ok200!) }
    let gone = Rig("gone")
    gone.reader.sendForChecks(.readNow)
    gone.reader.sendForChecks(.signInRead(.token(key: gone.key, expiresAt: nil, plan: nil), generation: gone.reader.generation, now: Date()))
    gone.reader.stop(); pump(0.7) { false }
    check(asks == 0, "a reader removed while it looks at the records asks nothing")
    gone.end()
}

// MARK: 5d. Claude Code asked once for a seat, whoever wants it
do {
    clear()
    let ran = home + "/claude-ran", script = home + "/bin/claude"
    var word = address, limits = #"{"five_hour":{"utilization":100,"resets_at":"\#(iso(fiveEnd))","locked_reason":"five_hour_limit"},"seven_day":{"utilization":44,"resets_at":"\#(iso(weekEnd))"},"limits":[{"kind":"session"},{"kind":"weekly_scoped","percent":7,"resets_at":"\#(iso(weekEnd))","scope":{"model":{"display_name":"Fable 5"}}}]}"#
    func install(_ seconds: Double) {
        try! fm.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
        try! Data("""
        #!/bin/sh
        echo run >> "\(ran)"
        /bin/sleep \(seconds)
        cat <<'EOF'
        {"type":"control_response","response":{"subtype":"success","request_id":"ask-1","response":{"account":{"email":"\(word)","organization":"Ann's Workshop"}}}}
        {"type":"control_response","response":{"subtype":"success","request_id":"ask-2","response":{"rate_limits":\(limits)}}}
        EOF
        /bin/cat > /dev/null
        """.utf8).write(to: URL(fileURLWithPath: script))
        try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script)
    }
    func runs() -> Int { ((try? String(contentsOfFile: ran, encoding: .utf8)) ?? "").split(separator: "\n").count }
    func forget() { clear(); try? fm.removeItem(atPath: ran) }
    var announced = 0
    let mine = UsageExchange(owner: owner, peers: [quick], home: home, announce: { announced += 1 })
    let theirs = UsageExchange(owner: quick, peers: [owner], home: home, announce: {})
    func ask(_ x: UsageExchange) -> UsageExchange.Asked { x.askClaude(script, seat: seat, folder: folder, limit: 20) }

    // two at one moment; the second time the one asking takes longer than one turn of the other's waiting
    for seconds in [1.2, 3] {
        install(seconds); forget()
        var got: [UsageExchange.Asked?] = [nil, nil]
        let lock = NSLock(), group = DispatchGroup()
        for (n, x) in [mine, theirs].enumerated() {
            DispatchQueue.global().async(group: group) { let a = ask(x); lock.lock(); got[n] = a; lock.unlock() }
        }
        check(group.wait(timeout: .now() + 40) == .success && runs() == 1, "two programs want one seat at once, `claude` taking \(seconds) s: one runs (\(runs()))")
        let numbers = got.filter { if case .numbers? = $0 { return true }; return false }.count
        check(numbers == 1 && got.contains(.leftToOthers), "…its answer is the one's that asked, and the other leaves it to it")
    }
    install(0); forget()
    announced = 0
    guard case .numbers(let u) = off({ ask(mine) }) else { print("FAIL: no numbers from the stand-in"); exit(1) }
    check(u.fiveHour == 100 && u.weekly == 44 && u.scoped == [ScopedLimit(name: "Fable 5", percent: 7, resets: u.scoped.first?.resets)] && u.source == "Claude Code" && announced == 1, "the answer in the app's terms, written and said once (\(u))")
    check(off { ask(mine) } == .leftToOthers && off { ask(theirs) } == .leftToOthers && runs() == 1, "asked again a moment after, by either: nothing runs")
    forget(); _ = peerSays(12, nil)
    pump(5.2) { false }                 // (the library asks one source no more than once in 5 seconds, and a chat's word is its word)
    check(off { ask(mine) } != .leftToOthers && runs() == 1, "a chat's word on one window is no answer: `claude` is asked")
    forget(); word = "bea@example.com"; install(0)
    check(off { ask(mine) } == .otherAccount && !fm.fileExists(atPath: file(owner).path), "a `claude` on another account than the folder: dropped, nothing written")
    forget(); word = address; let some = limits; limits = "null"; install(0)
    check(off { ask(mine) } == .noLimits, "no limits at all: said as such")
    limits = some
    check(off { mine.askClaude(script, seat: team, folder: folder, limit: 5) } == .otherAccount && runs() == 1, "a seat the folder isn't on: nothing runs")

    // the reader after a failed direct read
    UsageExchange.live = mine
    UsageReader.claudeForAll = { script }
    var alone = 0, asks = 0
    UsageReader.claudeUsageSeam = { _, _, done in alone += 1; done(nil, false) }
    UsageReader.usageSeam = { _, done in asks += 1; done(nil, reply(500), nil) }
    install(0.3); forget()
    let a = Rig("asks")
    announced = 0
    a.read(wait: 0.1)
    check(pump(15) { a.reader.usage?.weekly == 44 } && a.reader.usage?.source == "Claude Code" && a.reader.state == .ok && runs() == 1 && alone == 0, "a failed direct read: Claude Code's numbers, asked under the lock")
    pump(0.5) { false }
    let locked = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(locked["refusal"] as? String == "five_hour_limit" && announced == 2, "…in the shared record with why it refuses, said once after the failed direct read's word (\(announced), \(locked["refusal"] ?? "-"))")
    a.end()

    install(2.5); forget(); asks = 0
    let b = Rig("waits")
    DispatchQueue.global().async { _ = ask(theirs) }
    check(pump { runs() == 1 }, "another program is asking")
    b.read(wait: 0.1)
    check(pump(20) { b.record?.weekly == 44 } && asks == 1 && runs() == 1 && b.reader.usage == nil && b.record?.source == "Claude Code" && (object(file(owner))["windows"] as? [Any])?.isEmpty != false,
          "the reader waits for it, starts none of its own, and shows what it found as that one's (\(runs()))")
    check(b.reader.failing, "…its own direct read failed all the same")
    b.end()

    // closed for Uninstall while `claude` is asked: waited for, and nothing comes after
    install(1.5); forget()
    DispatchQueue.global().async { _ = ask(mine) }
    check(pump { runs() == 1 }, "an ask under way")
    mine.close()
    try? fm.removeItem(at: owner.appendingPathComponent("readings"))
    pump(2) { false }
    check(!fm.fileExists(atPath: owner.appendingPathComponent("readings").path) && off { ask(mine) } == .leftToOthers && runs() == 1, "close waits for it, and no late write makes the folder again")
    UsageExchange.live = nil; UsageReader.claudeForAll = nil
}

// MARK: 6. the other AI tools
do {
    clear()
    let suite = "cl-audit-exchange-tools-\(getpid())", d = UserDefaults(suiteName: suite)!
    func tools(_ h: String) -> OtherProducts { OtherProducts(owner: owner, home: h, defaults: d, clock: { now }, announce: {}) }
    func make(_ path: String, _ text: String, mode m: Int = 0o600) {
        try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: URL(fileURLWithPath: path)); try! fm.setAttributes([.posixPermissions: m], ofItemAtPath: path)
    }
    let claudeOnly = home + "/only-claude"
    signIn(seat, claudeOnly + "/.claude-a")
    check(!off { tools(claudeOnly).collectNow() } && off { tools(claudeOnly).rowsNow() }.isEmpty && !fm.fileExists(atPath: owner.appendingPathComponent("readings").path),
          "a Mac with Claude alone: no other tool, no card, nothing written")

    let dev = home + "/dev"
    let event = "{\"timestamp\":\"\(AIUsage.instant(at(5400))!)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":38,\"window_minutes\":300,\"resets_at\":\(Int(fiveEnd.timeIntervalSince1970))},\"secondary\":{\"used_percent\":12.5,\"window_minutes\":10080,\"resets_at\":\(Int(weekEnd.timeIntervalSince1970))}}}}\n"
    make(dev + "/.codex/sessions/2026/12/23/rollout-a.jsonl", event)
    check(!off { tools(dev).collectNow() } && off { tools(dev).rowsNow() }.isEmpty, "Codex used here once and not signed in now: not shown")
    make(dev + "/.codex/auth.json", "{}")
    check(off { tools(dev).collectNow() }, "Codex signed in: its last limits are kept")
    let row = off { tools(dev).rowsNow() }
    check(row.count == 1 && row[0].name == "Codex" && row[0].limits.map(\.name) == ["5-hour", "Week"] && row[0].limits.map(\.percent) == [38, 12.5] && !row[0].offer && !row[0].canStop,
          "…and shown (\(row.map(\.limits)))")
    check(row.first?.measured == "measured \(TimeWords.when(at(5400), now: now))", "…dated when Codex noted them (\(row.first?.measured ?? "-"))")
    let kept = (try? fm.contentsOfDirectory(atPath: owner.appendingPathComponent("readings/v2/codex/openai").path)) ?? []
    check(kept.count == 1 && kept[0].hasPrefix("local-"), "kept under a key of this Mac's own")

    // Antigravity: offered, and its command started only after Show limits
    let ran = dev + "/agy-ran"
    make(dev + "/.gemini/antigravity-cli/settings.json", "{}")
    make(dev + "/.local/bin/agy", """
    #!/bin/sh
    echo "$*" >> "\(ran)"
    echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.95,"reset_time":"\(iso(fiveEnd))"}]},{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":0.4,"reset_time":"\(iso(weekEnd))"}]}]}}}'
    """, mode: 0o700)
    _ = off { tools(dev).collectNow() }
    let offered = off { tools(dev).rowsNow() }.first { $0.id == "antigravity" }
    check(offered?.offer == true && offered?.limits.isEmpty == true && !fm.fileExists(atPath: ran), "Antigravity is offered, and its command isn't started")
    let t = tools(dev)
    t.show("antigravity")
    check(pump(15) { t.card.value.first { $0.id == "antigravity" }?.limits.isEmpty == false }, "Show limits: read at once")
    let shown = t.card.value.first { $0.id == "antigravity" }
    check(shown?.limits.map(\.name) == ["Claude and GPT · Week", "Gemini · 5-hour"] && shown?.limits.compactMap { $0.percent.map { Int($0.rounded()) } } == [60, 5] && shown?.canStop == true && shown?.offer == false,
          "…as used percents, by group (\(shown.map { "\($0.limits)" } ?? "-"))")
    check((try? String(contentsOfFile: ran, encoding: .utf8)) == "usage --json\n", "…with one run of its usage command")
    t.hide("antigravity")
    check(pump { !t.card.value.contains { $0.id == "antigravity" } } && t.card.value.map(\.id) == ["codex"], "Stop takes it off, and Codex stays")
    _ = off { tools(dev).collectNow() }
    check((try? String(contentsOfFile: ran, encoding: .utf8)) == "usage --json\n", "…and its command isn't started again")
    d.removePersistentDomain(forName: suite)
}
func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

print(failed == 0 ? "exchange: \(passed) checks passed" : "exchange: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
