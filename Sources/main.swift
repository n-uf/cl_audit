import AppKit
@preconcurrency import UserNotifications
import WidgetKit
import os
import audit_ui  // the screens module (Modules/audit_ui/): new UI goes there, not in Sources/ (CLAUDE.md)

// Command-line modes, used by build.sh and for checking icon styles:
//   --sync                       install/update one icon app per account in accounts.json, then exit
//   --render-iconset DIR LABEL   write the static icon as an .iconset folder
//   --render-app-iconset DIR [STYLE]   the app's own icon (AppIcon.swift) as an .iconset folder
//   --render-app-icon OUT.png STYLE [PIXELS [PLATE DISPLAY KEYS SLOT]]   one app icon design (the last four: Front panel's look)
//   --render-preview OUT.png STYLE LABEL FIVEHOUR WEEKLY [COLOR [FRAME]]   one sample icon
//   --widget-reload KIND         (run by the agent) macOS draws that widget again (the Capacity widget's kind, or the Claude usage one's)
//   --agent-status | --agent-register | --agent-unregister   the cl_audit agent's background item, for checking
//   --cleanup [--dry-run]        the agent's clean-up now (or only list what it would remove)
//   --post-alert ID TITLE [BODY [THREAD [SWITCH_KEY [back]]]]   (run by the agent) one alert from cl_audit, if alerts
//                                are allowed; with a switch key, a "Switch account…" button that opens the Switch page
//                                (back: "Switch back…" and "Stay")
//   --uninstall [--yes] [--delete-folders=ID,ID]   list what Uninstall removes, or (--yes) do it
//   --uninstall-trash            (run by the agent, once the person said so) cl_audit.app is in the Trash: its data goes there too
//   --waiting-alert ID TITLE THREAD sound|silent   (run by the agent) one Waiting on you notification
//   --waiting-clear ID...        (run by the agent) Waiting on you notifications taken back
//   --measure-storage            what cl_audit's data takes on the disk, by category, as JSON (StorageMeasure.swift): sums only,
//                                nothing written, no name, path, id or address in it

let args = CommandLine.arguments

// Whatever runs below, no reply or request is kept in a URL cache (DirectTransport).
DirectTransport.disableSharedURLCache()

// First of all, before anything of the app's starts: it only looks. The profile list's ids are read here on their own, as the
// app's loading of the list may tidy and save it.
if args.count >= 2, args[1] == "--measure-storage" {
    let ids = SafeRead.whole(AppPlaces.configURL.path).flatMap(StorageMeasure.profileIDs)
    var report = StorageMeasure.measure(folder: AppPlaces.folder, profiles: ids, dockIconApps: Installer.installed().map(\.url))
    // (the settings app's domain, whichever program this runs as: its own standard one, or the suite)
    let prefs = Bundle.main.bundleIdentifier == Installer.managerID ? UserDefaults.standard : UserDefaults(suiteName: Installer.managerID)
    report.backupsKeptElsewhere = !(prefs?.string(forKey: BackupPrefs.placeKey) ?? "").isEmpty
    print(report.json)
    exit(0)
}

// Every role below that shows an address (the settings app, the agent, and the renders) takes the "Show emails"
// setting first: hidden unless it says shown (AddressSettings).
AddressSettings.start()

if args.count >= 2, args[1] == "--sync" {
    guard Store.exists else {
        print("No accounts yet: open “cl_audit” to add them.")
        exit(0)
    }
    DockWriter.inline = true             // the Dock is changed before this run ends
    guard let list = Store.loadChecked() else { print("The profiles file can't be read; nothing changed."); exit(1) }
    let log = DockIconSync.sync(list)
    print(log.isEmpty ? "icons are up to date" : log.joined(separator: "\n"))
    print(Agent.ensureRunning())
    // macOS redraws placed widgets only when their app asks (or on its own schedule, which can take hours): after an
    // update the widgets get the new widget program's drawing now, from summaries that are there
    PublicSummariesWriter.start()
    WidgetCenter.shared.reloadAllTimelines()
    RunLoop.current.run(until: Date().addingTimeInterval(1))     // let the request reach macOS before this run ends
    print("widgets: asked macOS to redraw them")
    exit(0)
}

if args.count >= 3, args[1] == "--widget-reload" {
    // --widget-reload KIND: run by the agent, which keeps the Capacity widget's file: the widget belongs to cl_audit, not to the agent's
    // helper app, so cl_audit's own program asks macOS to draw it again. Only the two widgets' kinds.
    if ["local.usage-n-uf.capacity", "local.usage-n-uf.limits"].contains(args[2]) {
        WidgetCenter.shared.reloadTimelines(ofKind: args[2])
        RunLoop.current.run(until: Date().addingTimeInterval(1))     // let the request reach macOS before this run ends
    }
    exit(0)
}

if args.count >= 3, args[1] == "--pin" {
    // --pin APP [NEIGHBOUR|-] : pin an app in the Dock (used when a hidden cl_usage is shown again)
    DockWriter.inline = true
    DockManager.pinFromHelper(URL(fileURLWithPath: args[2]), after: args.count > 3 && args[3] != "-" ? args[3] : nil)
    exit(0)
}

if args.count >= 3, args[1] == "--render-iconset" {
    Painter.writeIconset(label: args.count >= 4 ? args[3] : "USAGE", to: URL(fileURLWithPath: args[2]))
    exit(0)
}

if args.count >= 3, args[1] == "--render-app-iconset" {
    AppIcon.writeIconset(args.count >= 4 ? AppIconStyle(rawValue: args[3]) ?? .standard : .standard, to: URL(fileURLWithPath: args[2]))
    exit(0)
}

if args.count >= 4, args[1] == "--render-app-icon" {
    let px = args.count >= 5 ? Int(args[4]) ?? 256 : 256
    var look = PanelLook()   // Front panel's choices: PLATE DISPLAY KEYS SLOT
    if args.count >= 6, let v = PanelPlate(rawValue: args[5]) { look.plate = v }
    if args.count >= 7, let v = PanelDisplay(rawValue: args[6]) { look.display = v }
    if args.count >= 8, let v = PanelKeys(rawValue: args[7]) { look.keys = v }
    if args.count >= 9, let v = PanelSlot(rawValue: args[8]) { look.slot = v }
    try? AppIcon.png(AppIconStyle(rawValue: args[3]) ?? .standard, look: look, pixels: px)?.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

if args.count >= 7, args[1] == "--render-preview" {
    let m = TileModel(label: args[4], fiveHour: Double(args[5]), weekly: Double(args[6]), stale: false,
                      style: IconStyle(rawValue: args[3]) ?? .bars,
                      tint: args.count >= 8 ? TileColor(rawValue: args[7]) ?? .orange : .orange,
                      frame: args.count >= 9 ? TileColor(rawValue: args[8]) : nil,
                      fiveHourElapsed: 45, weeklyElapsed: 60)
    try? Painter.png(m, pixels: 256)?.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

if args.count >= 4, args[1] == "--render-panel" {
    // --render-panel OUT.png DESIGN [large] : a sample panel on a dark background, for checking designs.
    if #available(macOS 14, *) {
        MainActor.assumeIsolated {
            DetailsController.renderSample(to: args[2], design: PanelDesign(rawValue: args[3]) ?? .glow,
                                           large: args.count >= 5 && args[4] == "large")
        }
    }
    exit(0)
}

if args.count >= 3, args[1] == "--render-settings" {
    if #available(macOS 14, *) { MainActor.assumeIsolated { ManagerUI.renderSample(to: args[2], main: true, settingsPage: true) } }
    exit(0)
}

if args.count >= 4, args[1] == "--render-launcher" {
    if #available(macOS 14, *) { MainActor.assumeIsolated { ManagerUI.renderSample(to: args[2], main: args[3] == "main") } }
    exit(0)
}

if args.count >= 4, args[1] == "--post-alert" {
    // --post-alert ID TITLE [BODY [THREAD]]: run by the agent, so alerts come from cl_audit itself (the app in
    // /Applications, listed in System Settings ▸ Notifications). Exit 0 sent, 2 not allowed (yet), 1 failed.
    // Never asks for permission (a question asked by a process that ends at once would be dismissed).
    _ = NSApplication.shared
    let center = UNUserNotificationCenter.current()
    let done = DispatchSemaphore(value: 0)
    let code = OSAllocatedUnfairLock<Int32>(initialState: 1)       // (set on a thread of the center's own)
    // ... [SWITCH_KEY]: "Switch account…" and "Later", answered by cl_audit's window (IconApp.swift); the categories are
    // registered, and macOS has them, before the alert is added
    let switchKey = args.count > 6 && !args[6].isEmpty ? args[6] : nil
    let category = switchKey.map { _ in SwitchAlert.register(center: center) }
    center.getNotificationSettings { s in
        guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { code.withLock { $0 = 2 }; done.signal(); return }
        let c = UNMutableNotificationContent()
        c.title = args[3]
        if args.count > 4,!args[4].isEmpty { c.body = args[4] }
        if args.count > 5 { c.threadIdentifier = args[5] }
        if let switchKey, let category { c.categoryIdentifier = category; c.userInfo = [SwitchAlert.keyField: switchKey] }
        c.sound = .default
        center.add(UNNotificationRequest(identifier: args[2], content: c, trigger: nil)) { err in code.withLock { $0 = err == nil ? 0 : 1 }; done.signal() }
    }
    _ = done.wait(timeout: .now() + 15)
    exit(code.withLock { $0 })
}

if args.count >= 6, args[1] == "--waiting-alert" {
    // --waiting-alert ID TITLE THREAD sound|silent: run by the agent, one Waiting on you notification (its id is the
    // session and the reason, so a repeat replaces it). Exit 0 sent, 2 not allowed, 1 failed. Never asks for permission.
    _ = NSApplication.shared
    let center = UNUserNotificationCenter.current()
    let done = DispatchSemaphore(value: 0)
    let code = OSAllocatedUnfairLock<Int32>(initialState: 1)
    center.getNotificationSettings { s in
        guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else { code.withLock { $0 = 2 }; done.signal(); return }
        let c = UNMutableNotificationContent()
        c.title = args[3]
        c.threadIdentifier = args[4]
        if args[5] == "sound" { c.sound = .default }
        center.add(UNNotificationRequest(identifier: args[2], content: c, trigger: nil)) { err in code.withLock { $0 = err == nil ? 0 : 1 }; done.signal() }
    }
    _ = done.wait(timeout: .now() + 15)
    exit(code.withLock { $0 })
}

if args.count >= 3, args[1] == "--waiting-clear" {
    // --waiting-clear ID...: run by the agent, its Waiting on you notifications whose rows cleared taken back
    _ = NSApplication.shared
    let ids = Array(args.dropFirst(2)).filter { $0.hasPrefix("waiting.") }
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))      // let the request reach macOS before this run ends
    exit(0)
}

if args.count >= 2, args[1] == "--uninstall" {
    // what Uninstall removes; --yes does it; --delete-folders=<profile ids> adds those profiles' folders
    exit(Uninstall.commandLine(args))
}

if args.count >= 2, args[1] == "--uninstall-trash" {
    // cl_audit.app is in the Trash and the person chose Move Data to Trash (AgentTrash.swift): the agent, whose program can't tell the
    // backups, runs this and waits for it. No Claude folder goes. Exit 0 all of it is in the Trash, 2 a flow on the sessions is under way
    // and nothing was touched, 1 something is left; all that is printed is why, for the person.
    if let why = Uninstall.holdFlows() { print(why); exit(2) }
    let report = Uninstall.run(deleteConfig: [], deleteWindow: [], trash: nil, claude: nil, agentWaits: true,
                               log: { agentLog.log("trash clean-up: \($0, privacy: .public)") })
    if let problem = report.problem { print(problem) }
    exit(report.complete ? 0 : 1)
}

if args.count >= 2, args[1] == "--cleanup" {
    // the agent's clean-up now (--dry-run: only list what it would remove)
    let dry = args.contains("--dry-run")
    let out = Cleanup.run("from the command line", dry: dry)
    print(out.isEmpty ? "nothing to clean up" : (dry ? "would remove:\n  " : "removed:\n  ") + out.joined(separator: "\n  "))
    exit(0)
}

if args.count >= 2, args[1] == "--agent-status" {
    // the agent's login item and its alive mark, for checking
    let m = Agent.readMark()
    print("background item: \(Agent.statusText(Agent.service.status))")
    if let m {
        print("mark: pid \(m.pid), build \(m.build), started \(Int(-m.started.timeIntervalSinceNow)) s ago, beat \(Int(-m.beat.timeIntervalSinceNow)) s ago, \(Agent.isAlive(m) ? "alive" : "not alive")")
    } else { print("mark: none") }
    exit(0)
}

if args.count >= 2, args[1] == "--probe-processes" {
    // hidden, for checking: how many processes may be Claude Code and how many of their environments are read, then each one's
    // yes/no (environment read, CLAUDE_CONFIG_DIR in it); counts only, never a path, pid, argument or value
    let t = Processes.table()
    Processes.probeLines(t).forEach { print($0) }
    exit(t == nil ? 1 : 0)
}

if args.count >= 2, args[1] == "--agent-register" {
    do { try Agent.service.register(); print("registered: \(Agent.statusText(Agent.service.status))") }
    catch { print("couldn't register: \(error.localizedDescription) (\((error as NSError).code))") }
    exit(0)
}

if args.count >= 2, args[1] == "--agent-unregister" {
    // (also run from cl_audit.app in the Trash by its agent, which asks whether it worked: Agent.unregister(inside:))
    do { try Agent.service.unregister(); print("unregistered"); exit(0) } catch { print("couldn't unregister: \(error.localizedDescription)"); exit(1) }
}

// cl_audit itself. (The agent, the helper inside cl_audit.app, has a program of its own, Agent/AgentMain.swift; run as the agent all the same,
// this one does its work. A profile's Dock icon is another program too: IconHost/.)
// What earlier versions left in the URL cache goes first; the command-line modes above have ended by now, so they never touch it.
DirectTransport.purgeLegacyURLCaches()
let app = NSApplication.shared
let delegate: NSApplicationDelegate = Agent.isAgent ? AgentDelegate() : AppDelegate()
app.delegate = delegate
app.run()
