// Launcher: what the "cl_audit" app itself shows.
//   Click on its Dock icon  → the launcher palette: every account with its real icon and mini bars.
//   Press and hold          → the main screen: a card per account plus a summary.
//   Click an account's icon → opens Claude for that account (desktop window).
// Both read the status the icon apps save, so they need no login of their own.

import AddressPrivacy
import AppKit
import ClaudeAuth
import Combine
import audit_ui
import ProfileCore
import audit_ui
import CLUI
import SwiftUI

// MARK: - Opening Claude for an account

enum Launcher {
    static let claudeBundleID = Handover.claudeID

    /// The data folder a running Claude desktop app was started with (nil = the standard window), as one
    /// comparable key. Exact, so "Claude-work" never matches "Claude-work-2". Its arguments come from the kernel
    /// (Processes): no helper process, so it's safe to call while SwiftUI draws.
    static func dataDirKey(of pid: pid_t) -> String {
        let dir = Processes.arguments(of: pid).first { $0.hasPrefix("--user-data-dir=") }.map { String($0.dropFirst("--user-data-dir=".count)) }
        return FolderKey.canonical(dir ?? FolderKey.standardDataDir)
    }

    /// The key of the window an account opens (its own data folder, or the standard one).
    static func dataDirKey(of account: Account) -> String {
        FolderKey.canonical(account.claudeUserDataDir ?? FolderKey.standardDataDir)
    }

    /// Whether a running Claude desktop app is this account's window (its own data folder, or the standard one).
    static func isWindow(of account: Account, _ app: NSRunningApplication) -> Bool {
        dataDirKey(of: app.processIdentifier) == dataDirKey(of: account)
    }

    /// Brings the account's Claude window to the front, or starts it. activate: false starts it behind the window in
    /// front (the agent reopening windows after a Claude update). `front`: the app in front, when it isn't this one (the Dock icon
    /// clicked): whatever opens comes in its place (Handover).
    static func openClaude(_ account: Account, activate: Bool = true, inPlaceOf front: NSRunningApplication? = nil) {
        guard account.hasWindow else { return }        // a profile without a Claude window never opens one
        // a restore (or an import's re-point, the default-profile move) is writing its files: the window stays closed
        // meanwhile; asked for by a click, cl_audit shows that run's page
        if let m = SwitchMarker.blocking(account) {
            if activate { Installer.openSwitch(AccountEntry.switchKey(m.profile, m.standby), inPlaceOf: front) }
            return
        }
        // a switch moved its sessions and closed the window, and isn't settled yet (Undo, the sign-in, Leave it as it is): the
        // Claude app must not run on sessions that aren't linked; asked for by a click, cl_audit shows that switch's page
        if let r = SwitchEngine.keepsClosed(account) {
            if activate { Installer.openSwitch(AccountEntry.switchKey(r.profile, r.standby), inPlaceOf: front) }
            return
        }
        let running = Processes.claudeApps()
        if let app = running.first(where: { isWindow(of: account, $0) }) {
            app.unhide()
            Handover.bring(app, inPlaceOf: front, options: [.activateAllWindows])
            return
        }
        // its Claude Code folder gone: not started with it (the app's own claude would make it again); asked for by a click,
        // the alert says why, in the sign-in keys' words
        guard FolderGuard.mayLaunch("window", account.configDir) else {
            if activate, let why = ClaudeCLI.goneLine(account.configDir, nothing: "the Claude window wasn't opened") { ClaudeCLI.tellGone(why) }
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = activate
        cfg.createsNewApplicationInstance = !running.isEmpty || account.claudeUserDataDir != nil
        if let dir = account.claudeUserDataDir { cfg.arguments = ["--user-data-dir=\(dir)"] }
        if !account.isDefaultDir {
            var env = ProcessInfo.processInfo.environment
            env["CLAUDE_CONFIG_DIR"] = account.configDir
            cfg.environment = env
        }
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
    }

    /// Whether the account's Claude desktop window is running (matched by its data folder).
    struct Activity {
        var desktopOpen = false
    }

    static func activity(for accounts: [Account]) -> [String: Activity] {
        let running = Processes.claudeApps()
        let keys = Set(running.map { dataDirKey(of: $0.processIdentifier) })
        var result: [String: Activity] = [:]
        for a in accounts { result[a.configDir] = Activity(desktopOpen: keys.contains(dataDirKey(of: a))) }
        return result
    }

    /// Opens Terminal running Claude Code with the account's settings folder.
    static func openTerminal(_ account: Account) {
        openTerminal(account, what: "terminal", script: terminalScript(account)) { claude, file in
            SignInScript.write(Data((terminalLines(account, claude: claude).joined(separator: "\n") + "\n").utf8), to: file)
        }
    }

    /// The one way cl_audit opens Terminal on a profile's folder for Claude Code itself (the Terminal key, Use a week reset…:
    /// WeekReset): the folder gone, the alert says why (as the sign-in keys do); `claude` looked for off the main thread (a
    /// login shell can take seconds); the folder guard asked as `what`; then `write` makes the script at `file` (made new,
    /// owner only, never through a link; false: nothing opens) and Terminal opens it. `launched` runs (off the main thread)
    /// only once Terminal was opened.
    static func openTerminal(_ account: Account, what: String, script file: URL, write: @escaping (_ claude: String, _ file: URL) -> Bool,
                             launched: (() -> Void)? = nil) {
        if let why = ClaudeCLI.goneLine(account.configDir, nothing: "nothing was started") { ClaudeCLI.tellGone(why); return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let claude = ClaudeCLI.find() else { ClaudeInstall.showAlert(); return }
            guard FolderGuard.mayLaunch(what, account.configDir), write(claude, file) else { return }
            if ClaudeCLI.openTerminal(file) { launched?() }
        }
    }

    /// The Terminal key's script, line by line: plain `claude` in the shell's place, on the folder.
    static func terminalLines(_ account: Account, claude: String) -> [String] {
        let q = SignInScript.q
        // the script runs when Terminal opens it (a stale one may stay in TMPDIR): it checks the folder again itself
        let recheck = "[ -d \"$CLAUDE_CONFIG_DIR\" ] && [ ! -L \"$CLAUDE_CONFIG_DIR\" ] || { echo \(q("\(tilde(account.configDir)) isn't there any more; nothing started.")); exit 1; }"
        return ["#!/bin/zsh -l", "cd ~"]
            + (account.isDefaultDir ? ["unset CLAUDE_CONFIG_DIR"] : ["export CLAUDE_CONFIG_DIR=\(q(account.configDir))", recheck])
            + ["exec \(q(claude))"]
    }

    /// The Terminal key's script file for a folder: TMPDIR and the folder's short hash.
    static func terminalScript(_ account: Account) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-claude-\(Account.sha8(account.configDir)).command")
    }
}

// MARK: - Accounts as the launcher shows them

/// Where a profile's Dock icon is: none (Usage in the Dock off), in the Dock, running but not pinned, not running,
/// or its app missing.
enum UsageIconState {
    case off, inDock, notPinned, notRunning, missing

    static func of(_ e: AccountEntry) -> UsageIconState {
        guard e.runs.dockIcon else { return .off }
        let app = Installer.appURL(e)
        guard FileManager.default.fileExists(atPath: app.path) else { return .missing }
        guard Installer.isRunning(e) else { return .notRunning }
        return DockManager.isPinned(app) ? .inDock : .notPinned
    }
}

/// A profile as the dashboard draws it (its card, the palette's row): ProfileCore's one value for it (ProfileShow, as the
/// menu bar and the Dock icon draw it) and what the window knows of it now. The card decides nothing itself: the numbers or
/// why there are none, how old they are (its icon greys with the Dock icon), what is full, the lamp, the key, the line and
/// the split are the value's.
struct AccountRow: Identifiable {
    let entry: AccountEntry
    /// The one value (ProfileShow.load).
    let show: ProfileShow
    var activity = Launcher.Activity()
    var usageIcon: UsageIconState = .inDock
    /// A change cl_audit started and is still waiting for (the switch shows it at once, its lamp pulsing).
    var busy: CardChange?
    /// The window opening or quitting because its Dock icon started or quit (the agent, Opening and closing).
    var windowFollowing: CardChange?
    var notice: CardNotice?
    /// Seconds until the agent quits the Dock icon with its window (Opening and closing), or nil.
    var followQuitIn: TimeInterval?
    /// The agent is starting the Dock icon with its window.
    var followStarting = false
    /// The record as the headline surfaces read it (Store.status(for:)): its plan, credits, addresses and state, for words.
    var status: StatusRecord? { show.record }
    var display: ProfileDisplay { show.display }
    /// The profile's account as its record says it (AccountResolver): the card's line under the name.
    var view: AccountView { show.view }
    var id: String { entry.id }
    var account: Account { Account(entry) }

    /// The numbers as they may show (the value's), or nil.
    var usage: Usage? { show.usage }
    var needsLogin: Bool { show.needsLogin }
    var fiveHour: Double? { usage?.fiveHour }
    var weekly: Double? { usage?.weekly }
    /// How close the account is to any limit (the higher of the two).
    var worst: Double? { (fiveHour == nil && weekly == nil) ? nil : max(fiveHour ?? 0, weekly ?? 0) }
    /// The green lamp by the account in use (the value's: off while the sign-in needs the person, can't be read, or is on
    /// another account than the folder's or another profile's).
    var lit: Bool { display.lamp }
    /// The one line under the account, or nil.
    var line: String? { show.lineWords(short: false) }

    /// The profile's tile, as its Dock icon draws it from the same value: grey when the numbers are old (three missed reads)
    /// or there are none, the warning for a sign-in on another account, the countdown for the full limit.
    var tile: TileModel {
        let d = display, now = ViewClock.now()
        return TileModel(label: entry.label.isEmpty ? "?" : entry.label, fiveHour: fiveHour, weekly: weekly,
                         stale: d.grey, style: entry.style, warn: d.otherAccount, tint: entry.color, frame: entry.frame,
                         fiveHourElapsed: windowElapsed(usage?.fiveHourResets, 5 * 3600),
                         weeklyElapsed: windowElapsed(usage?.weeklyResets, 7 * 86400), timeGone: entry.timeGone,
                         windowOpen: activity.desktopOpen && entry.windowDot,
                         countdown: AtLimit.tileCountdown(d.full(now: now), now: now), ended: show.planEnded)
    }
    var icon: NSImage { Painter.image(tile, pixels: 128) }

    /// The full limit that holds this profile back now (the value's, until its reset passes), or nil.
    var full: FullLimit? { display.full(now: ViewClock.now()) }

    var limits: [Limit] {
        // old numbers (the stale tier): every row hatched and dimmed, as the Dock panel and the menu draw them
        let allOld = display.tier == .stale, some = show.oldLimits()
        return Limit.card(fiveHour: usage?.fiveHour, fiveHourResets: usage?.fiveHourResets, weekly: usage?.weekly,
                          weeklyResets: usage?.weeklyResets, scoped: usage?.scoped ?? [], noFiveHour: status?.noFiveHour == true,
                          fable: entry.showFable).map { l0 in
            var l = l0
            l.stale = allOld || some.contains(l.id); l.pace = l.stale ? nil : paceMarks?.pace(for: l.id)
            return l
        }
    }

    /// The numbers are another program's, for the account the folder is signed in to (StatusRecord.numbersShared): they need no
    /// sign-in of cl_audit's own.
    var sharedNumbers: Bool { usage != nil && status?.numbersShared == true }

    /// The paces the agent worked out (LimitMarks), while they are as fresh as the numbers' own grey threshold allows.
    private var paceMarks: LimitMarks? {
        guard let m = status?.limitMarks, Date().timeIntervalSince(m.at) <= Self.marksFresh else { return nil }
        return m
    }
    /// A pace or jump older than this is not drawn (the numbers it came from are old too).
    static let marksFresh: TimeInterval = 45 * 60

    /// The week's newest jump as the card's line says it (LimitJumpWords), while it is fresh.
    func jumpLine(now: Date = Date()) -> LimitJumpInfo? {
        guard !(display.tier == .stale), let m = paceMarks, let j = m.jump, now.timeIntervalSince(j.to) <= LimitHistory.jumpFresh else { return nil }
        return LimitJumpWords.info(j, now: now)
    }

    var subtitle: String {
        let d = display
        if d.otherAccount { return "sign-in is a different account" }
        switch d.sign {
        case .expired: return "sign-in expired"
        case .signedOut: return "no Claude Code sign-in"
        case .unreadable: return status?.state == "denied" ? "signed in, can't read it yet" : "signed in, can't read this kind"
        case .ok: break
        }
        if show.planEnded { return NoPlanWords.launcherLine(show.planEndedSince) }
        // the account in use as the profile's record says it (AccountResolver): the palette rows show this
        return view.label ?? status?.expectedEmail ?? entry.configDir
    }
}

extension Limit {
    /// The limits as the dashboard draws them (the card, Settings ▸ Accounts' boxes, the Switch page): the 5-hour (unless the
    /// plan has none), the week, and a model's own weeks when the profile shows them, each as given: what may show is
    /// already decided (the one value, or the record Store.status(for:) gives).
    static func card(fiveHour: Double?, fiveHourResets: Date?, weekly: Double?, weeklyResets: Date?, scoped: [ScopedLimit],
                     noFiveHour: Bool, fable: Bool) -> [Limit] {
        (noFiveHour ? [] : [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: fiveHour, resets: fiveHourResets, window: 5 * 3600)])
            + [Limit(id: "wk", title: "Week", name: "Week", p: weekly, resets: weeklyResets, window: 7 * 86400)]
            + (fable ? scoped : []).map(\.limit)
    }

    /// A record's limits, as Store.status(for:) gives it (Settings ▸ Accounts' boxes and the Switch page, Claude Code's own
    /// row included).
    /// Numbers read longer ago than the grey threshold of the profile's read interval (StatusAges.greyAfter, as `creditsOld`) are old:
    /// their bars hatched and no time-gone mark.
    static func card(_ s: StatusRecord?, entry e: AccountEntry, now: Date = Date()) -> [Limit] {
        let old = s?.updatedAt.map { now.timeIntervalSince($0) > StatusAges.greyAfter(pollMinutes: e.pollMinutes) } ?? false
        let some = s?.oldLimits(pollMinutes: e.pollMinutes, now: now) ?? []
        return card(fiveHour: s?.fiveHour, fiveHourResets: s?.fiveHourResets, weekly: s?.weekly, weeklyResets: s?.weeklyResets,
                    scoped: s?.scoped ?? [], noFiveHour: s?.noFiveHour == true, fable: e.showFable)
            .map { var l = $0; l.stale = old || some.contains(l.id); return l }
    }

    /// The time-gone mark of the limit `id` ("5h", "wk") among `limits` (a row's, worked out once): the share of its window gone, or
    /// nil when its bar carries none.
    static func markElapsed(_ id: String, in limits: [Limit]) -> Double? { limits.first { $0.id == id }?.markElapsed }
}

/// What a card switch is waiting for after a click: the Claude window opening or quitting, the Dock icon app
/// starting or stopping.
enum CardChange: Equatable {
    case opening, quitting, starting, stopping
    var text: String {
        switch self {
        case .opening: return "opening…"
        case .quitting, .stopping: return "quitting…"
        case .starting: return "starting…"
        }
    }
    /// Where the switch points while it waits.
    var target: Bool { self == .opening || self == .starting }
    var isWindow: Bool { self == .opening || self == .quitting }
    /// How long to wait before giving up and showing the real state.
    var limit: TimeInterval {
        switch self {
        case .opening: return 30
        case .quitting: return 5
        case .starting, .stopping: return 12
        }
    }
}

/// What a change that ran out of time left behind.
enum CardNotice { case openFailed, claudeAsking }

final class LauncherModel: ObservableObject {
    @Published var rows: [AccountRow] = []
    @Published var refreshing = false
    @Published var query = ""
    @Published var selected = 0
    /// Accounts left out of the dashboard (cards and history); kept between launches.
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dashboardHidden") ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "dashboardHidden"); onHiddenChange?() }
    }
    var onHiddenChange: (() -> Void)?
    var shownRows: [AccountRow] { rows.filter { !hidden.contains($0.id) } }

    func toggle(_ id: String) {
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
    }

    /// The agent's mark, read with the rows: what it's doing (Opening and closing) and whether it's reading at all.
    @Published var agent: AgentMark?

    func reload() {
        let entries = Store.load()
        let acts = Launcher.activity(for: entries.map(Account.init))
        let now = Date()
        agent = Agent.readMark()
        let doing = Agent.isAlive(agent) ? agent?.actions ?? [:] : [:]
        rows = entries.map {
            var r = AccountRow(entry: $0, show: ProfileShow.load($0, now: now), activity: acts[Account($0).configDir] ?? .init(),
                               usageIcon: UsageIconState.of($0))
            settle(&r, now, doing[$0.id])
            return r
        }
        selected = min(selected, max(filtered.count - 1, 0))
        if !doing.isEmpty { startFast() }
        else if pending.isEmpty && windowFollow.isEmpty { fastTimer?.invalidate(); fastTimer = nil }
    }

    // MARK: Changes in progress

    private struct Pending {
        let change: CardChange
        var started = Date()
    }
    private var pending: [String: Pending] = [:]
    private var windowFollow: [String: Pending] = [:]   // the agent opening or quitting the window with its Dock icon
    private var seenAction: [String: Date] = [:]
    private var notices: [String: CardNotice] = [:]
    private var fastTimer: Timer?

    /// A card switch was flipped: show the change at once and look every 0.5 s until it is done or out of time.
    /// What the agent does next (a window following its Dock icon) shows as it starts.
    func begin(_ id: String, _ change: CardChange) {
        notices[id] = nil
        pending[id] = Pending(change: change)
        reload()
        startFast()
    }

    func startFast() {
        guard fastTimer == nil else { return }
        fastTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.reload() }
    }

    private func settle(_ r: inout AccountRow, _ now: Date, _ doing: AgentAction?) {
        let id = r.id
        let open = r.activity.desktopOpen
        let running = r.usageIcon != .notRunning && r.usageIcon != .missing && r.usageIcon != .off

        // what the agent is doing for this profile: a window following its Dock icon is tracked like a flipped switch
        if let a = doing, a.kind == .windowOpens || a.kind == .windowQuits, seenAction[id] != a.at {
            seenAction[id] = a.at
            windowFollow[id] = Pending(change: a.kind == .windowOpens ? .opening : .quitting, started: a.at)
        }
        if doing?.kind == .dockQuits, let at = doing?.at, running, !open { r.followQuitIn = max(0, at.timeIntervalSince(now)) }
        if doing?.kind == .dockStarts, !running { r.followStarting = true }

        if let p = pending[id] {
            let done: Bool
            switch p.change {
            case .opening: done = open
            case .quitting: done = !open
            case .starting: done = running
            case .stopping: done = !running
            }
            if !done && now.timeIntervalSince(p.started) > p.change.limit {
                if p.change == .opening { notices[id] = .openFailed }
                if p.change == .quitting { notices[id] = .claudeAsking }
                pending[id] = nil
            } else if done { pending[id] = nil } else { r.busy = p.change }
        }
        if let f = windowFollow[id] {
            // the Dock icon opens its window as it starts, or quits it as it quits; Claude may ask first
            let done = f.change == .opening ? open : !open
            if !done && now.timeIntervalSince(f.started) > (f.change == .opening ? 30 : 8) {
                notices[id] = f.change == .opening ? .openFailed : .claudeAsking
                windowFollow[id] = nil
            } else if done { windowFollow[id] = nil } else { r.windowFollowing = f.change }
        }

        if notices[id] == .openFailed && open { notices[id] = nil }
        if notices[id] == .claudeAsking && !open { notices[id] = nil }
        r.notice = notices[id]
    }

    var filtered: [AccountRow] {
        query.isEmpty ? rows : rows.filter { $0.entry.name.localizedCaseInsensitiveContains(query) }
    }

    /// Start on the account with the most room left.
    func selectMostRoom() {
        let list = filtered
        if let i = list.indices.min(by: { (list[$0].worst ?? 101) < (list[$1].worst ?? 101) }) { selected = i }
    }
}

struct LauncherActions {
    var open: (AccountRow) -> Void
    var terminal: (AccountRow) -> Void
    var logIn: (AccountRow) -> Void
    var mainScreen: () -> Void
    /// The capacity block on top of the launcher was clicked: the Dashboard, at its capacity card.
    var capacityCard: () -> Void = {}
    /// A click on the palette's clear rest (the panel is taller than its box, after a filter): outside the palette, so it closes.
    var dismiss: () -> Void = {}
    var settings: () -> Void
    var refresh: () -> Void = {}
    var refreshAll: () -> Void = {}
    var quitWindow: (AccountRow) -> Void = { _ in }
    var showClaude: (AccountRow) -> Void = { _ in }       // bring the running window forward, no change tracked
    var startUsage: (AccountRow) -> Void = { _ in }       // start, or reinstall when the app is missing
    var quitUsage: (AccountRow) -> Void = { _ in }
    var profileSettings: (AccountRow) -> Void = { _ in }
    /// A link to a section of a profile's settings (SettingsLink): Profile settings…'s path, scrolled to the section.
    var settingsLink: (SettingsLink) -> Void = { _ in }
    var moveProfile: ([String]) -> Void = { _ in }         // a card or profile key dropped: the profiles in this order (saved)
    var switchAccount: (String) -> Void = { _ in }         // the Switch page for "<profile>~<standby account>" (Switch.swift)
    var newAccount: (AccountRow) -> Void = { _ in }        // Claude Code's sign-in on the profile's folder, no address filled in
    var weekReset: (AccountRow) -> Void = { _ in }         // Use reset: Claude Code's /limit-reset weekly in Terminal (WeekReset)
}

/// Starts the cl_audit agent from the cl_audit window: when the window opens, and whenever the agent's mark has been
/// silent for 90 s. There's no Start key: after three starts that didn't bring it up the display turns red, and the
/// refresh key tries again.
final class AgentStarter: ObservableObject {
    static let shared = AgentStarter()
    @Published private(set) var starting = false
    @Published private(set) var failures = 0
    /// What the last start found (for Settings ▸ General), in words.
    @Published private(set) var lastResult = ""
    /// Off while cl_audit uninstalls itself.
    var suspended = false
    private var timer: Timer?

    func watch() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.check() }
    }

    private var lastTry = Date.distantPast

    /// Silent for 90 s (not alive): start it; after three failed starts, once a minute.
    func check() {
        guard !suspended, !starting, !Agent.isAlive(Agent.readMark()) else { return }
        guard failures < 3 || Date().timeIntervalSince(lastTry) >= 60 else { return }
        start(reason: "silent")
    }

    /// Registers or restarts the agent (Agent.ensureRunning, off the main thread), then `then`.
    func start(reason: String, then: (() -> Void)? = nil) {
        guard !suspended, !starting else { return }
        starting = true
        lastTry = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let log = Agent.ensureRunning()
            let ok = Agent.isAlive(Agent.readMark())
            DispatchQueue.main.async {
                self.starting = false
                self.failures = ok ? 0 : self.failures + 1
                self.lastResult = log
                agentLog.log("cl_audit: started the agent (\(reason, privacy: .public)): \(ok ? "running" : "not running", privacy: .public)")
                then?()
            }
        }
    }

    /// Paused after crashes: restarted now, skipping the pause (a restart cl_audit asks for doesn't count as a crash).
    func startNow(then: (() -> Void)? = nil) {
        guard !starting else { return }
        starting = true
        DispatchQueue.global(qos: .userInitiated).async {
            Agent.restart()
            let ok = Agent.waitForMark(build: Agent.readMark()?.build ?? "")
            DispatchQueue.main.async { self.starting = false; if !ok { self.failures += 1 }; then?() }
        }
    }
}

/// What the dashboard's one display says: one thing at a time, most important first.
enum StripState: Equatable {
    case wontStart(age: String)                       // red: three starts didn't bring the agent up
    case starting(age: String)                        // amber: cl_audit is starting it
    case paused(until: Date, age: String)             // amber: it crashed several times in a row
    case updating
    case noAnswer(ago: String, names: [String], tip: String)   // amber: Anthropic didn't answer for these
    case updated(ago: String?, tip: String)
    case nothingToRead(tip: String)                   // every profile's plan has ended: no numbers to wait for, no words

    static func of(_ model: LauncherModel, _ starter: AgentStarter) -> StripState {
        let newest = model.rows.compactMap { $0.status?.updatedAt }.max()
        let age = newest.map(Self.age) ?? "no numbers yet"
        let health = Agent.health(model.agent)
        if case .stopped = health {
            return starter.failures >= 3 && !starter.starting ? .wontStart(age: age) : .starting(age: age)
        }
        if starter.starting { return .starting(age: age) }
        if case let .paused(until) = health { return .paused(until: until, age: age) }
        if model.refreshing { return .updating }
        let ago = newest.map { DetailsFormat.ago($0) }
        let failing = Set(model.agent?.failing ?? [])
        let bad = model.rows.filter { failing.contains($0.id) }
        if let first = bad.first, let ago {
            return .noAnswer(ago: ago, names: bad.map(\.entry.name),
                             tip: "The last request for \(bad.map(\.entry.name).joined(separator: " and "))'s usage failed; the agent tries again in \(max(first.entry.pollMinutes, 1)) min")
        }
        var tip = "Reading usage in the background"
        if case let .reading(n, lo, hi) = health {
            tip = "Reading usage for \(n) profile\(n == 1 ? "" : "s"), every \(lo == hi ? "\(lo)" : "\(lo)–\(hi)") min, in the background"
        }
        // every profile's plan ended: nothing has numbers, and "Reading usage…" would wait for ones that never come
        if ago == nil, !model.rows.isEmpty, model.rows.allSatisfy({ $0.show.planEnded }) { return .nothingToRead(tip: tip) }
        return .updated(ago: ago, tip: tip)
    }

    /// "numbers 7 min old"
    static func age(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "numbers just read" : "numbers \(OldNumbers.span(m)) old"
    }

    static func time(_ d: Date) -> String { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f.string(from: d) }

    /// The display's words: (text, the dimmer part, tone, hover).
    var words: (text: String, dim: String?, tone: StripDisplay.Tone, help: String) {
        switch self {
        case .wontStart(let age):
            return ("Not updating", "· agent won't start · \(age)", .red, "cl_audit couldn't start its background agent three times; click for Settings ▸ General, where the reason is")
        case .starting(let age):
            return ("Starting the agent…", "· \(age)", .amber, "cl_audit noticed its background agent wasn't running and is starting it")
        case let .paused(until, age):
            return ("Not updating", "· agent paused until \(Self.time(until)) · \(age)", .amber, "The agent crashed several times in a row, so it waits before reading again")
        case .updating:
            return ("Updating…", nil, .normal, "Reading every profile's usage now")
        case let .noAnswer(ago, names, tip):
            return ("Updated", "· \(ago) · " + (names.count == 1 ? "\(names[0]): no answer" : "\(names.count) profiles: no answer"), .amber, tip)
        case let .updated(ago, tip):
            return (ago == nil ? "Reading usage…" : "Updated", ago.map { "· \($0)" }, .normal, tip)
        case let .nothingToRead(tip):
            return ("", nil, .normal, tip)
        }
    }
}

/// The dashboard strip's one display: how fresh the numbers are, or what's wrong. It fills the space between the
/// profile keys and the refresh key; long words end in "…" rather than pushing anything.
struct StripDisplay: View {
    enum Tone { case normal, amber, red }
    let state: StripState
    var open: (() -> Void)? = nil           // the red state: a click opens Settings ▸ General
    @Environment(\.face) private var face

    private func color(_ t: Tone) -> Color {
        switch t {
        case .normal: return face.displayText
        case .amber: return face.light ? .hex(0xa85f00) : .hex(0xffb24a)
        case .red: return face.light ? .hex(0xb42318) : .hex(0xff6b5e)
        }
    }

    var body: some View {
        let w = state.words, c = color(w.tone)
        let dimColor = w.tone == .normal ? c.opacity(face.light ? 0.45 : 0.4) : c.opacity(0.55)
        let label = HStack(spacing: 8) {
            Text(w.text).foregroundStyle(c)
                .shadow(color: face.displayGlow ? c.opacity(0.75) : .clear, radius: 1.5)
                .shadow(color: face.displayGlow ? c.opacity(0.35) : .clear, radius: 4.5)
                .layoutPriority(1)
            if let d = w.dim { Text(d).foregroundStyle(dimColor) }
        }
        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
        .tracking(10.5 * 0.14)
        .textCase(.uppercase)
        .lineLimit(1).truncationMode(.tail)
        .padding(.horizontal, 12)
        // the same ideal width whatever it says, so the window's layout doesn't jump between one row and two
        .frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity, minHeight: TopStrip.height, maxHeight: TopStrip.height, alignment: .leading)
        .background(DisplayGlass(radius: 4))
        .clipped()
        .help(w.help)
        if let open, case .wontStart = state {
            Button(action: open) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

/// The strip's one key: make the numbers current. It refreshes; with the agent down it starts it first (and tries
/// again after three failed starts); paused, it starts it now. While cl_audit starts the agent it waits, lit amber.
struct RefreshKey: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var starter: AgentStarter
    let state: StripState
    let refresh: () -> Void

    var body: some View {
        let waiting: Bool = { if case .starting = state { return true }; return false }()
        Button(action: press) {
            KeyLook(latched: waiting, lamp: waiting ? .hex(0xffb24a) : FaceTheme.led, height: TopStrip.height, hPad: 0) {
                Group {
                    if case .updating = state { PulsingSymbol(name: "arrow.clockwise") }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                }
                .frame(width: TopStrip.height)
            }
        }
        .buttonStyle(PressableKey())
        .allowsHitTesting(!waiting && !model.refreshing)
        .keyboardShortcut("r", modifiers: .command)
        .help(help)
    }

    private var help: String {
        switch state {
        case .wontStart: return "Try again"
        case .starting: return "Waiting for the agent to start"
        case .paused: return "Start the agent now, skipping the pause"
        case .updating: return "Updating…"
        default: return Agent.isAlive(model.agent) ? "Refresh now (⌘R)" : "Start the agent and refresh (⌘R)"
        }
    }

    private func press() {
        switch state {
        case .paused: starter.startNow(then: refresh)
        case .wontStart: starter.start(reason: "the key", then: refresh)
        default:
            if Agent.isAlive(Agent.readMark()) { refresh() } else { starter.start(reason: "the key", then: refresh) }
        }
    }
}

/// Which accounts the dashboard shows: "Show" followed by a checkbox per account (several can be on).
/// Drawn as a filter, not as account buttons, so it doesn't look like it opens Claude.
/// Drag a key left or right to change the profiles' order, as the Settings tile bar's tiles: the others move aside, a lit
/// socket shows where it lands, and the drop saves the order with the cards' own save (ProfileOrder.swift). A click
/// still shows or hides the profile: the drag starts only after the pointer has moved 4 pt.
struct AccountChips: View {
    @ObservedObject var model: LauncherModel
    /// A key dropped: the profiles in this order (saved; LauncherActions.moveProfile). No default, so every strip saves.
    let moveProfile: ([String]) -> Void
    @GestureState(resetTransaction: ProfileDragGesture.reset) private var drag: ProfileDrag? = nil
    @State private var landing = ProfileDragLanding()
    /// Offscreen renders only: a key shown mid-drag (never saved).
    static var renderDrag: ProfileDrag?

    @Environment(\.face) private var face

    /// A key per profile; a shown profile's key is latched, its strip lit in the profile's colour.
    var body: some View {
        let rows = model.rows, ids = rows.map(\.id)
        let d = drag ?? Self.renderDrag
        let dragged = d.flatMap { d in rows.firstIndex { $0.id == d.id } }
        ProfileTilesLayout(spacing: 6, dragged: dragged, offset: d?.offset ?? .zero, landing: landing) {
            if dragged != nil { DropSocket(radius: 3).layoutValue(key: ProfileDragSocket.self, value: true).zIndex(-1) }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                key(row)
                    .profileDragItem(lifted: d?.id == row.id, live: drag != nil, scale: 1.03, shadow: 2.5,
                                     gesture: ProfileDragGesture.make(row.id, state: $drag, enabled: rows.count > 1,
                                                                      landing: landing) { id, to in move(id, to: to, ids) },
                                     overOwnClicks: true) { move(row.id, to: i + $0, ids) }
            }
        }
        .animation(.easeOut(duration: 0.16), value: d)
    }

    private func key(_ row: AccountRow) -> some View {
        let on = !model.hidden.contains(row.id)
        return Button { model.toggle(row.id) } label: {
            // its strip lit in the profile's own colour; dark with no glow for a profile with none (on a light face the
            // deeper off colour ProfileLED's bezel uses, so it reads as off, not grey-lit)
            let own = ProfileLED.keyTint(row.entry.ownColor)
            KeyLook(latched: on, lamp: own ?? (face.light ? .hex(0x4a4744) : face.ledOff), lampLit: own != nil,
                    height: TopStrip.height, hPad: 11, squeeze: true) { Text(row.entry.name) }
        }
        .buttonStyle(PressableKey())
        .help(on ? "Hide \(row.entry.name) from the dashboard" : "Show \(row.entry.name) on the dashboard")
    }

    /// Every profile has a key (a hidden one's is unlatched), so `to` is its place among all of them.
    private func move(_ id: String, to: Int, _ ids: [String]) {
        model.move(id, to: to, among: ids, save: moveProfile)
    }
}

/// The top row's sunken strip: on the dashboard the profile keys and the Updated display with its refresh key;
/// in Settings whether everything is saved. Every control 26 pt high on one centre line.
struct TopStrip: View {
    static let height: CGFloat = 26
    @ObservedObject var model: LauncherModel
    var settings: SettingsModel? = nil      // on the Settings page: whether everything is saved
    let dashboard: Bool
    var fill = false              // narrow window: the strip spans its own row, the display at its right end
    let refresh: () -> Void
    var openGeneral: (() -> Void)? = nil
    let moveProfile: ([String]) -> Void     // a profile key dropped: the profiles in this order (saved); no default, so every strip saves
    @ObservedObject private var starter = AgentStarter.shared
    @Environment(\.face) private var face

    var body: some View {
        HStack(spacing: 6) {
            // the keys take the room first, down to what the display needs; with too little they get narrower, not past the strip
            if dashboard && model.rows.count > 1 { AccountChips(model: model, moveProfile: moveProfile).layoutPriority(1); StripDivider() }
            if dashboard {
                // profile keys | one display | the refresh key
                let st = StripState.of(model, starter)
                SavedOrderDisplay(settings: settings) { StripDisplay(state: st, open: openGeneral) }   // a card or key dropped
                RefreshKey(model: model, starter: starter, state: st, refresh: refresh)
            } else if let settings {
                if fill { Spacer(minLength: 6) }
                SettingsStatus(model: settings)
            }
        }
        .padding(4)
        .frame(maxWidth: fill || dashboard ? .infinity : nil)
        .background(SurfaceShape(surface: face.strip, radius: 6))
        .fixedSize(horizontal: !fill && !dashboard, vertical: true)
    }
}

/// A small "open" marker for an account whose Claude desktop window is running.
struct OpenBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(Color.green).frame(width: 5, height: 5)
            Text("open").font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(Color.green)
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(Color.green.opacity(0.14), in: Capsule())
        .help("Its Claude desktop window is running")
    }
}

struct Kbd: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct MiniLimit: View {
    let tag: String
    let p: Double?
    /// The share of the window gone when the bar carries the time-gone mark (Limit.markElapsed); nil: none.
    var elapsed: Double? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(tag).font(.caption2.weight(.bold)).foregroundStyle(.secondary).frame(width: 16, alignment: .leading)
            LevelBar(p: p, height: 5).timeGoneMark(elapsed, barHeight: 5)
            Text(Painter.pct(p)).font(.system(size: 11.5, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(p == nil ? Color.secondary : Color(nsColor: Painter.color(p, stale: false)))
                .frame(width: 36, alignment: .trailing)
        }
    }
}

// MARK: - Click: the launcher palette

/// How tall the palette may be on a short screen. The palette is as tall as its content; where the screen can't hold that, the account
/// rows take what is left after everything else (the capacity block, the search field, the Dashboard card, the footer) and scroll.
enum PaletteSize {
    /// The height of the rows' scrolling area: nil when the whole palette (`natural`, its height with every row) fits in `available`;
    /// else what `available` leaves after what isn't rows (`fixed`: the palette's height with the rows area empty), and never under `least`
    /// (a screen too short even for that has a palette that is cut by the screen's edge, not one without rows).
    static func rowsCap(natural: CGFloat, fixed: CGFloat, available: CGFloat, least: CGFloat = 96) -> CGFloat? {
        guard natural > available else { return nil }
        return max(available - fixed, least)
    }
}

extension DetailsController {
    /// The height a panel may take: the visible part of its screen, less the gap kept at both edges (as `frame(for:)`). A panel not yet
    /// opened has the screen the pointer is on; one that is open, its own.
    static func availableHeight(on own: NSScreen? = nil) -> CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = own ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        return screen.visibleFrame.height - 16
    }
}

/// The palette's size, measured in the one hosting view that is then the panel's content (nothing is laid out twice, nor in copies).
enum PaletteFit {
    /// Sets `host`'s view for `available` height and returns the size it takes: as tall as its content, or, on a screen too short for every
    /// row, the rows' scrolling height (`cap`) and everything else (the capacity block, the search field, the Dashboard card, the footer).
    static func apply(to host: PanelHostingView<PaletteView>, model: LauncherModel, week: WeekSummary, actions: LauncherActions,
                                 available: CGFloat) -> (cap: CGFloat?, size: NSSize) {
        func view(_ cap: CGFloat?) -> PaletteView { PaletteView(model: model, week: week, actions: actions, rowsCap: cap) }
        host.rootView = view(nil)
        let natural = host.fittingSize
        guard natural.height > available else { return (nil, natural) }
        host.rootView = view(0)
        let fixed = host.fittingSize.height
        let cap = PaletteSize.rowsCap(natural: natural.height, fixed: fixed, available: available) ?? 0
        host.rootView = view(cap)
        return (cap, NSSize(width: natural.width, height: fixed + cap))
    }
}

struct PaletteView: View {
    @ObservedObject var model: LauncherModel
    let week: WeekSummary
    let actions: LauncherActions
    /// Set when the screen is too short for every row: the height of the rows' scrolling area (the block and the search stay above it).
    var rowsCap: CGFloat? = nil
    // the capacity block on top: whether the launcher shows it (Settings ▸ General ▸ Capacity ▸ In the launcher) and whether there is
    // anything to say (no profile: no block and no gap); the block observes its own value
    @ObservedObject private var capacityChoices = CapacityBilling.shared.choices
    @ObservedObject private var capacityPresent = CapacityBilling.shared.present
    @ObservedObject private var facePrefs = FacePrefs.shared
    /// The row the pointer chose last: the list doesn't scroll for it.
    @State private var pointerPick: String?

    /// The block is there: switched on, something to say, and a profile to say it of.
    private var capacityBlock: Bool { capacityChoices.value.launcher && capacityPresent.value && !model.rows.isEmpty }

    var body: some View {
        VStack(spacing: 6) {
            if capacityBlock {
                CapacityLauncherBlock(feed: CapacityBilling.shared.launcher, privacy: AddressPrivacy.shared, open: actions.capacityCard)
                    .face(facePrefs.face)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Open Claude for…", text: $model.query).textFieldStyle(.plain)
                    .onChange(of: model.query) { _ in model.selectMostRoom() }
                if model.rows.count > 1 { Kbd(text: "⌘1–\(min(model.rows.count, 9))") }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

            rowsArea

            DashboardCard(week: week, open: actions.mainScreen).padding(.top, 2)

            HStack(spacing: 10) {
                Text("click or ↩ desktop · ⌘↩ terminal").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button(action: actions.settings) { Image(systemName: "gearshape") }.buttonStyle(.plain)
                    .foregroundStyle(.secondary).help("Settings…")
            }
            .padding(.horizontal, 6).padding(.top, 2)
        }
        .padding(10)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.12)))
        // (a click on the box that no control takes is nothing: it doesn't fall through to what is behind it)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {}
        // The box is as tall as what it holds, at the top of the panel: typing a filter takes rows out of the list, the capacity block and the
        // search field stay where they are, and the panel keeps the size it was opened with (the box doesn't fill it; the rest is clear).
        .frame(maxHeight: .infinity, alignment: .top)
        // A click on that clear rest is a click outside the palette: it closes it, as a click anywhere else does.
        .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: actions.dismiss))
    }

    /// The row a ↑ ↓ or a filter chose, by its id (an index moves when the list changes under it).
    private var selectedID: String? {
        let list = model.filtered
        return list.indices.contains(model.selected) ? list[model.selected].id : nil
    }

    /// The accounts: as tall as they are, or, on a screen too short for them (`rowsCap`), in a list that scrolls, which follows the chosen row
    /// (↑ ↓). The block above it and the search field stay.
    @ViewBuilder private var rowsArea: some View {
        if let cap = rowsCap {
            ScrollViewReader { proxy in
                ScrollView(.vertical) { rowsList }
                    .frame(maxHeight: cap)
                    // the chosen row is in sight when the palette opens (the one with the most room may be far down), and follows ↑ ↓ and a
                    // filter; not the pointer (a row it chose is under it already: moving the list under the pointer would choose another)
                    .onAppear { if let id = selectedID { DispatchQueue.main.async { proxy.scrollTo(id) } } }
                    .onChange(of: selectedID) { id in
                        guard let id else { return }
                        if id == pointerPick { return }
                        pointerPick = nil
                        proxy.scrollTo(id)
                    }
            }
        } else {
            rowsList
        }
    }

    private var rowsList: some View {
        VStack(spacing: 6) {
            if model.filtered.isEmpty {
                if model.rows.isEmpty {
                    Button("Set up cl_audit", action: actions.settings).padding(.vertical, 14)
                } else {
                    Text("No account matches.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 14)
                }
            }
            ForEach(Array(model.filtered.enumerated()), id: \.element.id) { i, row in
                let limits = row.limits       // (worked out once for the row's two bars)
                HStack(spacing: 10) {
                    Image(nsImage: row.icon).resizable().frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ProfileLED(color: row.entry.ownColor)
                            Text(row.entry.name).font(.system(size: 13, weight: .semibold))
                            if row.activity.desktopOpen { OpenBadge() }
                            AccountValue(text: row.subtitle, size: 10).font(.caption2).lineLimit(1)
                                .foregroundStyle(row.needsLogin ? Color.red : Color.secondary)
                            Spacer(minLength: 0)
                            // while a limit is full, one value: how long until it's back
                            if let full = row.full {
                                Text(full.countdown() ?? "full").font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(nsColor: Painter.crimson)).lineLimit(1).fixedSize()
                                    .help("\(full.title) · \(full.both())")
                            }
                        }
                        if row.show.planEnded {
                            // no plan: no limits to draw (the tile and the sub-line say so)
                        } else if row.status?.noFiveHour == true {
                            MiniLimit(tag: "5h", p: nil).hidden()          // no 5-hour limit: the week's stays in its column
                        } else {
                            MiniLimit(tag: "5h", p: row.fiveHour, elapsed: Limit.markElapsed("5h", in: limits))
                        }
                        if !row.show.planEnded { MiniLimit(tag: "wk", p: row.weekly, elapsed: Limit.markElapsed("wk", in: limits)) }
                    }
                    if i < 9 { Kbd(text: "⌘\(i + 1)") }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(i == model.selected ? Color.primary.opacity(0.09) : Color.clear))
                .contentShape(Rectangle())
                .onHover { if $0 { pointerPick = row.id; model.selected = i } }
                .onTapGesture { actions.open(row) }        // one click opens that account's Claude window
                .help("Open Claude \(row.entry.name)")
            }
        }
    }
}

// MARK: - Long press: the main screen

enum MainPage: Hashable { case dashboard, settings }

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

/// The one cl_audit window: a top bar to switch between Dashboard and Settings, and the page.
struct MainWindowView: View {
    @ObservedObject var nav: WindowNav
    @ObservedObject var model: LauncherModel
    let stats: StatsModel
    let settings: SettingsModel
    let actions: LauncherActions
    @ObservedObject private var facePrefs = FacePrefs.shared
    // where the capacity card sits, and what it shows (Settings ▸ General ▸ Capacity): a change of the place is followed at once
    @ObservedObject private var capacityChoices = CapacityBilling.shared.choices
    // (only whether it has anything to say: this window is not redrawn each time the card's numbers move)
    @ObservedObject private var capacityPresent = CapacityBilling.shared.present

    /// The capacity card's compact form sits in the header: chosen, on the Dashboard, and there is something to say.
    private var capacityPanel: Bool {
        nav.page == .dashboard && CapacityBilling.placement(capacityChoices.value) == .topStrip && capacityPresent.value
    }

    private var brand: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("cl_audit").font(.system(size: 17, weight: .bold)).foregroundStyle(facePrefs.face.theme.text)
            Printed(text: "Usage audit for Claude profiles", size: 8)
        }
        .fixedSize()
    }

    private var pageKeys: some View {
        PageKeys(options: [MainPage.dashboard, .settings], selection: $nav.page, height: TopStrip.height) { $0 == .dashboard ? "Dashboard" : "Settings" }
            .fixedSize()
    }

    /// On the dashboard: profile keys and Updated. In Settings: whether everything is saved.
    private var strip: some View {
        TopStrip(model: model, settings: settings, dashboard: nav.page == .dashboard, refresh: actions.refreshAll, openGeneral: actions.settings,
                 moveProfile: actions.moveProfile)
    }

    var body: some View {
        VStack(spacing: 0) {
            // the front panel's top strip: the name, the page's own controls, the page keys
            // one row: the name, one sunken strip (profile keys | Updated and refresh), the page keys;
            // when the window is narrow the strip takes its own row under them
            Group {
                if capacityPanel {
                    // the top panel: the capacity card's compact form fills the header's empty space between the title and the keys,
                    // and the strip takes its own row below it, its whole room
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            brand
                            Spacer(minLength: 8)
                            CapacityTopPanel(feed: CapacityBilling.shared.card, privacy: AddressPrivacy.shared, billing: CapacityBilling.shared.source)
                            Spacer(minLength: 8)
                            pageKeys
                        }
                        TopStrip(model: model, settings: settings, dashboard: true, fill: true, refresh: actions.refreshAll, openGeneral: actions.settings,
                                 moveProfile: actions.moveProfile)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            brand
                            strip                       // the same place on every page
                            Spacer(minLength: 8)
                            pageKeys
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) { brand; Spacer(minLength: 8); pageKeys }
                            TopStrip(model: model, settings: settings, dashboard: nav.page == .dashboard, fill: true, refresh: actions.refreshAll, openGeneral: actions.settings,
                                     moveProfile: actions.moveProfile)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 11)
            EngravedRule(dark: .black(facePrefs.face.isLight ? 0.3 : 0.6))
            Group {
                if nav.page == .dashboard {
                    MainScreenView(model: model, stats: stats, actions: actions, jump: $nav.jumpToCapacity)
                } else {
                    SettingsPage(model: settings)
                }
            }
            .overlay(alignment: .bottom) { SettingNoteOverlay(model: settings) }
        }
        .background(ChassisBackground())
        .face(facePrefs.face)
        .frame(minWidth: 940, minHeight: 600)
        .onChange(of: nav.page) { p in
            // the person's own page key (not showMain's): another page than the one a sign-in left is the person going elsewhere
            if nav.setByCode == p { nav.setByCode = nil }
            else if let pending = AuthReturn.pending, pending.place.page != (p == .dashboard ? .dashboard : .settings) { AuthReturn.clear() }
            if p == .dashboard { actions.refresh() }
            else if nav.keepSettingsSelection { nav.keepSettingsSelection = false }
            // the Settings key with a sign-in pending: the page it left, not Settings ▸ General
            else if let place = AuthReturn.decide(.menuSettings(profile: nil, section: nil)).place, place.page == .settings { settings.landOn(place) }
            else { settings.openDefault() }
        }
    }
}

struct MainScreenView: View {
    @ObservedObject var model: LauncherModel
    var stats: StatsModel? = nil
    let actions: LauncherActions
    @ObservedObject private var prefs = DashboardPrefs.shared      // Usage history off: no history section
    @ObservedObject private var capacityChoices = CapacityBilling.shared.choices      // where the capacity card sits: followed at once
    @ObservedObject private var capacityPresent = CapacityBilling.shared.present      // whether it has anything to say (no profiles: no card, no place)
    @Environment(\.face) private var face
    /// The launcher's capacity block was clicked (WindowNav.jumpToCapacity): scroll to where the card sits, then take the request back.
    var jump: Binding<Bool>? = nil

    /// Where a click on the launcher's capacity block scrolls to: the card, where it sits below the profile cards; else the top of the
    /// page (the card is the first thing on it, or the top panel in the header, or there is none).
    private static let cardID = "capacity-card", topID = "dashboard-top"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content }
                .onChange(of: jump?.wrappedValue ?? false) { if $0 { scrollToCapacity(proxy) } }
                .onAppear { if jump?.wrappedValue == true { scrollToCapacity(proxy) } }
        }
        .frame(minWidth: 600, minHeight: 360)
        // Capacity reads the profiles' files while the Dashboard shows a place for it (any but Off), whether or not it has a card to draw
        // at the moment: with no profile the card is gone, and the first one added must bring it back with no relaunch
        .background {
            if CapacityBilling.placement(capacityChoices.value) != .off {
                Color.clear.onAppear { CapacityBilling.shared.shown() }.onDisappear { CapacityBilling.shared.hidden() }
            }
        }
        .background { Color.clear.onAppear { OtherProducts.shared.shown() }.onDisappear { OtherProducts.shared.hidden() } }
    }

    /// The capacity card (Modules/audit_ui/CapacityCard.swift), fed by CapacityBilling: the whole card, or its short form in the first place.
    private func capacityCard(_ form: CapacityCard.Form = .full) -> some View {
        CapacityCard(feed: CapacityBilling.shared.card, privacy: AddressPrivacy.shared, billing: CapacityBilling.shared.source, form: form)
    }

    private func scrollToCapacity(_ proxy: ScrollViewProxy) {
        jump?.wrappedValue = false
        let target = CapacityBilling.placement(capacityChoices.value) == .aboveHistory ? Self.cardID : Self.topID
        // (a moment later: a window that has just opened has not laid its cards out yet)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(target, anchor: .top) }
    }

    var content: some View {
        let place = CapacityBilling.placement(capacityChoices.value)
            return VStack(alignment: .leading, spacing: 14) {
                if place == .top { capacityCard() }
                ProfileCards(model: model, actions: actions,                               // drag a card to change the order (ProfileOrder.swift)
                             lead: place == .firstCard && capacityPresent.value ? AnyView(capacityCard(.short)) : nil)
                if model.rows.isEmpty {
                    HStack(spacing: 10) {
                        Text("No profiles yet.").foregroundStyle(face.muted)
                        Button("Set up cl_audit", action: actions.settings).buttonStyle(PillButtonStyle(tint: nil, compact: true))
                    }
                }
                let noneShown = !model.rows.isEmpty && model.shownRows.isEmpty
                if noneShown {
                    Text("No profile selected: pick one or more above.").foregroundStyle(face.muted)
                }
                if place == .aboveHistory { capacityCard().id(Self.cardID) }
                // other AI tools signed in on this Mac (Modules/audit_ui/OtherProductsCard.swift): nothing at all with none
                OtherProductsCard(feed: OtherProducts.shared.card, show: { OtherProducts.shared.show($0) }, hide: { OtherProducts.shared.hide($0) })
                if !noneShown, let stats, prefs.history { StatsSection(stats: stats).padding(.top, 6) }
            }
            .padding(16)
            .id(Self.topID)
    }
}

/// Marks the capacity card the grid holds in its first place (CardGrid).
struct CapacityLead: LayoutValueKey { static let defaultValue = false }

/// Cards in columns of at least `minWidth`; every card in a row gets the row's tallest height, so the
/// cards line up whatever panel design each account uses.
struct CardGrid: Layout {
    var minWidth: CGFloat = 270
    var spacing: CGFloat = 12
    /// While a card is dragged (ProfileCards, ProfileOrder.swift): which one, how far, and where it lands.
    var dragged: Int? = nil
    var offset: CGSize = .zero
    var landing: ProfileDragLanding? = nil

    /// A usable width: SwiftUI also asks with no width or an infinite one (e.g. inside a scroll view while it
    /// measures), which can't be turned into a number of columns; then it's the width of up to three cards.
    private func usable(_ width: CGFloat?, count: Int) -> CGFloat {
        Self.usable(width, count: count, minWidth: minWidth, spacing: spacing)
    }
    static func usable(_ width: CGFloat?, count: Int, minWidth: CGFloat, spacing: CGFloat) -> CGFloat {
        guard let width, width.isFinite, width > 0 else {
            let n = CGFloat(max(1, min(count, 3)))
            return n * minWidth + (n - 1) * spacing
        }
        return width
    }

    /// How many cards a row holds at `width` (the dashboard's rows, and so its slots: ProfileCards, CardSlots).
    static func columns(_ width: CGFloat?, count: Int, minWidth: CGFloat, spacing: CGFloat) -> Int {
        let width = usable(width, count: count, minWidth: minWidth, spacing: spacing)
        let fit = ((width + spacing) / (minWidth + spacing)).rounded(.down)
        // empty columns stay empty, so a single card keeps a column's width instead of filling the window
        return max(1, fit.isFinite ? Int(min(fit, 1000)) : 1)
    }

    /// `lead`: the capacity card in the first place (Settings ▸ General ▸ Capacity ▸ On the Dashboard ▸ First card). It is a card of the grid
    /// without being one of the profiles' cards: it takes the first column's place and the cards follow it, it can't be dragged, and it
    /// never counts among the cards a drag moves.
    private func grid(_ subviews: [LayoutSubview], lead: LayoutSubview?, width rawWidth: CGFloat) -> (cols: Int, colWidth: CGFloat, heights: [CGFloat]) {
        let all = (lead.map { [$0] } ?? []) + subviews
        let width = usable(rawWidth, count: all.count)
        let cols = Self.columns(width, count: all.count, minWidth: minWidth, spacing: spacing)
        let colWidth = (width - CGFloat(cols - 1) * spacing) / CGFloat(cols)
        let heights = stride(from: 0, to: all.count, by: cols).map { start in
            all[start..<min(start + cols, all.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: colWidth, height: nil)).height }.max() ?? 0
        }
        return (cols, colWidth, heights)
    }

    /// The cards, not the drop socket shown while one is dragged, and not the capacity card in the first place.
    private func cards(_ subviews: Subviews) -> [LayoutSubview] { subviews.filter { !$0[ProfileDragSocket.self] && !$0[CapacityLead.self] } }
    private func lead(_ subviews: Subviews) -> LayoutSubview? { subviews.first { $0[CapacityLead.self] } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let cards = cards(subviews), lead = lead(subviews)
        let width = usable(proposal.width, count: cards.count + (lead == nil ? 0 : 1))
        let g = grid(cards, lead: lead, width: width)
        var height = g.heights.reduce(0, +) + CGFloat(max(0, g.heights.count - 1)) * spacing
        if dragged != nil {     // the rows around where a dragged card lands can stand taller: room for them
            let heights = cards.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
            let leadHeight = lead.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
            let plan = ProfileDragPlan(count: cards.count, dragged: dragged, offset: offset,
                                       arrange: Self.arrange(heights, lead: leadHeight, cols: g.cols, colWidth: g.colWidth, spacing: spacing,
                                                             in: CGRect(x: 0, y: 0, width: width, height: height)))
            height = max(height, (plan.frames + [plan.socket ?? .zero]).map(\.maxY).max() ?? 0)
        }
        return CGSize(width: width, height: height)
    }

    /// The cards in `order`, with the capacity card (its height, if there is one) before them in the first place.
    static func arrange(_ heights: [CGFloat], lead: CGFloat?, cols: Int, colWidth: CGFloat, spacing: CGFloat, in bounds: CGRect) -> ([Int]) -> [CGRect] {
        guard let lead else { return arrange(heights, cols: cols, colWidth: colWidth, spacing: spacing, in: bounds) }
        let all = arrange([lead] + heights, cols: cols, colWidth: colWidth, spacing: spacing, in: bounds)
        return { order in Array(all([0] + order.map { $0 + 1 }).dropFirst()) }
    }

    /// The cards in `order`, row by row: a column's width each, every card in a row the row's tallest height.
    static func arrange(_ heights: [CGFloat], cols: Int, colWidth: CGFloat, spacing: CGFloat, in bounds: CGRect) -> ([Int]) -> [CGRect] {
        { order in
            var out: [CGRect] = [], y = bounds.minY
            for start in stride(from: 0, to: order.count, by: cols) {
                let row = order[start..<min(start + cols, order.count)]
                let h = row.map { heights[$0] }.max() ?? 0
                for (c, _) in row.enumerated() {
                    out.append(CGRect(x: bounds.minX + CGFloat(c) * (colWidth + spacing), y: y, width: colWidth, height: h))
                }
                y += h + spacing
            }
            return out
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cards = cards(subviews), lead = lead(subviews)
        let g = grid(cards, lead: lead, width: bounds.width)
        let heights = cards.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
        let leadHeight = lead.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
        // without a drag, the cards in their order; while one is dragged, the others around where it lands
        let plan = ProfileDragPlan(count: cards.count, dragged: dragged, offset: offset,
                                   arrange: Self.arrange(heights, lead: leadHeight, cols: g.cols, colWidth: g.colWidth, spacing: spacing, in: bounds))
        plan.place(cards, socket: subviews.first { $0[ProfileDragSocket.self] }, landing: landing)
        // the capacity card keeps the first place: as tall as the first row's tallest card
        if let lead, let leadHeight {
            let first = Self.arrange([leadHeight] + heights, cols: g.cols, colWidth: g.colWidth, spacing: spacing, in: bounds)(Array(0...heights.count))[0]
            lead.place(at: first.origin, proposal: ProposedViewSize(first.size))
        }
    }
}

/// A dashboard row's limit slots: every card in a visual row gets the same, so their bars and keys line up. In order: the
/// strip (ProfileControls, one height for every kind), then one slot per limit, Credits counting as one, as many as the
/// card in the row with the most; a card with fewer leaves the rest blank. Every slot is as tall as the tallest thing a
/// card in the row puts in one (a bar row, the Credits bar, a full limit's row). Only the dashboard's cards have them;
/// the Dock icon's panel, the Switch page and the widget don't.
struct CardSlots: Equatable {
    /// The limit slots.
    var count: Int
    /// Some card in the row has the Credits bar, or a full limit's rows (beside the WEEK FULL box): a slot holds one.
    var credits = false
    var fullRows = false
    /// The head and the strip under it (icon, name, account and its note line; the switches, stacked in a narrow card), as
    /// tall as the row's tallest (its own as measured, CardHeaderHeights), so slot 1 starts level.
    var header: CGFloat = 0
    /// The card it's for (the render's marks).
    var card = ""

    /// Every card, the slots of its row: the cards in rows of `cols`, in order. One card per row has its own, so no
    /// blank slots.
    /// `lead`: the capacity card holds the first place of the first row, so that row has one account card fewer (none when a row holds one).
    static func rows(_ cards: [CardSlots], cols: Int, lead: Bool = false) -> [CardSlots] {
        let cols = max(1, cols)
        var rows: [ArraySlice<CardSlots>] = []
        var start = 0
        if lead { rows.append(cards[0..<min(cols - 1, cards.count)]); start = min(cols - 1, cards.count) }
        while start < cards.count { rows.append(cards[start..<min(start + cols, cards.count)]); start += cols }
        return rows.flatMap { row in
            row.map { c in
                CardSlots(count: row.map(\.count).max() ?? 0, credits: row.contains { $0.credits },
                          fullRows: row.contains { $0.fullRows }, header: row.map(\.header).max() ?? 0, card: c.card)
            }
        }
    }

    /// Slots, for a card style that draws its limits in rows; the rings and the big numbers put them side by side.
    func on(_ design: PanelDesign) -> CardSlots? { design == .glow || design == .segments || design == .pace ? self : nil }
    /// The space between slots: the style's own between its bar rows (LimitsView).
    static func spacing(_ design: PanelDesign) -> CGFloat { design == .glow ? 8 : 9 }
    /// The dashboard's cards' coordinate space, for the slots' marks.
    static let space = "cardSlots"
    /// Offscreen renders only: the slots and keys mark where they are (CardSlotMarks), so the render can check a row.
    static var marks = false
}

/// Where each slot and each card's keys are, in the dashboard's cards (CardSlots.space): card id → tops, and
/// "keys:" + id → the keys' top. Only the render reads it, to check that a row lines up.
struct CardSlotMarks: PreferenceKey {
    static var defaultValue: [String: [CGFloat]] = [:]
    static func reduce(value: inout [String: [CGFloat]], nextValue: () -> [String: [CGFloat]]) {
        value.merge(nextValue()) { $0 + $1 }
    }
}

/// Each dashboard card's head and strip as it draws them (card id → height), for its row's CardSlots.header.
struct CardHeaderHeights: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { max($0, $1) }
    }
}

private struct CardSlotsKey: EnvironmentKey { static let defaultValue: CardSlots? = nil }
extension EnvironmentValues {
    /// The slots of a dashboard card's row (ProfileCards); nil everywhere else.
    var cardSlots: CardSlots? {
        get { self[CardSlotsKey.self] }
        set { self[CardSlotsKey.self] = newValue }
    }
}

extension View {
    /// Marks this view's top for CardSlotMarks under `key`, in the render only (CardSlots.marks); nothing without a key.
    @ViewBuilder func cardSlotMark(_ key: String?) -> some View {
        if let key, CardSlots.marks {
            background(GeometryReader { g in
                Color.clear.preference(key: CardSlotMarks.self, value: [key: [g.frame(in: .named(CardSlots.space)).minY]])
            })
        } else { self }
    }
}

struct AccountCard: View {
    let row: AccountRow
    let actions: LauncherActions
    /// The slots of its row on the dashboard (CardSlots), else nil.
    @Environment(\.cardSlots) private var rowSlots

    /// What this card puts in slots: one per limit and the Credits bar, as its CardLimits draws them (a notice that takes the
    /// limits' place keeps their room, without Credits), and whether its limits show as a full limit's rows.
    static func slots(_ row: AccountRow, now: Date = Date()) -> CardSlots {
        let notice = UsageNotice.of(row)
        let bar = (notice == nil || notice?.link != nil) && row.status?.credits?.row(limitFull: false) != nil
        return CardSlots(count: row.limits.count + (bar ? 1 : 0), credits: bar,
                         fullRows: AtLimit.blocker(row.limits, now: now) != nil, card: row.id)
    }
    @ObservedObject private var prefs = DashboardPrefs.shared
    /// Its menu titles and words (terminalWords, loginWords) name accounts by the setting: redrawn when it changes.
    @ObservedObject private var privacy = AddressPrivacy.shared
    @Environment(\.face) private var face
    @State private var fullBox: CGFloat? = nil          // the full box's width (FullBoxWidth), for Switch account under it

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 12) {
           VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { actions.open(row) } label: {
                    Image(nsImage: row.icon).resizable().frame(width: 48, height: 48)
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                }
                .buttonStyle(.plain)
                .help("Open Claude \(row.entry.name)")
                VStack(alignment: .leading, spacing: 2) {
                    // the name on one line; OWN WINDOW beside it, or under it when the card is too narrow (the plan badge
                    // has a fixed width)
                    let name = HStack(spacing: 6) {
                        ProfileLED(color: row.entry.ownColor)
                        Text("Claude \(row.entry.name)").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(face.text)
                            .lineLimit(1).truncationMode(.tail)
                        // Claude reports a problem: a small dot after the name (amber, red for an outage)
                        if let n = row.show.claudeNotice(), n.hasMark { ClaudeStatusDot(tone: n.tone) }
                    }
                    if row.entry.desktop == .separate, row.entry.claudeWindow {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { name.fixedSize(); OwnWindowMark() }
                            VStack(alignment: .leading, spacing: 3) { name; OwnWindowMark().padding(.leading, 14) }
                        }
                    } else {
                        name
                    }
                    // the split by hand: the line names Terminal's account (the one read), "· Terminal"; its lamp stays
                    // the usual one (that account's numbers read fine)
                    let splitCode = notice?.link != nil ? row.show.splitWords?.code : nil
                    if let label = splitCode ?? row.show.view.label ?? row.status?.expectedEmail {
                        // the account in use, one line on every card (no "· in use": the lamp says it); signed out or
                        // expired: lamp and address red, and the why in the limits' place (UsageNotice)
                        let out = notice?.signedOut == true
                        HStack(spacing: 5) {
                            Circle().fill(out ? face.danger : row.lit ? FaceTheme.ledOn : face.muted.opacity(0.4))
                                .frame(width: 6, height: 6)
                            AccountValue(text: label, size: 12).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(out ? face.danger : face.muted)
                            if splitCode != nil {
                                Text("· Terminal").font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(1).fixedSize()
                            }
                        }
                        if let n = row.line, notice == nil {          // (a notice says it once, in the limits' place)
                            Text(n).font(.system(size: 10.5)).foregroundStyle(face.muted.opacity(0.8)).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        AccountValue(text: row.subtitle, size: 12).font(.system(size: 12)).lineLimit(1)
                            .foregroundStyle(row.needsLogin ? face.danger : face.muted)
                    }
                }
                Spacer(minLength: 0)
                // the plan over the last refresh, one fixed size on every card
                PlanBadge(plan: row.show.plan, updated: row.status?.updatedAt,
                          tone: notice?.tone == .amber ? .amber : (notice?.tone == .red || row.full != nil) ? .warn : .normal,
                          oldSince: old?.at, ended: row.show.planEnded, endedSince: row.show.planEndedSince)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .fixedSize(horizontal: false, vertical: true)     // a shorter card in the row grows below, not here
            // Its Claude window and its Dock icon, as switches (or the button that fixes a problem).
            ProfileControls(row: row, actions: actions)
           }
            .fixedSize(horizontal: false, vertical: true)
            // on the dashboard: the head and the strip as tall as the row's tallest, so slot 1 starts level (CardSlots.header)
            .background(GeometryReader { g in
                Color.clear.preference(key: CardHeaderHeights.self, value: rowSlots == nil ? [:] : [row.id: g.size.height])
            })
            .frame(minHeight: rowSlots?.header ?? 0, alignment: .top)
            // one style for every card on the dashboard (Settings ▸ General); each profile's panel design is for its panels
            // while a limit is full: the limits on the left and one box with when it's back (AtLimit.swift)
            // only the account in use is read, so only it has numbers; standby accounts never show on the card. In every
            // state without numbers the notice takes the limits' place, exactly as tall as the limits (the hidden limits
            // hold the space), so the keys row stays level with every card's
            if let notice, notice.link != nil || row.sharedNumbers {
                // the split by hand: the numbers stay (they are the named Terminal account's), the amber link under them. Another
                // program's numbers stay too while Terminal's sign-in is gone, with what is wrong with it under them
                VStack(alignment: .leading, spacing: 8) {
                    CardLimits(limits: row.limits, design: prefs.cardStyle, credits: row.status?.credits, creditsOld: row.show.creditsOld(),
                               timeGone: prefs.timeGone)
                    UsageNoticeView(notice: notice, open: actions.settingsLink)
                }
            } else if let notice {
                ZStack(alignment: .topLeading) {
                    CardLimits(limits: row.limits, design: prefs.cardStyle, timeGone: prefs.timeGone).hidden()
                    UsageNoticeView(notice: notice, open: actions.settingsLink)
                }
            } else {
                CardLimits(limits: row.limits, design: prefs.cardStyle, credits: row.status?.credits, creditsOld: row.show.creditsOld(),
                           timeGone: prefs.timeGone)
                    .onPreferenceChange(FullBoxWidth.self) { fullBox = $0 }
            }
            // right under the bars: old numbers' amber line, or the muted "Last refresh failed: …" (a notice in their place
            // says its own)
            if notice == nil || notice?.link != nil, let l = row.show.numbersLine() {
                // a failed read while Claude reports a problem: the same line, in its box, with the status page behind it
                if row.show.numbersLineSaysClaude(), let n = row.show.claudeNotice() {
                    ClaudeStatusLine(text: l.text, tone: n.tone, boxed: true, open: ClaudeStatusSetting.openPage)
                } else {
                    NumbersLine(text: l.text, old: l.old)
                }
            }
            // Claude's own problem under the bars, in plain words (a resolved one stays, muted, for 30 minutes); the failed read's
            // line above says it once when it already does
            if let n = row.show.claudeLine() {
                ClaudeStatusLine(text: n.text, tone: n.tone, boxed: true, open: ClaudeStatusSetting.openPage)
            }
            // the week's newest jump and what likely drove it, only while it is recent (audit_ui; its drivers open beside it)
            if notice == nil, let j = row.jumpLine(), let from = row.status?.limitMarks?.jump?.from {
                // (with Usage history off there is no history to open: the drivers open beside the line, saying so)
                LimitJumpLine(info: j, color: face.muted, open: prefs.history ? { LimitFocus.shared.open(profile: row.entry.id, from: from) } : nil)
            }
            // Waiting on you: the sessions waiting under the bars, collapsed to one line by default (none: nothing at all)
            WaitingCardList(lines: row.status?.waitingLines ?? [], profile: row.entry.id, now: Date(), notify: row.entry.waiting?.notify)
          }
            Spacer(minLength: 12)         // cards in a row share one height; the buttons stay at the bottom
            // one line: as usual, or in a card too narrow for it, Terminal in ⋯
            ViewThatFits(in: .horizontal) {
                keys(terminal: terminalInRow)
                keys(terminal: false)
            }
            .controlSize(.small)
            .cardSlotMark(rowSlots.map { _ in "keys:" + row.id })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 15).padding(.top, 14).padding(.bottom, 12)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }

    /// The keys at the card's foot; `terminal`: Terminal in the row (else in ⋯).
    private func keys(terminal: Bool) -> some View {
            HStack(alignment: .bottom, spacing: 7) {
                // the first key fixes what the notice says: Sign in… (red face key; the same sign-in as every surface)
                // or Refresh now. A profile without a Claude window has no window key; usage only has just the menu
                if notice?.key == .signIn {
                    Button("Sign in") { actions.logIn(row) }.buttonStyle(FaceKeyStyle(tint: .red))
                        .help(signInHelp)
                } else if notice?.key == .refresh {
                    Button("Refresh now") { actions.refreshAll() }.buttonStyle(.pill)
                }
                if windowInRow {
                    // on this card a lit LED means running: the key's LED lights only while the window is open
                    if windowKeyAmber {
                        // the split: the window is the part out of line, so its key is the amber face key, its lamp lit
                        // while the window is open
                        Button(row.activity.desktopOpen ? "Show window" : "Open window") { actions.open(row) }
                            .buttonStyle(FaceKeyStyle(tint: .amber, lamp: row.activity.desktopOpen))
                    } else {
                        Button(row.activity.desktopOpen ? "Show window" : "Open window") { actions.open(row) }
                            .buttonStyle(.pill(ProfileLED.keyTint(row.entry.ownColor) ?? ProfileLED.neutral, lit: row.activity.desktopOpen))
                    }
                }
                if terminal { Button("Terminal") { actions.terminal(row) }.buttonStyle(.pill) }
                moreMenu(terminal: terminal)
                Spacer(minLength: 0)
                // a limit full: Switch account, right under the full box and as wide as it; the week full, Use reset right
                // before it, the same width (the two stack: side by side they'd pass the 340 pt row)
                if showsReset || showsSwitch {
                    VStack(alignment: .trailing, spacing: 8) {
                        if showsReset {
                            Button(WeekReset.keyWords) { actions.weekReset(row) }
                                .buttonStyle(FaceKeyStyle(tint: .green, width: fullBox)).help(WeekReset.help)
                        }
                        if showsSwitch { switchMenu }
                    }
                }
            }
    }

    /// What the card says in place of its numbers, or nil while it has them (CardParts.swift).
    private var notice: UsageNotice? { UsageNotice.of(row) }
    /// Old numbers that show (ProfileShow.old): the badge's age and the line under the bars. None while a notice takes the
    /// numbers' place.
    private var old: (at: Date, line: String)? { notice == nil || notice?.link != nil ? row.show.old() : nil }
    /// A limit full, with the numbers read: the Switch account key under the full box.
    private var showsSwitch: Bool { notice == nil && row.full != nil }
    /// The week full, with the numbers read and a sign-in that reads: Use reset, right before Switch account. (Not private:
    /// the surfaces checks.)
    var showsReset: Bool { notice == nil && WeekReset.asKey(row.show, now: Date()) }
    /// Signed out or expired: no window key in the row (it waits in ⋯ with Terminal).
    private var windowInRow: Bool { row.entry.claudeWindow && notice?.signedOut != true }
    /// The window key is the amber face key while the window is on another account than Terminal (the split by hand: the
    /// window is the part that's out of line). (Not private: the surfaces checks.)
    var windowKeyAmber: Bool { notice?.windowAmber == true }
    /// Terminal in the row only while the card is as usual or its notice has no key; otherwise (a notice with its key, or
    /// the Switch account key) it steps into ⋯ so the row stays one line at 340 pt. (Not private: the surfaces checks.)
    var terminalInRow: Bool {
        !row.entry.usageOnly && !showsSwitch && (notice == nil || notice?.key == UsageNotice.Key.none)
    }
    /// Terminal in ⋯, saying whose sign-in it opens on.
    var terminalWords: String {
        if notice?.signedOut == true { return "Terminal (asks to sign in first)" }
        if let s = row.show.splitWords, !s.switched { return "Terminal (signed in as \(AddressSettings.words(s.code)))" }
        return "Terminal"
    }
    var signInHelp: String {
        guard let a = row.show.loginAddress, a.contains("@") else {
            return "Sign Claude Code in Terminal in, on \(row.entry.name)'s folder"
        }
        return "Sign Claude Code in Terminal in to \(AddressSettings.words(a))"
    }

    /// The ticked account's row: its address and plan (ProfileShow.plan).
    static func tickedTitle(label: String, plan: String?) -> String {
        label + (plan.map { "  " + Account.planWords($0) } ?? "")
    }

    /// Switch account: the account in use ticked with its plan, the standby accounts by address only (they're never read,
    /// so nothing about their usage), then Sign in to another account…. An account opens the Switch page with it picked.
    private var switchMenu: some View {
        let hasStandby = !switchAccountMenu.standby.isEmpty
        return MenuPopButton(make: { switchAccountMenu }) {
            FaceKeyLabel(tint: .orange, width: fullBox) {
                HStack(spacing: 6) {
                    Text("Switch account")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain).fixedSize()
        .help(!hasStandby ? "Sign in to another account for \(row.entry.name)" : "Switch \(row.entry.name) to another account")
    }

    /// The Switch account menu, an NSMenu (SwitchAccountMenu.swift: its account rows are the kit's MenuAccountRowViews). (Not private: the
    /// surfaces checks and the render.)
    var switchAccountMenu: SwitchAccountMenu {
        let standby = row.entry.listed(by: row.view).cardTrays().map(\.offer.standby)
        let id = row.entry.id, actions = actions, row = row
        return SwitchAccountMenu(label: row.show.view.label, plan: row.show.plan,
                                 standby: standby.map { .init(key: AccountEntry.switchKey(id, $0.id), address: $0.label) },
                                 pick: { actions.switchAccount($0) }, newAccount: { actions.newAccount(row) })
    }

    /// The rest for this profile: what steps out of the row (the window, Terminal) first. `terminal`: Terminal is in the row.
    private func moreMenu(terminal: Bool) -> some View {
        Menu {
            if row.entry.claudeWindow && !windowInRow {
                Button(row.activity.desktopOpen ? "Show window" : "Open window") { actions.open(row) }
            }
            if !row.entry.usageOnly && !terminal {
                Button(terminalWords) { actions.terminal(row) }
            }
            if (row.entry.claudeWindow && !windowInRow) || (!row.entry.usageOnly && !terminal) { Divider() }
            Button("Refresh now") { actions.refreshAll() }
            Divider()
            Button("Profile settings…") { actions.profileSettings(row) }
        } label: {
            KeyLook(height: 26, radius: 4, hPad: 0) { Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).frame(width: 26) }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More for \(row.entry.name)")
    }
}

extension ManagerUI {
    /// The palette or main screen with the real accounts, as a PNG (`--render-launcher OUT palette|main`).
    @MainActor static func renderSample(to path: String, main: Bool, settingsPage: Bool = false) {
        let ui = ManagerUI()
        ui.model.reload(); ui.model.selectMostRoom()
        if main && !settingsPage {   // wait for the history scan
            ui.stats.reload()
            let deadline = Date().addingTimeInterval(60)
            while ui.stats.loading && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        }
        let view = Group {
            if settingsPage { SettingsPage(model: ui.settings).snapshot.frame(width: 980) }
            else if main { MainScreenView(model: ui.model, stats: ui.stats, actions: ui.actions).content.frame(width: 880) }
            else { let _ = ui.week.reload(hidden: ui.model.hidden, wait: true); PaletteView(model: ui.model, week: ui.week, actions: ui.actions) }
        }
        .padding(16).background(Color(white: 0.13)).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

// MARK: - The settings app's windows: palette, main screen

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
            // the profile's one folder; a folder that is gone is said, never made again (ClaudeCLI.logIn)
            // (in the split, the Claude app's account: Claude Code logs in to it, and the numbers line up)
            ClaudeCLI.logIn(Account(r.entry), email: r.show.loginAddress, from: fromPalette ? .outside : .dashboard)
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
            if !FileManager.default.fileExists(atPath: app.path), let list = Store.loadChecked() { Installer.sync(list) }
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
            if self?.settings.setOrder(ids) == false { withAnimation { self?.model.reload() } }
        },
        switchAccount: { [weak self] key in self?.showSwitch(key) },
        newAccount: { [weak self] r in
            let fromPalette = self?.paletteShown ?? false
            self?.closePalette()
            // as Settings ▸ Accounts' Sign in with another account…: the profile's one folder, no address filled in
            ClaudeCLI.logIn(Account(r.entry), email: nil, from: fromPalette ? .outside : .dashboard)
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
            self?.closePalette()
        }
        // What the agent saves and does shows on the cards right away, not at the next check.
        let dn = DistributedNotificationCenter.default()
        for name in [Agent.actionsChangedNote, Store.statusChanged] {
            appObservers.append(dn.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.dashboardShown || self.paletteShown else { return }
                self.model.reload()
            })
        }
        // the profiles in a new order (Settings' tile bar): the dashboard and the launcher follow at once
        appObservers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in self?.followOrder() })
        // A Claude window or Dock icon starting or quitting shows on the cards right away, not at the next check.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            appObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self, self.dashboardShown || self.paletteShown,
                      let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier,
                      id == Launcher.claudeBundleID || id.hasPrefix(Installer.managerID + ".") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.model.reload() }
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
                                                                    queue: .main) { [weak self] _ in self?.closePalette() }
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
            paletteWatch = MainActor.assumeIsolated {
                let b = CapacityBilling.shared
                let watch = b.launcher.objectWillChange.merge(with: b.choices.objectWillChange, b.present.objectWillChange)
                    .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refitPalette() }
                b.launcherShown()
                return watch
            }
        }
        // The filter: typed, the box shrinks inside the panel (it keeps its size); cleared, the panel takes the height of everything again
        // (numbers that came in meanwhile, too). The panel's shadow is the box's shape: drawn again when the box changes.
        queryWatch = model.$query.dropFirst().removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] q in
            guard let self else { return }
            if q.isEmpty { self.refitPalette() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.palette?.invalidateShadow() }
        }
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
        MainActor.assumeIsolated { CapacityBilling.shared.launcherHidden() }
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
                let row = list[self.model.selected]
                if e.modifierFlags.contains(.command) { self.actions.terminal(row) } else { self.actions.open(row) }
                return nil
            default:
                if e.modifierFlags.contains(.command), let c = e.charactersIgnoringModifiers, let n = Int(c), n >= 1,
                   list.indices.contains(n - 1) {
                    self.actions.open(list[n - 1]); return nil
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
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.switchWatch.tick(running: self.settings.waitingSwitches, front: { self.switchPageInFront($0) })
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
        appObservers.append(nc.addObserver(forName: AuthReturn.beganNote, object: nil, queue: .main) { [weak self] _ in self?.lookAtPendingReturn() })
        // the sign-in ended (its window, the first-run or Switch page seeing the account, the login no longer running): the result is
        // shown on the page it left, without taking the front from what the person is doing
        appObservers.append(nc.addObserver(forName: AuthReturn.endedNote, object: nil, queue: .main) { [weak self] _ in self?.arrive(.completion) })
        // the agent saved a record: the account the sign-in gave is on the page
        appObservers.append(DistributedNotificationCenter.default().addObserver(forName: Store.statusChanged, object: nil, queue: .main) { [weak self] n in
            guard let self, let p = AuthReturn.pending, p.profile == nil || p.profile == (n.object as? String) else { return }
            self.arrive(.completion)
        })
        // a profile's Dock icon was clicked while its sign-in is pending (it asks cl_audit to land on the sign-in's page)
        appObservers.append(DistributedNotificationCenter.default().addObserver(forName: Installer.authReturnNote, object: nil, queue: .main) { [weak self] n in
            self?.arrive(.profileIcon(profile: n.object as? String ?? ""))
        })
        lookAtPendingReturn()
    }

    private var pendingTimer: Timer?

    /// While a return is pending, every 3 seconds: whether its login ended (a Terminal sign-in no flow follows), then the grace.
    private func lookAtPendingReturn() {
        guard pendingTimer == nil, AuthReturn.pending != nil else { return }
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] timer in
            if AuthReturn.observe() == .none { timer.invalidate(); self?.pendingTimer = nil }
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
            if let account, settings.accounts.contains(where: { $0.id == account }) {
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
            w.contentViewController = NSHostingController(rootView: MainWindowView(
                nav: nav, model: model, stats: stats, settings: settings, actions: actions))
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("ClaudeUsageMain")
            if !w.setFrameUsingName("ClaudeUsageMain") { w.center() }
            mainWindow = w
            FacePrefs.shared.window = w                  // Silver: the light appearance; the others dark
            // back in sight (from behind other windows, the Dock or another Space): the history, if over a minute old
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didDeminiaturizeNotification] {
                appObservers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                    self?.historyIfStale()
                    MainActor.assumeIsolated { CapacityBilling.shared.windowSeenChanged() }     // what the capacity card missed while it couldn't be seen
                })
            }
            // closing the window doesn't take its views off (it isn't released), so Capacity asks the window itself whether it can be seen
            MainActor.assumeIsolated { CapacityBilling.shared.seen = { [weak self] in self?.windowSeen ?? false } }
        }
        if page == .dashboard { stats.reload() }          // Settings has no history; going to the Dashboard reads it
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        MainActor.assumeIsolated { CapacityBilling.shared.windowSeenChanged() }   // (shown again after it was closed)
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                guard let self, self.mainWindow?.isVisible == true || self.paletteShown else { return }
                self.model.reload()
                self.ticks += 1
                self.historyIfStale()                                  // every minute, while it can be seen
            }
        }
    }
}

/// A profile card's two controls: its Claude window (open or quit) and its Dock icon (start or quit), each a
/// switch. A missing Dock icon app shows Reinstall instead.
struct ProfileControls: View {
    let row: AccountRow
    let actions: LauncherActions
    @Environment(\.face) private var face

    /// A chip's height, the same for every kind (switches, a fix key, usage only).
    static let height: CGFloat = 40

    var body: some View {
        // side by side, sharing the card's width; one above the other when the card is narrow
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(spacing: 6) { chips }
        }
    }

    /// What the profile has (AccountEntry.runs): its Claude window and its Dock icon, each a switch; usage only, one
    /// display. The usage itself is read by the agent whatever these do.
    @ViewBuilder private var chips: some View {
        let r = row.entry.runs
        if r.usageOnly { usageOnlyDisplay }
        else {
            if r.window { windowChip }
            if r.dockIcon { dockChip }
        }
    }

    /// Usage only: no switches, one display that says what the profile includes (nothing of its own is installed).
    private var usageOnlyDisplay: some View {
        // the whole line, or in a narrower card the display's first words, then those alone
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Printed(text: "Profile", size: 8.5)
                DisplayWindow(text: "Usage only", dim: "· not in the Dock · no window", tone: .ok, fill: true)
            }
            HStack(spacing: 8) {
                Printed(text: "Profile", size: 8.5)
                DisplayWindow(text: "Usage only", tone: .ok, fill: true)
            }
            DisplayWindow(text: "Usage only", tone: .ok, fill: true)
        }
        .padding(.leading, 10).padding(.trailing, 7)
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .faceWindow(radius: 6)
        .help("Its usage is read by cl_audit and shows here, in the launcher and in alerts")
    }

    // no glyphs: the printed title says which one it is
    private var windowGlyph: AnyView { AnyView(EmptyView()) }
    private var dockGlyph: AnyView { AnyView(EmptyView()) }

    @ViewBuilder private var windowChip: some View {
        let open = row.activity.desktopOpen
        if let c = row.busy?.isWindow == true ? row.busy : row.windowFollowing {
            chip(glyph: windowGlyph, title: "Claude window", sub: c.text, on: c.target, warn: false) {
                BusySwitch(on: c.target).help(row.windowFollowing != nil ? "Following its Dock icon (profile settings ▸ Claude window)" : "Working on it…")
            }
        } else if row.notice == .openFailed {
            chip(glyph: windowGlyph, title: "Claude window", sub: "didn't open", on: false, warn: true) { fix("Retry") { actions.open(row) } }
        } else if row.notice == .claudeAsking {
            chip(glyph: windowGlyph, title: "Claude window", sub: "Claude is asking", on: true, warn: true) {
                fix("Show") { actions.showClaude(row) }.help("Claude asks before quitting, for example about unsent work; answer it there")
            }
        } else {
            chip(glyph: windowGlyph, title: "Claude window", sub: open ? "open" : "closed", on: open, warn: false) {
                Toggle("", isOn: Binding(get: { open }, set: { $0 ? actions.open(row) : actions.quitWindow(row) })).smallSwitch()
                    .help(open ? "Quit this profile's Claude window" : "Open this profile's Claude window")
            }
        }
    }

    /// The Dock icon switch starts and quits only the Dock icon app: the usage keeps being read. It never touches pins,
    /// so the Dock is never restarted; Usage in the Dock (in profile settings) takes it in or out. Only a missing app
    /// gets an orange button.
    @ViewBuilder private var dockChip: some View {
        let s = row.usageIcon
        let running = s == .inDock || s == .notPinned
        let follows = row.entry.runs.withWindow
        if let c = row.busy, !c.isWindow {
            chip(glyph: dockGlyph, title: "Dock icon", sub: c.text, on: c.target, warn: false) { BusySwitch(on: c.target) }
        } else if row.followStarting && s == .notRunning {
            chip(glyph: dockGlyph, title: "Dock icon", sub: "starting…", on: true, warn: false) { BusySwitch(on: true).help("Starting with its Claude window") }
        } else if s == .missing {
            chip(glyph: dockGlyph, title: "Dock icon", sub: "missing", on: false, warn: true) { fix("Reinstall") { actions.startUsage(row) } }
        } else {
            let sub: String = {
                if running, let t = row.followQuitIn { return t < 0.5 ? "quitting…" : "quits in \(Int(t.rounded(.up))) s" }
                if running { return "running" }
                return follows && !row.activity.desktopOpen ? "starts with its window" : "stopped"
            }()
            chip(glyph: dockGlyph, title: "Dock icon", sub: sub, on: running, warn: false) {
                Toggle("", isOn: Binding(get: { running }, set: { $0 ? actions.startUsage(row) : actions.quitUsage(row) })).smallSwitch()
                    .help(row.followQuitIn != nil ? "It quits with its Claude window (profile settings ▸ Dock icon ▸ Runs)"
                          : running ? "Quit the Dock icon; its usage keeps being read and its Dock pin stays"
                          : follows ? "It starts when its Claude window opens; or start it now" : "Start it")
            }
        }
    }

    private func fix(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.pill(FaceTheme.led, compact: true)).fixedSize()
    }

    /// A recess in the card: a printed title, the state glowing like a display, and the switch (or a fix key).
    private func chip<C: View>(glyph: AnyView, title: String, sub: String, on: Bool, warn: Bool, @ViewBuilder trailing: () -> C) -> some View {
        let subColor: Color = warn ? (face.light ? .hex(0xa85f00) : .hex(0xffb24a)) : face.displayText
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Printed(text: title, size: 8.5)
                Text(sub).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).tracking(0.6).textCase(.uppercase)
                    .foregroundStyle(subColor.opacity(on || warn ? 1 : 0.5))
                    .shadow(color: face.displayGlow && (on || warn) ? subColor.opacity(0.6) : .clear, radius: 1.5)
                    .lineLimit(1).truncationMode(.tail)
                    .help(sub)
            }
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.leading, 10).padding(.trailing, 7)
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .fixedSize(horizontal: false, vertical: true)
        .faceWindow(radius: 6)
    }
}

/// The switch while cl_audit waits for a change it started; it takes no clicks.
/// Drawn as the switch key already where it goes, its LED pulsing like every switch's while it changes: green turning
/// on, red turning off, until the agent reports it done (`on` is where it's going).
struct BusySwitch: View {
    let on: Bool
    var body: some View {
        LEDSwitchKey(on: on, pulse: FaceTheme.changing(to: on)) {}
            .allowsHitTesting(false)
            .help("Working on it…")
        .accessibilityLabel("Working")
    }
}
