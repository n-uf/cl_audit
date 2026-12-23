import AddressPrivacy
import AppKit
import ClaudeAuth
import Combine
import ProfileCore
import ServiceManagement
import UserNotifications
import WidgetKit
import audit_ui

// MARK: - App
//
// The same binary plays two roles. Without UsageAccountID in its Info.plist it is the settings app
// ("cl_audit"): it shows the settings window and quits when that closes. With it, it is one
// account's Dock icon.

final class AppDelegate: NSObject, NSApplicationDelegate {
    var accountID = Bundle.main.infoDictionary?["UsageAccountID"] as? String       // (var: a check plays a Dock icon app)
    var isSettingsApp: Bool { accountID == nil }
    lazy var entry: AccountEntry = Self.loadEntry(accountID ?? "")
    lazy var account = Account(entry)
    let details = DetailsController()
    lazy var manager = ManagerUI()          // the settings app's launcher palette and main screen
    var lastClick = Date.distantPast
    /// When cl_audit last came to the front: a Dock click that did this found its window behind others.
    var activatedAt = Date.distantPast
    let defaults = UserDefaults.standard
    let claudeBundleID = "com.anthropic.claudefordesktop"

    // A Dock icon only shows what the cl_audit agent saved for its profile (status/<id>.json): it never reads the
    // Keychain or the network, sends no alerts and has no login item. Refresh and renew are asked of the agent.
    /// The profile as its record says it, through the one value (ProfileShow): the face, the menu and the panel draw this.
    var show: ProfileShow?
    /// The record as the headline surfaces read it (Store.status(for:)).
    var status: StatusRecord? { show?.record }
    /// Refresh now was asked: "Updating…" until the agent saves newer numbers (at most 15 s).
    var refreshAsked: Date?
    var claudeOpen = false        // this account's Claude window is running (drawn as a dot on the tile)
    var quietQuit = false         // quit without taking the Claude window along (asked by cl_audit or the agent, or "Quit and keep")
    var tileView: TileView!
    var timer: Timer?
    /// A Dock icon app's wait to see whether cl_audit.app has gone for good (TrashWatch.swift).
    private var managerWatch: TrashWatcher?

    /// cl_audit stands in neither Applications folder, its agent isn't running, and the copy the agent last ran from (one kept
    /// elsewhere) isn't there either.
    private static func managerGone() -> Bool {
        let mark = Agent.readMark()
        guard !TrashWatch.installed(), !Agent.isAlive(mark) else { return false }
        guard let p = mark?.path.components(separatedBy: "/Contents/").first, !Uninstall.inTrash(p) else { return true }
        return Installer.info(URL(fileURLWithPath: p))?["CFBundleIdentifier"] as? String != Installer.managerID
    }
    /// Show emails changed: the Dock icon's value is made again at once (loadStatus), so a line or a panel that names an account
    /// follows, an open panel included.
    var privacyWatch: AnyCancellable?

    var style: IconStyle { entry.style }

    static func loadEntry(_ id: String) -> AccountEntry {
        Store.load().first { $0.id == id } ?? AccountEntry(id: id, name: id, label: "?", configDir: "~/.claude")
    }

    // MARK: what the agent saved

    /// The one value; before the first load, the value of no record.
    var display: ProfileDisplay { (show ?? ProfileShow.of(entry, raw: nil)).display }
    var usage: Usage? { show?.usage }
    var loginEmail: String? { status?.loginEmail }
    /// The profile's account names as its record says them (AccountResolver): the Dock menu and panel show this.
    var view: AccountView { show?.view ?? AccountView.of(nil) }
    /// The plan beside the account in use (ProfileShow.plan).
    var plan: String? { show?.plan }
    var refreshing: Bool {
        guard let t = refreshAsked else { return false }
        return Date().timeIntervalSince(t) < 15 && (status?.updatedAt ?? .distantPast) < t
    }
    /// Why the numbers aren't fresh, in words: the agent not running comes first.
    var problem: String? {
        Agent.isAlive(Agent.readMark()) ? status?.problem : "Not updating. The cl_audit agent isn't running. Open cl_audit to start it."
    }

    func loadStatus() {
        let fresh = ProfileShow.load(entry)
        if fresh.record?.updatedAt != status?.updatedAt, let at = fresh.record?.updatedAt {
            dockLog.log("\(self.entry.id, privacy: .public): shows the agent's numbers from \(Int(-at.timeIntervalSinceNow)) s ago")
        }
        show = fresh
        redraw()
    }

    @objc func statusChanged(_ note: Notification) {
        guard (note.object as? String) == accountID else { return }
        loadStatus()
    }

    /// Show emails changed (here, or in another process: the module follows the change note): the value is made again at once,
    /// so the menu's line and an open panel's texts hold no address that was in them.
    func watchPrivacy() {
        privacyWatch = AddressPrivacy.shared.$blur.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.loadStatus() }
    }

    func applyEntry() {
        account = Account(entry)
        show = ProfileShow.load(entry)          // the value follows the profile's settings (its read interval, its panel)
        redraw()
    }

    /// Before the agent, each Dock icon app was its own login item; macOS only lets an app remove its own, so each copy
    /// does it when it runs (and the agent runs each copy once with --forget-login-item).
    static func forgetLoginItem() {
        let svc = SMAppService.mainApp
        if svc.status == .enabled || svc.status == .requiresApproval { try? svc.unregister() }
        UserDefaults.standard.removeObject(forKey: "loginItemPath")
    }

    @objc func configChanged() {
        // a removed profile: quit quietly (cl_audit takes the app away), never carry on with default settings
        guard let fresh = Store.loadChecked()?.first(where: { $0.id == entry.id }) else {
            if Store.loadChecked() != nil { quietQuit = true; NSApp.terminate(nil) }
            return
        }
        guard fresh != entry else { return }
        entry = fresh
        applyEntry()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        if isSettingsApp {
            SwitchMarker.sweep()                           // a switch left marked by a cl_audit that's gone keeps no window closed
            SwitchEngine.settled = { ClaudeWindow.afterSwitch($0, activate: true) }   // a settled switch opens the window it closed
            SwitchWaiting.clearAll(wait: false)            // so does a "switch is waiting for you" alert a cl_audit that's gone left
            SignInWindow.sweepAtStart()                    // Terminal's kept profiles of earlier sign-in windows (cl_audit's own folder only)
            NSWindow.allowsAutomaticWindowTabbing = false   // Settings and Dashboard are separate windows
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
                Installer.lookMayHaveChanged()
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
                Installer.lookMayHaveChanged(after: 5)
            }
            // On start: bring the Dock icon apps up to date (the agent starts the ones that should run).
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let list = Store.loadChecked() { Installer.sync(list) }   // never with a bad read: it removes apps
                // the agent: registered or restarted now (an older build too), and watched while cl_audit is open
                AgentStarter.shared.start(reason: "cl_audit opened")
                AgentStarter.shared.watch()
            }
            // alerts come from cl_audit: macOS asks once, here, while the window is open (when a profile has them on, its
            // usage alerts or Waiting on you's notifications)
            if Store.load().contains(where: { $0.notify || ($0.waiting.map { $0.notify != .off } ?? false) }) {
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
            launched = true
            manager.watchAuthReturn()                      // a sign-in's page is remembered, and shown again on the way back (AuthReturn)
            let plan = LaunchPlan.decide(launchAction: (note.userInfo?[NSApplication.launchUserNotificationUserInfoKey] as? UNNotificationResponse)?.actionIdentifier,
                                         launchIsDefault: note.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool)
            landAtLaunch(plan: plan, arguments: CommandLine.arguments)
            return
        }
        Self.forgetLoginItem()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(configChanged), name: Store.changed, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(statusChanged(_:)), name: Store.statusChanged, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appsChanged), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appsChanged), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(quietQuitAsked(_:)), name: Installer.quietQuitNote, object: accountID)
        // logging out or shutting down quits every app: not a reason for its window to quit (macOS reopens it)
        ws.addObserver(self, selector: #selector(quietQuitAsked(_:)), name: NSWorkspace.willPowerOffNotification, object: nil)
        show = ProfileShow.load(entry)
        watchPrivacy()
        tileView = TileView(model: model())
        NSApp.dockTile.contentView = tileView
        NSApp.dockTile.display()
        redraw()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.tick() }
        tick()
        applyEntry()
        // cl_audit itself is gone and its agent isn't running: offer to move what belongs to it to the Trash, after a moment and a
        // wait of its own (an update takes cl_audit away for a while: TrashWatch). Asked once per time it goes: the answer is kept
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            let asked = "trashOfferFor", defaults = UserDefaults.standard
            guard Self.managerGone() else { defaults.removeObject(forKey: asked); return }
            guard defaults.string(forKey: asked) == nil else { return }
            let watcher = TrashWatcher(gone: Self.managerGone, back: { self?.managerWatch = nil }, ask: {
                defaults.set("gone", forKey: asked)
                Uninstall.offerTrashCleanup(app: nil, gone: Self.managerGone, before: { self?.timer?.invalidate() })
                // (still here: cl_audit came back while the question stood)
                defaults.removeObject(forKey: asked)
                self?.managerWatch?.end(); self?.managerWatch = nil
                NSApp.setActivationPolicy(.regular)
            })
            self?.managerWatch = watcher
            watcher.begin()
        }
        // Usage in the Dock off: no Dock icon for this profile (opened from Finder, say). Its settings say how to
        // bring it back; this copy quits, its window left alone.
        if !entry.runs.dockIcon {
            Installer.openSettings(account: accountID)
            quietQuit = true
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    @objc func quietQuitAsked(_ note: Notification) { quietQuit = true }

    // The settings app stays in the Dock after its windows close: its icon is the launcher.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A normal quit tells the agent, which quits the Claude window too when it follows the Dock icon (Claude can ask
    /// about unsent work). Not when cl_audit or the agent asked for it (a reinstall, Usage in the Dock off, its window
    /// quit) or with "Quit and keep Claude window".
    func applicationWillTerminate(_ note: Notification) {
        // the switches live in memory: a "switch is waiting for you" alert doesn't outlive cl_audit (SwitchWaiting.swift)
        if isSettingsApp {
            SwitchWaiting.clearAll(wait: true)
            // a sign-in window of cl_audit's own: its login and window end, and Terminal's kept profiles of them go
            SignInWindow.stopForQuit()
            // an export or an import under way: its tools stop, its unpacked files and attached image go, no password stays
            MainActor.assumeIsolated { SettingsModel.current?.leaveArchiveWork() }
            SessionsImport.shutDown()
        }
        guard !isSettingsApp, let id = accountID else { return }
        guard Store.load().contains(where: { $0.id == id }) else { Self.forgetLoginItem(); return }
        if !quietQuit {
            DistributedNotificationCenter.default().postNotificationName(Installer.iconQuitNote, object: id, userInfo: nil,
                                                                         deliverImmediately: true)
        }
    }

    @objc func quitClaudeWindow() {
        ClaudeWindow.quit(account)
    }

    @objc func quitKeepingWindow() { quietQuit = true; NSApp.terminate(nil) }

    /// From the menu (no account) or an icon app's "Settings…" and gear (its account id as the object).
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

    /// A click on the Capacity widget (cl-audit://dashboard) opens the Dashboard, also while cl_audit is open with no window (a plain click
    /// on a widget would only show the launcher then). No other address does anything.
    func application(_ application: NSApplication, open urls: [URL]) {
        // (before the launch has finished the launch plan decides what shows: a cold start already opens the Dashboard)
        guard isSettingsApp, Self.opensDashboard(urls) else { return }
        if !launched { widgetOpened = true; return }
        widgetOpenedAt = Date()
        showMainScreen()
    }

    /// The address is exactly cl-audit://dashboard (nothing after the host: no path, no query, no fragment, no credentials), in the settings app.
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
        if isSettingsApp { UNUserNotificationCenter.current().delegate = self }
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

    /// The settings app's Dock menu: a long press opens the main screen; right-click lists the accounts.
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
        let list = Store.load()
        for e in list {
            let i = NSMenuItem(title: "Open Claude \(e.name)", action: #selector(openAccountFromMenu(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = e.id; m.addItem(i)
        }
        // no profile yet (or only the "main" an older version made by itself): the way in is the first-run page
        if FirstRun.needed(list) { add("Set up cl_audit…", #selector(showSettingsWindow)) }
        m.addItem(.separator())
        add("Dashboard", #selector(showMainScreen))
        add("Launcher", #selector(showLauncher))
        add("Settings…", #selector(showSettingsWindow))
        return m
    }

    func applicationDidBecomeActive(_ note: Notification) {
        activatedAt = Date()
        // back in front: Claude Code may have been installed meanwhile (throttled, off the main thread)
        if isSettingsApp {
            manager.settings.detectClaude()
            // ⌘-Tab, the browser or Terminal handing control back: with a sign-in pending, the page it left (a Dock click comes
            // here too, and again through the reopen: showing the same place twice changes nothing)
            landOnActivation()
        }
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
        if isSettingsApp {
            // the click also brings cl_audit to the front, before or after this call: it was in front only if it is
            // active now and didn't just become so
            manager.togglePalette(wasInFront: NSApp.isActive && Date().timeIntervalSince(activatedAt) > 0.5)
            return false
        }
        // Click: the usage panel for Usage shows for, then with Open Claude on the Claude window. Double-click or ⌥-click:
        // the full details panel. (Press-and-hold and right-click open the Dock menu; macOS doesn't pass those on.)
        if answerSignInPending() { return false }
        let now = Date()
        let doubleClick = now.timeIntervalSince(lastClick) < 0.45
        lastClick = now
        if doubleClick || NSEvent.modifierFlags.contains(.option) {
            details.endPeek()
            details.open(detailsInfo(), detailsActions())
            return false
        }
        // Usage shows for ▸ none: Claude at once, no usage first. Open Claude off, or no Claude window: the usage alone
        if entry.dockClickOpensAtOnce { openClaude(); return false }
        details.peek(detailsInfo(), seconds: entry.peekShown)
        if entry.dockClickOpensWindow { openClaude() }
        return false
    }

    /// A sign-in of this profile is waited for (started from its Dock icon, the menu bar, its menu or the Dashboard, its Terminal
    /// still open, within 2 minutes of the start): a click on its icon lands on the place the sign-in left (cl_audit's window),
    /// not on the usage panel or the details. Once that Terminal login was closed, or the 2 minutes are over, a plain click shows
    /// the usage peek again (AuthReturn, `.profileIcon`). True when it answered the click.
    func answerSignInPending() -> Bool {
        guard let id = accountID, AuthReturn.decide(.profileIcon(profile: id)).place != nil else { return false }
        details.endPeek()
        Installer.openAuthReturn(profile: id)
        return true
    }

    func detailsInfo() -> DetailsInfo {
        var icon = model(); icon.warn = false
        // all from the one value (the split: its short line and short key, the panel's width being fixed)
        return DetailsInfo.of(show ?? ProfileShow.of(entry, raw: nil), name: account.name, icon: Painter.image(icon, pixels: 128),
                              problem: problem, refreshing: refreshing)
    }

    func detailsActions() -> DetailsActions {
        DetailsActions(
            openClaude: { [weak self] in self?.openClaude() },
            refresh: { [weak self] in self?.refreshNow() },
            settings: { [accountID] in Installer.openSettings(account: accountID) },
            logIn: { [weak self] in self?.logIn() },
            dashboard: { Installer.openDashboard() },
            weekReset: { [weak self] in if let e = self?.entry { WeekReset.open(e) } })
    }

    // MARK: data

    /// The address the folder names, as the record has it (the agent's reader wrote it): the icon never reads .claude.json.
    var expectedEmail: String? { status?.expectedEmail }

    /// The face, from the one value (TileModel.face: the Dock tile plug-in draws the same).
    func model() -> TileModel {
        TileModel.face(entry, show ?? ProfileShow.of(entry, raw: nil), windowOpen: claudeOpen)
    }

    func redraw() {
        guard !isSettingsApp, tileView != nil else { return }
        if details.isShown { details.update(detailsInfo(), detailsActions()) }   // an open panel follows along
        tileView.model = model()
        NSApp.dockTile.display()
    }

    /// Whether this account's Claude window is running, for the open dot; redraws the tile when that changes.
    /// (Starting and quitting with the window is the agent's.)
    func refreshWindowState() {
        let open = windowIsOpen()
        if open != claudeOpen { claudeOpen = open; redraw() }
    }

    func windowIsOpen() -> Bool {
        Launcher.activity(for: [account])[account.configDir]?.desktopOpen ?? false
    }

    @objc func appsChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == Launcher.claudeBundleID else { return }
        // A window that just started has its arguments a moment later; a quitting one is gone right away.
        refreshWindowState()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.refreshWindowState() }
    }

    func tick() {
        refreshWindowState()
        loadStatus()                  // also redraws: the staleness and the agent's state change with time
        quitIfLeft()
    }

    /// When this Dock icon app was last in use: in front, or a panel or window of it shown; the moment you left it (it
    /// stopped being the app in front), and after the Mac wakes.
    var lastBusy = Date()
    /// The Dock was seen drawing its tile while this app ran (a fresh heartbeat at a tick, its start included): the Dock
    /// may stop drawing it while the app runs, so this counts as drawn too.
    var drawnSeen = false
    private var leftObservers: [NSObjectProtocol] = []

    /// Started by you (a click on its tile, or reopened by macOS) while the Dock draws the icon itself: once you've left it
    /// for a minute (no panel shown, not in front) it quits at its next 30 s tick, its Claude window left alone, and the
    /// Dock draws the tile again (DockTile).
    func quitIfLeft() {
        guard !isSettingsApp, let id = accountID else { return }
        let drawn = DockTile.drawn(id)
        if drawn { drawnSeen = true }
        if leftObservers.isEmpty {
            let busy: (Notification) -> Void = { [weak self] _ in self?.lastBusy = Date() }
            leftObservers.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: busy))
            leftObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: busy))
        }
        let inFront = NSApp.isActive, shown = NSApp.windows.contains { $0.isVisible }
        if inFront || shown { lastBusy = Date() }
        guard DockTile.quitsWhenIdle(agentStarted: DockTile.agentStarted(CommandLine.arguments), drawn: drawnSeen || drawn,
                                     inFront: inFront, windowShown: shown, idleFor: Date().timeIntervalSince(lastBusy)) else { return }
        quietQuit = true
        NSApp.terminate(nil)
    }

    // MARK: opening Claude

    @objc func openClaude() { Launcher.openClaude(account) }

    // MARK: menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        if isSettingsApp { return managerDockMenu() }
        // Experimental long press: the Dock asks for this menu both on right-click and on
        // press-and-hold. With the left button still down (and no Control key), it's a long press:
        // show the details panel and keep the Dock's menu short.
        let leftDown = NSEvent.pressedMouseButtons & 1 != 0
        if entry.longPressDetails, leftDown, !NSEvent.modifierFlags.contains(.control) {
            DispatchQueue.main.async { self.details.openBesideDockMenu(self.detailsInfo(), self.detailsActions()) }
            let short = NSMenu(); short.autoenablesItems = false
            let settings = NSMenuItem(title: "Profile settings…", action: #selector(showSettings), keyEquivalent: "")
            settings.target = self; short.addItem(settings)
            return short
        }
        return profileMenu()
    }

    /// The Dock icon's own menu (right-click): the profile and its light, the Claude window and the actions (DockTileMenu);
    /// the accounts, numbers and states are the panel's.
    func profileMenu() -> NSMenu {
        // one design with the Dock tile's (DockTileMenu.dockRows): the Dock draws this menu itself, so its rows are plain titles
        let rows = DockTileMenu.dockRows(entry, windowOpen: claudeOpen, appRunning: true)
        return DockTileMenu.menu(rows, light: ProfileLED.lamp(entry.ownColor).color, views: false,
                                 target: self, action: #selector(menuPicked(_:)))
    }

    /// A row of the profile's menu (DockTileMenu.object): what the Dock tile's menu asks the agent, done here.
    @objc func menuPicked(_ sender: NSMenuItem) {
        guard let (act, target) = DockTileMenu.parse(sender.representedObject),
              DockTileMenu.profile(act, target) == accountID else { return }
        switch act {
        case .switchTo, .signIn, .addAccount: break      // (the Dock menu has no account rows: the panel has them)
        case .quickChat: quickChat()
        case .openWindow: openClaude()
        case .quitWindow: quitClaudeWindow()
        case .quitKeep: quitKeepingWindow()
        case .refresh: refreshNow()
        case .dashboard: showDashboard()
        case .settings: showSettings()
        }
    }

    /// Asks the agent to read this profile now; the panel says "Updating…" until it has.
    @objc func refreshNow() {
        refreshAsked = Date()
        DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: accountID, userInfo: nil,
                                                                     deliverImmediately: true)
        redraw()
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.5) { [weak self] in self?.redraw() }
    }
    /// cl_quick's chat on this profile's folder, or its site when it isn't installed (ClQuick).
    @objc func quickChat() { ClQuick.open(configDir: entry.configDir) }
    @objc func showSettings() { Installer.openSettings(account: accountID) }
    @objc func showDashboard() { details.close(); Installer.openDashboard() }
    @objc func logIn() {
        // the profile's one folder; a folder that is gone is said, never made again (ClaudeCLI.logIn)
        let reading = Account(entry)
        // the split: Claude Code logs in to the Claude app's account (ProfileShow.loginAddress)
        ClaudeCLI.logIn(reading, email: show.map { $0.loginAddress } ?? expectedEmail)
    }
}

extension Login {
    var isDenied: Bool { if case .denied = self { return true }; return false }
}

