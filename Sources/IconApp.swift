import AddressPrivacy
import AppKit
import ProfileCore
import ServiceManagement
@preconcurrency import UserNotifications
import WidgetKit
import audit_ui

// MARK: - App
//
// The settings app ("cl_audit"): it shows the settings window, the dashboard and the launcher. The agent is a program of its own
// (Agent.swift). A profile's Dock icon is another program, the small AuditIconHost (IconHost/), which cl_audit puts into each profile's
// Dock icon app (Installer.install); what a click on one shows is the agent's (DockIconPanel.swift).

/// (On the main actor, as macOS calls an app's delegate; what may come on another thread says so, the notifications' answers below.)
@preconcurrency @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, MainMenuActions {
    lazy var manager = ManagerUI()          // the launcher palette and the main screen
    /// When cl_audit last came to the front: a Dock click that did this found its window behind others.
    var activatedAt = Date.distantPast

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        SwitchMarker.sweep()                           // a switch left marked by a cl_audit that's gone keeps no window closed
        SwitchEngine.settled = { ClaudeWindow.afterSwitch($0, activate: true) }   // a settled switch opens the window it closed
        SwitchWaiting.clearAll(wait: false)            // so does a "switch is waiting for you" alert a cl_audit that's gone left
        SignInWindow.sweepAtStart()                    // Terminal's kept profiles of earlier sign-in windows (cl_audit's own folder only)
        NSWindow.allowsAutomaticWindowTabbing = false   // Settings and Dashboard are separate windows
        // what the widget reads; made for the first time (after an update), the widgets on the desktop are drawn again from it
        if PublicSummariesWriter.start() { WidgetCenter.shared.reloadAllTimelines() }
        AppIconPrefs.shared.apply()                    // the chosen app icon (Settings ▸ General ▸ App icon)
        MainMenu.install()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showSettingsWindow),
                                                            name: Installer.openSettingsNote, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showMainScreen),
                                                            name: Installer.openDashboardNote, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showSwitchPage(_:)),
                                                            name: Installer.openSwitchNote, object: nil)
        // A profile's style, colour or frame changed (here or in its Dock icon's menu): redraw its icon file, now
        // for a stopped Dock icon app, when it quits for a running one.
        DistributedNotificationCenter.default().addObserver(forName: Store.changed, object: nil, queue: .main) { _ in
            DockIconSync.lookMayHaveChanged()
        }
        // Show emails turned off with no agent running: nothing else would take the addresses out of the Capacity widget's file
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name(AddressSettings.changeNote), object: nil, queue: .main) { _ in
            // (after the setting's own observer has taken the change)
            DispatchQueue.main.async {
                CapacityWidgetWriter.hideWithoutAgent(hidden: AddressPrivacy.shared.blur, agentRuns: Agent.isAlive(Agent.readMark())) {
                    WidgetCenter.shared.reloadTimelines(ofKind: CapacityWidgetFile.widgetKind)
                }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier?.hasPrefix(Installer.managerID + ".") == true else { return }
            DockIconSync.lookMayHaveChanged(after: 5)
        }
        // On start: bring the Dock icon apps up to date (the agent starts the ones that should run).
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if let list = Store.loadChecked() { DockIconSync.sync(list) }   // never with a bad read: it removes apps
            // the agent: registered or restarted now (an older build too), and watched while cl_audit is open
            AgentStarter.shared.start(reason: "cl_audit opened")
            AgentStarter.shared.watch()
        }
        // alerts come from cl_audit: macOS asks once, here, while the window is open (when a profile has them on, its
        // usage alerts or Waiting on you's notifications, or a Codex or Antigravity profile's alerts)
        if Store.active().contains(where: { $0.notify || ($0.waiting.map { $0.notify != .off } ?? false) })
            || (try? ToolService.shared.store.load())?.profiles.contains(where: { $0.enabled && $0.notify }) == true {
            let center = UNUserNotificationCenter.current()
            center.getNotificationSettings { s in
                guard s.authorizationStatus == .notDetermined else {
                    agentLog.log("cl_audit: alerts \(s.authorizationStatus == .authorized ? "allowed" : "not allowed (System Settings ▸ Notifications ▸ cl_audit)", privacy: .public)")
                    return
                }
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    agentLog.log("cl_audit: alerts \(granted ? "allowed" : "not allowed", privacy: .public)")
                }
            }
        }
        // the backups' and the billing journal's own upkeep (StorageKeeper.swift): nothing it does takes a backup away
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { StorageKeeper.shared.start() }
        AppUpdates.shared.start()                      // whether a newer cl_audit is out: a word in Settings (nothing at all while it's off)
        launched = true
        manager.watchAuthReturn()                      // a sign-in's page is remembered, and shown again on the way back (AuthReturn)
        let plan = LaunchPlan.decide(launchAction: (note.userInfo?[NSApplication.launchUserNotificationUserInfoKey] as? UNNotificationResponse)?.actionIdentifier,
                                     launchIsDefault: note.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool)
        landAtLaunch(plan: plan, arguments: CommandLine.arguments)
    }

    // It stays in the Dock after its windows close: its icon is the launcher.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ note: Notification) {
        // the switches live in memory: a "switch is waiting for you" alert doesn't outlive cl_audit (SwitchWaiting.swift)
        SwitchWaiting.clearAll(wait: true)
        // a sign-in window of cl_audit's own: its login and window end, and Terminal's kept profiles of them go
        SignInWindow.stopForQuit()
        // an export or an import under way: its tools stop, its unpacked files and attached image go, no password stays
        SettingsModel.current?.leaveArchiveWork()
        SessionsImport.shutDown()
    }

    /// From the menu (no account) or a Dock icon's "Settings…" and gear (its account id as the object).
    @objc func showSettingsWindow(_ note: Any?) {
        manager.closePalette()
        let n = note as? Notification
        let account = n?.object as? String, section = n?.userInfo?[Installer.sectionKey] as? String
        // with a sign-in pending, Settings… (the menu bar, a Dock icon's menu, ⌘,) is the way back to its page; another profile's
        // page or another card is the person's choice
        if manager.arrive(.menuSettings(profile: account, section: section)) { return }
        manager.showMain(page: .settings, account: account, section: section)
    }
    @objc func showMainScreen() { manager.showMain() }
    /// Settings at the first profile's page, whose Profile card turns it on (the Dock menu's line while every profile is disabled).
    @objc func showDisabledProfiles() {
        manager.closePalette()
        manager.showMain(page: .settings, account: dockCatalog(Store.load(), dockTools()).first?.stripID)
    }

    /// A click on the Capacity widget (cl-audit://dashboard) opens the Dashboard, also while cl_audit is open with no window (a plain click
    /// on a widget would only show the launcher then). No other address does anything.
    func application(_ application: NSApplication, open urls: [URL]) {
        // (before the launch has finished the launch plan decides what shows: a cold start already opens the Dashboard)
        guard Self.opensDashboard(urls) else { return }
        if !launched { widgetOpened = true; return }
        widgetOpenedAt = Date()
        showMainScreen()
    }

    /// The address is exactly cl-audit://dashboard (nothing after the host: no path, no query, no fragment, no credentials).
    static func opensDashboard(_ urls: [URL]) -> Bool {
        urls.contains { u in
            guard let c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return false }
            return c.scheme == "cl-audit" && c.host == "dashboard" && (c.path.isEmpty || c.path == "/") && c.query == nil && c.fragment == nil
                && c.user == nil && c.password == nil && c.port == nil
        }
    }
    /// A Dock icon's or the menu bar icon's "Switch to …" (object: "<profile>~<standby account>").
    @objc func showSwitchPage(_ note: Notification) {
        guard let key = note.object as? String else { return }
        manager.closePalette()
        manager.showSwitch(key)
    }

    /// What shows when the settings app has started. A sign-in pending is the way back to its page for a plain start and for
    /// `--settings` (a Dock icon's "Settings…" while cl_audit wasn't running); the Capacity widget's link opens the Dashboard
    /// (that is the person's choice and ends the pending return); a switch shows its page.
    func landAtLaunch(plan: LaunchPlan, arguments: [String], alertWait: TimeInterval = 1) {
        func value(_ prefix: String) -> String? { arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) } }
        if let key = value("--switch=") {
            manager.showSwitch(key)                    // from a menu's or an alert's "Switch to …" while cl_audit was closed
        } else if let key = pendingSwitch {
            pendingSwitch = nil; manager.showSwitch(key)
        } else if widgetOpened {
            manager.showMain()                         // started by the widget's link: the Dashboard, not the sign-in page
        } else if arguments.contains("--settings") {
            let account = value("--account="), section = value("--section=")
            if !manager.arrive(.menuSettings(profile: account, section: section)) {
                manager.showMain(page: .settings, account: account, section: section)
            }
        } else if plan == .quiet {
            quietLaunch = true; quitIfQuiet()          // an alert's Stay or Later: nothing to show
        } else if plan == .waitForAlert {
            // started by an alert or a link: its button (or the link's address) may still be on its way (Stay and Later show nothing)
            DispatchQueue.main.asyncAfter(deadline: .now() + alertWait) { [weak self] in
                guard let self, !self.quietLaunch else { return }
                if self.widgetOpened { self.manager.showMain(); return }
                guard !NSApp.windows.contains(where: \.isVisible) else { return }
                if let key = self.pendingSwitch { self.pendingSwitch = nil; self.manager.showSwitch(key) }
                else if !self.manager.arrive(.launch) { self.manager.showMain() }
            }
        } else if !manager.arrive(.launch) { manager.showMain() }       // (a sign-in pending: the page it left, not the Dashboard)
    }

    /// The Capacity widget's link came in before the launch had finished (a start by the link): the launch shows the Dashboard.
    var widgetOpened = false
    /// When the widget's link last came in while running: an activation just before it (the click brought cl_audit forward) must
    /// not show the sign-in page for a moment first.
    var widgetOpenedAt = Date.distantPast
    /// Whether cl_audit is the app in front (a check, whose app is never active, says so itself).
    var isFront: () -> Bool = { NSApp.isActive }

    /// An alert's Switch button that started cl_audit: shown once the window is up.
    var pendingSwitch: String?
    var launched = false
    let launchedAt = Date()
    var quietLaunch = false                       // started only for an alert's Stay or Later (LaunchPlan)

    /// A quiet start: once nothing is on screen, cl_audit quits again.
    func quitIfQuiet() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard self?.quietLaunch == true, !NSApp.windows.contains(where: \.isVisible) else { return }
            NSApp.terminate(nil)
        }
    }

    func applicationWillFinishLaunching(_ note: Notification) {
        // alerts' buttons ("Switch to ultra-2") come to cl_audit's own window; set before launching ends, so a button
        // that started cl_audit still arrives
        UNUserNotificationCenter.current().delegate = self
    }
    /// Settings ▸ General with the Uninstall sheet.
    @objc func showUninstall() {
        manager.showMain(page: .settings)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { UninstallUI.shared.show = true }
    }
    @objc func showLauncher() { manager.openLauncher() }
    @objc func openAccountFromMenu(_ item: NSMenuItem) {
        if let id = item.representedObject as? String, let e = Store.load().first(where: { $0.id == id }) {
            Launcher.openClaude(Account(e))
        }
    }

    /// The Codex and Antigravity profiles as tools.json has them now.
    private func dockTools() -> [ToolProfileEntry] { (try? ToolService.shared.store.load())?.profiles ?? [] }
    /// All profiles in their one order.
    private func dockCatalog(_ list: [AccountEntry], _ tools: [ToolProfileEntry]) -> [CatalogProfile] {
        ProfileCatalog.merge(claudeProfiles: list.map(\.catalogSummary), toolProfiles: tools)
    }
    @objc func openToolFromMenu(_ item: NSMenuItem) {
        if let id = item.representedObject as? String, let e = dockTools().first(where: { $0.id == id }) { Launcher.openCodex(e) }
    }
    @objc func openToolSettingsFromMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        showSettingsWindow(Notification(name: ManagerOpen.settingsNote, object: ToolKeys.key(id)))
    }

    /// Its Dock menu: a long press opens the main screen; right-click lists the profiles.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { managerDockMenu() }
    func managerDockMenu() -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ title: String, _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; m.addItem(i)
        }
        let leftDown = NSEvent.pressedMouseButtons & 1 != 0
        if leftDown && !NSEvent.modifierFlags.contains(.control) {
            // (press-and-hold is a click of the Dock icon: with a sign-in pending, the page it left, not the Dashboard)
            DispatchQueue.main.async { self.manager.closePalette(); if !self.manager.arrive(.longPress) { self.manager.showMain() } }
            add("Settings…", #selector(showSettingsWindow))
            return m
        }
        let list = Store.load(), tools = dockTools(), catalog = dockCatalog(list, tools)
        for p in ProfileCatalog.enabled(catalog) {
            let title: String, action: Selector
            switch p {
            case .claude(let c): (title, action) = ("Open Claude \(c.name)", #selector(openAccountFromMenu(_:)))
            case .tool(let t):
                let row = ToolRow(entry: t)
                (title, action) = t.capabilities.supportsTerminalLaunch
                    ? ("Open \(row.fullName) in Terminal", #selector(openToolFromMenu(_:)))
                    : ("Open \(row.name) Settings", #selector(openToolSettingsFromMenu(_:)))
            }
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; i.representedObject = p.localID; m.addItem(i)
        }
        // every one disabled: said, and a click leads to the first one's page, where it is turned on
        if ProfileCatalog.allDisabled(catalog) { add(ActiveProfiles.allDisabledTitle + "…", #selector(showDisabledProfiles)) }
        // no profile yet (or only the "main" an older version made by itself): the way in is the first-run page
        if tools.isEmpty && FirstRun.needed(list) { add("Set up cl_audit…", #selector(showSettingsWindow)) }
        m.addItem(.separator())
        add("Dashboard", #selector(showMainScreen))
        add("Launcher", #selector(showLauncher))
        add("Settings…", #selector(showSettingsWindow))
        return m
    }

    func applicationDidBecomeActive(_ note: Notification) {
        activatedAt = Date()
        // back in front: Claude Code may have been installed meanwhile (throttled, off the main thread)
        manager.settings.detectClaude()
        // ⌘-Tab, the browser or Terminal handing control back: with a sign-in pending, the page it left (a Dock click comes
        // here too, and again through the reopen: showing the same place twice changes nothing)
        landOnActivation()
    }

    /// The landing of an activation, a moment later: a link (the widget's) that brought cl_audit forward arrives right after it and
    /// is the person's choice, so the sign-in page must not show first (a check passes a shorter `delay`).
    func landOnActivation(delay: TimeInterval = 0.25) {
        guard launched else { return }
        let at = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            // (a link within 2 s of the activation, before or after it, is that link's activation)
            // (and only while cl_audit is still in front: a ⌘-Tab through it and back to Terminal within the delay must not
            // pull the focus out of the login)
            guard let self, self.launched, self.isFront(), self.widgetOpenedAt.timeIntervalSince(at) < -2 else { return }
            self.manager.arrive(.activation)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // the click also brings cl_audit to the front, before or after this call: it was in front only if it is
        // active now and didn't just become so
        manager.togglePalette(wasInFront: NSApp.isActive && Date().timeIntervalSince(activatedAt) > 0.5)
        return false
    }
}

/// The alert's Switch button (Reader.swift posts it, main.swift's --post-alert gives it its button), answered here in
/// cl_audit's own window: the Switch page. A tap on the alert itself only brings cl_audit forward, as before.
/// (macOS may ask on a thread of its own: both answers take what they need from the notification there and go to the main thread for the rest.)
extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        defer { done() }
        guard let key = response.notification.request.content.userInfo[SwitchAlert.keyField] as? String else { return }
        if SwitchAlert.isQuiet(response.actionIdentifier) {
            // Cancel switch on "the switch is waiting for you": the runner's own cancel, only while Claude Code's sign-in waits
            // (a cl_audit started just for this button has no switch to cancel and quits again below)
            if response.actionIdentifier == SwitchAlert.cancelSwitch {
                DispatchQueue.main.async { if self.launched { self.manager.cancelWaitingSwitch(key) } }
            }
            // started just for this button: show nothing, quit. (A Later within 5 s of opening cl_audit yourself quits it
            // too, but only while none of its windows is on screen yet.)
            DispatchQueue.main.async { if Date().timeIntervalSince(self.launchedAt) < 5 { self.quietLaunch = true; self.quitIfQuiet() } }
            return
        }
        guard SwitchAlert.opensPage(action: response.actionIdentifier, category: response.notification.request.content.categoryIdentifier) else { return }
        DispatchQueue.main.async {
            if self.launched { self.manager.closePalette(); self.manager.showSwitch(key) } else { self.pendingSwitch = key }
        }
    }

    /// cl_audit at the front: its alerts still show.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}
