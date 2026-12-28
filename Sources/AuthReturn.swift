// AuthReturn: where a sign-in was started from, and where cl_audit lands when the person comes back to it.
//
// A sign-in opens Terminal and, from there, the browser. The person leaves cl_audit; when they come back (a Dock click, a
// double-click, ⌘-Tab, the browser handing control back, the sign-in ending on its own, the menu bar) cl_audit must show the
// page and card they left, with the sign-in's result there, never the launcher palette or the Dashboard (a Dock click opens
// the palette, a second click in front opens the Dashboard).
//
// One pending return, in one place:
// - `Pending`: the folder signed in, the profile that owns it, the `Place` it started from, when it started and (once seen) when
//   it ended. One file (auth-return.json in the agent's folder), because a sign-in is started by the settings app, a profile's
//   Dock icon app or the agent, and the first two answer a Dock click. The newest sign-in replaces an older one.
// - `begin(_:)` writes it: every sign-in starts through ClaudeLogin.startLogin or SignInWindow.start, and each asks for it, so no
//   flow can forget.
// - `decide(_:)` is the one decision, for every kind of return (Event): a place to land on, or nothing (do what the app did
//   before). Pure over (event, pending, now, whether the login still runs): Checks/surfaces drives it for every row of
//   docs/auth-return.md.
// Pending while the login runs (never longer than `longest` from its start), then for `grace` after it ended. Cleared when the
// person deliberately goes elsewhere (the Dashboard from its own key or menu item, the launcher from its menu item, another page
// of the window), by a flow that is over for good, or when it expires.
// Never holds an address, a token or a path into a sign-in file: the folder, the profile's id and the page's ids only.

import Foundation
import os
import ProfileCore

/// The one pending return, as its file has it.
struct AuthReturnPending: Codable, Equatable {
    var folder: String               // canonical
    var profile: String?             // the profile that owns the folder, when one does
    var place: Place
    var startedAt: Date
    var endedAt: Date?

    /// The Accounts card of a profile's Settings page (its sign-in keys, the in-use box and the result lines): the scroll target.
    static let accountsCard = "accounts-card"

    enum Page: String, Codable { case settings, dashboard }

    /// A page and card of cl_audit's window. `selection`: Settings' own id for the page (a profile's id, or SettingsModel's
    /// first-run, new-profile, default-profile and Switch ids); `switching`: the Switch page's key; `section`: the card to scroll to.
    struct Place: Codable, Equatable {
        var page: Page
        var selection: String?
        var switching: String?
        var section: String?

        init(page: Page, selection: String? = nil, switching: String? = nil, section: String? = nil) {
            self.page = page; self.selection = selection; self.switching = switching; self.section = section
        }
        /// Settings ▸ the profile ▸ Accounts card.
        static func accounts(of profile: String?) -> Place {
            profile.map { Place(page: .settings, selection: $0, section: accountsCard) } ?? Place(page: .settings)
        }
    }
}

enum AuthReturn {
    /// What the file holds (AuthReturnStore reads and writes that alone), under the names the rest of the app says it by.
    typealias Pending = AuthReturnPending
    typealias Page = AuthReturnPending.Page
    typealias Place = AuthReturnPending.Place
    static let accountsCard = AuthReturnPending.accountsCard

    /// After the sign-in ended: 2 minutes. The result lines stay 10 s ("Signed in.") or 90 s (anything else) in the box
    /// (SignInLine.life) and the agent confirms the account within seconds; a person back from the browser, or one
    /// who double-clicks the Dock icon twice, is well inside it, while a Dock click a few minutes later is a plain one.
    static let grace: TimeInterval = 120
    /// A sign-in that never reports its end is pending for at most this long from its start: the sign-in window's own timeout
    /// (10 minutes, SignInWindow.Timing.timeout) and the grace.
    static let longest: TimeInterval = 600 + grace
    /// Terminal and `claude auth login` take a few seconds to show: a login not seen running is no end before this (as
    /// SignInWindow.Timing.startGrace).
    static let startGrace: TimeInterval = 25
    /// A start or end date more than this far ahead of the clock is no date this Mac made: the file is expired.
    static let skew: TimeInterval = 60

    // MARK: the place

    /// Where a sign-in is started from.
    enum Origin: Equatable {
        /// A flow of the settings window (a Settings sign-in key, New profile, first run, the default profile, the switch): the
        /// page the window shows.
        case window
        /// The launcher palette, the menu bar, a profile's Dock icon (its details panel or menu): no page of its own to return to;
        /// the profile's Accounts card shows the result.
        case outside
        /// A key on a Dashboard card: the Dashboard.
        case dashboard
    }

    /// What the settings window shows when a sign-in starts (nil in a process with no window: the Dock icons, the agent).
    struct WindowState: Equatable {
        var page: Page?                  // nil: the window isn't open
        var selection: String?
        var switching: String?
        var selectionIsProfile: Bool
    }

    /// The place a sign-in starts from. Pure.
    static func place(origin: Origin, window: WindowState?, profile: String?) -> Place {
        switch origin {
        case .dashboard:
            return Place(page: .dashboard)
        case .window:
            if let w = window, w.page == .settings, let s = w.selection {
                return Place(page: .settings, selection: s, switching: w.switching, section: w.selectionIsProfile ? accountsCard : nil)
            }
            return .accounts(of: profile)
        case .outside:
            return .accounts(of: profile)
        }
    }

    // MARK: pending

    enum Phase: Equatable { case none, waiting, ended }

    struct Look: Equatable {
        var phase: Phase
        var endedAt: Date?               // an end seen just now, to be kept
    }

    /// Where a pending return is. `loginRuns`: whether a sign-in still runs on the folder (nil: can't tell; read only when
    /// needed). Pure.
    static func look(_ p: Pending?, now: Date, loginRuns: () -> Bool?) -> Look {
        guard let p else { return Look(phase: .none) }
        // a file dated ahead of this clock (a wrong date, a restored copy) would wait until the clock caught up: it is expired
        if p.startedAt.timeIntervalSince(now) > skew || (p.endedAt.map { $0.timeIntervalSince(now) > skew } ?? false) { return Look(phase: .none) }
        let age = max(0, now.timeIntervalSince(p.startedAt))
        if let end = p.endedAt {
            return Look(phase: age <= longest && now.timeIntervalSince(end) <= grace ? .ended : .none)
        }
        if age > longest { return Look(phase: .none) }
        if age > startGrace, loginRuns() == false { return Look(phase: .ended, endedAt: now) }
        return Look(phase: .waiting)
    }

    // MARK: returns

    /// Every way the person or the system comes back to cl_audit, or goes elsewhere in it.
    enum Event: Equatable {
        /// A click on cl_audit's Dock icon (a double-click is a second one with the window in front).
        case reopen(wasInFront: Bool)
        /// Press-and-hold on cl_audit's Dock icon.
        case longPress
        /// cl_audit became the active app (⌘-Tab, the browser or Terminal handing control back, a click on its window).
        case activation
        /// The sign-in ended, or the agent saw the folder's account.
        case completion
        /// cl_audit was started (a Dock click while it wasn't running, a login item).
        case launch
        /// "Settings…" (menu bar, a Dock icon's menu, ⌘,): `profile` and `section` when it names a page.
        case menuSettings(profile: String?, section: String?)
        /// A click on a profile's own Dock icon (the Dock icon app answers it).
        case profileIcon(profile: String)
        /// The person goes elsewhere on purpose: the Dashboard from its own key, menu item or ⌘0, the launcher from its menu
        /// item, another page of the window, the Capacity widget's link.
        case deliberate
    }

    struct Decision: Equatable {
        var place: Place?                // land here; nil: do what the app did before
        var clear: Bool                  // the pending return is over (deliberate, or expired)
        var endedAt: Date?               // an end seen just now
    }

    /// The one rule. Pure.
    static func decide(_ event: Event, pending: Pending?, now: Date, loginRuns: () -> Bool?) -> Decision {
        let l = look(pending, now: now, loginRuns: loginRuns)
        guard let p = pending, l.phase != .none else { return Decision(place: nil, clear: pending != nil, endedAt: nil) }
        switch event {
        case .deliberate:
            return Decision(place: nil, clear: true, endedAt: nil)
        case .menuSettings(let profile, let section):
            // the page the sign-in left (or no page named): there; another profile's or another card: that is the choice
            let same = (profile == nil && section == nil) || (profile == p.place.selection && (section == nil || section == p.place.section))
            return same ? Decision(place: p.place, clear: false, endedAt: l.endedAt) : Decision(place: nil, clear: true, endedAt: nil)
        case .profileIcon(let profile):
            // The profile's own Dock icon lands on the place only while its sign-in is waited for, and only for the first `grace`
            // of it: a login left running in Terminal, or one that ended (its window closed), is no reason to hide the usage peek,
            // which a plain click shows again. (cl_audit's own icon keeps landing for the whole of it: it has no peek to hide.)
            let waiting = l.phase == .waiting && now.timeIntervalSince(p.startedAt) <= grace
            return p.profile == profile && waiting ? Decision(place: p.place, clear: false, endedAt: l.endedAt) : Decision(place: nil, clear: false, endedAt: l.endedAt)
        case .reopen, .longPress, .activation, .completion, .launch:
            return Decision(place: p.place, clear: false, endedAt: l.endedAt)
        }
    }
}

// MARK: - the file

enum AuthReturnStore {
    static var url: URL { AppPlaces.folder.appendingPathComponent("auth-return.json") }

    static func load() -> AuthReturnPending? {
        guard let data = SafeRead.whole(url.path, max: 16 << 10) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(AuthReturnPending.self, from: data)
    }

    /// Something is at the name (a file that doesn't decode too).
    static var exists: Bool { var st = stat(); return lstat(url.path, &st) == 0 }

    /// A new sign-in's pending return, over whatever is there (the newest sign-in wins).
    static func save(_ p: AuthReturnPending) { write(p) }

    /// Takes the file away, whatever it holds (a garbled one too).
    static func remove() { try? FileManager.default.removeItem(at: url) }

    /// Changes the file only while it is still `old`'s sign-in (same folder, same start): another process may have begun a new
    /// one since `old` was read, and that one is never overwritten or deleted. nil removes it. True when it was changed.
    @discardableResult
    static func replace(_ old: AuthReturnPending, with new: AuthReturnPending?) -> Bool {
        guard let now = load(), now.folder == old.folder, now.startedAt == old.startedAt else { return false }
        if let new { write(new) } else { remove() }
        return true
    }

    /// Written whole under a private temp name made owner only from the start (never a link, never over a file), then renamed over
    /// the real name: a reader sees the old file or the new one, never half.
    private static func write(_ p: AuthReturnPending) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(p) else { return }
        try? FileManager.default.createDirectory(at: AppPlaces.folder, withIntermediateDirectories: true)
        // (a name of its own per write: two writes of one process, from two queues, never share a temp file)
        let temp = AppPlaces.folder.appendingPathComponent(".auth-return.\(getpid()).\(UUID().uuidString).tmp").path
        unlink(temp)                                    // (one a crashed process of this number left)
        let fd = CreateOnly.open(temp, mode: 0o600)
        guard fd >= 0 else { return }
        let whole = CreateOnly.writeAll(fd, data)
        close(fd)
        if !whole || rename(temp, url.path) != 0 { unlink(temp) }
    }
}

// MARK: - the app's side

extension AuthReturn {
    /// The settings app's window state (ManagerUI sets it); nil in a process with no window. The lock guards only which reading is
    /// used; the reading itself runs outside it, and one replaced is let go of outside it too.
    static var windowState: (() -> WindowState?)? {
        get { windowReader.withLockUnchecked { $0 } }
        set {
            let old = windowReader.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}
        }
    }
    private static let windowReader = OSAllocatedUnfairLock<(() -> WindowState?)?>(uncheckedState: nil)

    /// The profile whose folder this is (by the saved profiles), for the page a sign-in started outside the window returns to.
    /// Guarded as `windowState` is.
    static var ownerOf: (String) -> String? {
        get { ownerFinder.withLockUnchecked { $0 } }
        set {
            let old = ownerFinder.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}
        }
    }
    private static let ownerFinder = OSAllocatedUnfairLock<(String) -> String?>(uncheckedState: { dir in
        FolderRules.configOwner(dir, among: Store.load())?.id
    })

    /// What a start leaves: made on the thread that starts the sign-in (the window state is the main thread's).
    struct Start {
        var folder: String
        var profile: String?
        var place: Place
    }

    static func start(folder: String, origin: Origin) -> Start {
        let key = FolderKey.canonical(folder)
        let profile = ownerOf(folder)
        return Start(folder: key, profile: profile, place: place(origin: origin, window: windowState?(), profile: profile))
    }

    /// A sign-in started (Terminal opened, or its window): the newest replaces any earlier.
    static func begin(_ s: Start, now: Date = Date()) {
        AuthReturnStore.save(Pending(folder: s.folder, profile: s.profile, place: s.place, startedAt: now, endedAt: nil))
        tell(beganNote, s.profile)
    }

    /// Posts a note of this process on the main thread: at once there, else in its turn.
    private static func tell(_ note: Notification.Name, _ profile: String?) {
        let post: @Sendable () -> Void = { NotificationCenter.default.post(name: note, object: profile) }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async { post() } }
    }

    /// Posted in this process when a sign-in began (the settings app starts to look at it).
    static let beganNote = Notification.Name("local.usage-n-uf.auth-return-began")

    /// One look at the pending return: a login that no longer runs ends it (the grace starts, `endedNote` is posted); one past
    /// its grace is cleared. The phase now. For the settings app's timer while a return is pending.
    @discardableResult
    static func observe(now: Date = Date()) -> Phase {
        let p = AuthReturnStore.load()
        let l = look(p, now: now, loginRuns: { p.flatMap { loginRuns(on: $0.folder) } })
        if let at = l.endedAt, let q = p { ended(folder: q.folder, startedAt: q.startedAt, now: at) }
        else if l.phase == .none {
            if let p { AuthReturnStore.replace(p, with: nil) } else if AuthReturnStore.exists { AuthReturnStore.remove() }
        }
        return l.phase
    }

    /// The sign-in on this folder ended (its window ended, or the folder's account was seen): the grace starts, and this
    /// process is told (`endedNote`: the settings app shows the result on the page the sign-in left).
    /// `startedAt`: the sign-in that was seen ending (a look that read the file earlier); none: whichever is pending on the folder.
    static func ended(folder: String, startedAt: Date? = nil, now: Date = Date()) {
        guard let old = AuthReturnStore.load(), old.folder == FolderKey.canonical(folder), old.endedAt == nil,
              startedAt.map({ $0 == old.startedAt }) ?? true else { return }
        var p = old
        p.endedAt = now
        guard AuthReturnStore.replace(old, with: p) else { return }          // (another process began a new one meanwhile: it stays)
        tell(endedNote, p.profile)
    }

    /// Posted in this process when a pending return's sign-in ended (object: the profile id, if one owns the folder).
    static let endedNote = Notification.Name("local.usage-n-uf.auth-return-ended")

    /// Over, by the person's choice: whatever is there goes, a garbled file too.
    static func clear() { if AuthReturnStore.exists { AuthReturnStore.remove() } }

    /// Clears the pending return only when it is this folder's (a sign-in that was cancelled); a file that doesn't decode goes too.
    static func clear(folder: String) {
        guard let p = AuthReturnStore.load() else { if AuthReturnStore.exists { AuthReturnStore.remove() }; return }
        if p.folder == FolderKey.canonical(folder) { AuthReturnStore.replace(p, with: nil) }
    }

    /// The pending return as the file has it now.
    static var pending: Pending? { AuthReturnStore.load() }

    /// Whether this process's sign-in window runs on a folder, as SignInWindow hands it over with each window it starts (nil: this
    /// process never started one, so none runs).
    private static let windowRuns = OSAllocatedUnfairLock<(@Sendable (String) -> Bool)?>(initialState: nil)
    static func followWindow(_ runs: @escaping @Sendable (String) -> Bool) { windowRuns.withLock { $0 = runs } }

    /// Whether a sign-in still runs on the folder, for `look`: the app's own window or a `claude auth login` of the kernel's table.
    static func loginRuns(on folder: String) -> Bool? {
        // (asked outside the lock: the window takes its own)
        if let window = windowRuns.withLock({ $0 }), window(folder) { return true }
        switch ClaudeCLI.processLoginState(on: folder) {
        case .runs: return true
        case .none: return false
        case .unknown: return nil
        }
    }

    /// The decision for an event, from the file as it is now; an end seen and an over pending return are kept in the file.
    static func decide(_ event: Event, now: Date = Date()) -> Decision {
        let p = AuthReturnStore.load()
        let d = decide(event, pending: p, now: now, loginRuns: { p.flatMap { loginRuns(on: $0.folder) } })
        // (only the sign-in that was read: one another process began meanwhile is left alone)
        if let p {
            if d.clear { AuthReturnStore.replace(p, with: nil) }
            else if let at = d.endedAt { var q = p; q.endedAt = at; AuthReturnStore.replace(p, with: q) }
        } else if AuthReturnStore.exists { AuthReturnStore.remove() }          // a file that doesn't decode
        return d
    }
}
