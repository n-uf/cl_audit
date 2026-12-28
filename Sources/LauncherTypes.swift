// What the dashboard, the launcher and the pages beside them pass around: a profile as they draw it (AccountRow, with its Dock icon's state
// and the change under way on its card), a card's limits, and the start of the agent (AgentStarter). The model that reads the rows again is
// LauncherModel.swift's; nothing here knows it.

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
    @preconcurrency @MainActor var line: String? { show.lineWords(short: false) }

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

/// Starts the cl_audit agent from the cl_audit window: when the window opens, and whenever the agent's mark has been
/// silent for 90 s. There's no Start key: after three starts that didn't bring it up the display turns red, and the
/// refresh key tries again.
@preconcurrency @MainActor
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
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
    }

    private var lastTry = Date.distantPast

    /// Silent for 90 s (not alive): start it; after three failed starts, once a minute.
    func check() {
        guard !suspended, !starting, !Agent.isAlive(Agent.readMark()) else { return }
        guard failures < 3 || Date().timeIntervalSince(lastTry) >= 60 else { return }
        start(reason: "silent")
    }

    /// Registers or restarts the agent (Agent.ensureRunning, off the main thread), then `then`.
    @preconcurrency func start(reason: String, then: (@MainActor @Sendable () -> Void)? = nil) {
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
    @preconcurrency func startNow(then: (@MainActor @Sendable () -> Void)? = nil) {
        guard !starting else { return }
        starting = true
        DispatchQueue.global(qos: .userInitiated).async {
            Agent.restart()
            let ok = Agent.waitForMark(build: Agent.readMark()?.build ?? "")
            DispatchQueue.main.async { self.starting = false; if !ok { self.failures += 1 }; then?() }
        }
    }
}
