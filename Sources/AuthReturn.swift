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
// - `begin(_:)` writes it: every sign-in starts through ClaudeCLI.startLogin or SignInWindow.start, and each asks for it, so no
//   flow can forget.
// - `decide(_:)` is the one decision, for every kind of return (Event): a place to land on, or nothing (do what the app did
//   before). Pure over (event, pending, now, whether the login still runs): Checks/surfaces drives it for every row of
//   docs/auth-return.md.
// Pending while the login runs (never longer than `longest` from its start), then for `grace` after it ended. Cleared when the
// person deliberately goes elsewhere (the Dashboard from its own key or menu item, the launcher from its menu item, another page
// of the window), by a flow that is over for good, or when it expires.
// Never holds an address, a token or a path into a sign-in file: the folder, the profile's id and the page's ids only.

import Foundation
import ProfileCore

enum AuthReturn {
    /// The Accounts card of a profile's Settings page (its sign-in keys, the in-use box and the result lines): the scroll target.
    static let accountsCard = "accounts-card"

    /// After the sign-in ended: 2 minutes. The result lines stay 10 s ("Signed in.") or 90 s (anything else) in the box
    /// (SettingsModel.signInLineLife) and the agent confirms the account within seconds; a person back from the browser, or one
    /// who double-clicks the Dock icon twice, is well inside it, while a Dock click a few minutes later is a plain one.
    static let grace: TimeInterval = 120
    /// A sign-in that never reports its end is pending for at most this long from its start: the sign-in window's own timeout
    /// (10 minutes, SignInWindow.Timing.timeout) and the grace.
    static let longest: TimeInterval = 600 + grace
    /// Terminal and `claude auth login` take a few seconds to show: a login not seen running is no end before this (as
    /// SignInWindow.Timing.startGrace).
    static let startGrace: TimeInterval = 25

    // MARK: the place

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

    struct Pending: Codable, Equatable {
        var folder: String               // canonical
        var profile: String?             // the profile that owns the folder, when one does
        var place: Place
        var startedAt: Date
        var endedAt: Date?
    }

    enum Phase: Equatable { case none, waiting, ended }

    struct Look: Equatable {
        var phase: Phase
        var endedAt: Date?               // an end seen just now, to be kept
    }

    /// Where a pending return is. `loginRuns`: whether a sign-in still runs on the folder (nil: can't tell; read only when
    /// needed). Pure.
    static func look(_ p: Pending?, now: Date, loginRuns: () -> Bool?) -> Look {
        guard let p else { return Look(phase: .none) }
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
            return p.profile == profile ? Decision(place: p.place, clear: false, endedAt: l.endedAt) : Decision(place: nil, clear: false, endedAt: l.endedAt)
        case .reopen, .longPress, .activation, .completion, .launch:
            return Decision(place: p.place, clear: false, endedAt: l.endedAt)
        }
    }
}

// MARK: - the file

enum AuthReturnStore {
    static var url: URL { AppPlaces.folder.appendingPathComponent("auth-return.json") }

    static func load() -> AuthReturn.Pending? {
        guard let data = SafeRead.whole(url.path, max: 16 << 10) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(AuthReturn.Pending.self, from: data)
    }

    /// nil removes it.
    static func save(_ p: AuthReturn.Pending?) {
        guard let p else { try? FileManager.default.removeItem(at: url); return }
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(p) else { return }
        try? FileManager.default.createDirectory(at: AppPlaces.folder, withIntermediateDirectories: true)
        if (try? data.write(to: url, options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}

// MARK: - the app's side

extension AuthReturn {
    /// The settings app's window state (ManagerUI sets it); nil in a process with no window.
    nonisolated(unsafe) static var windowState: (() -> WindowState?)?

    /// The profile whose folder this is (by the saved profiles), for the page a sign-in started outside the window returns to.
    nonisolated(unsafe) static var ownerOf: (String) -> String? = { dir in
        FolderRules.configOwner(dir, among: Store.load())?.id
    }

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
        let post = { NotificationCenter.default.post(name: beganNote, object: s.profile) }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }

    /// Posted in this process when a sign-in began (the settings app starts to look at it).
    static let beganNote = Notification.Name("local.usage-n-uf.auth-return-began")

    /// One look at the pending return: a login that no longer runs ends it (the grace starts, `endedNote` is posted); one past
    /// its grace is cleared. The phase now. For the settings app's timer while a return is pending.
    @discardableResult
    static func observe(now: Date = Date()) -> Phase {
        let p = AuthReturnStore.load()
        let l = look(p, now: now, loginRuns: { p.flatMap { loginRuns(on: $0.folder) } })
        if let at = l.endedAt, let q = p { ended(folder: q.folder, now: at) }
        else if l.phase == .none, p != nil { clear() }
        return l.phase
    }

    /// The sign-in on this folder ended (its window ended, or the folder's account was seen): the grace starts, and this
    /// process is told (`endedNote`: the settings app shows the result on the page the sign-in left).
    static func ended(folder: String, now: Date = Date()) {
        guard var p = AuthReturnStore.load(), p.folder == FolderKey.canonical(folder), p.endedAt == nil else { return }
        p.endedAt = now
        AuthReturnStore.save(p)
        let post = { NotificationCenter.default.post(name: endedNote, object: p.profile) }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }

    /// Posted in this process when a pending return's sign-in ended (object: the profile id, if one owns the folder).
    static let endedNote = Notification.Name("local.usage-n-uf.auth-return-ended")

    static func clear() { if AuthReturnStore.load() != nil { AuthReturnStore.save(nil) } }

    /// Clears the pending return only when it is this folder's (a sign-in that was cancelled).
    static func clear(folder: String) {
        if let p = AuthReturnStore.load(), p.folder == FolderKey.canonical(folder) { AuthReturnStore.save(nil) }
    }

    /// The pending return as the file has it now.
    static var pending: Pending? { AuthReturnStore.load() }

    /// Whether a sign-in still runs on the folder, for `look`: the app's own window or a `claude auth login` of the kernel's table.
    static func loginRuns(on folder: String) -> Bool? {
        switch ClaudeCLI.loginState(on: folder) {
        case .runs: return true
        case .none: return false
        case .unknown: return nil
        }
    }

    /// The decision for an event, from the file as it is now; an end seen and an over pending return are kept in the file.
    static func decide(_ event: Event, now: Date = Date()) -> Decision {
        let p = AuthReturnStore.load()
        let d = decide(event, pending: p, now: now, loginRuns: { p.flatMap { loginRuns(on: $0.folder) } })
        if d.clear { clear() }
        else if let at = d.endedAt, var q = p { q.endedAt = at; AuthReturnStore.save(q) }
        return d
    }
}
