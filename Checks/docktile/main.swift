// Dock tile plug-in checks (DockTile/Plugin.swift): what the plug-in's entry points reach, and that nothing it reads can make
// it trap. The Dock runs every third-party Dock tile plug-in in one shared process (com.apple.dock.external.extra), so a
// stray read there would run in the Dock, and a crash would take the other apps' tiles down with it.
//
// Each scenario runs the plug-in in a child of this suite, under a sandbox that kills the child (SIGKILL) the moment it reads
// a sign-in (the profile's folder, ~/.claude, ~/.claude.json, the Claude app's folder), touches the Keychain (its files, or
// asks securityd), starts any program (the Keychain tool, claude), opens a network connection, or reads a standby account's
// record. Its entry points run there as the Dock runs them: loaded with a tile, the agent's notice, the profiles' notice,
// the apps' notice, the timer, released; then the same with a broken record, absurd numbers, a broken or empty profile list,
// no bundle, and an update to another build (it leaves, so the Dock loads the new one). Three tripwire scenarios prove the
// sandbox is armed: they do read a sign-in, start a program and read a standby record, and must be killed.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/docktile/home (Checks/run.sh sets and guards it). Fake data
// only: example.com addresses, made-up sign-in files in the throwaway home. The real home's sign-in paths are named in the
// sandbox only as more tripwires; nothing here reads them, opens an app, the Dock or Terminal, or touches the Keychain.
// The suite's own saves tell no running cl_audit (Store.announce silenced). The children post the plug-in's notices
// themselves, under names of the run's own (CL_AUDIT_NOTICE_PREFIX=test.<pid>., NoticeNames): the Mac's cl_audit and the Dock's
// real tiles listen for others. Without such a prefix nothing here runs.

import AddressPrivacy
import AppKit
@testable import audit_ui
import CLUI
import ProfileCore

setbuf(stdout, nil)
// a throwaway home: no running cl_audit or agent is told (a distributed notice isn't home-scoped; a check build stops if unset)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/docktile/home"), expand("~") == home else { print("refusing: HOME is \(home)"); exit(2) }
// every notice this suite and its children post or hear, and every other between cl_audit's processes: none under a shipped name
let notices = [Store.changed, Store.statusChanged, Installer.appsChangedNote, Installer.refreshAllNote, Installer.openSettingsNote, Installer.iconQuitNote,
               Installer.quietQuitNote, Installer.openDashboardNote, Installer.authReturnNote, Installer.openSwitchNote, ClQuick.openNote,
               DockTile.windowNote, DockTile.menuNote, DockTile.iconNote, DockTile.iconStartedNote, Agent.actionsChangedNote, DetailsController.panelOpened, CapacityBarItem.changeNote,
               Notification.Name(AddressSettings.changeNote), SharedReadings.changed].map(\.rawValue)
guard notices.allSatisfy({ $0.hasPrefix("test.") }) else {
    print("refusing: its notices would reach the cl_audit running on this Mac (\(notices.filter { !$0.hasPrefix("test.") }.joined(separator: ", "))). Checks/run.sh docktile sets CL_AUDIT_NOTICE_PREFIX")
    exit(2)
}
let fm = FileManager.default
let args = CommandLine.arguments
let id = "dt1", standbyID = "k9"
// a Dock icon copy as Installer.install lays it out: the app, its plug-in in PlugIns
let app = URL(fileURLWithPath: home).appendingPathComponent("cl_audit Dock.app")
let bundle = app.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)")
let profileDir = "\(home)/profile-dt1"

func put(_ path: String, _ text: String) {
    try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    fm.createFile(atPath: path, contents: Data(text.utf8))
}
/// The copy's two Info.plists: the plug-in's (its profile, build and class) and the app's (its build), each as an install
/// writes them.
func plugInfo(build: String, appBuild: String? = nil) {
    let p: NSDictionary = ["CFBundleIdentifier": "local.usage-n-uf.check.docktile", "UsageAccountID": id, "UsageBuild": build,
                           "NSPrincipalClass": DockTile.className(id, build: build)]
    try? fm.createDirectory(at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try? p.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
    try? (["UsageAccountID": id, "UsageBuild": appBuild ?? build] as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"))
}

// ============ the child: one scenario in the sandbox ============
if args.count >= 3, args[1] == "--child" {
    let scenario = args[2]
    switch scenario {
    case "trip-signin": _ = try? Data(contentsOf: URL(fileURLWithPath: "\(profileDir)/.credentials.json")); print("not killed"); exit(4)
    case "trip-stat": _ = try? fm.attributesOfItem(atPath: "\(home)/.claude/.credentials.json"); print("not killed"); exit(4)
    case "trip-run": let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/true"); try? p.run(); p.waitUntilExit(); print("not killed"); exit(4)
    case "trip-standby": _ = Store.status(standbyID); print("not killed"); exit(4)
    default: break
    }
    _ = NSApplication.shared
    // loaded as the Dock loads a copy: its load-time function with its executable's path registers the copy's class, which
    // is then the one made (no bundle: nothing registered, the plug-in's own class)
    var p = DockTilePlugIn()
    if scenario != "no-bundle" {
        docktileLoaded(bundle.appendingPathComponent("Contents/MacOS/DockTile").path)
        guard let cls = NSClassFromString(DockTile.className(id, build: "b1")) as? NSObject.Type, cls != DockTilePlugIn.self,
              let made = cls.init() as? DockTilePlugIn,
              DockTilePlugIn.profileID == id, DockTilePlugIn.loadedBuild == "b1" else { print("no class"); exit(5) }
        p = made
    }
    p.setDockTile(NSApp.dockTile)
    let dn = DistributedNotificationCenter.default()
    if scenario == "burst" {
        // a storm of profile notices: one redraw for it
        for _ in 0..<20 { dn.postNotificationName(Store.changed, object: nil, userInfo: nil, deliverImmediately: true) }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        p.setDockTile(nil)
        print("done burst"); exit(0)
    }
    for n in [Store.statusChanged, Store.changed, Installer.appsChangedNote, DockTile.windowNote] {
        dn.postNotificationName(n, object: n == Store.statusChanged || n == DockTile.windowNote ? id : nil, userInfo: nil, deliverImmediately: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    }
    // another profile's window notice: not this tile's (no draw; the heartbeat's count says so)
    dn.postNotificationName(DockTile.windowNote, object: "other", userInfo: nil, deliverImmediately: true)
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    p.redraw("timer")
    if scenario == "update" {
        // an update replaced the copy: seen, then still there 10 s later, the plug-in leaves (its own redraw at 11 s)
        plugInfo(build: "b2")
        p.redraw("timer")
        RunLoop.main.run(until: Date().addingTimeInterval(12))
        print("still here"); exit(3)
    }
    if scenario == "half-install" {
        // an install half done: the plug-in's Info.plist says b2, the app's not yet: it stays
        plugInfo(build: "b2", appBuild: "b1")
        p.redraw("timer")
        RunLoop.main.run(until: Date().addingTimeInterval(12))
        p.redraw("timer")
    }
    if scenario == "menu" {
        // the Dock asks for the menu, then a click on Open Claude window: a notice to the agent, nothing started here
        var heard: [String] = []
        let o = dn.addObserver(forName: DockTile.menuNote, object: nil, queue: .main) { heard.append($0.object as? String ?? "?") }
        // the menu given to the Dock is the one the plug-in keeps, and it outlives the call (the Dock's process clicks it later)
        weak var given: NSMenu?
        autoreleasepool { given = p.dockMenu() }
        print(given != nil && given === p.shownMenu ? "menu kept" : "menu lost")
        guard let m = p.dockMenu() else { print("no menu"); exit(6) }
        print(m === p.shownMenu ? "menu replaced" : "menu not replaced")
        // every item, the Claude window submenu's too
        func all(_ m: NSMenu) -> [NSMenuItem] { m.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) } }
        let tags = all(m).map(\.tag)
        print(Set(tags).count == tags.count && !tags.contains(0) ? "tags unique" : "tags not unique: \(tags)")
        print(all(m).contains { $0.view != nil } ? "item views" : "plain titles")
        let titles = all(m).map(\.title)
        print("menu: \(titles.joined(separator: " | "))")
        let window = m.items.first { $0.title == "Claude window" }?.submenu
        if let open = window?.items.first(where: { $0.title == "Open" }) { p.picked(open) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        dn.removeObserver(o)
        print("heard: \(heard.joined(separator: ","))")
    }
    p.setDockTile(nil)
    print("done \(scenario)")
    exit(0)
}

// ============ the parent: the throwaway home, the sandbox, the scenarios ============
// a throwaway home: its saves tell no running cl_audit or agent (they read the real file)
Store.announce = {}; Store.announceStatus = { _ in }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
// the notices' names (NoticeNames): the shipped ones unless a run gives a whole prefix of its own, and the shared readings' by its own
check(["", "test", ".", ".test.", "te st.", "test/..", "té.", String(repeating: "a", count: 64) + "."].allSatisfy { NoticeNames.checked($0) == "local." }
      && NoticeNames.checked(nil) == "local." && NoticeNames.shipped == "local.", "no prefix, or one that is none: the shipped names")
check(NoticeNames.checked("test.12.") == "test.12." && NoticeNames.prefix == NoticeNames.checked(ProcessInfo.processInfo.environment["CL_AUDIT_NOTICE_PREFIX"])
      && NoticeNames.prefix != NoticeNames.shipped, "a run's prefix is taken as it is")
check(Store.statusChanged.rawValue == NoticeNames.prefix + "usage-n-uf.status-changed" && Store.changed.rawValue == NoticeNames.prefix + "usage-n-uf.config-changed"
      && SharedReadings.changed.rawValue == NoticeNames.exchangePrefix + "n-uf.agent-usage.changed", "after the prefix, the names as shipped (the contract's: docs/contract)")
check(Set(notices).count == notices.count, "every notice has a name of its own")
// what a Dock icon app tells the agent of a click (IconAsk): it comes out as it went in, and nothing else is taken for one
check(IconAsk.allCases.allSatisfy { a in IconAsk.parse(a.object("work-2")).map { $0.ask == a && $0.id == "work-2" } == true }
      && IconAsk.parse("click:a:b").map { $0.ask == .click && $0.id == "a:b" } == true, "a click, a double-click and a long press each arrive with their profile")
check(["", "click", "click:", "quit:work", ":work", "Click:work"].allSatisfy { IconAsk.parse($0) == nil } && IconAsk.parse(nil) == nil && IconAsk.parse(3) == nil, "…and any other word is no ask")
let now = Date()
let ann = Seat(account: "00000000-0000-4000-8000-000000000001", organization: "00000000-0000-4000-8000-0000000000d1", email: "ann@example.com")
var e = AccountEntry(id: id, name: "Dock", label: "DOCK", configDir: profileDir); e.seat = ann
e.standby = [StandbyAccount(email: "bob@example.com", id: standbyID)]
func saveProfiles() { try! Store.save([e]) }
func record(five: Double? = 12, week: Double? = 40, fiveIn: TimeInterval = 3600, weekIn: TimeInterval = 2 * 86400) -> StatusRecord {
    var s = StatusRecord(state: "ok"); s.loginEmail = ann.email; s.expectedEmail = ann.email; s.fiveHour = five; s.weekly = week
    s.fiveHourResets = now.addingTimeInterval(fiveIn); s.weeklyResets = now.addingTimeInterval(weekIn)
    s.updatedAt = now.addingTimeInterval(-60); s.source = "Anthropic"
    s.resolved = AccountResolver.resolve(e, among: [e], app: .unknown, code: ann, loginEmail: ann.email, names: [:], now: now)
    return s
}
saveProfiles()
// the sign-ins and the standby record the plug-in must never read (sample contents)
put("\(profileDir)/.credentials.json", #"{"sample":"not a real sign-in"}"#)
put("\(profileDir)/.claude.json", #"{"oauthAccount":{"emailAddress":"ann@example.com"}}"#)
put("\(home)/.claude.json", #"{"oauthAccount":{"emailAddress":"ann@example.com"}}"#)
put("\(home)/.claude/.credentials.json", #"{"sample":"not a real sign-in"}"#)
put("\(home)/Library/Application Support/Claude/config.json", "{}")
put("\(home)/Library/Keychains/login.keychain-db", "sample")
_ = Store.writeStatus(standbyID, record(week: 77))
put(Store.statusFolder.appendingPathComponent("\(standbyID).prev").path, "{}")

let real = String(cString: getpwuid(getuid())!.pointee.pw_dir)
func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
// the sign-ins: not even looked at (no stat, no extended attributes), never written
var signIns = ["(subpath \(q(profileDir)))", "(subpath \"/Library/Keychains\")"]
for h in [home, real] {
    signIns += ["(subpath \(q("\(h)/.claude")))", "(literal \(q("\(h)/.claude.json")))",
                "(subpath \(q("\(h)/Library/Application Support/Claude")))", "(subpath \(q("\(h)/Library/Keychains")))"]
}
// the agent's records: only the profile's own is read (the last matching rule wins), none written
let profile = """
(version 1)
(allow default)
(deny file-read-data file-read-metadata file-read-xattr file-write* \(signIns.joined(separator: " ")) (with send-signal SIGKILL))
(deny file-read-data file-write* (subpath \(q(Store.statusFolder.path))) (with send-signal SIGKILL))
(allow file-read-data (literal \(q(Store.statusFolder.appendingPathComponent("\(id).json").path))))
(deny process-fork (with send-signal SIGKILL))
(deny network-outbound (remote ip) (with send-signal SIGKILL))
(deny mach-lookup (global-name "com.apple.securityd") (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc")
      (global-name "com.apple.secd") (with send-signal SIGKILL))
"""
let profileURL = URL(fileURLWithPath: home).appendingPathComponent("tripwires.sb")
try! profile.write(to: profileURL, atomically: true, encoding: .utf8)

/// One scenario in the sandbox: how it ended (exit code, or the signal that ended it) and what it printed. A trap's own
/// words (its standard error) are printed here, so a failure says where.
func child(_ scenario: String, prepare: () -> Void = {}) -> (code: Int32, signal: Bool, out: String) {
    // a fresh log and heartbeat (the agent's word on the window, in the same folder, stays)
    for u in [DockTile.logURL(id), DockTile.beatURL(id), DockTile.logURL(id).appendingPathExtension("1")] { try? fm.removeItem(at: u) }
    prepare()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    p.arguments = ["-f", profileURL.path, Bundle.main.executablePath!, "--child", scenario]
    let errURL = URL(fileURLWithPath: home).appendingPathComponent("child-\(scenario).err")
    fm.createFile(atPath: errURL.path, contents: nil)
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = try? FileHandle(forWritingTo: errURL)
    try! p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let signal = p.terminationReason == .uncaughtSignal
    if signal, p.terminationStatus != SIGKILL, let err = try? String(contentsOf: errURL, encoding: .utf8) {
        print("  \(scenario) ended by signal \(p.terminationStatus): " + err.split(separator: "\n").filter { $0.contains("error") || $0.contains("Fatal") }.prefix(3).joined(separator: " | "))
    }
    return (p.terminationStatus, signal, String(decoding: data, as: UTF8.self))
}
func log() -> String { (try? String(contentsOf: DockTile.logURL(id), encoding: .utf8)) ?? "" }
func beat() -> String { (try? String(contentsOf: DockTile.beatURL(id), encoding: .utf8)) ?? "" }
/// Ended by itself, normally (not killed by a tripwire, not trapped).
func clean(_ r: (code: Int32, signal: Bool, out: String), _ scenario: String) -> Bool {
    !r.signal && r.code == 0 && r.out.contains("done \(scenario)")
}

// the tripwires are armed: a sign-in read or looked at, a program started, a standby record read each end the child at once
for t in ["trip-signin", "trip-stat", "trip-run", "trip-standby"] {
    let r = child(t)
    check(r.signal && r.code == SIGKILL && !r.out.contains("not killed"), "tripwire \(t): the sandbox kills the child (got \(r.code), signal \(r.signal))")
}

// 1. a good record: every entry point runs, none trips a wire; the heartbeat and the log say each draw
plugInfo(build: "b1")
_ = Store.writeStatus(id, record())
let good = child("draw"), goodLog = log()
check(clean(good, "draw"), "a good record: the plug-in ran every entry point and ended normally (got \(good.code), signal \(good.signal))")
check(goodLog.contains("loaded build b1 in ") && goodLog.contains("drew (load) #1: numbers") && goodLog.contains("drew (record)")
      && goodLog.contains("drew (profiles)") && goodLog.contains("drew (apps)") && goodLog.contains("drew (timer)") && goodLog.contains("released"),
      "the log: loaded, drawn on load, on the agent's notice, the profiles' and the apps' notice, the timer; released")
// …from a record only its owner can read (0600), as every one is written now, and one an earlier version left 0644 once it is tightened
do {
    let path = Store.statusFolder.appendingPathComponent("\(id).json").path
    func mode() -> Int { var st = stat(); return lstat(path, &st) == 0 ? Int(st.st_mode & 0o7777) : -1 }
    check(mode() == 0o600, "the record it drew from is its owner's only (\(String(mode(), radix: 8)))")
    chmod(path, 0o644)
    Store.tightenStatus()
    let tight = child("draw")
    check(mode() == 0o600 && clean(tight, "draw") && log().contains("drew (load) #1: numbers"), "an earlier version's record made 0600: the tile draws its numbers all the same")
    let reader = Process(), pipe = Pipe()
    reader.executableURL = URL(fileURLWithPath: "/bin/cat"); reader.arguments = [path]; reader.standardOutput = pipe
    try! reader.run()
    let said = pipe.fileHandleForReading.readDataToEndOfFile()
    reader.waitUntilExit()
    check(reader.terminationStatus == 0 && said == fm.contents(atPath: path) && !said.isEmpty, "…and so does a script of this user's read it")
}
check(goodLog.contains("drew (window)") && !goodLog.contains("· window"), "the agent's window notice redraws it; no word on the window: no open dot")
check(beat().contains("build b1") && beat().contains("draw 6"), "the heartbeat: written on each draw, with the build (\(beat()))")
check(!goodLog.contains("@") && !beat().contains("@"), "no address in the plug-in's log or heartbeat")
check(DockTile.plainID("café") == "café" && DockTile.plainID("привет-2") == "привет-2" && DockTile.plainID("a_b-c") == "a_b-c"
      && [String(repeating: "é", count: 101), "", ".hidden", "../x", "a/b", "a\u{0}b", "a\nb"].allSatisfy { DockTile.plainID($0) == nil }
      && DockTile.className("café", build: "b1").allSatisfy { $0.isASCII },
      "profile ids: any letters (as Store.newID makes them), never a folder step, a hidden name, a control character or >200 bytes")
let stamp = DockTile.lastBeat(id)
check(stamp.map { abs($0.timeIntervalSinceNow) < 60 } == true && DockTile.lastBeat("nobody") == nil, "lastBeat: the heartbeat's time; none for another profile")

// a storm of notices is one redraw (the Dock's process never redraws per notice)
let burst = child("burst")
let burstDraws = log().components(separatedBy: "\n").filter { $0.contains("drew (profiles)") }.count
check(clean(burst, "burst") && burstDraws == 1, "20 profile notices at once: one redraw (got \(burstDraws))")

// 2. nothing it reads makes it trap: a broken record, absurd numbers, a broken or empty profile list, no bundle
put(Store.statusFolder.appendingPathComponent("\(id).json").path, "{ not json")
let broken = child("bad-record")
check(clean(broken, "bad-record") && log().contains("drew (load) #1: no numbers"), "a broken record: the blank face, no trap")
_ = Store.writeStatus(id, record(five: 1e300, week: -1e300, fiveIn: 1e300, weekIn: -1e300))
let absurd = child("absurd")
check(clean(absurd, "absurd") && log().contains("drew (load) #1: no numbers"),
      "absurd numbers and resets: left out as not read (StatusCodec.drawable), no trap (got \(absurd.code), signal \(absurd.signal))")
_ = Store.writeStatus(id, record(five: 1e300, week: 40, fiveIn: 3600, weekIn: 2 * 86400))
let fullAbsurd = child("absurd-five")
check(clean(fullAbsurd, "absurd-five") && log().contains("drew (load) #1: numbers"),
      "an absurd 5-hour percent beside a good week: the week drawn, no trap (got \(fullAbsurd.code), signal \(fullAbsurd.signal))")
_ = Store.writeStatus(id, record(five: 100, week: 100))
let full = child("full")
check(clean(full, "full") && log().contains("drew (load) #1: numbers"), "both limits full: the countdown face, no trap")
put(Store.configURL.path, "{ not json")
let badList = child("bad-profiles")
check(clean(badList, "bad-profiles") && log().contains("drew (load) #1: no numbers"), "a broken profile list: the unknown face, no trap")
try? fm.removeItem(at: Store.configURL)
try! Store.save([])
let gone = child("gone-profile")
check(clean(gone, "gone-profile") && log().contains("drew (load) #1: no numbers"), "its profile gone from the list: the unknown face, no trap")
try? fm.removeItem(at: Store.configURL)
saveProfiles()
_ = Store.writeStatus(id, record())
let noBundle = child("no-bundle")
check(clean(noBundle, "no-bundle") && log().isEmpty && beat().isEmpty, "no bundle (no profile id): nothing drawn or written, no trap")
var huge = e; huge.pollMinutes = .max
try! JSONEncoder().encode(ConfigFile(accounts: [huge])).write(to: Store.configURL)
let poll = child("poll")
check(clean(poll, "poll") && log().contains("drew (load) #1: numbers"), "an absurd read interval in the profile list: drawn, no overflow")
saveProfiles()
// a FIFO where the record or the log is: never waited on (the Dock's thread would hang), drawn without it
let recordPath = Store.statusFolder.appendingPathComponent("\(id).json").path
try? fm.removeItem(atPath: recordPath); mkfifo(recordPath, 0o644)
let fifoRecord = child("fifo-record")
check(clean(fifoRecord, "fifo-record") && log().contains("drew (load) #1: no numbers"), "a FIFO for the record: no numbers, no wait")
try? fm.removeItem(atPath: recordPath)
_ = Store.writeStatus(id, record())
let fifoLog = child("fifo-log") {
    try? fm.createDirectory(at: DockTile.folder, withIntermediateDirectories: true)
    mkfifo(DockTile.logURL(id).path, 0o644)
}
check(clean(fifoLog, "fifo-log") && beat().contains("draw 6"), "a FIFO for the log: never opened, the heartbeat still written")
// the window dot: the agent's word on the profile's Claude window (DockTile.setWindowOpen), drawn when the profile shows it
DockTile.setWindowOpen(id, true)
let window = child("window")
check(clean(window, "window") && log().contains("drew (load) #1: numbers · window") && DockTile.windowOpen(id),
      "the agent says the window is open: the tile draws the open dot")
DockTile.setWindowOpen(id, false)
check(!DockTile.windowOpen(id), "the agent says it closed: no dot")
var noDot = e; noDot.windowDot = false
try! JSONEncoder().encode(ConfigFile(accounts: [noDot])).write(to: Store.configURL)
DockTile.setWindowOpen(id, true)
let windowNoDot = child("window-no-dot")
check(clean(windowNoDot, "window-no-dot") && !log().contains("· window"), "the profile shows no window dot: none drawn")
DockTile.setWindowOpen(id, false)
saveProfiles()

// 3. the agent's rule while the Dock draws the tiles (TileTracker), tick by tick (every 30 s): quit what it started once
// drawn, open a copy once in a run, then as before until a heartbeat comes back; a minute's patience after sleep
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
func facts(pinned: Bool = true, running: Bool = false, ours: Bool = false, front: Bool = false, beat: Date? = nil) -> TileTracker.Facts {
    TileTracker.Facts(pinned: pinned, running: running, ours: ours, inFront: front, lastBeat: beat)
}
/// Ticks of one profile: (seconds, its facts then) → what the tracker said at each.
func run(_ ticks: [(TimeInterval, TileTracker.Facts)], _ t: inout TileTracker) -> [TileTracker.Act] {
    ticks.map { s, f in t.tick(now: at(s)); return t.step("p", f, now: at(s)) }
}
do {
    var t = TileTracker(now: t0)
    check(run([(30, facts(running: true, ours: true, beat: at(20)))], &t) == [.quit], "drawn, the agent's app running: it quits")
    t = TileTracker(now: t0)
    check(run([(30, facts(running: true, beat: at(20))), (60, facts(running: true, ours: true, front: true, beat: at(50)))], &t) == [.none, .none],
          "drawn, but an app you started, or the agent's while it's in front: it stays")
    t = TileTracker(now: t0)
    // no tile, not running: patience for a minute and two stale ticks, then opened once; running and still none: as before
    let opened = run([(30, facts()), (60, facts()), (90, facts(running: true, ours: true)), (120, facts(running: true, ours: true)),
                      (150, facts(running: true, ours: true))], &t)
    check(opened == [.none, .openOnce, .none, .asBefore, .none], "no tile: opened once after a minute, as before a minute later (got \(opened))")
    check(t.asBefore("p"), "as before is remembered: the rules start its Dock icon app again")
    let back = run([(180, facts(running: true, ours: true, beat: at(175)))], &t)
    check(back == [.quit] && !t.asBefore("p"), "a heartbeat comes back (Dock Tiles on again): the app the agent ran quits")
    // a tile that beats only while its app runs: quit once, then none again → the app keeps running (no restart loop)
    t.ready("p", now: at(190))
    let loop = run([(220, facts(beat: at(175))), (250, facts(beat: at(175))), (280, facts(beat: at(175))), (310, facts(beat: at(175))),
                    (340, facts(running: true, ours: true, beat: at(335))), (370, facts(running: true, ours: true, beat: at(365)))], &t)
    check(loop == [.none, .none, .none, .asBefore, .none, .none] && t.asBefore("p"),
          "drawn only while running: after one quit and no tile again, it runs as before and isn't quit again (got \(loop))")
    t.forget("p")
    check(!t.asBefore("p") && run([(400, facts()), (430, facts())], &t) == [.none, .openOnce],
          "a new copy (another build): it starts over, its one open included")
    check(DockTile.agentStarted(["/x", "--no-follow"]) && !DockTile.agentStarted(["/x"])
          && !DockTile.agentStarted(["/x", "--no-follow", DockTile.startedByYou]),
          "the agent's own start: --no-follow, and not an update's restart of one you started")
    t = TileTracker(now: t0)
    // once in a run: opened, then quit (by you, or its window's rule) with still no tile: as before, not opened again
    _ = run([(30, facts()), (60, facts())], &t)
    t.ready("p", now: at(70))
    let again = run([(90, facts()), (120, facts()), (150, facts())], &t)
    check(again == [.none, .none, .asBefore], "opened once in a run: no tile after it quit means as before, never opened again (got \(again))")
    t = TileTracker(now: t0)
    // after sleep (a tick long after the last one) every heartbeat is old: a minute's patience, not a launch of every copy
    _ = run([(30, facts(beat: at(25))), (60, facts(beat: at(55)))], &t)
    let woke = run([(700, facts(beat: at(55))), (730, facts(beat: at(55))), (760, facts(beat: at(55)))], &t)
    check(woke == [.none, .none, .openOnce], "after a 10-minute gap: patience again, opened only a minute later (got \(woke))")
    t = TileTracker(now: t0)
    _ = run([(30, facts(beat: at(25)))], &t)
    t.woke(now: at(40))
    check(run([(70, facts(beat: at(-100))), (90, facts(beat: at(-100))), (100, facts(beat: at(-100)))], &t) == [.none, .none, .openOnce],
          "the wake notice: patience again from it (a minute after the wake, not after the last heartbeat)")
    t = TileTracker(now: t0)
    check(run([(30, facts(beat: at(3600))), (60, facts(beat: at(3600))), (90, facts(beat: at(3600)))], &t) == [.none, .openOnce, .none],
          "a heartbeat in the future (a clock change) counts as none")
    t = TileTracker(now: t0)
    check(run([(30, facts(pinned: false)), (60, facts(pinned: false)), (90, facts(pinned: false))], &t) == [.none, .none, .none],
          "not in the Dock: never opened for a tile")
    t = TileTracker(now: t0)
    check(run([(30, facts(running: true)), (60, facts(running: true)), (90, facts(running: true))], &t) == [.none, .none, .none],
          "an app you started, no tile: left alone")
    t = TileTracker(now: t0)
    check(run([(60, facts(beat: at(-31)))], &t) == [.none], "one stale tick after a minute isn't enough (two in a row)")
}

// 4. the Dock icon's menu (DockTileMenu): short, the profile, the Claude window and the actions (the accounts, numbers and
// states are the Dock icon's panel's); its actions are notices to the agent. The menu bar's menu (header false) lists the
// accounts under its row.
do {
    var win = e; win.claudeWindow = true
    let show = ProfileShow.of(win, raw: record(), now: now)
    let rows = DockTileMenu.rows(win, show, windowOpen: false, now: now)
    let dockItems = ["Claude Dock", "—", "Claude window ▸", "  Open", ClQuick.itemTitle, "Refresh now", "—", "Dashboard", "Profile settings…"]
    let shown = DockTileMenu.lines(rows, blur: false)
    check(shown == dockItems,
          "the Dock menu: the profile, Claude window ▸ Open, Quick chat (cl_quick, or Get cl_quick…), Refresh now, Dashboard, "
          + "Profile settings…; no account, number or status (got \(shown))")
    check(DockTileMenu.lines(rows, blur: true) == dockItems && !rows.contains { if case .address = $0 { return true }; if case .status = $0 { return true }; return false },
          "the Dock menu holds no address and no status line, whatever the setting")
    for (what, raw) in [("full", record(five: 100, week: 40)), ("none", nil)] as [(String, StatusRecord?)] {
        let l = DockTileMenu.lines(DockTileMenu.rows(win, ProfileShow.of(win, raw: raw, now: now), windowOpen: false, now: now), blur: false)
        check(l == dockItems, "the Dock menu, \(what): the same items (got \(l))")
    }
    // the menu bar's rows under its row: the accounts, then the actions
    let bar = DockTileMenu.lines(DockTileMenu.rows(win, show, windowOpen: false, header: false, now: now), blur: false)
    check(bar == ["✓ ann@example.com", "bob@example.com", "Sign in to another account…", "—",
                  "Claude window ▸", "  Open", ClQuick.itemTitle, "Refresh now", "—", "Dashboard", "Profile settings…"],
          "the menu bar's rows: the account in use ticked, the standby account, Sign in to another account…, then the actions (got \(bar))")
    let barRows = DockTileMenu.rows(win, show, windowOpen: false, header: false, now: now)
    check(barRows.contains(.address(.init(address: "bob@example.com", act: .switchTo, target: AccountEntry.switchKey(id, standbyID))))
          && barRows.contains(.address(.init(address: "ann@example.com", ticked: true))),
          "a standby account's row opens the Switch page with it; the account in use's row does nothing")
    check(DockTileMenu.lines(DockTileMenu.rows(win, show, windowOpen: true, now: now), blur: false).contains("  Show")
          && DockTileMenu.lines(DockTileMenu.rows(win, show, windowOpen: true, now: now), blur: false).contains("  Quit")
          && !DockTileMenu.lines(DockTileMenu.rows(win, show, windowOpen: true, now: now), blur: false).contains("  Quit and keep"),
          "its window open: Claude window ▸ Show, Quit (Quit and keep only in the running app's own menu)")
    var noWin = e; noWin.claudeWindow = false
    check(!DockTileMenu.lines(DockTileMenu.rows(noWin, show, windowOpen: false, now: now), blur: false).contains("Claude window ▸"),
          "no Claude window: no Claude window ▸")
    check(DockTileMenu.fit(String(repeating: "a", count: 50)).count == 40 && DockTileMenu.fit("short") == "short",
          "a longer row is cut in the middle to 40 characters")
    // the menu bar's problem line: a few fixed words for a failed read or a busy service, none of the system's own
    var troubled = record(); troubled.state = "rateLimited"; troubled.problem = "Usage service busy, retrying later"
    let troubledBar = DockTileMenu.lines(DockTileMenu.rows(win, ProfileShow.of(win, raw: troubled, now: now), windowOpen: false, header: false, now: now), blur: false)
    // (with numbers, the menu bar row's muted line under the bars says it, "Last refresh failed: …"; without any, this line)
    var bare = troubled; bare.fiveHour = nil; bare.weekly = nil
    let bareBar = DockTileMenu.lines(DockTileMenu.rows(win, ProfileShow.of(win, raw: bare, now: now), windowOpen: false, header: false, now: now), blur: false)
    check(Array(bareBar.prefix(2)) == ["✓ ann@example.com", "Usage service busy · retrying later"]
          && !troubledBar.contains("Usage service busy · retrying later") && troubledBar.first == "✓ ann@example.com"
          && DockTileMenu.lines(DockTileMenu.rows(win, ProfileShow.of(win, raw: troubled, now: now), windowOpen: false, now: now), blur: false) == dockItems,
          "the busy service with no numbers: a short grey line under the menu bar's account in use; with numbers the row's own line says it; never in the Dock menu (got \(bareBar), \(troubledBar))")
    check(DockTileMenu.problemLine(state: "failed(\"The network connection was lost.\")") == "Couldn't update · retrying"
          && ["expired", "noLogin", "denied", "unreadable", "ok", "idle"].allSatisfy { DockTileMenu.problemLine(state: $0) == nil }
          && ["Couldn't update · retrying", "Usage service busy · retrying later"].allSatisfy { $0.count <= DockTileMenu.rowCharacters },
          "the problem line: a few fixed words for a failed read or a busy service, none of the system's own; none for a sign-in state")
    // the plan ended: "No plan to read" under the account in use (in place of the busy words), never in the Dock menu
    var ended = record(five: nil, week: nil); ended.state = "noPlan"; ended.noPlanSince = now.addingTimeInterval(-86400); ended.updatedAt = nil
    let endedBar = DockTileMenu.lines(DockTileMenu.rows(win, ProfileShow.of(win, raw: ended, now: now), windowOpen: false, header: false, now: now), blur: false)
    check(DockTileMenu.problemLine(state: "noPlan") == "No plan to read" && "No plan to read".count <= DockTileMenu.rowCharacters
          && Array(endedBar.prefix(2)) == ["✓ ann@example.com", "No plan to read"]
          && !DockTileMenu.lines(DockTileMenu.rows(win, ProfileShow.of(win, raw: ended, now: now), windowOpen: false, now: now), blur: false).contains("No plan to read"),
          "the plan ended: \"No plan to read\" under the menu bar's account in use, not in the Dock menu (got \(endedBar))")
    // old numbers, said plainly (OldNumbers): how old, the time they're from and why, the same words on every surface
    check(OldNumbers.span(43) == "43 min" && OldNumbers.span(130) == "2 h 10 min" && OldNumbers.span(-5) == "0 min"
          && OldNumbers.span(599) == "9 h 59 min" && OldNumbers.span(845) == "14 h" && OldNumbers.span(1440) == "1 d"
          && OldNumbers.span(3 * 1440 + 100) == "3 d"
          && OldNumbers.age(now.addingTimeInterval(-50 * 3600), now: now) == "2 d old"
          && OldNumbers.age(now.addingTimeInterval(-43 * 60), now: now) == "43 min old"
          && OldNumbers.age(now.addingTimeInterval(-130 * 60), now: now) == "2 h 10 min old",
          "old numbers: their age in minutes, then hours and minutes")
    check(StripState.age(Date().addingTimeInterval(-130 * 60)) == "numbers 2 h 10 min old" && StripState.age(Date()) == "numbers just read",
          "the strip's age reads the same span")
    let soon = now.addingTimeInterval(110), later = now.addingTimeInterval(5 * 60)
    check(OldNumbers.reason(state: "rateLimited", nextTry: soon, now: now) == "the usage service is busy, next try in 2 min"
          && OldNumbers.reason(state: "rateLimited", nextTry: nil, now: now) == "the usage service is busy"
          && OldNumbers.reason(state: "rateLimited", nextTry: now.addingTimeInterval(-60), now: now) == "the usage service is busy"
          && OldNumbers.reason(state: "expired", nextTry: soon, now: now) == "the sign-in needs renewing"
          && OldNumbers.reason(state: "noLogin", nextTry: nil, now: now) == "no Terminal sign-in"
          && OldNumbers.reason(state: "denied", nextTry: nil, now: now) == "the sign-in can't be read yet"
          && OldNumbers.reason(state: "failed(\"offline\")", nextTry: later, now: now) == "no internet, next try in 5 min"
          && OldNumbers.reason(state: "failed(\"HTTP 500\")", nextTry: nil, now: now) == "the last read failed"
          && OldNumbers.reason(state: "ok", nextTry: later, now: now) == "next read in 5 min"
          && OldNumbers.reason(state: "ok", nextTry: nil, now: now) == nil,
          "old numbers: why, in plain words, with the next try when the agent said it")
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    let noon = utc.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 14, minute: 45))!
    let from = noon.addingTimeInterval(-43 * 60)
    check(OldNumbers.time(from, now: noon, calendar: utc) == "14:02"
          && OldNumbers.time(noon.addingTimeInterval(-2 * 86400), now: noon, calendar: utc) == "Sun 14:45"
          && OldNumbers.time(noon.addingTimeInterval(-9 * 86400), now: noon, calendar: utc) == "22 Nov 14:45"
          && OldNumbers.line(from: from, state: "rateLimited", nextTry: noon.addingTimeInterval(110), now: noon, calendar: utc)
             == "Numbers from 14:02 · the usage service is busy, next try in 2 min"
          && OldNumbers.line(from: from, state: "ok", nextTry: nil, now: noon, calendar: utc) == "Numbers from 14:02",
          "old numbers' line: the time they're from (a weekday or a date when not today), then why")
    // fresh numbers: when they were read, always ("Updated 14:02 · 12 min ago"; the badge "Updated 14:02", its age in the help)
    check(OldNumbers.ago(now, now: now) == "just now" && OldNumbers.ago(now.addingTimeInterval(-12 * 60), now: now) == "12 min ago"
          && OldNumbers.updated(from, now: noon, calendar: utc) == "Updated 14:02"
          && OldNumbers.updatedAgo(noon.addingTimeInterval(-12 * 60), now: noon, calendar: utc) == "Updated 14:33 · 12 min ago"
          && OldNumbers.updatedAgo(noon.addingTimeInterval(-20), now: noon, calendar: utc) == "Updated 14:44 · just now",
          "fresh numbers: the time read, then how long ago")
    // a refresh that failed while the numbers are recent: muted, the short reason and the next try
    check(OldNumbers.failedLine(state: "rateLimited", nextTry: soon, now: now) == "Last refresh failed: usage service busy · next try in 2 min"
          && OldNumbers.failedLine(state: "failed(\"offline\")", nextTry: nil, now: now) == "Last refresh failed: no internet"
          && OldNumbers.failedLine(state: "failed(\"HTTP 500\")", nextTry: later, now: now) == "Last refresh failed · next try in 5 min"
          && ["ok", "idle", "expired", "noLogin", "denied", "unreadable"].allSatisfy { OldNumbers.failedLine(state: $0, nextTry: soon, now: now) == nil },
          "a failed refresh: its short reason and next try; nothing for a good read or a sign-in state (the card says those)")
    // the three cases, by the tier and the last read: fresh (no line), refresh failed but recent (the muted line), old (amber)
    var fresh = record(); fresh.updatedAt = now.addingTimeInterval(-12 * 60)
    var recentFail = troubled; recentFail.updatedAt = now.addingTimeInterval(-12 * 60); recentFail.nextTry = soon
    var oldRec = troubled; oldRec.updatedAt = now.addingTimeInterval(-43 * 60); oldRec.nextTry = soon
    let oldShow = ProfileShow.of(win, raw: oldRec, now: now)
    let failLine = ProfileShow.of(win, raw: recentFail, now: now).numbersLine(now: now)
    check(ProfileShow.of(win, raw: fresh, now: now).numbersLine(now: now) == nil && ProfileShow.of(win, raw: fresh, now: now).old(now: now) == nil
          && failLine?.old == false && failLine?.text == "Last refresh failed: usage service busy · next try in 2 min"
          && ProfileShow.of(win, raw: recentFail, now: now).old(now: now) == nil
          && oldShow.numbersLine(now: now)?.old == true
          && oldShow.old(now: now)?.line.hasPrefix("Numbers from ") == true && oldShow.old(now: now)?.line.hasSuffix("the usage service is busy, next try in 2 min") == true,
          "fresh: no line; a failed refresh with recent numbers: the muted line; past the grey threshold: old, the amber line")
    let oldBar = DockTileMenu.lines(DockTileMenu.rows(win, oldShow, windowOpen: false, header: false, now: now), blur: false)
    check(!oldBar.contains("Usage service busy · retrying later") && oldBar.first == "✓ ann@example.com",
          "old numbers: no grey busy line in the menu bar's accounts (the row's amber line says it) (got \(oldBar))")
    // the record carries the agent's next try; a broken one is dropped as any time is
    var nextRec = record(); nextRec.nextTry = soon
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
    check(StatusCodec.decode(try! enc.encode(nextRec))?.nextTry.map { abs($0.timeIntervalSince(soon)) < 1 } == true
          && StatusCodec.drawable({ var r = nextRec; r.nextTry = Date(timeIntervalSince1970: 1e12); return r }()).nextTry == nil,
          "the record keeps the next try; a time past 100 years is dropped")
    // (a row with words after its address, " · Terminal": only the address is cut, its words whole, within 40)
    let termRow = DockTileMenu.AddressRow(address: "ann@example.com", suffix: " · Terminal")
    let longTerm = DockTileMenu.AddressRow(address: "a.very.long.address@subdomain.example", suffix: " · Terminal")
    check(DockTileMenu.words(termRow, blur: true) == AddressText.hidden + " · Terminal" && DockTileMenu.words(termRow, blur: false) == "ann@example.com · Terminal"
          && DockTileMenu.words(longTerm, blur: false).hasSuffix(" · Terminal") && DockTileMenu.words(longTerm, blur: false).count == DockTileMenu.rowCharacters,
          "a row with words after its address: \"hidden address\" while hidden; only the address is cut, its words whole, within 40 (got \(DockTileMenu.words(longTerm, blur: false)))")
    let noAgent = DockTileMenu.rows(win, show, windowOpen: false, agentRuns: false, now: now)
    check(DockTileMenu.lines(noAgent, blur: false) == ["Claude Dock", "—", "cl_audit's agent isn't running"]
          && !noAgent.contains { if case .action = $0 { return true }; return false },
          "no agent running: the profile, the menu says so and offers no action (none would happen)")
    // the NSMenu: every item its own tag (the submenu's too); the profile row disabled; the actions ask for their act
    let probe = NSObject()
    let m = DockTileMenu.menu(rows, light: nil, views: false, target: probe, action: Selector(("x:")))
    func all(_ m: NSMenu) -> [NSMenuItem] { m.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) } }
    let tags = all(m).map(\.tag)
    check(Set(tags).count == tags.count && !tags.contains(0), "every item, the submenu's too, its own non-zero tag (got \(tags))")
    check(!m.items[0].isEnabled && m.items.first { $0.title == "Dashboard" }?.representedObject as? String == "dashboard:\(id)"
          && !all(m).contains { $0.title.contains("@") },
          "the profile row disabled, Dashboard asking for its act, no address anywhere in the Dock menu")
    // the agent's mark (a capped read): written within three beats counts as running; none, old or in the future: not
    // (no lease file yet, as with an agent from before the lease: the mark alone says it)
    let lease = AuditIPCPath.defaultLease()
    check(lease.path.hasPrefix(home + "/") && AuditAgentLease.state(at: lease) == nil, "the agent's lease is in this suite's home, and none was ever taken")
    try? fm.removeItem(at: Agent.markURL)
    check(!DockTile.agentRuns(), "no agent mark: not running")
    func mark(_ beat: Date) { Agent.writeMark(AgentMark(pid: getpid(), started: beat, beat: beat, version: "check", build: "check", path: "/check")) }
    mark(Date())
    check(DockTile.agentRuns(), "a mark just written: running")
    mark(Date().addingTimeInterval(-200))
    check(!DockTile.agentRuns(), "a mark 200 s old (three beats are 90 s): not running")
    mark(Date().addingTimeInterval(3600))
    check(!DockTile.agentRuns(), "a mark an hour in the future: not running")
    mark(Date().addingTimeInterval(3))
    check(DockTile.agentRuns(), "a mark 3 s ahead (a small clock step): running")
    mark(Date().addingTimeInterval(SurfaceSnapshot.clockSkew + 4))
    check(!DockTile.agentRuns(), "…further ahead than any observation may be (\(Int(SurfaceSnapshot.clockSkew)) s): not running")
    var paused = AgentMark(pid: getpid(), started: Date(), beat: Date(), version: "check", build: "check", path: "/check")
    paused.pausedUntil = Date().addingTimeInterval(300)
    Agent.writeMark(paused)
    check(!DockTile.agentRuns(), "a fresh mark of an agent paused after crashes: not listening, so not running")
    // the agent's lease (AuditAgentLease): it says at once that the agent runs, and that it has ended, whatever the mark's age
    do {
        try? fm.removeItem(at: Agent.markURL)
        let taken = try! AuditAgentLease.acquire(at: lease)
        check(DockTile.agentRuns() && !fm.fileExists(atPath: Agent.markURL.path), "the lease held, with no mark at all: running, and nothing is written")
        mark(Date().addingTimeInterval(-200))
        let old = fm.contents(atPath: Agent.markURL.path)
        check(DockTile.agentRuns() && Agent.isAlive(Agent.readMark()), "the lease held, the mark 200 s old: running, for the tile and for cl_audit")
        check(fm.contents(atPath: Agent.markURL.path) == old && (fm.contents(atPath: lease.path) ?? Data([1])).isEmpty, "…with no heartbeat written: the mark as it was, the lease empty")
        Agent.writeMark(paused)
        check(!DockTile.agentRuns(), "the lease held, but the mark says paused: not running")
        mark(Date())
        check(DockTile.agentRuns() && Agent.isAlive(Agent.readMark()), "a fresh mark beside it: running")
        let asked = Date()
        taken.release()
        let runs = DockTile.agentRuns(), alive = Agent.isAlive(Agent.readMark()), took = Date().timeIntervalSince(asked)
        check(!runs && !alive && took < 1, "the lease given back, the mark still fresh: not running at once, no 90 s wait (\(took) s)")
        check(AuditAgentLease.state(at: lease) == false && Agent.health() == .stopped, "…the file stays, held by nobody, and cl_audit says stopped")
        Agent.writeMark(paused)
        var waits = false; if case .paused = Agent.health() { waits = true }
        check(!DockTile.agentRuns() && Agent.isAlive(Agent.readMark()) && waits, "an agent paused after crashes holds no lease: cl_audit still says it is paused, not stopped")
        try? fm.removeItem(at: lease)
        mark(Date())
        check(AuditAgentLease.state(at: lease) == nil && DockTile.agentRuns() && Agent.isAlive(Agent.readMark()), "no lease file again: the mark alone counts, as before")
        check(!fm.fileExists(atPath: lease.path), "…and looking for it made none")
        // anything else in its place, the mark still fresh: refused, never taken for "no lease file"
        func refuses(_ what: String, _ make: () throws -> Void) {
            do { try make() } catch { check(false, "\(what): couldn't be made (\(error))"); return }
            let state = AuditAgentLease.state(at: lease)
            check(state == false && !DockTile.agentRuns(), "\(what) in the lease's place, with a fresh mark: not running (\(String(describing: state)))")
            check((try? fm.removeItem(at: lease)) != nil, "\(what): was there until the end")
        }
        let elsewhere = URL(fileURLWithPath: "\(home)/elsewhere/agent.lease"), other = try! AuditAgentLease.acquire(at: elsewhere)
        check(AuditAgentLease.state(at: elsewhere) == true, "a lease held elsewhere")
        refuses("a link to a held lease") { try fm.createSymbolicLink(at: lease, withDestinationURL: elsewhere) }
        refuses("a link that leads nowhere") { try fm.createSymbolicLink(atPath: lease.path, withDestinationPath: "\(home)/elsewhere/none") }
        refuses("a folder") { try fm.createDirectory(at: lease, withIntermediateDirectories: false) }
        refuses("a pipe") { if mkfifo(lease.path, 0o600) != 0 { throw AuditIPCError.system("mkfifo", errno) } }
        refuses("a file nobody holds") { try Data().write(to: lease) }
        // …and the folder it is in: none is no lease file, a link to one or one that others write in is refused
        func beside(_ folder: String) -> Bool? { AuditAgentLease.state(at: URL(fileURLWithPath: "\(home)/\(folder)/agent.lease")) }
        check(beside("no-folder") == nil && !fm.fileExists(atPath: "\(home)/no-folder"), "no folder: no lease file, and none is made")
        try! fm.createSymbolicLink(atPath: "\(home)/linked", withDestinationPath: "\(home)/elsewhere")
        try! fm.createSymbolicLink(atPath: "\(home)/linked-nowhere", withDestinationPath: "\(home)/no-folder")
        check(beside("linked") == false && beside("linked-nowhere") == false, "a folder that is a link, to a held lease's or to nothing: refused")
        check(chmod("\(home)/elsewhere", 0o777) == 0 && beside("elsewhere") == false, "a folder others may write in: refused, though the lease in it is held")
        other.release()
        for f in ["linked", "linked-nowhere", "elsewhere"] { try? fm.removeItem(atPath: "\(home)/\(f)") }
        check(AuditAgentLease.state(at: lease) == nil && DockTile.agentRuns(), "all of it gone: the mark counts again")
    }
    check(DockTileMenu.parse(DockTileMenu.object(.openWindow, "dt1")).map { "\($0.0.rawValue) \($0.1)" } == "openWindow dt1"
          && DockTileMenu.parse(DockTileMenu.object(.settings, "a:b")).map { $0.1 } == "a:b"
          && DockTileMenu.parse("nonsense:dt1") == nil && DockTileMenu.parse("openWindow:") == nil && DockTileMenu.parse(nil) == nil,
          "the agent's notice: <action>:<id>, the id may hold a colon; anything else ignored")
    // a Dock icon app you started quits once left for a minute while the Dock draws the icon
    check(DockTile.quitsWhenIdle(agentStarted: false, drawn: true, inFront: false, windowShown: false, idleFor: 60)
          && !DockTile.quitsWhenIdle(agentStarted: false, drawn: true, inFront: false, windowShown: false, idleFor: 59)
          && !DockTile.quitsWhenIdle(agentStarted: true, drawn: true, inFront: false, windowShown: false, idleFor: 600)
          && !DockTile.quitsWhenIdle(agentStarted: false, drawn: false, inFront: false, windowShown: false, idleFor: 600)
          && !DockTile.quitsWhenIdle(agentStarted: false, drawn: true, inFront: true, windowShown: false, idleFor: 600)
          && !DockTile.quitsWhenIdle(agentStarted: false, drawn: true, inFront: false, windowShown: true, idleFor: 600),
          "your Dock icon app quits after a minute left alone, only while the Dock draws the icon; never the agent's, in front or showing a panel")
}
plugInfo(build: "b1")
_ = Store.writeStatus(id, record())
Agent.writeMark(AgentMark(pid: getpid(), started: Date(), beat: Date(), version: "check", build: "check", path: "/check"))
let menu = child("menu")
check(clean(menu, "menu") && menu.out.contains("menu: Claude Dock |  | Claude window | Open | \(ClQuick.itemTitle) | Refresh now |  | Dashboard | Profile settings…")
      && menu.out.contains("heard: openWindow:\(id)") && !menu.out.contains("@")
      && log().contains("menu: openWindow"),
      "the plug-in's menu in the Dock's place: the profile, Claude window ▸ Open (asking the agent), Quick chat, Refresh now, "
      + "Dashboard, Profile settings…; no account or number, no tripwire (got \(menu.out))")
check(menu.out.contains("tags unique"), "each item of the menu, the submenu's too, has its own non-zero tag (the Dock hands a click back by its tag)")
check(menu.out.contains("plain titles"), "the Dock draws the menu itself: plain titles, no item views")
check(menu.out.contains("menu kept") && menu.out.contains("menu replaced"),
      "the menu given to the Dock is the one the plug-in keeps, alive after the call (a click comes later), until the next ask")
// …and in its sandbox it sees the agent's lease: held by this program, its mark long old, then given back, its mark fresh
do {
    func mark(_ beat: Date) { Agent.writeMark(AgentMark(pid: getpid(), started: beat, beat: beat, version: "check", build: "check", path: "/check")) }
    let lease = AuditIPCPath.defaultLease(), taken = try! AuditAgentLease.acquire(at: lease)
    mark(Date().addingTimeInterval(-200))
    let held = child("menu")
    check(clean(held, "menu") && held.out.contains("Refresh now"), "the plug-in's menu while the lease is held: its actions, whatever the mark's age (got \(held.out))")
    taken.release()
    mark(Date())
    let ended = child("menu")
    check(clean(ended, "menu") && ended.out.contains("cl_audit's agent isn't running") && !ended.out.contains("Refresh now"),
          "…and once it is given back, the menu says so, though the mark is fresh (got \(ended.out))")
    try? fm.removeItem(at: lease)
}

// 5. an update: the copy is now another build, so the old code leaves and the Dock loads the new one; not mid-install
plugInfo(build: "b1")
let half = child("half-install")
check(clean(half, "half-install") && !log().contains("leaving"), "an install half done (the app still on b1): the plug-in stays")
plugInfo(build: "b1")
let update = child("update")
check(!update.signal && update.code == 0 && !update.out.contains("still here") && log().contains("the copy is now build b2: leaving"),
      "an update to build b2: the plug-in leaves once the copy says b2 for 10 s (got \(update.code), signal \(update.signal))")

// 6. the slim plug-in's own reading (PluginProfile.swift): the profile from accounts.json is the app's entry's, and its face
// from the record is the face the Dock icon app draws from ProfileShow, for every kind of record
do {
    func words(_ m: TileModel) -> String {
        "\(m.label)|\(String(describing: m.fiveHour))|\(String(describing: m.weekly))|\(m.stale)|\(m.style)|\(m.warn)|\(m.tint)|"
            + "\(String(describing: m.frame))|\(String(describing: m.fiveHourElapsed))|\(String(describing: m.weeklyElapsed))|"
            + "\(m.windowOpen)|\(String(describing: m.countdown))|\(m.ended)"
    }
    var looks = e
    looks.style = .twinRings; looks.color = .teal; looks.frame = .pink; looks.accent = .blue; looks.windowDot = false
    looks.pollMinutes = 15; looks.dockOpensClaude = true
    try! Store.save([looks])
    check(PluginProfile.load(id) == PluginProfile(looks) && PluginProfile.load(id)?.windowFollowsDock == true && PluginProfile.load("nobody") == nil,
          "the plug-in's profile from accounts.json is the app's entry's (style, colours, frame, poll, window dot, window, Open Claude)")
    looks.dockOpensClaude = false
    try! Store.save([looks])
    check(PluginProfile.load(id) == PluginProfile(looks) && PluginProfile.load(id)?.windowFollowsDock == false,
          "…Open Claude off: the window follows no Dock icon, in the plug-in as in the app")
    // a profiles file from before Open Claude: the plug-in reads the old click and Opens from by the app's own rule
    for (extra, want) in [(#""clickAction":"peekThenOpen","windowFollowsDock":false"#, true), (#""clickAction":"open""#, true),
                          (#""clickAction":"details","windowFollowsDock":true"#, false), (#""clickAction":"open","opensFromDock":false"#, false),
                          (#""clickShowsDetails":true"#, false), ("", true)] {
        let old = #"{"accounts":[{"id":"\#(id)","name":"Dock""# + (extra.isEmpty ? "" : "," + extra) + "}]}"
        try! Data(old.utf8).write(to: Store.configURL)
        let app = (try? JSONDecoder().decode(ConfigFile.self, from: Data(old.utf8)))?.accounts.first
        check(PluginProfile.load(id)?.windowFollowsDock == want && app?.runs.windowFollowsDock == want && app.map { PluginProfile($0) } == PluginProfile.load(id),
              "an older profiles file (\(extra.isEmpty ? "nothing stored" : extra)): the plug-in and the app agree, Open Claude \(want ? "on" : "off")")
        // what a click does: on a stopped tile it starts the app, which opens Claude when the plug-in says so; on a running
        // one the app opens Claude by the same rule (after the usage, or at once for the old Click ▸ Open Claude)
        check(app?.dockClickOpensWindow == PluginProfile.load(id)?.windowFollowsDock
              && app?.dockClickOpensAtOnce == (want && (extra.hasPrefix(#""clickAction":"open""#) && !extra.contains("opensFromDock"))),
              "an older profiles file (\(extra.isEmpty ? "nothing stored" : extra)): a click opens Claude in the app as the plug-in's start does\(app?.dockClickOpensAtOnce == true ? ", at once" : "")")
    }
    try? fm.removeItem(at: Store.configURL)
    looks.dockOpensClaude = true
    try! Store.save([looks])
    var hidden = looks; hidden.iconHidden = true
    try! Store.save([hidden])
    check(PluginProfile.load(id) == PluginProfile(hidden) && PluginProfile.load(id)?.windowFollowsDock == false,
          "…Usage in the Dock off: the window follows no Dock icon, as ProfileRuns says")
    // an entry the app's decoder refuses (a style it doesn't know) still draws, from defaults
    let odd = #"{"accounts":[{"id":"\#(id)","name":"Dock","style":"nope","pollMinutes":"x"},{"name":"no id"}]}"#
    try! Data(odd.utf8).write(to: Store.configURL)
    check((try? JSONDecoder().decode(ConfigFile.self, from: Data(odd.utf8))) == nil
          && PluginProfile.load(id).map { $0.style == .bars && $0.pollMinutes == 5 && $0.name == "Dock" } == true,
          "an entry the app can't read still draws in the Dock, its unreadable fields at their defaults")
    try? fm.removeItem(at: Store.configURL)          // (Store.save never writes over a profiles file it can't read)
    // more entries read back as the app's: no Claude window, an empty label, an empty name
    var plain = e; plain.claudeWindow = false; plain.label = ""
    var unnamed = e; unnamed.name = ""; unnamed.label = ""
    for (what, entry) in [("no Claude window, no label", plain), ("no name, no label", unnamed)] {
        try! Store.save([entry])
        check(PluginProfile.load(id) == PluginProfile(entry) && PluginProfile.load(id)?.shortLabel == Account.label(entry),
              "the plug-in's profile from accounts.json is the app's entry's: \(what)")
        try? fm.removeItem(at: Store.configURL)
    }
    // the defaults: a bare entry decodes to the same profile in the app and in the plug-in (catches a default drifting)
    let bare = Data(#"{"id":"x"}"#.utf8)
    check((try? JSONDecoder().decode(AccountEntry.self, from: bare)).map { PluginProfile($0) } == (try? JSONDecoder().decode(PluginProfile.self, from: bare)),
          "a bare {\"id\":\"x\"}: the app's defaults and the plug-in's are the same")
    saveProfiles()
    // the face: the same from the record (the plug-in) as from ProfileShow (the Dock icon app)
    var mismatch = record(); mismatch.loginEmail = "bob@example.com"
    var old = record(); old.updatedAt = now.addingTimeInterval(-3 * 3600)
    var expired = record(); expired.state = "expired"
    var noLogin = record(); noLogin.state = "noLogin"; noLogin.loginEmail = nil
    var denied = record(); denied.state = "denied"
    var unreadable = record(); unreadable.state = "unreadable"
    var unresolved = record(); unresolved.resolved = nil
    // the plan ended: no numbers, signed in still, the day it was first seen
    var noPlanRecord = record(five: nil, week: nil); noPlanRecord.state = "noPlan"; noPlanRecord.noPlanSince = now.addingTimeInterval(-86400)
    noPlanRecord.plan = "Max"; noPlanRecord.updatedAt = nil
    // a full limit whose reset has passed: no countdown (the face shows the numbers again)
    let pastFull = record(five: 100, fiveIn: -600)
    // the split by hand: the Claude app on bob, Claude Code (and the numbers) on ann; then the same while a switch waits for
    // the app (the ages' split rule, ResolvedAccount.namesNumbersOwner, both ways)
    let bob = Seat(account: "00000000-0000-4000-8000-000000000002", organization: "00000000-0000-4000-8000-0000000000d2", email: "bob@example.com")
    var split = record()
    split.resolved = AccountResolver.resolve(e, among: [e], app: AppSignIn.Login(account: bob.account, org: bob.organization, state: .known, source: "log", at: now),
                                             code: ann, loginEmail: ann.email, names: [:], now: now)
    var splitWaits = split; splitWaits.resolved?.switchWaits = true
    check(split.resolved?.numbersFor != nil && split.resolved?.namesNumbersOwner == true && splitWaits.resolved?.namesNumbersOwner == false
          && ProfileShow.of(e, raw: split, now: now).display.split != nil,
          "the split cases are a split: its numbers named (namesNumbersOwner), and not while a switch waits")
    let cases: [(String, StatusRecord?)] = [("fresh", record()), ("five full", record(five: 100)), ("week full", record(week: 100)),
        ("no numbers", record(five: nil, week: nil)), ("old", old), ("expired", expired), ("signed out", noLogin),
        ("denied", denied), ("unreadable", unreadable), ("no account answer", unresolved), ("full, its reset passed", pastFull),
        ("another account", mismatch), ("split", split), ("split, a switch waiting", splitWaits), ("no record", nil),
        ("plan ended", noPlanRecord)]
    // a few faces by their expected words (a golden table: both paths could drift together)
    let golden: [(String, StatusRecord?, String)] = [
        ("fresh", record(), "DOCK|Optional(12.0)|Optional(40.0)|false|bars|false|orange|nil"),
        ("five full", record(five: 100), "DOCK|Optional(100.0)|Optional(40.0)|false|bars|false|orange|nil"),
        ("no record", nil, "DOCK|nil|nil|true|bars|false|orange|nil")]
    for (name, r, expect) in golden {
        let w = words(TileModel.face(PluginProfile(e), record: r, windowOpen: false, now: now))
        check(w.hasPrefix(expect), "the plug-in's face, \(name): \(w)")
    }
    check(TileModel.face(PluginProfile(e), record: record(five: 100), windowOpen: false, now: now).countdown?.footer == "5H FULL"
          && TileModel.face(PluginProfile(e), record: pastFull, windowOpen: false, now: now).countdown == nil,
          "the countdown while the 5-hour limit is full, none once its reset has passed")
    // the plan ended: the face says "ended" in place of its bars (every style), from the record and from the app's value alike
    for style in [IconStyle.bars, .rings, .number, .pace, .gauge] {
        var ent = e; ent.style = style
        let plug = TileModel.face(PluginProfile(ent), record: noPlanRecord, windowOpen: false, now: now)
        let app = TileModel.face(ent, ProfileShow.of(ent, raw: noPlanRecord, now: now), windowOpen: false, now: now)
        check(plug.ended && app.ended && plug.fiveHour == nil && plug.weekly == nil && plug.countdown == nil,
              "the plan ended: the Dock face (\(style)) is the ended face, from the plug-in's record and the app's value")
    }
    check(!TileModel.face(PluginProfile(e), record: record(), windowOpen: false, now: now).ended
          && !TileModel.face(PluginProfile(e), record: nil, windowOpen: false, now: now).ended,
          "numbers, or no record: the face is not the ended one")
    // the ended face is drawn: label and "ended" over the plain tile, whatever the style (never the style's own picture)
    func tilePixels(_ m: TileModel) -> Data? { Painter.png(m, pixels: 128) }
    let endedBars = tilePixels(TileModel.face(PluginProfile(e), record: noPlanRecord, windowOpen: false, now: now))
    var ringsEntry = e; ringsEntry.style = .rings
    let endedRings = tilePixels(TileModel.face(PluginProfile(ringsEntry), record: noPlanRecord, windowOpen: false, now: now))
    check(endedBars != nil && endedBars == endedRings && endedBars != tilePixels(TileModel.face(PluginProfile(e), record: record(five: nil, week: nil), windowOpen: false, now: now)),
          "the ended face looks the same in every style, and not like a tile with no numbers")
    for entry in [e, looks] {
        for (name, r) in cases {
            for open in [false, true] {
                let app = TileModel.face(entry, ProfileShow.of(entry, raw: r, now: now), windowOpen: open, now: now)
                let plug = TileModel.face(PluginProfile(entry), record: r, windowOpen: open, now: now)
                check(words(app) == words(plug), "the plug-in's face is the app's: \(name), window \(open): \(words(plug)) vs \(words(app))")
            }
        }
    }
}

// the Dock icon apps' commands to the agent (AuditIPCServer, AuditIPCClient): each arrives, does its one thing and is answered, by the agent's
// own rule (AgentDelegate.reply) with stand-ins for the work; and with nobody to answer the asker knows within its 150 ms
/// A new short folder (a socket's path holds 103 bytes, fewer than this checkout's may have), gone afterwards.
func inShortFolder(_ body: (String) -> Void) {
    var template = Array("/tmp/cl_audit-checks.XXXXXX".utf8CString)
    guard mkdtemp(&template) != nil else { check(false, "a short folder for the sockets"); return }
    let folder = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
    body(folder)
    try? fm.removeItem(atPath: folder)
}
/// One command sent off the main thread, as the Dock icon app does, while this one goes on answering.
func send(_ command: AuditIPCCommand, to socket: String, timeout: TimeInterval = 5) -> AuditIPCClient.SendOutcome {
    var outcome: AuditIPCClient.SendOutcome?
    DispatchQueue.global(qos: .userInitiated).async {
        let said = AuditIPCClient(socketPath: socket, timeout: timeout).send(command)
        DispatchQueue.main.async { outcome = said }
    }
    let end = Date().addingTimeInterval(timeout + 5)
    while outcome == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return outcome ?? .fallbackNeeded(.timedOut)
}
inShortFolder { folder in
    let socket = folder + "/s/a.sock"
    var done: [String] = [], away = false
    func one(_ what: String, _ id: String) -> Bool { guard id == "work" else { return false }; done.append(what); return true }
    let doing = AgentDelegate.Doing(away: { away }, panel: { one("panel \($0.rawValue)", $1) }, quickChat: { one("quick chat", $0) },
                                    refresh: { one("refresh", $0) }, menu: { one("menu \($0.rawValue)", $1) })
    let server = AuditIPCServer(socketPath: socket) { command in await MainActor.run { AgentDelegate.reply(to: command, doing) } }
    try! server.start()
    func menu(_ action: String, _ id: String = "work") -> AuditIPCCommand { .dockTileMenu(profileID: id, action: action) }
    let ok = AuditIPCClient.SendOutcome.acked(AuditIPCReply(ok: true))
    func no(_ why: String) -> AuditIPCClient.SendOutcome { .acked(AuditIPCReply(ok: false, reason: why)) }
    check(IconAsk.click.command("work") == .dockIcon(profileID: "work") && IconAsk.details.command("work") == menu("icon:details")
          && IconAsk.hold.command("work") == menu("icon:hold"), "a click, a double-click and a long press as commands")
    let answered: [(AuditIPCCommand, AuditIPCClient.SendOutcome, [String])] = [
        (.ping, ok, []), (.dockIcon(profileID: "work"), ok, ["panel click"]), (menu("icon:click"), ok, ["panel click"]),
        (menu("icon:details"), ok, ["panel details"]), (menu("icon:hold"), ok, ["panel hold"]), (menu("quickChat"), ok, ["quick chat"]),
        (menu("refresh"), ok, ["refresh"]), (menu("openWindow"), ok, ["menu openWindow"]), (menu("quitWindow"), ok, ["menu quitWindow"]),
        (menu("dashboard"), ok, ["menu dashboard"]), (menu("settings"), ok, ["menu settings"]),
        (.dockIcon(profileID: "gone"), no("unknown profile"), []), (menu("refresh", "gone"), no("unknown profile"), []),
        (menu("icon:quit"), no("unknown action"), []), (menu("quitKeep"), no("unknown action"), []), (menu("switchTo"), no("unknown action"), []),
        (menu("nonsense"), no("unknown action"), []), (.openDashboard, no("unsupported in agent"), []),
        (.openSettings(profileID: "work", section: nil), no("unsupported in agent"), []), (.openSwitch(key: "work~s1"), no("unsupported in agent"), [])]
    for (command, want, does) in answered {
        done = []
        let got = send(command, to: socket)
        check(got == want && done == does, "\(command): \(want), doing \(does) (got \(got), \(done))")
    }
    away = true; done = []
    let gone = [send(.dockIcon(profileID: "work"), to: socket), send(menu("refresh"), to: socket)], alive = send(.ping, to: socket)
    check(gone == [no("away"), no("away")] && done.isEmpty && alive == ok, "cl_audit in the Trash: every ask is refused, a ping is not (\(gone), \(alive))")

    // nobody there: no socket, a server that has stopped, one that doesn't answer
    func timed(_ socket: String) -> (AuditIPCClient.SendOutcome, TimeInterval) {
        let start = Date(), client = AuditIPCClient(socketPath: socket)
        return (client.send(.dockIcon(profileID: "work")), Date().timeIntervalSince(start))
    }
    let none = timed(folder + "/none/a.sock")
    check(none.0 == .fallbackNeeded(.noSocket) && none.1 <= 0.15, "no socket: the asker goes on at once (\(none))")
    server.stop()
    let stopped = timed(socket)
    check(stopped.0 == .fallbackNeeded(.noSocket) && stopped.1 <= 0.15, "a server that has stopped: the same (\(stopped))")
    let mute = AuditIPCServer(socketPath: socket) { _ in try? await Task.sleep(nanoseconds: 1_000_000_000); return AuditIPCReply(ok: true) }
    try! mute.start()
    let waited = timed(socket)
    // (150 ms is the client's own limit; the rest is for a busy machine to come back from its wait)
    check(AuditIPCClient.defaultTimeout == 0.15 && waited.0 == .fallbackNeeded(.timedOut) && waited.1 >= 0.14 && waited.1 < 0.5, "one that doesn't answer: after 150 ms (\(waited))")
    mute.stop()
}

// a click on a Dock icon: its app (IconHost) is in front and hands over, and the agent opens what the click is for in that app's place.
// The agent's own answer to the notice, with stand-ins for every app: nothing is opened, started, brought forward or shown
do {
    _ = NSApplication.shared
    // whom the Dock icon app hands over to
    check(IconAsk.click.leadsTo(opensClaude: true) == [ManagerOpen.appID, ManagerOpen.agentID, Launcher.claudeBundleID]
          && IconAsk.click.leadsTo(opensClaude: false) == [ManagerOpen.appID, ManagerOpen.agentID]
          && [IconAsk.details, .hold].allSatisfy { $0.leadsTo(opensClaude: true) == [ManagerOpen.appID, ManagerOpen.agentID] },
          "a click hands over to cl_audit and the agent whatever it is for, and to Claude when it opens it")
    func receivers(_ ids: [String], _ running: [String: [Int]]) -> [String] {
        Handover.receivers(ids, running: { running[$0] ?? [] }).map { r in
            switch r { case .running(let n): return "\(n)"; case .starting(let id): return id }
        }
    }
    let copies = receivers(["a", "b"], ["a": [11, 12]])
    check(copies == ["11", "12", "b"], "…to every running copy of an app, and by its identifier to one that isn't running (\(copies))")
    // another profile's Claude window runs while this one's is still to start: a new instance, known by its identifier alone
    let beside = receivers([ManagerOpen.appID, Handover.claudeID], [ManagerOpen.appID: [21], Handover.claudeID: [31, 32]])
    check(beside == ["21", "31", "32", Handover.claudeID],
          "…to Claude by its identifier too, beside the profiles' windows that run (\(beside))")
    check(receivers([Handover.claudeID], [:]) == [Handover.claudeID], "…and once when none runs")
    // the click that starts the icon's app opens the window with Open Claude on; the agent's or an update's start opens nothing
    let clicked = IconAsk.click.leadsTo(opensClaude: true)
    check(IconAsk.startLeadsTo(["AuditIconHost"], opensClaude: true) == clicked
          && IconAsk.startLeadsTo(["AuditIconHost"], opensClaude: false).isEmpty
          && IconAsk.startLeadsTo(["AuditIconHost", "--no-follow"], opensClaude: true).isEmpty
          && IconAsk.startLeadsTo(["AuditIconHost", "--no-follow", DockTile.startedByYou], opensClaude: true).isEmpty,
          "the click that starts the icon's app hands over as any click that opens Claude; a quiet start to nobody")
    check(DockTileMenu.Act.allCases.filter { !IconAsk.menuLeadsTo($0).isEmpty } == [.openWindow] && IconAsk.menuLeadsTo(.openWindow) == clicked,
          "of the icon's menu only Open Claude window hands over, to the same apps")

    // (any other app stands in for the Dock icon's, and this program for the profile's Claude window: neither is touched)
    let me = NSRunningApplication.current, icon = NSWorkspace.shared.runningApplications.first { $0 != me && !$0.isTerminated }
    check(icon != nil, "an app to stand in for the Dock icon's")
    func who(_ a: NSRunningApplication?) -> String { a == nil ? "own" : a == icon ? "icon" : a == me ? "window" : "?" }
    var did: [String] = [], iconRuns = true
    Handover.bringSeam = { app, front in did.append("Claude \(who(app)) for \(who(front))") }
    ManagerOpen.openSeam = { note, object, front in did.append("\(note == ManagerOpen.authReturnNote ? "sign-in" : note == ManagerOpen.switchNote ? "switch" : "?") \(object ?? "-") for \(who(front))") }
    Processes.claudeAppsSeam = { [me] }
    FolderGuard.launchSeam = { _, _ in false }
    var hand = AccountEntry(id: "hand", name: "Hand", label: "HAND", configDir: "\(home)/profile-hand")
    hand.peekSeconds = PeekDuration.none                  // (Claude at once: no panel on this screen)
    try! fm.createDirectory(atPath: hand.configDir, withIntermediateDirectories: true)
    try! Store.save([e, hand])
    let panels = DockIconPanels(away: { false }, iconApp: { $0.id == "hand" && iconRuns ? icon : nil })
    func spin(_ seconds: TimeInterval = 5, until ok: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if ok() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return ok()
    }
    func post(_ name: Notification.Name, _ object: String?) { DistributedNotificationCenter.default().postNotificationName(name, object: object, userInfo: nil, deliverImmediately: true) }
    func answers(_ ask: IconAsk) -> [String] {
        did = []; post(DockTile.iconNote, ask.object("hand"))
        _ = spin { !did.isEmpty }
        return did
    }
    let plain = answers(.click)
    check(plain == ["Claude window for icon"], "a click with its Claude window open: brought forward in the icon's place, never the agent's (\(plain))")
    // a restore, or a switch, holds the window closed: cl_audit shows that page
    let window = Launcher.dataDirKey(of: Account(hand))
    check(SwitchMarker.claim(window, profile: "hand", standby: "s9"), "a switch holds the window")
    let blocked = answers(.click)
    check(blocked == ["switch \(AccountEntry.switchKey("hand", "s9")) for icon"], "a click while a switch keeps the window closed: cl_audit, in the icon's place (\(blocked))")
    SwitchMarker.release(window, profile: "hand", standby: "s9")
    // a sign-in waited for: cl_audit on the place it left (one just begun is, its login seen running yet or not: AuthReturn.startGrace)
    AuthReturn.begin(AuthReturn.Start(folder: FolderKey.canonical(hand.configDir), profile: "hand", place: AuthReturn.Place.accounts(of: "hand")))
    let waited = [answers(.click), answers(.details)]
    check(waited == [["sign-in hand for icon"], ["sign-in hand for icon"]], "a click or double-click while a sign-in is waited for: cl_audit, in the icon's place (\(waited))")
    AuthReturn.clear()
    // the panel's own key, and an icon app that is gone meanwhile: in this app's place, as ever
    did = []; panels.shown?.detailsActions().openClaude()
    check(did == ["Claude window for own"], "Open Claude in the panel: from the agent, whose panel it is (\(did))")
    iconRuns = false
    let alone = answers(.click)
    check(alone == ["Claude window for own"], "no Dock icon app any more: from the agent (\(alone))")
    // the rules' own opens (AgentRules): the click that started the icon's app, and Open Claude window in its menu
    func opens(_ front: NSRunningApplication?) -> [String] { did = []; AgentRules.openWindow(hand, inPlaceOf: front); return did }
    check(opens(icon) == ["Claude window for icon"], "the click that started the icon's app, or its menu: Claude in the icon's place (\(did))")
    check(SwitchMarker.claim(window, profile: "hand", standby: "s9"), "a switch holds the window again")
    check(opens(icon) == ["switch \(AccountEntry.switchKey("hand", "s9")) for icon"], "…while a switch keeps it closed: cl_audit, in the icon's place (\(did))")
    SwitchMarker.release(window, profile: "hand", standby: "s9")
    check(opens(nil) == ["Claude window for own"], "the Dock tile's own menu, with no icon app: from the agent (\(did))")
    check(Installer.iconApp(hand) == nil, "a profile whose icon app doesn't run has none to come in place of")

    // the click that starts the icon's app, through the agent's own rules: nothing at the app's launch, when it may not have handed
    // over yet; the window only once the app says so (IconAsk.started, what IconHost calls: the hand over first, then the notice)
    final class LaunchedIcon: NSRunningApplication {
        var bundle = "", pid: pid_t = 0, asked = 0
        override var bundleIdentifier: String? { asked += 1; return bundle }
        override var processIdentifier: pid_t { pid }
    }
    let rulesDomain = "cl_audit-checks-rules-\(getpid())", rulesDefaults = UserDefaults(suiteName: rulesDomain)!
    // (this login session seen already: the rules start no Dock icon as at a login)
    rulesDefaults.set(AgentRules.consoleLoginTime()?.timeIntervalSince1970 ?? 0, forKey: "loginSession")
    var rules: AgentRules? = AgentRules(defaults: rulesDefaults, iconApp: { $0.id == "hand" ? icon : nil })
    FolderGuard.launchSeam = { what, _ in did.append("start the \(what)"); return false }   // (nothing is started)
    Processes.claudeAppsSeam = { [] }                                                       // (its window closed)
    let launched = LaunchedIcon()
    launched.bundle = Installer.bundleID(hand); launched.pid = icon?.processIdentifier ?? 0
    did = []
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didLaunchApplicationNotification, object: NSWorkspace.shared,
                                               userInfo: [NSWorkspace.applicationUserInfoKey: launched])
    _ = spin(0.5) { false }
    check(launched.asked > 0 && did.isEmpty, "the icon app's launch alone, seen by the rules, opens nothing: it hasn't handed over yet (\(did))")
    func starts(_ args: [String] = ["AuditIconHost"], opensClaude: Bool = true, window: Bool = true) -> [String] {
        did = []
        IconAsk.started("hand", args: args, opensClaude: opensClaude,
                        handOver: { did.append($0 == clicked ? "hand over" : "hand over to \($0)") },
                        tell: { did.append($0 == DockTile.iconStartedNote ? "tell" : "tell \($0.rawValue)"); post($0, $1) })
        if window && !did.isEmpty { _ = spin { did.count > 2 } } else { _ = spin(0.5) { false } }
        return did
    }
    let opened = starts()
    check(opened == ["hand over", "tell", "start the window"], "the started icon app hands over, then tells the agent, which opens Claude (\(opened))")
    check(SwitchMarker.claim(window, profile: "hand", standby: "s9"), "a switch holds the window for the click that starts the icon's app")
    let held = starts()
    check(held == ["hand over", "tell", "switch \(AccountEntry.switchKey("hand", "s9")) for icon"],
          "…while a switch keeps it closed: cl_audit, in the icon's place (\(held))")
    SwitchMarker.release(window, profile: "hand", standby: "s9")
    let quiet = starts(["AuditIconHost", "--no-follow"]), off = starts(opensClaude: false)
    check(quiet.isEmpty && off.isEmpty, "a quiet start, or Open Claude off: no hand over, nothing told, nothing opened (\(quiet), \(off))")
    Processes.claudeAppsSeam = { [me] }
    let already = starts(window: false)
    check(already == ["hand over", "tell"], "its window open already: the rules open nothing (\(already))")
    Processes.claudeAppsSeam = { [] }
    var deaf = hand; deaf.dockOpensClaude = false
    rules?.update([e, deaf])
    let unfollowed = starts(window: false)
    check(unfollowed == ["hand over", "tell"], "Open Claude turned off meanwhile: the rules open nothing (\(unfollowed))")

    // the agent asked by command, as its Dock icon apps do (IconHost): it holds its lease and answers while it listens, and the work follows.
    // At places of this check's own: the default socket is this Mac's agent's, whatever the home
    inShortFolder { folder in
        let leaseURL = URL(fileURLWithPath: folder + "/agent.lease"), socket = folder + "/s/a.sock"
        let agent = AgentDelegate(leaseURL: leaseURL, socketPath: socket, patience: 5)
        agent.dockPanels = panels
        agent.listen()
        check(AuditAgentLease.state(at: leaseURL) == true, "the agent listens: it holds its lease")
        check(send(.ping, to: socket) == .acked(AuditIPCReply(ok: true)), "…and answers a ping")
        did = []
        let unknown = [send(IconAsk.click.command("nobody"), to: socket), send(.dockTileMenu(profileID: "hand", action: "refresh"), to: socket),
                       send(.dockTileMenu(profileID: "hand", action: "quickChat"), to: socket), send(.dockTileMenu(profileID: "hand", action: "openWindow"), to: socket)]
        _ = spin(0.3) { false }
        check(unknown == Array(repeating: .acked(AuditIPCReply(ok: false, reason: "unknown profile")), count: 4) && did.isEmpty,
              "a profile it has no icon, reader or rules for: refused, and nothing done (\(unknown), \(did))")
        // the click itself, through the app's own call: the panels' answer, and no going on without the agent
        Processes.claudeAppsSeam = { [me] }
        // (how often the app went on without the agent; only touched on the main thread)
        final class Alone: @unchecked Sendable { var times = 0 }
        let alone = Alone()
        did = []; DockTile.tellAgent(IconAsk.click.command("hand"), by: AuditIPCClient(socketPath: socket, timeout: 5)) { alone.times += 1 }
        _ = spin { !did.isEmpty }
        _ = spin(0.3) { false }
        check(did == ["Claude window for own"] && alone.times == 0, "a click as a command: the panels answer it, once, and the app goes no other way (\(did), \(alone.times))")
        // a menu row of the rules'
        Processes.claudeAppsSeam = { [] }
        agent.rules = rules
        did = []
        let row = send(.dockTileMenu(profileID: "hand", action: "openWindow"), to: socket)
        _ = spin { !did.isEmpty }
        check(row == .acked(AuditIPCReply(ok: true)) && did == ["start the window"], "Open Claude window as a command: the rules open it (\(row), \(did))")
        agent.rules = nil
        // what was taken away is made again at the next look
        try? fm.removeItem(atPath: socket); try? fm.removeItem(at: leaseURL)
        agent.listen()
        check(AuditAgentLease.state(at: leaseURL) == true && send(.ping, to: socket) == .acked(AuditIPCReply(ok: true)), "its lease file and its socket gone: both made again")
        // it leaves: both go at once, and a click goes the other way at once
        agent.stopListening()
        check(AuditAgentLease.state(at: leaseURL) == false && !fm.fileExists(atPath: socket), "the agent stops listening: its lease is given back and its socket is gone")
        did = []; alone.times = 0
        let left = Date()
        DockTile.tellAgent(IconAsk.click.command("hand"), by: AuditIPCClient(socketPath: socket)) { alone.times += 1 }
        _ = spin { alone.times > 0 }
        check(alone.times == 1 && did.isEmpty && Date().timeIntervalSince(left) < 1, "…and a click goes on without it, once, with no wait (\(Date().timeIntervalSince(left)) s)")
        // an asker that has gone on by the time the agent gets to it: not done as well
        let late = AgentDelegate(leaseURL: leaseURL, socketPath: socket, patience: 0)
        late.dockPanels = panels
        late.listen()
        did = []
        let tooLate = send(IconAsk.click.command("hand"), to: socket)
        _ = spin(0.3) { false }
        check(tooLate == .acked(AuditIPCReply(ok: false, reason: "too late")) && did.isEmpty, "a click whose asker has gone on already is dropped (\(tooLate), \(did))")
        late.stopListening()
        // what the asker makes of each answer: it goes on alone with none, or with a refusal that says nothing of the command; any other
        // refusal is the last word, so that nothing opens cl_audit (from the Trash, say). Answered by a stand-in, through the app's own call
        func goesOn(_ reason: String?) -> Int {
            let place = folder + "/r/a.sock"
            let server = AuditIPCServer(socketPath: place) { _ in AuditIPCReply(ok: reason == nil, reason: reason) }
            do { try server.start() } catch { check(false, "a stand-in for the agent: \(error)"); return -1 }
            defer { server.stop() }
            let said = send(.ping, to: place)
            check(said == .acked(AuditIPCReply(ok: reason == nil, reason: reason)), "the stand-in says \(reason ?? "yes") (\(said))")
            alone.times = 0
            DockTile.tellAgent(IconAsk.click.command("hand"), by: AuditIPCClient(socketPath: place, timeout: 5)) { alone.times += 1 }
            _ = spin(0.5) { false }
            return alone.times
        }
        for last in ["away", "unknown profile", "unknown action", "unsupported in agent", "malformed command"] {
            let times = goesOn(last)
            check(times == 0, "refused with \"\(last)\": the app does nothing more (\(times))")
        }
        for passing in ["too late", "leaving", "unsupported schema"] {
            let times = goesOn(passing)
            check(times == 1, "refused with \"\(passing)\": the app goes on alone, once (\(times))")
        }
        check(goesOn(nil) == 0, "done by the agent: the app does nothing more")
        let none: [AuditIPCClient.FallbackReason] = [.noSocket, .refused, .timedOut, .peerMismatch, .ioError, .badReply]
        check(none.allSatisfy { DockTile.goesOn(after: .fallbackNeeded($0)) }, "no answer, whatever the reason: it goes on alone")
        check(!DockTile.goesOn(after: .acked(AuditIPCReply(ok: false))), "a refusal with no reason is the last word too")
        alone.times = 0
        DockTile.tellAgent(IconAsk.click.command("hand"), by: AuditIPCClient(socketPath: folder + "/none/a.sock")) { alone.times += 1 }
        _ = spin { alone.times > 0 }
        check(alone.times == 1, "nobody at the socket: the app goes on alone, once (\(alone.times))")
        // cl_audit in the Trash: the agent gives its lease back and still answers, so that the tile offers nothing of the agent's
        let own = AuditIPCPath.defaultLease()
        let binned = AgentDelegate(leaseURL: own, socketPath: socket, patience: 5)
        binned.dockPanels = panels
        binned.listen()
        Agent.writeMark(AgentMark(pid: getpid(), started: Date(), beat: Date(), version: "check", build: "check", path: "/check"))
        check(DockTile.agentRuns() && binned.answer(.ping).ok, "an agent that listens: running")
        // (this program is in no Trash, so the wait ends by itself at its first look, in the run loop: until then nothing here turns it)
        binned.waitForTrash()
        check(AuditAgentLease.state(at: own) == false && !DockTile.agentRuns(), "cl_audit in the Trash: the lease is given back, and the tile's agent doesn't run, though the mark is fresh")
        did = []
        let refused = [IconAsk.click.command("hand"), .dockTileMenu(profileID: "hand", action: "quickChat")].map(binned.answer)
        check(refused == Array(repeating: AuditIPCReply(ok: false, reason: "away"), count: 2) && did.isEmpty, "…and what it is asked is refused (\(refused), \(did))")
        binned.tick()
        check(AuditAgentLease.state(at: own) == false, "…its next look takes no lease while it waits")
        let still = send(.ping, to: socket)
        check(still == .acked(AuditIPCReply(ok: true)), "…while its socket goes on answering (\(still))")
        check(spin { binned.answer(IconAsk.click.command("nobody")).reason != "away" }, "it isn't in the Trash after all: the wait ends")
        binned.listen()
        check(DockTile.agentRuns(), "…and the lease is taken again as it listens again (its next look: tick)")
        binned.stopListening()
        try? fm.removeItem(at: own)
    }
    rules = nil
    rulesDefaults.removePersistentDomain(forName: rulesDomain)
    FolderGuard.launchSeam = { _, _ in false }
    Processes.claudeAppsSeam = { [me] }

    // the panel follows the profiles, and reads nothing while it isn't open
    check(panels.shown?.entry.id == "hand" && panels.shown?.show != nil, "the profile asked for last")
    panels.shown?.show = nil
    panels.tick()
    check(panels.shown != nil && panels.shown?.show == nil, "no panel open: the 30 s look reads no record")
    let list = try! Data(contentsOf: Store.configURL)
    put(Store.configURL.path, "{ not json")
    post(Store.changed, nil); _ = spin(0.5) { false }
    check(panels.shown?.entry.id == "hand", "a profile list that can't be read takes nobody away")
    try! list.write(to: Store.configURL)
    hand.name = "Hand 2"; try! Store.save([e, hand]); post(Store.changed, nil)
    check(spin { panels.shown?.entry.name == "Hand 2" }, "a renamed profile: the panel has its new name")
    try! Store.save([e]); post(Store.changed, nil)
    check(spin { panels.shown == nil }, "a removed profile: its panel goes with it")
    did = []; post(DockTile.iconNote, IconAsk.click.object("hand")); _ = spin(0.5) { false }
    check(did.isEmpty && panels.shown == nil, "…and a click for it opens nothing")
    Handover.bringSeam = nil; ManagerOpen.openSeam = nil; Processes.claudeAppsSeam = nil; FolderGuard.launchSeam = nil
}

// the look's level colours (LevelInk, Faces.swift) are Painter's, which the Dock tile plug-in draws with (it links no look):
// the two copies the same, colour for colour
check(Painter.green == LevelInk.green && Painter.amber == LevelInk.amber && Painter.red == LevelInk.red
      && Painter.crimson == LevelInk.crimson && Painter.grey == LevelInk.grey,
      "the look's level colours (LevelInk) are Painter's, all five")
let levelSamples: [Double?] = [nil, 0, 10, 49, 50, 70, 79, 80, 90, 94, 95, 99, 100]
check(levelSamples.allSatisfy { LevelInk.color(LevelTone(Level.of($0))) == Painter.color($0, stale: false) }
      && Set(levelSamples.map { "\(LevelTone(Level.of($0)))" }).count == 5,
      "each usage level's tone draws Painter's colour for it (every level among the samples)")
// a full limit's words, likewise two copies: the panels' box (FullLimitWords, in audit_ui) and the Dock tile's (TileCountdown.swift)
do {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let kinds: [(FullLimit.Kind, FullLimit.Kind?)] = [(.fiveHour, nil), (.week, nil), (.week, .fiveHour), (.fiveHour, .week)]
    let fulls = kinds.flatMap { k in [nil, 90, 3 * 3600, 5 * 86400].map { FullLimit(kind: k.0, resets: $0.map { now.addingTimeInterval($0) }, alsoFull: k.1) } }
    let apart = fulls.filter { f in
        let box = FullLimitWords.box(f, now: now)
        return !(box.title == f.title && box.name == f.name && box.other == f.other && box.countdown.map { "in " + $0 } == f.countdown(now)
                 && box.back == f.back(now) && FullLimitWords.id(f) == f.id)
    }
    check(fulls.count == 16 && apart.isEmpty, "a full limit reads the same in the panels' box and on the Dock tile (\(apart))")
}

print("checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
