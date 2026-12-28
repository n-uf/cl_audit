// Rules: Opening and closing and Usage in the Dock, run only by the cl_audit agent (Agent.swift), whether or not
// cl_audit is open. What applies to a profile comes from AccountEntry.runs.
//
//   Dock app runs · At login          started when you log in (its Claude window left as it is)
//   Dock app runs · With Claude       started when its Claude window opens, quit 10 s after the window quits
//                                      (a Claude update restarts the window; not offered without a Claude window)
//   Dock app runs · When you start it only when you start it
//   Open Claude (Dock icon card)      the Claude window opens and quits with the Dock icon:
//                                      a Dock icon you start opens its window (not at login); one that quits normally
//                                      quits it too (Claude can ask about unsent work)
//   Usage in the Dock off              its Dock icon quits (the window left alone), is unpinned and its app removed,
//                                      with what macOS keeps for it; its place in the Dock is remembered here. On
//                                      again: cl_audit installs it, and it's pinned back in its place and started.
//   A disabled profile (AccountEntry.enabled) has no Dock icon, as with Usage in the Dock off: AccountEntry.runs says so, and
//   its own switch stays as it was set. On again, the icon comes back in its place the same way.
//   A Dock icon dragged out of the Dock by hand turns Usage in the Dock off (kept in the Dock by hand: on); only the
//   agent records that, through the one locked write of the profiles file. A Dock that can't be read, is empty or lost
//   several of them at once turns none off (DockFollow).
// None of this touches the usage: the agent reads it for every enabled profile, always. Starting or quitting a Dock icon
// never restarts the Dock; only a pin or unpin does, once, through DockWriter (once for all the switches turned together).
//
// While the Dock draws a profile's tile itself (its Dock tile plug-in's heartbeat, TileTracker in DockTile.swift), the
// rules above start no Dock icon app: the tile shows the usage, and the app runs only when you start it (a click). One the
// agent started quits once the tile is drawn. With no tile for a minute the copy is opened once; still none (Dock Tiles
// turned off in System Settings, say), its Dock icon app runs by the rules above, as before, until a heartbeat comes back.

import AppKit

/// Something the agent is doing for a profile, for the dashboard's switches.
struct AgentAction: Codable, Equatable {
    enum Kind: String, Codable { case dockStarts, dockQuits, windowOpens, windowQuits }
    var kind: Kind
    var at: Date          // when it started, or (dockQuits) when the Dock icon quits
}

/// The rules at work, on the main actor; what takes an app away runs off it (`removeUnlessWanted`).
@preconcurrency @MainActor
final class AgentRules {
    private var accounts: [AccountEntry] = []
    private var lastOpen: [String: Bool] = [:]
    private var lastDock: [String: Bool] = [:]          // Usage in the Dock as last acted on
    private var startedByAgent: [String: Date] = [:]
    private var quitWork: [String: DispatchWorkItem] = [:]
    private var observers: [NSObjectProtocol] = []
    private let loginAt: Date?
    private let defaults: UserDefaults                  // the agent's: each profile's Dock place ("dockPlace.<id>")
    // A Dock icon app being taken away (main thread only): from removeApp until it is gone, wanted again or given up
    private(set) var removing: Set<String> = []
    private(set) var takeAwayWork: [String: DispatchWorkItem] = [:]     // the next try, while one waits
    /// One more each time a removal starts or is called off, never back: what belongs to an earlier one (a wait, a try that is still
    /// running) is told by it and dropped.
    private var takeAwayGen: [String: UInt64] = [:]
    private var gaveUpAt: [String: Date] = [:]          // the ones given up: tidy leaves them alone for a while
    static let maxTakeAwayAttempts = 5
    private static let restAfterGivingUp: TimeInterval = 3600
    private(set) var pinning: Set<String> = []      // the ones whose pin is under way
    private var follow = DockFollow()                   // what the last looks at the Dock saw
    private var quietAt: [String: Date] = [:]           // a Dock icon asked to quit without its window
    private var seeded = false
    /// The Dock draws the tiles: each Dock icon app by its tile's heartbeat (DockTile.swift), and the build of each copy
    /// it was asked about (a new one starts over).
    private var tiles = TileTracker()
    /// The Dock tile menu's last asks ("<action>:<id>"), so a repeat within 2 s does nothing.
    private var menuAsked: [String: Date] = [:]
    private var copyBuilds: [String: String] = [:]
    /// What it's doing now, for the dashboard (written into the agent's mark).
    private(set) var actions: [String: AgentAction] = [:] { didSet { if actions != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    /// A profile's running Dock icon app, for what comes forward in its place (a check hands in a stand-in).
    private let iconApp: (AccountEntry) -> NSRunningApplication?
    /// Takes a profile's Dock icon app away; called off the main thread. The wait before another try. (A check hands in its own.)
    private let removeDockApp: @Sendable (_ id: String, _ app: URL) -> DockAppRemovalOutcome
    private let takeAwayRetry: TimeInterval
    /// The wait for the Dock to settle before pinning, and how a Dock icon app is opened. (A check hands in its own.)
    private let pinWait: TimeInterval
    private let launchDock: (URL) -> Void

    init(defaults: UserDefaults, iconApp: @escaping (AccountEntry) -> NSRunningApplication? = Installer.iconApp,
         removeDockApp: @escaping @Sendable (_ id: String, _ app: URL) -> DockAppRemovalOutcome = AgentRules.removeUnlessWanted,
         takeAwayRetry: TimeInterval = 30, pinWait: TimeInterval = 4,
         launchDock: @escaping (URL) -> Void = { Installer.run("/usr/bin/open", ["-g", $0.path, "--args", "--no-follow"]) }) {
        self.defaults = defaults
        self.iconApp = iconApp
        self.removeDockApp = removeDockApp
        self.takeAwayRetry = takeAwayRetry
        self.pinWait = pinWait
        self.launchDock = launchDock
        loginAt = Self.consoleLoginTime()
        let stored = defaults.double(forKey: "loginSession")
        // a new login session (not a restart of the agent within one); the very first run counts only right after
        // logging in, so installing cl_audit doesn't start Dock icons you quit
        let newSession: Bool = loginAt.map {
            abs($0.timeIntervalSince1970 - stored) > 1 && (stored != 0 || Date().timeIntervalSince($0) < 600)
        } ?? (ProcessInfo.processInfo.systemUptime < 300)
        if let list = Store.loadChecked() { seed(list) }

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let launched = note.name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated { self?.appChanged(app, launched: launched) }
            })
        }
        // after sleep every tile's heartbeat is old: a minute's patience before any Dock icon app is opened for it
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tiles.woke() }
        })
        let dn = DistributedNotificationCenter.default()
        observers.append(dn.addObserver(forName: Installer.iconQuitNote, object: nil, queue: .main) { [weak self] note in
            if let id = note.object as? String { MainActor.assumeIsolated { self?.iconQuit(id) } }
        })
        observers.append(dn.addObserver(forName: Installer.appsChangedNote, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyDockSwitches() }
        })
        // a Dock icon app you started is in front and has handed over: only now can its window come forward in its place
        observers.append(dn.addObserver(forName: DockTile.iconStartedNote, object: nil, queue: .main) { [weak self] note in
            guard let id = note.object as? String else { return }
            MainActor.assumeIsolated {
                guard let self, let e = self.accounts.first(where: { $0.id == id }), let app = self.iconApp(e) else { return }
                self.dockStarted(e, app)
            }
        })
        // the Dock tile's own menu (its app not running): what it asks, the agent does (DockTileMenu)
        observers.append(dn.addObserver(forName: DockTile.menuNote, object: nil, queue: .main) { [weak self] note in
            guard let (act, target) = DockTileMenu.parse(note.object) else { return }
            MainActor.assumeIsolated { self?.tileMenu(act, target) }
        })
        observers.append(dn.addObserver(forName: Installer.quietQuitNote, object: nil, queue: .main) { [weak self] note in
            if let id = note.object as? String { MainActor.assumeIsolated { self?.quietAt[id] = Date() } }
        })
        let session = loginAt?.timeIntervalSince1970
        if newSession {
            agentLog.log("agent: new login session, starting the Dock icons that run at login")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.atLogin()
                if let session { defaults.set(session, forKey: "loginSession") }    // only once they're started
            }
        } else if let session {
            defaults.set(session, forKey: "loginSession")
        }
        tidy()
        applyDockSwitches()
    }

    /// A row of the Dock tile's own menu: only for a profile with a Dock icon; the same ask twice in 2 s once; the window opened or quit
    /// only as it can be.
    private func tileMenu(_ act: DockTileMenu.Act, _ target: String) {
        // (a switch names the Switch page's key, "<profile>~<standby>": its profile is the part before the ~)
        let id = DockTileMenu.profile(act, target)
        guard let e = accounts.first(where: { $0.id == id }), e.runs.dockIcon else { return }
        let key = DockTileMenu.object(act, target), now = Date()
        if let last = menuAsked[key], case let d = now.timeIntervalSince(last), d >= 0, d < 2 { return }
        menuAsked[key] = now
        agentLog.log("agent: \(id, privacy: .public): Dock tile menu: \(act.rawValue, privacy: .public)")
        switch act {
        case .openWindow:
            guard e.claudeWindow else { return }
            actions[id] = AgentAction(kind: .windowOpens, at: now)
            Self.openWindow(e, inPlaceOf: Installer.iconApp(e))       // (the icon's own menu; the tile's: no app runs)
        case .quitWindow:
            guard e.claudeWindow, windowOpen(e) else { return }
            actions[id] = AgentAction(kind: .windowQuits, at: now)
            _ = ClaudeWindow.quit(Account(e))
        case .dashboard: Installer.openDashboard()
        case .settings: Installer.openSettings(account: id)
        // (the plug-in posts Quick chat's and Refresh now's own notices; Quit and keep is the app's; the Dock menus
        // have no account rows, so a switch, a sign-in or an added account never comes from here)
        case .quickChat, .refresh, .quitKeep, .switchTo, .signIn, .addAccount: break
        }
    }

    /// The state the agent starts from. What changed while it wasn't running is caught up: a Dock icon that's on
    /// and installed but not in the Dock is pinned and started as if just turned on (one that's off is removed by
    /// `tidy`), so the switch isn't then "adopted" back from the Dock.
    private func seed(_ list: [AccountEntry]) {
        seeded = true
        accounts = list
        let acts = Launcher.activity(for: list.map(Account.init))
        for e in list {
            lastOpen[e.id] = acts[Account(e).configDir]?.desktopOpen ?? false
            let app = Installer.appURL(e)
            let behind = e.runs.dockIcon && FileManager.default.fileExists(atPath: app.path) && DockManager.pinState(app) == false
            lastDock[e.id] = behind ? false : e.runs.dockIcon
            if behind { DockManager.markChange(app) }
            if e.runs.dockIcon { DockTile.setWindowOpen(e.id, lastOpen[e.id] ?? false) }
        }
    }

    /// The profiles file changed. A profile seen for the first time starts from its window's state now, so the
    /// window opening later counts as opening.
    func update(_ list: [AccountEntry]) {
        guard seeded else { seed(list); applyDockSwitches(); return }
        accounts = list
        let fresh = list.filter { lastOpen[$0.id] == nil }
        if !fresh.isEmpty {
            let acts = Launcher.activity(for: fresh.map(Account.init))
            for e in fresh { lastOpen[e.id] = acts[Account(e).configDir]?.desktopOpen ?? false }
        }
        applyDockSwitches()
    }

    /// Every 30 s: a Dock icon moved by hand, where each one is, and actions that are over.
    func tick() {
        adoptDock()
        rememberPlaces()
        tidy()
        windowsChanged()            // the window dot's word, kept right even when a window's notice came too early
        drawTiles()
        let now = Date()
        actions = actions.filter { _, a in a.kind == .dockQuits ? a.at > now - 2 : now.timeIntervalSince(a.at) < 30 }
    }

    // MARK: at login

    private func atLogin() {
        let acts = Launcher.activity(for: accounts.map(Account.init))
        for e in accounts {
            let r = e.runs, open = acts[Account(e).configDir]?.desktopOpen ?? false
            if r.atLogin || (r.withWindow && open) { startDock(e, reason: r.atLogin ? "at login" : "its window is open") }
        }
    }

    /// The first minutes after you log in: a Dock icon macOS reopens doesn't open its window then.
    private var loggingIn: Bool { loginAt.map { Date().timeIntervalSince($0) < 180 } ?? (ProcessInfo.processInfo.systemUptime < 180) }

    // MARK: windows and Dock icons starting and quitting

    private func appChanged(_ app: NSRunningApplication, launched: Bool) {
        if app.bundleIdentifier == Launcher.claudeBundleID {
            // a window that just started has its arguments a moment later; a quitting one is gone right away
            windowsChanged()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.windowsChanged() }
        } else if let bid = app.bundleIdentifier, bid.hasPrefix(Installer.managerID + "."),
                  let e = accounts.first(where: { Installer.bundleID($0) == bid }) {
            // started: its window waits for the app's own word (DockTile.iconStartedNote), as it may not have handed over yet
            if launched {
                if actions[e.id]?.kind == .dockStarts { actions[e.id] = nil }
            } else {
                if actions[e.id]?.kind == .dockQuits { actions[e.id] = nil }
                // quit: the Dock draws its tile again from now on
                tiles.ready(e.id)
            }
        }
    }

    private func windowsChanged() {
        let acts = Launcher.activity(for: accounts.map(Account.init))
        for e in accounts {
            let open = acts[Account(e).configDir]?.desktopOpen ?? false
            let was = lastOpen[e.id]
            lastOpen[e.id] = open
            if e.runs.dockIcon { DockTile.setWindowOpen(e.id, open) }
            if actions[e.id]?.kind == .windowOpens && open { actions[e.id] = nil }
            if actions[e.id]?.kind == .windowQuits && !open { actions[e.id] = nil }
            guard let was, was != open, e.runs.withWindow else { continue }
            if open {
                quitWork[e.id]?.cancel(); quitWork[e.id] = nil
                if actions[e.id]?.kind == .dockQuits { actions[e.id] = nil }
                if !Installer.isRunning(e) { startDock(e, reason: "its window opened") }
            } else if Installer.isRunning(e) {
                let w = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.quitWork[e.id] = nil
                    guard let now = self.accounts.first(where: { $0.id == e.id }), now.runs.withWindow,
                          !self.windowOpen(now) else { if self.actions[e.id]?.kind == .dockQuits { self.actions[e.id] = nil }; return }
                    self.quitDock(now, reason: "its window quit")
                }
                quitWork[e.id]?.cancel()
                quitWork[e.id] = w
                actions[e.id] = AgentAction(kind: .dockQuits, at: Date() + 10)
                DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: w)
            }
        }
    }

    /// A Dock icon app is in front and has handed over (DockTile.iconStartedNote): started by you (a click in the Dock, the
    /// dashboard), its window opens too when it follows.
    private func dockStarted(_ e: AccountEntry, _ app: NSRunningApplication) {
        let byAgent = startedByAgent[e.id].map { Date().timeIntervalSince($0) < 20 } ?? false
        let quiet = Processes.arguments(of: app.processIdentifier).contains("--no-follow")
        // Dock icon ▸ Open Claude on: starting the Dock icon opens the window (off: it never does)
        guard e.runs.windowFollowsDock, !byAgent, !quiet, !loggingIn, !windowOpen(e) else { return }
        agentLog.log("agent: \(e.id, privacy: .public): Dock icon started, opening its window")
        actions[e.id] = AgentAction(kind: .windowOpens, at: Date())
        Self.openWindow(e, inPlaceOf: app)
    }

    /// A profile's Claude window, for a click on its Dock icon that started the icon's app or for its menu's "Open Claude window". The app
    /// in front is then the icon's (`icon`), not the agent, and it has handed over (IconAsk.startLeadsTo, menuLeadsTo): what opens comes in
    /// its place. nil: no icon app runs (the Dock tile's own menu).
    static func openWindow(_ e: AccountEntry, inPlaceOf icon: NSRunningApplication?) {
        Launcher.openClaude(Account(e), inPlaceOf: icon)
    }

    /// A Dock icon quit normally (not a reinstall, not Usage in the Dock off, not "Quit and keep Claude window"). A
    /// quit that was asked to leave the window (by cl_audit or the agent) in the last 10 s is never taken for one,
    /// even when its own notice came too late.
    private func iconQuit(_ id: String) {
        if let q = quietAt[id], Date().timeIntervalSince(q) < 10 { return }
        guard let e = accounts.first(where: { $0.id == id }), e.runs.windowFollowsDock, windowOpen(e) else { return }
        agentLog.log("agent: \(id, privacy: .public): Dock icon quit, quitting its window")
        actions[id] = AgentAction(kind: .windowQuits, at: Date())
        ClaudeWindow.quit(Account(e))
    }

    private func windowOpen(_ e: AccountEntry) -> Bool {
        Launcher.activity(for: [Account(e)])[Account(e).configDir]?.desktopOpen ?? false
    }

    /// Starts a Dock icon app (in the background, its window left alone). While the Dock draws a pinned copy's tile, the
    /// rules (at login, with its window) start none: only `force` (the tracker's open once or as before) does. A copy not
    /// in the Dock (yet) starts as before: macOS lets the Dock use its plug-in once it has run.
    private func startDock(_ e: AccountEntry, reason: String, force: Bool = false) {
        let app = Installer.appURL(e)
        guard e.runs.dockIcon, FileManager.default.fileExists(atPath: app.path), !Installer.isRunning(e) else { return }
        guard force || tiles.asBefore(e.id) || !DockManager.isPinned(app) else {
            agentLog.log("agent: \(e.id, privacy: .public): not starting its Dock icon (\(reason, privacy: .public)): the Dock draws its tile")
            return
        }
        agentLog.log("agent: \(e.id, privacy: .public): starting its Dock icon (\(reason, privacy: .public))")
        startedByAgent[e.id] = Date()
        actions[e.id] = AgentAction(kind: .dockStarts, at: Date())
        launchDock(app)
    }

    // MARK: the Dock draws the tiles

    /// Every 30 s: each Dock icon app by the Dock's heartbeat for its tile (TileTracker). The app the agent started quits
    /// once the Dock draws the tile; with no tile for a minute the copy is opened once; still none, it runs as before.
    private func drawTiles() {
        let now = Date()
        tiles.tick(now: now)
        for e in accounts where e.runs.dockIcon && !removing.contains(e.id) && !pinning.contains(e.id) {
            let app = Installer.appURL(e)
            // (the Dock's list can't be read: nothing is said of its tile this time)
            guard FileManager.default.fileExists(atPath: app.path), let pinned = DockManager.pinState(app) else { continue }
            // another build, or a copy made again: it starts over (its one open included)
            let build = Installer.info(app)?["UsageBuild"] as? String ?? "-"
            if let was = copyBuilds[e.id], was != build { tiles.forget(e.id) }
            copyBuilds[e.id] = build
            let running = Installer.running(e)
            // the agent's own start carries --no-follow (startDock; an update's restart of one you started also says
            // it's yours); a click carries nothing. A copy macOS reopens at login counts as yours: it quits by itself
            // once left (IconHost.quitIfLeft), not here
            let facts = TileTracker.Facts(pinned: pinned, running: !running.isEmpty,
                                          ours: running.contains { DockTile.agentStarted(Processes.arguments(of: $0.processIdentifier)) },
                                          inFront: running.contains(where: \.isActive), lastBeat: DockTile.lastBeat(e.id))
            switch tiles.step(e.id, facts, now: now) {
            case .none: break
            case .quit:
                agentLog.log("agent: \(e.id, privacy: .public): the Dock draws its tile, quitting its Dock icon app")
                quitQuietly(e) {}
            case .openOnce:
                agentLog.log("agent: \(e.id, privacy: .public): no tile from the Dock for a minute, opening its Dock icon app once")
                startDock(e, reason: "once, so the Dock may draw its tile", force: true)
            case .asBefore:
                agentLog.log("agent: \(e.id, privacy: .public): the Dock draws no tile for it, its Dock icon app runs as before")
                // as before: it runs when its rule says so (at login, or with its window open), else not
                let r = e.runs, wants = r.atLogin || (r.withWindow && lastOpen[e.id] == true)
                if wants { startDock(e, reason: "the Dock draws no tile", force: true) }
                else { quitDock(e, reason: "the Dock draws no tile, and its rule doesn't run it") }
            }
        }
    }

    /// Quits a Dock icon without taking its window along.
    private func quitDock(_ e: AccountEntry, reason: String) {
        guard Installer.isRunning(e) else { return }
        agentLog.log("agent: \(e.id, privacy: .public): quitting its Dock icon (\(reason, privacy: .public))")
        quitQuietly(e) {}
    }

    /// Asks a Dock icon to quit without its window, waits for it (up to 3 s, then forced) and calls `done`, without
    /// holding up the main thread.
    private func quitQuietly(_ e: AccountEntry, then done: @escaping @MainActor () -> Void) {
        let apps = Installer.running(e)
        guard !apps.isEmpty else { done(); return }
        quietAt[e.id] = Date()
        DistributedNotificationCenter.default().postNotificationName(Installer.quietQuitNote, object: e.id, userInfo: nil, deliverImmediately: true)
        let deadline = Date() + 3.3
        func check() {
            if apps.allSatisfy(\.isTerminated) { done(); return }
            if Date() > deadline { apps.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }; done(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { check() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { apps.forEach { $0.terminate() }; check() }
    }

    // MARK: Usage in the Dock

    /// Usage in the Dock turned on or off (in cl_audit, or by dragging the icon): quit and unpin, or pin and start.
    /// A new profile's Dock icon is pinned after the other cl_audit icons once cl_audit has installed it.
    private func applyDockSwitches() {
        // switches turned together are one Dock write each way
        var toPin: [(id: String, request: DockManager.PinRequest)] = []
        var toRemove: [AccountEntry] = []
        for e in accounts {
            let on = e.runs.dockIcon, app = Installer.appURL(e)
            let exists = FileManager.default.fileExists(atPath: app.path)
            if on { callOffTakeAway(e.id) }           // (so that off again, however soon, starts a removal of its own)
            if let was = lastDock[e.id], was == on { continue }
            if lastDock[e.id] == nil && !on { lastDock[e.id] = false; continue }      // a new profile without a Dock icon
            if on {
                guard exists else { lastDock[e.id] = lastDock[e.id] ?? false; continue }   // cl_audit installs it first
                lastDock[e.id] = true
                let place = defaults.object(forKey: "dockPlace.\(e.id)") as? String
                agentLog.log("agent: \(e.id, privacy: .public): Usage in the Dock on, pinning \(place == nil ? "after the other icons" : "in its place", privacy: .public) and starting")
                pinning.insert(e.id)
                DockTile.setWindowOpen(e.id, lastOpen[e.id] ?? false)
                toPin.append((e.id, DockManager.PinRequest(app: app, after: place)))
                startDock(e, reason: "Usage in the Dock on")
            } else {
                lastDock[e.id] = false
                agentLog.log("agent: \(e.id, privacy: .public): Usage in the Dock off")
                toRemove.append(e)
            }
        }
        if !toPin.isEmpty {
            let pinned = toPin.map(\.id)
            DockManager.pinBatchInBackground(toPin.map(\.request), wait: pinWait) { [weak self] in
                MainActor.assumeIsolated {
                    for id in pinned { self?.pinning.remove(id); self?.tiles.ready(id) }
                }
            }
        }
        if !toRemove.isEmpty { removeApps(toRemove) }
        let ids = Set(accounts.map(\.id))
        lastDock = lastDock.filter { ids.contains($0.key) }
        lastOpen = lastOpen.filter { ids.contains($0.key) }
        // (a profile that is gone: its app is the sync's to take away)
        for id in removing.union(gaveUpAt.keys) where !ids.contains(id) { callOffTakeAway(id) }
    }

    private func removeApp(_ e: AccountEntry) { removeApps([e]) }

    /// Usage in the Dock off: its place in the Dock remembered, the Dock icon quit (its window left alone), unpinned
    /// in one Dock write, and its app removed with what macOS keeps for it. Turned back on meanwhile, it stays.
    /// Several at once quit side by side, and the last one gone starts the one write for all of them.
    private func removeApps(_ list: [AccountEntry]) {
        var seen: Set<String> = []
        let taken = list.filter {
            FileManager.default.fileExists(atPath: Installer.appURL($0).path) && !removing.contains($0.id) && seen.insert($0.id).inserted
        }
        guard !taken.isEmpty else { return }
        // (every place is read here, before any pin goes: a neighbour that goes too is still there to be named)
        let batch: [(entry: AccountEntry, app: URL, gen: UInt64)] = taken.map { e in
            let app = Installer.appURL(e)
            if let p = DockManager.place(of: app) { defaults.set(p, forKey: "dockPlace.\(e.id)") }
            let gen = callOffTakeAway(e.id)
            removing.insert(e.id)
            agentLog.log("agent: \(e.id, privacy: .public): quitting, unpinning and removing its Dock icon app")
            return (e, app, gen)
        }
        var quitting = batch.count
        for item in batch {
            quitQuietly(item.entry) { [weak self] in
                quitting -= 1
                guard quitting == 0, let self else { return }
                let stillValid = batch.filter { self.takeAwayGen[$0.entry.id] == $0.gen }
                guard !stillValid.isEmpty else { return }
                DockManager.unpinBatch(stillValid.map(\.app)) { [weak self] in
                    MainActor.assumeIsolated {
                        for item in stillValid { self?.takeAway(item.entry.id, gen: item.gen, attempt: 1) }
                    }
                }
            }
        }
    }

    /// The removal under way for a profile, if any, is over: no other try, and what a running one still says is dropped. Returns the
    /// number for the next one.
    @discardableResult
    private func callOffTakeAway(_ id: String) -> UInt64 {
        takeAwayWork.removeValue(forKey: id)?.cancel()
        removing.remove(id)
        gaveUpAt[id] = nil
        let gen = (takeAwayGen[id] ?? 0) + 1
        takeAwayGen[id] = gen
        return gen
    }

    /// Its app itself, once it is out of the Dock, under the name the profile has now. Off the main thread: it may wait for another process
    /// that changes the Dock icon apps, and is then tried again a few times.
    private func takeAway(_ id: String, gen: UInt64, attempt: Int) {
        guard takeAwayGen[id] == gen else { return }
        takeAwayWork[id] = nil
        guard let now = Store.loadChecked()?.first(where: { $0.id == id }), !now.runs.dockIcon else { callOffTakeAway(id); return }
        let currentApp = Installer.appURL(now), remove = removeDockApp
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let outcome = remove(id, currentApp)
            DispatchQueue.main.async { self?.tookAway(id, gen: gen, attempt: attempt, outcome) }
        }
    }

    private func tookAway(_ id: String, gen: UInt64, attempt: Int, _ outcome: DockAppRemovalOutcome) {
        guard takeAwayGen[id] == gen else {
            // turned on again just as its app went: it is pinned and started once cl_audit has made it again
            if outcome == .removed, accounts.contains(where: { $0.id == id && $0.runs.dockIcon }) { lastDock[id] = false; applyDockSwitches() }
            return
        }
        switch outcome {
        case .removed:
            callOffTakeAway(id)
            tiles.forget(id); copyBuilds[id] = nil
            agentLog.log("agent: \(id, privacy: .public): Dock icon app removed")
        case .wanted:
            callOffTakeAway(id)
        case .busy where attempt < Self.maxTakeAwayAttempts:
            agentLog.error("agent: \(id, privacy: .public): its Dock icon app couldn't be removed yet, trying again in \(Int(self.takeAwayRetry)) s")
            let next = DispatchWorkItem { [weak self] in self?.takeAway(id, gen: gen, attempt: attempt + 1) }
            takeAwayWork[id] = next
            DispatchQueue.main.asyncAfter(deadline: .now() + takeAwayRetry, execute: next)
        case .busy, .failed:
            callOffTakeAway(id)
            gaveUpAt[id] = Date()
            agentLog.error("agent: \(id, privacy: .public): its Dock icon app couldn't be removed (\(outcome == .busy ? "another process kept changing them" : "no lock, or it can't be deleted", privacy: .public)), given up for now")
        }
    }

    /// Takes the app away unless the profiles file, read once nobody else changes the apps, has its Usage in the Dock on again (or can't say).
    @Sendable nonisolated static func removeUnlessWanted(_ id: String, _ app: URL) -> DockAppRemovalOutcome {
        AccountRemoval.removeDockAppOutcome(id: id, app: app, unless: {
            Store.loadRaw()?.first { $0.id == id }.map(\.runs.dockIcon) ?? true
        })
    }

    /// Where each pinned Dock icon is, so one that goes (Usage in the Dock off, or dragged out) comes back there.
    private func rememberPlaces() {
        for e in accounts where e.runs.dockIcon {
            if let p = DockManager.place(of: Installer.appURL(e)) { defaults.set(p, forKey: "dockPlace.\(e.id)") }
        }
    }

    /// The switch follows the Dock: a Dock icon dragged out by hand → Usage in the Dock off (and its app goes), once two looks in a row
    /// see it gone, alone, from a list that can be read (DockFollow); kept in the Dock by hand → on.
    private func adoptDock() {
        let installed = accounts.filter { $0.enabled && FileManager.default.fileExists(atPath: Installer.appURL($0).path) }
        let settled = installed.filter { !pinning.contains($0.id) && !removing.contains($0.id) && !DockManager.changing(Installer.appURL($0)) }
        let was = follow.held
        let changes = follow.look(installed, settled: Set(settled.map(\.id)), pins: DockManager.pins())
        if let held = follow.held, held != was { dockLog.error("the Dock: \(held.words, privacy: .public), so no Usage in the Dock is turned off") }
        for (id, hidden) in changes {
            guard let e = installed.first(where: { $0.id == id }) else { continue }
            // (not saved: nothing else is done, and the next look tries again)
            guard Store.update(id, { $0.iconHidden = hidden }) else { continue }
            dockLog.log("\(id, privacy: .public): Dock \(hidden ? "lacks" : "has", privacy: .public) it, switch follows (\(hidden ? "off" : "on", privacy: .public))")
            DockManager.markChange(Installer.appURL(e))
            lastDock[id] = !hidden            // the Dock already shows it as it is
            if hidden { var off = e; off.iconHidden = true; removeApp(off) }
        }
    }

    /// A Dock icon app for a profile whose Usage in the Dock is off isn't supposed to exist (one an older version
    /// kept, or hid): it goes, its window left alone. Read fresh, so a profile just turned on is never touched. One that couldn't be
    /// removed is left for an hour, or until its switch is used: this look comes every 30 s.
    private func tidy() {
        guard let fresh = Store.loadChecked() else { return }
        var toRemove: [AccountEntry] = []
        for e in fresh where !e.runs.dockIcon {
            if let at = gaveUpAt[e.id], abs(Date().timeIntervalSince(at)) < Self.restAfterGivingUp { continue }
            let app = Installer.appURL(e)
            guard FileManager.default.fileExists(atPath: app.path), !DockManager.changing(app) else { continue }
            toRemove.append(e)
        }
        removeApps(toRemove)
    }

    // MARK: the login session

    /// When you logged in to the Mac (the console session in the login records), so a restart of the agent within
    /// the same session doesn't start the At login Dock icons again.
    nonisolated static func consoleLoginTime() -> Date? {
        var latest: Date?
        setutxent()
        defer { endutxent() }
        while let p = getutxent() {
            var u = p.pointee
            guard u.ut_type == Int16(USER_PROCESS) else { continue }
            let line = withUnsafeBytes(of: &u.ut_line) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let user = withUnsafeBytes(of: &u.ut_user) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard line == "console", user == NSUserName() else { continue }
            let t = Date(timeIntervalSince1970: TimeInterval(u.ut_tv.tv_sec))
            if latest.map({ t > $0 }) ?? true { latest = t }
        }
        return latest
    }
}
