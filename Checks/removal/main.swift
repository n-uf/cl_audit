// Uninstall and cl_audit.app in the Trash (Sources/UninstallData.swift, TrashWatch.swift, AgentTrash.swift): what goes to the Trash and what never does, an
// outcome per thing and another try, the wait before anything is asked (5 seconds of awake time, given up when the app is back), and
// what either answer does.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/removal/home (Checks/run.sh sets and guards it). The Trash is a folder of
// this home (Uninstall.toTrash's stand-in): nothing of the person's is touched, no agent is stopped, and `Uninstall.run` runs only while the
// flows' lock refuses it (7c), and once at the very end with no data folder, a stand-in Dock and a stand-in folder of Dock icon apps (12).
import AppKit
import AppLifecycle
import Foundation
import ProfileCore
import Runs
@testable import UsageDockChecks

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/removal/home") else { print("refusing: HOME is \(home)"); exit(2) }
guard Store.folder.path.hasPrefix(home) else { print("refusing: the data folder is outside the throwaway home"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
func put(_ path: String, _ text: String = "x") {
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
}
func there(_ path: String) -> Bool { fm.fileExists(atPath: path) }
/// Makes `dir`, and every folder above it inside the throwaway home, the owner's alone whatever the umask is: a
/// tool's folder that the group can write to is refused.
func keepPrivate(_ dir: String) {
    var d = dir
    while d.hasPrefix(home + "/") {
        guard chmod(d, 0o700) == 0 else { fatalError("chmod 0700 failed: \(d)") }
        d = (d as NSString).deletingLastPathComponent
    }
}
let bin = home + "/bin-stand-in"
var refuse = Set<String>()          // names the stand-in Trash won't take
Uninstall.toTrash = { url in
    if refuse.contains(url.lastPathComponent) { throw CocoaError(.fileWriteNoPermission) }
    try fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
    var to = bin + "/" + url.lastPathComponent, n = 1
    while there(to) { n += 1; to = "\(bin)/\(url.lastPathComponent) \(n)" }
    try fm.moveItem(atPath: url.path, toPath: to)
}
func emptyBin() { try? fm.removeItem(atPath: bin) }

// MARK: 1. the wait
do {
    let s: UInt64 = 1_000_000_000
    var w = TrashWatch()
    check(w.look(gone: false, uptime: 100 * s) == .idle && !w.isActive, "the app is there: nothing")
    check(w.look(gone: true, uptime: 101 * s) == .waiting && w.isActive, "it is away: a wait begins")
    check(w.look(gone: true, uptime: 106 * s - 1) == .waiting, "a nanosecond short of 5 seconds: still waiting")
    check(w.look(gone: true, uptime: 106 * s) == .ask, "5 seconds of awake time: ask")
    w = TrashWatch()
    _ = w.look(gone: true, uptime: 200 * s)
    check(w.look(gone: false, uptime: 204 * s) == .back && !w.isActive, "back before that (an update, Put Back): the wait gives itself up")
    check(w.look(gone: false, uptime: 205 * s) == .idle, "…and it is as if nothing had been")
    check(w.look(gone: true, uptime: 210 * s) == .waiting && w.look(gone: true, uptime: 214 * s) == .waiting && w.look(gone: true, uptime: 215 * s) == .ask, "away again: a whole new wait")
    w = TrashWatch()
    _ = w.look(gone: true, uptime: 300 * s)
    check(w.look(gone: true, uptime: 10 * s) == .waiting && w.look(gone: true, uptime: 14 * s) == .waiting && w.look(gone: true, uptime: 15 * s) == .ask, "a counter that starts over (a restart) begins the wait again")
    let a = TrashWatch.uptime(); usleep(20_000); let b = TrashWatch.uptime()
    check(b > a && b - a >= 15_000_000 && b - a < 5_000_000_000, "the clock is one of awake time in nanoseconds")
    check(abs(Double(TrashWatch.uptime()) - Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))) < 1e9, "…CLOCK_UPTIME_RAW")
}

// MARK: 2. whether it is in its place
do {
    let apps = URL(fileURLWithPath: home + "/Apps"), mine = URL(fileURLWithPath: home + "/MyApps"), trash = home + "/.Trash"
    func app(_ path: String, id: String?) {
        try? fm.removeItem(atPath: path)
        try! fm.createDirectory(atPath: path + "/Contents", withIntermediateDirectories: true)
        if let id { (["CFBundleIdentifier": id] as NSDictionary).write(toFile: path + "/Contents/Info.plist", atomically: true) }
    }
    try! fm.createDirectory(at: apps, withIntermediateDirectories: true)
    func installed() -> Bool { TrashWatch.installed(in: [apps, mine]) }
    check(!installed(), "no app in either folder (one of which isn't there)")
    app(trash + "/cl_audit.app", id: "local.usage-n-uf")
    app(home + "/Downloads/cl_audit.app", id: "local.usage-n-uf")
    check(!installed(), "copies in the Trash and in Downloads don't count")
    app(apps.path + "/cl_audit Work.app", id: "local.usage-n-uf.work")
    app(apps.path + "/cl_audit Agent.app", id: "local.usage-n-uf-agent")
    check(!installed(), "nor do a Dock icon app or the agent: other identifiers")
    app(apps.path + "/cl_audit.app", id: "com.example.other")
    check(!installed(), "nor another app of its name")
    app(apps.path + "/cl_audit.app", id: nil)
    check(installed(), "one being copied there now (nothing to read in it yet) does: an update is under way")
    try! fm.removeItem(atPath: apps.path + "/cl_audit.app")
    app(mine.path + "/Audit renamed.app", id: "local.usage-n-uf")
    check(installed(), "one under another name, in the home's Applications, does: known by its identifier")
    check(TrashWatch.places.map(\.path) == ["/Applications", home + "/Applications"], "the places are /Applications and ~/Applications")
}

// MARK: 3. the wait at work
do {
    nonisolated(unsafe) var time: UInt64 = 0, gone = true, looks = 0, back = 0, asked = 0
    // (it looks by its own timer, on the main queue: here every 20 ms, by a clock the check moves)
    func watcher() -> TrashWatcher { TrashWatcher(every: 0.02, uptime: { time }, gone: { looks += 1; return gone }) }
    func begin(_ w: TrashWatcher) { w.begin { if $0 == .ask { asked += 1 } else { back += 1 } } }
    /// Until it has looked a few times more.
    func look() { let to = looks + 3, end = Date().addingTimeInterval(1); while looks < to, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
    let s: UInt64 = 1_000_000_000
    var w = watcher()
    begin(w); look()
    check(w.isActive && asked == 0, "away: it waits")
    time = 3 * s; begin(w); look()
    time = 4 * s; look()
    check(w.isActive && asked == 0, "asked again while it waits: the same wait goes on")
    gone = false; look()
    check(back == 1 && asked == 0 && !w.isActive, "Put Back within the wait: on as before, and nothing is asked")
    time = 60 * s; look()
    check(back == 1 && asked == 0, "…nor later")
    gone = true; w = watcher(); begin(w); look(); time += 5 * s; look()
    check(asked == 1 && back == 1 && !w.isActive, "away for the whole wait: asked, once")
    gone = false; w = watcher(); begin(w); look()
    check(!w.isActive && back == 1 && asked == 1, "there at the first look (a new copy beside the one in the Trash): no wait at all, and no word")
    // on the real clock
    gone = true; asked = 0
    let real = TrashWatcher(gone: { gone })
    let from = Date(); begin(real)
    while asked == 0, Date().timeIntervalSince(from) < 9 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    let took = Date().timeIntervalSince(from)
    check(asked == 1 && took >= 4.9 && took < 7, "on the real clock it asks after 5 seconds (\(took))")
}

// MARK: 3b. waiting for what needs the main thread, from the main thread
do {
    nonisolated(unsafe) var got: Bool?
    // (as the agent asks: a watcher's word comes in a block of the main queue, the question in one of the run loop's)
    DispatchQueue.main.async { RunLoop.main.perform { got = Uninstall.waited { await Task { @MainActor in true }.value } } }
    let end = Date().addingTimeInterval(5)
    while got == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    check(got == true, "the clean-up's steps that need the main thread get it while it waits for them")
}

// MARK: 4. either answer
do {
    func run(_ a: Uninstall.TrashAnswer, _ report: Uninstall.Report = .init()) -> [String] {
        var did: [String] = []
        Uninstall.finish(a, move: { did.append("move"); return report }, tell: { _ in did.append("tell") }, unregister: { did.append("unregister") }, leave: { did.append("exit \($0)") })
        return did
    }
    check(run(.move) == ["move", "unregister", "exit 0"], "Move Data to Trash: the data goes, the agent is unregistered, the process leaves with 0")
    check(run(.keep) == ["unregister", "exit 0"], "Keep Data: nothing is moved; the agent is unregistered and the process leaves with 0 just the same")
    check(run(.cameBack).isEmpty, "the app came back: nothing at all is done")
    let bad = Uninstall.Report(items: [.init(what: "x", url: URL(fileURLWithPath: "/x"), outcome: .failed("no"))])
    check(run(.move, bad) == ["move", "tell", "unregister", "exit 0"], "something couldn't be moved: said, then the same end")
}

// MARK: 4b. the agent's side of it (AgentTrash.swift): cl_audit's own program does the clean-up; without it, the agent
do {
    func ran(_ status: Int32, _ said: String = "", signaled: Bool = false) -> AgentTrash.Outcome {
        AgentTrash.outcome(of: Runs.Ran(status: status, signaled: signaled, output: Data(said.utf8)))
    }
    check(ran(0) == .done && ran(2, "A flow is under way.\n") == .refused("A flow is under way.") && ran(1, "Couldn't be moved: x\n") == .failed("Couldn't be moved: x"),
          "that program's exit code: 0 all gone, 2 refused with why, 1 something left with what")
    func isFailed(_ o: AgentTrash.Outcome) -> Bool { if case .failed(let why) = o { return !why.isEmpty }; return false }
    check(isFailed(ran(1)) && isFailed(ran(2, signaled: true)) && isFailed(ran(0, signaled: true)) && isFailed(AgentTrash.outcome(of: nil)),
          "ended by a signal (whatever its number), silent, or never started: failed, with words of its own")
    let app = URL(fileURLWithPath: home + "/.Trash/lean/cl_audit.app")
    check(AgentTrash.program(in: nil) == nil && AgentTrash.program(in: app) == nil, "no app, or the Trash emptied: no program to run")
    put(app.path + "/Contents/MacOS/UsageDock")
    check(AgentTrash.program(in: app)?.path == app.path + "/Contents/MacOS/UsageDock", "the app in the Trash: its own program")
    try? fm.removeItem(atPath: home + "/.Trash/lean")
    check(AppTrash.inTrash(home + "/.Trash/cl_audit.app") && AppTrash.inTrash("/Volumes/X/.Trashes/501/cl_audit.app") && !AppTrash.inTrash("/Applications/cl_audit.app"), "a path in a Trash, the user's or a volume's")
    check(Uninstall.currentExecutablePath() == AppTrash.currentExecutablePath() && AppTrash.currentExecutablePath() != nil, "where this program lies: one answer")
}

// MARK: 5. the data goes to the Trash whole
func world() -> (apps: [URL], chosen: URL) {
    for p in [Store.folder.path, home + "/Apps2", home + "/Chosen"] { try? fm.removeItem(atPath: p) }
    emptyBin(); refuse = []
    let f = Store.folder.path
    put(f + "/accounts.json", "{}"); put(f + "/status/work.json"); put(f + "/backups/work/keep.txt"); put(f + "/billing/register.json")
    put(f + "/readings/v2/claude/anthropic/s-0123456789abcdef.json")
    keepPrivate(f + "/readings/v2/claude/anthropic")          // (and the data folder above it: readings are written there)
    let apps = ["cl_audit Work", "cl_audit Main"].map { URL(fileURLWithPath: home + "/Apps2/\($0).app") }
    apps.forEach { put($0.path + "/Contents/Info.plist") }
    return (apps, URL(fileURLWithPath: home + "/Chosen"))
}
do {
    let (apps, chosen) = world()
    let items = Uninstall.moveData(apps: apps, folder: Store.folder, places: [Uninstall.backupsPlace(UserDefaults(suiteName: "cl-audit-removal-none-\(getpid())")!)])
    check(items.map(\.outcome) == [.trashed, .trashed, .trashed] && !there(Store.folder.path) && apps.allSatisfy { !there($0.path) }, "the Dock icon apps and the data folder are gone from their places, each with its outcome")
    let name = Store.folder.lastPathComponent
    check(["accounts.json", "backups/work/keep.txt", "billing/register.json", "readings/v2/claude/anthropic/s-0123456789abcdef.json", "status/work.json"].allSatisfy { there("\(bin)/\(name)/\($0)") },
          "…and whole in the Trash: the settings, the backups, the billing register and the shared readings")
    check(there(bin + "/cl_audit Work.app") && there(bin + "/cl_audit Main.app"), "…with the Dock icon apps")
    check(Uninstall.moveData(apps: apps, folder: Store.folder, places: [chosen]).map(\.outcome) == [.absent, .absent, .absent], "again: there is nothing left, and nothing fails")
}

// MARK: 5b. another tool's limits being read as the folder goes
do {
    let (apps, _) = world()
    let dev = home + "/dev", ran = dev + "/agy-ran", readings = Store.folder.path + "/readings/v2/antigravity"
    try? fm.removeItem(atPath: dev)
    put(dev + "/.gemini/antigravity-cli/settings.json", "{}")
    put(dev + "/.local/bin/agy", """
    #!/bin/sh
    echo run >> "\(ran)"
    /bin/sleep 1.5
    echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.95,"reset_time":"\(ISO8601DateFormatter().string(from: Date().addingTimeInterval(7200)))"}]}]}}}'
    """)
    try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dev + "/.local/bin/agy")
    keepPrivate(dev + "/.gemini/antigravity-cli"); keepPrivate(dev + "/.local/bin")
    let suite = "cl-audit-removal-tools-\(getpid())", d = UserDefaults(suiteName: suite)!
    // (as Uninstall does: the exchange and the app's own gate, both closed before the folder goes)
    let gate = LifecycleGate()
    let tools = MainActor.assumeIsolated { OtherProducts(owner: Store.folder, home: dev, defaults: d, prefix: "test.\(getpid()).n-uf", gate: gate) }
    MainActor.assumeIsolated { tools.show(OtherProducts.antigravity) }
    let from = Date()
    while !there(ran), Date().timeIntervalSince(from) < 10 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    check(there(ran) && !there(readings), "its command is running, nothing written yet")
    Uninstall.waited { _ = await DataRemoval([.init("the other tools' readings") { await tools.close() }]).run(gate: gate) }
    check(there(readings), "close waits for the round under way: what it writes is there before the folder goes")
    check(Uninstall.moveData(apps: apps, folder: Store.folder, places: []).allSatisfy { $0.outcome == .trashed } && !there(Store.folder.path), "then the data goes to the Trash")
    MainActor.assumeIsolated { tools.show(OtherProducts.antigravity) }
    check(!Uninstall.waited { await tools.collectNow() }, "a round after that writes nothing")
    RunLoop.main.run(until: Date().addingTimeInterval(2.5))
    check(!there(Store.folder.path) && (try? String(contentsOfFile: ran, encoding: .utf8)) == "run\n", "…and no late write makes the folder again, nor is anything started after")
    d.removePersistentDomain(forName: suite)
}

// MARK: 5c. a tool profile being read as the folder goes (ToolService)
do {
    let (apps, _) = world()
    let dev = home + "/dev-tools", ran = dev + "/agy-ran"
    try? fm.removeItem(atPath: dev)
    put(dev + "/.gemini/antigravity-cli/settings.json", "{}")
    put(dev + "/.local/bin/agy", """
    #!/bin/sh
    echo run >> "\(ran)"
    /bin/sleep 1.5
    echo '{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.95,"reset_time":"\(ISO8601DateFormatter().string(from: Date().addingTimeInterval(7200)))"}]}]}}}'
    """)
    try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dev + "/.local/bin/agy")
    keepPrivate(dev + "/.gemini/antigravity-cli"); keepPrivate(dev + "/.local/bin")
    let suite = "cl-audit-removal-service-\(getpid())", d = UserDefaults(suiteName: suite)!
    d.set("shown", forKey: ToolService.legacyAntigravityKey)
    let service = ToolService(owner: Store.folder, home: dev, defaults: d, prefix: "test.\(getpid()).n-uf", announce: {}, send: { _ in 0 })
    check(Uninstall.waited { await service.migrateOnce() } && there(service.store.toolsURL.path) && !there(ran), "a consented tool profile, nothing started yet")
    Task.detached { await service.collectDue() }
    let from = Date()
    while !there(ran), Date().timeIntervalSince(from) < 10 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    check(there(ran), "its command is running")
    Uninstall.waited { await service.close() }
    /// Every file of the data folder, with when it was last written.
    func written() -> [String] {
        (fm.enumerator(atPath: Store.folder.path)?.allObjects as? [String] ?? []).sorted().map {
            "\($0) \((try? fm.attributesOfItem(atPath: Store.folder.path + "/" + $0))?[.modificationDate] as? Date ?? .distantPast)"
        }
    }
    let atClose = written()
    RunLoop.main.run(until: Date().addingTimeInterval(2.5))
    check(written() == atClose && !there(service.store.statusDirectoryURL.path), "close waits for the command under way, and nothing is written after it returns")
    check(Uninstall.moveData(apps: apps, folder: Store.folder, places: []).allSatisfy { $0.outcome == .trashed } && !there(Store.folder.path), "then the data goes to the Trash")
    check(there(dev + "/.gemini/antigravity-cli/settings.json"), "…and the tool's own folder stays")
    Uninstall.waited {
        _ = await service.collectDue()
        _ = await service.refresh()
        await service.applyLegacyAntigravity(shown: false)
        _ = await service.migrateOnce()
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    check(!there(Store.folder.path) && (try? String(contentsOfFile: ran, encoding: .utf8)) == "run\n", "no later call makes the folder again or starts anything")
    d.removePersistentDomain(forName: suite)
}

// MARK: 6. what can't be moved is said, kept and tried again
do {
    let (apps, _) = world()
    refuse = [Store.folder.lastPathComponent, "cl_audit Main.app"]
    let app = URL(fileURLWithPath: home + "/Apps2/cl_audit.app"); put(app.path + "/Contents/Info.plist")
    var r = Uninstall.Report(items: Uninstall.moveData(apps: apps, folder: Store.folder, places: []), kept: [], app: app)
    check(!r.complete && r.failed.count == 2 && r.items.count == 3 && r.items[0].outcome == .trashed, "one that fails holds up no other")
    check(there(Store.folder.path + "/backups/work/keep.txt") && there(apps[1].path) && there(app.path), "what couldn't be moved is where it was, whole: nothing is deleted instead")
    check(r.problem?.contains("cl_audit Main") == true && r.problem?.contains("data folder") == true && r.problem?.contains("Try again") == true && r.problem?.contains("cl_audit itself stays") == true, "…and named, with why and what to do (\(r.problem ?? "-"))")
    refuse = [Store.folder.lastPathComponent]
    r = Uninstall.retry(r)
    check(r.failed.count == 1 && !there(apps[1].path) && there(app.path) && r.app == app, "another try takes what it can; cl_audit stays while something is left")
    refuse = []
    r = Uninstall.retry(r)
    check(r.complete && r.problem == nil && !there(Store.folder.path) && !there(app.path) && r.items.last?.outcome == .trashed && r.app == nil, "…and goes last, when nothing is")
    // a move that says it worked and didn't
    let (_, _) = world()
    let honest = Uninstall.toTrash
    Uninstall.toTrash = { _ in }
    check(Uninstall.trash(Store.folder, "x").failed && there(Store.folder.path), "a Trash that takes nothing and says nothing isn't believed")
    Uninstall.toTrash = honest
    // the agent's own move, when cl_audit's program is gone too: the same rules
    let (own, _) = world()
    refuse = ["cl_audit Main.app"]
    var left = AgentTrash.move(apps: own, folder: Store.folder, trash: Uninstall.toTrash)
    check(left.map(\.url) == [own[1]] && there(own[1].path) && !there(own[0].path) && !there(Store.folder.path) && there("\(bin)/\(Store.folder.lastPathComponent)/backups/work/keep.txt"),
          "the agent by itself: what can go goes whole, the backups in the data folder with it, and the rest stays")
    check(AgentTrash.problem(left).hasPrefix("Couldn't be moved to the Trash: cl_audit Main (") && AgentTrash.problem(left).hasSuffix("Try again, or move them to the Trash yourself."), "…named, with why and what to do")
    refuse = []
    left = AgentTrash.move(apps: own, folder: Store.folder, trash: Uninstall.toTrash)
    check(left.isEmpty && !there(own[1].path), "…and another try takes it; what is gone already is no failure")
    _ = world()
    check(AgentTrash.move(apps: [], folder: Store.folder, trash: { _ in }).map(\.why) == ["it is still there"], "…nor is a Trash that takes nothing believed there")
}

// MARK: 7. a backups folder the person chose
do {
    let (_, chosen) = world()
    let code = home + "/.claude-rm"
    put(code + "/projects/-p/00000000-0000-4000-8000-000000000001.jsonl", "{}\n")
    func back(_ id: String) -> String {
        let e = AccountEntry(id: id, name: id, label: "X", configDir: code)
        return try! SessionsBackup.make(SessionsBackup.Source(e), kind: .manual, window: false, place: chosen).id
    }
    try! fm.createDirectory(at: chosen, withIntermediateDirectories: true)
    let work = back("work"), main = back("main")
    put(chosen.path + "/holiday.jpg"); put(chosen.path + "/Photos/a.jpg"); put(chosen.path + "/main/my notes.txt")
    put(chosen.path + "/letters/20260101-120000-abcd/backup.json", #"{"id":"20260101-120000-abcd","profile":"someone"}"#)
    try! fm.createSymbolicLink(atPath: chosen.path + "/linked", withDestinationPath: chosen.path + "/work")
    let found = Uninstall.placedBackups(chosen, own: Store.folder).map(\.path)
    check(found == [chosen.path + "/main/\(main)", chosen.path + "/work"], "the backups whose own manifest says so: a profile's folder whole when nothing else is in it (\(found.map { ($0 as NSString).lastPathComponent }))")
    let items = Uninstall.moveData(apps: [], folder: Store.folder, places: [chosen])
    check(items.count == 3 && items.allSatisfy { $0.outcome == .trashed } && there("\(bin)/work/\(work)/backup.json") && there("\(bin)/\(main)/backup.json"), "…go to the Trash")
    check(["/holiday.jpg", "/Photos/a.jpg", "/main/my notes.txt", "/letters/20260101-120000-abcd/backup.json"].allSatisfy { there(chosen.path + $0) }, "…and everything else in the folder stays, and the folder with it")
    check(Uninstall.placedBackups(Store.folder.appendingPathComponent("backups"), own: Store.folder).isEmpty, "cl_audit's own backups folder goes with its data, not on its own")
    let suite = "cl-audit-removal-\(getpid())", d = UserDefaults(suiteName: suite)!
    check(Uninstall.backupsPlace(d) == BackupPrefs.defaultPlace, "no folder chosen: cl_audit's own")
    d.set("~/Chosen", forKey: BackupPrefs.placeKey)
    check(Uninstall.backupsPlace(d).path == chosen.path, "the chosen one is read from the app's own preferences, whichever process asks")
    d.removePersistentDomain(forName: suite)
}

// MARK: 7b. compact storage, and the originals set aside for it
do {
    let code = home + "/.claude-rm"
    func back(_ id: String, _ place: URL, now: Date = Date()) -> String {
        try! SessionsBackup.make(SessionsBackup.Source(AccountEntry(id: id, name: id, label: "X", configDir: code)), kind: .manual, window: false, place: place, now: now).id
    }
    /// One backup taken over (its original in .retired) and a new one, both in the store; one more folder of the first format.
    func fill(_ place: URL) -> (taken: String, new: String, folder: String) {
        try! fm.createDirectory(at: place, withIntermediateDirectories: true)
        let taken = back("work", place, now: Date().addingTimeInterval(-60))
        check(try! StorageWork.takeOver(LegacyBackup.all(place)[0], place: place, launch: "x"), "a backup taken over")
        let new = back("work", place), staged = SessionsBackup.store(place)!
        let folder = try! SessionsBackup.make(SessionsBackup.Source(AccountEntry(id: "main", name: "main", label: "X", configDir: code)), kind: .manual, window: false, place: place, forExport: true).id
        check(staged.list().snapshots.count == 2 && staged.retired().count == 1, "…and a new one in the store")
        return (taken, new, folder)
    }
    // in a folder the person chose
    let (_, chosen) = world()
    let ids = fill(chosen)
    put(chosen.path + "/holiday.jpg"); put(chosen.path + "/Photos/a.jpg")
    check(Set(Uninstall.placedBackups(chosen, own: Store.folder).map(\.path)) == [chosen.path + "/main", chosen.path + "/v2", chosen.path + "/.retired"], "compact storage and the originals beside it are cl_audit's, each whole")
    let items = Uninstall.moveData(apps: [], folder: Store.folder, places: [chosen])
    check(items.allSatisfy { $0.outcome == .trashed } && ["/v2", "/.retired", "/main", "/work"].allSatisfy { !there(chosen.path + $0) } && there(chosen.path + "/holiday.jpg") && there(chosen.path + "/Photos/a.jpg"),
          "…and go to the Trash; the person's own things in the folder stay")
    check(there("\(bin)/v2/snapshots/work/\(ids.new)/manifest.json") && there("\(bin)/.retired/\(ids.taken)/backup.json") && there("\(bin)/main/\(ids.folder)/backup.json"), "…whole: they can be put back")
    check(Uninstall.placedBackups(chosen, own: Store.folder).isEmpty, "again: there is nothing left of them")

    // things of the person's in those very folders, and folders of those names that aren't cl_audit's
    let (_, mixed) = world()
    let more = fill(mixed)
    put(mixed.path + "/v2/my film.mov"); put(mixed.path + "/.retired/old letters/a.txt")
    let found = Uninstall.placedBackups(mixed, own: Store.folder).map { String($0.path.dropFirst(mixed.path.count)) }
    check(found.contains("/v2/blobs") && found.contains("/v2/snapshots") && found.contains("/v2/store.json") && found.contains("/.retired/\(more.taken)") && found.contains("/.retired/\(more.taken).json")
          && !found.contains("/v2") && !found.contains("/.retired") && !found.contains { $0.contains("film") || $0.contains("letters") }, "with something else in them, only cl_audit's own things go (\(found.count))")
    check(Uninstall.moveData(apps: [], folder: Store.folder, places: [mixed]).allSatisfy { $0.outcome == .trashed } && there(mixed.path + "/v2/my film.mov") && there(mixed.path + "/.retired/old letters/a.txt")
          && !there(mixed.path + "/v2/blobs"), "…and the rest stays where it is")
    let (_, theirs) = world()
    put(theirs.path + "/v2/store.json", "a shop"); put(theirs.path + "/v2/blobs/x"); put(theirs.path + "/.retired/a.txt")
    check(Uninstall.placedBackups(theirs, own: Store.folder).isEmpty, "a v2 and a .retired that aren't cl_audit's stay whole")

    // in cl_audit's own folder they go with it
    _ = world()
    let own = Store.folder.appendingPathComponent("backups"), mine = fill(own)
    check(Uninstall.placedBackups(own, own: Store.folder).isEmpty && Uninstall.moveData(apps: [], folder: Store.folder, places: [own]).map(\.outcome) == [.trashed] && !there(Store.folder.path)
          && there("\(bin)/\(Store.folder.lastPathComponent)/backups/v2/snapshots/work/\(mine.new)/manifest.json") && there("\(bin)/\(Store.folder.lastPathComponent)/backups/.retired/\(mine.taken).json"),
          "in cl_audit's own backups folder they go with its data, in one piece")
}

// MARK: 7c. never while sessions are being moved or copied
do {
    let (_, _) = world()
    let receipt = Store.folder.path + "/restores/r1/receipt.json"
    put(receipt, "{}")
    func whole() -> Bool { there(receipt) && there(Store.folder.path + "/accounts.json") && there(Store.folder.path + "/backups/work/keep.txt") && !there(bin) }
    func open() -> Bool { Uninstall.waited { await AppGate.writers.phase } == .open }
    let words = "Another backup, export, restore, import, move or switch is under way. Nothing was uninstalled."
    let running = try! Flows.takeLock()
    let why = Uninstall.holdFlows()
    check(why == words && Uninstall.flows == nil, "a flow under way: an uninstall can't start, and says why (\(why ?? "it could"))")
    do { try FlowGate.takeLock().release(); check(false, "the agent finds the lock held too") } catch { check(AgentTrash.refusal(error) == words, "…and the agent, which asks first, says the same") }
    // (`run` only once the lock is known to refuse it: it would go on to the real steps)
    if why != nil {
        var said: [String] = []
        let r = Uninstall.run(deleteConfig: ["work"], deleteWindow: ["work"], trash: URL(fileURLWithPath: home + "/Apps2/cl_audit Work.app"), claude: nil, log: { said.append($0) })
        check(r.refused == words && !r.complete && r.items.isEmpty && r.kept.isEmpty && r.problem == words && said == [words], "…run does nothing at all and reports it (\(said))")
        check(whole() && there(home + "/Apps2/cl_audit Work.app") && open(), "…the data with its restore receipts, the apps and this app's own writers are as they were")
        let again = Uninstall.retry(r)
        check(again.refused == words && again.items.isEmpty && whole(), "…nor does another try of that report move anything")
    }
    running.release()
    // claude-transplant's lock, held as it holds it
    let theirs = Darwin.open(Flows.lock.other!, O_RDWR | O_CREAT, 0o600)
    check(flock(theirs, LOCK_EX | LOCK_NB) == 0 && Uninstall.holdFlows()?.contains("claude-transplant is moving sessions") == true && Uninstall.flows == nil && whole(), "claude-transplant moving sessions: the same")
    flock(theirs, LOCK_UN); close(theirs)
    // free: taken, and no flow starts from then on, not even once the data folder has gone
    check(Uninstall.holdFlows() == nil && Uninstall.flows != nil && Uninstall.holdFlows() == nil, "none under way: the lock is the uninstall's, asked again too")
    check(Flows.busy() != nil, "…and no flow starts meanwhile")
    check(Uninstall.moveData(apps: [], folder: Store.folder, places: []).map(\.outcome) == [.trashed] && Flows.busy() != nil && !there(Store.folder.path),
          "…nor once the data is in the Trash, where it would make the folder again")
    Uninstall.flows?.release(); Uninstall.flows = nil
}

// MARK: 7d. no data folder: no lock is taken, which would make it again
do {
    var taken = 0
    func take() throws -> FlowLock.Held { taken += 1; return try FlowGate.takeLock() }
    try? fm.removeItem(at: Store.folder)
    do {
        let lock = try AgentTrash.takeFlowLockIfNeeded(take: take)
        check(lock == nil && taken == 0 && Installer.isAbsent(Store.folder), "the agent, with no data folder: no lock is taken and the folder isn't made")
        lock?.release()
        let real = try AgentTrash.takeFlowLockIfNeeded()
        check(real == nil && Installer.isAbsent(Store.folder), "…nor with the real lock")
        real?.release()
    } catch { check(false, "the agent, with no data folder: nothing to refuse it (\(error))") }
    check(Uninstall.holdFlows() == nil && Uninstall.flows == nil && Installer.isAbsent(Store.folder), "an uninstall with no data folder and no folder of Claude's to delete takes none either")
    for (config, window) in [(Set(["work"]), Set<String>()), (Set<String>(), Set(["work"]))] {
        check(Uninstall.holdFlows(deleteConfig: config, deleteWindow: window) == nil && Uninstall.flows != nil, "…with one to delete, it takes the lock")
        Uninstall.flows?.release(); Uninstall.flows = nil
        try? fm.removeItem(at: Store.folder)
    }
    // the folder there: the lock is asked for, and its refusal is passed on
    put(Store.folder.path + "/accounts.json", "{}")
    let running = try! Flows.takeLock()
    do {
        try AgentTrash.takeFlowLockIfNeeded(take: take)?.release()
        check(false, "the agent, with a data folder and a flow under way: refused")
    } catch SwitchError.busy { check(taken == 1, "the agent, with a data folder: it takes the lock, and says when a flow is under way") }
    catch { check(false, "refused as busy, not \(error)") }
    running.release()
}

// MARK: 8. the wiring, by its text
do {
    let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    func text(_ f: String) -> String { (try? String(contentsOf: src.appendingPathComponent(f), encoding: .utf8)) ?? "" }
    let u = text("Uninstall.swift")
    check(!u.isEmpty && !u.contains("removeItem(at: Store.folder)") && !u.contains("removeItem(at: url)"), "Uninstall deletes neither the data folder nor a Dock icon app")
    if let close = u.range(of: "SharedReadings.live?.close()"), let tools = u.range(of: "OtherProducts.shared.close()"), let profiles = u.range(of: "ToolService.shared.close()"),
       let move = u.range(of: "moveData(apps:") {
        check(max(close.lowerBound, tools.lowerBound, profiles.lowerBound) < move.lowerBound, "…and stops its own writes before it moves the folder")
    }
    else { check(false, "Uninstall's steps found") }
    // the flows' lock comes first on every way in: before run's steps, before the command line quits cl_audit, before the agent stops itself
    func comes(_ first: String, before then: String, after start: String) -> Bool {
        guard let s = u.range(of: start), let a = u.range(of: first, range: s.upperBound..<u.endIndex), let b = u.range(of: then, range: s.upperBound..<u.endIndex) else { return false }
        return a.lowerBound < b.lowerBound
    }
    check(comes("holdFlows(", before: "DataRemoval([", after: "static func run(") && comes("holdFlows(", before: ".terminate()", after: "static func commandLine(")
          && comes("holdFlows()", before: "before()", after: "a.runModal()"), "no way to uninstall starts anything before it holds the flows' lock")
    for f in ["Agent.swift", "AgentDelegate.swift", "IconApp.swift", "TrashWatch.swift", "UninstallData.swift", "Uninstall.swift"] {
        check(!text(f).contains("urlForApplication(withBundleIdentifier: Installer.managerID)"), "\(f) never asks LaunchServices where cl_audit is")
    }
    // (the wait's clock is the kit's, tried in 1) the question comes from the run loop: asked inside the watcher's block of the main queue,
    // the clean-up would wait for ever for work that needs that queue
    let agent = text("AgentDelegate.swift")
    check(agent.contains("RunLoop.main.perform { [weak self] in MainActor.assumeIsolated { self?.askAboutTrash() } }") && agent.components(separatedBy: "askAboutTrash()").count == 3, "the agent asks from the run loop, and from nowhere else")
    check(u.contains("Move Data to Trash") && u.contains("Keep Data") && u.contains("NSApp.abortModal()"), "the question has its two answers and takes itself back")
    // the agent's question is Uninstall's, word for word, and its program reaches none of Uninstall
    let t = text("AgentTrash.swift"), said = u.components(separatedBy: "\n").filter { $0.contains("a.messageText = app == nil") || $0.contains("a.informativeText = \"Its settings, saved usage") }
    let back = "if !gone() { NSApp.abortModal() }"
    check(said.count == 2 && said.allSatisfy(t.contains) && u.contains(back) && t.contains(back) && t.contains("a.addButton(withTitle: \"Move Data to Trash\")") && t.contains("a.addButton(withTitle: \"Keep Data\")"), "the agent asks in the same words, and takes the question back the same way")
    let code = (agent + t + text("AppTrash.swift")).components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.map { $0.components(separatedBy: " // ")[0] }
    check(!code.contains { $0.contains("Uninstall.") || $0.contains("SwitchEngine") }, "the agent's sources name neither Uninstall nor what moves sessions")
    // it holds the flows' lock before it stops anything, and lets it go only for the program that takes it next
    func order(_ marks: [String]) -> Bool {
        let at = marks.map { t.range(of: $0)?.lowerBound }
        return !at.contains(nil) && zip(at, at.dropFirst()).allSatisfy { $0! < $1! }
    }
    check(order(["takeFlowLockIfNeeded()", "before(); closeWriters()", "moveOwn()", "lock?.release()", "uninstall(program)"]), "the agent: the lock, then its own writers stopped, then the clean-up")
    let main = text("main.swift")
    check(main.contains("if let why = Uninstall.holdFlows() { print(why); exit(2) }") && main.contains("trash: nil, claude: nil, agentWaits: true") && u.contains("if !agentWaits {\n            if Bundle.main.bundleIdentifier == Installer.managerID { try? Agent.service.unregister() }"),
          "--uninstall-trash: refused is 2, and the agent that waits for it is neither unregistered nor stopped")
}

// MARK: 9. Dock plan/tidy, clean-up and unread profile ids
do {
    let realRead = DockManager.readPins
    let realDock = (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline)
    let prefs = DockPrefs.shared
    let realPrefs = (prefs.manage, prefs.icons, prefs.claude)
    defer {
        DockManager.readPins = realRead
        (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline) = realDock
        (prefs.manage, prefs.icons, prefs.claude) = realPrefs
        prefs.clearBackup()
        try? fm.removeItem(at: Store.configURL)
        try? fm.removeItem(at: Cleanup.recordURL)
    }

    // fake icon apps in the throwaway home, each with a UsageAccountID in Info.plist
    let fakeApps = URL(fileURLWithPath: home + "/DockApps")
    try? fm.removeItem(at: fakeApps)
    func makeIconApp(_ name: String, id: String) -> URL {
        let u = fakeApps.appendingPathComponent("cl_audit \(name).app")
        try! fm.createDirectory(at: u.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        (["CFBundleIdentifier": "\(Installer.managerID).\(id)", "UsageAccountID": id] as NSDictionary)
            .write(to: u.appendingPathComponent("Contents/Info.plist"), atomically: true)
        return u
    }
    let otherApp = fakeApps.appendingPathComponent("Other.app")
    try! fm.createDirectory(at: otherApp, withIntermediateDirectories: true)
    let aApp = makeIconApp("Alpha", id: "alpha")
    let nextApp = makeIconApp("Next", id: "next")
    let goneApp = makeIconApp("Gone", id: "gone")

    let alphaJSON = #"{"id":"alpha","name":"Alpha","label":"ALPHA","configDir":"~/.claude-alpha"}"#
    let futureNext = #"{"id":"next","name":"Next","notify":{"level":[1,2]}}"#
    let futureClaude = #"{"id":"claude","name":"Claude","notify":{"level":[1,2]}}"#
    let dockLock = Store.folder.appendingPathComponent("dock-check.lock")
    DockWriter.lockURL = dockLock
    DockWriter.lockWait = 0.2
    DockWriter.inline = true
    prefs.icons = .together
    prefs.claude = .leave

    var dockLists: DockWriter.Lists? = DockWriter.Lists(pinned: [], recent: [])
    var dockWrites = 0
    DockWriter.backend = DockWriter.Backend(read: { dockLists }, write: { dockLists = $0; dockWrites += 1 }, restart: {})
    DockManager.readPins = { dockLists?.pinned }

    // 9a. unread/future profile keeps its Dock icon in DockManager.plan and DockManager.tidy
    put(Store.configURL.path, #"{"accounts":["# + alphaJSON + "," + futureNext + "]}")
    let loaded = Store.load()
    check(loaded.map(\.id) == ["alpha"] && Store.unreadIDs() == ["next"] && Store.loadWhole() == nil && !Store.isGone("next"),
          "unread/future profile is reported in unreadIDs and is not gone")
    let withUnread = [DockManager.tile(otherApp), DockManager.tile(nextApp)]
    let plannedUnread = DockManager.plan(withUnread, accounts: loaded, prefs: prefs)
    check(plannedUnread.compactMap(DockManager.path).contains(DockManager.key(nextApp)),
          "DockManager.plan keeps an unread/future profile's Dock icon")
    dockLists = DockWriter.Lists(pinned: withUnread, recent: [])
    dockWrites = 0
    prefs.claude = .one        // would otherwise differ and trigger a Dock write
    check(!DockManager.tidy(accounts: loaded, prefs: prefs) && dockWrites == 0
          && dockLists?.pinned.compactMap(DockManager.path).contains(DockManager.key(nextApp)) == true,
          "DockManager.tidy refuses to rewrite the Dock while an unread/future profile exists")

    // 9b. corrupt accounts.json leaves all profile Dock icons intact in DockManager.tidy (and plan)
    put(Store.configURL.path, "{ not json")
    let corruptPins = [DockManager.tile(otherApp), DockManager.tile(aApp), DockManager.tile(nextApp)]
    dockLists = DockWriter.Lists(pinned: corruptPins, recent: [])
    dockWrites = 0
    let plannedCorrupt = DockManager.plan(corruptPins, accounts: Store.load(), prefs: prefs)
    check(Store.load().isEmpty && Store.loadWhole() == nil
          && plannedCorrupt.compactMap(DockManager.path).contains(DockManager.key(aApp))
          && plannedCorrupt.compactMap(DockManager.path).contains(DockManager.key(nextApp)),
          "DockManager.plan keeps installed profile Dock icons when accounts.json is corrupt")
    check(!DockManager.tidy(accounts: Store.load(), prefs: prefs) && dockWrites == 0
          && dockLists?.pinned.compactMap(DockManager.path) == corruptPins.compactMap(DockManager.path),
          "DockManager.tidy leaves all profile Dock icons intact when accounts.json is corrupt")

    // 9c. an explicitly gone profile (Store.isGone(id)) is still removed by DockManager.plan and DockManager.tidy
    put(Store.configURL.path, #"{"accounts":["# + alphaJSON + "]}")
    prefs.claude = .leave
    let wholeAccounts = Store.load()
    check(Store.loadWhole()?.map(\.id) == ["alpha"] && Store.isGone("gone") && !Store.isGone("alpha"),
          "whole accounts.json marks unlisted profile as gone")
    let withGone = [DockManager.tile(otherApp), DockManager.tile(goneApp)]
    let plannedGone = DockManager.plan(withGone, accounts: wholeAccounts, prefs: prefs)
    check(!plannedGone.compactMap(DockManager.path).contains(DockManager.key(goneApp))
          && plannedGone.compactMap(DockManager.path).contains(DockManager.key(otherApp)),
          "DockManager.plan still removes an explicitly gone profile's Dock icon")
    dockLists = DockWriter.Lists(pinned: withGone, recent: [])
    dockWrites = 0
    check(DockManager.tidy(accounts: wholeAccounts, prefs: prefs) && dockWrites == 1
          && dockLists?.pinned.compactMap(DockManager.path).contains(DockManager.key(goneApp)) == false
          && dockLists?.pinned.compactMap(DockManager.path).contains(DockManager.key(otherApp)) == true,
          "DockManager.tidy still removes an explicitly gone profile's Dock icon")

    // 9d. Cleanup.run records stale Dock entries in removed/cleanup.json only when dry or DockWriter.updateNow succeeds
    let staleTile = DockManager.tile(Installer.appsFolder.appendingPathComponent("cl_audit StaleCheckOnly-\(getpid()).app"))
    func hasDockEntry(_ list: [String]?) -> Bool { (list ?? []).contains { $0.contains("Dock entr") } }
    // (1) dock.lock held by another holder -> updateNow returns false -> not recorded
    try? fm.removeItem(at: Cleanup.recordURL)
    dockLists = DockWriter.Lists(pinned: [DockManager.tile(otherApp), staleTile], recent: [])
    dockWrites = 0
    let lockFD = Darwin.open(dockLock.path, O_RDWR | O_CREAT, 0o600)
    check(lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) == 0, "dock.lock held for Cleanup check")
    let heldRemoved = Cleanup.run("check")
    check(!hasDockEntry(heldRemoved) && !hasDockEntry(Cleanup.lastRecord()?.removed) && dockWrites == 0,
          "Cleanup.run does not record Dock entries when dock.lock is held (\(heldRemoved))")
    flock(lockFD, LOCK_UN); close(lockFD)
    // (2) dock.lock is a symlink -> unopenable -> not recorded
    try? fm.removeItem(at: Cleanup.recordURL)
    try? fm.removeItem(at: dockLock)
    try! fm.createSymbolicLink(atPath: dockLock.path, withDestinationPath: Store.folder.appendingPathComponent("elsewhere-dock").path)
    let linkRemoved = Cleanup.run("check")
    check(!hasDockEntry(linkRemoved) && !hasDockEntry(Cleanup.lastRecord()?.removed) && dockWrites == 0,
          "Cleanup.run does not record Dock entries when dock.lock is a symlink (\(linkRemoved))")
    try? fm.removeItem(at: dockLock)
    // (3) unreadable Dock (first read returns nil, and read turns nil inside updateNow) -> not recorded
    try? fm.removeItem(at: Cleanup.recordURL)
    dockLists = nil
    let nilRemoved = Cleanup.run("check")
    check(!hasDockEntry(nilRemoved) && !hasDockEntry(Cleanup.lastRecord()?.removed),
          "Cleanup.run does not record Dock entries when Dock is unreadable")
    var readCount = 0
    DockWriter.backend = DockWriter.Backend(
        read: { readCount += 1; return readCount == 1 ? DockWriter.Lists(pinned: [DockManager.tile(otherApp), staleTile], recent: []) : nil },
        write: { dockLists = $0; dockWrites += 1 }, restart: {})
    try? fm.removeItem(at: Cleanup.recordURL)
    let raceNilRemoved = Cleanup.run("check")
    check(readCount >= 2 && !hasDockEntry(raceNilRemoved) && !hasDockEntry(Cleanup.lastRecord()?.removed) && dockWrites == 0,
          "Cleanup.run does not record Dock entries when Dock turns unreadable inside updateNow")
    // (4) dry run reports stale Dock entry without writing; live run removes and records it
    dockLists = DockWriter.Lists(pinned: [DockManager.tile(otherApp), staleTile], recent: [])
    DockWriter.backend = DockWriter.Backend(read: { dockLists }, write: { dockLists = $0; dockWrites += 1 }, restart: {})
    try? fm.removeItem(at: Cleanup.recordURL)
    let dryRemoved = Cleanup.run("check", dry: true)
    check(hasDockEntry(dryRemoved) && dockWrites == 0 && Cleanup.lastRecord() == nil,
          "Cleanup.run(dry: true) reports stale Dock entries without writing Dock or cleanup.json")
    let liveRemoved = Cleanup.run("check")
    check(hasDockEntry(liveRemoved) && hasDockEntry(Cleanup.lastRecord()?.removed) && dockWrites == 1
          && dockLists?.pinned.count == 1,
          "Cleanup.run removes and records stale Dock entries when DockWriter.updateNow succeeds")

    // 9e. ID allocation avoids Store.unreadIDs() in SessionsMove.plan and DefaultProfileRunner.makeDefaultProfile
    put(Store.configURL.path, #"{"accounts":["# + alphaJSON + "," + futureNext + "," + futureClaude + "]}")
    let readable = Store.load()
    check(Set(Store.unreadIDs()) == ["next", "claude"], "both unread ids visible to ID allocation")
    let moveEntry = AccountEntry(id: "next", name: "Next", label: "NEXT", configDir: "~/.claude-next")
    let moveFile = SessionsMove.File(
        move: true,
        profiles: [SessionsMove.Profile(id: "next", name: "Next", part: nil, place: 1, inDock: false, accounts: [], entry: moveEntry)],
        general: [:], backups: [:])
    let movePlan = SessionsMove.plan(moveFile, accounts: readable)
    check(movePlan.create.count == 1 && movePlan.create[0].id == "next-2" && movePlan.create[0].entry.id == "next-2",
          "SessionsMove.plan allocates around unread id 'next' (got \(movePlan.create.map(\.id)))")
    if let madeMove = movePlan.create.first?.entry {
        var savedMove = false
        do { try Store.edit { $0 + [madeMove] }; savedMove = true } catch {}
        check(savedMove && Store.load().contains { $0.id == "next-2" },
              "Store.edit accepts SessionsMove.plan's profile without Store.Refused.idTaken")
    }
    let oldDP = AccountEntry(id: "alpha", name: "Alpha", label: "ALPHA", configDir: "~/.claude-alpha")
    let seat = Seat(account: "00000000-0000-4000-8000-000000000001", organization: "00000000-0000-4000-8000-0000000000d1", email: "ann@example.com")
    if case .success(let madeDP) = DefaultProfileRunner.makeDefaultProfile(from: oldDP, among: Store.load(), seat: seat) {
        check(madeDP.id == "claude-2" && madeDP.name == "Claude 2",
              "DefaultProfileRunner.makeDefaultProfile allocates around unread id 'claude' (got id=\(madeDP.id), name=\(madeDP.name))")
        var savedDP = false
        do { try Store.edit { $0 + [madeDP] }; savedDP = true } catch {}
        check(savedDP && Store.load().contains { $0.id == "claude-2" },
              "Store.edit accepts DefaultProfileRunner's profile without Store.Refused.idTaken")
    } else {
        check(false, "DefaultProfileRunner.makeDefaultProfile succeeds with unread id 'claude'")
    }

    // 9f. the other AI tools' profiles (tools.json) are profiles to the clean-up: nothing of theirs is taken for a removed one's
    put(Store.configURL.path, #"{"accounts":["# + alphaJSON + "]}")
    let tools = ToolProfilesStore(baseFolder: Store.folder)
    let tool = ToolProfileEntry(id: "tool-codex-default", provider: .codex, name: "Codex", label: "CDX", folder: home + "/.codex")
    try! tools.save(ToolProfilesDocument(profiles: [tool]))
    try! tools.saveStatus(ToolStatusRecord(profileID: tool.id, provider: .codex, state: "ok"))
    let status = try! tools.statusURL(for: tool.id).path
    let own = AccountRemoval.libraryFiles(bundleID: "\(Installer.managerID).\(tool.id)")[0]
    let orphan = AccountRemoval.libraryFiles(bundleID: "\(Installer.managerID).tool-gone")[0]
    put(own.appendingPathComponent("x").path); put(orphan.appendingPathComponent("x").path)
    let cleaned = Cleanup.run("check")
    check(there(tools.toolsURL.path) && there(status) && there(own.path), "Cleanup.run keeps tools.json, tool-status and what is kept under a tool profile's id (\(cleaned))")
    check(!there(orphan.path), "…while what no profile of either kind owns still goes")
    put(tools.toolsURL.path, "{ not json")
    put(orphan.appendingPathComponent("x").path)
    check(Cleanup.run("check").isEmpty && there(orphan.path) && there(own.path) && there(status), "with a tools file that can't be read, nothing is removed")
    for path in [tools.toolsURL.path, tools.statusDirectoryURL.path, own.path, orphan.path] { try? fm.removeItem(atPath: path) }
}

// MARK: 10. a Dock icon app made, changed, renamed and taken away (Installer, AccountRemoval)
do {
    let realApps = Installer.appsFolder, realLock = (Installer.bundleLockURL, Installer.bundleLockWait)
    let realDock = (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline)
    defer {
        Installer.appsFolder = realApps
        (Installer.bundleLockURL, Installer.bundleLockWait) = realLock
        (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline) = realDock
    }
    try? fm.removeItem(at: Store.folder)
    let apps = URL(fileURLWithPath: home + "/IconApps"), elsewhere = URL(fileURLWithPath: home + "/Elsewhere")
    try! fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    Installer.appsFolder = apps
    Installer.bundleLockWait = 0.2
    check(Installer.bundleLockURL == Store.folder.appendingPathComponent("bundles.lock"), "the lock is bundles.lock in cl_audit's own folder")
    DockWriter.lockURL = Store.folder.appendingPathComponent("dock-check.lock")
    DockWriter.lockWait = 0.2
    DockWriter.inline = true
    var dock = DockWriter.Lists(pinned: [], recent: [])
    DockWriter.backend = DockWriter.Backend(read: { dock }, write: { dock = $0 }, restart: {})

    // a stand-in cl_audit.app: a small program of the system's as the icon host and as the plug-in's
    func makeSource(_ name: String) -> URL {
        let s = URL(fileURLWithPath: home + "/\(name)/cl_audit.app"), tile = "Contents/PlugIns/\(DockTile.bundleName)/Contents"
        for d in ["Contents/Helpers", tile + "/MacOS"] { try! fm.createDirectory(at: s.appendingPathComponent(d), withIntermediateDirectories: true) }
        try! fm.copyItem(atPath: "/usr/bin/true", toPath: Installer.iconHost(in: s).path)
        try! fm.copyItem(atPath: "/usr/bin/true", toPath: s.appendingPathComponent(tile + "/MacOS/DockTile").path)
        try! (["CFBundleIdentifier": "local.usage-n-uf", "CFBundleExecutable": "UsageDock", "CFBundlePackageType": "APPL"] as NSDictionary)
            .write(to: s.appendingPathComponent("Contents/Info.plist"))
        try! (["CFBundleIdentifier": "local.usage-n-uf.docktile", "CFBundleExecutable": "DockTile", "CFBundlePackageType": "BNDL"] as NSDictionary)
            .write(to: s.appendingPathComponent(tile + "/Info.plist"))
        return s
    }
    let source = makeSource("Source")
    /// Every file, folder and link in it with its bytes (a link's: where it leads), and which folder it is itself.
    func snapshot(_ u: URL) -> [String: Data] {
        var out: [String: Data] = [:], st = stat()
        if lstat(u.path, &st) == 0 { out["."] = Data("\(st.st_ino)".utf8) }
        for p in fm.enumerator(atPath: u.path)?.allObjects as? [String] ?? [] {
            let full = u.path + "/" + p
            out[p] = (try? fm.destinationOfSymbolicLink(atPath: full)).map { Data($0.utf8) } ?? fm.contents(atPath: full) ?? Data()
        }
        return out
    }
    func mode(_ u: URL) -> Int { ((try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int) ?? -1 }
    func signed(_ u: URL) -> Bool { Installer.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", u.path]) == 0 }
    func stagings() -> [String] { ((try? fm.contentsOfDirectory(atPath: apps.path)) ?? []).filter { !$0.hasPrefix("cl_audit ") } }
    func program(_ app: URL) -> URL { app.appendingPathComponent("Contents/MacOS/\(Installer.iconProgram)") }
    func plist(_ app: URL) -> URL { app.appendingPathComponent("Contents/Info.plist") }
    func installs(_ e: AccountEntry, at u: URL, from s: URL) -> Error? { do { try Installer.install(e, at: u, source: s); return nil } catch { return error } }
    func flipByte(_ u: URL) {
        let h = try! FileHandle(forUpdating: u), at = try! h.seekToEnd() / 2
        try! h.seek(toOffset: at); let was = try! h.read(upToCount: 1)![0]
        try! h.seek(toOffset: at); try! h.write(contentsOf: Data([was ^ 1])); try! h.close()
    }
    /// The same content behind a link: the file moved elsewhere, a link to it in its place.
    func link(_ u: URL) -> URL {
        let to = elsewhere.appendingPathComponent(UUID().uuidString)
        try! fm.moveItem(at: u, to: to); try! fm.createSymbolicLink(at: u, withDestinationURL: to)
        return to
    }

    let e = AccountEntry(id: "wired", name: "Wired", label: "WIRED", configDir: "~/.claude-wired")
    let app = Installer.appURL(e), printFile = Installer.fingerprintURL(for: e.id)!
    func stale() -> Bool { Installer.needsInstall(e, at: app, source: source) }
    func again() -> Bool { installs(e, at: app, from: source) == nil && !stale() && signed(app) && stagings().isEmpty }

    // 10a. a clean one
    check(app.path.hasPrefix(apps.path + "/") && printFile.path == Store.folder.path + "/icon-fingerprints/wired.json", "everything is in the throwaway home")
    check(stale(), "none there: it has to be made")
    let first = installs(e, at: app, from: source)
    check(first == nil && signed(app), "made and validly signed, the plug-in inside too (\(first.map { "\($0)" } ?? "ok"))")
    check(there(app.path + "/Contents/PlugIns/\(DockTile.bundleName)/Contents/MacOS/DockTile") && there(app.path + "/Contents/Resources/AppIcon.icns")
          && Installer.info(app)?["NSDockTilePlugIn"] as? String == DockTile.bundleName, "…with its plug-in and its icon")
    check(mode(printFile) == 0o600 && mode(Installer.fingerprintsFolder) == 0o700, "its fingerprint is the owner's only")
    check(Installer.storedFingerprint(for: e.id) == (try? IconHostIntegrity.fingerprint(of: app, executableName: Installer.iconProgram)), "…and that of the app in place")
    check(!stale() && stagings().isEmpty, "nothing to make again, and nothing left beside it")
    check(Installer.installed().map(\.id) == ["wired"], "it is the one app installed")

    // 10b. a changed program or Info.plist, with UsageBuild as it was
    let build = Installer.info(app)?["UsageBuild"] as? String, was = snapshot(app)["."]
    flipByte(program(app))
    check(Installer.info(app)?["UsageBuild"] as? String == build && build == Installer.iconStamp(source) && stale(), "one byte of its program changed: made again, whatever its Info.plist says")
    check(again() && snapshot(app)["."] != was, "…whole, by another folder put in its place")
    let more = NSMutableDictionary(contentsOf: plist(app))!; more["LSEnvironment"] = ["A": "b"]; try! more.write(to: plist(app))
    check(stale() && again(), "a key added to its Info.plist: the same")

    // 10c. links in the place of its parts, to the very same bytes
    for part in [program(app), plist(app)] {
        let to = link(part), bytes = fm.contents(atPath: to.path)
        check(stale(), "\(part.lastPathComponent) is a link: made again")
        check(again() && fm.contents(atPath: to.path) == bytes, "…and what the link led to isn't touched")
    }

    // 10d. the fingerprint gone, damaged, or a link
    try! fm.removeItem(at: printFile)
    check(stale() && again(), "no fingerprint (an app of an earlier version): made again, once")
    put(printFile.path, "{ not json")
    check(stale() && again(), "a damaged one: the same")
    let led = link(printFile), ledBytes = fm.contents(atPath: led.path)
    check(stale(), "a link to a good one isn't read")
    check(again() && mode(printFile) == 0o600 && (try? fm.destinationOfSymbolicLink(atPath: printFile.path)) == nil && fm.contents(atPath: led.path) == ledBytes, "…and is replaced, never written through")
    for bad in ["", ".", "..", "../x", "a/b", "a/\u{301}b", "a\0b", ".x"] { check(Installer.fingerprintURL(for: bad) == nil, "no fingerprint file for the id \(bad.debugDescription)") }
    let outside = AccountEntry(id: "../../out", name: "Out", label: "O", configDir: "~/.claude-out")
    check(installs(outside, at: Installer.appURL(outside), from: source) != nil && !there(Installer.appURL(outside).path), "a profile of such an id gets no app")

    // 10e. an install that fails leaves everything as it was
    let whole = snapshot(app), kept = fm.contents(atPath: printFile.path)
    func untouched() -> Bool { snapshot(app) == whole && fm.contents(atPath: printFile.path) == kept && stagings().isEmpty && !stale() }
    let noHost = makeSource("NoHost"); try! fm.removeItem(at: Installer.iconHost(in: noHost))
    check(installs(e, at: app, from: noHost) != nil && untouched(), "a cl_audit without the icon host: refused, the app and its fingerprint untouched")
    let badHost = makeSource("BadHost"); try! fm.removeItem(at: Installer.iconHost(in: badHost))
    try! fm.createDirectory(at: Installer.iconHost(in: badHost), withIntermediateDirectories: true)
    check(installs(e, at: app, from: badHost) != nil && untouched(), "one that fails half-way (what was staged can't be signed): the same, and nothing left beside it")
    try! fm.createDirectory(at: apps.appendingPathComponent(Installer.stagingPrefix + "old/Contents"), withIntermediateDirectories: true)
    check(Installer.installed().count == 1 && again(), "what a stopped install left isn't taken for an app, and goes with the next one")

    // 10f. a link in the app's place
    let linked = AccountEntry(id: "linked", name: "Linked", label: "L", configDir: "~/.claude-linked"), target = elsewhere.appendingPathComponent("Target.app")
    put(target.path + "/Contents/keep.txt")
    try! fm.createSymbolicLink(at: Installer.appURL(linked), withDestinationURL: target)
    let theirs = snapshot(target)
    check(installs(linked, at: Installer.appURL(linked), from: source) as? BundleSwapError == .destinationSymlinkRefused, "an install onto a link is refused")
    check(snapshot(target) == theirs && (try? fm.destinationOfSymbolicLink(atPath: Installer.appURL(linked).path)) == target.path && !there(Installer.fingerprintURL(for: "linked")!.path) && stagings().isEmpty,
          "…the link and what it leads to stay, and no fingerprint is kept")

    // 10g. without the lock nothing changes
    var renamed = e; renamed.name = "Renamed"
    let to = Installer.appURL(renamed)
    var red = e; red.frame = nil; red.color = type(of: e.color).allCases.first { $0 != e.color }!
    check(!Installer.lookDiffers(e, at: app) && Installer.lookDiffers(red, at: app), "another colour is another look")
    let now = snapshot(app), nowKept = fm.contents(atPath: printFile.path)
    func nothingChanged() -> Bool { snapshot(app) == now && fm.contents(atPath: printFile.path) == nowKept && stagings().isEmpty && !there(to.path) }
    func allRefused(_ why: BundleSwapError) {
        check(installs(e, at: app, from: source) as? BundleSwapError == why, "\(why): install throws it")
        check(!Installer.move(app, to: to, for: renamed), "\(why): no rename")
        let said = DockIconSync.sync([renamed], source: source)
        check(said.count == 1 && said[0].contains(why.description), "\(why): sync does nothing and says why (\(said))")
        let redrew = DockIconSync.refreshLooks([red], source: source)
        check(redrew.count == 1 && redrew[0].contains(why.description), "\(why): no redraw (\(redrew))")
        check(!AccountRemoval.removeDockApp(id: e.id, app: app), "\(why): no removal")
        check(nothingChanged(), "\(why): the app and its fingerprint are untouched")
    }
    let holder = Darwin.open(Installer.bundleLockURL.path, O_RDWR | O_CREAT, 0o600)
    check(holder >= 0 && flock(holder, LOCK_EX | LOCK_NB) == 0, "another one holds the lock (and none is left held by the installs before)")
    allRefused(.lockTimeout)
    flock(holder, LOCK_UN); close(holder)
    Installer.bundleLockURL = Store.folder.appendingPathComponent("linked.lock")
    try! fm.createSymbolicLink(at: Installer.bundleLockURL, withDestinationURL: elsewhere.appendingPathComponent("made-by-link"))
    allRefused(.lockSymlinkRefused)
    check(!there(elsewhere.path + "/made-by-link"), "…and nothing is made where the link leads")
    Installer.bundleLockURL = URL(fileURLWithPath: home + "/no-folder/bundles.lock")
    check(DockIconSync.refreshLooks([e], source: source).isEmpty && AccountRemoval.removeDockApp(id: "none", app: apps.appendingPathComponent("cl_audit None.app")) && !there(home + "/no-folder"),
          "nothing to redraw or remove: no lock is taken, and no folder made for it")
    Installer.bundleLockURL = realLock.0

    // 10h. a rename
    try! fm.createSymbolicLink(at: to, withDestinationURL: target)
    check(!Installer.move(app, to: to, for: renamed) && snapshot(target) == theirs && (try? fm.destinationOfSymbolicLink(atPath: to.path)) == target.path && snapshot(app) == now, "a rename onto a link is refused, and nothing moves")
    try! fm.removeItem(at: to)
    flipByte(program(app))
    let changed = snapshot(app)
    check(!Installer.move(app, to: to, for: renamed) && snapshot(app) == changed && fm.contents(atPath: printFile.path) == nowKept, "a changed app isn't renamed: that would sign it anew")
    check(again() && Installer.move(app, to: to, for: renamed) && !there(app.path), "a good one is")
    check(!Installer.needsInstall(renamed, at: to, source: source) && signed(to) && mode(printFile) == 0o600 && Installer.info(to)?["CFBundleName"] as? String == "cl_audit Renamed", "…with its new name, signature and fingerprint: nothing to make again")
    flipByte(program(to))
    check(Installer.needsInstall(renamed, at: to, source: source), "…and a change after it is seen")

    // 10i. its removal, either way, takes the fingerprint
    check(installs(renamed, at: to, from: source) == nil && there(printFile.path), "made again")
    check(AccountRemoval.removeDockApp(id: e.id, app: to) && !there(to.path) && !there(printFile.path), "removeDockApp: the app and its fingerprint are gone")
    check(again() && there(printFile.path), "made again")
    try! fm.removeItem(at: app)
    AccountRemoval.purgeApp(id: e.id, app: app)
    check(!there(printFile.path), "purgeApp: the fingerprint is gone")

    // 10j. sync: one lock for all of it
    try! fm.removeItem(at: Installer.appURL(linked))
    let b = AccountEntry(id: "second", name: "Second", label: "SECOND", configDir: "~/.claude-second")
    func prints() -> [String] { ((try? fm.contentsOfDirectory(atPath: Installer.fingerprintsFolder.path)) ?? []).sorted() }
    func names() -> [String] { ((try? fm.contentsOfDirectory(atPath: apps.path)) ?? []).sorted() }
    func sync(_ list: [AccountEntry]) -> [String] {
        put(Store.configURL.path, #"{"accounts":["# + list.map { String(decoding: try! JSONEncoder().encode($0), as: UTF8.self) }.joined(separator: ",") + "]}")
        return DockIconSync.sync(list, source: source)
    }
    check(sync([e, b]) == ["installed cl_audit Wired", "installed cl_audit Second"] && prints() == ["second.json", "wired.json"], "two profiles: two apps, two fingerprints")
    check(sync([e, b]).isEmpty, "again: nothing to do")
    flipByte(program(app))
    check(sync([e, b]) == ["installed cl_audit Wired"] && !stale(), "one changed: it alone is made again")
    check(sync([renamed, b]) == ["renamed cl_audit Wired → cl_audit Renamed"] && !Installer.needsInstall(renamed, at: to, source: source), "a rename keeps the app: nothing is made again after it")
    try! fm.createSymbolicLink(at: app, withDestinationURL: target)
    check(sync([e, b]).first?.hasPrefix("couldn't rename cl_audit Renamed") == true && there(to.path) && snapshot(target) == theirs, "a link in the new name's place: the app stays under its old one")
    try! fm.removeItem(at: app)
    red.name = "Renamed"
    check(DockIconSync.refreshLooks([red, b], source: source) == ["redrew cl_audit Renamed"] && !Installer.needsInstall(red, at: to, source: source), "a new colour: redrawn, and nothing to make again")
    var off = b; off.enabled = false
    check(sync([red, off]) == ["removed cl_audit Second"] && prints() == ["wired.json"], "a disabled profile's app goes with its fingerprint")
    put(Installer.fingerprintsFolder.path + "/stray.json", "{}")
    check(sync([]).sorted() == ["cleaned up stray", "removed cl_audit Renamed"] && prints().isEmpty && names().isEmpty, "no profile left: no app, no fingerprint, nor one whose app was gone already")
    check((try? BundleSwapLock.acquire(at: Installer.bundleLockURL, timeout: 0)) != nil, "and the lock is free")

    // 10k. its program is run to forget its login item only while it is as cl_audit made it. The program here is a script that says it ran;
    // a cl_audit.app without the plug-in has the stamp "unknown", as this check's own folder does, so the app counts as this build's
    let ran = home + "/ran"
    let scripted = makeSource("Scripted")
    try! fm.removeItem(at: Installer.iconHost(in: scripted)); try! fm.removeItem(at: scripted.appendingPathComponent("Contents/PlugIns"))
    put(Installer.iconHost(in: scripted).path, "#!/bin/sh\necho \"$@\" >> '\(ran)'\n")
    try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Installer.iconHost(in: scripted).path)
    func made() -> Bool {
        try? fm.removeItem(atPath: ran)
        return installs(e, at: app, from: scripted) == nil && Installer.isAsMade(app, id: e.id) && there(printFile.path)
            && Installer.info(app)?["UsageBuild"] as? String == LegacyCleanup.thisApp.map(Installer.iconStamp)
    }
    func gone() -> Bool { Installer.isAbsent(app) && Installer.isAbsent(printFile) }
    check(made() && AccountRemoval.removeDockApp(id: e.id, app: app) && gone(), "a good app is removed, with its fingerprint")
    check((try? String(contentsOfFile: ran, encoding: .utf8)) == "--forget-login-item\n", "…after its program ran once, to forget its login item")
    check(made(), "made again")
    try! Data("#!/bin/sh\necho changed >> '\(ran)'\n".utf8).write(to: program(app))
    check(AccountRemoval.removeDockApp(id: e.id, app: app) && gone() && !there(ran), "a changed program is never run; the app and its fingerprint go all the same")
    check(made(), "made again")
    let behind = link(app)
    let behindWas = snapshot(behind)
    check(AccountRemoval.removeDockApp(id: e.id, app: app) && gone() && !there(ran), "nor is one behind a link in the app's place: the link and the fingerprint go")
    check(!behindWas.isEmpty && snapshot(behind) == behindWas, "…and what the link led to stays")
    check(made(), "made again")
    try! fm.removeItem(at: printFile)
    check(AccountRemoval.removeDockApp(id: e.id, app: app) && gone() && !there(ran), "nor one without a fingerprint")
    try! fm.createSymbolicLink(atPath: app.path, withDestinationPath: elsewhere.path + "/nowhere")
    check(AccountRemoval.removeDockApp(id: e.id, app: app) && gone(), "a link that leads nowhere goes too")
    // (by its text: the agent's own app is needed to run it)
    let legacyText = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/LegacyCleanup.swift"), encoding: .utf8)) ?? ""
    let forgets = legacyText.range(of: "static func forgetLoginItems(").map { legacyText[$0.upperBound...] } ?? ""
    if let asks = forgets.range(of: "Installer.isAsMade(url, id: id)"), let runs = forgets.range(of: "[\"--forget-login-item\"]") {
        check(asks.lowerBound < runs.lowerBound, "the agent's own round asks the same before it runs one")
    } else { check(false, "the agent's own round asks the same before it runs one") }

    // 10l. what came of a removal
    check(made(), "made again")
    let good = snapshot(app)
    func outcome() -> DockAppRemovalOutcome { AccountRemoval.removeDockAppOutcome(id: e.id, app: app) }
    func leftAlone(_ what: String) { check(snapshot(app) == good && there(printFile.path) && !there(ran), "\(what): the app and its fingerprint are untouched, and nothing was run") }
    func hold() -> Int32 {
        let fd = Darwin.open(Installer.bundleLockURL.path, O_RDWR | O_CREAT, 0o600)
        check(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0, "another one holds the lock")
        return fd
    }
    func letGo(_ fd: Int32) { flock(fd, LOCK_UN); close(fd) }
    var held = hold()
    check(outcome() == .busy, "the lock held for the whole wait: busy"); leftAlone("busy")
    letGo(held)
    Installer.bundleLockURL = Store.folder.appendingPathComponent("linked.lock")
    check(Installer.isLink(Installer.bundleLockURL) && outcome() == .failed, "a link in the lock's place: failed, not busy"); leftAlone("a link")
    Installer.bundleLockURL = Store.folder.appendingPathComponent("folder.lock")
    try! fm.createDirectory(at: Installer.bundleLockURL, withIntermediateDirectories: true)
    check(outcome() == .failed, "a folder in its place: the same"); leftAlone("a folder")
    Installer.bundleLockURL = realLock.0
    check(AccountRemoval.removeDockAppOutcome(id: e.id, app: app, unless: { true }) == .wanted, "wanted again by the time the lock is held: left alone"); leftAlone("wanted")
    try! fm.removeItem(at: app)
    held = hold()
    check(outcome() == .busy && there(printFile.path), "a fingerprint left without its app goes only under the lock")
    letGo(held)
    check(outcome() == .removed && gone(), "…and then does")
    held = hold()
    check(outcome() == .removed, "neither there: removed, without the lock")
    letGo(held)

    // 10m. names no app can have, and an Applications folder reached through a link
    for bad in ["../out", "a/b", "a/\u{301}b", "a\0b"] {
        let odd = AccountEntry(id: "odd", name: bad, label: "ODD", configDir: "~/.claude-odd")
        check(installs(odd, at: Installer.appURL(odd), from: source) != nil && names().isEmpty && !there(Installer.fingerprintURL(for: "odd")!.path), "no app is made for the name \(bad.debugDescription), nor a folder")
    }
    check(sync([e]) == ["installed cl_audit Wired"], "one of a good name is")
    var slashed = e; slashed.name = "a/b"
    let whole2 = snapshot(app)
    check(sync([slashed]).first?.hasPrefix("couldn't rename cl_audit Wired") == true && snapshot(app) == whole2 && names() == ["cl_audit Wired.app"], "a name with a / given to it later: the app stays under its old one")
    let way = URL(fileURLWithPath: home + "/LinkedApps")
    try! fm.createSymbolicLink(at: way, withDestinationURL: apps)
    Installer.appsFolder = way
    check(sync([e]).isEmpty && snapshot(app) == whole2, "the folder reached through a link: the app there is the profile's, and nothing is moved or made again")
    Installer.appsFolder = apps
    check(sync([]) == ["removed cl_audit Wired"] && names().isEmpty, "all gone")
}

// MARK: 11. Usage in the Dock off: the agent takes the app away (AgentRules)
/// Stands in for the removal itself: notes each call, and answers as told (the last answer again and again).
final class Taker: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(id: String, path: String, main: Bool)] = [], answers: [DockAppRemovalOutcome]
    /// Holds the first call until it is signalled.
    let first: DispatchSemaphore?
    init(_ answers: [DockAppRemovalOutcome], holdingFirst: Bool = false) { self.answers = answers; first = holdingFirst ? DispatchSemaphore(value: 0) : nil }
    var calls: [(id: String, path: String, main: Bool)] { lock.lock(); defer { lock.unlock() }; return seen }
    func take(_ id: String, _ app: URL) -> DockAppRemovalOutcome {
        lock.lock()
        seen.append((id, app.path, Thread.isMainThread))
        let n = seen.count, answer = answers.count > 1 ? answers.removeFirst() : answers[0]
        lock.unlock()
        if n == 1 { first?.wait() }
        return answer
    }
}
do {
    let realApps = Installer.appsFolder, realWait = Installer.bundleLockWait, realRead = DockManager.readPins
    let realDock = (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline)
    let realClaude = Processes.claudeAppsSeam
    let domain = "cl_audit-checks-rules-\(getpid())", d = UserDefaults(suiteName: domain)!
    defer {
        Installer.appsFolder = realApps; Installer.bundleLockWait = realWait; DockManager.readPins = realRead
        (DockWriter.backend, DockWriter.lockURL, DockWriter.lockWait, DockWriter.inline) = realDock
        Processes.claudeAppsSeam = realClaude
        d.removePersistentDomain(forName: domain)
    }
    let apps = URL(fileURLWithPath: home + "/RuledApps")
    Installer.appsFolder = apps
    Processes.claudeAppsSeam = { [] }
    DockWriter.lockURL = Store.folder.appendingPathComponent("dock-check.lock"); DockWriter.lockWait = 0.2; DockWriter.inline = true
    var dock = DockWriter.Lists(pinned: [], recent: [])
    DockWriter.backend = DockWriter.Backend(read: { dock }, write: { dock = $0 }, restart: {})
    DockManager.readPins = { dock.pinned }
    // (this login session seen already: the rules start no Dock icon as at a login)
    d.set(AgentRules.consoleLoginTime()?.timeIntervalSince1970 ?? 0, forKey: "loginSession")

    let id = "ruled", on = AccountEntry(id: id, name: "Ruled", label: "RULED", configDir: "~/.claude-ruled")
    var off = on; off.iconHidden = true
    let other = AccountEntry(id: "other", name: "Other", label: "OTHER", configDir: "~/.claude-other")
    let app = Installer.appURL(on)
    check(on.runs.dockIcon && !off.runs.dockIcon, "the profile's switch, on and off")
    func save(_ list: [AccountEntry]) {
        put(Store.configURL.path, #"{"accounts":["# + list.map { String(decoding: try! JSONEncoder().encode($0), as: UTF8.self) }.joined(separator: ",") + "]}")
    }
    func spin(_ seconds: Double = 5, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    /// Its app installed and pinned, its switch as `list` has it, and the agent told.
    func say(_ rules: AgentRules, _ list: [AccountEntry]) {
        if list.contains(where: { $0.id == id && $0.runs.dockIcon }) { dock.pinned = [DockManager.tile(app)] }
        save(list); rules.update(list)
    }
    func start(_ taker: Taker, retry: TimeInterval) -> AgentRules {
        try? fm.removeItem(at: apps)
        put(app.path + "/Contents/keep.txt")
        try! (["CFBundleIdentifier": "\(Installer.managerID).\(id)", "UsageAccountID": id] as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"))
        dock.pinned = [DockManager.tile(app)]
        save([on, other])
        let rules = AgentRules(defaults: d, removeDockApp: { taker.take($0, $1) }, takeAwayRetry: retry)
        check(rules.removing.isEmpty && taker.calls.isEmpty, "on and in the Dock: nothing is taken away")
        return rules
    }

    // 11a. off, on and off again before the next try
    do {
        let taker = Taker([.busy]), rules = start(taker, retry: 60)
        say(rules, [off, other]); spin { rules.takeAwayWork[id] != nil }
        let waiting = rules.takeAwayWork[id]
        check(taker.calls.count == 1 && waiting != nil && rules.removing == [id], "off while another one changes the apps: another try waits")
        check(taker.calls.allSatisfy { $0.id == id && $0.path == app.path && !$0.main }, "…and none runs on the main thread")
        say(rules, [on, other])
        check(waiting?.isCancelled == true && rules.takeAwayWork.isEmpty && rules.removing.isEmpty, "on again: the try is called off, and nothing is being removed")
        say(rules, [off, other]); spin { taker.calls.count == 2 }
        check(taker.calls.count == 2 && rules.removing == [id], "off again at once: a removal of its own, not dropped")
    }
    // 11b. on and off again while a try still runs: what that one says no longer counts
    do {
        let taker = Taker([.failed, .busy], holdingFirst: true), rules = start(taker, retry: 60)
        say(rules, [off, other]); spin { taker.calls.count == 1 }
        say(rules, [on, other])
        check(rules.removing.isEmpty, "on again while it runs: nothing is being removed")
        say(rules, [off, other]); spin { rules.takeAwayWork[id] != nil }
        let second = rules.takeAwayWork[id]
        taker.first?.signal(); spin(0.3)
        check(taker.calls.count == 2 && second != nil && second?.isCancelled == false && rules.takeAwayWork[id] === second && rules.removing == [id],
              "the first one's late answer changes nothing of the second's")
    }
    // 11c. it went just as it was turned on again: pinned once cl_audit has made it again
    do {
        let taker = Taker([.removed], holdingFirst: true), rules = start(taker, retry: 60)
        say(rules, [off, other]); spin { taker.calls.count == 1 }
        say(rules, [on, other])
        dock.pinned = []
        taker.first?.signal(); spin { !dock.pinned.isEmpty }
        check(dock.pinned.compactMap(DockManager.path) == [DockManager.key(app)] && rules.removing.isEmpty, "gone just as it was turned on: it gets its pin again")
    }
    // 11d. no other try where none helps, and an end to them where one might
    do {
        let taker = Taker([.failed]), rules = start(taker, retry: 0.02)
        say(rules, [off, other]); spin { taker.calls.count == 1 && rules.removing.isEmpty }
        spin(0.3)
        check(taker.calls.count == 1 && rules.removing.isEmpty && rules.takeAwayWork.isEmpty, "no lock to be had: one try, and it is over")
        rules.tick(); spin(0.2)
        check(taker.calls.count == 1, "…nor does the next look start it over")
        say(rules, [on, other]); say(rules, [off, other]); spin { taker.calls.count == 2 }
        check(taker.calls.count == 2, "…but its switch does")
    }
    do {
        let taker = Taker([.busy]), rules = start(taker, retry: 0.02)
        say(rules, [off, other]); spin { taker.calls.count >= AgentRules.maxTakeAwayAttempts && rules.removing.isEmpty }
        spin(0.3)
        check(AgentRules.maxTakeAwayAttempts == 5 && taker.calls.count == 5 && rules.removing.isEmpty && rules.takeAwayWork.isEmpty, "always busy: five tries, then it is over (\(taker.calls.count))")
        rules.tick(); spin(0.2)
        check(taker.calls.count == 5, "…and the next look doesn't start them over")
    }
    // 11e. renamed between two tries
    do {
        let taker = Taker([.busy, .removed]), rules = start(taker, retry: 0.3)
        say(rules, [off, other]); spin { taker.calls.count == 1 }
        var renamed = off; renamed.name = "Ruled anew"
        say(rules, [renamed, other]); spin { taker.calls.count == 2 && rules.removing.isEmpty }
        check(taker.calls.map(\.path) == [app.path, Installer.appURL(renamed).path] && rules.removing.isEmpty, "a new name between two tries: the next takes the app of that name (\(taker.calls.map(\.path)))")
    }
    // 11f. the profile gone between two tries
    do {
        let taker = Taker([.busy]), rules = start(taker, retry: 0.2)
        say(rules, [off, other]); spin { rules.takeAwayWork[id] != nil }
        let waiting = rules.takeAwayWork[id]
        say(rules, [other])
        check(waiting?.isCancelled == true && rules.removing.isEmpty && rules.takeAwayWork.isEmpty, "the profile is gone: its next try is called off")
        spin(0.5)
        check(taker.calls.count == 1, "…and none comes")
    }
    // 11g. the removal itself, the lock held at first
    do {
        _ = start(Taker([.busy]), retry: 60)
        let rules = AgentRules(defaults: d, takeAwayRetry: 0.2)
        Installer.bundleLockWait = 0.5
        let holder = Darwin.open(Installer.bundleLockURL.path, O_RDWR | O_CREAT, 0o600)
        check(holder >= 0 && flock(holder, LOCK_EX | LOCK_NB) == 0, "another one holds the lock")
        let from = Date()
        say(rules, [off, other])
        let took = Date().timeIntervalSince(from)
        check(took < 0.4, "the main thread doesn't wait for it (\(took))")
        spin { rules.takeAwayWork[id] != nil }
        check(rules.takeAwayWork[id] != nil && there(app.path), "the app is still there, and another try waits")
        flock(holder, LOCK_UN); close(holder)
        spin { rules.removing.isEmpty }
        check(!there(app.path) && rules.removing.isEmpty && rules.takeAwayWork.isEmpty, "the lock free: it is gone")
        put(app.path + "/Contents/keep.txt")
        save([on, other])
        check(AgentRules.removeUnlessWanted(id, app) == .wanted && there(app.path), "on in the profiles file by then: it stays")
        put(Store.configURL.path, "{ not json")
        check(AgentRules.removeUnlessWanted(id, app) == .wanted && there(app.path), "nor is it taken away on a file that can't be read")
    }

    // Several switches turned together: the Dock is written and restarted once each way
    let leftApp = URL(fileURLWithPath: "/Applications/Left.app"), rightApp = URL(fileURLWithPath: "/Applications/Right.app")
    let left = DockManager.tile(leftApp), right = DockManager.tile(rightApp)
    var writes = 0, restarts = 0
    DockWriter.backend = DockWriter.Backend(read: { dock }, write: { dock = $0; writes += 1 }, restart: { restarts += 1 })
    func order() -> [String] { dock.pinned.compactMap(DockManager.path) }
    func profiles(_ ids: [String], on: Bool) -> [AccountEntry] {
        ids.map {
            var e = AccountEntry(id: $0, name: $0, label: $0.uppercased(), configDir: "~/.claude-\($0)")
            e.iconHidden = !on
            return e
        }
    }
    func install(_ list: [AccountEntry]) {
        for e in list {
            let app = Installer.appURL(e)
            put(app.path + "/Contents/keep.txt")
            try! (["CFBundleIdentifier": Installer.bundleID(e), "UsageAccountID": e.id] as NSDictionary)
                .write(to: app.appendingPathComponent("Contents/Info.plist"))
        }
    }
    // 11h. on, off, and one of them back on before the write
    do {
        try? fm.removeItem(at: apps)
        let ids = ["batch-a", "batch-b", "batch-c"]
        let offs = profiles(ids, on: false), ons = profiles(ids, on: true)
        let bundles = ons.map(Installer.appURL), keys = bundles.map(DockManager.key)
        dock = DockWriter.Lists(pinned: [left, right], recent: [])
        save(offs)
        let taker = Taker([.removed])
        var launched: [String] = []
        let rules = AgentRules(defaults: d, removeDockApp: { taker.take($0, $1) }, takeAwayRetry: 60,
                               pinWait: 0, launchDock: { launched.append($0.path) })
        install(ons)            // cl_audit makes them
        // each remembers the one before it, which comes back in the same batch
        for (i, place) in ([DockManager.key(leftApp)] + keys.dropLast()).enumerated() { d.set(place, forKey: "dockPlace.\(ids[i])") }
        let allPinned = [DockManager.key(leftApp)] + keys + [DockManager.key(rightApp)]
        say(rules, ons)
        check(writes == 1 && restarts == 1, "three turned on: one Dock write and one restart (writes=\(writes), restarts=\(restarts))")
        check(order() == allPinned, "…all three pinned in their places: \(order())")
        check(rules.pinning.isEmpty && launched == bundles.map(\.path), "…none still being pinned, and each started once")

        writes = 0; restarts = 0
        say(rules, offs); spin { taker.calls.count == 3 && rules.removing.isEmpty }
        check(writes == 1 && restarts == 1, "three turned off: one Dock write and one restart (writes=\(writes), restarts=\(restarts))")
        check(order() == [leftApp, rightApp].map(DockManager.key), "…all three unpinned: \(order())")
        check(taker.calls.count == 3 && Set(taker.calls.map(\.id)) == Set(ids) && taker.calls.allSatisfy { !$0.main } && rules.removing.isEmpty,
              "…and all three apps taken away, off the main thread (\(taker.calls.map(\.id)))")
        check(ids.map { d.string(forKey: "dockPlace.\($0)") } == [DockManager.key(leftApp)] + keys.dropLast(),
              "…each place remembered as it was before any of them went")

        say(rules, ons)
        check(order() == allPinned, "on again: back where they were")
        // the lock held by another writer, so the write for the three waits while one is turned on again
        DockWriter.inline = false; DockWriter.lockWait = 30
        let holder = Darwin.open(DockWriter.lockURL.path, O_RDWR | O_CREAT, 0o600)
        check(holder >= 0 && flock(holder, LOCK_EX | LOCK_NB) == 0, "another one holds the Dock's lock")
        writes = 0; restarts = 0
        say(rules, offs)
        check(rules.removing == Set(ids) && writes == 0, "three being removed, nothing written yet")
        say(rules, [ons[0], offs[1], offs[2]])
        check(rules.removing == Set(ids.dropFirst()), "one turned on meanwhile is no longer being removed")
        flock(holder, LOCK_UN); close(holder)
        spin(20) { taker.calls.count == 5 && rules.removing.isEmpty }
        spin(0.3)
        DockWriter.inline = true; DockWriter.lockWait = 0.2
        check(writes == 1 && restarts == 1 && order() == [DockManager.key(leftApp), keys[0], DockManager.key(rightApp)],
              "the other two go in one write, and it stays pinned (writes=\(writes), restarts=\(restarts), \(order()))")
        check(taker.calls.count == 5 && Set(taker.calls.dropFirst(3).map(\.id)) == Set(ids.dropFirst()) && rules.removing.isEmpty,
              "…its app is left, and only the other two are taken away (\(taker.calls.map(\.id)))")
    }
    // 11i. several found off when the agent starts
    do {
        try? fm.removeItem(at: apps)
        let ids = ["tidy-a", "tidy-b", "tidy-c"], offs = profiles(ids, on: false)
        install(offs)
        dock = DockWriter.Lists(pinned: [left] + offs.map { DockManager.tile(Installer.appURL($0)) } + [right], recent: [])
        save(offs)
        writes = 0; restarts = 0
        let taker = Taker([.removed])
        let rules = AgentRules(defaults: d, removeDockApp: { taker.take($0, $1) }, takeAwayRetry: 60, pinWait: 0, launchDock: { _ in })
        spin { taker.calls.count == 3 && rules.removing.isEmpty }
        check(writes == 1 && restarts == 1 && order() == [leftApp, rightApp].map(DockManager.key) && Set(taker.calls.map(\.id)) == Set(ids),
              "off when the agent starts: all three go with one Dock write (writes=\(writes), restarts=\(restarts))")
    }
}

// MARK: 12. the clean-up once more, the data folder already gone (last: it closes this process's writers for good)
do {
    let apps = URL(fileURLWithPath: home + "/LeftApps")
    let left = apps.appendingPathComponent("cl_audit Left.app"), id = "removal-left-\(getpid())"
    try? fm.removeItem(at: apps)
    try! fm.createDirectory(at: left.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    (["CFBundleIdentifier": "\(Installer.managerID).\(id)", "UsageAccountID": id] as NSDictionary)
        .write(to: left.appendingPathComponent("Contents/Info.plist"), atomically: true)
    Installer.appsFolder = apps
    DockWriter.backend = DockWriter.Backend(read: { DockWriter.Lists(pinned: [], recent: []) }, write: { _ in }, restart: {})
    try? fm.removeItem(at: Store.folder)
    emptyBin(); refuse = [left.lastPathComponent]          // (something is left, so no preference of anyone's is removed)
    // (`run` goes on to the real steps: only with the backups at their own place, which is inside the data folder)
    if Uninstall.backupsPlace() == BackupPrefs.defaultPlace {
        let r = Uninstall.run(deleteConfig: [], deleteWindow: [], trash: nil, claude: nil, agentWaits: true, log: { _ in })
        let data = r.items.filter { $0.url == Store.folder }
        check(r.refused == nil && data.map(\.outcome) == [.absent], "the data folder already gone: run goes through and says it wasn't there (\(data.map(\.outcome)))")
        check(r.failed.map(\.url.lastPathComponent) == [left.lastPathComponent], "…and what is still there is tried again")
        check(Uninstall.flows == nil && Installer.isAbsent(Store.folder) && !there(bin + "/" + Store.folder.lastPathComponent),
              "…without making the folder again, or putting a second one in the Trash")
    } else { check(false, "a backups folder is chosen in this home: run isn't tried") }
    refuse = []
}

print(failed == 0 ? "removal: \(passed) checks passed" : "removal: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
