// A profile turned off (Sources/ActiveProfiles.swift, Settings ▸ the profile ▸ Profile ▸ Enabled): what an older profiles file says, that off
// and on again loses nothing, that nothing of a disabled profile is ever taken for a removed one's, that nothing reads, shows, counts or
// alerts about it, that the shared readings other programs take stay as they are, and which profile stands in for it, over every mix of
// enabled and disabled ones. Last, the profile's own page: turned off and on, no control on it moves.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/profiles/home (Checks/run.sh sets and guards it). Fake data only:
// example.com addresses, made-up ids and tokens. The Keychain tool, Anthropic, the alerts, the Dock and the menu bar are stand-ins that
// count what is asked of them.
import AddressPrivacy
import AgentUsageDirect
import AppKit
@testable import audit_ui
import ClaudeAuth
@testable import CLUI
import Foundation
import ProfileCore
import SwiftUI

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/profiles/home"), Store.folder.path.hasPrefix(home) else { print("refusing: HOME is \(home)"); exit(2) }
AddressPrivacy.shared.apply(blur: false)     // Show emails on, as every suite reads addresses in clear (nothing is written)
Store.announce = {}; Store.announceStatus = { _ in }
BackupPrefs.store = MemoryPrefs(); BackupPrefs.shared.reload()
SessionsMove.prefs = MemoryPrefs()
SettingsModel.applyInstalls = false
SettingsModel.followsDock = false
var dockWrites = 0
DockWriter.backend = DockWriter.Backend(read: { DockWriter.Lists(pinned: [], recent: []) }, write: { _ in dockWrites += 1 }, restart: { dockWrites += 1 })
_ = NSApplication.shared

var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
/// Lets the main thread take what was sent to it, until `ok` or a few seconds.
@discardableResult func pump(_ seconds: TimeInterval = 5, until ok: () -> Bool = { false }) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    return ok()
}
func put(_ path: String, _ text: String) {
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
}
func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
/// Every file below a folder with its bytes and when it was written.
func disk(_ top: String) -> [String: String] {
    var out: [String: String] = [:]
    for p in (try? fm.subpathsOfDirectory(atPath: top)) ?? [] {
        var st = stat()
        guard lstat(top + "/" + p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
        out[p] = "\(SwitchEngine.sha(fm.contents(atPath: top + "/" + p) ?? Data())) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
    }
    return out
}
/// A made-up profile, signed in to an account of its own.
func profile(_ id: String, _ n: Int, enabled: Bool = true) -> AccountEntry {
    var e = AccountEntry(id: id, name: id.capitalized, label: id.uppercased(), configDir: "~/.claude-\(id)")
    e.seat = Seat(account: uuid(n), organization: uuid(n + 100), email: "\(id)@example.com")
    e.desktop = .separate; e.desktopDataDir = "~/Library/Application Support/Claude-\(id)"
    e.enabled = enabled
    return e
}
func signIn(_ e: AccountEntry) {
    let j: [String: Any] = ["oauthAccount": ["accountUuid": e.seat!.account, "organizationUuid": e.seat!.organization!, "emailAddress": e.seat!.email!]]
    put(expand(e.configDir) + "/.claude.json", String(decoding: try! JSONSerialization.data(withJSONObject: j), as: UTF8.self))
}
func record(_ e: AccountEntry, week: Double) {
    var s = StatusRecord(state: "ok")
    s.fiveHour = 12; s.fiveHourResets = Date().addingTimeInterval(7200); s.weekly = week; s.weeklyResets = Date().addingTimeInterval(3 * 86400)
    s.updatedAt = Date(); s.source = UsageReader.endpointSource; s.plan = "max"
    s.loginEmail = e.seat?.email; s.expectedEmail = e.seat?.email
    s.numbersOwner = e.seat?.email; s.numbersAccount = e.seat?.account; s.numbersOrganization = e.seat?.organization
    _ = Store.writeStatus(e.id, s)
}
func entry(_ id: String) -> AccountEntry? { Store.load().first { $0.id == id } }

// ============ 1. the profiles file: an older one, and off and on again ============
do {
    put(Store.configURL.path, """
    {"accounts":[{"id":"main","name":"Main","label":"MAIN","configDir":"~/.claude"},{"id":"work","name":"Work","label":"WORK","configDir":"~/.claude-work","iconHidden":true}]}
    """)
    let old = Store.load(), bytes = try! Data(contentsOf: Store.configURL)
    check(old.map(\.id) == ["main", "work"] && old.allSatisfy(\.enabled), "a profiles file from before the switch: every profile is enabled")
    check(try! Data(contentsOf: Store.configURL) == bytes, "…and reading it writes nothing")
    check(!ActiveProfiles.allDisabled(old) && ActiveProfiles.enabled(old) == old, "…so nothing changes for anyone")

    // everything a profile can have set, off, saved, read, on, saved, read
    var full = profile("full", 1)
    full.name = "Studio"; full.label = "STU"; full.color = .pink; full.frame = .teal; full.accent = .lime; full.style = .pace; full.pollMinutes = 15
    full.notify = false; full.notifyPercent = 75; full.notifyBack = false; full.autoRenew = true; full.peekSeconds = 1.5; full.menuBar = true
    full.menuBarLook.label = true; full.dockRuns = .withWindow; full.showFable = false; full.waiting = WaitingChoice(notify: .finished, sound: false)
    full.standby = [StandbyAccount(email: "other@example.com", seat: Seat(account: uuid(9), organization: uuid(109), email: "other@example.com"), id: "s1")]
    full.forgotten = ["x/y"]
    let beside = profile("beside", 2)
    try! Store.save([beside, full])
    let m = SettingsModel()
    m.selection = full.id
    m.setEnabled(full.id, false)
    let off = entry(full.id)
    check(off?.enabled == false && Store.load().map(\.id) == ["beside", "full"], "disabled: saved at once, in its place")
    check(m.selection == full.id && m.isValid(full.id) && m.accounts.count == 2 && m.savedNote == "profile disabled", "…still listed and chosen in Settings (\(m.savedNote ?? "no note"))")
    check(off.map { var e = $0; e.enabled = true; return e } == full, "…with everything else as it was")
    let again = SettingsModel()
    check(again.accounts.first { $0.id == full.id }?.enabled == false && !again.isFirstRun, "…and so after a new start")
    again.setEnabled(full.id, true)
    func said(_ e: AccountEntry) -> String { let j = JSONEncoder(); j.outputFormatting = .sortedKeys; return String(decoding: try! j.encode(e), as: UTF8.self) }
    check(!said(full).contains(#""enabled""#) && said(off!).contains(#""enabled":false"#), "only a disabled profile's record says it: an enabled one's is written as before there was a switch")
    let spelled = #"{"id":"x","enabled":true}"#
    check((try? JSONDecoder().decode(AccountEntry.self, from: Data(spelled.utf8))) == (try? JSONDecoder().decode(AccountEntry.self, from: Data(#"{"id":"x"}"#.utf8))), "…and one spelled out as enabled is the same profile")
    check(entry(full.id) == full && Store.load() == [beside, full], "on again: the very profile it was (name, label, colours, icons, alerts, accounts)")

    // the page's own choices: the switch goes through the model, the other choices as they always did
    let page = savedProfile(full, again).value.choices
    check(page.enabled && ProfileChoices(off!).enabled == false, "the page's switch shows it")
    check(SettingNotes.note(from: full, to: off!)?.title == "Disabled · Studio" && SettingNotes.note(from: off!, to: full)?.title == "Enabled · Studio", "a note says what each does")

    // a move to another Mac carries it; a file from before it makes an enabled profile
    let carried = SessionsMove.read(SessionsMove.make([off!, beside], parts: [:], all: [beside, off!], move: true))
    check(carried?.profiles.map(\.entry.enabled) == [false, true], "a move carries it")
    var plain = try! JSONSerialization.jsonObject(with: SessionsMove.make([off!], parts: [:], all: [off!], move: true)) as! [String: Any]
    var one = (plain["profiles"] as! [[String: Any]])[0], settings = one["settings"] as! [String: Any]
    settings["enabled"] = nil; one["settings"] = settings; plain["profiles"] = [one]
    check(SessionsMove.read(try! JSONSerialization.data(withJSONObject: plain))?.profiles.first?.entry.enabled == true, "…and an older move's profiles are enabled")
    settings["enabled"] = "no"; one["settings"] = settings; plain["profiles"] = [one]
    check(SessionsMove.read(try! JSONSerialization.data(withJSONObject: plain))?.profiles.first?.entry.enabled == true, "…as one whose value isn't a yes or no")
}

// ============ 2. nothing of a disabled profile is a removed profile's ============
do {
    let on = profile("on", 1), off = profile("off", 2, enabled: false)
    try! Store.save([on, off])
    for e in [on, off] {
        record(e, week: 30); signIn(e)
        put(Store.statusFolder.appendingPathComponent("\(e.id).prev").path, "{}")
    }
    let place = BackupPrefs.placeURL
    func backup(_ p: String, _ id: String) {
        put(place.path + "/\(p)/\(id)/backup.json", #"{"id":"\#(id)","profile":"\#(p)","created":"2025-01-02T03:04:05Z","kind":{"type":"manual"}}"#)
        put(place.path + "/\(p)/\(id)/data.bin", String(repeating: p, count: 5000))
    }
    for p in ["on", "off", "gone"] { backup(p, "20250102-030405-abcd") }
    put(Store.statusFolder.appendingPathComponent("gone.json").path, "{}")
    let before = disk(home)
    check(LegacyBackup.all(place).count == 3, "three backups are there (\(LegacyBackup.all(place).map(\.profile)))")

    let known = StorageWork.profiles()
    check(known == ["on", "off"] && (try! Data(contentsOf: Store.configURL)).isEmpty == false && StorageMeasure.profileIDs(try! Data(contentsOf: Store.configURL)) == ["on", "off"],
          "the storage's profiles hold the disabled one, read by the app and by --measure-storage alike")
    check(try! BackupRetention.orphans(place: place, profiles: known)?.map(\.profile) == ["gone"], "a disabled profile's backups are no removed profile's; a removed one's are")
    let r = StorageMeasure.measure(folder: Store.folder, profiles: known), asGone = StorageMeasure.measure(folder: Store.folder, profiles: ["on"])
    check(r[.backupsActive].files == 4 && r[.backupsOrphaned].files == 2 && asGone[.backupsOrphaned].files == 4, "…measured as a profile's own (\(r[.backupsActive].files), \(r[.backupsOrphaned].files))")
    check(try! StorageWork.look(place: place, profiles: known).state.orphans.map(\.id) == ["gone"], "…and never offered for the Trash on the storage page")

    // compact backups: neither an orphan nor offered as one, whatever the budget
    let store = try! BackupCAS(place: place)
    for old in LegacyBackup.all(place) { _ = try! store.migrate(old, launch: "check", held: []) }
    check(store.list(profile: "off").snapshots.count == 1 && (try! BackupRetention.orphans(place: place, profiles: known))?.map(\.profile) == ["gone"], "the same for compact backups")
    let plan = try! BackupRetention.plan(store, profiles: known, held: [], policy: BackupRetention.Policy(keepLast: 1, keepDays: 0))
    check(!plan.candidates.contains { $0.profile == "off" }, "…and its last one is never offered as one that may go")

    // the clean-up: only the removed profile's record goes
    check(Set(Cleanup.staleStatus(in: Store.statusFolder, ids: Set(Store.load().map(\.id))).map(\.lastPathComponent)) == ["gone.json"], "the clean-up's stale records are the removed profile's alone")
    _ = Cleanup.run("check")
    let after = disk(home)
    let lost = before.keys.filter { after[$0] == nil && !$0.contains("/backups/") }
    check(lost.count == 1 && lost.first?.hasSuffix("status/gone.json") == true, "a clean-up leaves the disabled profile's folder, record and copy (\(lost))")
    check(before.filter { $0.key.hasPrefix(".claude-off/") }.allSatisfy { after[$0.key] == $0.value } && dockWrites == 0, "…unchanged, and the Dock isn't written")
    try? fm.removeItem(at: place)
}

// ============ 3. the agent: no read, no Keychain, no network, no record, no reading, no alert ============
do {
    /// The Keychain's and Anthropic's stand-ins: who was asked for, by profile.
    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var keychain: [String: Int] = [:], network: [String: Int] = [:]
        func key(_ id: String) { lock.withLock { keychain[id, default: 0] += 1 } }
        func net(_ id: String) { lock.withLock { network[id, default: 0] += 1 } }
        func counts(_ id: String) -> [Int] { lock.withLock { [keychain[id] ?? 0, network[id] ?? 0] } }
    }
    let asked = Asked()
    let live = profile("live", 11)
    var quiet = profile("quiet", 12)
    quiet.waiting = WaitingChoice(); quiet.menuBar = true; quiet.autoRenew = true
    var lit = live; lit.menuBar = true
    let both = [quiet, lit]
    for e in both { signIn(e); record(e, week: 40) }
    let items = Dictionary(uniqueKeysWithValues: both.flatMap { e in Account(e).keychainServices.map { ($0, e.id) } })
    func token(_ id: String) -> String { "made-up-token-\(id)" }
    let byKey = Dictionary(uniqueKeysWithValues: both.map { (Account.sha8(token($0.id)), $0.id) })
    KeychainSignIn.runSecurity = { args in
        guard let i = args.firstIndex(of: "-s"), let id = items[args[i + 1]] else { return (KeychainSignIn.notFoundStatus, Data()) }
        asked.key(id)
        return (0, Data(#"{"claudeAiOauth":{"accessToken":"\#(token(id))","expiresAt":\#(Int(Date().addingTimeInterval(7200).timeIntervalSince1970 * 1000)),"subscriptionType":"max"}}"#.utf8))
    }
    UsageReader.usageSeam = { c, done in
        asked.net(byKey[c.keyHash8] ?? "?")
        let reply = #"{"five_hour":{"utilization":99,"resets_at":"\#(ISO8601DateFormatter().string(from: Date().addingTimeInterval(7000)))"},"seven_day":{"utilization":97,"resets_at":"\#(ISO8601DateFormatter().string(from: Date().addingTimeInterval(200_000)))"}}"#
        done(Data(reply.utf8), HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
    }
    UsageReader.profileSeam = { c, done in
        guard let e = both.first(where: { $0.id == byKey[c.keyHash8] }) else { done(nil, false); return }
        done(try! JSONSerialization.data(withJSONObject: ["account": ["uuid": e.seat!.account, "email": e.seat!.email!], "organization": ["uuid": e.seat!.organization!, "name": "Workshop"]]), true)
    }
    UsageReader.recordQuietFor = 0
    let alertLock = NSLock()
    var alerts: [String] = [], waiting: [[String]] = []
    UsageReader.testPoster = { id, _, _, _, _ in alertLock.withLock { alerts.append(id) }; return 0 }
    UsageReader.testWaiting = { waiting += $0 }
    func alerted(_ id: String) -> Int { alertLock.withLock { alerts.filter { $0.hasPrefix(id + ".") }.count } }
    SharedReadings.live = SharedReadings(owner: Store.folder, peers: [], home: home, prefix: "test.\(getpid()).n-uf")
    let readings = Store.folder.appendingPathComponent("readings/v2").path

    // while both are on: both are read, and the shared readings hold both
    try! Store.save(both)
    let agent = AgentDelegate()
    agent.defaults.set(["\(uuid(77))|permission"], forKey: UsageReader.notifiedKey("quiet"))
    agent.reload()
    pump(12) { asked.counts("quiet")[1] >= 1 && asked.counts("live")[1] >= 1 && alerted("quiet") >= 1 && disk(readings).filter { $0.key.hasSuffix(".json") }.count >= 2 }
    pump(1)
    check(asked.counts("quiet").allSatisfy { $0 > 0 } && asked.counts("live").allSatisfy { $0 > 0 }, "both enabled: both sign-ins and both usages are read (\(asked.counts("quiet")), \(asked.counts("live")))")
    check(alerted("quiet") > 0 && agent.order == ["quiet", "live"] && agent.menuBarProfiles().map(\.entry.id) == ["quiet", "live"], "…and both alert and stand in the menu bar (\(alerts))")
    let shared = disk(readings).filter { $0.key.hasSuffix(".json") }
    check(shared.count >= 2, "…and each has its shared reading (\(shared.keys.sorted()))")

    // disabled
    try! Store.update("quiet") { $0.enabled = false }
    let kept = agent.readers["quiet"]
    let marks = agent.defaults.dictionaryRepresentation().filter { $0.key.hasSuffix(".quiet") && !$0.key.hasPrefix("waitingNotified") }.keys.sorted()
    agent.reload()
    let status = Store.statusFolder.appendingPathComponent("quiet.json").path, statusBytes = fm.contents(atPath: status)
    let countsThen = asked.counts("quiet"), alertsThen = alerted("quiet"), readingsThen = disk(readings), liveThen = asked.counts("live")
    check(agent.readers["quiet"] == nil && agent.order == ["live"] && kept?.machine.stopped == true, "disabled: its reader stops and is let go")
    check(waiting.contains { $0.first == "--waiting-clear" } && !waiting.contains { $0.first == "--waiting-alert" }, "…its Waiting on you notifications are taken back (\(waiting))")
    check(agent.menuBarProfiles().map(\.entry.id) == ["live"], "…it has no menu bar icon")

    // every way to a read: the ticks, Refresh all, a refresh by its name, the sign-in and waiting watch, a peer's notice, an answer that comes late
    for _ in 0..<3 {
        agent.tick(); agent.refresh(nil); agent.refresh("quiet")
        agent.readers.values.forEach { $0.watchSignIn(); $0.watchWaiting(); $0.save(); $0.lookAtPeers() }
        pump(0.6)
    }
    kept?.tick(); kept?.refreshNow(); kept?.watchSignIn(); kept?.watchWaiting(); kept?.save(); kept?.lookAtPeers(); kept?.renewLogin()
    kept?.finish(data: nil, response: HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "600"]), error: nil,
                 gen: kept?.generation ?? 0, key: Account.sha8(token("quiet")))
    pump(1.5)
    check(asked.counts("quiet") == countsThen, "no scheduled read, no Refresh all, no Keychain read and no request for it (\(asked.counts("quiet")) as \(countsThen))")
    check(asked.counts("live")[1] > liveThen[1], "…while the enabled one is read on (\(asked.counts("live")[1]) after \(liveThen[1]))")
    check(alerted("quiet") == alertsThen, "no alert about it")
    check(fm.contents(atPath: status) == statusBytes && statusBytes != nil, "its saved record is kept, and never written")
    // its own shared record, by its seat's key: as it was, byte for byte and to the nanosecond
    let seatKey = Uninstall.waited { await SharedReadings.live!.seatKey(quiet.seat!) }!.rawValue
    let readingsNow = disk(readings), mine = readingsThen.keys.filter { $0.contains(seatKey) }
    check(!mine.isEmpty && mine.allSatisfy { readingsNow[$0] == readingsThen[$0] }, "the disabled profile's reading in readings/v2 is untouched (\(mine))")
    check(Set(readingsNow.keys) == Set(readingsThen.keys), "…no reading is taken away and none is added")
    check(Agent.readMark()?.profiles == 1, "the agent's mark counts the profiles it reads")

    // the folder's sign-in moves on meanwhile: the disabled profile stays as it was left
    let moved = profile("moved", 13)
    var seatNow = quiet; seatNow.seat = moved.seat; signIn(seatNow)
    agent.noteAccounts()
    check(entry("quiet")?.seat?.account == quiet.seat?.account && entry("quiet")?.standby.isEmpty == true, "its folder signed in to another account: nothing is noted while it is off")
    signIn(quiet)

    // on again: read again, from what it had
    try! Store.update("quiet") { $0.enabled = true }
    agent.reload()
    check(agent.order == ["quiet", "live"] && agent.readers["quiet"]?.usage?.weekly == 97, "enabled again: a reader that starts from its saved numbers")
    check(marks.allSatisfy { agent.defaults.object(forKey: $0) != nil } && !marks.isEmpty, "…with its alert marks kept, so nothing is alerted twice (\(marks.count))")
    pump(8) { asked.counts("quiet")[0] > countsThen[0] }
    check(asked.counts("quiet")[0] > countsThen[0], "…and its sign-in is read again")
    pump(1)
    check(alerted("quiet") == alertsThen, "…with no second alert for the same limits")

    // removed while it was off: everything kept for it goes, as for any removed profile
    try! Store.update("quiet") { $0.enabled = false }
    agent.reload()
    try! Store.save([lit])
    agent.reload()
    check(!fm.fileExists(atPath: status) && !agent.defaults.dictionaryRepresentation().keys.contains { $0.hasSuffix(".quiet") }, "removed while it was disabled: its record and marks go then")
    // all of them off: an agent at rest
    try! Store.update("live") { $0.enabled = false }
    agent.reload()
    let rest = asked.counts("live")
    agent.tick(); agent.refresh(nil); pump(1)
    check(agent.order.isEmpty && agent.readers.isEmpty && asked.counts("live") == rest && Agent.readMark()?.profiles == 0, "all disabled: nothing is read at all")
    SharedReadings.live = nil
    UsageReader.testPoster = nil; UsageReader.testWaiting = nil
    KeychainSignIn.runSecurity = { _ in (KeychainSignIn.notFoundStatus, Data()) }
    for k in agent.defaults.dictionaryRepresentation().keys where k.hasSuffix(".live") || k.hasSuffix(".quiet") { agent.defaults.removeObject(forKey: k) }
}

// ============ 4. every screen, over every mix of enabled and disabled ============
let ids = ["ann", "ben", "cleo", "dan", "eve", "fay"]
do {
    var cases = 0
    for n in 0...ids.count {
        for mask in 0..<(1 << n) {
            let list = (0..<n).map { profile(ids[$0], 20 + $0, enabled: mask & (1 << $0) != 0) }
            let on = list.filter(\.enabled).map(\.id)
            for wanted in [nil, "nobody"] + list.map({ Optional($0.id) }) {
                cases += 1
                let pick = ActiveProfiles.pick(wanted, in: list)
                let good: Bool
                switch pick {
                case .none: good = n == 0
                case .allDisabled: good = n > 0 && on.isEmpty
                case .profile(let id):
                    // itself while it is on; else the first enabled one after it, going round
                    let at = wanted.flatMap { w in list.firstIndex { $0.id == w } } ?? 0
                    let want = (0..<n).map { list[(at + $0) % n] }.first(where: \.enabled)?.id
                    good = on.contains(id) && id == want && (wanted.map { !on.contains($0) || id == $0 } ?? true)
                }
                if !good { check(false, "\(n) profiles, mask \(mask), \(wanted ?? "none") chosen: \(pick)") }
            }
            // the agent's plan: what is read is what is on, and only a profile that is gone is forgotten
            let plan = ActiveProfiles.readers(list, reading: Set(ids), resting: [])
            if plan.read != on || Set(plan.forget) != Set(ids).subtracting(list.map(\.id)) || Set(plan.stop) != Set(list.map(\.id)).subtracting(on) || plan.resting != Set(plan.stop) {
                check(false, "\(n) profiles, mask \(mask): the readers' plan \(plan)")
            }
            if ActiveProfiles.allDisabled(list) != (n > 0 && on.isEmpty) || FirstRun.needed(list) != (n == 0) { check(false, "\(n) profiles, mask \(mask): all disabled, or first run") }
        }
    }
    check(cases == (0...ids.count).reduce(0) { $0 + (1 << $1) * ($1 + 2) }, "which profile stands in: \(cases) cases, every mix of up to \(ids.count) profiles with every one chosen")
}
do {
    let defaults = UserDefaults(suiteName: "cl-audit-profiles-\(getpid())")!
    CapacityPrefsStore.save(CapacityPrefs(), to: defaults)
    let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    let app = AppDelegate()
    let some = Array(ids.prefix(4))
    for mask in 0..<(1 << some.count) {
        let list = some.enumerated().map { i, id in var e = profile(id, 20 + i, enabled: mask & (1 << i) != 0); e.menuBar = true; return e }
        let on = list.filter(\.enabled).map(\.id), none = on.isEmpty, what = "on: \(on.joined(separator: " "))"
        try! Store.save(list)
        for e in list { record(e, week: 50) }
        // the Dashboard and the launcher, with the last profile chosen before
        let model = LauncherModel()
        model.reload(); model.selected = 99
        model.reload()
        check(model.rows.map(\.id) == on && model.shownRows.map(\.id) == on && model.filtered.map(\.id) == on, "\(what): the cards and the launcher's rows (⌘1…) are the enabled ones")
        check(none ? model.selected == 0 : model.filtered.indices.contains(model.selected), "\(what): a row that is there is chosen (\(model.selected))")
        let screen = MainScreenView(model: model, actions: LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})).live.value
        check((screen.allDisabled?.title == "All profiles disabled") == none && !screen.noProfiles, "\(what): the Dashboard says \(none ? "all are disabled" : "nothing of it"), never “No profiles yet”")
        var went: [String] = []
        var actions = LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: { went.append("settings") })
        actions.settingsLink = { went.append($0.profile) }
        let palette = PaletteView(model: model, week: WeekSummary(), actions: actions)
        check((palette.live.value.allDisabled != nil) == none && palette.live.value.profiles == on.count, "\(what): the launcher likewise")
        palette.actions.enable()
        check(went == [none ? some[0] : "settings"], "\(what): the key leads to \(none ? "the profile's page" : "Settings")")
        check((StripState.of(model, AgentStarter.shared) == .allDisabled) == none, "\(what): the display in the strip")
        for q in some { model.query = q; check(model.filtered.map(\.id) == on.filter { $0 == q }, "\(what): a search for \(q)") }
        // the Dock menu of cl_audit
        let dock = app.managerDockMenu().items.map(\.title)
        check(dock.filter { $0.hasPrefix("Open Claude ") } == on.map { "Open Claude \($0.capitalized)" } && dock.contains("All profiles disabled…") == none
              && !dock.contains { $0.hasPrefix("Set up") }, "\(what): cl_audit's Dock menu (\(dock))")
        // the widget reads the file by itself
        // (handed the throwaway folder: by itself it looks in the real home, as its own is its sandbox's)
        check(AgentFiles.load(from: Store.folder).map(\.id) == on && AgentFiles.allDisabled(in: Store.folder) == none, "\(what): the widget")
        // capacity: totals of the enabled ones, the widget's message, the menu bar's item
        let inputs = Capacity.inputs(list, record: { _ in nil }, history: { _ in [] })
        let cap = Capacity.model(inputs, now: Date(), calendar: utc), whole = Capacity.model(inputs, now: Date(), calendar: utc, all: true)
        check(cap.lines.flatMap(\.profiles).map { $0.lowercased() } == on && whole.lines.count == some.count && cap.allDisabled == none, "\(what): capacity counts the enabled ones; Billing's list has all")
        let frame = CapacityWidgetBuilder.frame(cap, prefs: CapacityPrefs(), blur: false, calendar: utc, locale: Locale(identifier: "en_GB"))
        check((frame.message?.title == "All profiles disabled") == none && frame.message?.title != "No profiles yet", "\(what): the Capacity widget (\(frame.message?.title ?? "numbers"))")
        if none { check(CapacityBarBuilder.value(cap, prefs: CapacityPrefs(), calendar: utc) == nil, "\(what): no Capacity item in the menu bar") }
        // the Dock icons: none for a disabled profile, whatever its own switch says; its pin goes and is not taken for its switch
        for e in list {
            check(e.runs.dockIcon == e.enabled && e.runs.window == e.enabled && !(e.usageOnly) && !e.iconHidden, "\(what): \(e.id)'s Dock icon runs \(e.enabled ? "" : "not ")")
            check(PluginProfile.load(e.id) == PluginProfile(e), "\(what): the Dock tile reads \(e.id) as the app does")
            if !e.enabled { check(DockManager.adoptDock(e) == nil && UsageIconState.of(e) == .off, "\(what): \(e.id)'s icon being out of the Dock isn't its switch turned off") }
        }
        let want = Dictionary(uniqueKeysWithValues: list.map { (Installer.bundleID($0), Installer.appURL($0)) })
        let pinned = list.map { e -> [String: Any] in
            var t = DockManager.tile(Installer.appURL(e)), d = t["tile-data"] as! [String: Any]
            d["bundle-identifier"] = Installer.bundleID(e); t["tile-data"] = d; return t
        }
        let pins = DockManager.planPins(pinned, want: want, hidden: Set(list.filter { !$0.runs.dockIcon }.map(Installer.bundleID)), exists: { _ in true })
        check(pins.list.count == on.count, "\(what): the Dock keeps the enabled ones' pins")
        // a new order made among the ones that show leaves the disabled ones in their places
        if on.count >= 2 {
            var saved: [String] = []
            _ = model.move(on[1], to: 0, among: on) { saved = $0 }
            check(Set(saved) == Set(some) && saved.filter { on.contains($0) } == [on[1], on[0]] + on.dropFirst(2) && saved.filter { !on.contains($0) } == some.filter { !on.contains($0) },
                  "\(what): a card dropped first among the shown ones: every profile keeps a place (\(saved))")
        }
    }
    // the chosen profile is disabled under the launcher: the next enabled one is chosen; one before it: it stays chosen
    var list = some.enumerated().map { profile($1, 20 + $0) }
    try! Store.save(list)
    let model = LauncherModel()
    model.reload(); model.selected = 1
    list[1].enabled = false; try! Store.save(list); model.reload()
    check(model.filtered[model.selected].id == "cleo", "the chosen profile is disabled: the next one is chosen (\(model.filtered[model.selected].id))")
    list[0].enabled = false; try! Store.save(list); model.reload()
    check(model.filtered[model.selected].id == "cleo", "…one before it: it stays chosen")
    list[2].enabled = false; list[3].enabled = false; try! Store.save(list); model.reload()
    check(model.rows.isEmpty && model.allDisabled == "ann" && model.selected == 0, "…and with all of them off, none is")

    // the history: a disabled profile is in no chart, and what was read of its sessions is not let go
    list = some.enumerated().map { profile($1, 20 + $0, enabled: $0 != 2) }
    try! Store.save(list)
    let stats = StatsModel()
    stats.reload()
    check(pump { stats.loaded } && stats.accounts.map(\.id) == ["ann", "ben", "dan"], "the usage history is the enabled ones' (\(stats.accounts.map(\.id)))")

    // a switch: a disabled profile is no target, and asked for all the same its own page opens
    list[2].standby = [StandbyAccount(email: "other@example.com", seat: Seat(account: uuid(9), organization: uuid(109), email: "other@example.com"), id: "s1")]
    list[0].standby = [StandbyAccount(email: "more@example.com", seat: Seat(account: uuid(8), organization: uuid(108), email: "more@example.com"), id: "s2")]
    try! Store.save(list)
    let m = SettingsModel()
    m.showSwitch(AccountEntry.switchKey("cleo", "s1"))
    check(m.switchTarget == nil && m.selection == "cleo", "a switch of a disabled profile: its page, not the Switch page")
    m.showSwitch(AccountEntry.switchKey("ann", "s2"))
    check(m.switchTarget?.entry.id == "ann" && m.selection == SettingsModel.switchID, "…an enabled one's as ever")
    m.setUsageInDock("cleo", true)
    check(m.dockRestarting == nil, "…and nothing waits for its Dock icon")
    defaults.removePersistentDomain(forName: "cl-audit-profiles-\(getpid())")
}

// ============ 5. the profile's page: off and on, nothing moves ============
MainActor.assumeIsolated {
    _ = NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
    func read(_ o: NSObject, _ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
    /// Every control and text of a page as a screen reader finds them: what it is, and where.
    func elements(_ host: NSView) -> [(name: String, object: NSObject, frame: CGRect)] {
        var out: [(name: String, object: NSObject, frame: CGRect)] = []
        func walk(_ e: Any) {
            guard let o = e as? NSObject else { return }
            let role = read(o, "accessibilityRole") as? String ?? ""
            if ["AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton", "AXTextField", "AXRadioButton", "AXStaticText"].contains(role) {
                let words = ["accessibilityLabel", "accessibilityTitle"].compactMap { read(o, $0) as? String }.first { !$0.isEmpty }
                out.append((role + " " + (words ?? ""), o, (read(o, "accessibilityFrame") as? NSValue)?.rectValue ?? .null))
            }
            for c in (read(o, "accessibilityChildren") as? [Any]) ?? [] { walk(c) }
        }
        walk(host)
        return out
    }
    func settle(_ host: NSView) { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.9)); host.layoutSubtreeIfNeeded() }
    let e = profile("page", 40), other = profile("next", 41)
    signIn(e); signIn(other); record(e, week: 40); record(other, week: 10)
    try! Store.save([e, other])
    let model = SettingsModel()
    model.selection = e.id
    struct Page: View {
        @ObservedObject var model: SettingsModel
        let width: CGFloat
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                ProfileTiles(model: model)
                if let e = model.accounts.first(where: { $0.id == model.selection }) {
                    AccountSettings(entry: e, edit: { model.edit(e.id, $0) }, model: model, width: width)
                }
            }.frame(width: width, alignment: .topLeading).face(.std)
        }
    }
    for width in [CGFloat(340), 460, 760, 1200] {
        let host = NSHostingView(rootView: Page(model: model, width: width))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 5200)
        let w = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.contentView = host
        settle(host)
        let first = elements(host), size = host.fittingSize
        check(first.count > 20 && first.contains { $0.name == "AXCheckBox Enabled" }, "\(Int(width)) pt: the page is there, with its Enabled switch (\(first.count) elements)")
        func compare(_ what: String) {
            let now = elements(host)
            func places(_ l: [(name: String, object: NSObject, frame: CGRect)]) -> [String: [CGRect]] { Dictionary(grouping: l, by: \.name).mapValues { $0.map(\.frame) } }
            let a = places(first), b = places(now)
            var off: [String] = []
            // (the words of a state and the tile's second line change with it; cl_ui's switch is drawn a point deeper while it is off, from the
            // same top left corner)
            for (name, was) in a where !name.hasPrefix("AXStaticText") && !name.lowercased().contains("page") {
                guard let here = b[name], here.count == was.count else { off.append(name + " gone"); continue }
                for (x, y) in zip(was, here) where abs(x.minX - y.minX) > 0.5 || abs(x.maxY - y.maxY) > 0.5 || abs(x.width - y.width) > 0.5 || (abs(x.height - y.height) > 0.5 && name != "AXCheckBox Enabled") {
                    off.append("\(name) \(x) → \(y)")
                }
            }
            check(off.isEmpty, "\(Int(width)) pt, \(what): no control moves or changes its size (\(off.prefix(4)))")
            check(abs(host.fittingSize.height - size.height) <= 0.5 && abs(host.fittingSize.width - size.width) <= 0.5, "\(Int(width)) pt, \(what): nor does the page (\(size) → \(host.fittingSize))")
        }
        _ = elements(host).first { $0.name == "AXCheckBox Enabled" }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
        settle(host)
        check(model.accounts.first { $0.id == e.id }?.enabled == false && entry(e.id)?.enabled == false, "\(Int(width)) pt: a press on it disables the profile, and it is saved")
        compare("off")
        check(elements(host).contains { $0.name.lowercased().contains("page") && $0.name.contains("Disabled") }, "\(Int(width)) pt: its tile says Disabled, to a screen reader too")
        _ = elements(host).first { $0.name == "AXCheckBox Enabled" }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
        settle(host)
        check(entry(e.id) == e, "\(Int(width)) pt: a second press brings it back as it was")
        compare("on again")
        w.contentView = nil
    }
}

print("profiles: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
