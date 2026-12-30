// Diagnostics (Sources/Doctor.swift, over cl_kit's Doctor and Redactor): what cl_audit says of itself in good order and in every bad one,
// that a look changes nothing at all on the disk, and that nothing which names a person, an account, a profile or a place leaves with the
// text or the JSON.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/doctor/home (Checks/run.sh sets and guards it). Fake data only: example.com
// addresses, made-up ids and keys put together here. The login item, the Dock icon apps and the app itself are stand-ins; the readings are
// written by the library as each program would. In the guard the Keychain can't be reached at all, nor the network or another program.
import AgentUsageDirect
import AgentUsageExchange
import AppKit
import AppLifecycle
@testable import audit_ui
import ClaudeAuth
import Foundation
import os
import ProfileCore
import ServiceManagement
@testable import UsageDockChecks

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/doctor/home") else { print("refusing: HOME is \(home)"); exit(2) }
guard Store.folder.path.hasPrefix(home) else { print("refusing: the data folder is outside the throwaway home"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
func off<T>(_ work: @escaping () async -> T) -> T { Uninstall.waited(work) }
@discardableResult func pump(_ seconds: TimeInterval = 10, until ok: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return ok()
}
func put(_ path: String, _ text: String = "x") {
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
}
func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
BackupPrefs.store = MemoryPrefs(); BackupPrefs.shared.reload()

/// Everything below a folder as the disk has it: names, kinds, modes, sizes, and when each was last written or changed in any way.
func disk(_ top: String = home) -> [String: String] {
    var out: [String: String] = [:]
    for p in [""] + ((try? fm.subpathsOfDirectory(atPath: top)) ?? []) {
        var st = stat()
        guard lstat(top + "/" + p, &st) == 0 else { out[p] = "?"; continue }
        out[p] = "\(st.st_mode) \(st.st_size) \(st.st_ino) \(st.st_nlink) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec) \(st.st_ctimespec.tv_sec).\(st.st_ctimespec.tv_nsec)"
    }
    return out
}

let real = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
let quick = Store.folder.deletingLastPathComponent().appendingPathComponent("cl_quick"), command = URL(fileURLWithPath: home + "/temp/n-uf-au/v2/cli")
let builtApp = URL(fileURLWithPath: home + "/Apps/cl_audit.app")
let suite = "cl-audit-doctor-\(getpid())"
CapacityPrefsStore.domain = suite
/// The Mac of these checks: `iconApps`: the profiles whose Dock icon app is there.
func mac(_ item: SMAppService.Status = .enabled, iconApps: [String] = [], app: URL = builtApp, version: String = "26.12.1", gate: LifecycleGate = LifecycleGate(), blur: Bool = false) -> Diagnostics.Mac {
    var m = Diagnostics.Mac()
    m.version = version; m.build = "7"; m.app = app; m.gate = gate; m.hidesAddresses = blur
    m.loginItem = { item }
    m.iconApps = { iconApps.map { (URL(fileURLWithPath: "/Applications/cl_audit \($0).app"), $0) } }
    m.readers = [("cl_audit", Store.folder), ("cl_quick", quick), ("agent-usage's command", command)]
    return m
}
func examine(_ m: Diagnostics.Mac = mac()) -> (report: Doctor.Report, redactor: Redactor) { off { await Diagnostics.examine(m) } }
extension Doctor.Report {
    func finding(_ name: String) -> Doctor.Finding { sections.flatMap(\.findings).first { $0.name == name } ?? .init("no finding", .failed, "\(name) isn't in the report") }
}
/// A finding is as expected: its status, and words in its detail.
func expect(_ r: Doctor.Report, _ name: String, _ status: Doctor.Status, _ words: String..., what: String, line: Int = #line) {
    let f = r.finding(name)
    check(f.name == name && f.status == status && words.allSatisfy { f.detail.contains($0) }, "\(what): \(name) is \(f.status.rawValue), \"\(f.detail)\"", line: line)
}
func save(_ list: [AccountEntry]) {
    let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
    put(Store.configURL.path, String(decoding: try! e.encode(ConfigFile(accounts: list)), as: UTF8.self))
}
func signIn(_ record: String, _ s: Seat?, organization: String = "Ann's Workshop") {
    var j: [String: Any] = ["numStartups": 3]
    if let s { j["oauthAccount"] = ["accountUuid": s.account, "organizationUuid": s.organization ?? "", "emailAddress": s.email ?? "", "organizationName": organization] }
    put(record, String(decoding: try! JSONSerialization.data(withJSONObject: j), as: UTF8.self))
}
func mark(_ change: (inout AgentMark) -> Void = { _ in }) {
    var m = AgentMark(pid: getpid(), started: Date().addingTimeInterval(-600), beat: Date(), version: "26.12.1", build: "7", path: builtApp.path, profiles: 2, failing: [], pollRange: [5, 15])
    change(&m); Agent.writeMark(m)
}

let outline: [(String, [String])] = [
    ("This cl_audit", ["Version", "macOS", "Data folder", "Writing"]), ("Background agent", ["Reading", "Last sign of life", "Login item"]),
    ("Profiles", ["Profile list", "Claude Code folders", "Account records", "Kept apart"]), ("Shared readings", ["Library", "cl_audit", "cl_quick", "agent-usage's command"]),
    ("Waiting on you", ["Helper"]), ("Backups", ["Folder", "Storage", "Originals kept for now", "Room"]), ("Dock icons", ["Icon programs", "Icon apps", "Drawn by the Dock"]), ("Other tools", ["Codex and Antigravity"])]

// MARK: 1. a Mac cl_audit was never on
do {
    let was = disk(), (r, _) = examine(mac(.notRegistered))
    check(disk() == was && !fm.fileExists(atPath: Store.folder.path) && !fm.fileExists(atPath: home + "/.claude"), "an empty home: nothing is made in it, the data folder least of all")
    check(r.app == "cl_audit" && r.version == "26.12.1" && r.sections.map(\.title) == outline.map(\.0) && r.sections.map { $0.findings.map(\.name) } == outline.map(\.1),
          "every section and finding, in order (\(r.sections.map { "\($0.title): \($0.findings.map(\.name))" }))")
    check(r.sections.flatMap(\.findings).allSatisfy { !$0.detail.isEmpty && !$0.detail.contains("\n") }, "each says something, on one line")
    expect(r, "Data folder", .note, "not made yet", what: "a first start")
    expect(r, "Reading", .note, "no profile to read", what: "a first start")
    expect(r, "Login item", .note, "not registered", what: "a first start")
    expect(r, "Profile list", .note, "no profile yet", what: "a first start")
    expect(r, "Storage", .note, "no backup yet", what: "a first start")
    expect(r, "Icon programs", .failed, "the icon apps' program and the Dock tile plug-in", what: "an app without them")
    check(r.sections.flatMap(\.findings).filter { $0.name != "Icon programs" }.allSatisfy { $0.status == .ok || $0.status == .note }, "…and nothing else is called wrong")
}

// MARK: 2. a Mac in good order
let ann = Seat(account: uuid(11), organization: uuid(21), email: "ann.lee@example.com"), bea = Seat(account: uuid(12), organization: uuid(22), email: "bea@example.com")
var work = AccountEntry(id: "studio", name: "Studio", label: "STUD", configDir: "~/.claude"), lab = AccountEntry(id: "garden", name: "Garden", label: "GARD", configDir: "~/.claude-garden")
work.seat = ann; lab.seat = bea
lab.desktop = .separate; lab.desktopDataDir = "~/Library/Application Support/Claude-garden"
lab.waiting = WaitingChoice()
save([work, lab])
signIn(home + "/.claude.json", ann); signIn(home + "/.claude-garden/.claude.json", bea, organization: "Bea and Daughters")
put(home + "/.claude/settings.json", "{}")
// (a key, made here: it is in the sign-in's file, which is never opened)
let token = "sk-" + "ant-oat01-" + String(repeating: "Ab1", count: 14)
put(home + "/.claude/.credentials.json", "{\"claudeAiOauth\":{\"accessToken\":\"\(token)\"}}")
mark()
put(Installer.iconHost(in: builtApp).path); try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Installer.iconHost(in: builtApp).path)
put(builtApp.path + "/Contents/PlugIns/\(DockTile.bundleName)/Contents/MacOS/DockTile")
put(DockTile.beatURL("garden").path)
if case .failure(let p) = WaitingOnYou.turnOn("garden", folder: WaitingOnYou.folder(lab), app: builtApp.path, claudeVersion: "2.1.400") { check(false, "the helper can be put in place (\(p))") }
/// One program's reading of a seat, as it writes it.
func share(_ owner: URL, _ s: Seat, ago: TimeInterval) {
    try! fm.createDirectory(at: owner, withIntermediateDirectories: true)
    let x = SharedReadings(owner: owner, peers: [], home: home, prefix: "test.\(getpid()).n-uf"), key = DirectCredential("made-up-\(s.account)")!
    x.identify(key, reply: try! JSONSerialization.data(withJSONObject: ["account": ["uuid": s.account, "email": s.email ?? ""], "organization": ["uuid": s.organization ?? "", "name": "Ann's Workshop"]]))
    let u = Usage(fiveHour: 20, fiveHourResets: real.addingTimeInterval(7200), weekly: 40, weeklyResets: real.addingTimeInterval(3 * 86400), fetchedAt: real.addingTimeInterval(-ago), source: UsageReader.endpointSource)
    check(off { await x.publishNow(u, seat: s, key: key.keyHash8, creditsRead: false) }, "(a reading of \(owner.lastPathComponent)'s)")
    off { await x.close() }
}
share(Store.folder, ann, ago: 60); share(Store.folder, bea, ago: 60); share(quick, ann, ago: 120)
let store = try! BackupCAS(place: BackupPrefs.placeURL)
put(home + "/live/a.jsonl", String(repeating: "line\n", count: 4000))
for i in 1...3 { try! store.ingest(tree: home + "/live", profile: "studio", id: "2026120\(i)-101010-abc\(i)", kind: .manual, createdAt: real.addingTimeInterval(Double(i - 9) * 86400)) }
let event = "{\"timestamp\":\"\(UTCInstant(real.addingTimeInterval(-5400))!.text)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":38,\"window_minutes\":300,\"resets_at\":\(Int(real.timeIntervalSince1970) + 7200)}}}}\n"
put(home + "/.codex/sessions/2026/12/23/rollout-a.jsonl", event); put(home + "/.codex/auth.json", "{}")
// (as Codex makes them: a umask of 002 would leave them open to the group, which refuses them)
for (path, mode) in [("", 0o700), ("/.codex", 0o700), ("/.codex/sessions", 0o700), ("/.codex/auth.json", 0o600)] as [(String, mode_t)] {
    check(chmod(home + path, mode) == 0, "(Codex's\(path) is the owner's alone)")
}
// (Codex's profile made and read as the agent does: its reading is kept beside cl_audit's own, under a key of this Mac's)
let tools = ToolService(owner: Store.folder, home: home, defaults: UserDefaults(suiteName: suite)!, prefix: "test.\(getpid()).n-uf", announce: {}, send: { _ in 0 })
check(off { await tools.migrateOnce() } && !off { await tools.collectDue() }.isEmpty, "(Codex's profile, made and read)")
off { await tools.close() }

do {
    let m = mac(iconApps: ["studio", "garden"]), was = disk(), (r, _) = examine(m)
    let now = disk()
    check(was.count > 40 && now == was, "a full home, \(was.count) files and folders: after a look each is as it was, to the nanosecond (\(now.filter { was[$0.key] != $0.value }.keys.sorted()) \(Set(was.keys).subtracting(now.keys)))")
    let wrong = r.sections.flatMap(\.findings).filter { $0.status == .failed || $0.status == .warning }
    check(wrong.isEmpty && r.status == .note, "nothing wrong: nothing is said to be (\(wrong))")
    expect(r, "Version", .ok, "26.12.1, build 7", what: "in good order")
    expect(r, "Data folder", .ok, what: "in good order"); expect(r, "Writing", .ok, "open", what: "in good order")
    expect(r, "Reading", .ok, "reads 2 profiles, every 5 to 15 min", what: "in good order")
    expect(r, "Last sign of life", .ok, "just now, by build 7", what: "in good order")
    expect(r, "Login item", .ok, what: "in good order")
    expect(r, "Profile list", .ok, "2 profiles", what: "in good order")
    expect(r, "Claude Code folders", .ok, what: "in good order"); expect(r, "Account records", .ok, "each names its account", what: "in good order"); expect(r, "Kept apart", .ok, what: "in good order")
    expect(r, "Library", .ok, "agent-usage \(UsageExchange.libraryVersion)", what: "in good order")
    expect(r, "cl_audit", .ok, "3 readings", "of 2 accounts", what: "its own readings, Codex's too, which is no account's")
    expect(r, "cl_quick", .ok, "1 reading", "of 1 account", what: "a peer's")
    expect(r, "agent-usage's command", .note, "none", what: "a peer that isn't here")
    expect(r, "Helper", .ok, "in place for 1 profile", what: "in good order")
    expect(r, "Folder", .ok, "in cl_audit's own folder", what: "in good order")
    expect(r, "Storage", .ok, "3 compact backups", what: "in good order")
    expect(r, "Originals kept for now", .ok, "none", what: "in good order")
    expect(r, "Room", .ok, "on the disk, the last 5 of a profile and any under 30 days kept", what: "in good order")
    expect(r, "Icon programs", .ok, "both", what: "in good order"); expect(r, "Icon apps", .ok, "2 profiles", what: "in good order"); expect(r, "Drawn by the Dock", .ok, "1 of 2 now", what: "in good order")
    expect(r, "Codex and Antigravity", .ok, "Codex: on, its usual folder, last read", what: "in good order")
    let said = r.sections.flatMap(\.findings).map(\.detail).joined(separator: "\n")
    check(![token, home, "ann", "bea@", "example.com", uuid(11), uuid(21), "Workshop", "Daughters", ".claude"].contains { said.localizedCaseInsensitiveContains($0) }, "even as it is shown, no address, id, organisation, key or path is in it")
}

// MARK: 3. everything that can be wrong
do {
    let gate = LifecycleGate()
    off { await gate.drain() }
    let r = examine(mac(.requiresApproval, iconApps: ["studio", "old"], app: URL(fileURLWithPath: home), version: "?", gate: gate)).report
    expect(r, "Version", .note, "isn't a built cl_audit", what: "run from a build folder"); expect(r, "Icon programs", .note, what: "run from a build folder")
    expect(r, "Writing", .warning, "an uninstall began", what: "the writers' gate closed")
    expect(r, "Login item", .warning, "Login Items & Extensions", what: "macOS asks first")
    expect(r, "Icon apps", .warning, "“Garden” has none", "1 that no profile wants", what: "one missing, one too many")
    expect(examine(mac(.notFound)).report, "Login item", .warning, "not found", what: "not registered")
    // the agent
    mark { $0.failing = ["studio"] }; expect(examine().report, "Reading", .warning, "didn't answer for 1 profile", what: "no answer")
    mark { $0.pausedUntil = Date().addingTimeInterval(600) }; expect(examine().report, "Reading", .warning, "paused until", what: "crashing")
    mark { $0.build = "6" }; expect(examine().report, "Last sign of life", .warning, "by build 6, and this is build 7", what: "an older agent")
    mark { $0.beat = Date().addingTimeInterval(-7300) }
    var s = examine().report
    expect(s, "Reading", .failed, "not running", what: "stopped"); expect(s, "Last sign of life", .warning, "2 h ago", what: "stopped")
    check(s.status == .failed, "the whole is as bad as its worst")
    try! fm.removeItem(at: Agent.markURL); expect(examine().report, "Last sign of life", .warning, "none yet", what: "never ran")
    mark()
    // the profiles
    var third = AccountEntry(id: "third", name: "Third", label: "3RD", configDir: "~/.claude-gone"), fourth = AccountEntry(id: "fourth", name: "Fourth", label: "4TH", configDir: "~/.claude/inside")
    third.iconHidden = true; fourth.iconHidden = true; third.desktop = .separate; third.desktopDataDir = lab.desktopDataDir
    fourth.waiting = WaitingChoice(); var quiet = lab; quiet.waiting = nil
    save([work, quiet, third, fourth]); try! fm.createDirectory(atPath: home + "/.claude/inside", withIntermediateDirectories: true)
    s = examine().report
    expect(s, "Claude Code folders", .warning, "“Third” has none here", what: "a folder that is gone")
    expect(s, "Account records", .warning, "“Fourth” has no account record", what: "nobody signed in")
    expect(s, "Kept apart", .warning, "“Studio” and “Fourth” share a Claude Code folder", "“Garden” and “Third” open the same Claude window", what: "shared")
    expect(s, "Helper", .warning, "“Fourth” has it on, but", "“Garden” has it off, and", what: "the helper and the choice differ")
    signIn(home + "/.claude/inside/.claude.json", nil); expect(examine().report, "Account records", .warning, "“Fourth” is signed out", what: "signed out")
    put(home + "/.claude/inside/.claude.json", "{\"oauthAccount\": {"); expect(examine().report, "Account records", .failed, "of “Fourth” can't be read", what: "a broken record")
    put(home + "/.claude/inside/settings.json", "{\"disableAllHooks\": true}"); expect(examine().report, "Helper", .warning, "switch such helpers off", what: "helpers off")
    try! fm.removeItem(atPath: home + "/.claude/inside")
    let list = try! Data(contentsOf: Store.configURL)
    put(Store.configURL.path, "{\"accounts\": [")
    let was = disk()
    s = examine().report
    expect(s, "Profile list", .failed, "can't be read", what: "a broken list"); check(disk() == was, "…which stays as it is, with no copy made of it")
    // one an older cl_audit wrote, which the app's own loading would tidy and save, is only read
    put(Store.configURL.path, #"{"accounts":[{"id":"old","name":"Old","configDir":"~/.claude","keptFolder":"~/.claude-kept","standby":[{"id":"a1","email":"ann.lee@example.com","configDir":"~/.x"},{"id":"a2","email":"ann.lee@example.com"}]}]}"#)
    let older = disk()
    expect(examine().report, "Profile list", .ok, "1 profile", what: "an older list"); check(disk() == older, "…and is left as it was written")
    try! list.write(to: Store.configURL)
    // backups
    let place = BackupPrefs.placeURL.path, one = "\(place)/v2/snapshots/studio/20261201-101010-abc1/manifest.json", kept = try! Data(contentsOf: URL(fileURLWithPath: one))
    try! fm.removeItem(atPath: one); expect(examine().report, "Storage", .failed, "3 compact backups; 1 can't be read", what: "a backup without its manifest"); try! kept.write(to: URL(fileURLWithPath: one))
    try! BackupRetention.setPolicy(.init(budgetBytes: 1, keepLast: 12, keepDays: 0), store)
    expect(examine().report, "Room", .note, "the last 12 of a profile", "so cl_audit offers", what: "over the budget")
    try! fm.removeItem(atPath: place + "/v2/staging")
    let before = disk()
    _ = examine()
    check(disk() == before, "a store that lacks a folder isn't mended by a look")
    put(place + "/v2/store.json", "{\"version\":3}\n"); expect(examine().report, "Storage", .warning, "newer cl_audit", what: "a newer store"); put(place + "/v2/store.json", "{\"version\":2}\n")
    BackupPrefs.shared.place = home + "/Not there"
    s = examine().report
    expect(s, "Folder", .warning, "isn't here now", what: "a picked folder on a disk that isn't connected"); check(!fm.fileExists(atPath: home + "/Not there"), "…isn't made")
    try! fm.createDirectory(atPath: home + "/Not there", withIntermediateDirectories: true); expect(examine().report, "Folder", .ok, "you picked", what: "a picked folder")
    BackupPrefs.shared.place = ""; try! fm.removeItem(atPath: home + "/Not there")
    // the data folder itself
    let away = Store.folder.path + "-away"
    try! fm.moveItem(atPath: Store.folder.path, toPath: away)
    put(Store.folder.path); expect(examine().report, "Data folder", .failed, "no folder", what: "a file in its place"); try! fm.removeItem(at: Store.folder)
    try! fm.createSymbolicLink(atPath: Store.folder.path, withDestinationPath: away); expect(examine().report, "Data folder", .warning, "a link", what: "a link"); try! fm.removeItem(at: Store.folder)
    expect(examine().report, "Data folder", .note, "not made yet", what: "moved away meanwhile"); check(!fm.fileExists(atPath: Store.folder.path), "…and it isn't made again")
    try! fm.moveItem(atPath: away, toPath: Store.folder.path)
}

// MARK: 4. what leaves
/// Names a person may give a profile: plain ones, and ones that are or hold what the kit takes out first.
let key = "ghp" + "_" + String(repeating: "aB3", count: 12)
let names = ["Zoë's Bakery", "Зоряна", "Ann ann.smith@example.com", "carol@example.com", "Q", "Team \(uuid(33)) North", "Old \(key) box", "In \(home)/Projects/Falcon", "a.b*(c", "Two\nlines here",
             "token: hunter-two", "  Padded  ", "“Quoted”", "key", "Garden", "Garden Party"]
let organizations = ["Ann's Workshop", "Bakery & Sons (Kyiv) Ltd", "Falcon Group"]
/// What must not be in a report that left: as given, whatever case. The words of the names above that name something on their own too.
let secrets = [home, NSUserName(), NSFullUserName(), token, key, "ann.smith", "carol", "ann.lee", "bea@", "example.com", "Zoë", "Bakery", "Зоряна", "Smith@", "North", "Projects/Falcon", "a.b*(c", "Two lines", "hunter",
               "Padded", "Quoted", "Garden", "Party", "Workshop", "Kyiv", "Falcon Group", "kestrel", "STANDBY"] + (11...33).map(uuid)
do {
    let entries = names.enumerated().map { i, n -> AccountEntry in
        var e = AccountEntry(id: "kestrel-\(i)", name: n, label: "LAB\(i)", configDir: i % 2 == 0 ? "~/.claude-p\(i)" : "~/.claude-gone-\(i)")
        e.seat = Seat(account: uuid(12 + i % 8), organization: uuid(22), email: i == 0 ? "ann.lee@example.com" : "bea@example.com")
        e.standby = [StandbyAccount(email: "standby\(i)@example.com", seat: Seat(account: uuid(30), organization: uuid(31), email: nil))]
        e.waiting = WaitingChoice()
        if i % 2 == 0 {
            if i % 4 == 0 { signIn(home + "/.claude-p\(i)/.claude.json", e.seat, organization: organizations[i / 4 % 3]) } else { put(home + "/.claude-p\(i)/.claude.json", "{") }
            put(home + "/.claude-p\(i)/.credentials.json", "{\"claudeAiOauth\":{\"accessToken\":\"\(token)\"}}")
        }
        return e
    }
    save(entries)
    let was = disk(), m = mac(iconApps: []), (found, redactor) = examine(m)
    check(disk() == was, "(…only read, with these profiles too)")
    let raw = found.sections.flatMap(\.findings).map(\.detail).joined(separator: "\n")
    check(["“Zoë's Bakery”", "“Зоряна”", "“Q”", "“a.b*(c”", "“Two lines here”", "“Garden Party”"].allSatisfy(raw.contains), "on the sheet the profiles go by their names")
    // …and what no finding says today: every one of them in the middle of a sentence, after a colon and in a finding's own name
    var worst = found
    worst.sections.append(.init("Planted for \(names[0])", (names + organizations + ["ann.lee@example.com", uuid(11), token, "Bearer \(token)", home + "/.claude-p0/settings.json", NSUserName(), "standby3@example.com", "kestrel-4"]).enumerated().map { i, s in
        .init("what \(s.replacingOccurrences(of: "\n", with: " ")) is", .warning, "it says “\(s.replacingOccurrences(of: "\n", with: " "))”, then \(s.replacingOccurrences(of: "\n", with: " ")) once more")
    }))
    worst.system += " on \(NSUserName())'s Mac"
    func left(_ text: String) -> [String] { secrets.filter { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) } }
    func strings(_ j: Any) -> [String] { (j as? String).map { [$0] } ?? (j as? [Any])?.flatMap(strings) ?? (j as? [String: Any])?.flatMap { [$0.key] + strings($0.value) } ?? [] }
    for (what, report) in [("the report", found), ("one with everything planted in it", worst)] {
        let text = report.export(redactor), json = try! report.exportJSON(redactor)
        let decoded = strings(try! JSONSerialization.jsonObject(with: json)).joined(separator: "\n")
        check(left(text).isEmpty, "\(what) as text: nothing that names anyone is left (\(left(text)))")
        check(left(String(decoding: json, as: UTF8.self)).isEmpty && left(decoded).isEmpty, "\(what) as JSON: nor there, as it is written or as it is read (\(left(decoded)))")
        check(!text.contains("“Q”") && !decoded.contains("“Q”"), "\(what): a name of one letter is taken out too")
        check(text.contains("<name>") && text.contains("[failed] Account records: ") && decoded.contains("Account records") && decoded.contains("warning"), "\(what): …and what was found still reads")
    }
    // the look at it sees: with only the kit's own rules the names are there
    let plain = Redactor(home: home, user: NSUserName())
    check(!left(worst.export(plain)).isEmpty && left(worst.export(plain)).contains("Зоряна"), "without the names given to it, the same look finds them")
    check(!left(raw).isEmpty, "…as it does on the sheet")
    // Show emails off: a name that is an address isn't on the sheet either
    let hidden = examine(mac(iconApps: [], blur: true)).report.sections.flatMap(\.findings).map(\.detail).joined()
    check(!hidden.contains("carol@example.com") && raw.contains("carol@example.com"), "Show emails off: the sheet hides a name that is an address")
    // a name that the redactor's own words hold changes nothing for the worse
    check(Diagnostics.redactor(home: home, names: ["address", "Ann <address>", "", " ", "~"]).redact("Ann ann@example.com, address") != "Ann ann@example.com, address", "odd names do no harm")
}

// MARK: 4b. a look that was given up
do {
    let m = mac()
    let (report, redactor) = off { () -> (Doctor.Report, Redactor) in
        await Task { () -> (Doctor.Report, Redactor) in
            withUnsafeCurrentTask { $0?.cancel() }
            return await Diagnostics.examine(m)
        }.value
    }
    // ("Writing" asks the gate alone and reads nothing)
    let looked = report.sections.flatMap(\.findings).filter { $0.name != "Writing" && !($0.status == .note && $0.detail.isEmpty) }
    check(!report.sections.isEmpty && looked.isEmpty, "given up: no look reads on (\(looked.map(\.name)))")
    check(redactor.names.isEmpty && !examine().redactor.names.isEmpty, "…nor are the records read for the redactor")
}

// MARK: 4c. the Codex and Antigravity profiles: where each stands, and nothing that names a person or a place
do {
    let store = ToolProfilesStore(baseFolder: Store.folder), kept = try! Data(contentsOf: store.toolsURL)
    let mine = home + "/Kestrel Work/codex", outside = "/Volumes/Falcon Drive/agy"
    try! store.save(ToolProfilesDocument(profiles: [
        ToolProfileEntry(id: "tool-kestrel", provider: .codex, name: "Zoë's Codex", label: "ZOE", folder: home + "/.codex"),
        ToolProfileEntry(id: "tool-falcon", provider: .codex, name: "Falcon", label: "FLC", folder: mine),
        ToolProfileEntry(id: "tool-bakery", provider: .antigravity, name: "Bakery", label: "BKR", folder: outside),
        ToolProfileEntry(id: "tool-quoted", provider: .antigravity, name: "Quoted", label: "QTD", enabled: false, folder: home, probeConsent: true),
        ToolProfileEntry(id: "tool-party", provider: .unsupported("zeta-ai"), name: "Party", label: "PTY")]))
    try! store.saveStatus(ToolStatusRecord(profileID: "tool-falcon", provider: .codex, state: "error", updatedAt: Date().addingTimeInterval(-7300),
                                           problem: "can't read \(mine)/sessions", cachedSeatKey: "local-0123456789abcdef"))
    let was = disk(), f = examine().report.finding("Codex and Antigravity")
    check(disk() == was, "(…only read)")
    let expected = ["Codex: on, its usual folder, never read", "Codex 2: on, another folder in your home, last read 2 h ago, the last try failed",
                    "Antigravity: on, a folder outside your home, agy not allowed, never read", "Antigravity 2: off, its usual folder, agy allowed, never read",
                    "A program this version doesn't know: on, no folder, not read by this version"].joined(separator: "; ")
    check(f.status == .warning && f.detail == expected, "each profile by its program, its folder by where it is (\(f.status.rawValue): \(f.detail))")
    let named = [home, "/Volumes", "Zoë", "Falcon", "Bakery", "Quoted", "Party", "Kestrel", "tool-", "local-0123", "sessions", "zeta"]
    check(!named.contains { f.detail.localizedCaseInsensitiveContains($0) }, "no name, id, path, key or reading's words (\(named.filter { f.detail.localizedCaseInsensitiveContains($0) }))")
    put(store.toolsURL.path, "{")
    expect(examine().report, "Codex and Antigravity", .failed, "tools.json is there and can't be read", what: "a broken tools.json")
    try! kept.write(to: store.toolsURL)
}

// MARK: 5. the sheet's run
MainActor.assumeIsolated {
    let run = DiagnosticsRun { mac(iconApps: []) }
    check(run.text == nil && (try? run.json()) == .some(nil) && DoctorValue(run) == DoctorValue(sections: [], checked: nil, running: false, problem: nil), "before the first look there is nothing to show, copy or save")
    run.start(); run.start()
    check(run.running && DoctorValue(run).running, "looking")
    check(pump { run.report != nil } && !run.running, "one look at a time, and it ends")
    let v = DoctorValue(run)
    check(v.sections.map(\.title) == outline.map(\.0) && v.checked != nil && v.summary.status == .failed, "the sheet has every section, when it was looked at, and the worst of it (\(v.summary.words))")
    check(run.text?.contains("<name>") == true && !secrets.contains { !$0.isEmpty && run.text!.localizedCaseInsensitiveContains($0) }, "what is copied is the redacted text")
    let file = URL(fileURLWithPath: home + "/out/d.json")
    run.save(to: file)
    check(run.problem?.hasPrefix("The file couldn't be saved: ") == true && !run.problem!.contains(home) && !fm.fileExists(atPath: file.path), "a file that can't be written is said (\(run.problem ?? "-"))")
    try! fm.createDirectory(atPath: home + "/out", withIntermediateDirectories: true)
    run.save(to: file)
    let written = (try? Data(contentsOf: file)) ?? Data()
    check(run.problem == nil && (try? run.json()) == written && (try? JSONSerialization.jsonObject(with: written)) is [String: Any] && !secrets.contains { !$0.isEmpty && String(decoding: written, as: UTF8.self).localizedCaseInsensitiveContains($0) },
          "saved: the redacted JSON, whole")
    weak var gone: DiagnosticsRun?
    var look: Task<Void, Never>?
    do { let r = DiagnosticsRun { mac() }; r.start(); look = r.looking; gone = r }
    check(gone == nil, "a sheet closed while it looks keeps nothing")
    check(look?.isCancelled == true, "…and its look is cancelled")
    check(DiagnosticsUI.shared.show == false, "(it isn't open)")
    DashboardSettings().actions.diagnostics()
    check(DiagnosticsUI.shared.show, "About ▸ Diagnostics… opens it")
    DiagnosticsUI.shared.show = false
}
UserDefaults.standard.removePersistentDomain(forName: suite)

print(failed == 0 ? "doctor: \(passed) checks passed" : "doctor: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
