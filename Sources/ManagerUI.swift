// The settings app's windows: the launcher palette and the cl_audit window (audit_ui's PaletteView and MainWindowView), when each opens,
// what a click on the Dock icon does, and the way back from a sign-in.

import AddressPrivacy
import AppKit
import audit_ui
import ClaudeAuth
@preconcurrency import Combine

extension ManagerUI {
    /// The palette or main screen with the real accounts, as a PNG (`--render-launcher OUT palette|main`).
    static func renderSample(to path: String, main: Bool, settingsPage: Bool = false) {
        let ui = ManagerUI()
        ui.model.reload(); ui.model.selectMostRoom()
        if main && !settingsPage {   // wait for the history scan
            ui.stats.reload()
            let deadline = Date().addingTimeInterval(60)
            while ui.stats.loading && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        }
        let png: Data?
        if settingsPage { png = SettingsPage(model: ui.settings).picture() }
        else if main { png = MainScreenView(model: ui.model, stats: ui.stats, actions: ui.actions).picture() }
        else { ui.week.reload(hidden: ui.model.hidden, wait: true); png = PaletteView(model: ui.model, week: ui.week, actions: ui.actions).picture() }
        try? png?.write(to: URL(fileURLWithPath: path))
    }
}

/// Which page the cl_audit window is on, and how it got there.
@preconcurrency @MainActor
final class WindowNav: ObservableObject {
    @Published var page: MainPage = .dashboard
    /// Set when code (not the Dashboard/Settings switch) opened Settings and already chose its page.
    var keepSettingsSelection = false
    /// The page code just set (ManagerUI.showMain): the page keys' own change is the person's choice, which is the one that
    /// goes elsewhere for a pending sign-in return (AuthReturn).
    var setByCode: MainPage?
    /// The launcher's capacity block was clicked: the Dashboard scrolls to its capacity card as soon as it is on screen, and takes this back.
    @Published var jumpToCapacity = false
}

// MARK: - The settings app's windows: palette, main screen

/// (On the main actor: its timers run on the main run loop, and every notice it hears is asked for on the main queue.)
@preconcurrency @MainActor
final class ManagerUI {
    let model = LauncherModel()
    let stats = StatsModel()
    let week = WeekSummary()
    let nav = WindowNav()
    lazy var settings = SettingsModel()
    private var ticks = 0

    private func wireFilter() {
        stats.hidden = model.hidden
        model.onHiddenChange = { [weak self] in
            guard let self else { return }
            self.stats.hidden = self.model.hidden
            self.stats.reload()
        }
    }
    private var palette: DetailsPanel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var closedAt = Date.distantPast
    private var mainWindow: NSWindow?
    private var timer: Timer?

    lazy var actions = LauncherActions(
        open: { [weak self] r in
            self?.closePalette()
            if !r.activity.desktopOpen { self?.model.begin(r.id, .opening) }
            Launcher.openClaude(r.account)
        },
        terminal: { [weak self] r in self?.closePalette(); Launcher.openTerminal(r.account) },
        logIn: { [weak self] r in
            // the launcher's key returns to the profile's Accounts card; a key on a Dashboard card, to the Dashboard (AuthReturn)
            let fromPalette = self?.paletteShown ?? false
            self?.closePalette()
            // the profile's one folder; a folder that is gone is said, never made again (ClaudeLogin.logIn)
            // (in the split, the Claude app's account: Claude Code logs in to it, and the numbers line up)
            ClaudeLogin.logIn(Account(r.entry), email: r.show.loginAddress, from: fromPalette ? .outside : .dashboard)
        },
        mainScreen: { [weak self] in self?.closePalette(); self?.showMain() },
        capacityCard: { [weak self] in self?.closePalette(); self?.showCapacityCard() },
        dismiss: { [weak self] in self?.closePalette() },
        settings: { [weak self] in self?.showMain(page: .settings) },
        refresh: { [weak self] in self?.model.reload(); self?.stats.reload() },
        refreshAll: { [weak self] in
            guard let self else { return }
            self.model.refreshing = true
            DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
            // The icons fetch and save within a few seconds; read their results then.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                self.model.reload(); self.stats.reload(); self.model.refreshing = false
            }
        },
        quitWindow: { [weak self] r in
            self?.model.begin(r.id, .quitting)
            ClaudeWindow.quit(r.account)
        },
        showClaude: { r in Launcher.openClaude(r.account) },
        startUsage: { [weak self] r in
            // a normal start, so the agent opens a window that follows its Dock icon; a missing app is installed first
            let app = Installer.appURL(r.entry)
            if !FileManager.default.fileExists(atPath: app.path), let list = Store.loadChecked() { DockIconSync.sync(list) }
            self?.model.begin(r.id, .starting)
            Installer.run("/usr/bin/open", ["-g", app.path])
        },
        quitUsage: { [weak self] r in
            self?.model.begin(r.id, .stopping)
            // only the Dock icon: its usage keeps being read; a normal quit, so the agent quits a window that follows
            // it; pins and the Dock are not touched
            Installer.running(r.entry).forEach { $0.terminate() }
        },
        profileSettings: { [weak self] r in self?.showMain(page: .settings, account: r.id) },
        settingsLink: { [weak self] l in self?.showMain(page: .settings, account: l.profile, section: l.section) },
        moveProfile: { [weak self] ids in                       // the tile bar's own save; not saved: the cards and keys go back
            if self?.settings.saveDashboardOrder(ids) == false { Animated.change { self?.model.reload() } }
        },
        toolTerminal: { [weak self] r in self?.closePalette(); Launcher.openCodex(r.entry) },
        toolAllow: { [weak self] r in self?.changeTool { $0.allowReading(r.entry.id) } },
        toolDisable: { [weak self] r in self?.changeTool { $0.disableTool(r.entry.id) } },
        switchAccount: { [weak self] key in self?.showSwitch(key) },
        newAccount: { [weak self] r in
            let fromPalette = self?.paletteShown ?? false
            self?.closePalette()
            // as Settings ▸ Accounts' Sign in with another account…: the profile's one folder, no address filled in
            ClaudeLogin.logIn(Account(r.entry), email: nil, from: fromPalette ? .outside : .dashboard)
        },
        weekReset: { [weak self] r in self?.closePalette(); WeekReset.open(r.entry) })

    var paletteShown: Bool { palette?.isVisible == true }
    var dashboardShown: Bool { mainWindow?.isVisible == true && mainWindow?.isMiniaturized == false }
    /// The dashboard's usage history can be seen: the window on the Dashboard, not minimised or hidden behind other
    /// windows or on another Space, and Usage history on. Only then is it read again every minute.
    private var historyShown: Bool { windowSeen && nav.page == .dashboard && DashboardPrefs.shared.history }
    /// The main window can be seen: open, not minimised, not hidden behind other windows or on another Space. (Closing it takes none of its
    /// views off, so a view's own on-screen notice can't say it.)
    var windowSeen: Bool {
        guard let w = mainWindow, w.isVisible, !w.isMiniaturized, w.occlusionState.contains(.visible) else { return false }
        return true
    }
    /// The history read again when it can be seen and was last asked for over a minute ago: every minute while it's
    /// in sight, and as soon as it's back in sight.
    private func historyIfStale() {
        if historyShown, Date().timeIntervalSince(stats.asked) >= 60 { stats.reload() }
    }
    private var othersObserver: NSObjectProtocol?
    private var appObservers: [NSObjectProtocol] = []
    private var historyWatch: AnyCancellable?
    private var privacyWatch: AnyCancellable?

    init() {
        // An account icon opening its panel closes the palette (and the palette closes theirs).
        othersObserver = DistributedNotificationCenter.default().addObserver(
            forName: DetailsController.panelOpened, object: nil, queue: .main) { [weak self] note in
            guard (note.object as? String) != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { self?.closePalette() }
        }
        // What the agent saves and does shows on the cards right away, not at the next check.
        let dn = DistributedNotificationCenter.default()
        for name in [Agent.actionsChangedNote, Store.statusChanged] {
            appObservers.append(dn.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.dashboardShown || self.paletteShown else { return }
                    self.model.reload()
                }
            })
        }
        // the profiles in a new order (Settings' tile bar): the dashboard and the launcher follow at once
        appObservers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followOrder() }
        })
        // tools.json or a tool's reading written (the agent's, Settings', a card's): the cards, keys and rows follow at once
        appObservers.append(dn.addObserver(forName: ToolService.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followTools() }
        })
        // A Claude window or Dock icon starting or quitting shows on the cards right away, not at the next check.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            appObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let self, self.dashboardShown || self.paletteShown, let id,
                          id == Launcher.claudeBundleID || id.hasPrefix(Installer.managerID + ".") else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.model.reload() }
                }
            })
        }
        // Usage history switched (Settings ▸ General ▸ Privacy): off, what the history and the launcher's week showed
        // goes; on, it's read once, then only what was added
        historyWatch = DashboardPrefs.shared.$history.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self else { return }
                if !on { self.stats.reload(); self.week.reload(hidden: self.model.hidden) }
                else if self.historyShown { self.stats.reload() }     // else when the Dashboard or the launcher shows
            }
        // Show emails switched (here, or by another process): the cards' rows are made again now, not at the next 10 s tick, so
        // an address in a line or a name leaves them at once
        privacyWatch = AddressPrivacy.shared.$blur.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.model.reload() }
    }

    /// Click on cl_audit's own Dock icon. With its window open (or in the Dock, minimised): a click while it's
    /// behind other windows brings it to the front as it is (Dashboard or Settings, whatever was showing); a
    /// click while it's already in front goes to the Dashboard. Without a window: the launcher palette (the
    /// palette and the window show the same profiles, so they never appear together).
    /// With a sign-in pending or just over (AuthReturn), a click and a double-click alike land on the page and card it was started
    /// from: neither the palette nor the Dashboard. The launcher's own menu item asks for the palette (`openLauncher`).
    func togglePalette(wasInFront: Bool = false) {
        if arrive(.reopen(wasInFront: wasInFront)) { return }
        if paletteShown { closePalette(); return }
        if let w = mainWindow, w.isVisible || w.isMiniaturized {
            if wasInFront && !w.isMiniaturized { showMain(page: .dashboard) }
            else { bringForward() }
            return
        }
        if Date().timeIntervalSince(closedAt) < 0.4 { return }   // the click that just closed it
        if settings.isFirstRun { showMain(page: .settings); return }   // no profile to list: the first-run page instead
        model.reload()
        model.query = ""
        model.selectMostRoom()
        week.reload(hidden: model.hidden)
        // (one hosting view: measured here, and then the panel's content)
        let host = PanelHostingView(rootView: PaletteView(model: model, week: week, actions: actions))
        let fit = PaletteFit.apply(to: host, model: model, week: week, actions: actions, available: DetailsController.availableHeight())
        paletteCap = fit.cap
        let size = fit.size
        let p = palette ?? DetailsPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.setFrame(DetailsController.frame(for: size), display: true)
        palette = p
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p,
                                                                    queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.closePalette() } }
        }
        DistributedNotificationCenter.default().postNotificationName(DetailsController.panelOpened,
                                                                     object: Bundle.main.bundleIdentifier ?? "usage",
                                                                     userInfo: nil, deliverImmediately: true)
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        startKeys()
        // The capacity block: it shows the value held at once. While the launcher is open the numbers are made fresh for it (off the main
        // thread, whether the Dashboard is open or not), and the panel follows the block as it changes (reading → the numbers).
        if !model.rows.isEmpty {
            let b = CapacityBilling.shared
            paletteWatch = b.launcher.objectWillChange.merge(with: b.choices.objectWillChange, b.present.objectWillChange)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refitPalette() }
            b.launcherShown()
        }
        // The filter: typed, the box shrinks inside the panel (it keeps its size); cleared, the panel takes the height of everything again
        // (numbers that came in meanwhile, too). The panel's shadow is the box's shape: drawn again when the box changes.
        queryWatch = model.$query.dropFirst().removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] q in
            guard let self else { return }
            if q.isEmpty { self.refitPalette() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.palette?.invalidateShadow() }
        }
    }

    /// The tools' profiles or their readings changed: what is on screen takes them, smoothly; the launcher takes its height again.
    private func followTools() {
        guard dashboardShown || paletteShown else { return }
        Animated.change(still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { model.reload() }
        refitPalette()
    }

    /// A card's own change to a tool's profile (Enable reading, Disable), written by the model; why not, when it couldn't be.
    private func changeTool(_ change: (LauncherModel) -> String?) {
        var why: String?
        Animated.change(still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { why = change(model) }
        if let why { ClaudeLogin.tellGone("Couldn't save: \(why)") }
    }

    private var paletteWatch: AnyCancellable?
    private var queryWatch: AnyCancellable?
    /// The rows' scrolling height the panel was made with (nil: every row shows).
    private var paletteCap: CGFloat?

    /// The block changed (the numbers came in, or the switch moved), or the filter was cleared: the panel takes the height of what it holds
    /// now, keeping its lower edge (the Dock's side) and the screen's. With a filter typed the panel only grows (the box is smaller than it,
    /// and stays where it is), never shrinks: it is the size the person has been looking at.
    private func refitPalette() {
        guard paletteShown, let p = palette, let host = p.contentView as? PanelHostingView<PaletteView> else { return }
        var f = p.frame
        let typed = !model.query.isEmpty
        let held = host.rootView.rowsCap
        let fit = PaletteFit.apply(to: host, model: model, week: week, actions: actions, available: DetailsController.availableHeight(on: p.screen))
        if typed && fit.size.height <= f.height + 0.5 {
            // (nothing to grow: the view is put back as it was)
            host.rootView = PaletteView(model: model, week: week, actions: actions, rowsCap: held)
            return
        }
        paletteCap = fit.cap
        guard abs(fit.size.height - f.height) > 0.5 else { return }
        f.size.height = fit.size.height
        if let v = (p.screen ?? NSScreen.main)?.visibleFrame {
            if f.maxY > v.maxY - 8 { f.origin.y = v.maxY - 8 - f.height }
            if f.minY < v.minY + 8 { f.origin.y = v.minY + 8 }
        }
        p.setFrame(f, display: true)
        p.invalidateShadow()
    }

    /// The Dashboard at its capacity card (a click on the launcher's block): scrolled to it where the Dashboard puts it. With no card to go
    /// to (the place is Off), or the top panel (it is in the header), the Dashboard just opens.
    func showCapacityCard() {
        requestCapacityJump()
        showMain(page: .dashboard)
    }

    /// The Dashboard is asked to scroll to the card as soon as it is on screen (not at first run: it shows Settings, which has none).
    func requestCapacityJump() { nav.jumpToCapacity = !settings.isFirstRun }

    func closePalette() {
        // (before the guard: a panel ordered out some other way is no longer open all the same; nothing is read for it, no timer runs)
        CapacityBilling.shared.launcherHidden()
        paletteWatch = nil; queryWatch = nil
        guard paletteShown else { return }
        palette?.orderOut(nil)
        closedAt = Date()
        if let k = keyMonitor { NSEvent.removeMonitor(k); keyMonitor = nil }
    }

    /// ↑ ↓ choose, ↩ desktop, ⌘↩ terminal, ⌘1–9 open that account, Esc closes.
    private func startKeys() {
        if keyMonitor != nil { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.paletteShown, e.window === self.palette else { return e }
            let list = self.model.filtered
            switch e.keyCode {
            case 125: self.model.selected = min(self.model.selected + 1, max(list.count - 1, 0)); return nil
            case 126: self.model.selected = max(self.model.selected - 1, 0); return nil
            case 53: self.closePalette(); return nil
            case 2 where e.modifierFlags.contains(.command): self.actions.mainScreen(); return nil   // ⌘D
            case 36, 76:
                guard list.indices.contains(self.model.selected) else { return nil }
                self.actions.activate(list[self.model.selected], terminal: e.modifierFlags.contains(.command))
                return nil
            default:
                if e.modifierFlags.contains(.command), let c = e.charactersIgnoringModifiers, let n = Int(c), n >= 1,
                   list.indices.contains(n - 1) {
                    self.actions.activate(list[n - 1]); return nil
                }
                return e
            }
        }
    }

    /// The window to the front, on whatever page it shows.
    func bringForward() {
        guard let w = mainWindow else { showMain(); return }
        closePalette()
        if w.isMiniaturized { w.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        model.reload()
    }

    // MARK: "the switch is waiting for you" (SwitchWaiting.swift)

    private let switchWatch = SwitchWaitWatch()
    private var switchWatchTimer: Timer?

    /// Looks at the running switch every second or two, for as long as cl_audit runs.
    func watchSwitch() {
        guard switchWatchTimer == nil else { return }
        // in the common modes, so it keeps looking while a menu is open
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated {
                self.switchWatch.tick(running: self.settings.waitingSwitches, front: { self.switchPageInFront($0) })
            }
        }
        RunLoop.main.add(t, forMode: .common)
        switchWatchTimer = t
    }

    /// The Switch page of this switch is what the operator is looking at: cl_audit's window is the key window, on Settings,
    /// with that switch's page selected.
    func switchPageInFront(_ key: String) -> Bool {
        guard let w = mainWindow, w.isKeyWindow, w.isVisible, !w.isMiniaturized else { return false }
        return nav.page == .settings && settings.selection == SettingsModel.switchID && settings.switching == key
    }

    /// The alert's Cancel switch.
    func cancelWaitingSwitch(_ key: String) { settings.cancelWaitingSwitch(key) }

    /// The Switch page (Switch.swift) for "<profile>~<standby account>", in Settings.
    func showSwitch(_ key: String) {
        let profile = SwitchOffer.parse(key)?.profile
        showMain(page: .settings, account: profile)
        settings.reloadIfClean()
        settings.showSwitch(key)
    }

    // MARK: coming back from a sign-in (AuthReturn.swift, docs/auth-return.md)

    /// The launcher from its own menu item: the person asks for it, so a sign-in's way back is over.
    func openLauncher() {
        AuthReturn.clear()
        togglePalette()
    }

    /// Wires the settings window's page to AuthReturn (a sign-in remembers it when it starts), the in-process notices (the end of
    /// a sign-in, the agent's record) and the look at a sign-in that ends without saying so (its login no longer runs).
    func watchAuthReturn() {
        AuthReturn.windowState = { [weak self] in
            guard let self else { return nil }
            let open = self.mainWindow.map { $0.isVisible || $0.isMiniaturized } ?? false
            let shown = self.settings.shownPage()
            return AuthReturn.WindowState(page: open ? (self.nav.page == .dashboard ? .dashboard : .settings) : nil,
                                          selection: shown.selection, switching: shown.switching, selectionIsProfile: shown.isProfile)
        }
        let nc = NotificationCenter.default
        appObservers.append(nc.addObserver(forName: AuthReturn.beganNote, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookAtPendingReturn() }
        })
        // the sign-in ended (its window, the first-run or Switch page seeing the account, the login no longer running): the result is
        // shown on the page it left, without taking the front from what the person is doing
        appObservers.append(nc.addObserver(forName: AuthReturn.endedNote, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.arrive(.completion) }
        })
        // the agent saved a record: the account the sign-in gave is on the page
        appObservers.append(DistributedNotificationCenter.default().addObserver(forName: Store.statusChanged, object: nil, queue: .main) { [weak self] n in
            let id = n.object as? String
            MainActor.assumeIsolated {
                guard let self, let p = AuthReturn.pending, p.profile == nil || p.profile == id else { return }
                self.arrive(.completion)
            }
        })
        // a profile's Dock icon was clicked while its sign-in is pending (it asks cl_audit to land on the sign-in's page)
        appObservers.append(DistributedNotificationCenter.default().addObserver(forName: Installer.authReturnNote, object: nil, queue: .main) { [weak self] n in
            let id = n.object as? String ?? ""
            MainActor.assumeIsolated { _ = self?.arrive(.profileIcon(profile: id)) }
        })
        lookAtPendingReturn()
    }

    private var pendingTimer: Timer?

    /// While a return is pending, every 3 seconds: whether its login ended (a Terminal sign-in no flow follows), then the grace.
    private func lookAtPendingReturn() {
        guard pendingTimer == nil, AuthReturn.pending != nil else { return }
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] timer in
            guard AuthReturn.observe() == .none else { return }
            timer.invalidate()
            MainActor.assumeIsolated { self?.pendingTimer = nil }
        }
        RunLoop.main.add(t, forMode: .common)
        pendingTimer = t
    }

    /// Someone comes back to cl_audit (or the sign-in ends): the one place the answer is made. True when it landed on the page a
    /// sign-in left (the caller then does nothing else); false: the caller does what it always did.
    /// The person's own returns (a click, press and hold, a cold start, Settings…) land on the place and bring the window forward.
    /// The system's land quietly (`landQuietly`): `.completion` (it fires for a sign-in started from the menu bar or a Dock icon too)
    /// and `.activation` (⌘-Tab, the browser or Terminal handing control back).
    @discardableResult
    func arrive(_ event: AuthReturn.Event) -> Bool {
        let d = AuthReturn.decide(event)
        guard let place = d.place else { return false }
        switch event {
        case .completion: landQuietly(place, opensWindow: false)
        case .activation: landQuietly(place, opensWindow: true)
        default:
            // (the window is on that page already: a click brings it forward as it is; the card is scrolled to once, on the way
            // back, never again under the person's hand)
            if showsPlace(place) { bringForward() } else { showPlace(place) }
        }
        return true
    }

    /// A return the person didn't ask for on screen. It changes nothing a window shows: a window on the place already shows the
    /// result itself, and a window on any other page (another profile, the Dashboard, a page with edits being typed) is left as it
    /// is, since swapping it would reload the page under the person's hand (SettingsModel.reloadIfClean) and drop what isn't saved.
    /// Only a window that was closed opens (`opensWindow`: an activation, the person came back to cl_audit; a finished sign-in never
    /// reopens a window the person closed after "Signed in."), on the place, with nothing on it to lose. Never takes the front
    /// from another app (an activation is cl_audit being in front already).
    private func landQuietly(_ place: AuthReturn.Place, opensWindow: Bool) {
        if showsPlace(place) { return }
        let w = mainWindow
        let closed = w == nil || !(w!.isVisible || w!.isMiniaturized)
        if closed && opensWindow { showPlace(place) }
    }

    /// The window is open on this page, with the card's page selected.
    func showsPlace(_ place: AuthReturn.Place) -> Bool {
        guard let w = mainWindow, w.isVisible, !w.isMiniaturized, nav.page == (place.page == .dashboard ? .dashboard : .settings) else { return false }
        return place.page == .dashboard || (settings.selection == (place.selection ?? settings.homeSelection) && (place.switching == nil || settings.switching == place.switching))
    }

    /// The window on the page and card of `place`, with the result of the sign-in there. A page that is gone (the profile was
    /// removed) is no place to return to: Settings ▸ General shows and the pending return is over.
    func showPlace(_ place: AuthReturn.Place, activate: Bool = true) {
        if !activate && mainWindow == nil { return }            // nothing is open: the next return opens it there
        if place.page == .dashboard { showMain(page: .dashboard, returning: true, activate: activate); return }
        let there = settings.landOn(place)
        showMain(page: .settings, returning: true, activate: activate)
        if !there { AuthReturn.clear() }
    }

    /// `returning`: the way back from a sign-in (showPlace), not the person's choice: a pending return is kept, and the page was
    /// chosen already. Any other call is a choice of a page and ends a pending return. `activate`: false leaves the front alone.
    func showMain(page: MainPage = .dashboard, account: String? = nil, section: String? = nil, returning: Bool = false, activate: Bool = true) {
        if !returning { AuthReturn.clear() }
        var page = page
        if page == .dashboard && settings.isFirstRun { page = .settings }       // nothing to show yet: "Set up cl_audit" first
        // the periodic look for Claude Code runs only while Settings is on screen (SettingsModel.watchClaude)
        settings.windowShowsSettings = { [weak self] in
            guard let self, let w = self.mainWindow else { return false }
            return w.isVisible && !w.isMiniaturized && self.nav.page == .settings
        }
        closePalette()
        watchSwitch()           // a switch is only ever started from the window: from now on its alert is watched
        model.reload()
        wireFilter()
        // The switch's own handler would pick the Dashboard tile; skip it once (only an open window runs it).
        if page == .settings && nav.page != .settings && mainWindow != nil { nav.keepSettingsSelection = true }
        if nav.page != page { nav.setByCode = page }
        nav.page = page
        if page == .settings && returning {
            // the way back from a sign-in: the page and card were chosen (SettingsModel.show), nothing is reset to General
        } else if page == .settings {
            // From an icon: that account's page. From inside the app: the Dashboard tile.
            // (a tool's page is named by its key; the file is read again, as it may be one just added)
            if ToolKeys.id(account) != nil { settings.reloadTools() }
            if let account, ToolKeys.id(account).map({ settings.tool($0) != nil }) ?? settings.accounts.contains(where: { $0.id == account }) {
                settings.reloadIfClean(); settings.selection = account
                settings.scrollTo = section                 // a link's section on that page (SettingsLink), scrolled to
            } else {
                settings.openDefault()
                // no profile named: Settings ▸ General (the Dashboard tile), scrolled to a card of it ("Capacity settings" in the menu bar)
                if account == nil, settings.selection == settings.homeSelection { settings.scrollTo = section }
            }
        }
        if mainWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 820),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "cl_audit"
            w.styleMask.insert(.fullSizeContentView)      // the chassis runs under the title bar
            w.titlebarAppearsTransparent = true
            w.tabbingMode = .disallowed
            w.contentViewController = MainWindowView(nav: nav, model: model, stats: stats, settings: settings, actions: actions).controller()
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("ClaudeUsageMain")
            if !w.setFrameUsingName("ClaudeUsageMain") { w.center() }
            mainWindow = w
            FacePrefs.shared.window = w                  // Silver: the light appearance; the others dark
            // back in sight (from behind other windows, the Dock or another Space): the history, if over a minute old
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didDeminiaturizeNotification] {
                appObservers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.historyIfStale()
                        CapacityBilling.shared.windowSeenChanged()     // what the capacity card missed while it couldn't be seen
                    }
                })
            }
            // closing the window doesn't take its views off (it isn't released), so Capacity asks the window itself whether it can be seen
            CapacityBilling.shared.seen = { [weak self] in self?.windowSeen ?? false }
        }
        if page == .dashboard { stats.reload() }          // Settings has no history; going to the Dashboard reads it
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        CapacityBilling.shared.windowSeenChanged()        // (shown again after it was closed)
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                MainActor.assumeIsolated {
                    guard self.mainWindow?.isVisible == true || self.paletteShown else { return }
                    self.model.reload()
                    self.ticks += 1
                    self.historyIfStale()                              // every minute, while it can be seen
                }
            }
        }
    }
}
