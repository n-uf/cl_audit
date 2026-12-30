// AgentDelegate: the agent at work (what it is, and how cl_audit starts it: Agent.swift). It reads every enabled profile's usage, holds the
// menu bar icons and the Dock icons' panels, answers the Dock icon apps, and follows cl_audit into the Trash and back.

import AddressPrivacy
import AppKit
import AppLifecycle
import ProfileCore
import ServiceManagement
import UserNotifications
import os

/// The agent role's app delegate: no window, no Dock icon. Reads every profile's usage on a 30 s tick and writes
/// the mark each time. On the main actor, as its timers, notices and answers all come on the main thread.
@preconcurrency @MainActor
final class AgentDelegate: NSObject, NSApplicationDelegate {
    let started = Date()
    let myBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    let defaults = UserDefaults.standard
    var timer: Timer?
    var readers: [String: UsageReader] = [:]
    var order: [String] = []
    var pausedUntil: Date?
    var rules: AgentRules?
    private var cleanupWork: DispatchWorkItem?
    private var cleanupTimer: Timer?
    /// Every few seconds: a profile waiting for a sign-in looks at its folder's record (Reader.watchSignIn).
    private var signInTimer: Timer?
    private var discoverTimer: Timer?
    private var signInWatch: SignInFiles?
    private var menuBar: MenuBarItems?                  // the profiles' menu bar icons (MenuBarItems.swift)
    private var toolIcons: ToolMenuBar?                 // the Codex and Antigravity profiles' among them (ToolMenuBar.swift)
    var dockPanels: DockIconPanels?                     // the Dock icons' panels, asked for by their apps (DockIconPanel.swift)
    private var capacityWidget: CapacityWidgetWriter?   // the Capacity widget's file (CapacityWidgetWriter.swift)
    private lazy var claudeUpdates = ClaudeUpdateWatch(defaults: defaults)   // reopens windows an update closed
    private var observers: [NSObjectProtocol] = []
    private var askedForAlerts = false
    private let myStamp = Installer.buildStamp(Bundle.main.bundleURL)
    /// Keeps macOS from napping the agent: its 30 s reads and its alive mark must keep time.
    private let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                                 reason: "cl_audit reads Claude usage for every profile")

    /// launchd (and a logout) ends the agent with SIGTERM, which skips applicationWillTerminate: it stops listening and the percent
    /// log is written out first, then the process leaves. (The agent has no other SIGTERM handling.)
    private var termSource: DispatchSourceSignal?

    /// Where it says that it runs and where it is asked, and how long the asker waits for its word; a check hands in its own.
    private let leaseURL: URL, socketPath: String?, patience: TimeInterval
    private var lease: AuditAgentLease?
    private var server: AuditIPCServer?
    /// What last kept it from holding the lease or listening, so that one trouble is logged once and not at every tick.
    private var listenTrouble: String?
    /// The mark as last written (beat).
    private var marked: AgentMark?

    init(leaseURL: URL = AuditIPCPath.defaultLease(), socketPath: String? = AuditIPCPath.defaultSocket(),
         patience: TimeInterval = AuditIPCClient.defaultTimeout) {
        self.leaseURL = leaseURL
        self.socketPath = socketPath
        self.patience = patience
        super.init()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [weak self] in self?.stopListening(); LimitHistory.flush(); exit(0) }
        term.resume()
        termSource = term
        NSApp.setActivationPolicy(.prohibited)
        agentLog.log("agent \(self.myBuild, privacy: .public) started, pid \(getpid()), \(Bundle.main.bundlePath, privacy: .public)")
        // a switch the agent sees settled (linkReached) opens the window it closed, behind what the person is doing
        SwitchLink.settled = { ClaudeWindow.afterSwitch($0, activate: false) }
        DispatchQueue.global(qos: .utility).async {
            Store.tightenStatus()              // records from before they were owner only
            PublicSummariesWriter.start()            // what the widget reads
        }
        pausedUntil = Self.crashBackoff(defaults)
        beat()
        if let until = pausedUntil {
            agentLog.error("agent: started \(Self.recentStarts(self.defaults)) times in 10 min, waiting until \(until, privacy: .public)")
            DispatchQueue.main.asyncAfter(deadline: .now() + until.timeIntervalSinceNow) { [weak self] in self?.begin() }
            timer = Timer.scheduledTimer(withTimeInterval: Agent.beatSeconds, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        } else {
            begin()
        }
    }

    private func begin() {
        pausedUntil = nil
        listen()                             // (never while paused: the lease says that it answers. What is asked now is answered after this)
        let dn = DistributedNotificationCenter.default()
        observers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.reload() } })
        observers.append(dn.addObserver(forName: Installer.refreshAllNote, object: nil, queue: .main) { [weak self] note in
            let id = note.object as? String
            MainActor.assumeIsolated { self?.refresh(id) }
        })
        // the other AI tools' profiles (ToolService): made once, from files alone, then read as each is due (tick); what another
        // program wrote of them is taken in at once, and their menu bar icons show what any program wrote, this one too
        observers.append(dn.addObserver(forName: ToolService.changed, object: nil, queue: .main) { [weak self] note in
            let own = note.object as? String == "\(Darwin.getpid())"
            MainActor.assumeIsolated { self?.toolsChanged(own: own) }
        })
        Task {
            await ToolService.shared.migrateOnce()
            await ToolService.shared.collectDue()
        }
        // another program of this user (or this one) wrote a reading: its newer numbers are shown (SharedReadings). A notice that is lost
        // is made up for by the next tick
        observers.append(dn.addObserver(forName: SharedReadings.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.away else { return }
                self.readers.values.forEach { $0.lookAtPeers() }
            }
        })
        // each profile's own menu bar icon, as its settings say (MenuBarItems.swift); the single item older versions had
        // carries over once
        MenuBarLegacy.carryOver()
        menuBar = MenuBarItems(profiles: { [weak self] in self?.menuBarProfiles() ?? [] }, refresh: { [weak self] id in self?.refresh(id) })
        let tools = ToolMenuBar(store: ToolService.shared.store, refresh: { [weak self] id in self?.refresh(id) })
        toolIcons = tools
        menuBar?.extras = tools.extras
        dockPanels = DockIconPanels(away: { [weak self] in self?.away ?? true })
        // what cl_audit's own quick chat left behind: once, the empty folders go to the Trash (OldQuickChats)
        let entries = Store.load()
        DispatchQueue.global(qos: .utility).async { OldQuickChats.tidyOnce(entries, defaults: .standard) }
        // Quick chat from the menu of a Dock icon whose app isn't running (its plug-in asks, object: the profile id); its app asks by
        // a command (answer)
        observers.append(DistributedNotificationCenter.default().addObserver(forName: ClQuick.openNote, object: nil, queue: .main) { [weak self] note in
            let id = note.object as? String
            MainActor.assumeIsolated {
                guard let self, !self.away, let id else { return }
                self.quickChat(id)
            }
        })
        // The Capacity widget's file (usage-n-uf/public-summaries/capacity.json): worked out again when a reading is saved or the profiles change (throttled), when
        // the capacity or billing choices change (looked at every beat) and, at once, when Show emails changes: the file never holds an address
        // the setting hides. The first look comes after the readers' first reads.
        // The menu bar's Capacity item takes the model the writer works out (one gathering, one model: CapacityGathering), and draws it
        // as it stands at its own moment: no second reading and no second sum. It stands after the profiles' icons (MenuBarItems).
        let gathering = CapacityGathering()
        let widget = CapacityWidgetWriter(blur: { MainActor.assumeIsolated { AddressPrivacy.shared.blur } }, share: gathering)
        capacityWidget = widget
        menuBar?.capacity = CapacityBarItem(gathering: gathering)
        // (a new model redraws the Capacity item and an open profile menu's line only: not every profile's icon, which reads files)
        gathering.onMade = { [weak self] in self?.menuBar?.capacityChanged() }
        // The Capacity choices were saved in the app (Menu bar item: Always, Only when little is left, Off; the level): the item follows at
        // once, from the app's own preferences; a change of the compared plan or of a price is the writer's, which looks again as well.
        observers.append(dn.addObserver(forName: CapacityBarItem.changeNote, object: nil, queue: .main) { [weak self, weak widget] _ in
            MainActor.assumeIsolated { self?.menuBar?.update() }
            widget?.changed()
        })
        observers.append(dn.addObserver(forName: Store.statusChanged, object: nil, queue: .main) { [weak widget] _ in widget?.changed() })
        observers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak widget] _ in widget?.changed() })
        observers.append(dn.addObserver(forName: Notification.Name(AddressSettings.changeNote), object: nil, queue: .main) { [weak widget] _ in
            // (after the setting's own observer has taken the change: the file is made from what the agent shows now)
            DispatchQueue.main.async { widget?.privacyChanged() }
        })
        // (the file holds the model for the minutes ahead: after a sleep it is old)
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak widget] _ in
            widget?.wake()
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak widget] in widget?.start() }
        // the Mac's accent colour changed: the icons in Accent are drawn again
        observers.append(NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil,
                                                                queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.menuBar?.update() } })
        reload()
        // Opening and closing and Usage in the Dock (Rules.swift)
        let r = AgentRules(defaults: defaults)
        r.onChange = { [weak self] in
            self?.beat()
            DistributedNotificationCenter.default().postNotificationName(Agent.actionsChangedNote, object: nil, userInfo: nil, deliverImmediately: true)
        }
        rules = r
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Agent.beatSeconds, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        signInTimer?.invalidate()
        signInTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.away else { return }
                // save: the account answer (AccountResolver) kept current, and the sessions waiting on you (Waiting.swift)
                self.readers.values.forEach { $0.watchSignIn(); $0.watchWaiting(); $0.save() }
                self.noteAccounts()
            }
        }
        // the accounts found on this Mac: at the start and every minute
        discoverTimer?.invalidate()
        discoverAccounts()
        discoverTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.discoverAccounts() } }
        // whether the Claude Code processes' environments are read: counts logged now and when they change over the next
        // few minutes, then no more reads (Processes)
        Processes.watchEnvironment()
        // the folders' .claude.json, the windows' config.json and the Claude app's logs watched: a sign-in changed in
        // Terminal or the Claude app is followed within a second, not at the next look (SignInFiles)
        signInWatch = SignInFiles(onChange: { [weak self] in
            guard let self else { return }
            self.readers.values.forEach { $0.watchSignIn(); $0.save() }
            self.noteAccounts()
        })
        signInWatch?.watch(Store.active())
        // once the readers run: what older versions left behind (per-profile login items), then the clean-up
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            LegacyCleanup.run(Store.load(), defaults: self.defaults)
            Cleanup.runSoon("start")
        }
        // the clean-up again after every saved change (a moment later, once) and every 6 hours
        observers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cleanupWork?.cancel()
                let w = DispatchWorkItem { Cleanup.runSoon("after a change") }
                self?.cleanupWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
            }
        })
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Cleanup.runSoon("every 6 hours") }
    }

    /// tools.json or a tool's reading was written (`own`: by this program, a round of readings): the icons are drawn again and the
    /// mark says which are up (Settings' switch waits for it); another program's write is read in too.
    func toolsChanged(own: Bool) {
        guard !away else { return }
        menuBar?.update()
        beat()
        guard !own else { return }
        Task {
            await ToolService.shared.reload()
            await ToolService.shared.collectDue()
        }
    }

    // MARK: listening (the lease and the socket)

    /// Holds the lease and answers on the socket; called again at every tick, for what was taken away meanwhile (macOS clears old files out
    /// of the temporary folder) or was another agent's still. Neither is needed for anything it reads: what fails is logged, once.
    func listen() {
        var trouble: [String] = []
        if let held = lease, !AuditAgentLease.isHeld(at: leaseURL) { held.release(); lease = nil }     // (its file is gone)
        if lease == nil {
            do { lease = try AuditAgentLease.acquire(at: leaseURL) } catch { trouble.append("lease: \(error)") }
        }
        let patience = self.patience
        let answering = server ?? AuditIPCServer(socketPath: socketPath) { [weak self] command in
            let wait = AuditIPCDeadline(after: patience)
            return await MainActor.run { [weak self] in
                // (whoever asked has gone on without an answer by now: done too, it would be done twice)
                guard !wait.expired else { return AuditIPCReply(ok: false, reason: "too late") }
                return self?.answer(command) ?? AuditIPCReply(ok: false, reason: "leaving")
            }
        }
        server = answering
        do { try answering.start() } catch { trouble.append("socket: \(error)") }
        let said = trouble.isEmpty ? nil : trouble.joined(separator: ", ")
        if let said, said != listenTrouble { agentLog.error("agent: \(said, privacy: .public)") }
        listenTrouble = said
    }

    /// Before it leaves: the socket goes and the lease is given back.
    func stopListening() {
        server?.stop(); server = nil
        lease?.release(); lease = nil
    }

    /// What does a command's work; a check hands in its own. Each says whether it will be done, and does it after that.
    struct Doing {
        /// Nothing is shown, opened or read now (cl_audit is in the Trash).
        var away: () -> Bool
        var panel: (IconAsk, String) -> Bool
        var quickChat: (String) -> Bool
        var refresh: (String) -> Bool
        /// A row of the Dock menu that the rules do (Rules.swift).
        var menu: (DockTileMenu.Act, String) -> Bool
    }

    /// Whether a command is done, and by what.
    static func reply(to command: AuditIPCCommand, _ doing: Doing) -> AuditIPCReply {
        func refused(_ why: String) -> AuditIPCReply { AuditIPCReply(ok: false, reason: why) }
        func done(_ ok: Bool) -> AuditIPCReply { ok ? AuditIPCReply(ok: true) : refused("unknown profile") }
        if command == .ping { return AuditIPCReply(ok: true) }
        guard !doing.away() else { return refused("away") }
        switch command {
        case .ping: return AuditIPCReply(ok: true)
        case .dockIcon(let id): return done(doing.panel(.click, id))
        case .dockTileMenu(let id, let action):
            if let ask = IconAsk.action(action) { return done(doing.panel(ask, id)) }
            switch DockTileMenu.Act(rawValue: action) {
            case .quickChat: return done(doing.quickChat(id))
            case .refresh: return done(doing.refresh(id))
            case let act? where [.openWindow, .quitWindow, .dashboard, .settings].contains(act): return done(doing.menu(act, id))
            // (Quit and keep is the icon's app's own; a Dock menu has no account rows)
            default: return refused("unknown action")
            }
        // cl_audit's own windows: whoever wants one opens it there (ManagerOpen), agent or none
        case .openDashboard, .openSettings, .openSwitch: return refused("unsupported in agent")
        }
    }

    /// A command from a Dock icon app (IconHost), on the main thread.
    func answer(_ command: AuditIPCCommand) -> AuditIPCReply {
        Self.reply(to: command, Doing(
            away: { self.away },
            panel: { self.dockPanels?.handle($0, $1) ?? false },
            quickChat: { self.quickChat($0) },
            refresh: { id in
                guard self.readers[id] != nil else { return false }
                DispatchQueue.main.async { self.refresh(id) }
                return true
            },
            menu: { act, id in
                guard self.rules != nil, DockIconPanels.withIcon(id) != nil else { return false }
                // (the rules hear the Dock tile's menu by this notice, and its app's the same way)
                DistributedNotificationCenter.default().postNotificationName(DockTile.menuNote, object: DockTileMenu.object(act, id), userInfo: nil,
                                                                             deliverImmediately: true)
                return true
            }))
    }

    /// cl_quick on a profile's folder (ClQuick): only for a profile the agent reads (an ask for any other opens nothing).
    @discardableResult
    private func quickChat(_ id: String) -> Bool {
        guard let e = readers[id]?.entry else { return false }
        DispatchQueue.main.async { ClQuick.open(configDir: e.configDir) }
        return true
    }

    /// The profiles the menu bar draws: the ones with a reader. Each as the record says it (the reader decided it as it saved), through
    /// the one value (ProfileShow): the reader's own copy can hold numbers no screen may show (past a reset, an expired sign-in's old ones).
    func menuBarProfiles() -> [MenuBarItems.Profile] {
        order.compactMap { readers[$0].map { MenuBarItems.Profile(show: ProfileShow.load($0.entry)) } }
    }

    /// The disabled profiles: known, with everything kept for them, and not read.
    private var resting: Set<String> = []

    /// The profiles file changed: a reader for each enabled profile, in the file's order; a disabled profile's reader stops, with
    /// its saved status and marks kept; a removed profile's reader, saved status and alert marks go. Everything the agent reads,
    /// refreshes, draws or alerts about goes by its readers and their order, so a disabled profile is in none of it.
    func reload() {
        guard let list = Store.loadChecked() else { return }
        PublicSummariesWriter.sync()               // (whoever saved the file did it too: this makes up for one that couldn't)
        let active = ActiveProfiles.enabled(list)
        signInWatch?.watch(active)
        let plan = ActiveProfiles.readers(list, reading: Set(readers.keys), resting: resting)
        for id in plan.stop {
            readers[id]?.rest()
            readers[id] = nil
            agentLog.log("agent: \(id, privacy: .public) disabled")
        }
        // (a profile whose entry can't be read, a newer cl_audit's say, isn't a removed one: it rests, with all that is kept for it)
        var unread: Set<String> = []
        for id in plan.forget {
            guard Store.isGone(id) else {
                unread.insert(id)
                if let r = readers[id] { r.rest(); agentLog.error("agent: \(id, privacy: .public) can't be read from the profiles file, resting") }
                readers[id] = nil
                continue
            }
            readers[id]?.stop()
            readers[id] = nil
            UsageReader.forget(id, in: defaults)
            Store.removeStatus(id)
            agentLog.log("agent: \(id, privacy: .public) removed")
        }
        resting = plan.resting.union(unread)
        var fresh = 0
        for e in active {
            if let r = readers[e.id] { r.update(e) }
            else {
                // new readers start a couple of seconds apart, each read on time (not at the next tick)
                let r = UsageReader(e, defaults: defaults, startIn: Double(fresh) * 2)
                readers[e.id] = r
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(fresh) * 2 + 0.1) { [weak r] in r?.tick() }
                fresh += 1
            }
        }
        order = plan.read
        askForAlerts(active)
        rules?.update(list)                  // (all of them: a disabled profile's Dock icon is the rules' to take away)
        menuBar?.update()
        beat()
    }

    /// Each profile works on the account its folder is signed in to (FolderRules.noteAccounts): also while the cl_audit
    /// window is closed, so a sign-in made in Terminal, or by another app on the same folder, shows at once. Written only
    /// when something changed, under the profiles file's lock (Store.edit reads it fresh); every cl_audit takes it in.
    func noteAccounts() {
        guard let list = Store.loadChecked() else { return }
        // a switch whose profile reached its account is linked, whoever saw the sign-in (SwitchLink.linkReached)
        SwitchLink.linkReached(ActiveProfiles.enabled(list), signedIn: { Account.signedInSeat(configDir: $0) })
        guard FolderRules.noteAccounts(list) != list else { return }
        do { _ = try Store.edit { FolderRules.noteAccounts($0) } }
        catch { agentLog.error("agent: the account a folder is signed in to couldn't be noted: \(PlainWords.why(error), privacy: .public)") }
    }

    /// The accounts found on this Mac for each profile (AccountList, claude-transplant's logins()/accounts()) go on its
    /// standby list when no profile has them: read off the main thread, written under the profiles file's lock.
    private var discovering = false
    func discoverAccounts() {
        guard !discovering, !away, let list = Store.loadChecked(), case let active = ActiveProfiles.enabled(list), !active.isEmpty else { return }
        discovering = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // (looked for in the enabled profiles' folders; set beside every profile's accounts, so a disabled one's are nobody else's news)
            let found = AccountList.find(active)
            if AccountList.adding(found, to: list) != list {
                do { _ = try Store.edit { AccountList.adding(found, to: $0) } }
                catch { agentLog.error("agent: the accounts found couldn't be noted: \(PlainWords.why(error), privacy: .public)") }
            }
            DispatchQueue.main.async { self?.discovering = false }
        }
    }

    // MARK: cl_audit.app in the Trash (the agent runs inside it)

    /// The wait before anything is asked (cl_kit's; TrashWatch.swift says what "in its place" is).
    /// (It asks and answers on the main queue.)
    private lazy var trash = TrashWatcher(gone: { [weak self] in MainActor.assumeIsolated { self?.gone ?? false } })
    /// The question stands.
    private var askingAboutTrash = false
    /// From the first look that finds it in the Trash until it is back, the question's time included: nothing is read, asked or written.
    private var away: Bool { trash.isActive || askingAboutTrash }

    /// This program is in a Trash (or its file is gone, once it was seen there) and no cl_audit stands in Applications.
    private var gone: Bool { (AppTrash.currentExecutablePath().map(AppTrash.inTrash) ?? away) && !TrashWatch.installed() }

    /// Away from here on. The lease is given back, so that no Dock icon's menu offers what would not be done (DockTile.agentRuns); the socket
    /// goes on answering, "away". (Not private: Checks/docktile asks it.)
    func waitForTrash() {
        agentLog.log("agent: cl_audit is in the Trash; waiting to see whether it comes back")
        defer { lease?.release(); lease = nil }
        trash.begin { [weak self] answer in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard answer == .ask else { self.backFromTrash(); return }
                self.askingAboutTrash = true
            }
            // (from the run loop, not from this block of the main queue: while a block of it runs no other does, and the clean-up waits for
            // some, AppTrash.waited)
            if answer == .ask { RunLoop.main.perform { [weak self] in MainActor.assumeIsolated { self?.askAboutTrash() } } }
        }
    }

    private func backFromTrash() {
        agentLog.log("agent: cl_audit is back in its place; reading again")
        tick()                               // (takes the lease again first, listen, unless cl_audit is gone once more)
    }

    private func askAboutTrash() {
        // (still here after it: cl_audit came back while the question stood)
        defer { askingAboutTrash = false; backFromTrash() }
        let app = AppTrash.currentExecutablePath().flatMap { $0.components(separatedBy: "/Contents/").first }.map { URL(fileURLWithPath: $0) }
        AgentTrash.offerTrashCleanup(app: app, gone: { [weak self] in self?.gone ?? false }, before: { [weak self] in self?.stopEverything() })
        NSApp.setActivationPolicy(.prohibited)
    }

    /// No timer, no reader and no watch from now on: what they would write lies in the folder that goes to the Trash next.
    private func stopEverything() {
        stopListening()
        [timer, signInTimer, discoverTimer, cleanupTimer].forEach { $0?.invalidate() }
        cleanupWork?.cancel()
        observers.forEach { DistributedNotificationCenter.default().removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers = []
        readers.values.forEach { $0.stop() }
        signInWatch = nil; capacityWidget = nil; rules = nil; dockPanels = nil
        LimitHistory.flush()
    }

    func tick() {
        guard !away else { return }
        // (a new copy beside the one in the Trash is no reason to wait: `gone` says no then)
        if let p = AppTrash.currentExecutablePath(), AppTrash.inTrash(p), gone { waitForTrash(); return }
        if server != nil { listen() }        // (only once it has begun, and not after stopEverything)
        for id in order { readers[id]?.tick() }
        // (who is due is the collector's to say; nothing is read while a round is still under way)
        Task { await ToolService.shared.collectDue() }
        // Claude's service status: the Mac's one poll (at most every 5 minutes), only while there is a profile to read for
        if ClaudeStatusSetting.on {
            if !order.isEmpty {
                // (and once, right after a usage read fails: the first question is whether it is Claude)
                ClaudeStatusPoller.shared.reads(failing: Set(order.filter { readers[$0]?.failingOnService == true }))
                ClaudeStatusPoller.shared.tick()
            }
        } else {
            ClaudeStatusPoller.shared.forget()          // Settings ▸ General ▸ Privacy ▸ Claude's status: off
        }
        claudeUpdates.tick(order.compactMap { readers[$0]?.entry })
        rules?.tick()
        menuBar?.update()
        capacityWidget?.beat()
        beat()
        // ten minutes without crashing: earlier starts no longer count towards a pause
        if Date().timeIntervalSince(started) > 600 { defaults.removeObject(forKey: "agentStarts") }
    }

    /// Refresh now: one profile (object: its id) or all of them.
    func refresh(_ id: String?) {
        guard !away else { return }
        if let id {
            readers[id]?.refreshNow()
        } else {
            order.forEach { readers[$0]?.refreshNow() }
        }
        Task { await ToolService.shared.refresh(id: id) }       // (a Claude profile's id is none of its own)
        beat()
    }

    /// Alerts are sent as cl_audit itself (Reader.post), and the cl_audit window asks for permission (it stays open
    /// while you answer; a question from this helper could be dismissed by an update restarting it).
    private func askForAlerts(_ list: [AccountEntry]) {}

    /// Writes the mark: every 30 s, as its readers are told (docs/contract/usage-file.md), and at once when what it says changed. Asked
    /// again in between with nothing new to say, it writes nothing.
    func beat() {
        let info = Bundle.main.infoDictionary
        let polls = order.compactMap { readers[$0]?.entry.pollMinutes }.map { max($0, 1) }
        let mark = AgentMark(pid: getpid(), started: started, beat: Date(),
                             version: info?["CFBundleShortVersionString"] as? String ?? "?", build: myBuild,
                             path: Bundle.main.bundlePath,
                             profiles: pausedUntil == nil ? order.count : 0,
                             failing: order.filter { readers[$0]?.failing == true },
                             pollRange: polls.isEmpty ? nil : [polls.min()!, polls.max()!],
                             pausedUntil: pausedUntil,
                             actions: rules?.actions,
                             stamp: myStamp,
                             menuBar: menuBar?.shown)
        if var last = marked, case let age = mark.beat.timeIntervalSince(last.beat), age >= 0, age < Agent.beatSeconds / 2 {
            last.beat = mark.beat
            if last == mark { return }
        }
        marked = mark
        Agent.writeMark(mark)
    }

    // MARK: crashing again and again

    static func recentStarts(_ d: UserDefaults) -> Int { (d.array(forKey: "agentStarts") as? [Date])?.count ?? 0 }

    /// launchd starts the agent again a moment after it crashes. Started four times or more within ten minutes, it
    /// waits before reading again (1 min, doubling up to 30 min) and stays up meanwhile, so it doesn't crash in a
    /// loop. Restarts cl_audit asks for (an update) don't count.
    static func crashBackoff(_ d: UserDefaults) -> Date? {
        let now = Date()
        if let planned = d.object(forKey: "plannedRestart") as? Date, now.timeIntervalSince(planned) < 30 {
            d.removeObject(forKey: "plannedRestart")
            return nil
        }
        var starts = (d.array(forKey: "agentStarts") as? [Date] ?? []).filter { now.timeIntervalSince($0) < 600 }
        starts.append(now)
        d.set(starts, forKey: "agentStarts")
        guard starts.count >= 4 else { return nil }
        return now.addingTimeInterval(min(60 * pow(2, Double(starts.count - 4)), 1800))
    }

    func applicationWillTerminate(_ note: Notification) {
        stopListening()
        LimitHistory.flush()                     // the percent log's last write goes to disk before the process does
        agentLog.log("agent \(self.myBuild, privacy: .public) quitting, pid \(getpid())")
    }
}
