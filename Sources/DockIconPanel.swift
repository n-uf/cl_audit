// DockIconPanel: what a click on a profile's Dock icon shows and does. The Dock icon app itself (IconHost/, the AuditIconHost program) only
// draws the tile and hears the click: it holds no view of the app's, no program runner and no sign-in code. It tells the agent
// (IconAsk.command; an earlier build's app by DockTile.iconNote), which shows the usage panel or the details panel next to the pointer, and
// opens Claude, as the profile's settings say. No view here: the panels are Details.swift's.

import AddressPrivacy
import AppKit
import audit_ui
import ClaudeAuth
import Combine
import ProfileCore

/// One profile's Dock icon as the agent answers for it: its one value (ProfileShow) in the panel's words, and what the panel's keys do.
@preconcurrency @MainActor
final class DockIconPanel: NSObject {
    var entry: AccountEntry
    /// The profile as its record says it, through the one value (ProfileShow): the face and the panel draw this.
    var show: ProfileShow?
    /// Refresh now was asked: "Updating…" until the agent saves newer numbers (at most 15 s).
    var refreshAsked: Date?
    /// The panel is closed first where a key leads elsewhere, and drawn again when something it says changed.
    var close: () -> Void = {}
    var changed: () -> Void = {}
    private var privacyWatch: AnyCancellable?

    init(_ e: AccountEntry) { entry = e }

    var account: Account { Account(entry) }
    private var value: ProfileShow { show ?? ProfileShow.of(entry, raw: nil) }
    private var record: StatusRecord? { show?.record }

    /// The record read again.
    func load() { show = ProfileShow.load(entry); changed() }

    /// Show emails changed (here, or in another process: the module follows the change note): the value is made again at once,
    /// so an open panel's texts hold no address that was in them.
    func watchPrivacy() {
        privacyWatch = AddressPrivacy.shared.$blur.dropFirst().removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.load() }
    }

    var refreshing: Bool {
        guard let t = refreshAsked else { return false }
        return Date().timeIntervalSince(t) < 15 && (record?.updatedAt ?? .distantPast) < t
    }
    /// Why the numbers aren't fresh, in words: the agent not running comes first.
    var problem: String? {
        Agent.isAlive(Agent.readMark()) ? record?.problem : "Not updating. The cl_audit agent isn't running. Open cl_audit to start it."
    }

    /// The face, from the one value (TileModel.face: the Dock tile plug-in and the Dock icon app draw the same).
    func model() -> TileModel { TileModel.face(entry, value, windowOpen: DockTile.windowOpen(entry.id)) }

    func detailsInfo() -> DetailsInfo {
        var icon = model(); icon.warn = false
        // all from the one value (the split: its short line and short key, the panel's width being fixed)
        return DetailsInfo.of(value, name: account.name, icon: Painter.image(icon, pixels: 128), problem: problem, refreshing: refreshing)
    }

    func detailsActions() -> DetailsActions {
        DetailsActions(
            openClaude: { [weak self] in self?.openClaude() },
            refresh: { [weak self] in self?.refresh() },
            settings: { [id = entry.id] in Installer.openSettings(account: id) },
            logIn: { [weak self] in self?.logIn() },
            dashboard: { Installer.openDashboard() },
            weekReset: { [weak self] in if let e = self?.entry { WeekReset.open(e) } })
    }

    /// A sign-in of this profile is waited for (started from its Dock icon, the menu bar, its menu or the Dashboard, its Terminal
    /// still open, within 2 minutes of the start): a click on its icon lands on the place the sign-in left (cl_audit's window),
    /// not on the usage panel or the details. Once that Terminal login was closed, or the 2 minutes are over, a plain click shows
    /// the usage peek again (AuthReturn, `.profileIcon`). True when it answered the click. `front`: the Dock icon's app, which the click
    /// brought in front and which hands over to what opens (Handover).
    func answerSignInPending(inPlaceOf front: NSRunningApplication? = nil) -> Bool {
        guard AuthReturn.decide(.profileIcon(profile: entry.id)).place != nil else { return false }
        close()
        Installer.openAuthReturn(profile: entry.id, inPlaceOf: front)
        return true
    }

    /// `front`: as above, for a click on the icon; none for a key of the panel, which is this app's own.
    func openClaude(inPlaceOf front: NSRunningApplication? = nil) { Launcher.openClaude(account, inPlaceOf: front) }

    /// Asks for this profile's numbers now; the panel says "Updating…" until they are saved.
    private func refresh() {
        refreshAsked = Date()
        DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: entry.id, userInfo: nil, deliverImmediately: true)
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.5) { [weak self] in self?.changed() }
    }

    private func logIn() {
        // the profile's one folder; a folder that is gone is said, never made again (ClaudeLogin.logIn).
        // The split: Claude Code logs in to the Claude app's account (ProfileShow.loginAddress)
        ClaudeLogin.logIn(account, email: show.map { $0.loginAddress } ?? record?.expectedEmail)
    }
}

/// The agent's answers to every Dock icon app: one panel at a time, whichever profile's.
@preconcurrency @MainActor
final class DockIconPanels {
    private let details = DetailsController()
    private(set) var shown: DockIconPanel?
    /// The notices heard, for as long as this is there.
    private final class Observers {
        private var tokens: [NSObjectProtocol] = []
        func append(_ token: NSObjectProtocol) { tokens.append(token) }
        deinit { tokens.forEach { DistributedNotificationCenter.default().removeObserver($0) } }
    }
    private let observers = Observers()
    private let away: () -> Bool
    private let iconApp: (AccountEntry) -> NSRunningApplication?

    /// `away`: nothing is shown or opened now (cl_audit is in the Trash). `iconApp`: a profile's Dock icon app while it runs.
    init(away: @escaping () -> Bool, iconApp: @escaping (AccountEntry) -> NSRunningApplication? = Installer.iconApp) {
        self.away = away
        self.iconApp = iconApp
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: DockTile.iconNote, object: nil, queue: .main) { [weak self] note in
            guard let (ask, id) = IconAsk.parse(note.object) else { return }
            MainActor.assumeIsolated { _ = self?.handle(ask, id) }
        })
        observers.append(center.addObserver(forName: Store.statusChanged, object: nil, queue: .main) { [weak self] note in
            let id = note.object as? String
            MainActor.assumeIsolated {
                guard let shown = self?.shown, id == shown.entry.id else { return }
                shown.load()
            }
        })
        observers.append(center.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let shown = self.shown else { return }
                guard let all = Store.loadChecked() else { return }          // (a list that can't be read removes nobody)
                // (removed, or disabled)
                guard let e = all.first(where: { $0.id == shown.entry.id }), e.enabled else { self.forget(); return }
                shown.entry = e; shown.load()
            }
        })
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated { self.tick() }
        }
    }

    /// An open panel's ages move on; with none open there is nothing to read.
    func tick() { if details.isShown { shown?.load() } }

    /// The profile shown is gone: its panels go with it.
    private func forget() {
        details.endPeek()
        if details.isShown { details.close() }
        shown = nil
    }

    /// What a Dock icon was asked, by its app's command (AgentDelegate.answer) or by its notice (DockTile.iconNote). True: it is shown right
    /// after this returns, not within it, as the icon's app waits only for the word that it will be. False: nothing is, as the agent is
    /// away or no profile of that id has a Dock icon.
    @discardableResult
    func handle(_ ask: IconAsk, _ id: String) -> Bool {
        guard !away(), let e = Self.withIcon(id) else { return false }
        DispatchQueue.main.async { [weak self] in self?.answer(ask, e) }
        return true
    }

    /// The profile of that id, when it has a Dock icon (an ask for any other shows nothing).
    static func withIcon(_ id: String) -> AccountEntry? { Store.loadChecked()?.first { $0.id == id && $0.runs.dockIcon } }

    private func answer(_ ask: IconAsk, _ e: AccountEntry) {
        let id = e.id
        // (the agent has no Dock icon either way; one that may not be active can't show a panel that takes the keyboard)
        if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.accessory) }
        if shown?.entry.id != id { details.endPeek(); if details.isShown { details.close() } }
        let p = shown?.entry.id == id ? shown! : DockIconPanel(e)
        p.entry = e
        p.close = { [weak self] in self?.details.endPeek() }
        p.changed = { [weak self, weak p] in
            guard let self, let p, self.shown === p, self.details.isShown else { return }
            self.details.update(p.detailsInfo(), p.detailsActions())
        }
        shown = p
        p.load(); p.watchPrivacy()
        // the click brought the icon's app in front, not this one: what opens now comes in its place (IconHost has handed over)
        let front = iconApp(e)
        if ask != .hold, p.answerSignInPending(inPlaceOf: front) { return }
        switch ask {
        case .details:
            details.endPeek()
            details.open(p.detailsInfo(), p.detailsActions())
        case .hold: details.openBesideDockMenu(p.detailsInfo(), p.detailsActions())
        case .click:
            // Usage shows for ▸ none: Claude at once, no usage first. Open Claude off, or no Claude window: the usage alone
            if e.dockClickOpensAtOnce { p.openClaude(inPlaceOf: front); return }
            details.peek(p.detailsInfo(), seconds: e.peekShown)
            if e.dockClickOpensWindow { p.openClaude(inPlaceOf: front) }
        }
    }
}

#if CL_AUDIT_CHECKS
extension DockIconPanel {
    /// The icon's own menu (right-click), as its app draws it (IconHost/IconHost.swift): the same rows of the same profile.
    func profileMenu() -> NSMenu {
        let p = entry.pluginProfile
        return DockTileMenu.menu(DockTileMenu.dockRows(p, windowOpen: DockTile.windowOpen(p.id), appRunning: true), light: TileColor.lamp(p.ownColor).color,
                                 target: self, action: #selector(NSObject.doesNotRecognizeSelector(_:)))
    }
}
#endif
