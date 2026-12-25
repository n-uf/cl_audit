// What the dashboard, the launcher and their keys know of the profiles: a profile as they draw it (AccountRow), the model that reads
// them again and follows a change under way, what their keys do (LauncherActions), the start of the agent, and the strip's one line.
// The views are audit_ui's (AccountCard.swift, LauncherPalette.swift, MainWindow.swift); Launcher.swift gives them these.

import AppKit
import audit_ui
import CLUI
import Combine
import ProfileCore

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
            l.stale = allOld || some.contains(l.id)
            if !l.stale, let m = paceMarks?.pace(for: l.id) { l.pace = LimitForecast(m) }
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
    /// The enabled profiles (ActiveProfiles): the cards, the launcher's rows, their ⌘1…9.
    @Published var rows: [AccountRow] = []
    /// There are profiles, and every one is disabled: said as that, with the way to Settings. The first one's id, whose page has the switch.
    @Published private(set) var allDisabled: String?
    /// Every profile's id in order, the disabled ones too: a move among the shown ones keeps the others' places (ProfileOrder.moving).
    var order: [String] = []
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
        let list = Store.load(), entries = ActiveProfiles.enabled(list)
        let chosen = filtered.indices.contains(selected) ? filtered[selected].id : nil
        order = list.map(\.id)
        let off = ActiveProfiles.allDisabled(list) ? list.first?.id : nil
        if allDisabled != off { allDisabled = off }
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
        // the chosen profile stays chosen wherever it stands now; disabled, the next enabled one is (one removed: whichever took its place)
        var at = min(selected, max(filtered.count - 1, 0))
        if let chosen, order.contains(chosen), case .profile(let next) = ActiveProfiles.pick(chosen, in: list),
           let i = filtered.firstIndex(where: { $0.id == next }) { at = i }
        if selected != at { selected = at }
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
    case allDisabled                                  // every profile is disabled: nothing is read, by choice

    static func of(_ model: LauncherModel, _ starter: AgentStarter) -> StripState {
        if model.allDisabled != nil { return .allDisabled }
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
    var words: (text: String, dim: String?, tone: StripWords.Tone, help: String) {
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
        case .allDisabled:
            return (ActiveProfiles.allDisabledTitle, nil, .normal, ActiveProfiles.allDisabledDetail)
        }
    }
}
