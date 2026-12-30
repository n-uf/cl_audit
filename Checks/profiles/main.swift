// A profile turned off (Sources/ActiveProfiles.swift, Settings ▸ the profile ▸ Profile ▸ Enabled): what an older profiles file says, that off
// and on again loses nothing, that nothing of a disabled profile is ever taken for a removed one's, that nothing reads, shows, counts or
// alerts about it, that the shared readings other programs take stay as they are, and which profile stands in for it, over every mix of
// enabled and disabled ones. Last, the profile's own page: turned off and on, no control on it moves.
// First of all, the profiles file itself: decoded once for each written state of it, and never answered from what it no longer holds.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/profiles/home (Checks/run.sh sets and guards it). Fake data only:
// example.com addresses, made-up ids and tokens. The Keychain tool, Anthropic, the alerts, the Dock and the menu bar are stand-ins that
// count what is asked of them.
import AddressPrivacy
import AgentUsageDirect
import AppKit
import AppLifecycle
@testable import audit_ui
import ClaudeAuth
@testable import CLUI
import Foundation
import ProfileCore
import SwiftUI
@testable import UsageDockChecks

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
/// Makes folders of the throwaway home the owner's alone whatever the umask is, as a tool's folder has to be. Each is named below `home`.
func keepPrivate(_ folders: String..., line: Int = #line) {
    for folder in folders { check(chmod(home + "/" + folder, 0o700) == 0, "\(folder) is the owner's alone", line: line) }
}
func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
/// Every file below a folder with its bytes and when it was written.
func disk(_ top: String) -> [String: String] {
    var out: [String: String] = [:]
    for p in (try? fm.subpathsOfDirectory(atPath: top)) ?? [] {
        var st = stat()
        guard lstat(top + "/" + p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
        out[p] = "\(SwitchLedger.sha(fm.contents(atPath: top + "/" + p) ?? Data())) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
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

// The home and the data folder in it, the owner's alone from the start: the shared readings refuse a folder that others may write to
try! fm.createDirectory(at: Store.folder, withIntermediateDirectories: true)
do {
    var folder = home
    check(chmod(folder, 0o700) == 0, "the home is the owner's alone")
    for part in Store.folder.path.dropFirst(home.count).split(separator: "/") {
        folder += "/" + part
        check(chmod(folder, 0o700) == 0, "\(folder.dropFirst(home.count + 1)) is the owner's alone")
    }
}

// ============ 0. the profiles file is decoded once for each written state of it (Store.loadFile) ============
// (first, while nothing else of the suite reads the file: the counts are this part's own)
do {
    let url = Store.configURL, other = Store.folder.appendingPathComponent("other.json"), link = Store.folder.appendingPathComponent("link.json")
    let one = profile("one", 60), two = profile("two", 61)
    func written(_ list: [AccountEntry]) -> Data { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return try! e.encode(ConfigFile(accounts: list)) }
    func ids(_ file: URL = Store.configURL) -> [String]? { Store.loadFile(at: file)?.accounts.map(\.id) }
    /// How many times a file was decoded while `body` ran.
    func decodes(_ body: () -> Void) -> Int { let before = Store.decodeCount; body(); return Store.decodeCount - before }
    /// Every reader of the profiles file, several times over.
    func reads(_ want: [String], unread: [String] = [], _ what: String, line: Int = #line) {
        for _ in 0..<3 {
            check(Store.loadChecked()?.map(\.id) == want && Store.loadRaw()?.map(\.id) == want, "\(what): the profiles", line: line)
            check(Store.loadWhole()?.map(\.id) == (unread.isEmpty ? want : nil) && Store.unreadIDs() == unread, "\(what): the whole list, and what can't be read", line: line)
        }
    }
    /// The file as written in place (the same inode), with a time of its own so that no two writes share one.
    func rewrite(_ data: Data, later: TimeInterval) {
        let was = try! fm.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
        let handle = try! FileHandle(forWritingTo: url)
        try! handle.truncate(atOffset: 0); try! handle.write(contentsOf: data); try! handle.close()
        try! fm.setAttributes([.modificationDate: was.addingTimeInterval(later)], ofItemAtPath: url.path)
    }
    func inode(_ file: URL) -> Int { try! fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as! Int }

    try! Store.save([one, two])
    check(decodes { reads(["one", "two"], "saved") } == 1, "an unchanged profiles file is decoded once, whoever asks")
    check(decodes { reads(["one", "two"], "asked again") } == 0, "…and not at all after that")
    check(decodes { _ = Store.loadFile(fresh: true); _ = Store.loadFile(fresh: true) } == 2, "a fresh read decodes whatever is held")
    check(decodes { _ = try! Store.edit { $0 }; reads(["one", "two"], "an edit that changes nothing") } == 1, "a change reads the file afresh, and what it read is held")

    try! Store.save([two, one])
    check(decodes { reads(["two", "one"], "Store.save") } == 1, "after Store.save the file is decoded once more")
    _ = try! Store.edit { $0.filter { $0.id == "one" } }
    check(decodes { reads(["one"], "Store.edit") } == 1, "…and after Store.edit")

    // another file renamed over it: the same size and the same time of writing
    try! written([one]).write(to: url)
    reads(["one"], "written by another program")
    var alike = one; alike.id = "won"
    let temp = Store.folder.appendingPathComponent("accounts.json.new"), stamp = try! fm.attributesOfItem(atPath: url.path)[.modificationDate] as! Date
    try! written([alike]).write(to: temp)
    try! fm.setAttributes([.modificationDate: stamp], ofItemAtPath: temp.path)
    let before = inode(url)
    check(written([alike]).count == written([one]).count && rename(temp.path, url.path) == 0 && inode(url) != before, "a file of the same size and time is renamed over the profiles file")
    check(decodes { reads(["won"], "renamed over") } == 1, "…and is seen at once")

    // written in place: the same inode, first with as many bytes, then with more
    let held = inode(url)
    rewrite(written([one]), later: 1)
    check(inode(url) == held && decodes { reads(["one"], "written in place") } == 1, "a write in place of as many bytes is seen at once")
    rewrite(written([one, two]), later: 1)
    check(inode(url) == held && decodes { reads(["one", "two"], "written in place, longer") } == 1, "…and one of more")
    rewrite(Data(#"{"accounts":[{"id":"one"},{"id":"newer","desktop":5}]}"#.utf8), later: 1)
    check(decodes { reads(["one"], unread: ["newer"], "an entry that can't be read") } == 1, "what can't be read of a file is held with the rest of it")

    // corrupt, unreadable, gone: nothing held is ever given for them
    rewrite(Data("{ not".utf8), later: 1)
    check(decodes {
        for _ in 0..<2 {
            check(Store.loadChecked() == nil && Store.loadRaw() == nil && Store.loadWhole() == nil && Store.unreadIDs().isEmpty && !Store.isGone("one"),
                  "a corrupt profiles file reads as nothing, and removes no profile")
        }
    } == 0, "…with nothing of the file before it")
    rewrite(written([one, two]), later: 1)
    check(decodes { reads(["one", "two"], "mended") } == 1, "mended, it is read again")
    check(chmod(url.path, 0) == 0 && Store.loadChecked() == nil && Store.loadFile(fresh: true) == nil, "a file that may not be read gives nothing")
    check(chmod(url.path, 0o600) == 0 && decodes { reads(["one", "two"], "readable again") } == 1, "…until it may")
    try! fm.removeItem(at: url)
    check(decodes { check(Store.loadChecked() == nil && Store.loadRaw() == nil && Store.loadWhole() == nil && Store.unreadIDs().isEmpty && Store.isGone("one"), "a removed file: nothing, and every profile is gone") } == 0,
          "…with nothing decoded")
    check(mkfifo(url.path, 0o600) == 0 && Store.loadChecked() == nil && Store.loadFile(fresh: true) == nil, "a FIFO in its place gives nothing, at once")
    try! fm.removeItem(at: url)
    try! written([one, two]).write(to: url)
    check(decodes { reads(["one", "two"], "put back") } == 1, "put back, it is read again")

    // two files: neither is ever given for the other
    try! written([two]).write(to: other)
    check(decodes { for _ in 0..<2 { check(ids() == ["one", "two"] && ids(other) == ["two"], "each file gives its own profiles") } } == 3,
          "one file's answer is never given for the other's")
    check(ids() == ["one", "two"] && decodes { check(ids(link) == nil && ids() == ["one", "two"], "a missing file is nothing") } == 0, "…and takes nothing from what is held of another")

    // a link: what it leads to is read, and another target is another file
    try! fm.createSymbolicLink(at: link, withDestinationURL: url)
    check(decodes { check(ids(link) == ["one", "two"] && ids(link) == ["one", "two"], "a link is followed") } == 1, "…and held")
    try! fm.removeItem(at: link)
    try! fm.createSymbolicLink(at: link, withDestinationURL: other)
    check(ids(link) == ["two"], "a link pointed at another file gives that file's")
    for file in [url, other, link] { try! fm.removeItem(at: file) }
}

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

// on again with its Dock icon app to be made (a stand-in installs it): installing saves the list first, and the page says so all the same
do {
    let own = SettingsModel.install
    var installed: [[AccountEntry]] = []
    SettingsModel.install = { installed.append($0); return [] }
    SettingsModel.applyInstalls = true
    let e = profile("made-up-dock", 30, enabled: false)
    try! Store.save([e])
    let m = SettingsModel()
    m.selection = e.id
    m.setEnabled(e.id, true)
    check(entry(e.id)?.enabled == true && m.accounts == m.saved, "enabled, its Dock icon app missing: saved at once")
    check(!m.autosaving && m.savedNote == "profile enabled", "…nothing is left waiting to be saved, and the display says it is (\(m.autosaving), \(m.savedNote ?? "no note"))")
    pump(1)
    check(installed.map { $0.map(\.id) } == [[e.id]] && installed.first?.first?.enabled == true, "…and its app is installed once (\(installed.count))")
    check(!m.autosaving && m.message.isEmpty && m.savedNote == "profile enabled", "…with no second save a moment later (\(m.message))")
    // (once more a little later, where the agent took the old one away meanwhile: waited for, so that it comes while the stand-in is there)
    check(pump(8) { installed.count == 2 } && m.savedNote == nil && !m.autosaving, "…looked at once more, which says nothing new (\(installed.count), \(m.savedNote ?? "no note"))")
    pump(0.2)
    SettingsModel.applyInstalls = false; SettingsModel.install = own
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

// what was asked while it was on and is answered once it is off: told to no other program, whether its reader is still there or let go
do {
    enum Then: CaseIterable { case stays, rests, letGo }
    let e = profile("late", 14), readings = Store.folder.appendingPathComponent("readings").path
    let suite = "cl-audit-profiles-late-\(getpid())", ownClaude = UsageReader.claudeUsageSeam
    signIn(e); try! Store.save([e])
    UsageReader.testPoster = { _, _, _, _, _ in 0 }
    var profileDone: ((Data?, Bool) -> Void)?, usageDone: ((Data?, URLResponse?, Error?) -> Void)?, claudeDone: ((Usage?, Bool) -> Void)?
    UsageReader.profileSeam = { _, done in profileDone = done }
    UsageReader.usageSeam = { _, done in usageDone = done }
    UsageReader.claudeUsageSeam = { _, _, done in claudeDone = done }
    let whose = try! JSONSerialization.data(withJSONObject: ["account": ["uuid": e.seat!.account, "email": e.seat!.email!], "organization": ["uuid": e.seat!.organization!, "name": "Workshop"]])
    var made = 0
    /// A reader with its sign-in read, whose account and usage are being asked for.
    func asking() -> (reader: UsageReader?, key: String) {
        made += 1
        profileDone = nil; usageDone = nil; claudeDone = nil
        // (nothing of the one before: its record can say there is no plan, and then no usage is asked for)
        Store.removeStatus(e.id); try? fm.removeItem(atPath: readings)
        SharedReadings.live = SharedReadings(owner: Store.folder, peers: [], home: home, prefix: "test.\(getpid()).n-uf")
        let token = "made-up-late-token-\(made)", key = Account.sha8(token)
        let r = UsageReader(e, defaults: UserDefaults(suiteName: suite)!, startIn: 3600)
        r.keepForChecks(token: token)
        r.sendForChecks(.readNow, fresh: true)
        r.sendForChecks(.signInRead(.token(key: key, expiresAt: nil, plan: nil), generation: r.generation, now: Date()))
        check(pump { profileDone != nil && usageDone != nil }, "its account and its usage are asked for")
        return (r, key)
    }
    func end(_ r: inout UsageReader?, _ then: Then) {
        if then != .stays { r?.rest(); check(r?.wordsForChecks.kept == false, "disabled: what was noted of its sign-in goes with it") }
        weak var gone = r
        if then == .letGo { r = nil; check(gone == nil, "…and nothing else holds a reader the agent let go") }
    }
    for then in Then.allCases {
        // whose the sign-in is
        do {
            var (r, key) = asking()
            end(&r, then)
            profileDone?(whose, true)
            pump(0.4)
            let numbers = Usage(fiveHour: 5, fiveHourResets: Date().addingTimeInterval(3600), weekly: 20, weeklyResets: Date().addingTimeInterval(86400), fetchedAt: Date(), source: UsageReader.endpointSource)
            let shared = SharedReadings.live!, known = Uninstall.waited { await shared.publishNow(numbers, seat: e.seat!, key: key, creditsRead: false) }
            check(known == (then == .stays), "Anthropic's word on whose the sign-in is, come late (\(then)): \(known ? "taken" : "not taken")")
            r?.stop()
        }
        // Claude Code asked in its place, with nothing to give
        for noLimits in [true, false] {
            var r = asking().reader
            profileDone?(whose, true); pump(0.3)
            usageDone?(nil, HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 500, httpVersion: nil, headerFields: nil), nil)
            check(pump { claudeDone != nil }, "its usage read failed: Claude Code is asked")
            pump(0.5)
            let before = disk(readings)
            end(&r, then)
            claudeDone?(nil, noLimits)
            pump(0.7)
            check((disk(readings) != before) == (then == .stays), "Claude Code's \(noLimits ? "“no limits”" : "no answer"), come late (\(then)): the shared readings are \(then == .stays ? "told" : "as they were")")
            r?.stop()
        }
    }
    UsageReader.claudeUsageSeam = ownClaude; UsageReader.profileSeam = { _, done in done(nil, false) }; UsageReader.usageSeam = { _, done in done(nil, nil, nil) }
    UsageReader.testPoster = nil; SharedReadings.live = nil
    Store.removeStatus(e.id); try? fm.removeItem(atPath: readings)
    UserDefaults.standard.removePersistentDomain(forName: suite)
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
        // the widget reads its summaries by itself
        // (handed the throwaway folder: by itself it looks in the real home, as its own is its sandbox's)
        let summaries = PublicSummaries.folder(in: Store.folder)
        check(AgentFiles.load(from: summaries).map(\.id) == on.map(PublicSummariesWriter.surfaceKey) && AgentFiles.allDisabled(in: summaries) == none, "\(what): the widget")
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
            check(PluginProfile.load(e.id) == e.pluginProfile, "\(what): the Dock tile reads \(e.id) as the app does")
            var follow = DockFollow()
            let other = [DockManager.tile(URL(fileURLWithPath: "/Applications/Other.app"))]
            let followed = (1...3).flatMap { _ in follow.look([e], settled: [e.id], pins: other) }
            if !e.enabled { check(followed.isEmpty && UsageIconState.of(e) == .off, "\(what): \(e.id)'s icon being out of the Dock isn't its switch turned off") }
        }
        // Diagnostics: a disabled profile has no Dock icon app and wants none, though its own switch is on; an enabled one without is said
        func dockLooks(_ apps: [String]) -> [Doctor.Finding] {
            var mac = Diagnostics.Mac()
            mac.readers = []
            mac.iconApps = { apps.map { (URL(fileURLWithPath: "/Applications/cl_audit \($0).app"), $0) } }
            let looks = Diagnostics(mac).checks.filter { ["Icon apps", "Drawn by the Dock"].contains($0.name) }
            return Uninstall.waited { await Doctor.examine(app: "cl_audit", version: "?", looks) }.sections.flatMap(\.findings)
        }
        let fine = dockLooks(on), bare = dockLooks([])
        check(fine.map(\.status) == (none ? [.note, .note] : [.ok, .ok]) && (none || fine.last?.detail == "0 of \(on.count) now"),
              "\(what): Diagnostics warns of no disabled profile's Dock icon (\(fine.map(\.detail)))")
        check(bare.first?.status == (none ? .note : .warning) && list.allSatisfy { bare.first?.detail.contains("“\($0.name)” has none") == $0.enabled }, "\(what): …only of an enabled one's that is missing (\(bare.first?.detail ?? "nothing"))")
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

// the only profile left on is one whose card is hidden: its key is there to show it
do {
    var list = [profile("ann", 20), profile("ben", 21)]
    try! Store.save(list)
    let model = LauncherModel()
    model.hidden = []; model.reload()
    let screen = MainScreenView(model: model, actions: LauncherActions(open: { _ in }, terminal: { _ in }, logIn: { _ in }, mainScreen: {}, settings: {})).live
    let chips = AccountChips(model: model, moveProfile: { _ in })
    func keys() -> Bool { TopStripValue(model, AgentStarter.shared).keys }
    model.toggle("ben")
    check(keys() && !screen.value.noneShown, "two profiles, one hidden: a key each")
    list[0].enabled = false; try! Store.save(list); model.reload()
    check(model.rows.map(\.id) == ["ben"] && screen.value.noneShown && keys() && chips.live.value.map(\.id) == ["ben"] && chips.live.value.first?.on == false,
          "the one that showed is disabled: “No profile selected”, with the hidden one's key above it")
    chips.toggle("ben")
    check(!screen.value.noneShown && model.shownRows.map(\.id) == ["ben"] && !keys(), "…a press on it shows the card, and one shown profile needs no key")
    list[1].enabled = false; try! Store.save(list); model.reload()
    check(!keys() && !screen.value.noneShown && screen.value.allDisabled != nil, "…and with both off there is none, nor anything to pick")
    model.hidden = []
}

// Billing: a disabled profile's plan is paid all the same, so the month's total is that of the rows listed; Capacity leaves it out
MainActor.assumeIsolated {
    let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    func day(_ m: Int, _ d: Int) -> Date { utc.date(from: DateComponents(year: 2026, month: m, day: d, hour: 9))! }
    let now = day(12, 11), suite = "cl-audit-profiles-billing-\(getpid())", defaults = UserDefaults(suiteName: suite)!
    CapacityPrefsStore.save(CapacityPrefs(), to: defaults)
    let plans: [(name: String, plan: String, tier: String, price: Double)] = [("Ann", "Ultra", "default_claude_max_20x", 200), ("Ben", "Max", "default_claude_max_5x", 100)]
    for mask in 0..<4 {
        let ins = plans.enumerated().map { i, p -> Capacity.ProfileInput in
            var s = StatusRecord(state: "ok")
            s.weekly = 40; s.weeklyResets = now.addingTimeInterval(2 * 86400); s.updatedAt = now.addingTimeInterval(-120); s.numbersAccount = uuid(50 + i)
            return Capacity.ProfileInput(id: p.name.lowercased(), name: p.name, seat: Seat(account: uuid(50 + i)),
                                         plan: Capacity.PlanFacts(name: p.plan, organizationType: "claude_max", organizationTier: p.tier, billingType: "stripe_subscription", startedAt: day(5, 20)),
                                         status: s, enabled: mask & (1 << i) != 0)
        }
        let what = "Billing, on: \(ins.filter(\.enabled).map(\.name).joined(separator: " "))", paid = plans.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element.price).reduce(0, +)
        let bill = CapacityBilling(defaults: defaults, calendar: utc, clock: { now }, gather: { ins })
        bill.refresh(force: true)
        let rows = bill.source.accounts
        check(rows.map(\.name) == ["Ann", "Ben"] && rows.map(\.price) == [200, 100] && rows.allSatisfy(\.paysThisMonth), "\(what): both plans are listed")
        check(bill.source.total?.plans == 300 && bill.source.total?.plans == rows.compactMap(\.price).reduce(0, +), "\(what): the month's total is that of the rows (\(bill.source.total.map { "\($0.plans)" } ?? "none"))")
        // the Capacity places: worked out from the enabled ones alone
        let cap = Capacity.model(ins.filter(\.enabled), now: now, calendar: utc), counted = Capacity.model(ins, now: now, calendar: utc)
        check(counted.spend.plans == paid && counted.totals == cap.totals && counted.totals.counted == ins.filter(\.enabled).count, "\(what): Capacity adds up the enabled ones ($\(Int(counted.spend.plans)), \(counted.totals.counted) counted)")
        check(bill.card.value == CapacityCardBuilder.value(counted, prefs: CapacityPrefs(), calendar: utc) && bill.launcher.value == CapacityLauncherBuilder.value(counted, card: bill.card.value, calendar: utc),
              "\(what): the card and the launcher say those")
        let said = bill.card.value.needs.map(\.text).joined()
        check(paid > 0 ? said.contains("$\(Int(paid)) plans") : !said.contains("$"), "\(what): the card's month is theirs (\(said))")
        check((CapacityWidgetBuilder.frame(counted, prefs: CapacityPrefs(), blur: false, calendar: utc, locale: Locale(identifier: "en_GB")).spend?.plans ?? 0) == paid, "\(what): the widget's too")
    }
    defaults.removePersistentDomain(forName: suite)
}

// the Dock's order: a disabled profile's app, not taken away yet, isn't missed among the pins, and is out of place where it still stands
do {
    let ann = profile("ann", 20), cleo = profile("cleo", 22)
    var ben = profile("ben", 21)
    func inOrder(_ pinned: [AccountEntry]) -> Bool {
        DockManager.iconsInOrder(pinned.map { DockManager.tile(Installer.appURL($0)) } + [DockManager.tile(DockManager.settingsURL)], accounts: [ann, ben, cleo], exists: { _ in true })
    }
    check(inOrder([ann, ben, cleo]) && !inOrder([ann, cleo]) && !inOrder([ben, ann, cleo]), "all on: every icon, in the profiles' order")
    ben.enabled = false
    check(inOrder([ann, cleo]) && !inOrder([ann, ben, cleo]) && !inOrder([cleo, ann]), "one disabled, its app still on the disk: the others side by side are in order")
    ben.enabled = true; ben.iconHidden = true
    check(inOrder([ann, cleo]), "…as with its Usage in the Dock off")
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
    let other = profile("next", 41)
    // (one with everything running, and a usage-only one, whose tile says so)
    var lone = profile("lone", 42)
    lone.iconHidden = true; lone.claudeWindow = false
    signIn(other); record(other, week: 10)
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
    for (e, width) in [profile("page", 40), lone].flatMap({ e in [CGFloat(340), 460, 760, 1200].map { (e, $0) } }) {
        signIn(e); record(e, week: 40)
        try! Store.save([e, other])
        let model = SettingsModel()
        model.selection = e.id
        var resting = e; resting.enabled = false
        check(AccountTile.subtitle(resting, shown: true) == AccountTile.subtitle(e, shown: true) && AccountTile.subtitle(e, shown: true).contains("usage only") == (e == lone),
              "\(e.name): its tile's second line is the same off as on (\(AccountTile.subtitle(resting, shown: true)))")
        let host = NSHostingView(rootView: Page(model: model, width: width))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 5200)
        let w = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.contentView = host
        settle(host)
        let first = elements(host), size = host.fittingSize
        check(first.count > 20 && first.contains { $0.name == "AXCheckBox Enabled" }, "\(e.name), \(Int(width)) pt: the page is there, with its Enabled switch (\(first.count) elements)")
        /// The next profile's tile, whatever it is to a screen reader.
        func nextTile() -> [CGRect] { elements(host).filter { $0.name.contains("Next") }.map(\.frame) }
        let tileWas = nextTile()
        check(!tileWas.isEmpty, "\(e.name), \(Int(width)) pt: the next profile's tile is found")
        func compare(_ what: String) {
            let now = elements(host)
            func places(_ l: [(name: String, object: NSObject, frame: CGRect)]) -> [String: [CGRect]] { Dictionary(grouping: l, by: \.name).mapValues { $0.map(\.frame) } }
            let a = places(first), b = places(now)
            var off: [String] = []
            // (the words of a state and the tile's second line change with it; cl_ui's switch is drawn a point deeper while it is off, from the
            // same top left corner)
            for (name, was) in a where !name.hasPrefix("AXStaticText") && !name.lowercased().contains(e.id) {
                guard let here = b[name], here.count == was.count else { off.append(name + " gone"); continue }
                for (x, y) in zip(was, here) where abs(x.minX - y.minX) > 0.5 || abs(x.maxY - y.maxY) > 0.5 || abs(x.width - y.width) > 0.5 || (abs(x.height - y.height) > 0.5 && name != "AXCheckBox Enabled") {
                    off.append("\(name) \(x) → \(y)")
                }
            }
            check(off.isEmpty, "\(e.name), \(Int(width)) pt, \(what): no control moves or changes its size (\(off.prefix(4)))")
            check(abs(host.fittingSize.height - size.height) <= 0.5 && abs(host.fittingSize.width - size.width) <= 0.5, "\(e.name), \(Int(width)) pt, \(what): nor does the page (\(size) → \(host.fittingSize))")
            let tile = nextTile()
            check(tile.count == tileWas.count && zip(tileWas, tile).allSatisfy { abs($0.minX - $1.minX) <= 0.5 && abs($0.maxY - $1.maxY) <= 0.5 && abs($0.width - $1.width) <= 0.5 && abs($0.height - $1.height) <= 0.5 },
                  "\(e.name), \(Int(width)) pt, \(what): nor the next profile's tile (\(tileWas) → \(tile))")
        }
        _ = elements(host).first { $0.name == "AXCheckBox Enabled" }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
        settle(host)
        check(model.accounts.first { $0.id == e.id }?.enabled == false && entry(e.id)?.enabled == false, "\(Int(width)) pt: a press on it disables the profile, and it is saved")
        compare("off")
        check(elements(host).contains { $0.name.lowercased().contains(e.id) && $0.name.contains("Disabled") }, "\(e.name), \(Int(width)) pt: its tile says Disabled, to a screen reader too")
        _ = elements(host).first { $0.name == "AXCheckBox Enabled" }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
        settle(host)
        check(entry(e.id) == e, "\(Int(width)) pt: a second press brings it back as it was")
        compare("on again")
        w.contentView = nil
    }
}

// ============ 6. the profile's badge: what the file keeps of it, and what it shows ============
MainActor.assumeIsolated {
    let sorted = JSONEncoder(); sorted.outputFormatting = .sortedKeys
    func written(_ e: AccountEntry) -> Data { try! sorted.encode(e) }
    func keys(_ e: AccountEntry) -> [String] { ((try! JSONSerialization.jsonObject(with: written(e))) as! [String: Any]).keys.sorted() }

    // the file: nothing of a badge while none is picked
    var e = profile("main", 50)
    let plain = written(e)
    check(BadgeSymbolAllowlist.symbols == IdentityBadgeSymbols.all, "what the file keeps and what the picker offers are one list")
    check(e.badgeSymbol == nil && !keys(e).contains("badgeSymbol"), "no symbol picked: the record has no badgeSymbol (\(keys(e)))")
    check(written(try! JSONDecoder().decode(AccountEntry.self, from: plain)) == plain, "…and a record from before is written back byte for byte")
    e.badgeSymbol = "house"; e.badgeSymbol = nil
    check(written(e) == plain, "…as is one whose symbol was picked and put back to Auto")
    for s in IdentityBadgeSymbols.all {
        e.badgeSymbol = s
        let back = try! JSONDecoder().decode(AccountEntry.self, from: written(e))
        check(back.badgeSymbol == s && back == e && keys(e).contains("badgeSymbol"), "\(s): kept, and read back")
    }
    e.badgeSymbol = "flask"
    check(e.badgeSymbol == nil && written(e) == plain, "a symbol that isn't one of the curated ones is not kept")
    for odd in [#""flask""#, "5", "null", #"["house"]"#] {
        var object = String(decoding: plain, as: UTF8.self); object.removeLast()
        let file = try? JSONDecoder().decode(ConfigFile.self, from: Data("{\"accounts\":[\(object),\"badgeSymbol\":\(odd)}]}".utf8))
        check(file?.accounts.map(\.id) == ["main"] && file?.unread.isEmpty == true && file?.accounts.first?.badgeSymbol == nil,
              "badgeSymbol \(odd) in the file: the profile is read, with Auto")
    }

    // a move to another Mac carries the symbol and the choice for all
    e.badgeSymbol = "cpu"
    let moved = SessionsMove.make([e], parts: [:], all: [e], move: true)
    check(SessionsMove.read(moved)?.profiles.first?.entry.badgeSymbol == "cpu", "a move carries the profile's symbol")
    let hostile = String(decoding: moved, as: UTF8.self).replacingOccurrences(of: #""cpu""#, with: #""flask""#)
    let read = SessionsMove.read(Data(hostile.utf8))?.profiles.first
    check(read?.entry.badgeSymbol == nil && read?.notes.contains { $0.contains("can't be read") } == true, "…and says so of one it doesn't know")
    let carried = SessionsMove.known.first { $0.key == DashboardPrefs.profileBadgeStyleKey }
    check(carried?.def == "monogram" && carried.map { k in IdentityBadgeStyle.allCases.allSatisfy { SessionsMove.normalized(k, $0.rawValue) == $0.rawValue } } == true,
          "…and Profile icons travels with the General settings")

    // the choice for all, as it is stored
    let suite = "cl-audit-profiles-badge-\(getpid())", defaults = UserDefaults(suiteName: suite)!
    check(DashboardPrefs.storedProfileBadgeStyle(defaults) == .monogram, "Profile icons with nothing stored: Monogram")
    for style in IdentityBadgeStyle.allCases {
        defaults.set(style.rawValue, forKey: DashboardPrefs.profileBadgeStyleKey)
        check(DashboardPrefs.storedProfileBadgeStyle(defaults) == style, "…\(style.rawValue) stored: \(style.rawValue)")
    }
    defaults.set("holograph", forKey: DashboardPrefs.profileBadgeStyleKey)
    check(DashboardPrefs.storedProfileBadgeStyle(defaults) == .monogram, "…one this version doesn't know: Monogram")
    defaults.removePersistentDomain(forName: suite)

    // what shows: every style, with a symbol picked and without
    e.badgeSymbol = nil; e.color = .blue; e.accent = nil
    for style in [IdentityBadgeStyle.monogram, .ring] {
        let b = e.identityBadge(style: style)
        check(b.style == style && b.symbol == nil && b.tint == .hex(0x3b82f6) && b.name == "Main" && b.size == .large && b.providerPip == nil && b.enabled,
              "\(style.rawValue), Auto: that style, in the profile's colour, with no provider marker (\(b))")
    }
    check(e.identityBadge(style: .emblem).style == .emblem && e.identityBadge(style: .emblem).symbol == ProfileBadge.automaticSymbol(id: "main"), "Symbol, Auto: the profile's automatic symbol")
    check(e.identityBadge(style: .usageTile).style == .usageTile && e.identityBadge(style: .usageTile).symbol == nil, "Dock tile: the Dock icon's picture")
    e.badgeSymbol = "house"
    for style in [IdentityBadgeStyle.monogram, .ring, .emblem] {
        let b = e.identityBadge(style: style)
        check(b.style == .emblem && b.symbol == "house", "a symbol picked for the profile shows with \(style.rawValue) for all")
    }
    check(e.identityBadge(style: .usageTile).style == .usageTile && e.identityBadge(style: .usageTile).symbol == nil, "…but Dock tile for all wins")

    // the automatic symbol is the same on every run, one of the sixteen, and ids differ
    check(["main", "work", "lab"].map { ProfileBadge.automaticSymbol(id: $0) } == ["star", "globe", "leaf"], "the automatic symbol of an id never changes")
    let ids = (1...40).map { "p\($0)" }, symbols = ids.map { ProfileBadge.automaticSymbol(id: $0) }
    check(symbols.allSatisfy(IdentityBadgeSymbols.contains) && Set(symbols).count > 8, "…is a curated one, and differs between profiles (\(Set(symbols).count) of 40 ids)")

    // the colour, the letters, a disabled profile, the provider marker
    check(TileColor.accents.allSatisfy { ProfileBadge.tint($0) == TokenColor($0.color(fiveHour: nil, stale: false)) }, "every accent is its own tint")
    check(ProfileBadge.tint(.usage) == ProfileBadge.tint(.orange) && ProfileBadge.tint(nil) == ProfileBadge.neutral, "by usage takes orange; no colour of its own, a neutral grey")
    var none = e; none.color = .graphite
    check(none.ownColor == nil && none.identityBadge(style: .monogram).tint == ProfileBadge.neutral, "…never an orange that isn't the profile's")
    var short = e; short.badgeSymbol = nil; short.label = "W2"
    check(short.identityBadge(style: .monogram).letters == "W2" && e.identityBadge(style: .monogram).letters == "MA", "an icon label of up to three letters is the badge's, else the name's")
    var off = e; off.enabled = false
    check(!off.identityBadge(style: .ring).enabled, "a disabled profile's badge is muted")
    let pip = IdentityProviderPip(label: "First", tint: .black)
    func marked(_ providers: Int) -> IdentityProviderPip? {
        ProfileBadge.spec(id: "a", name: "A", label: "A", ownColor: nil, badgeSymbol: nil, globalStyle: .monogram, providerPip: pip, providers: providers).providerPip
    }
    check(marked(1) == nil && marked(2) == pip, "the provider is marked only where there are two or more")

    // the card's and the launcher row's, and a pick on the profile's page saved
    let row = AccountRow(entry: e, show: ProfileShow.load(e))
    check(PaletteValue.Row(row, icons: .ring).identityBadge == e.identityBadge(style: .ring), "the launcher's row has the profile's badge")
    check(CardFacts(row: row).value(DashboardPrefs.shared).identityBadge == e.identityBadge(style: DashboardPrefs.shared.profileBadgeStyle),
          "…and so has its Dashboard card")
    try! Store.save([e])
    let model = SettingsModel()
    let page = SavedProfile(entry: e, edit: { model.edit("main", $0) }, model: model)
    check(page.value.badgeSymbol == "house" && page.value.badgePreview?.symbol == "house", "the profile's page shows what is picked")
    page.actions.pickBadgeSymbol("leaf")
    check(pump { entry("main")?.badgeSymbol == "leaf" }, "a pick on the page is saved")
    page.actions.pickBadgeSymbol(nil)
    check(pump { entry("main").map { $0.badgeSymbol == nil } == true } && !String(decoding: fm.contents(atPath: Store.configURL.path)!, as: UTF8.self).contains("badgeSymbol"),
          "…and Auto takes it out of the file")
}

// ============ 7. the Codex and Antigravity profiles in Settings: tools.json alone, and no program started while they are set up ============
MainActor.assumeIsolated {
    let store = ToolProfilesStore(baseFolder: Store.folder)
    try? fm.removeItem(at: store.toolsURL)
    let ann = profile("ann", 70), ben = profile("ben", 71)
    signIn(ann); signIn(ben)
    try! Store.save([ann, ben])
    // Codex's folder, with a sign-in file that can't be opened; an agy that leaves a mark when it is ever run
    put(home + "/.codex/sessions/rollout.jsonl", "")
    put(home + "/.codex/auth.json", "sign-in")
    check(chmod(home + "/.codex/auth.json", 0) == 0, "Codex's sign-in file can't be opened by anyone")
    let agyRan = home + "/agy-ran"
    put(home + "/.local/bin/agy", "#!/bin/sh\n: > \"\(agyRan)\"\n")
    check(chmod(home + "/.local/bin/agy", 0o700) == 0 && chmod(home, 0o700) == 0, "an agy of its own")
    put(home + "/codex-two/sessions/rollout.jsonl", "")
    _ = symlink(home + "/.codex", home + "/codex-link")
    keepPrivate(".codex", ".codex/sessions", ".local", ".local/bin", "codex-two", "codex-two/sessions")

    var reads: [String] = []
    final class Asked { var alerts = 0 }
    let asked = Asked()
    let model = SettingsModel()
    check(model.tools.isEmpty && model.toolStore == nil, "offscreen: no tool store is read or written")
    check(model.askRead == nil, "…and no agent is asked")
    model.useTools(store, home: home, read: { reads.append($0) }, alerts: { asked.alerts += 1 })
    /// What the agent writes when it has read `id`.
    func answer(_ id: String, _ provider: ProviderKind) {
        try! store.saveStatus(ToolStatusRecord(profileID: id, provider: provider, state: "ok", updatedAt: Date(),
                                               extraFields: [ToolAttemptTimestamp.fieldName: .string(ToolAttemptTimestamp.encode(Date().addingTimeInterval(-60)))]))
        model.reloadTools()
    }
    func accountsFile() -> String { disk(Store.folder.path)["accounts.json"] ?? "gone" }
    let untouched = accountsFile()
    func saved() -> [ToolProfileEntry] { (try? store.load().profiles) ?? [] }

    // ＋ Add profile ▸ Codex
    model.startNew()
    check(model.newProvider == .claude && model.draft != nil, "＋ opens on Claude")
    model.pickNewProvider(.codex)
    check(model.toolDraft(.codex).folder == home + "/.codex" && model.toolDraft(.codex).name == "Codex" && model.newToolValue(.codex).ready,
          "Codex: its usual folder filled in, ready to add")
    model.addNewTool(.codex)
    guard let codex = model.tools.first(where: { $0.provider == .codex }) else { check(false, "the Codex profile was added"); return }
    check(saved().map(\.id) == model.tools.map(\.id) && model.selection == ToolKeys.key(codex.id) && model.draft == nil,
          "added, saved in tools.json, its page open and the untouched Claude setup gone")
    check(codex.notify && codex.iconHidden && !codex.menuBar && accountsFile() == untouched, "alerts on, no icons, accounts.json as it was")
    check(pump { reads == [codex.id] }, "the agent is asked to read Codex once it is added (\(reads))")
    check(asked.alerts == 1, "added with alerts on: macOS is asked to allow them (\(asked.alerts))")
    check(model.readingTools == [codex.id] && (try? store.loadStatus(for: codex.id)) == nil, "Reading… and nothing read or written here")
    answer(codex.id, .codex)
    check(model.readingTools.isEmpty, "the agent's record ends Reading…")
    model.editTool(codex.id) { $0.notify = false }
    check(asked.alerts == 1, "alerts off asks for nothing")
    model.editTool(codex.id) { $0.notify = true }
    check(asked.alerts == 2, "alerts on again asks (\(asked.alerts))")
    model.editTool(codex.id) { $0.name = "Codex" }
    check(asked.alerts == 2, "another change doesn't")
    model.readPatience = 0.2
    model.refreshTool(codex.id)
    check(model.readingTools == [codex.id] && pump { model.readingTools.isEmpty }, "without an answer Reading… ends by itself")
    model.readPatience = 45

    // the same folder under other spellings
    model.startNew(); model.pickNewProvider(.codex)
    check(model.toolDraft(.codex).folder == nil, "a taken folder isn't filled in")
    for spelled in [home + "/codex-link", home + "/.codex/", home + "/.local/../.codex"] {
        model.pickToolFolder(.codex, spelled)
        check(model.toolDraft(.codex).folder == nil && model.toolDraft(.codex).problem == "That folder is already the profile “Codex”.",
              "refused on add: \(spelled.dropFirst(home.count)) (\(model.toolDraft(.codex).problem ?? "taken"))")
    }
    model.pickToolFolder(.codex, home + "/codex-two")
    reads = []
    model.addNewTool(.codex)
    guard let second = model.tools.first(where: { $0.id != codex.id }) else { check(false, "the second Codex profile was added"); return }
    check(pump { reads == [second.id] }, "…and it is read once added too")
    check(second.name == "Codex 2" && second.folder == home + "/codex-two", "another folder is another profile")
    model.setToolFolder(second.id, home + "/codex-link")
    check(model.toolProblems[second.id] == "That folder is already the profile “Codex”." && saved().first { $0.id == second.id }?.folder == home + "/codex-two",
          "refused on a folder change too, and nothing changed")

    // ＋ Add profile ▸ Antigravity: consent off, and nothing run
    reads = []
    model.startNew(); model.pickNewProvider(.antigravity)
    let value = model.newToolValue(.antigravity)
    check(value.program?.hasSuffix(".local/bin/agy") == true && !value.consent && value.ready, "Antigravity: agy found by looking, not allowed yet, ready to add")
    model.pickToolDraftProgram(.antigravity, home + "/.local/bin/agy")
    check(model.toolDraft(.antigravity).agyPath == home + "/.local/bin/agy" && model.newToolValue(.antigravity).programPicked, "a picked agy is kept")
    model.pickToolDraftProgram(.antigravity, nil)
    model.addNewTool(.antigravity)
    guard let agy = model.tools.first(where: { $0.provider == .antigravity }) else { check(false, "the Antigravity profile was added"); return }
    check(!agy.probeConsent && agy.agyPath == nil && agy.folder == home, "added without consent")
    pump(0.3) { false }
    check(reads.isEmpty && !fm.fileExists(atPath: agyRan), "adding it reads nothing and runs no agy")

    // its page: its own cards, none of Claude's
    let page = SavedTool(id: agy.id, model: model)
    let claudeOnly = Set(ClaudeOnlyFeature.allCases.map(\.rawValue))
    check(page.value.cardTitles == ["Profile", "Antigravity", "Alerts", "Compact display", "Menu bar"], "Antigravity's cards (\(page.value.cardTitles))")
    check(SavedTool(id: codex.id, model: model).value.cardTitles == ["Profile", "Codex", "Alerts", "Surfaces", "Menu bar"], "Codex's cards")
    check(claudeOnly.isDisjoint(with: page.value.cardTitles) && claudeOnly.isDisjoint(with: SavedTool(id: codex.id, model: model).value.cardTitles),
          "no Claude card on either")
    check(page.value.alerts?.pollChoices.first == 5 && page.value.alerts?.resting == true && page.value.source?.canRefresh == false,
          "no interval under 5 minutes; alerts at rest and no Refresh until it is allowed")
    check(SavedTool(id: codex.id, model: model).value.alerts?.pollChoices.first == 1, "Codex may be read every minute")
    let act = page.actions
    act.setPollMinutes(1)
    check(saved().first { $0.id == agy.id }?.pollMinutes == 5, "asked for 1 minute: 5")
    act.setPollMinutes(90)
    check(saved().first { $0.id == agy.id }?.pollMinutes == 60, "asked for 90: 60")
    act.setGroup("group:gemini", false)
    act.setGroup("group:claude-gpt", false)
    check(saved().first { $0.id == agy.id }?.hiddenGroups == ["group:gemini"], "the last shown group can't be hidden")
    act.setGroup("group:gemini", true)
    act.setCompact("group:claude-gpt")
    check(saved().first { $0.id == agy.id }?.compactProjection == .pinnedGroup("group:claude-gpt"), "one group for the compact places")
    act.setCompact("")
    check(saved().first { $0.id == agy.id }?.compactProjection == .worstAcrossVisibleGroups, "…or the fullest again")
    act.setNotifyPercent(75); act.setNotifyBack(false); act.setDockIcon(true); act.setMenuBar(true)
    let kept = saved().first { $0.id == agy.id }
    check(kept?.notifyPercent == 75 && kept?.notifyBack == false && kept?.iconHidden == false && kept?.menuBar == true, "alert level, back notice and surfaces are saved")
    var chosen = MenuBarLook(); chosen.style = .ring; chosen.colours = .profile
    act.setMenuBarLook(MenuBarChoices(chosen))
    check(saved().first { $0.id == agy.id }?.menuBarLook == chosen && page.menuBarCard != nil && accountsFile() == untouched,
          "the menu bar card's look is saved, in tools.json alone")
    act.setMenuBarLook(MenuBarChoices(MenuBarLook()))
    check(saved().first { $0.id == agy.id }?.menuBarLookJSON == nil, "…and the default look is not written")
    check(act.rename("Ann") == "Another profile has this name." && act.rename("  ") == "A profile needs a name.", "a name is one of a kind, and needed")
    check(act.rename("Gem") == nil && act.relabel("GEM") == nil && saved().first { $0.id == agy.id }?.name == "Gem", "renamed and relabelled")
    act.pickAccent("pink"); act.pickBadgeSymbol("leaf")
    check(saved().first { $0.id == agy.id }.map { $0.accent == "pink" && $0.badgeSymbol == "leaf" } == true && page.value.badge?.symbol == "leaf", "colour and badge")
    act.refresh()
    pump(0.2) { false }
    check(reads.isEmpty, "Refresh now does nothing while it isn't allowed")
    act.setConsent(true)
    pump(0.2) { false }
    check(saved().first { $0.id == agy.id }?.probeConsent == true && reads.isEmpty && !fm.fileExists(atPath: agyRan),
          "allowing it: Settings itself reads nothing and asks for no read (the agent reads what is due)")
    act.refresh()
    check(pump { reads == [agy.id] }, "Refresh now asks the agent once allowed")
    check((try? store.loadStatus(for: agy.id)) == nil && !fm.fileExists(atPath: agyRan), "…and runs and writes nothing itself")
    // another Antigravity home has to be allowed again
    put(home + "/other-home/.gemini/antigravity-cli/settings.json", "{}")
    keepPrivate("other-home", "other-home/.gemini", "other-home/.gemini/antigravity-cli")
    try! fm.createDirectory(atPath: home + "/.gemini/antigravity-cli", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    keepPrivate(".gemini", ".gemini/antigravity-cli")
    model.setToolFolder(agy.id, home + "/.gemini/antigravity-cli")
    check(saved().first { $0.id == agy.id }.map { $0.probeConsent && $0.folder == ToolFolderRules.real(home + "/.gemini/antigravity-cli") && $0.folder != home } == true,
          "another folder of the same home keeps the leave")
    model.setToolFolder(agy.id, home + "/other-home")
    check(saved().first { $0.id == agy.id }.map { !$0.probeConsent && $0.folder == home + "/other-home" && $0.cachedSeatKey == nil } == true
          && !model.readingTools.contains(agy.id), "another home: not allowed any more, and nothing waited for")
    model.setToolFolder(agy.id, home)
    act.setConsent(true)
    act.setEnabled(false)
    reads = []
    act.refresh()
    pump(0.2) { false }
    check(page.value.alerts?.resting == true && page.value.source?.canRefresh == false && reads.isEmpty && accountsFile() == untouched,
          "disabled: at rest, no read, accounts.json as it was")
    act.setEnabled(true)

    // badges say the program once there are two
    check(page.value.badge?.providerPip?.label == "Antigravity" && savedProfile(ann, model).value.badgePreview?.providerPip?.label == "Claude",
          "two programs and more: every badge says which")

    // one order for all: a tool moved writes tools.json alone
    let keys = [agy.id, codex.id, second.id].map { ToolKeys.key($0) }
    check(model.stripIDs == ["ann", "ben", keys[1], keys[2], keys[0]], "the tools follow the Claude profiles as they were added (\(model.stripIDs))")
    model.moveProfile(keys[0], to: 0)
    check(model.stripIDs == [keys[0], "ann", "ben", keys[1], keys[2]] && saved().first { $0.id == agy.id }?.position == .start && accountsFile() == untouched,
          "a tool to the front: tools.json alone")
    model.stepProfile(keys[0], by: 1)
    check(model.stripIDs == ["ann", keys[0], "ben", keys[1], keys[2]] && saved().first { $0.id == agy.id }?.position == .after("claude:ann")
          && accountsFile() == untouched, "a tool one place right: after that Claude profile (\(model.stripIDs))")
    check(SettingsModel().stripIDs == ["ann", "ben"] && { let m = SettingsModel(); m.useTools(store, home: home, read: nil); return m.stripIDs == model.stripIDs }(),
          "a window opened again shows the same order")
    model.moveProfile("ben", to: 0)
    check(model.stripIDs == ["ben", "ann", keys[0], keys[1], keys[2]] && Store.load().map(\.id) == ["ben", "ann"] && accountsFile() != untouched,
          "a Claude profile moved: accounts.json's order, and the tools where they are seen (\(model.stripIDs))")

    // removed: the tool's folder stays
    let moved = accountsFile()
    model.askRemoveTool(codex.id)
    check(model.pendingToolRemoval?.id == codex.id, "Remove asks first")
    model.selection = keys[1]
    let history = Store.folder.appendingPathComponent("limit-history")
    LimitHistory.save([LimitSnapshot(at: Date(), five: 1, fiveResets: nil, week: 2, weekResets: nil, who: nil)], for: codex.id, in: history)
    LimitHistory.flush()
    check(fm.fileExists(atPath: history.appendingPathComponent("\(codex.id).json").path), "a tool's limit history is there")
    model.removeToolProfile(codex.id)
    check(!fm.fileExists(atPath: history.appendingPathComponent("\(codex.id).json").path), "…and goes with the profile")
    check(model.pendingToolRemoval == nil && !saved().contains { $0.id == codex.id } && model.selection == keys[0] && accountsFile() == moved
          && fm.fileExists(atPath: home + "/.codex/auth.json") && fm.fileExists(atPath: home + "/.codex/sessions/rollout.jsonl"),
          "removed from tools.json alone: its folder stays, and the tile before it opens (\(model.selection ?? "none"))")
    model.removeKeepingToolOrder("ann")
    check(model.stripIDs == ["ben", keys[0], keys[2]], "a Claude profile removed: the tool after it keeps its place (\(model.stripIDs))")

    // tools and no Claude profile: not a first run; nothing at all: first run again
    try! Store.save([])
    let alone = SettingsModel()
    alone.useTools(store, home: home, read: nil)
    check(!alone.isFirstRun && alone.selection == SettingsModel.dashboardID, "with tool profiles alone there is no first-run page")
    // a kind this version doesn't know is kept, read only
    try! store.edit { $0.profiles.append(ToolProfileEntry(id: "tool-later", provider: .unsupported("future-ai"), name: "Later", label: "LTR")) }
    alone.reloadTools()
    check(SavedTool(id: "tool-later", model: alone).value.cardTitles == ["Profile", "future-ai Source"]
          && ToolTile.value(alone.tool("tool-later")!, model: alone).sub.hasSuffix("can't read"), "an unknown program: its profile and what it is")
    for tool in alone.tools { alone.removeToolProfile(tool.id) }
    check(alone.isFirstRun && alone.selection == SettingsModel.firstRunID && !fm.fileExists(atPath: agyRan), "the last one gone: set up again; agy was never run")
}

// ============ 8. a tool's page and tile: switched, no control moves ============
MainActor.assumeIsolated {
    func read(_ o: NSObject, _ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
    func elements(_ host: NSView) -> [(name: String, object: NSObject, frame: CGRect)] {
        var out: [(name: String, object: NSObject, frame: CGRect)] = []
        func walk(_ e: Any) {
            guard let o = e as? NSObject else { return }
            let role = read(o, "accessibilityRole") as? String ?? ""
            if ["AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton", "AXTextField", "AXRadioButton"].contains(role) {
                let words = ["accessibilityLabel", "accessibilityTitle"].compactMap { read(o, $0) as? String }.first { !$0.isEmpty }
                out.append((role + " " + (words ?? ""), o, (read(o, "accessibilityFrame") as? NSValue)?.rectValue ?? .null))
            }
            for c in (read(o, "accessibilityChildren") as? [Any]) ?? [] { walk(c) }
        }
        walk(host)
        return out
    }
    func settle(_ host: NSView) { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.9)); host.layoutSubtreeIfNeeded() }
    let store = ToolProfilesStore(baseFolder: Store.folder)
    try? fm.removeItem(at: store.toolsURL)
    let one = profile("page", 72)
    signIn(one); record(one, week: 40)
    try! Store.save([one])
    try! store.edit {
        $0.profiles = [ToolProfileEntry(id: "tool-agy", provider: .antigravity, name: "Antigravity", label: "AGY", folder: home),
                       ToolProfileEntry(id: "tool-next", provider: .codex, name: "Following", label: "NXT", folder: home + "/.codex")]
    }
    struct Page: View {
        @ObservedObject var model: SettingsModel
        let width: CGFloat
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                ProfileTiles(model: model)
                ToolProfileSettings(tool: "tool-agy", model: model, width: width)
            }.frame(width: width, alignment: .topLeading).face(.std)
        }
    }
    for width in [CGFloat(340), 460, 760, 1200] {
        try! store.edit {
            guard let at = $0.profiles.firstIndex(where: { $0.id == "tool-agy" }) else { return }
            $0.profiles[at].probeConsent = false; $0.profiles[at].enabled = true
        }
        check((try? store.load().profiles)?.contains { $0.id == "tool-agy" && !$0.probeConsent && $0.enabled } == true,
              "\(Int(width)) pt: the tool starts enabled and not allowed")
        let model = SettingsModel()
        model.useTools(store, home: home, read: { _ in })
        model.selection = ToolKeys.key("tool-agy")
        let host = NSHostingView(rootView: Page(model: model, width: width))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 4200)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        settle(host)
        let first = elements(host), size = host.fittingSize
        check(first.contains { $0.name == "AXCheckBox Enabled" } && first.contains { $0.name == "AXCheckBox Allow reading via agy" },
              "\(Int(width)) pt: the tool's page is there (\(first.count) controls)")
        func nextTile() -> [CGRect] { elements(host).filter { $0.name.uppercased().contains("FOLLOWING") }.map(\.frame) }
        let tileWas = nextTile()
        check(!tileWas.isEmpty, "\(Int(width)) pt: the next tile is found")
        func press(_ control: String, _ what: String, done: () -> Bool) {
            _ = elements(host).first { $0.name == control }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
            settle(host)
            check(done(), "\(Int(width)) pt: \(what)")
            // (a switch is drawn a point deeper while off, from the same top left corner; the tile's name says Disabled)
            func places(_ l: [(name: String, object: NSObject, frame: CGRect)]) -> [String: [CGRect]] {
                Dictionary(grouping: l.filter { !$0.name.uppercased().contains("ANTIGRAVITY ·") && !$0.name.uppercased().hasPrefix("AXBUTTON ANTIGRAVITY") }, by: \.name)
                    .mapValues { $0.map(\.frame) }
            }
            let a = places(first), b = places(elements(host))
            var off: [String] = []
            for (name, was) in a where !name.uppercased().contains("FOLLOWING") {
                guard let here = b[name], here.count == was.count else { off.append(name + " gone"); continue }
                for (x, y) in zip(was, here) where abs(x.minX - y.minX) > 0.5 || abs(x.maxY - y.maxY) > 0.5 || abs(x.width - y.width) > 0.5
                    || (abs(x.height - y.height) > 0.5 && !name.hasPrefix("AXCheckBox")) {
                    off.append("\(name) \(x) → \(y)")
                }
            }
            check(off.isEmpty, "\(Int(width)) pt, \(what): no control moves or changes its size (\(off.prefix(4)))")
            check(abs(host.fittingSize.height - size.height) <= 0.5 && abs(host.fittingSize.width - size.width) <= 0.5, "\(Int(width)) pt, \(what): nor does the page (\(size) → \(host.fittingSize))")
            let tile = nextTile()
            check(tile.count == tileWas.count && zip(tileWas, tile).allSatisfy { abs($0.minX - $1.minX) <= 0.5 && abs($0.maxY - $1.maxY) <= 0.5 && abs($0.width - $1.width) <= 0.5 && abs($0.height - $1.height) <= 0.5 },
                  "\(Int(width)) pt, \(what): nor the next tile (\(tileWas) → \(tile))")
        }
        press("AXCheckBox Allow reading via agy", "agy allowed") { model.tool("tool-agy")?.probeConsent == true }
        press("AXCheckBox Enabled", "disabled") { model.tool("tool-agy")?.enabled == false }
        press("AXCheckBox Enabled", "enabled again") { model.tool("tool-agy")?.enabled == true }
        press("AXCheckBox Alert", "alerts off") { model.tool("tool-agy")?.notify == false }
        press("AXCheckBox Alert", "alerts on") { model.tool("tool-agy")?.notify == true }
        window.contentView = nil
    }
}

// ============ 8. the Codex and Antigravity profiles on the Dashboard, the strip and the launcher ============
MainActor.assumeIsolated {
    let store = ToolProfilesStore(baseFolder: Store.folder)
    let agyRan = home + "/agy-ran-cards"
    put(home + "/.local/bin/agy", "#!/bin/sh\n: > \"\(agyRan)\"\n")
    check(chmod(home + "/.local/bin/agy", 0o700) == 0 && chmod(home, 0o700) == 0, "an agy that leaves a mark when it is run")
    put(home + "/.codex/sessions/rollout.jsonl", "")
    keepPrivate(".codex", ".codex/sessions")
    let now = Date()
    let ann = profile("ann", 80), ben = profile("ben", 81)
    func codex(_ change: (inout ToolProfileEntry) -> Void = { _ in }) -> ToolProfileEntry {
        var e = ToolProfileEntry(id: "tool-cdx", provider: .codex, name: "Codex", label: "CDX", accent: "teal", folder: home + "/.codex"); change(&e); return e
    }
    func agy(_ change: (inout ToolProfileEntry) -> Void = { _ in }) -> ToolProfileEntry {
        var e = ToolProfileEntry(id: "tool-agy", provider: .antigravity, name: "Antigravity", label: "AGY", accent: "blue", folder: home); change(&e); return e
    }
    func keep(_ tools: [ToolProfileEntry]) {
        try? fm.removeItem(at: store.toolsURL); try? fm.removeItem(at: store.statusDirectoryURL)
        try! store.save(ToolProfilesDocument(profiles: tools))
    }
    func window(_ group: String, _ kind: ToolLimitWindowKind, _ used: Double, hours: Double = 3) -> ToolLimitWindow {
        ToolLimitWindow(group: group, kind: kind, usedPercent: used, resetsAt: now.addingTimeInterval(hours * 3600))
    }
    func read(_ id: String, _ provider: ProviderKind, _ limits: [ToolLimitWindow], credits: Double? = nil) {
        try! store.saveStatus(ToolStatusRecord(profileID: id, provider: provider, state: "ok", updatedAt: now.addingTimeInterval(-90), limits: limits, creditsRemaining: credits))
    }
    let cdx = ToolKeys.key("tool-cdx"), antigravity = ToolKeys.key("tool-agy")
    var links: [audit_ui.SettingsLink] = [], opened: [String] = [], terminals: [String] = []
    let actions = LauncherActions(open: { opened.append($0.id) }, terminal: { terminals.append($0.id) }, logIn: { _ in }, mainScreen: {}, settings: {},
                                  settingsLink: { links.append($0) }, toolTerminal: { terminals.append($0.id) })
    let model = LauncherModel()
    model.hidden = []
    // (an agent that runs, so the strip says what it would of the numbers)
    Agent.writeMark(AgentMark(pid: getpid(), started: Date().addingTimeInterval(-600), beat: Date(), version: "26.12.1", build: "7", path: "/made-up",
                              profiles: 0, failing: [], pollRange: [5, 15]))
    func screen() -> MainScreenValue { MainScreenView(model: model, actions: actions).live.value }
    func palette() -> PaletteValue { PaletteView(model: model, week: WeekSummary(), actions: actions).live.value }
    func strip() -> StripState { StripState.of(model, AgentStarter.shared) }
    func ids() -> [String] { model.listed.map(\.id) }

    // nothing at all, then Claude alone
    keep([]); try! Store.save([]); model.reload()
    check(screen().noProfiles && screen().allDisabled == nil && ids().isEmpty, "no profile of any program: “No profiles yet”")
    try! Store.save([ann, ben]); signIn(ann); signIn(ben); record(ann, week: 20); record(ben, week: 60); model.reload()
    check(ids() == ["ann", "ben"] && model.tools.isEmpty && model.providers == 1 && !screen().noProfiles && screen().history == DashboardPrefs.shared.history,
          "Claude alone: its profiles, as they were (\(ids()))")
    check(palette().rows.allSatisfy { $0.identityBadge?.providerPip == nil } && palette().prompt == PaletteValue.claudePrompt && palette().keys == PaletteValue.claudeKeys,
          "…no corner marker with one program, and the launcher's words are Claude's")

    // tools alone
    keep([codex(), agy()]); read("tool-cdx", .codex, [window("all", .fiveHour, 38), window("all", .weekly, 71)], credits: 4)
    try! Store.save([]); model.reload()
    check(ids() == [cdx, antigravity] && model.rows.isEmpty && model.providers == 2 && !screen().noProfiles && !screen().noneShown && !screen().history,
          "tools alone: their cards, never “No profiles yet”, and no Claude usage history (\(ids()))")
    check(TopStripValue(model, AgentStarter.shared).keys && AccountChips(model: model, moveProfile: { _ in }).live.value.map(\.name) == ["Codex", "Antigravity"], "a key each in the strip")
    var p = palette()
    check(p.profiles == 2 && p.rows.map(\.subtitle) == ["Codex · ~/.codex", "Allow agy in Settings"] && p.prompt == "Search profiles…",
          "the launcher lists both, each with its program and folder, or that agy is to be allowed (\(p.rows.map(\.subtitle)))")
    let cdxRow = p.rows.first, agyRow = p.rows.dropFirst().first
    check(cdxRow?.five == .init(38, elapsed: cdxRow?.five?.elapsed) && cdxRow?.week?.p == 71 && agyRow != nil && agyRow?.five == nil && agyRow?.week == nil
          && p.rows.allSatisfy { $0.identityBadge?.providerPip != nil }, "…Codex with its two limits, none for the one not allowed, and each badge says its program")
    if case .updated(let ago, _) = strip() { check(ago != nil, "the strip says how old the tools' numbers are (\(ago ?? "-"))") } else { check(false, "the strip: \(strip())") }
    keep([agy()]); model.reload()
    if case .nothingToRead = strip() { passed += 1 } else { check(false, "a tool not allowed yet: nothing is waited for (\(strip()))") }
    check(palette().keys == "click or ↩ settings", "a tool's row chosen: the foot says what a click does (\(palette().keys))")

    // both, in the one order
    keep([codex(), agy { $0.position = .after("claude:ann"); $0.probeConsent = true }])
    read("tool-cdx", .codex, [window("all", .fiveHour, 90), window("all", .weekly, 71)]); read("tool-agy", .antigravity, [window("group:gemini", .fiveHour, 5)])
    try! Store.save([ann, ben]); model.reload()
    check(ids() == ["ann", antigravity, "ben", cdx] && model.filtered.map(\.id) == ids(), "both kinds, in the catalog's order (\(ids()))")
    check(palette().rows.map(\.id) == ids() && palette().rows.allSatisfy { $0.identityBadge?.providerPip != nil }, "…in the launcher too, each badge with its program")
    check(model.rows.first.map { AccountCard(row: $0, actions: actions, providers: model.providers).live.value.identityBadge?.providerPip != nil } == true, "…and a Claude card's badge")
    model.query = "anti"; check(model.filtered.map(\.id) == [antigravity], "a search finds a tool"); model.query = ""
    model.selectMostRoom()
    let chosen = model.filtered.indices.contains(model.selected) ? model.filtered[model.selected].id : nil
    check(chosen == antigravity, "the one with the most room is chosen, tools among them (\(chosen ?? "none"))")
    model.toggle(cdx)
    check(model.shown.map(\.id) == ["ann", antigravity, "ben"], "a tool's key hides its card")
    model.toggle(cdx)
    let listed = model.listed
    if listed.indices.contains(3) {
        actions.activate(listed[0]); actions.activate(listed[3]); actions.activate(listed[3], terminal: true); actions.activate(listed[1], terminal: true)
    } else { check(false, "four profiles to click (\(listed.map(\.id)))") }
    check(opened == ["ann"] && terminals == [cdx] && links == [audit_ui.SettingsLink(profile: cdx), audit_ui.SettingsLink(profile: antigravity)],
          "a click opens Claude, or a tool's Settings page; ⌘↩ a Codex Terminal, which Antigravity has none of (\(opened), \(terminals), \(links))")

    // every one disabled
    for (tools, accounts, first) in [([codex { $0.enabled = false }], [profile("ann", 80, enabled: false)], "ann"),
                                     ([codex { $0.enabled = false; $0.position = .start }], [profile("ann", 80, enabled: false)], cdx),
                                     ([codex { $0.enabled = false }], [], cdx)] {
        keep(tools); try! Store.save(accounts); model.reload(); links = []
        actions.openSettings(model)
        check(model.allDisabled == first && ids().isEmpty && !screen().noProfiles && screen().allDisabled != nil && strip() == .allDisabled && links == [audit_ui.SettingsLink(profile: first)],
              "all disabled: said as that, with Settings at the first one, \(first) (\(model.allDisabled ?? "-"))")
    }
    keep([codex()]); try! Store.save([profile("ann", 80, enabled: false)]); model.reload()
    check(model.allDisabled == nil && ids() == [cdx], "a tool on beside a disabled Claude profile: not all disabled")

    // a move among tools alone is written to tools.json alone
    keep([codex(), agy()]); try! Store.save([ann, ben]); model.reload()
    let settings = SettingsModel()
    settings.useTools(store, home: home, read: { _ in })
    func file(_ name: String) -> String { disk(Store.folder.path)[name] ?? "gone" }
    var accountsFile = file("accounts.json"), toolsFile = file("tools.json")
    func drop(_ id: String, _ to: Int) { _ = model.move(id, to: to, among: model.shown.map(\.id)) { check(settings.saveDashboardOrder($0), "saved") } }
    drop(cdx, 0)
    check(file("accounts.json") == accountsFile && file("tools.json") != toolsFile, "a tool dragged first: tools.json alone is written")
    model.reload(); check(ids() == [cdx, "ann", "ben", antigravity], "…and it stands there when read again (\(ids()))")
    toolsFile = file("tools.json")
    drop(antigravity, 1)
    model.reload(); check(file("accounts.json") == accountsFile && ids() == [cdx, antigravity, "ann", "ben"], "another tool: accounts.json still as it was (\(ids()))")
    drop("ben", 2)
    model.reload(); check(file("accounts.json") != accountsFile && ids() == [cdx, antigravity, "ben", "ann"] && Store.load().map(\.id) == ["ben", "ann"],
                          "a Claude profile moved among Claude ones: both files say so (\(ids()))")
    try? fm.removeItem(at: Store.configURL); keep([codex(), agy()]); model.reload()
    let alone = SettingsModel(); alone.useTools(store, home: home, read: { _ in })
    _ = model.move(antigravity, to: 0, among: ids()) { check(alone.saveDashboardOrder($0), "saved") }
    model.reload(); check(!fm.fileExists(atPath: Store.configURL.path) && ids() == [antigravity, cdx], "with tools alone no accounts.json is made (\(ids()))")
    accountsFile = file("accounts.json")

    // the two numbers a small place shows, and the card's groups
    let both = [window("group:gemini", .fiveHour, 95), window("group:gemini", .weekly, 10), window("group:claude-gpt", .fiveHour, 40), window("group:claude-gpt", .weekly, 70)]
    func row(_ change: (inout ToolProfileEntry) -> Void) -> ToolRow {
        ToolRow(entry: agy { $0.probeConsent = true; change(&$0) }, status: ToolStatusRecord(profileID: "tool-agy", provider: .antigravity, state: "ok", updatedAt: now, limits: both))
    }
    func two(_ r: ToolRow) -> [Double?] { [r.compact().five?.p, r.compact().week?.p] }
    for (what, change, expected) in [("worst across visible groups", { (_: inout ToolProfileEntry) in }, [95.0, 70]),
                                     ("a pinned group", { $0.compactGroup = "group:claude-gpt" }, [40, 70]),
                                     ("a hidden group", { $0.hiddenGroups = ["group:claude-gpt"] }, [95, 10]),
                                     ("a pinned group that is hidden", { $0.hiddenGroups = ["group:claude-gpt"]; $0.compactGroup = "group:claude-gpt" }, [95, 10]),
                                     ("every group hidden counts as none", { $0.hiddenGroups = ["group:claude-gpt", "group:gemini"] }, [95, 70])] as [(String, (inout ToolProfileEntry) -> Void, [Double])] {
        let r = row(change), shownRow = PaletteValue.Row(r)
        check(two(r) == expected && [shownRow.five?.p, shownRow.week?.p] == expected, "the launcher's row, \(what): \(two(r))")
    }
    var groups = row { _ in }.groups()
    check(groups.map(\.title) == ["Gemini", "Claude and GPT"] && groups.allSatisfy { $0.limits.map(\.name) == ["5-hour", "Week"] } && groups[0].limits.map(\.p) == [95, 10],
          "the card: a section a group, each its 5-hour and week, no group named on a row (\(groups.map(\.title)))")
    groups = row { $0.hiddenGroups = ["group:claude-gpt"] }.groups()
    check(groups.map(\.title) == ["Gemini"], "…a hidden group has no section")
    let one = ToolRow(entry: codex(), status: ToolStatusRecord(profileID: "tool-cdx", provider: .codex, state: "ok", updatedAt: now,
                                                               limits: [window("all", .fiveHour, 50, hours: -1), window("all", .other("window_43200m"), 5)]))
    let only = one.groups().first?.limits ?? []
    check(one.groups().map(\.title) == [nil] && only.map(\.name) == ["5-hour", "30-day"] && only.first.map { $0.p == nil } == true && one.worst == nil,
          "one group has no header; a window past its reset has no number (\(only.map(\.name)))")
    // a full limit holds the row: of two, the later reset; one past its reset does not
    func held(_ limits: [ToolLimitWindow]) -> String? {
        PaletteValue.Row(ToolRow(entry: codex(), status: ToolStatusRecord(profileID: "tool-cdx", provider: .codex, state: "ok", updatedAt: now, limits: limits))).full?.help
    }
    check(held([window("all", .fiveHour, 100), window("all", .weekly, 99.4)])?.hasPrefix("5-hour full ·") == true
          && held([window("all", .fiveHour, 100), window("all", .weekly, 100, hours: 30)])?.hasPrefix("Week full · 5-hour too") == true
          && held([window("all", .fiveHour, 100, hours: 30), window("all", .weekly, 99.5)])?.hasPrefix("5-hour full · Week too") == true
          && held([window("all", .fiveHour, 100, hours: -1), window("all", .weekly, 50)]) == nil, "a tool's full limit, as its row says it")
    check(ToolProfileCard.slots(one).count == 2 && ToolProfileCard.slots(row { _ in }).count == 0, "one group's bars stand level with the Claude cards'; sections are their own")
    func said(_ r: ToolRow) -> ToolCardValue { r.card(design: .segments, timeGone: .mark, badge: .standard, providers: 2) }
    check(said(ToolRow(entry: codex())).note == "No Codex sessions found yet" && said(ToolRow(entry: codex())).problem == nil
          && said(ToolRow(entry: codex(), status: ToolStatusRecord(profileID: "tool-cdx", provider: .codex, state: "error", problem: "Codex gave no reading"))).note == "No Codex sessions found yet",
          "Codex with no session yet: said calmly, no problem")
    let failed = said(ToolRow(entry: codex(), status: ToolStatusRecord(profileID: "tool-cdx", provider: .codex, state: "error", updatedAt: now,
                                                                      limits: [window("all", .fiveHour, 1)], creditsRemaining: 12.5, problem: "Codex gave no reading")))
    check(failed.problem == "Last refresh failed: Codex gave no reading" && failed.groups.count == 1 && failed.credits == "\(12.5.formatted()) left" && failed.terminal
          && failed.measured?.hasPrefix("Measured ") == true, "a failed read keeps the last numbers, says so, and shows the credits left")
    check(said(ToolRow(entry: agy())).asksConsent && said(ToolRow(entry: agy())).groups.isEmpty && !said(ToolRow(entry: agy())).terminal, "Antigravity not allowed: the card asks, and shows no number")
    let later = said(ToolRow(entry: ToolProfileEntry(id: "tool-later", provider: .unsupported("future-ai"), name: "Later", label: "LTR")))
    check(later.kind == .unsupported && later.note?.contains("can't read future-ai") == true && !later.asksConsent && !later.terminal, "a program this version doesn't know: a calm card")

    // the card's two keys, as the app wires them: tools.json is written and the agent told; nothing runs here
    keep([agy()]); try! Store.save([ann]); model.reload()
    var told = 0
    model.toolsWritten = { told += 1 }
    var wired = actions
    wired.toolAllow = { check(model.allowReading($0.entry.id) == nil, "saved") }
    wired.toolDisable = { check(model.disableTool($0.entry.id) == nil, "saved") }
    _ = NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
    func press(_ title: String) {
        guard let tool = model.tools.first else { check(false, "no tool card to press \(title) on"); return }
        let host = NSHostingView(rootView: ToolProfileCard(row: tool, actions: wired).frame(width: 340).face(.std))
        host.frame = CGRect(x: 0, y: 0, width: 340, height: 500)
        let w = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        func read(_ o: NSObject, _ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
        func find(_ e: Any) -> NSObject? {
            guard let o = e as? NSObject else { return nil }
            if read(o, "accessibilityRole") as? String == "AXButton", [read(o, "accessibilityLabel") as? String, read(o, "accessibilityTitle") as? String].contains(title) { return o }
            return ((read(o, "accessibilityChildren") as? [Any]) ?? []).lazy.compactMap(find).first
        }
        let key = find(host)
        check(key != nil, "the card has \(title)")
        _ = key?.perform(NSSelectorFromString("accessibilityPerformPress"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        w.contentView = nil
    }
    press("Enable reading")
    check((try? store.load())?.profiles.map(\.probeConsent) == [true] && told == 1 && model.tools.first?.asksConsent == false, "Enable reading: allowed in tools.json, the agent told (\(told))")
    check(!pump(0.5) { fm.fileExists(atPath: agyRan) } && (try? store.loadStatus(for: "tool-agy")) == nil, "…and agy isn't run here, nor any reading written")
    keep([agy()]); model.reload()
    press("Disable")
    check((try? store.load())?.profiles.map(\.enabled) == [false] && told == 2 && model.tools.isEmpty, "Disable: off in tools.json, the agent told, the card gone (\(told))")
    check(!fm.fileExists(atPath: agyRan), "…agy never run")

    // Codex in Terminal: the folder reaches Codex whole, whatever is in its name, and nothing in it runs
    let odd = home + "/odd codex \"two\" 'one' $(touch pwned-a) `touch pwned-b`; touch pwned-c"
    put(odd + "/sessions/rollout.jsonl", "")
    let scripts = home + "/terminal-scripts", bin = home + "/fake-bin", got = home + "/codex-home-got"
    try! fm.createDirectory(atPath: scripts, withIntermediateDirectories: true)
    let oddRel = String(odd.dropFirst(home.count + 1))
    keepPrivate(oddRel, oddRel + "/sessions", "terminal-scripts")
    put(bin + "/codex", "#!/bin/sh\nprintf '%s' \"$CODEX_HOME\" > \"\(got)\"\n")
    check(chmod(bin + "/codex", 0o700) == 0, "a stand-in codex")
    final class Opened: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [String] = []
        func add(_ s: String) { lock.lock(); defer { lock.unlock() }; held.append(s) }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return held }
    }
    let seen = Opened(), gone = Opened(), keepTerminal = ClaudeCLI.openTerminal, keepGone = ClaudeLogin.goneSeam
    ClaudeCLI.openTerminal = { seen.add($0.path); return true }
    ClaudeLogin.goneSeam = { gone.add($0) }
    Launcher.openCodex(codex { $0.folder = odd }, scripts: scripts)
    check(pump { seen.all.count == 1 }, "a press opens Terminal once")
    let script = seen.all.first ?? ""
    let run = Process()
    run.executableURL = URL(fileURLWithPath: "/bin/zsh"); run.arguments = ["-f", script]
    run.environment = ["HOME": home, "PATH": bin + ":/usr/bin:/bin"]
    do { try run.run(); run.waitUntilExit() } catch { check(false, "the script runs (\(error))") }
    check(run.terminationStatus == 0 && (try? String(contentsOfFile: got, encoding: .utf8)) == odd, "CODEX_HOME is the folder, byte for byte")
    check(["pwned-a", "pwned-b", "pwned-c"].allSatisfy { !fm.fileExists(atPath: home + "/" + $0) }, "…and nothing in its name was run")
    Launcher.openCodex(codex { $0.folder = home + "/not there" }, scripts: scripts)
    check(pump { gone.all.count == 1 } && seen.all.count == 1, "a folder that is gone: said, and no Terminal (\(gone.all))")
    ClaudeCLI.openTerminal = keepTerminal; ClaudeLogin.goneSeam = keepGone
    keep([]); try! Store.save([])
}

// ============ 9. the Codex and Antigravity profiles in the menu bar and in cl_audit's Dock menu; the data folder ============
MainActor.assumeIsolated {
    let store = ToolProfilesStore(baseFolder: Store.folder)
    try? fm.removeItem(at: store.toolsURL); try? fm.removeItem(at: store.statusDirectoryURL)
    let now = Date()
    var ann = profile("ann", 90), ben = profile("ben", 91)
    ann.menuBar = true
    signIn(ann); signIn(ben); record(ann, week: 30); record(ben, week: 40)
    try! Store.save([ann, ben])
    func codex(_ id: String = "tool-cdx", _ change: (inout ToolProfileEntry) -> Void = { _ in }) -> ToolProfileEntry {
        var e = ToolProfileEntry(id: id, provider: .codex, name: "Codex", label: "CDX", accent: "teal", folder: home + "/.codex", menuBar: true); change(&e); return e
    }
    func agy(_ id: String = "tool-agy", _ change: (inout ToolProfileEntry) -> Void = { _ in }) -> ToolProfileEntry {
        var e = ToolProfileEntry(id: id, provider: .antigravity, name: "Antigravity", label: "AGY", accent: "blue", folder: home, probeConsent: true, menuBar: true)
        change(&e); return e
    }
    let tools = [codex { $0.position = .after("claude:ann") },
                 agy { $0.position = .start },
                 agy("tool-ask") { $0.name = "Other"; $0.folder = home + "/other-home"; $0.probeConsent = false },
                 codex("tool-off") { $0.name = "Off"; $0.enabled = false },
                 codex("tool-quiet") { $0.name = "Quiet"; $0.menuBar = false },
                 ToolProfileEntry(id: "tool-later", provider: .unsupported("future-ai"), name: "Later", label: "LTR", menuBar: true)]
    try! store.save(ToolProfilesDocument(profiles: tools))
    func window(_ group: String, _ kind: ToolLimitWindowKind, _ used: Double, hours: Double = 3) -> ToolLimitWindow {
        ToolLimitWindow(group: group, kind: kind, usedPercent: used, resetsAt: now.addingTimeInterval(hours * 3600))
    }
    func read(_ id: String, _ provider: ProviderKind, _ limits: [ToolLimitWindow], ago: TimeInterval = 90, credits: Double? = nil, problem: String? = nil) {
        try! store.saveStatus(ToolStatusRecord(profileID: id, provider: provider, state: problem == nil ? "ok" : "error", updatedAt: now.addingTimeInterval(-ago),
                                               limits: limits, creditsRemaining: credits, problem: problem))
    }
    let both = [window("group:gemini", .fiveHour, 95), window("group:gemini", .weekly, 10), window("group:claude-gpt", .fiveHour, 40), window("group:claude-gpt", .weekly, 70)]
    read("tool-cdx", .codex, [window("all", .fiveHour, 38), window("all", .weekly, 71, hours: 50)], credits: 4)
    read("tool-agy", .antigravity, both)
    read("tool-ask", .antigravity, both)

    final class FakeSlot: MenuBarSlot {
        let id: String
        var isVisible = true
        var item: NSStatusItem? { nil }
        var place: MenuBarPlace? { nil }
        init(_ id: String) { self.id = id }
    }
    final class FakeBar: MenuBarHost {
        var live: [FakeSlot] = []
        func make(name: String, id: String, delegate: NSMenuDelegate) -> MenuBarSlot { let s = FakeSlot(id); live.insert(s, at: 0); return s }
        func remove(_ slot: MenuBarSlot) { live.removeAll { $0 === slot } }
        func setAccessory(_ on: Bool) {}
    }
    let suite = "cl-audit-toolbar-\(getpid())", defaults = UserDefaults(suiteName: "cl-audit-toolbar-\(getpid())")!
    defaults.removePersistentDomain(forName: suite)
    var refreshed: [String] = [], terminals: [String] = [], opened: [String] = []
    let icons = ToolMenuBar(store: store, refresh: { refreshed.append($0) }, terminal: { terminals.append($0.id) })
    let bar = FakeBar()
    let items = MenuBarItems(profiles: { [MenuBarItems.Profile(show: ProfileShow.load(ann))] }, refresh: { _ in }, host: bar, defaults: defaults)
    items.extras = icons.extras
    let accounts = disk(Store.folder.path)["accounts.json"], statuses = disk(Store.statusFolder.path)
    items.update(now: now)
    let cdx = ToolKeys.key("tool-cdx"), antigravity = ToolKeys.key("tool-agy"), ask = ToolKeys.key("tool-ask")
    check(bar.live.map(\.id) == [antigravity, "ann", cdx, ask], "Claude's and the tools' icons in the one order; off, switched off and unknown ones have none (\(bar.live.map(\.id)))")
    check(items.shown == [antigravity, "ann", cdx, ask].sorted(), "…and the mark would name them (\(items.shown))")

    // what each icon draws
    func row(_ id: String) -> ToolRow { icons.rows().first { $0.entry.id == id }! }
    let c = ToolMenuBar.item(row("tool-cdx"), now: now), a = ToolMenuBar.item(row("tool-agy"), now: now), q = ToolMenuBar.item(row("tool-ask"), now: now)
    check(c.label == "CDX" && c.five == 38 && c.week == 71 && !c.noFive && !c.stale && c.countdown == nil && c.oldAge == nil, "Codex: its 5-hour and week (\(c))")
    check(a.five == 95 && a.week == 70, "Antigravity: the worst of each over its groups (\(a.five ?? -1), \(a.week ?? -1))")
    check(q.five == nil && q.week == nil && !q.stale && q.countdown == nil && !q.signIn, "not allowed: no number, whatever was read before")
    check(ToolMenuBar.words(row("tool-cdx"), now: now) == "Codex: 5-hour 38% · week 71%"
          && ToolMenuBar.words(row("tool-ask"), now: now) == "Antigravity Other: Consent needed in Settings", "the tooltips")
    let full = ToolRow(entry: codex(), status: ToolStatusRecord(profileID: "tool-cdx", provider: .codex, state: "ok", updatedAt: now.addingTimeInterval(-7200),
                                                                limits: [window("all", .fiveHour, 12), window("all", .weekly, 100, hours: 30)]))
    let f = ToolMenuBar.item(full, now: now)
    check(f.stale && f.oldAge == "2h" && f.countdown != nil && ToolMenuBar.value(full, now: now).full?.hasPrefix("Week full · in ") == true
          && ToolMenuBar.value(full, now: now).oldAge == "2 h 0 min old" && ToolMenuBar.value(full, now: now).readAt == nil,
          "old numbers say their age, and a full limit its countdown (\(f.oldAge ?? "-"), \(ToolMenuBar.value(full, now: now).oldAge ?? "-"))")
    let weekly = ToolMenuBar.item(ToolRow(entry: codex(), status: ToolStatusRecord(profileID: "tool-cdx", provider: .codex, state: "ok", updatedAt: now,
                                                                                    limits: [window("all", .weekly, 5)])), now: now)
    check(weekly.noFive && weekly.week == 5, "a week alone is drawn alone")
    let agedReading = ToolStatusRecord(profileID: "tool-ask", provider: .antigravity, state: "ok", updatedAt: now.addingTimeInterval(-7200), limits: both)
    let allowed = ToolRow(entry: agy("tool-ask"), status: agedReading), aged = ToolRow(entry: agy("tool-ask") { $0.probeConsent = false }, status: agedReading)
    check(ToolMenuBar.item(allowed, now: now).stale && ToolMenuBar.words(allowed, now: now).hasSuffix(". Numbers 2 h 0 min old"), "allowed, that reading is old")
    let held = ToolMenuBar.item(aged, now: now)
    check(!held.stale && held.oldAge == nil && ToolMenuBar.words(aged, now: now) == "Antigravity: Consent needed in Settings",
          "not allowed: an old reading is neither marked nor aged (\(ToolMenuBar.words(aged, now: now)))")

    // what each menu says
    var v = ToolMenuBar.value(row("tool-cdx"), now: now)
    check(v.title == "Codex" && v.groups.map(\.title) == [nil] && v.groups.first?.lines.map(\.limit.name) == ["5-hour", "Week"] && v.credits == "4 left"
          && v.note == nil && v.problem == nil && v.readAt != nil && v.light != nil, "Codex's row: its limits and credits (\(v.groups))")
    v = ToolMenuBar.value(row("tool-agy"), now: now)
    check(v.groups.map(\.title) == ["Gemini", "Claude and GPT"] && v.groups.map { $0.lines.map(\.limit.p) } == [[95, 10], [40, 70]], "Antigravity's row: by group")
    v = ToolMenuBar.value(row("tool-ask"), now: now)
    check(v.note == "Consent needed in Settings" && v.groups.isEmpty && v.full == nil && v.readAt == nil && v.credits == nil, "not allowed: it says so, with no number")
    let none = ToolMenuBar.value(ToolRow(entry: codex()), now: now)
    check(none.note == "No sessions yet" && none.problem == nil && none.groups.isEmpty, "nothing read yet: said calmly")
    let failed = ToolMenuBar.value(ToolRow(entry: agy(), status: ToolStatusRecord(profileID: "tool-agy", provider: .antigravity, state: "error", problem: "agy gave no reading")), now: now)
    check(failed.problem == "agy gave no reading" && failed.note == nil, "a failed first read says why")

    func menu(_ key: String) -> NSMenu { let m = NSMenu(title: key); items.menuNeedsUpdate(m); return m }
    func titles(_ key: String) -> [String] { menu(key).items.filter { !$0.isSeparatorItem && $0.view == nil }.map(\.title) }
    check(titles(cdx) == ["Open Terminal", "Refresh now", "Dashboard", "Settings…"] && menu(cdx).items.first?.view != nil, "Codex's menu (\(titles(cdx)))")
    check(titles(antigravity) == ["Refresh now", "Dashboard", "Settings…"], "Antigravity's menu has no Terminal (\(titles(antigravity)))")
    check(titles(ask) == ["Dashboard", "Settings…"] && menu(ask).items.first?.view != nil, "not allowed: nothing to refresh (\(titles(ask)))")
    check(!(titles(cdx) + titles(antigravity) + titles(ask)).contains { $0.contains("Claude") || $0.hasPrefix("Switch") || $0.contains("window") },
          "no account, window or switch row of Claude's on any")
    let keepSeam = ManagerOpen.openSeam
    ManagerOpen.openSeam = { note, object, _ in opened.append("\(note == ManagerOpen.dashboardNote ? "dashboard" : note == ManagerOpen.settingsNote ? "settings" : "?") \(object ?? "-")") }
    func click(_ key: String, _ title: String) {
        guard let i = menu(key).items.first(where: { $0.title == title }), let action = i.action else { check(false, "\(title) is there for \(key)"); return }
        _ = NSApp.sendAction(action, to: i.target, from: i)
    }
    click(cdx, "Open Terminal"); click(cdx, "Refresh now"); click(antigravity, "Refresh now"); click(cdx, "Dashboard"); click(antigravity, "Settings…")
    check(terminals == ["tool-cdx"] && refreshed == ["tool-cdx", "tool-agy"] && opened == ["dashboard -", "settings \(antigravity)"],
          "each row does its own: \(terminals), \(refreshed), \(opened)")
    ManagerOpen.openSeam = keepSeam
    check(disk(Store.folder.path)["accounts.json"] == accounts && disk(Store.statusFolder.path) == statuses,
          "drawing the icons and using the menus writes neither accounts.json nor status/")
    try! store.edit { doc in
        if let i = doc.profiles.firstIndex(where: { $0.id == "tool-cdx" }) { doc.profiles[i].enabled = false }
    }
    items.update(now: now)
    check(bar.live.map(\.id) == [antigravity, "ann", ask] && titles(cdx).isEmpty, "a profile disabled: its icon goes (\(bar.live.map(\.id)))")
    defaults.removePersistentDomain(forName: suite)

    // the look, as the profile keeps it
    var e = codex()
    var look = MenuBarLook(); look.style = .ring; look.label = true
    check(e.menuBarLook == MenuBarLook() && e.menuBarLookJSON == nil, "no look written: the default one")
    e.menuBarLook = look
    check(e.menuBarLook == look && (try? JSONDecoder().decode(ToolProfileEntry.self, from: JSONEncoder().encode(e)))?.menuBarLook == look, "a look round-trips")
    e.menuBarLook = MenuBarLook()
    check(e.menuBarLookJSON == nil, "…the default takes it out")
    e.menuBarLookJSON = .object(["later": .int(1), "style": .string("future")])
    e.menuBarLook = MenuBarLook()
    check(e.menuBarLookJSON == .object(["later": .int(1)]), "…and keeps what a newer version wrote beside it")

    // cl_audit's Dock menu
    let app = AppDelegate()
    func dock() -> [String] { app.managerDockMenu().items.filter { !$0.isSeparatorItem }.map(\.title) }
    let tail = ["Dashboard", "Launcher", "Settings…"]
    func keep(_ list: [ToolProfileEntry]) { try! store.save(ToolProfilesDocument(profiles: list)) }
    keep([])
    check(dock() == ["Open Claude Ann", "Open Claude Ben"] + tail, "Claude alone (\(dock()))")
    keep([codex { $0.position = .after("claude:ann") }, agy { $0.position = .start }])
    check(dock() == ["Open Antigravity Settings", "Open Claude Ann", "Open Codex in Terminal", "Open Claude Ben"] + tail, "both, in the one order (\(dock()))")
    let codexRow = app.managerDockMenu().items.first { $0.title == "Open Codex in Terminal" }
    check(codexRow?.representedObject as? String == "tool-cdx" && codexRow?.action == #selector(AppDelegate.openToolFromMenu(_:)), "…Codex's row opens its own Terminal")
    try! Store.save([])
    keep([codex { $0.name = "Work" }, agy()])
    check(dock() == ["Open Codex Work in Terminal", "Open Antigravity Settings"] + tail, "tools alone: never “Set up cl_audit…” (\(dock()))")
    keep([codex { $0.enabled = false }])
    check(dock() == ["All profiles disabled…"] + tail, "a disabled tool alone: all disabled (\(dock()))")
    var rest = ann; rest.enabled = false
    try! Store.save([rest])
    check(dock() == ["All profiles disabled…"] + tail, "everything disabled, of both kinds (\(dock()))")
    keep([codex()])
    check(dock() == ["Open Codex in Terminal"] + tail, "a tool on beside a disabled Claude profile: not all disabled (\(dock()))")

    // the limit history of a removed tool is a leftover; a profile's is not
    try! Store.save([ann])
    let history = Store.folder.appendingPathComponent("limit-history")
    for id in ["tool-cdx", "tool-gone"] {
        LimitHistory.save([LimitSnapshot(at: now, five: 1, fiveResets: nil, week: 2, weekResets: nil, who: nil)], for: id, in: history)
    }
    LimitHistory.flush()
    let leftover = Cleanup.run("check", dry: true)
    check(leftover.contains("limit history of tool-gone") && !leftover.contains { $0.hasSuffix("tool-cdx") }, "the clean-up takes a removed tool's history alone (\(leftover))")
    LimitHistory.forget("tool-cdx", in: history); LimitHistory.forget("tool-gone", in: history)

    // the data folder stays the owner's alone under a umask that would leave it group-writable
    func modeOf(_ url: URL) -> Int { (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1 }
    let mark = AgentMark(pid: getpid(), started: now, beat: now, version: "1", build: "1", path: "/made-up", profiles: 0, failing: [], pollRange: nil)
    let was = umask(0o002)
    check(chmod(Store.folder.path, 0o775) == 0, "a data folder left group-writable")
    Agent.writeMark(mark)
    check(modeOf(Store.folder) == 0o700, "the agent's mark sets it to the owner alone (\(String(modeOf(Store.folder), radix: 8)))")
    _ = chmod(Store.folder.path, 0o775)
    _ = try? Store.edit { $0 }
    check(modeOf(Store.folder) == 0o700, "…and so does a change of the profiles")
    let aside = Store.folder.deletingLastPathComponent().appendingPathComponent("usage-n-uf-aside")
    try? fm.removeItem(at: aside)
    try! fm.moveItem(at: Store.folder, to: aside)
    Agent.writeMark(mark)
    check(modeOf(Store.folder) == 0o700 && fm.fileExists(atPath: Agent.markURL.path), "a folder made by the mark is the owner's alone")
    try! fm.removeItem(at: Store.folder)
    try! fm.moveItem(at: aside, to: Store.folder)

    // a link where the data folder belongs is refused: nothing is made, changed or written through it
    func refused(_ url: URL) -> Bool {
        do { try Store.makeFolder(at: url); return false } catch { return (error as? POSIXError)?.code == .ELOOP }
    }
    try! fm.moveItem(at: Store.folder, to: aside)
    try! fm.createSymbolicLink(at: Store.folder, withDestinationURL: aside)
    _ = chmod(aside.path, 0o775)
    let behind = disk(aside.path)
    var later = mark; later.version = "2"
    Agent.writeMark(later)
    check(refused(Store.folder) && (try? Store.edit { _ in [] }) == nil && Store.writeStatus(ann.id, StatusRecord(state: "ok")) == nil,
          "a link in the data folder's place: refused, and said so to the caller")
    check(modeOf(aside) == 0o775 && disk(aside.path) == behind, "…and what it points to is left as it was")
    try! fm.removeItem(at: Store.folder)
    let nowhere = aside.appendingPathComponent("not-made")
    try! fm.createSymbolicLink(at: Store.folder, withDestinationURL: nowhere)
    check(refused(Store.folder) && !fm.fileExists(atPath: nowhere.path), "a link to nothing: refused, and nothing made where it points")
    try! fm.removeItem(at: Store.folder)
    try! fm.moveItem(at: aside, to: Store.folder)
    umask(was)
    try? fm.removeItem(at: store.toolsURL); try! Store.save([])
}

print("profiles: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
