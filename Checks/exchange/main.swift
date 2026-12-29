// The readings shared with other programs of this user (Sources/SharedReadings.swift, over cl_kit's AgentUsageExchange), and the other AI
// tools of the Mac (Sources/OtherProducts.swift): what goes into a record and what never does, whose readings are taken and how they
// are shown, a provider's busy deadline kept to, and the reader end to end with a peer beside it. (What the exchange itself promises is
// checked in cl_kit's own suites.)
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/exchange/home (Checks/run.sh sets and guards it). Fake data only:
// example.com addresses and made-up ids. The peers are folders of this home written by the library as another program would; the notices
// have a name of this run's own, no network is asked and no `claude` is run but a stand-in.
import AgentUsageDirect
import AgentUsageExchange
import AppKit
import audit_ui
import ClaudeAuth
import Foundation
import ProfileCore
@testable import UsageDockChecks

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
/// Waits for work of the exchange's; on the main thread what is sent there goes on meanwhile.
func off<T>(_ work: @escaping () async -> T) -> T { Uninstall.waited(work) }
/// Lets the main thread take what was sent to it, until `ok` or a few seconds.
@discardableResult func pump(_ seconds: TimeInterval = 5, until ok: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    return ok()
}
func mode(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p))?[.posixPermissions] as? Int) ?? -1 }
/// Makes `dir`, and every folder above it inside the throwaway home, the owner's alone whatever the umask is: a
/// tool's folder that the group can write to is refused.
func keepPrivate(_ dir: String) {
    var d = dir
    while d.hasPrefix(home + "/") {
        guard chmod(d, 0o700) == 0 else { fatalError("chmod 0700 failed: \(d)") }
        d = (d as NSString).deletingLastPathComponent
    }
}
func object(_ url: URL) -> [String: Any] { (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

let owner = Store.folder
let quick = owner.deletingLastPathComponent().appendingPathComponent("cl_quick"), cli = URL(fileURLWithPath: home + "/temp/n-uf-au/v2/cli")
let address = "ann@example.com", workshop = "Ann's Workshop", secretToken = "made-up-token-value"
let seat = Seat(account: uuid(1), organization: uuid(2), email: address), team = Seat(account: uuid(1), organization: uuid(3), email: address)
let folder = home + "/.claude-work", authFolder = AuthFolder(path: folder)
func signIn(_ s: Seat, _ dir: String = folder) {
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    keepPrivate(dir)
    let j: [String: Any] = ["oauthAccount": ["accountUuid": s.account, "organizationUuid": s.organization ?? "", "emailAddress": s.email ?? "", "organizationName": workshop]]
    try! JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: dir + "/.claude.json"))
}
signIn(seat)

// (whole seconds: a record's times are text)
let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
/// What time the programs here take it to be; nil: what it is.
nonisolated(unsafe) var moment: Date? = now
func at(_ secondsAgo: TimeInterval) -> Date { now.addingTimeInterval(-secondsAgo) }
let fiveEnd = now.addingTimeInterval(7200), weekEnd = now.addingTimeInterval(3 * 86400)
func usage(_ five: Double?, _ week: Double?, ago: TimeInterval, source: String = UsageReader.endpointSource, scoped: [ScopedLimit] = [], credits: Credits? = nil,
           noFive: Bool = false, fiveResets: Date? = fiveEnd) -> Usage {
    Usage(fiveHour: five, fiveHourResets: fiveResets, weekly: week, weeklyResets: weekEnd, fetchedAt: at(ago), source: source, scoped: scoped,
          credits: credits, noFiveHour: noFive)
}

/// Anthropic's profile reply for a sign-in of this seat's.
func profile(_ s: Seat) -> Data {
    try! JSONSerialization.data(withJSONObject: ["account": ["uuid": s.account, "email": s.email ?? ""], "organization": ["uuid": s.organization ?? "", "name": workshop]])
}
func credential(_ s: Seat) -> DirectCredential { DirectCredential("\(secretToken)-\(s.organization ?? "none")")! }

/// One of the user's programs: the same library, a folder of its own, and the folders it looks into.
final class Sharer {
    let shared: SharedReadings
    init(_ owner: URL, peers: [URL] = []) {
        shared = SharedReadings(owner: owner, peers: peers, home: home, prefix: "test.\(getpid()).n-uf", clock: { moment ?? Date() })
    }
    /// Files a reading of its own: one from Anthropic with a sign-in Anthropic's reply names the owner of, one from Claude Code as a
    /// program that asked it does (the folder's record and Claude Code's own word agree).
    func publish(_ u: Usage, _ s: Seat = seat, creditsRead: Bool = false) -> Bool {
        let shared = shared
        guard u.source == UsageReader.claudeSource else {
            shared.identify(credential(s), reply: profile(s))
            return off { await shared.publishNow(u, seat: s, key: credential(s).keyHash8, creditsRead: creditsRead) }
        }
        return off {
            let x = shared.exchange, word = SignedInAccount(email: s.email, organizationName: workshop, origin: .process)
            guard let key = await shared.seatKey(s), let before = try? await x.bracket(authFolder),
                  case .proven(let proof)? = try? await x.verify(before, said: word, others: []),
                  let record = u.direct.record(for: key, source: .claudeCode, withCredits: creditsRead) else { return false }
            return (try? await x.publish(record, verifiedBy: proof)) == .published
        }
    }
    /// Files that asking a source gave nothing.
    func fails(_ f: SharedReadings.Failed, _ source: UsageSource = .subscriptionAPI, _ s: Seat = seat, at: Date) -> Bool {
        off { [shared] in await shared.publishNow(f, source: source, seat: s, key: nil, folder: authFolder, at: at) }
    }
    /// The records of a seat over `own`, as the reader sets them (look, merged).
    func reading(over own: Usage, _ s: Seat = seat) -> Usage? {
        off { [shared] in await shared.seen(s, folder: authFolder, peersOnly: false) }.flatMap { SharedReadings.merged($0, over: own, now: moment ?? Date()) }?.usage
    }
    func until(_ source: UsageSource = .subscriptionAPI, _ s: Seat? = seat) -> Date? { off { [shared] in await shared.blockedUntil(source, seat: s, folder: authFolder) } }
    func close() { off { [shared] in await shared.close() } }
}
let mine = Sharer(owner, peers: [quick, cli])
/// Another program.
let other = Sharer(quick)
let key = off { await mine.shared.seatKey(seat) }!
func file(_ root: URL, _ k: SeatKey = key) -> URL { root.appendingPathComponent("readings/v2/claude/\(k.rawValue).json") }
func clear() { for u in [owner.appendingPathComponent("readings"), quick, cli] { try? fm.removeItem(at: u) }; try? fm.createDirectory(at: owner, withIntermediateDirectories: true); keepPrivate(owner.path) }

// MARK: 1. seats, names and folders
do {
    let golden = off { await mine.shared.seatKey(Seat(account: "acct-example", organization: "org-personal")) }
    check(golden?.rawValue == "anthropic/s-9de432187002a1d3", "the contract's own example of a seat key")
    check(off { await mine.shared.seatKey(Seat(account: "acct-example")) } == nil, "a Claude seat without its organisation has no key")
    check(SharedReadings.changed.rawValue == "local.n-uf.agent-usage.changed" && SharedReadings.notificationPrefix + ".agent-usage.changed" == SharedReadings.changed.rawValue,
          "the notice's name, the same for what the kit posts and what the screens hear")
    let roots = SharedReadings.peerRoots()
    check(roots.count == 2 && roots[0].path == quick.path && roots[1].path.hasSuffix("/n-uf-au/v2/cli") && !fm.fileExists(atPath: quick.path) && !fm.fileExists(atPath: roots[1].path),
          "the peers' folders are named, and not made")
    // none of it holds up the main thread: an answer comes back on it, later
    var answered: Date?? = nil
    mine.shared.blocked(.subscriptionAPI, seat: seat, folder: authFolder) { answered = .some($0); check(Thread.isMainThread, "the answer comes back on the main thread") }
    check(answered == nil && pump { answered != nil }, "…and not before the caller goes on")
}

// MARK: 2. what a record says, and what it never does
do {
    clear()
    let credits = Credits(enabled: true, used: 4.2, cap: 50, currency: "usd", out: false)
    let u = usage(61.4, 20, ago: 60, scoped: [ScopedLimit(name: "Fable 5", percent: 12.5, resets: weekEnd)], credits: credits)
    check(mine.publish(u, creditsRead: true), "a reading is written")
    let f = file(owner), r = object(f)
    check(mode(f.path) == 0o600 && ["readings", "readings/v2", "readings/v2/claude", "readings/v2/claude/anthropic"].allSatisfy { mode(owner.appendingPathComponent($0).path) == 0o700 },
          "its file is 0600 and its folders 0700")
    let windows = r["windows"] as? [[String: Any]] ?? []
    func window(_ id: String, _ scope: String = "all") -> [String: Any] { windows.first { $0["id"] as? String == id && $0["scope"] as? String == scope } ?? [:] }
    func seconds(_ w: [String: Any]) -> Int? { (w["cadence"] as? [String: Any]).flatMap { $0["kind"] as? String == "fixed" ? $0["seconds"] as? Int : nil } }
    check(seconds(window("five_hour")) == 18_000 && seconds(window("weekly")) == 604_800 && seconds(window("weekly", "model:fable-5")) == 604_800, "Claude's windows are fixed: 5 hours, a week, a model's own week")
    check(window("five_hour")["used"] as? String == "61.4" && window("five_hour")["remaining"] as? String == "38.6" && window("five_hour")["limit"] as? String == "100"
          && window("five_hour")["state"] as? String == "active", "percents as exact text that adds up")
    check((window("weekly")["observedAt"] as? String).flatMap { UTCInstant($0) }?.date == u.fetchedAt
          && window("weekly")["timeBasis"] as? String == "source" && window("weekly")["source"] as? String == "subscription_api", "observed when it was read, from Anthropic's own reply")
    let c = (r["credits"] as? [[String: Any]])?.first ?? [:]
    check(c["used"] as? String == "4.2" && c["limit"] as? String == "50" && c["remaining"] as? String == "45.8" && c["currency"] as? String == "USD" && c["enabled"] as? Bool == true, "the credits, in their currency")
    func left(_ limit: String?, _ used: String?) -> String? { SharedReadings.left(of: limit.flatMap { ExactDecimal($0) }, after: used.flatMap { ExactDecimal($0) })?.text }
    check(left("100", "99.9") == "0.1" && left("50", "50.01") == "0" && left(nil, "1") == nil && left("1", nil) == nil, "what is left of a cap: exact, never below zero, unknown when either is")
    let text = String(decoding: (try? Data(contentsOf: f)) ?? Data(), as: UTF8.self)
    check(r["schemaVersion"] as? Int == 2 && r["seatKey"] as? String == key.rawValue && !text.isEmpty
          && ![address, "example.com", "Ann", seat.account, seat.organization!, folder, home, ".claude", secretToken, "Work", NSUserName()].contains { text.contains($0) },
          "no address, name, id, path or token in it")
    let allowed: Set<String> = ["schemaVersion", "producerVersion", "vendor", "product", "seatKey", "windows", "credits", "checks", "pool"]
    check(Set(r.keys).isSubset(of: allowed), "…and no member the contract doesn't name (\(r.keys.sorted()))")

    // states
    clear()
    check(mine.publish(usage(0, 5, ago: 30, fiveResets: nil)), "an untouched 5 hours is written")
    let idle = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(idle["state"] as? String == "idle" && idle["resetsAt"] is NSNull && idle["used"] as? String == "0", "nothing used since the last reset: idle, no reset")
    clear()
    check(mine.publish(usage(nil, 5, ago: 30, credits: credits, noFive: true, fiveResets: nil)), "a plan with no 5-hour limit is written")
    let none = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(none["state"] as? String == "inapplicable" && none["used"] == nil && (object(file(owner))["credits"] as? [Any])?.isEmpty != false,
          "…says the plan has none; credits carried on from an older reading are not this one's to say")

    // what is never written
    clear()
    let shared = mine.shared, its = credential(seat).keyHash8
    check(!off { await shared.publishNow(usage(1, 1, ago: 5, source: "status line"), seat: seat, key: its, creditsRead: false) }, "the status line's numbers name no account: not shared")
    check(!off { await shared.publishNow(usage(1, 1, ago: 5, source: UsageReader.claudeSource), seat: seat, key: its, creditsRead: false) }, "Claude Code's answer is the library's to file, as it asks")
    check(!off { await shared.publishNow(usage(1, 1, ago: 5), seat: Seat(account: seat.account), key: its, creditsRead: false) }, "an account without its organisation: not shared")
    check(!off { await shared.publishNow(usage(1, 1, ago: 5), seat: seat, key: "0badc0de", creditsRead: false) }, "a sign-in no reply of Anthropic's has named the owner of: not shared")
    shared.identify(credential(team), reply: profile(team))
    check(!off { await shared.publishNow(usage(1, 1, ago: 5), seat: seat, key: credential(team).keyHash8, creditsRead: false) }, "…nor one it named another seat for, though the folder names this one")
    let nameless = DirectCredential("made-up-nameless")!
    shared.identify(nameless, reply: Data(#"{"account":{"uuid":"\#(seat.account)"}}"#.utf8))
    check(!off { await shared.publishNow(usage(1, 1, ago: 5), seat: seat, key: nameless.keyHash8, creditsRead: false) }, "…nor one whose reply left the organisation out")
    check(!fm.fileExists(atPath: file(owner).path), "…and nothing written")
    // one seat's sign-in renewed over and over: the proofs of the seats in use stay, and only the one unused longest goes
    let quiet = DirectCredential("made-up-quiet")!, count = 25
    shared.identify(quiet, reply: profile(seat))
    shared.identify(credential(seat), reply: profile(seat))
    func renewed(_ n: Int) -> DirectCredential { DirectCredential("made-up-renewal-\(n)")! }
    func shares(_ c: DirectCredential, _ s: Seat, ago: TimeInterval) -> Bool { off { await shared.publishNow(usage(1, 1, ago: ago), seat: s, key: c.keyHash8, creditsRead: false) } }
    var kept = 0
    for n in 1...count {
        shared.identify(renewed(n), reply: profile(team))
        if shares(credential(seat), seat, ago: TimeInterval(100 - n)) { kept += 1 }
    }
    check(kept == count, "another seat's sign-in renewed \(count) times: this one's own readings are shared all along (\(kept) of \(count))")
    check((count - 5...count).allSatisfy { shares(renewed($0), team, ago: TimeInterval(100 - $0)) }, "…and so are those by the newest sign-ins of the other")
    check(!shares(quiet, seat, ago: 1) && !shares(renewed(1), team, ago: 1), "…while a sign-in not used since is forgotten")
    clear()
    var last = LastUsed<Int>(3)
    for (n, k) in ["a", "b", "c"].enumerated() { last.keep(n, for: k) }
    check(last.use("a") == 0 && last.use("z") == nil && last.keys == ["b", "c", "a"], "a use counts, one of nothing doesn't")
    last.keep(3, for: "d")
    check(last.keys == ["c", "a", "d"] && last.use("b") == nil && last.use("c") == 2, "one past the limit: the one unused longest goes, and no other")
    last.keep(9, for: "a")
    check(last.keys == ["d", "c", "a"] && last.use("a") == 9 && last.use("d") == 3, "the same key again: its newest value, and nobody goes")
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
    check(mine.reading(over: own) == nil && !fm.fileExists(atPath: quick.path) && !fm.fileExists(atPath: cli.path), "no peer: nothing found, and no folder of a peer's made")
    check(mine.publish(own), "its own reading, 400 s old")
    let before = try! Data(contentsOf: file(owner))
    check(other.publish(usage(72, 31, ago: 90, source: UsageReader.claudeSource)), "a peer's, 90 s old")
    let theirs = try! Data(contentsOf: file(quick))
    let seen = mine.reading(over: own)
    check(seen?.fiveHour == 72 && seen?.weekly == 31 && seen?.source == "Claude Code", "the newer reading, said to be Claude Code's")
    check(seen?.fetchedAt == at(90), "…with the time it was observed, not the look's")
    for later in [60.0, 240] {
        moment = now.addingTimeInterval(later)
        check(mine.reading(over: own)?.fetchedAt == seen?.fetchedAt, "looked at \(Int(later)) s later: the same time")
    }
    moment = now
    check((try! Data(contentsOf: file(owner))) == before && (try! Data(contentsOf: file(quick))) == theirs, "looking writes nothing: a peer's reading is never one's own")
    check(Sharer(owner, peers: [cli, quick]).reading(over: own) == seen, "the order of the peers changes nothing")

    check(mine.reading(over: usage(60, 30, ago: 30)) == nil, "an older reading of a peer's isn't shown over a newer one")
    check(mine.reading(over: own, team) == nil, "the same account in another organisation is another seat")
    signIn(team)
    check(mine.reading(over: own) == nil, "the folder signed in to another seat: nothing is taken")
    signIn(seat)
    moment = weekEnd.addingTimeInterval(1)
    check(mine.reading(over: own) == nil, "past its reset a reading is over, whoever measured it")
    moment = now

    // limit by limit: what a peer saw later is taken, the rest stays, each with its own time
    func meter(_ limit: ClaudeMeter.Limit, _ used: Double, ago: TimeInterval, scope: String = "all") -> UsageWindow {
        ClaudeMeter(limit, scope: scope, usedPercent: used, resetsAt: weekEnd).window(observedAt: UTCInstant(at(ago))!, timeBasis: .capture, source: .claudeCode)!
    }
    func merged(_ m: [UsageWindow], _ own: Usage?, credits: [UsageCredit] = [], creditsAt: Date? = nil) -> SharedReadings.Shown? {
        SharedReadings.merged(.init(windows: m, credits: credits), over: own, creditsAt: creditsAt, now: now)
    }
    let one = merged([meter(.fiveHour, 72, ago: 20)], own)
    check(one?.usage.fiveHour == 72 && one?.usage.weekly == 30 && one?.times == ["5h": at(20), "wk": at(400)] && one?.usage.fetchedAt == at(400) && one?.usage.source == "Anthropic",
          "a peer that saw one limit of two: that one is taken, the other stays, and the time said for both is the older one's")
    let two = merged([meter(.fiveHour, 72, ago: 20), meter(.weekly, 33, ago: 50)], own)
    check(two?.usage.fiveHour == 72 && two?.usage.weekly == 33 && two?.usage.fetchedAt == at(50) && two?.usage.source == "Claude Code", "two limits seen at two times: the older of the two is the time")
    let fable = ScopedLimit(name: "Fable 5", percent: 8, resets: weekEnd)
    let scoped = usage(60, 30, ago: 400, scoped: [fable])
    let beside = merged([meter(.fiveHour, 72, ago: 20), meter(.weekly, 33, ago: 50)], scoped)
    check(beside?.usage.scoped == [fable] && beside?.usage.fetchedAt == at(50) && beside?.times[fable.key] == at(400), "a model's own limit no peer has: it stays, with its own time beside the newer ones'")
    let single = merged([meter(.fiveHour, 72, ago: 20)], scoped)
    check(single?.usage.fiveHour == 72 && single?.usage.weekly == 30 && single?.usage.scoped == [fable] && single?.times == ["5h": at(20), "wk": at(400), fable.key: at(400)], "…also when the peer saw one window only")
    check(merged([meter(.weekly, 9, ago: 50, scope: "model:fable-5")], scoped)?.usage.scoped == [ScopedLimit(name: "Fable 5", percent: 9, resets: weekEnd)]
          && merged([meter(.weekly, 9, ago: 50, scope: "model:sonnet-4-5")], scoped)?.usage.scoped == [fable, ScopedLimit(name: "Sonnet 4.5", percent: 9, resets: weekEnd)],
          "one a peer saw later is taken under the app's name for it, and one only it saw is added")
    check(merged([meter(.fiveHour, 10, ago: 401), meter(.weekly, 10, ago: 500)], scoped) == nil && merged([], scoped) == nil && merged([], nil) == nil, "nothing newer: nothing changes")
    let bare = merged([meter(.fiveHour, 72, ago: 20), meter(.weekly, 33, ago: 50), meter(.weekly, 9, ago: 60, scope: "model:fable-5")], nil)
    check(bare?.usage.fiveHour == 72 && bare?.usage.weekly == 33 && bare?.usage.scoped == [ScopedLimit(name: "Fable 5", percent: 9, resets: weekEnd)] && bare?.usage.fetchedAt == at(50), "no numbers of one's own: the records' alone")
    let spent = UsageCredit(id: "extra_usage", currency: "USD", used: ExactDecimal("7.5"), limit: ExactDecimal("50"), enabled: true, exhausted: false,
                            observedAt: UTCInstant(at(100))!, timeBasis: .source, source: .subscriptionAPI)
    let mineSpent = usage(60, 30, ago: 400, credits: Credits(enabled: true, used: 4, cap: 50, currency: "USD", out: false))
    let paid = merged([], mineSpent, credits: [spent], creditsAt: at(400))
    check(paid?.usage.credits?.used == 7.5 && paid?.creditsAt == at(100) && paid?.usage.fetchedAt == at(400) && merged([], mineSpent, credits: [spent], creditsAt: at(90)) == nil
          && merged([meter(.fiveHour, 72, ago: 20)], mineSpent, creditsAt: at(400))?.creditsAt == at(400), "the credits go by their own time too")
    let ended = usage(60, 30, ago: 400, fiveResets: at(10))
    check(merged([meter(.weekly, 33, ago: 50)], ended)?.usage.fetchedAt == at(50), "one's own limit past its reset holds no time back")

    // whether the others' records are fresh enough to leave a read of one's own out
    func covered(_ within: TimeInterval = 300, _ s: Seat = seat, noFive: Bool = false) -> Bool {
        off { await mine.shared.coveredByPeers(s, folder: authFolder, within: within, noFiveHour: noFive) }
    }
    check(covered() && !covered(60) && !covered(300, team), "a peer read both limits 90 s ago: covered for 5 minutes, not for one, and for no other seat")
    clear()
    check(mine.publish(usage(60, 30, ago: 5)) && !covered(), "one's own record covers nothing")
    check(other.publish(Usage(fiveHour: 72, fiveHourResets: fiveEnd, fetchedAt: at(5), source: UsageReader.claudeSource)) && !covered() && !covered(noFive: true),
          "nor does a peer that saw one window only")

    // a later capture that shows less of the same week loses to Anthropic's own figure
    clear()
    check(mine.publish(own) && other.publish(usage(50, 20, ago: 90, source: UsageReader.claudeSource)) && mine.reading(over: own) == nil, "a peer's later capture showing less use: not taken")
    // an empty check afterwards keeps the measurement
    clear()
    check(other.publish(usage(72, 31, ago: 90)) && other.fails(.init(outcome: .empty), .claudeCode, at: at(5)) && mine.reading(over: own)?.weekly == 31, "a peer's later empty answer doesn't take its reading away")
}

// MARK: 4. a busy provider
do {
    clear()
    let hour = SharedReadings.Failed(outcome: .busy, stage: "http", notBefore: now.addingTimeInterval(3600))
    check(mine.until() == nil, "nobody met a busy provider: ask")
    check(other.fails(hour, at: at(60)), "a peer was told to wait an hour, a minute ago")
    check(mine.until().map { abs($0.timeIntervalSince(at(60).addingTimeInterval(600))) < 1 } == true, "its word counts for ten minutes from when it asked (\(mine.until().map { "\($0)" } ?? "none"))")
    check(mine.until(.claudeCode) == nil, "…and for the source it asked, not the other one")
    moment = now.addingTimeInterval(541)
    check(mine.until() == nil, "…and no longer")
    moment = now
    check(mine.until(.subscriptionAPI, nil) != nil, "before the token's account is known, the folder's own record says whose limits they are")
    check(mine.until(.subscriptionAPI, team) == nil, "another seat isn't held back")
    check(other.publish(usage(5, 5, ago: 10)) && mine.until() == nil, "the peer got an answer since: ask")
    clear()
    check(mine.fails(hour, at: at(60)) && mine.until().map { abs($0.timeIntervalSince(now.addingTimeInterval(3600))) < 1 } == true, "told so itself: the whole hour")
    let c = (object(file(owner))["checks"] as? [[String: Any]])?.first ?? [:]
    check(c["outcome"] as? String == "busy" && c["failureStage"] as? String == "http" && c["nextTryAt"] is String, "the record says busy, where, and until when")

    // the failures as the records say them
    func shared(_ f: ReaderMachine.Failure, _ h: String? = nil) -> SharedReadings.Failed? { UsageReader.shared(f, retryAfter: h, now: now) }
    check(shared(.rateLimited, "120")?.notBefore == now.addingTimeInterval(120) && shared(.rateLimited)?.notBefore == nil && shared(.rateLimited, "0")?.notBefore == nil
          && shared(.rateLimited, "soon")?.notBefore == nil, "only the provider's own Retry-After is a deadline, never this app's back-off")
    check(SharedReadings.retryAfter("Wed, 23 Dec 2026 09:10:00 GMT", now: Date(timeIntervalSince1970: 1_798_016_400)) == Date(timeIntervalSince1970: 1_798_017_000), "…also as a date")
    check(shared(.network(OldNumbers.offline))?.outcome == .offline && shared(.network("x")) == .init(outcome: .unavailable, stage: "network") && shared(.http(500)) == .init(outcome: .unavailable, stage: "http")
          && shared(.unexpectedReply) == .init(outcome: .invalidResponse, stage: "parse") && shared(.signInGone) == nil, "each failure's word and stage; none where nothing was asked")
    clear()
    let teamKey = off { await mine.shared.seatKey(team) }!
    check(!mine.fails(.init(outcome: .unavailable, stage: "ask"), .claudeCode, team, at: now) && !fm.fileExists(atPath: file(owner, teamKey).path),
          "Claude Code failing on a folder that names another seat says nothing about this one")
    check(mine.fails(shared(.signInRejected)!, at: now) && ((object(file(owner))["checks"] as? [[String: Any]])?.first?["outcome"] as? String) == "unavailable",
          "a rejected sign-in is this user's own matter: others read \"unavailable\"")
}

// MARK: 5. the reader with a peer beside it
moment = nil          // (from here on the time is what it is)
do {
    clear()
    SharedReadings.live = mine.shared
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
    mine.shared.identify(DirectCredential(token)!, reply: profile(seat))
    r.profileFound(address, key: k, account: seat.account, organization: seat.organization)
    let ok = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)
    let body = Data("{\"five_hour\":{\"utilization\":40,\"resets_at\":\"\(iso(fiveEnd))\"},\"seven_day\":{\"utilization\":30,\"resets_at\":\"\(iso(weekEnd))\"}}".utf8)
    r.finish(data: body, response: ok, error: nil, asked: Date(), gen: r.generation, key: k)
    check(r.usage?.weekly == 30 && pump { fm.fileExists(atPath: file(owner).path) }, "a good read is shared by the reader itself")
    let ownFile = (try? Data(contentsOf: file(owner))) ?? Data(), ownTime = r.usage!.fetchedAt
    func record() -> StatusRecord? { Store.status("work") }
    r.save()
    check(record()?.weekly == 30 && record()?.source == "Anthropic", "…and shown as before")

    // a peer measures a little later, past this profile's alert level
    pump(1.2) { false }
    let newer = Usage(fiveHour: 41, fiveHourResets: fiveEnd, weekly: 92, weeklyResets: weekEnd, fetchedAt: Date(), source: UsageReader.claudeSource)
    check(other.publish(newer), "a peer's newer reading")
    let machineBefore = r.machine
    r.lookAtPeers()
    check(pump { record()?.weekly == 92 }, "the reader shows it")
    check(record()?.updatedAt.map { abs($0.timeIntervalSince(newer.fetchedAt)) < 0.001 } == true && record()?.source == "Claude Code", "…with the peer's time and source")
    check(r.machine == machineBefore && r.usage?.weekly == 30 && r.usage?.fetchedAt == ownTime, "the reader's own reading and schedule are untouched")
    check(alerts == 0 && (try? Data(contentsOf: file(owner))) == ownFile, "no alert from it, and its own shared record as it was")
    r.lookAtPeers(); pump(0.3) { false }
    check((try? Data(contentsOf: file(owner))) == ownFile, "…however often it looks")

    // its own next reading takes over again
    pump(0.2) { false }
    r.finish(data: body, response: ok, error: nil, asked: Date(), gen: r.generation, key: k)
    r.save()
    check(record()?.weekly == 30 && record()?.source == "Anthropic", "its own newer reading is shown again")

    // a peer met a busy provider: neither the schedule nor Refresh now asks, and nothing else is asked instead
    check(other.fails(.init(outcome: .busy, stage: "http", notBefore: Date().addingTimeInterval(480)), at: Date()), "a peer was told to wait")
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
    check(other.publish(Usage(fiveHour: 41, fiveHourResets: fiveEnd, weekly: 31, weeklyResets: weekEnd, fetchedAt: Date(), source: UsageReader.endpointSource)), "the peer got its answer")

    // the peer's reading is fresh: the scheduled reads are left out, but not for ever; one asked for now is made
    let kept = r.machine.usage, keptFile = try? Data(contentsOf: file(owner))
    read(.readNow)
    check(asks == 0 && record()?.weekly == 31 && r.state == .ok && !r.failing && !r.machine.inFlight, "a scheduled read while the peer's is fresh: Anthropic isn't asked again, and the peer's shows (\(asks))")
    check(r.machine.usage == kept && (try? Data(contentsOf: file(owner))) == keptFile && alerts == 0, "…as the peer's: not the reader's own, not written as its own, no alert")
    read(.readNow)
    check(asks == 0, "…nor at the next one")
    read(.readNow)
    check(asks == 1 && r.usage?.weekly == 30, "the third is made: alerts, history and the models' limits come from the reader's own reads (\(asks))")
    pump(1.2) { false }
    check(other.publish(Usage(fiveHour: 41, fiveHourResets: fiveEnd, weekly: 32, weeklyResets: weekEnd, fetchedAt: Date(), source: UsageReader.endpointSource)), "a fresh one again")
    r.sendForChecks(.refreshRequested, fresh: true)
    r.sendForChecks(.signInRead(.token(key: k, expiresAt: nil, plan: nil), generation: r.generation, now: Date()))
    check(pump { asks == 2 }, "Refresh now asks, whatever a peer has (\(asks))")
    UsageReader.usageSeam = usual

    // the reader's restart takes the saved numbers up and shares nothing from them
    pump(0.5) { false }
    try? fm.removeItem(at: owner.appendingPathComponent("readings"))
    let again = UsageReader(e, defaults: UserDefaults(suiteName: suite)!, startIn: 3600)
    pump(0.5) { false }
    check(again.usage?.weekly == 30 && !fm.fileExists(atPath: file(owner).path), "a restart shows the saved numbers and shares none of them")
    again.stop(); r.stop()

    // closed: nothing is written any more
    mine.close()
    check(!mine.publish(usage(1, 1, ago: 1)) && !fm.fileExists(atPath: file(owner).path), "closed for Uninstall: nothing is written any more")
    SharedReadings.live = nil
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
        if lookedUp { lookedUpNow() }
    }
    var key: String { Account.sha8(token) }
    var record: StatusRecord? { Store.status(entry.id) }
    /// Anthropic's profile reply for the sign-in kept now is in, as the reader's lookup takes it.
    func lookedUpNow() {
        SharedReadings.live?.identify(DirectCredential(token)!, reply: profile(seat))
        reader.profileFound(address, key: key, account: seat.account, organization: seat.organization)
    }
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
    check(other.publish(u), "a peer's reading written")
    return u
}
func body(_ week: Double, fable: Double? = nil) -> Data {
    let limits = fable.map { #", "limits":[{"kind":"session"},{"kind":"weekly_scoped","percent":\#($0),"resets_at":"\#(iso(weekEnd))","scope":{"model":{"display_name":"Fable 5"}}}]"# } ?? ""
    return Data("{\"five_hour\":{\"utilization\":40,\"resets_at\":\"\(iso(fiveEnd))\"},\"seven_day\":{\"utilization\":\(week),\"resets_at\":\"\(iso(weekEnd))\"}\(limits)}".utf8)
}
do {
    clear()
    SharedReadings.live = Sharer(owner, peers: [quick]).shared
    var alerts = 0, asks = 0
    UsageReader.testPoster = { _, _, _, _, _ in alerts += 1; return 0 }
    UsageReader.claudeUsageSeam = { _, _, done in done(nil, false) }
    UsageReader.usageSeam = { _, done in asks += 1; done(body(30, fable: 8), ok200, nil) }

    let a = Rig("scoped")
    a.reader.finish(data: body(30, fable: 8), response: ok200, error: nil, asked: Date(), gen: a.reader.generation, key: a.key)
    let own = a.reader.usage!, fableKey = own.scoped.first?.key ?? "?"
    check(own.scoped.first?.percent == 8 && pump { fm.fileExists(atPath: file(owner).path) }, "an own reading with a model's limit")
    pump(1.2) { false }
    let bytes = try? Data(contentsOf: file(owner))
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
    check(a.reader.usage == own && alerts == 0 && (try? Data(contentsOf: file(owner))) == bytes, "none of it the reader's own: its numbers, alerts and shared record as they were")

    // the sign-in gone: a peer's numbers show, the sign-in's state is still said, and the reader's own old numbers don't
    a.reader.sendForChecks(.readNow)
    a.reader.sendForChecks(.signInRead(.notFound, generation: a.reader.generation, now: Date()))
    check(a.reader.state == .noLogin && pump { a.record?.state == "noLogin" && a.record?.weekly == 92 }, "no sign-in in the Keychain: a peer's reading still shows")
    let show = ProfileShow.load(a.entry)
    check(show.usage?.weekly == 92 && show.usage?.fiveHour == 56 && a.record?.numbersShared == true && a.record?.numbersAccount == seat.account && a.record?.scoped == nil, "…on the screens, for the account the folder names, without the reader's own older ones")
    check(show.display.sign == .signedOut && show.needsLogin && a.record?.needsLogin == true && UsageNotice.signInHeading(show) == "Terminal is signed out", "…and the sign-in is said to be gone all the same")
    check((try? Data(contentsOf: file(owner))) == bytes && alerts == 0, "…nothing of it written as cl_audit's, no alert")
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
    SharedReadings.live = Sharer(owner, peers: [quick]).shared
    var asks = 0
    var answer: () -> (Data?, HTTPURLResponse) = { (nil, reply(429, ["Retry-After": "900"])) }
    UsageReader.usageSeam = { _, done in asks += 1; let a = answer(); done(a.0, a.1, nil) }
    func busy() -> Date? {
        ((object(file(owner))["checks"] as? [[String: Any]])?.first { $0["source"] as? String == "subscription_api" }?["nextTryAt"] as? String).flatMap { UTCInstant($0) }?.date
    }
    func aboutFifteen(_ d: Date?) -> Bool { d.map { abs($0.timeIntervalSinceNow - 900) < 60 } ?? false }

    let cold = Rig("cold", lookedUp: false)
    cold.read()
    check(asks == 1 && cold.reader.usage == nil && pump { aboutFifteen(busy()) }, "a 429 at a first start, no account looked up yet: its deadline is shared for the folder's seat")
    check(other.until() == nil && Sharer(quick, peers: [owner]).until() != nil, "…and another program that looks keeps to it")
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
    named.rotate("made-up-renewed-3"); named.lookedUpNow()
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

    // the reader's own lookup: the profile reply that names the account is what its numbers are shared by
    clear(); asks = 0
    var lookups = 0
    UsageReader.profileSeam = { _, done in lookups += 1; done(profile(seat), true) }
    let whole = Rig("whole", lookedUp: false)
    whole.read(wait: 0.1)
    check(pump { whole.reader.usage?.weekly == 30 && fm.fileExists(atPath: file(owner).path) } && asks == 1 && lookups >= 1, "a first read and its lookup, end to end: shared, by one lookup's reply (\(asks), \(lookups))")
    whole.end()
    UsageReader.profileSeam = { _, done in done(nil, false) }
}

// MARK: 5d. Claude Code asked once for a seat, whoever wants it
do {
    clear()
    let ran = home + "/claude-ran", how = home + "/claude-how", script = home + "/bin/claude"
    var word = address, limits = #"{"five_hour":{"utilization":100,"resets_at":"\#(iso(fiveEnd))","locked_reason":"five_hour_limit"},"seven_day":{"utilization":44,"resets_at":"\#(iso(weekEnd))"},"limits":[{"kind":"session"},{"kind":"weekly_scoped","percent":7,"resets_at":"\#(iso(weekEnd))","scope":{"model":{"display_name":"Fable 5"}}}]}"#
    func install(_ seconds: Double) {
        try! fm.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
        try! Data("""
        #!/bin/sh
        echo run >> "\(ran)"
        { for a in "$@"; do echo "arg $a"; done; echo "in $PWD"; /usr/bin/env; } > "\(how)"
        /bin/sleep \(seconds)
        cat <<'EOF'
        {"type":"control_response","response":{"subtype":"success","request_id":"ask-1","response":{"account":{"email":"\(word)","organization":"\(workshop)"}}}}
        {"type":"control_response","response":{"subtype":"success","request_id":"ask-2","response":{"rate_limits":\(limits)}}}
        EOF
        /bin/cat > /dev/null
        """.utf8).write(to: URL(fileURLWithPath: script))
        try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script)
    }
    func runs() -> Int { ((try? String(contentsOfFile: ran, encoding: .utf8)) ?? "").split(separator: "\n").count }
    func forget() { clear(); try? fm.removeItem(atPath: ran) }
    let mine = Sharer(owner, peers: [quick]).shared, theirs = Sharer(quick, peers: [owner]).shared
    func ask(_ x: SharedReadings, _ s: Seat = seat, limit: TimeInterval = 20) -> SharedReadings.Asked { off { await x.askClaude(script, seat: s, folder: authFolder, limit: limit) } }

    // two at one moment; the second time the one asking takes longer than one turn of the other's waiting
    for seconds in [1.2, 3] {
        install(seconds); forget()
        var got: [SharedReadings.Asked?] = [nil, nil]
        let lock = NSLock(), group = DispatchGroup()
        for (n, x) in [mine, theirs].enumerated() {
            DispatchQueue.global().async(group: group) { let a = ask(x); lock.lock(); got[n] = a; lock.unlock() }
        }
        check(group.wait(timeout: .now() + 40) == .success && runs() == 1, "two programs want one seat at once, `claude` taking \(seconds) s: one runs (\(runs()))")
        let numbers = got.filter { if case .numbers? = $0 { return true }; return false }.count
        check(numbers == 1 && got.contains(.leftToOthers), "…its answer is the one's that asked, and the other leaves it to it (\(got))")
    }
    // what a run gets: nothing kept or loaded, hooks off, the folder alone, and no other way in than the folder's own sign-in
    install(0); forget()
    for (name, value) in [("ANTHROPIC_API_KEY", "made-up-key"), ("CLAUDE_CODE_OAUTH_TOKEN", "made-up-token"), ("ANTHROPIC_BASE_URL", "https://elsewhere.example")] { setenv(name, value, 1) }
    let answered = ask(mine)
    for name in ["ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_BASE_URL"] { unsetenv(name) }
    let run = ((try? String(contentsOfFile: how, encoding: .utf8)) ?? "").components(separatedBy: "\n")
    check(["arg -p", "arg --no-session-persistence", "arg --strict-mcp-config", #"arg {"disableAllHooks":true}"#, "CLAUDE_CONFIG_DIR=\(folder)"].allSatisfy(run.contains),
          "`claude` is run once and kept nowhere, with no server and no hook, on the profile's folder (\(run.filter { $0.hasPrefix("arg ") }))")
    check(!run.contains { $0.hasPrefix("ANTHROPIC_") || $0.hasPrefix("CLAUDE_CODE_OAUTH_TOKEN") } && !run.contains("in \(folder)"), "…with no key, token or other provider of this program's, and not in the folder")
    guard case .numbers(let u) = answered else { print("FAIL: no numbers from the stand-in (\(answered))"); exit(1) }
    check(u.fiveHour == 100 && u.weekly == 44 && u.scoped == [ScopedLimit(name: "Fable 5", percent: 7, resets: u.scoped.first?.resets)] && u.source == "Claude Code", "the answer in the app's terms (\(u))")
    check(ask(mine) == .leftToOthers && ask(theirs) == .leftToOthers && runs() == 1, "asked again a moment after, by either: nothing runs")
    forget(); _ = peerSays(12, nil)
    pump(5.2) { false }                 // (the library asks one source no more than once in 5 seconds, and a chat's word is its word)
    check(ask(mine) != .leftToOthers && runs() == 1, "a chat's word on one window is no answer: `claude` is asked")
    // Anthropic's own earlier figure in a peer's record shows more of the week: on the screens that one stands, but it is no answer of
    // Claude Code's to this program, whether the seat was known before the ask or only by it
    for known in [seat, nil] as [Seat?] {
        forget()
        check(other.publish(Usage(fiveHour: 95, fiveHourResets: fiveEnd, weekly: 90, weeklyResets: weekEnd, fetchedAt: Date().addingTimeInterval(-60), source: UsageReader.endpointSource)), "a peer's reading from Anthropic")
        let got = off { await mine.askClaude(script, seat: known, folder: authFolder, limit: 20) }
        let answer: Usage? = if case .numbers(let u) = got { u } else { nil }
        check(answer?.weekly == 44 && answer?.fiveHour == 100 && answer?.source == "Claude Code" && runs() == 1,
              "an ask with the seat \(known == nil ? "not known" : "known") gives Claude Code's own answer, never a peer's figure (\(got))")
        check(off { await mine.seen(seat, folder: authFolder, peersOnly: false) }?.windows.first { $0.id == UsageWindow.weekly && $0.scope == UsageWindow.everything }?.usedPercent == 90,
              "…though the records together hold the peer's")
    }
    forget(); word = "bea@example.com"; install(0)
    check(ask(mine) == .otherAccount && !fm.fileExists(atPath: file(owner).path), "a `claude` on another account than the folder: dropped, nothing written")
    forget(); word = address; let some = limits; limits = "null"; install(0)
    check(ask(mine) == .noLimits, "no limits at all: said as such")
    limits = some
    check(ask(mine, team, limit: 5) == .otherAccount && runs() == 1, "a seat the folder isn't on: nothing runs")

    // the reader after a failed direct read
    SharedReadings.live = mine
    UsageReader.claudeForAll = { script }
    var alone = 0, asks = 0
    UsageReader.claudeUsageSeam = { _, _, done in alone += 1; done(nil, false) }
    UsageReader.usageSeam = { _, done in asks += 1; done(nil, reply(500), nil) }
    install(0.3); forget()
    let a = Rig("asks")
    a.read(wait: 0.1)
    check(pump(15) { a.reader.usage?.weekly == 44 } && a.reader.usage?.source == "Claude Code" && a.reader.state == .ok && runs() == 1 && alone == 0, "a failed direct read: Claude Code's numbers, asked under the lock")
    pump(0.5) { false }
    let locked = (object(file(owner))["windows"] as? [[String: Any]])?.first { $0["id"] as? String == "five_hour" } ?? [:]
    check(locked["refusal"] as? String == "five_hour_limit" && locked["timeBasis"] as? String == "capture" && locked["source"] as? String == "claude_code" && locked["remaining"] as? String == "0",
          "…in the shared record as a capture of Claude Code's, with why it refuses (\(locked["refusal"] ?? "-"))")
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
    off { await mine.close() }
    try? fm.removeItem(at: owner.appendingPathComponent("readings"))
    pump(2) { false }
    check(!fm.fileExists(atPath: owner.appendingPathComponent("readings").path) && ask(mine) == .leftToOthers && runs() == 1, "close waits for it, and no late write makes the folder again")
    SharedReadings.live = nil; UsageReader.claudeForAll = nil
}

// MARK: 6. the other AI tools
do {
    clear()
    moment = now
    let suite = "cl-audit-exchange-tools-\(getpid())"
    @MainActor func tools(_ h: String) -> OtherProducts {
        OtherProducts(owner: owner, home: h, defaults: UserDefaults(suiteName: suite)!, prefix: "test.\(getpid()).n-uf", clock: { moment ?? Date() })
    }
    func collect(_ h: String) -> Bool { off { await tools(h).collectNow() } }
    func rows(_ h: String) -> [OtherProduct] { off { await tools(h).rowsNow() } }
    func make(_ path: String, _ text: String, mode m: Int = 0o600) {
        let dir = (path as NSString).deletingLastPathComponent
        try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        keepPrivate(dir)
        try! Data(text.utf8).write(to: URL(fileURLWithPath: path)); try! fm.setAttributes([.posixPermissions: m], ofItemAtPath: path)
    }
    let claudeOnly = home + "/only-claude"
    signIn(seat, claudeOnly + "/.claude-a")
    check(!collect(claudeOnly) && rows(claudeOnly).isEmpty && !fm.fileExists(atPath: owner.appendingPathComponent("readings").path),
          "a Mac with Claude alone: no other tool, no card, nothing written")

    let dev = home + "/dev"
    let event = "{\"timestamp\":\"\(UTCInstant(at(5400))!.text)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":38,\"window_minutes\":300,\"resets_at\":\(Int(fiveEnd.timeIntervalSince1970))},\"secondary\":{\"used_percent\":12.5,\"window_minutes\":10080,\"resets_at\":\(Int(weekEnd.timeIntervalSince1970))}}}}\n"
    make(dev + "/.codex/sessions/2026/12/23/rollout-a.jsonl", event)
    check(!collect(dev) && rows(dev).isEmpty, "Codex used here once and not signed in now: not shown")
    make(dev + "/.codex/auth.json", "{}")
    check(collect(dev), "Codex signed in: its last limits are kept")
    let row = rows(dev)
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
    _ = collect(dev)
    let offered = rows(dev).first { $0.id == "antigravity" }
    check(offered?.offer == true && offered?.limits.isEmpty == true && !fm.fileExists(atPath: ran), "Antigravity is offered, and its command isn't started")
    MainActor.assumeIsolated {
        let t = tools(dev)
        t.show("antigravity")
        check(pump(15) { t.card.value.first { $0.id == "antigravity" }?.limits.isEmpty == false }, "Show limits: read at once")
        let shown = t.card.value.first { $0.id == "antigravity" }
        check(shown?.limits.map(\.name) == ["Claude and GPT · Week", "Gemini · 5-hour"] && shown?.limits.compactMap { $0.percent.map { Int($0.rounded()) } } == [60, 5] && shown?.canStop == true && shown?.offer == false,
              "…as used percents, by group (\(shown.map { "\($0.limits)" } ?? "-"))")
        check((try? String(contentsOfFile: ran, encoding: .utf8)) == "usage --json\n", "…with one run of its usage command")
        t.hide("antigravity")
        check(pump { !t.card.value.contains { $0.id == "antigravity" } } && t.card.value.map(\.id) == ["codex"], "Stop takes it off, and Codex stays")
    }
    _ = collect(dev)
    check((try? String(contentsOfFile: ran, encoding: .utf8)) == "usage --json\n", "…and its command isn't started again")
    UserDefaults.standard.removePersistentDomain(forName: suite)
}

// MARK: 7. the tool profiles (Sources/ToolService.swift): made once from files, read only when the gate lets them be, told about by group
do {
    clear()
    moment = now
    /// The alerts it sent.
    final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [ToolService.Alert] = []
        func take(_ a: ToolService.Alert) -> Int32 { lock.lock(); defer { lock.unlock() }; held.append(a); return 0 }
        var all: [ToolService.Alert] { lock.lock(); defer { lock.unlock() }; return held }
    }
    func make(_ path: String, _ text: String, mode m: Int = 0o600) {
        let dir = (path as NSString).deletingLastPathComponent
        try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        keepPrivate(dir)
        try! Data(text.utf8).write(to: URL(fileURLWithPath: path)); try! fm.setAttributes([.posixPermissions: m], ofItemAtPath: path)
    }
    var suites: [String] = []
    /// Changes a service's first tool profile; with none there, the check fails instead of the program trapping.
    func editFirst(_ service: ToolService, line: Int = #line, _ change: (inout ToolProfileEntry) -> Void) {
        var found = false
        try! service.store.edit { if !$0.profiles.isEmpty { change(&$0.profiles[0]); found = true } }
        check(found, "a tool profile to change", line: line)
    }
    /// A Mac of its own: a home, a data folder, and what the old card had been told.
    func mac(_ name: String, choice: String? = nil, clock: (@Sendable () -> Date)? = nil) -> (home: String, owner: URL, sent: Sent, service: ToolService, defaults: UserDefaults) {
        let h = home + "/tool-macs/\(name)", own = URL(fileURLWithPath: h + "/data")
        try? fm.removeItem(atPath: h)
        try! fm.createDirectory(atPath: h, withIntermediateDirectories: true)
        keepPrivate(h)
        let suite = "cl-audit-exchange-service-\(name)-\(getpid())", d = UserDefaults(suiteName: suite)!, sent = Sent()
        suites.append(suite)
        if let choice { d.set(choice, forKey: ToolService.legacyAntigravityKey) }
        let service = ToolService(owner: own, home: h, defaults: d, prefix: "test.\(getpid()).n-uf", clock: clock ?? { moment ?? Date() }, announce: {}, send: { sent.take($0) })
        return (h, own, sent, service, d)
    }
    let event = "{\"timestamp\":\"\(UTCInstant(at(60))!.text)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":38,\"window_minutes\":300,\"resets_at\":\(Int(fiveEnd.timeIntervalSince1970))},\"secondary\":{\"used_percent\":12.5,\"window_minutes\":10080,\"resets_at\":\(Int(weekEnd.timeIntervalSince1970))}}}}\n"
    func codex(_ h: String) {
        make(h + "/.codex/sessions/2026/12/23/rollout-a.jsonl", event)
        make(h + "/.codex/auth.json", "{}", mode: 0o000)          // (there, and never opened)
    }
    func agy(_ h: String) {
        make(h + "/.gemini/antigravity-cli/settings.json", "{}")
        make(h + "/.local/bin/agy", """
        #!/bin/sh
        echo "$*" >> "\(h)/agy-ran"
        echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.05,"reset_time":"\(iso(fiveEnd))"}]},{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":0.4,"reset_time":"\(iso(weekEnd))"}]}]}}}'
        """, mode: 0o700)
    }
    func runs(_ h: String) -> Int { (try? String(contentsOfFile: h + "/agy-ran", encoding: .utf8))?.split(separator: "\n").count ?? 0 }
    func records(_ results: [ToolCollectionResult]) -> [ToolStatusRecord] {
        results.compactMap { if case .collected(let r) = $0 { return r } else { return nil } }
    }

    // a Mac with Claude alone
    let plain = mac("claude-only")
    signIn(seat, plain.home + "/.claude-a")
    check(!off { await plain.service.migrateOnce() } && off { await plain.service.collectDue() }.isEmpty && off { await plain.service.refresh() }.isEmpty,
          "a Mac with Claude alone: no tool profile is made and nothing is read")
    check(!fm.fileExists(atPath: plain.owner.path), "…and nothing is written, tools.json least of all")

    // Codex, signed in
    let dev = mac("codex")
    codex(dev.home)
    check(off { await dev.service.migrateOnce() }, "Codex signed in: its profile is made")
    let made = (try? dev.service.store.load()) ?? ToolProfilesDocument()
    check(made.profiles.map(\.id) == ["tool-codex-default"] && made.profiles.first?.notify == false && made.profiles.first?.autoDiscovered == true
          && made.profiles.first?.folder == dev.home + "/.codex", "…one, found by cl_audit, its alerts off (\(made.profiles.map(\.id)))")
    check(mode(dev.service.store.toolsURL.path) == 0o600, "…in tools.json, the owner's alone")
    check(!off { await dev.service.migrateOnce() }, "…once: a second look changes nothing")
    let read = records(off { await dev.service.collectDue() })
    check(read.first?.state == "ok" && read.first?.limits.map(\.usedPercent).sorted() == [12.5, 38], "its session files are read (\(read.first?.limits ?? []))")
    check(mode((try? dev.service.store.statusURL(for: "tool-codex-default").path) ?? "") == 0o600, "…into tool-status, the owner's alone")
    let looker = UsageExchange(.init(owner: dev.owner, home: dev.home, notificationPrefix: "test.\(getpid()).n-uf"))
    let key = off { try? await looker.localSeatKey(vendor: "openai", product: .codex, profile: ToolService.seatProfile(folder: dev.home + "/.codex", usual: ".codex")) }
    check(key != nil && read.first?.cachedSeatKey == key?.rawValue && (try? dev.service.store.load())?.profiles.first?.cachedSeatKey == key?.rawValue,
          "…under the seat key of this Mac's folder, as agent-usage names it (\(read.first?.cachedSeatKey ?? "-") / \(key?.rawValue ?? "-"))")
    check(ToolService.seatProfile(folder: "/made-up/ann/.codex", usual: ".codex", userHome: "/made-up/ann") == "default"
          && ToolService.seatProfile(folder: "/made-up/ann/elsewhere", usual: ".codex", userHome: "/made-up/ann").hasPrefix("folder-"),
          "…\"default\" for the usual folder of the account's own home")
    check(off { await dev.service.collectDue() }.allSatisfy { if case .notDue = $0 { return true } else { return false } } && dev.sent.all.isEmpty,
          "read again only when due, and a profile with alerts off tells nobody")

    // Antigravity: what the old card was told
    let hidden = mac("hidden", choice: "hidden")
    agy(hidden.home)
    check(off { await hidden.service.migrateOnce() }, "stopped on the old card: remembered")
    let kept = (try? hidden.service.store.load()) ?? ToolProfilesDocument()
    check(kept.profiles.isEmpty && kept.dismissedDefaults == ["antigravity"], "…as dismissed, with no profile (\(kept.dismissedDefaults))")
    _ = off { await hidden.service.collectDue() }
    check(runs(hidden.home) == 0, "…and its command isn't started")

    let unasked = mac("unasked")
    agy(unasked.home)
    check(off { await unasked.service.migrateOnce() } && (try? unasked.service.store.load())?.profiles.map(\.probeConsent) == [false],
          "never asked: a profile without consent")
    let denied = off { await unasked.service.collectDue() } + off { await unasked.service.refresh() }
    check(denied == Array(repeating: .denied(profileID: "tool-antigravity-default", reason: .missingProbeConsent), count: 2)
          && runs(unasked.home) == 0 && !fm.fileExists(atPath: unasked.service.store.statusDirectoryURL.path) && !fm.fileExists(atPath: unasked.owner.appendingPathComponent("readings").path),
          "…which starts nothing and writes nothing, asked by a person too (\(denied))")
    off { await unasked.service.applyLegacyAntigravity(shown: true) }
    check((try? unasked.service.store.load())?.profiles.map(\.probeConsent) == [true] && runs(unasked.home) == 0, "Show limits on the card: consent, kept on the profile")
    editFirst(unasked.service) { $0.enabled = false }
    check(off { await unasked.service.collectDue() } == [.denied(profileID: "tool-antigravity-default", reason: .disabled)]
          && runs(unasked.home) == 0 && !fm.fileExists(atPath: unasked.service.store.statusDirectoryURL.path), "turned off: nothing is started or written")
    editFirst(unasked.service) { $0.enabled = true }
    off { await unasked.service.applyLegacyAntigravity(shown: false) }
    check((try? unasked.service.store.load())?.profiles.map(\.probeConsent) == [false], "Stop takes the consent back")

    off { await hidden.service.applyLegacyAntigravity(shown: true) }
    let again = (try? hidden.service.store.load()) ?? ToolProfilesDocument()
    check(again.profiles.map(\.id) == ["tool-antigravity-default"] && again.profiles.first?.probeConsent == true && again.dismissedDefaults.isEmpty,
          "Show limits after Stop: the profile is made then")

    // asked for on the old card before: read, and told about once, by name and group
    let asked = mac("shown", choice: "shown")
    agy(asked.home)
    check(off { await asked.service.migrateOnce() } && (try? asked.service.store.load())?.profiles.map(\.probeConsent) == [true] && runs(asked.home) == 0,
          "shown on the old card: consent carries over, and making the profile starts nothing")
    editFirst(asked.service) { $0.notify = true }
    let first = records(off { await asked.service.collectDue() })
    check(runs(asked.home) == 1 && first.first?.limits.map(\.group).sorted() == ["group:claude-gpt", "group:gemini"], "due: its command runs once (\(first.first?.limits ?? []))")
    check(asked.sent.all.map(\.title) == ["Antigravity · Gemini: 5-hour limit at 95%"] && asked.sent.all.first?.thread == "tool-antigravity-default",
          "…and the limit over the threshold is told, with its group (\(asked.sent.all.map(\.title)))")
    moment = now.addingTimeInterval(60)
    _ = off { await asked.service.refresh(id: "tool-antigravity-default") }
    check(runs(asked.home) == 2 && asked.sent.all.count == 1, "a person asks: read again, the same window not told twice (\(asked.sent.all.count))")
    moment = now

    // allowed on its page: the agent's round that the change starts reads it at once
    let allowed = mac("allowed")
    agy(allowed.home)
    check(off { await allowed.service.migrateOnce() } && off { await allowed.service.collectDue() }.count == 1 && runs(allowed.home) == 0, "not allowed yet: nothing is run")
    try! allowed.service.store.edit { $0.profiles[0].probeConsent = true }
    check(records(off { await allowed.service.collectDue() }).count == 1 && runs(allowed.home) == 1, "allowed: due at once, without a Refresh now")

    // another folder: what was told about the old one says nothing of it
    let moving = mac("moving")
    codex(moving.home)
    make(moving.home + "/codex-two/sessions/2026/12/23/rollout-b.jsonl", event)
    check(off { await moving.service.migrateOnce() }, "Codex, to be moved")
    try! moving.service.store.edit { $0.profiles[0].notify = true; $0.profiles[0].notifyPercent = 30 }
    _ = off { await moving.service.collectDue() }
    check(moving.sent.all.count == 1, "told once of the first folder (\(moving.sent.all.map(\.title)))")
    try! moving.service.store.edit { $0.profiles[0].folder = moving.home + "/codex-two" }
    check((try? moving.service.store.loadStatus(for: "tool-codex-default")) == nil, "moved: the old reading is gone")
    _ = off { await moving.service.collectDue() }
    check(moving.sent.all.count == 2, "the new folder is read at once and told of by itself (\(moving.sent.all.count))")

    // closed
    off { await asked.service.close() }
    try! fm.removeItem(at: asked.owner)
    check(off { await asked.service.collectDue() }.isEmpty && off { await asked.service.refresh() }.isEmpty && !off { await asked.service.migrateOnce() },
          "closed: nothing is read or made")
    off { await asked.service.applyLegacyAntigravity(shown: true) }
    check(!fm.fileExists(atPath: asked.owner.path) && runs(asked.home) == 2, "…and the data folder is not made again")

    /// What the card told the tool profiles, and where a test holds the reads.
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [Bool] = [], released = 0
        @discardableResult func add(_ v: Bool) -> Int { lock.lock(); defer { lock.unlock() }; held.append(v); return held.count }
        var all: [Bool] { lock.lock(); defer { lock.unlock() }; return held }
        func release(_ n: Int) { lock.lock(); defer { lock.unlock() }; released = n }
        func isReleased(_ n: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return released >= n }
    }

    // the card: Show limits, then Stop while the command is still being read
    /// An `agy` that says it started, and answers only once it is let go.
    func slowAgy(_ h: String) {
        agy(h)
        make(h + "/.local/bin/agy", """
        #!/bin/sh
        : > "\(h)/agy-started"
        n=0
        while [ ! -f "\(h)/agy-go" ] && [ $n -lt 80 ]; do /bin/sleep 0.05; n=$((n+1)); done
        echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.5,"reset_time":"\(iso(fiveEnd))"}]}]}}}'
        """, mode: 0o700)
    }
    @MainActor func cardOf(_ m: (home: String, owner: URL, sent: Sent, service: ToolService, defaults: UserDefaults), _ told: Seen) -> OtherProducts {
        let t = OtherProducts(owner: URL(fileURLWithPath: m.home + "/card"), home: m.home, defaults: m.defaults, prefix: "test.\(getpid()).n-uf", clock: { moment ?? Date() })
        let service = m.service
        t.tellToolsForChecks = { shown in await service.applyLegacyAntigravity(shown: shown); told.add(shown) }
        return t
    }
    func consent(_ service: ToolService) -> [Bool] { (try? service.store.load())?.profiles.map(\.probeConsent) ?? [] }

    let rapid = mac("rapid"), rapidTold = Seen()
    slowAgy(rapid.home)
    check(off { await rapid.service.migrateOnce() } && consent(rapid.service) == [false], "a profile without consent, for the card")
    MainActor.assumeIsolated {
        let t = cardOf(rapid, rapidTold)
        t.show("antigravity")
        check(pump(10) { fm.fileExists(atPath: rapid.home + "/agy-started") }, "Show limits: the command is being read")
        t.hide("antigravity")
        pump(0.3) { false }
        make(rapid.home + "/agy-go", "")
        check(pump(15) { rapidTold.all.count == 2 }, "both choices reach the tool profiles (\(rapidTold.all))")
    }
    check(rapidTold.all == [false, false] && consent(rapid.service) == [false], "Stop during the first read is never undone by Show limits (\(rapidTold.all))")

    let shut = mac("shut"), shutTold = Seen()
    slowAgy(shut.home)
    MainActor.assumeIsolated {
        let t = cardOf(shut, shutTold)
        t.show("antigravity")
        check(pump(10) { fm.fileExists(atPath: shut.home + "/agy-started") }, "a read under way")
        let go = shut.home + "/agy-go"
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { _ = FileManager.default.createFile(atPath: go, contents: nil) }
        off { await t.close() }
        t.hide("antigravity")
        t.show("antigravity")
        pump(1) { false }
    }
    check(shutTold.all.isEmpty && !fm.fileExists(atPath: shut.owner.path), "closed: the tool profiles are told nothing, and nothing is written for them (\(shutTold.all))")

    // close waits for a choice already on its way to the tool profiles
    let holding = mac("holding"), entered = Seen()
    MainActor.assumeIsolated {
        let t = OtherProducts(owner: URL(fileURLWithPath: holding.home + "/card"), home: holding.home, defaults: holding.defaults, prefix: "test.\(getpid()).n-uf", clock: { moment ?? Date() })
        t.tellToolsForChecks = { _ in
            entered.add(true)
            for _ in 0..<1000 where !entered.isReleased(1) { try? await Task.sleep(nanoseconds: 10_000_000) }
            entered.add(false)
        }
        t.show("antigravity")
        check(pump(10) { entered.all.count == 1 }, "the choice is on its way to the tool profiles")
        var closed = false
        Task { await t.close(); closed = true }
        pump(0.3) { false }
        check(!closed && entered.all == [true], "close waits while it is being written")
        entered.release(1)
        check(pump(10) { closed } && entered.all == [true, false], "…and returns once it is done (\(entered.all))")
    }

    // the alert level and the back notice a profile has are the ones alerted by
    for back in [false, true] {
        let level = mac("level-\(back)")
        codex(level.home)
        check(off { await level.service.migrateOnce() }, "a profile with its own alert level")
        try! level.service.store.edit { $0.profiles[0].notify = true; $0.profiles[0].notifyPercent = 30; $0.profiles[0].notifyBack = back }
        _ = off { await level.service.collectDue() }
        check(level.sent.all.map(\.title) == ["Codex: 5-hour limit at 38%"], "the chosen level is the one alerted at (\(level.sent.all.map(\.title)))")
        try! level.service.store.edit { $0.profiles[0].notifyPercent = 60 }
        moment = now.addingTimeInterval(120)
        _ = off { await level.service.refresh(id: "tool-codex-default") }
        moment = now
        check(level.sent.all.map(\.title) == ["Codex: 5-hour limit at 38%"] + (back ? ["Codex: 5-hour limit has room again"] : []),
              "room again is told only with the back notice on (\(back): \(level.sent.all.map(\.title)))")
    }

    // two asks for one profile at once: still a person's ask until the last is done
    // (its clock goes on 20 s at every look, so the second ask is past the collector's shortest gap between two)
    let ticks = Seen(), start = now
    let twice = mac("twice", clock: { start.addingTimeInterval(TimeInterval(20 * ticks.add(true))) }), manual = Seen()
    codex(twice.home)
    check(off { await twice.service.migrateOnce() }, "a profile to ask twice about")
    twice.service.readingForChecks.withLock { hook in
        hook = { asked in
            let n = manual.add(asked)
            for _ in 0..<500 where !manual.isReleased(n) { try? await Task.sleep(nanoseconds: 10_000_000) }
        }
    }
    let service = twice.service, id = "tool-codex-default", done = Seen()
    Task.detached { _ = await service.refresh(id: id); done.add(true) }
    check(pump { manual.all.count == 1 }, "the first ask is reading")
    Task.detached { _ = await service.refresh(id: id); done.add(true) }
    check(pump { service.askedForChecks[id] == 2 }, "…and a second one waits for it")
    manual.release(1)
    check(pump { manual.all.count == 2 && done.all.count == 1 }, "the first is done, the second is reading")
    check(manual.all == [true, true] && service.askedForChecks == [id: 1], "…still as a person's ask (\(manual.all), \(service.askedForChecks))")
    manual.release(2)
    check(pump { done.all.count == 2 } && service.askedForChecks.isEmpty, "both done: no ask is left (\(service.askedForChecks))")
    for s in suites { UserDefaults.standard.removePersistentDomain(forName: s) }
}

print(failed == 0 ? "exchange: \(passed) checks passed" : "exchange: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
