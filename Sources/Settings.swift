// Settings: the Settings page of the cl_audit window. Accounts across the top; the selected account's
// settings in three columns of compact cards. Changes are saved as you make them; only a new name or
// label, or adding and removing accounts, needs Apply (that installs, renames or removes icon apps).

import AddressPrivacy
import AppKit
import ClaudeAuth
import Combine
import ProfileCore
import SwiftUI

final class SettingsModel: ObservableObject {
    @Published var accounts: [AccountEntry] { didSet { scheduleSave() } }
    @Published var selection: String? {
        didSet {
            guard oldValue != selection else { return }
            if note != nil { hideNote() }
            unsaved = nil            // why another profile's name or label wasn't saved
        }
    }
    static let dashboardID = "__dashboard__"
    /// A section of the selected profile's page to scroll to once it is drawn (a link's: SettingsLink.section, the view's
    /// id); cleared once scrolled.
    @Published var scrollTo: String?
    @Published var message = ""
    @Published var tick = 0                 // bumped every few seconds so icon status re-reads
    private(set) var saved: [AccountEntry]
    var configFolders: [FolderChoice] { Detect.configFolders() }
    var dataFolders: [FolderChoice] { Detect.desktopDataFolders() }
    // MARK: Claude Code on this Mac (ClaudeLocator.swift)

    /// The `claude` found (nil: none yet, see `claudeLooked`). The first value is only 26.11.1's own places (no process
    /// run, never the Claude app's copy); the full look (login shell, Volta, nvm, npm, the app's copy) follows off the
    /// main thread and replaces it. Looked for again when the window comes to the front, on "Check again", before a
    /// sign-in and, only while the first-run page or an "isn't installed" note is on screen, every few seconds (backing
    /// off to a minute).
    @Published private(set) var claude: ClaudeFound? = ClaudeLocator.find(quick: true)
    /// Its version, once `claude --version` has answered.
    @Published private(set) var claudeVersion: String?
    /// A full look (shell and npm too) has finished at least once since the window opened: until then nil only means
    /// "not known yet", never "not installed".
    @Published private(set) var claudeLooked = false
    /// The install help (a sheet, or the first-run page's step 1) is asked for.
    @Published var installHelp = false
    var claudePath: String? { claude?.path }
    /// A full look is done and found nothing: the only state in which cl_audit says Claude Code isn't installed.
    var claudeKnownMissing: Bool { claude == nil && claudeLooked }
    private var claudeBusy = false
    private var claudeAt = Date.distantPast
    private var claudeMisses = 0
    /// Looks again at most this often unless asked to.
    static let claudeEvery: TimeInterval = 3
    /// "Isn't installed" notes on screen right now (ClaudeMissingLine counts itself in and out), and whether the window
    /// shows Settings (set by the window): the periodic look runs only while one of them is up.
    var claudeNotes = 0
    var windowShowsSettings: () -> Bool = { false }         // (no window shown yet: nothing on screen; showMain sets the real one)

    /// Looks for `claude` off the main thread (throttled unless `force`) and publishes what it finds. The version comes
    /// with it, from `claude --version`, when the program is new.
    func detectClaude(force: Bool = false, then done: (() -> Void)? = nil) {
        guard !claudeBusy, force || Date().timeIntervalSince(claudeAt) >= Self.claudeEvery else { return }
        claudeBusy = true; claudeAt = Date()
        if force { claudeMisses = 0 }
        let had = (claude, claudeVersion)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = ClaudeLocator.find()
            let version: String? = found.flatMap { f in f == had.0 && had.1 != nil ? had.1 : ClaudeLocator.version(of: f.path) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.claudeBusy = false
                if self.claude != found { self.claude = found }
                if self.claudeVersion != version { self.claudeVersion = version }
                if !self.claudeLooked { self.claudeLooked = true }
                if found == nil || found?.fromApp == true { self.claudeMisses += 1 } else { self.claudeMisses = 0 }
                done?()
            }
        }
    }

    /// Right before a sign-in: the `claude` already found, if it is still there. Otherwise 26.11.1's own places (file
    /// lookups only) and a full look off the main thread; never the Claude app's copy from a quick look, and never a
    /// guess before the full look is done. The app's copy found by a full look yields to a real install as soon as one
    /// shows in 26.11.1's places.
    func claudeNow() -> String? {
        if let c = claude, ClaudeLocator.isExecutable(c.path) {
            guard c.fromApp, let real = ClaudeLocator.find(quick: true) else { return c.path }
            claude = real; claudeVersion = nil
            detectClaude(force: true)
            return real.path
        }
        let f = ClaudeLocator.find(quick: true)
        if claude != f { claude = f }
        detectClaude(force: true)             // the full look follows (login shell, Volta, nvm, npm, the app's copy)
        return f?.path
    }

    /// A sign-in action's `claude`: nil says why. Before the first full look is done it says it is still looking; once it
    /// is, "isn't installed" with the install help (a sheet; on the first-run page its step 1).
    func requireClaude() -> String? {
        if let p = claudeNow() { return p }
        message = noClaudeWhy
        if claudeLooked { showInstallHelp() }
        return nil
    }

    /// Why there is no `claude` to sign in with, in a line: still looking, or not installed (with its Install…).
    var noClaudeWhy: String { claudeLooked ? ClaudeInstall.missingInstall : "Still looking for Claude Code… try again in a moment" }

    func showInstallHelp() { if selection != Self.firstRunID { installHelp = true } }

    /// Every few seconds (the timer): a `claude` that went away is dropped. Looking again, while it is missing (or only
    /// the Claude app's copy and the first-run page is up), runs only while the first-run page, an "isn't installed" note
    /// or the install help is on screen in a shown window, and backs off: 3 s, 6, 12, 24, 48, then once a minute.
    func watchClaude() {
        if let c = claude, !ClaudeLocator.isExecutable(c.path) { claude = ClaudeLocator.find(quick: true); claudeVersion = nil }
        let wanted = claude == nil || (claude?.fromApp == true && isFirstRun)
        let onScreen = (isFirstRun && selection == Self.firstRunID) || claudeNotes > 0 || installHelp
        guard wanted, onScreen, windowShowsSettings() else { claudeMisses = 0; return }
        let wait = min(60, Self.claudeEvery * pow(2, Double(claudeMisses)))
        guard Date().timeIntervalSince(claudeAt) >= wait else { return }
        detectClaude()
    }
    private var timer: Timer?
    private var saveWork: DispatchWorkItem?

    /// "What this does now", after a change to a setting without a picture of its own.
    @Published var note: SettingNote?
    private var noteHide: DispatchWorkItem?
    private var noteHovered = false
    private var emailsWatch: AnyCancellable?
    private var storeWatch: NSObjectProtocol?

    /// The file as saved elsewhere, with this window's own unsaved changes kept on top.
    func takeInOutsideChanges() {
        let fresh = Store.load()
        guard !fresh.isEmpty, fresh != saved else { return }     // our own save, or nothing new
        let merged = Self.merge(base: saved, local: accounts, remote: fresh)
        saved = fresh
        if merged != accounts { accounts = merged; refreshFirstRun() }
        if !isValid(selection) { selection = homeSelection }
    }

    /// Three-way merge by profile id: the file now (`remote`) plus what changed here (`local`) since the last load
    /// or save (`base`): edited or added here wins, removed here stays removed, everything else is as in the file.
    /// Order: this window's, then profiles added elsewhere.
    static func merge(base: [AccountEntry], local: [AccountEntry], remote: [AccountEntry]) -> [AccountEntry] {
        let baseByID = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localIDs = Set(local.map(\.id))
        var out: [AccountEntry] = []
        for e in local {
            if let b = baseByID[e.id], b == e {
                if let r = remoteByID[e.id] { out.append(r) }        // untouched here: the file's version, or gone
            } else if let b = baseByID[e.id], let r = remoteByID[e.id], b.iconHidden == e.iconHidden, r.iconHidden != b.iconHidden {
                var m = e; m.iconHidden = r.iconHidden; out.append(m) // edited here, but Usage in the Dock changed there
            } else {                                                  // (the agent recording a Dock icon dragged out)
                out.append(e)                                         // edited or added here
            }
        }
        for r in remote where !localIDs.contains(r.id) && baseByID[r.id] == nil { out.append(r) }   // added elsewhere
        return out
    }

    /// Saves this window's changes merged into the file as it is now (never an older copy over newer changes).
    private func saveMerged() throws {
        let merged = try Store.edit { remote in Self.merge(base: saved, local: accounts, remote: remote) }
        saved = merged
        if merged != accounts { accounts = merged }
    }

    func showNote(_ n: SettingNote) {
        withAnimation(.easeOut(duration: 0.18)) { note = n }
        scheduleNoteHide()
    }
    func hideNote() {
        noteHide?.cancel()
        withAnimation(.easeIn(duration: 0.15)) { note = nil }
    }
    func hoverNote(_ on: Bool) {
        noteHovered = on
        if on { noteHide?.cancel() } else { scheduleNoteHide() }
    }
    private func scheduleNoteHide() {
        noteHide?.cancel()
        guard !noteHovered else { return }
        let w = DispatchWorkItem { [weak self] in self?.hideNote() }
        noteHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    init() {
        saved = Store.load()
        // No profiles is no profile: a fresh install gets the first-run page (FirstRun.swift), not an automatic "main"
        accounts = saved
        isFirstRun = FirstRun.needed(saved)          // decided here and at the events below, not on every redraw
        selection = isFirstRun ? Self.firstRunID : Self.dashboardID
        firstRun.color = TileColor.accents.first ?? .purple
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tick += 1
            self.noteAccounts()
            self.followFirstRun()
            self.watchClaude()
            if Self.followsDock { self.resolveWithoutAgent(); self.signInFiles?.watch(self.accounts) }
        }
        if Self.followsDock {
            detectClaude(force: true)
            // a sign-in changed in Terminal or the Claude app: followed within a second (SignInFiles)
            signInFiles = SignInFiles(onChange: { [weak self] in self?.tick += 1; self?.noteAccounts(); self?.resolveWithoutAgent() })
            signInFiles?.watch(accounts)
            discoverAccounts()
        }
        // after the change, not inside it: an animated note started while the window is redrawing for the
        // change itself left the Emails key and the cards showing the old state
        // saved elsewhere (the agent recording a Dock icon dragged out by hand): take it in at once, so this copy never
        // saves an older one over it
        storeWatch = DistributedNotificationCenter.default().addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            self?.takeInOutsideChanges()
        }
        emailsWatch = AddressPrivacy.shared.$blur.map { !$0 }.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.showNote(SettingNotes.emails(on)) }
    }

    /// Off in offscreen renders, which must never save.
    static var followsDock = true

    /// The agent writes each profile's account answer (AccountResolver) into its record. While it isn't running, this
    /// window answers with the same function, so its screens still have one answer; never a different rule. The answer is
    /// kept in memory only (Store.hold): the agent alone writes the record, and its next one wins.
    func resolveWithoutAgent() {
        guard !isFirstRun, !Agent.isAlive(Agent.readMark()) else { return }
        let list = accounts
        for e in list {
            let stamp = Store.stamp(e.id)            // before the read: a write landing meanwhile is the agent's, newer
            let s = Store.status(e.id)
            // (no reader here keeps the reading's sign-in: the saved reading isn't a verified word, the record decides)
            var r = AccountResolver.resolve(e, among: list, app: AppSignIn.cached(for: e), code: Account.codeRecord(configDir: e.configDir).account,
                                            loginEmail: s?.readingOwner, loginAccount: s?.readingAccount,
                                            loginOrganization: s?.readingOrganization, readingVerified: false, names: AccountList.names(),
                                            recordTooLarge: Account.recordTooLarge(configDir: e.configDir),
                                            newestSwitch: SwitchEngine.receipts(profile: e.id).first)
            if var old = s?.resolved { old.at = r.at; if old == r { continue } }
            r.at = Date()
            Store.hold(e.id, r, file: stamp, lifetime: Store.heldLifetime(e))
        }
    }

    /// Right after a switch (or a log-in) ended on an account: the profile is answered again now, by the same function, so
    /// no screen of this window shows the account it left in use until the agent's next read, and the agent is asked to
    /// read it now. The answer is kept in memory only (Store.hold) and never written: the agent's new record wins as soon
    /// as it lands. Another account's numbers then wait for that read (Store.status).
    func resolveNow(_ id: String) {
        guard let e = accounts.first(where: { $0.id == id }) else { return }
        let stamp = Store.stamp(id)                  // before the read: a write landing meanwhile is the agent's, newer
        let s = Store.status(id)
        // (the saved reading is from before the switch or log-in: its sign-in isn't the kept one, so not a verified word)
        var r = AccountResolver.resolve(e, among: accounts, app: AppSignIn.cached(for: e), code: Account.codeRecord(configDir: e.configDir).account,
                                        loginEmail: s?.readingOwner, loginAccount: s?.readingAccount,
                                        loginOrganization: s?.readingOrganization, readingVerified: false, names: AccountList.names(),
                                        recordTooLarge: Account.recordTooLarge(configDir: e.configDir),
                                        newestSwitch: SwitchEngine.receipts(profile: e.id).first)
        r.at = Date()
        Store.hold(id, r, file: stamp, lifetime: Store.heldLifetime(e))
        tick += 1
        // never from a check or a render: they must not reach a running cl_audit
        if Self.followsDock {
            DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: id, userInfo: nil, deliverImmediately: true)
        }
    }

    /// Each profile works on the account its folder is signed in to: when that changes, the profile follows by itself
    /// and the account before joins its standby accounts (FolderRules.noteAccounts; an account may be several profiles'). Saved like
    /// any other change; the agent does the same while this window is closed.
    func noteAccounts() {
        guard Self.followsDock, !isFirstRun, !needsApply, problem == nil else { return }   // not under the first-run page
        SwitchEngine.linkReached(accounts, signedIn: { Account.signedInSeat(configDir: $0) })
        let noted = FolderRules.noteAccounts(accounts)
        if noted != accounts { accounts = noted }
    }

    private var signInFiles: SignInFiles?

    /// The accounts found on this Mac (AccountList) on each profile's standby list, once at the start (the agent does it
    /// every minute): read off the main thread, taken in here like any other change.
    func discoverAccounts() {
        let list = accounts
        guard !list.isEmpty, !isFirstRun else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = AccountList.find(list)
            DispatchQueue.main.async {
                guard let self, !self.isFirstRun, !self.needsApply else { return }
                let more = AccountList.adding(found, to: self.accounts)
                if more != self.accounts { self.accounts = more }
            }
        }
    }

    /// Picks up changes made elsewhere (e.g. an icon's own Options menu) when nothing is pending here.
    func reloadIfClean() {
        guard !needsApply else { return }
        let fresh = Store.load()
        if !fresh.isEmpty, fresh != accounts { saved = fresh; accounts = fresh; refreshFirstRun() }
        if !isValid(selection) { selection = homeSelection }
    }

    /// The page a window opens on: the first-run page while there is no profile yet, else the Dashboard tile.
    var homeSelection: String { isFirstRun ? Self.firstRunID : Self.dashboardID }

    /// A selection that still points at something: an account, the Dashboard tile, or a new account being set up.
    func isValid(_ id: String?) -> Bool {
        (id == Self.firstRunID && isFirstRun) || (id == Self.dashboardID && !isFirstRun)
            || (id == Self.newID && draft != nil) || (id == Self.switchID && switchTarget != nil)
            || (id == Self.restoreID && restoreTarget != nil)
            || (id == Self.defaultProfileID && defaultProfile != nil)
            || (id == Self.exportID && accounts.contains { $0.id == exportingProfile })
            || (id == Self.importID && accounts.contains { $0.id == importingProfile })
            || accounts.contains { $0.id == id }
    }

    /// The default-profile page (DefaultProfilePage.swift): the offer, and its steps once started.
    static let defaultProfileID = "__defaultprofile__"
    @Published var defaultProfile: DefaultProfileRunner?

    /// "Make the default profile…": a fresh page for what the offer is about now, or the one under way. Nothing is changed
    /// until Make the default profile is pressed on it.
    func showDefaultProfile() {
        if let r = defaultProfile, r.isRunning { selection = Self.defaultProfileID; return }
        guard let s = DefaultProfile.situation(accounts) else { message = "Nothing to move: the default profile is already the one Claude opens."; return }
        if defaultProfile == nil || defaultProfile?.phase != .done { defaultProfile = DefaultProfileRunner(situation: s, model: self) }
        selection = Self.defaultProfileID
    }

    /// The Switch page (Switch.swift): which profile and which of its standby accounts ("<profile>~<id>").
    @Published var switching: String?
    static let switchID = "__switch__"

    /// The profile and standby account the Switch page is about. Once its switch has reached that account (it's no longer
    /// on standby), the page keeps showing it from the copy the runner took.
    var switchTarget: (entry: AccountEntry, standby: StandbyAccount)? {
        guard let k = switching, let p = SwitchOffer.parse(k), let e = accounts.first(where: { $0.id == p.profile }) else { return nil }
        if let s = e.standby.first(where: { $0.id == p.standby }) { return (e, s) }
        if let snap = runners[p.profile]?.targetSnapshot, snap.id == p.standby { return (e, snap) }
        // Claude Code's own account with no standby entry (the finish line: the Terminal row's Switch account)
        if p.standby == AccountEntry.codeStandbyID, let s = e.codeTarget(AccountView.of(Store.status(for: e))) { return (e, s) }
        return nil
    }
    /// One switch per profile (SwitchRunner.swift): a profile's folder holds one sign-in at a time.
    private var runners: [String: SwitchRunner] = [:]

    // MARK: sign-in windows (SignInWindow: ClaudeAuth's ClaudeSignIn)

    /// What a profile's sign-in window is doing, or how it ended (its line in the in-use box). Keyed by profile id.
    enum SignInShown: Equatable { case waiting, said(SignInSaid) }
    @Published private(set) var signIns: [String: SignInShown] = [:]
    /// Bumped by every start and Cancel: an end of an earlier sign-in (replaced, cancelled) never takes a newer one's state away.
    private var signInGenerations: [String: Int] = [:]
    private var newSignInGeneration = 0
    /// The id the draft's sign-in was started for (the draft's name may change after).
    private var newSignInProfile: String?

    /// Claude Code's sign-in on a profile's folder in Terminal, followed to its end. `email`: the address filled in (a
    /// profile's own account, never another's); the account wanted is that seat of the profile (its ids and organisation),
    /// else the address alone; nil: whoever signs in (a plain sign-in). The folder must be there (a deleted folder is never
    /// made again). The words land in `signIns`.
    func startSignIn(_ claude: String, entry e: AccountEntry, email: String?) {
        if case .waiting? = signIns[e.id] { return }          // its window is open: no second sign-in on the folder
        let id = e.id, folder = e.configDir
        let previous = e.seat?.email.flatMap { $0.isEmpty ? nil : $0 }       // the account in use now: standby once another is followed
        let generation = (signInGenerations[id] ?? 0) + 1
        signInGenerations[id] = generation
        signIns[id] = .waiting
        // the folder is the picked profile's own (SignInWindow.folder): the SAVED list must hold this profile with this folder
        // (never the list being edited), and no other profile's folder may be it (its account may be another profile's too)
        SignInWindow.start(claude, profile: e, saved: saved, listed: true, wanted: SignInWindow.wanted(for: e, email: email)) { [weak self] end in
            guard let self, self.signInGenerations[id] == generation else { return }
            // another profile's account that signed in is taken like any other (shared seats); which profiles have it too
            // is said once, by the IN USE box's last line (FolderRules.inUseNote), never again on this line
            let said = SignInSaid(end, configDir: folder, previous: previous)
            self.signIns[id] = said.map { .said($0) }
            self.tick += 1
            // every line is only for a while, never a stale one: the box's own lines say who is signed in and what the agent
            // found (the agent confirms the account on its own within seconds; "Signed in." goes first, the rest after a minute)
            if let said {
                let life = said.kind == .signedIn ? Self.signInLineLife.signedIn : Self.signInLineLife.other
                DispatchQueue.main.asyncAfter(deadline: .now() + life) { [weak self] in
                    guard let self, self.signInGenerations[id] == generation, case .said? = self.signIns[id] else { return }
                    self.signIns[id] = nil
                    self.tick += 1
                }
            }
        }
    }

    /// How long a sign-in window's line stays in the in-use box (seconds): "Signed in." and any other (a check shortens them).
    nonisolated(unsafe) static var signInLineLife: (signedIn: TimeInterval, other: TimeInterval) = (10, 90)

    /// Cancel on "Signing in": the window and its login end, the line goes.
    func cancelSignIn(_ id: String) {
        signInGenerations[id] = (signInGenerations[id] ?? 0) + 1
        signIns[id] = nil
        SignInWindow.stop(profile: id)           // by the profile it was started for, whatever its folder says now
    }

    /// Claude Code's sign-in for the new profile's folder (SignInWindow), followed to its end: "signing in…" until then,
    /// whatever the folder's record says meanwhile.
    func startNewSignIn(_ claude: String, email: String?) {
        guard var d = draft else { return }
        newSignInGeneration += 1
        let generation = newSignInGeneration, folder = d.configDir
        d.signInSaid = nil; d.seatAtAsk = Account.signedInSeat(configDir: d.configDir)     // signing in again waits for another account
        d.asking = false; d.signInAsked = Date(); d.signInRunning = true
        let picked = d.entry
        newSignInProfile = picked.id
        draft = d; tick += 1
        // the draft's own folder, and no other: not another saved profile's, `~`, a relative path… (SignInWindow.folder)
        SignInWindow.start(claude, profile: picked, saved: saved, listed: false, wanted: email.map { SignedInAccount(email: $0, origin: .record) }, creating: true) { [weak self] end in
            self?.newSignInEnded(end, generation: generation, folder: folder)
        }
    }

    /// The sign-in window of the draft ended. An unconfirmed, declined or failed end says so under Account; a signed-in or
    /// wrong-account one says nothing here: the folder's own account is read as it always was (the other profile's account
    /// is the red line, another address than the one typed the amber one).
    func newSignInEnded(_ end: SignInWindow.End, generation: Int, folder: String) {
        guard generation == newSignInGeneration, var d = draft, d.configDir == folder else { return }
        d.signInRunning = false; d.signInAsked = nil; d.seatAtAsk = nil
        d.signInSaid = SignInSaid(end, configDir: folder, follows: false)      // nothing is linked here: no "the profile follows" words
        draft = d; tick += 1
    }

    /// Cancel on "signing in…": the window and its login end.
    func cancelNewSignIn() {
        guard var d = draft else { return }
        newSignInGeneration += 1
        d.signInRunning = false; d.signInAsked = nil; d.seatAtAsk = nil; d.signInSaid = nil
        draft = d
        if let id = newSignInProfile { SignInWindow.stop(profile: id) }      // the one it was started for, not the draft's folder now
    }

    func runner(of profile: String) -> SwitchRunner {
        if let r = runners[profile] { return r }
        let r = SwitchRunner(profile: profile, model: self)
        runners[profile] = r
        return r
    }

    /// The switch of this profile to show beside its tile: one that's running, else the one on the Switch page.
    func switchRunner(of profile: String) -> SwitchRunner? {
        guard let r = runners[profile] else { return nil }
        if r.isRunning { return r }
        if let k = switching, SwitchOffer.parse(k)?.profile == profile, selection == Self.switchID { return r }
        return nil
    }

    /// Bumped when a restore moves on: what shows a profile's backups looks again.
    @Published private(set) var switchChanges = 0

    // MARK: the Restore page (SessionsRestore.swift, RestoreRunner.swift, RestorePage.swift)

    /// Which backup the Restore page is about.
    @Published var restoring: RestoreKey?
    static let restoreID = "__restore__"

    var restoreTarget: (entry: AccountEntry, key: RestoreKey)? {
        guard let k = restoring, let e = accounts.first(where: { $0.id == k.profile }) else { return nil }
        return (e, k)
    }
    private var restoreRunners: [String: RestoreRunner] = [:]

    func restoreRunner(_ k: RestoreKey) -> RestoreRunner {
        if let r = restoreRunners[k.id] { return r }
        let r = RestoreRunner(key: k, model: self)
        restoreRunners[k.id] = r
        return r
    }

    /// The restore of this profile to show beside its tile: one that's running, else the one on the Restore page.
    func restoreRunner(of profile: String) -> RestoreRunner? {
        if let r = restoreRunners.values.first(where: { $0.key.profile == profile && $0.isRunning }) { return r }
        if let k = restoring, k.profile == profile, let r = restoreRunners[k.id] { return r }
        return nil
    }

    /// A restore of this profile that stopped half way (from its receipts, looked at again at most every 10 s).
    func unfinishedRestore(of profile: String, now: Date = Date()) -> SessionsRestore.Receipt? {
        if now.timeIntervalSince(restoreLook.at) > 10 {
            restoreLook = (now, Dictionary(SessionsRestore.unfinished().map { ($0.profile, $0) }, uniquingKeysWith: { a, _ in a }))
        }
        return restoreLook.byProfile[profile]
    }
    private var restoreLook: (at: Date, byProfile: [String: SessionsRestore.Receipt]) = (.distantPast, [:])
    func forgetRestore() { restoreLook.at = .distantPast; switchChanges += 1 }

    /// A stopped restore's receipt was closed from outside its page (the default-profile move's Leave it as it is): a Restore
    /// page kept on it shows it left, no longer stopped.
    func restoreLeft(_ id: String) {
        for r in restoreRunners.values where r.receipt?.id == id { r.leftElsewhere() }
        forgetRestore()
    }

    /// Opens the Restore page for a backup. One that ended (restored, undone) starts over when asked for again, unless
    /// it is in front.
    func showRestore(_ k: RestoreKey) {
        // one restore of a profile runs at a time: while one does, every way to the Restore page leads to it
        if let r = restoreRunners.values.first(where: { $0.key.profile == k.profile && $0.isRunning && $0.key != k }) {
            restoring = r.key
            selection = restoreTarget == nil ? Self.dashboardID : Self.restoreID
            return
        }
        if let r = restoreRunners[k.id], r.phase == .done || r.phase == .undone, !(selection == Self.restoreID && restoring == k) {
            restoreRunners[k.id] = nil
        }
        restoring = k
        selection = restoreTarget == nil ? Self.dashboardID : Self.restoreID
    }

    /// The page for a restore that stopped half way: to finish it or undo it.
    func showRestore(finishing r: SessionsRestore.Receipt) {
        showRestore(RestoreKey(profile: r.profile, backup: r.backup, place: r.backupPlace, resume: r.id))
    }

    // MARK: the Export and Import pages (ExportPage.swift, ImportPage.swift)

    /// The profile whose Export page, or Import page, is open.
    @Published var exportingProfile: String?
    @Published var importingProfile: String?
    static let exportID = "__export__", importID = "__import__"
    private var exportRunners: [String: ExportRunner] = [:]
    private var importRunners: [String: ImportRunner] = [:]

    /// The model the Export and Import pages belong to, for cl_audit quitting (applicationWillTerminate).
    nonisolated(unsafe) static weak var current: SettingsModel?

    /// cl_audit is quitting: every page lets go of its password and is told to stop; nothing is removed here. What was unpacked goes
    /// in SessionsImport.shutDown (off the main thread, two seconds at most; the next launch's sweep takes the rest), which also
    /// stops the tools and detaches an attached image. The quit hook calls this, then that.
    func leaveArchiveWork() {
        for r in exportRunners.values { r.leave() }
        for r in importRunners.values { r.quit() }
    }

    func exportRunner(for profile: String) -> ExportRunner {
        Self.current = self
        if let r = exportRunners[profile] { return r }
        let r = ExportRunner(profile: profile, model: self)
        exportRunners[profile] = r
        return r
    }

    func importRunner(for profile: String) -> ImportRunner {
        Self.current = self
        if let r = importRunners[profile] { return r }
        let r = ImportRunner(profile: profile, model: self)
        importRunners[profile] = r
        return r
    }

    /// Export… : a fresh page, unless an export of the profile is under way (then that one).
    func showExport(_ profile: String) {
        if let r = exportRunners[profile], !r.isWorking { r.leave(); exportRunners[profile] = nil }
        exportingProfile = profile
        selection = Self.exportID
    }

    /// Import… : a fresh page, unless an import of the profile is under way (then the Restore page's steps).
    func showImport(_ profile: String) {
        if let r = importRunners[profile] {
            // one that was committed is its restore's page: it stays while that restore runs, else it starts over
            var busy = false
            if case .running(let k) = r.phase { busy = restoreRunners[k.id]?.isRunning ?? false }
            if !busy { r.leave(); importRunners[profile] = nil }
        }
        importingProfile = profile
        selection = Self.importID
    }

    /// Every switch that waits for the sign-in (SwitchWaiting.swift), in key order: its key, its profile's name, and whether
    /// the profile's alerts are on.
    var waitingSwitches: [SwitchWaiting.Waiting] {
        runners.values.compactMap { r -> SwitchWaiting.Waiting? in
            guard SwitchWaiting.waits(r.phase) else { return nil }
            let e = accounts.first { $0.id == r.profile }
            return SwitchWaiting.Waiting(step: SwitchWaiting.Step(key: r.key, phase: r.phase), name: e?.name ?? "",
                                         notify: e?.notify ?? false)
        }.sorted { $0.step.key < $1.step.key }
    }

    /// The alert's Cancel switch: stops waiting for that profile's sign-in (nothing changed, nothing to put back).
    func cancelWaitingSwitch(_ key: String) {
        if let p = SwitchOffer.parse(key), let r = runners[p.profile], SwitchWaiting.canCancel(r.phase) { r.cancel() }
    }

    func showSwitch(_ key: String) {
        var key = key
        // a click on the Dock icon (or the menu bar) while a restore holds the window closed (SwitchMarker "restore"): its page
        if let p = SwitchOffer.parse(key), p.standby.hasPrefix("restore-") {
            if let r = restoreRunners.values.first(where: { $0.key.profile == p.profile && $0.isRunning }) { showRestore(r.key) }
            else if let u = unfinishedRestore(of: p.profile) { showRestore(finishing: u) }
            else { selection = Self.dashboardID }
            return
        }
        if let p = SwitchOffer.parse(key), let r = runners[p.profile] {
            // one switch of a profile at a time: while one runs, its page is the one shown
            if r.isRunning { key = r.key }
            // one that ended starts over when another account is asked for, or the same one again from elsewhere
            else if !(selection == Self.switchID && switching == key) { r.reset() }
        }
        switching = key
        selection = switchTarget == nil ? Self.dashboardID : Self.switchID
    }

    /// Settings opened from inside the app: the Dashboard tile, unless a new account is being set up.
    func openDefault() {
        reloadIfClean()
        if !(selection == Self.newID && draft != nil) { selection = homeSelection }
    }

    /// What an icon app is made of (which apps exist, their names and labels). Changing it needs Apply.
    static func structure(_ list: [AccountEntry]) -> [String] { list.map { "\($0.id)|\($0.name)|\($0.label)" } }
    var needsApply: Bool { Self.structure(accounts) != Self.structure(saved) || (saved.isEmpty && !accounts.isEmpty) }

    /// Everything else is saved a moment after it changes, and the running icons follow it right away.
    private func scheduleSave() {
        saveWork?.cancel()
        guard !needsApply, problem == nil, accounts != saved else { return }
        autosaving = true
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.autosaving = false
            guard !self.needsApply, self.problem == nil else { return }
            do {
                try self.saveMerged(); self.message = "Saved"
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in   // a brief confirmation
                    if self?.message == "Saved" { self?.message = "" }
                }
            }
            catch { self.message = "Couldn't save: \(PlainWords.why(error))" }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    var problem: String? {
        for a in accounts { if let p = a.problem { return "\(a.name.isEmpty ? "New profile" : a.name): \(p)" } }
        let names = accounts.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }
        if Set(names).count != names.count { return "Two profiles have the same name." }
        return FolderRules.clash(in: accounts)          // one profile per Claude Code folder and per window
    }

    func binding(_ id: String) -> Binding<AccountEntry>? {
        guard accounts.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.accounts.first { $0.id == id } ?? AccountEntry(id: id, name: "", label: "", configDir: "") },
            set: { new in
                guard let i = self.accounts.firstIndex(where: { $0.id == id }) else { return }
                let old = self.accounts[i]
                var new = new
                // Waiting on you on, and the profile moved to another Claude Code folder: cl_audit's helper taken out of the
                // old folder's settings, and it's turned off (the new folder's settings are changed only after another Allow)
                if old.waiting != nil, FolderKey.canonical(old.configDir) != FolderKey.canonical(new.configDir) {
                    new.waiting = nil
                    let f = WaitingOnYou.folder(old)
                    DispatchQueue.global(qos: .userInitiated).async { WaitingOnYou.cleanUp(id, folder: f) }
                    self.message = "Waiting on you is off: its helper was taken out of the old folder. Turn it on again for this one."
                }
                self.accounts[i] = new
                if let n = SettingNotes.note(from: old, to: new) { self.showNote(n) }
            })
    }

    func add() {
        var n = accounts.count + 1
        while accounts.contains(where: { $0.name == "profile \(n)" }) { n += 1 }
        let name = "profile \(n)"
        let id = Store.newID(from: name, taken: accounts.map(\.id))
        let used = Set(accounts.map { expand($0.configDir) })     // suggest a settings folder no account uses yet
        let folder = configFolders.first { !used.contains(expand($0.path)) }?.path ?? ""
        accounts.append(AccountEntry(id: id, name: name, label: "ACC\(n)", configDir: folder))
        selection = id
    }

    /// A new account being set up from scratch (the "New profile" tile), not yet in `accounts`.
    @Published var draft: NewAccountDraft?
    static let newID = "__new__"

    /// The first-run page (FirstRun.swift): shown while no profile exists (or only the "main" an older version made by
    /// itself, never signed in); what has been picked there so far.
    static let firstRunID = "__firstrun__"
    @Published var firstRun = FirstRunDraft()
    /// Decided when the window loads and when the profiles change here (removed, loaded from the file, Done), never on a
    /// redraw: a briefly unreadable ~/.claude.json can't flip Settings to this page, and a sign-in landing in ~/.claude
    /// from the page keeps it until Done.
    @Published private(set) var isFirstRun = false
    func refreshFirstRun() {
        let now = FirstRun.needed(accounts, signedInCounts: !isFirstRun)
        if now != isFirstRun { isFirstRun = now }
    }

    func startNew() {
        if draft == nil {
            var d = NewAccountDraft()
            let used = Set(accounts.map(\.color))
            d.color = TileColor.accents.first { !used.contains($0) } ?? .purple
            d.template = accounts.first(where: { $0.id == selection }) ?? accounts.first
            d.standardTaken = FolderRules.windowOwner(.standard, FolderKey.standardDataDir, among: accounts) != nil
            d.menuBar = true                  // On this Mac's menu bar icon starts on here (first run and the default profile: off)
            draft = d
        }
        selection = Self.newID
    }

    /// Cancels the new account and removes what its setup created (after the page has asked).
    @Published var discarding = false
    func cancelNew() {
        guard let d = draft else { return }
        guard d.started else { draft = nil; selection = accounts.first?.id; return }
        discarding = true
        newSignInGeneration += 1                       // a sign-in window of this setup ends with it (below), its end is ignored
        let started = newSignInProfile
        DispatchQueue.global(qos: .userInitiated).async {
            // before its folder and sign-in are removed (never while a login runs on it): the one this setup started
            if let started { SignInWindow.stopNow(profile: started) }
            // a full look, here: the sign-out must run with the `claude` that is really there, never with nothing
            // (that would delete the folder and orphan its sign-in in the Keychain)
            let done = NewAccountSetup.discard(d, claude: ClaudeCLI.find())
            DispatchQueue.main.async {
                self.discarding = false
                // its window didn't quit: nothing was removed, the new profile stays on its page to Cancel again
                guard done else {
                    // nothing was removed and its sign-in window was ended: the page isn't waiting for it any more
                    if var cur = self.draft { cur.signInRunning = false; cur.signInAsked = nil; cur.seatAtAsk = nil; self.draft = cur }
                    self.message = NewAccountSetup.windowKept; return
                }
                self.draft = nil
                self.selection = self.accounts.first?.id
                // what it made went; a connected folder stays as it was, signed in or not (NewAccountSetup.keptWords)
                let name = d.name.isEmpty ? "the new profile" : d.name
                // one folder made (the window's, beside a connected one) or both; the sign-in only with the Claude Code folder
                let both = d.createdConfigDir != nil && d.createdDataDir != nil
                let removed = (both ? "the folders it made" : "the folder it made")
                    + (d.createdConfigDir != nil ? " and its sign-in were removed" : " was removed")
                self.message = d.locked ? "Cancelled \(name); " + removed + (d.connected ? "; " + NewAccountSetup.keptWords(d) : "")
                    : "Cancelled \(name); " + NewAccountSetup.keptWords(d)
            }
        }
    }

    /// The seat a new profile is linked to when it is added: the seat its folder is signed in to, another profile's too (shared
    /// seats: Finish goes on, New profile's note says so). None while its last sign-in ended unconfirmed (the folder's record
    /// alone is a guess: the agent's own confirmation links it later, as for any profile not linked yet).
    static func seatToLink(_ d: NewAccountDraft, among accounts: [AccountEntry], now: Date = Date()) -> Seat? {
        guard !d.unconfirmed, var s = Account.signedInSeat(configDir: d.entry.configDir) else { return nil }
        s.linkedAt = now
        return s
    }

    /// Adds the new account and installs its Dock icon. `windowBusy`: New profile's Claude window switch is turning it off.
    func finishNew(windowBusy: Bool = false) {
        // the page's own rule (NewAccountSetup.canFinish): never a profile whose folders aren't there for the switches as
        // they are now (its window's folder included), nor one with a red line, a sign-in under way or a removal under way
        guard let d = draft, NewAccountSetup.canFinish(d, accounts: accounts, discarding: discarding, windowBusy: windowBusy) else { return }
        var e = d.entry
        e.seat = Self.seatToLink(d, among: accounts)
        accounts.append(e)
        draft = nil
        selection = d.entry.id
        apply()
        message = "Added \(d.name)"
    }

    /// The account waiting for "Remove" to be confirmed.
    @Published var pendingRemoval: AccountEntry?

    func askRemove(_ id: String) { pendingRemoval = accounts.first { $0.id == id } }

    /// Drops the account and applies at once: Installer.sync quits and deletes its icon app and everything macOS
    /// keeps for it. Then its Terminal scripts go and, if asked, its folders (signed out first). Other changes
    /// waiting for Apply are applied with it.
    func removeAccount(_ e: AccountEntry, deleteFolders: Bool) {
        cancelSignIn(e.id)                                   // its sign-in window ends and its line goes, as cancelling New profile does
        remove(e.id)
        DefaultProfile.noteOldRemoved(profile: e.id)         // a default-profile move that carried it over can't be undone now
        var hidden = UserDefaults.standard.stringArray(forKey: "dashboardHidden") ?? []
        hidden.removeAll { $0 == e.id }
        UserDefaults.standard.set(hidden, forKey: "dashboardHidden")
        UserDefaults.standard.removeObject(forKey: "waitingOpen.\(e.id)")    // its card's Waiting on you list, open or not
        apply {
            self.message = deleteFolders ? "Removed \(e.name); deleting its folders…" : "Removed \(e.name)"
            DispatchQueue.global(qos: .userInitiated).async {
                SignInWindow.stopNow(profile: e.id)          // ended before its folder and sign-in are removed (a login never runs on them)
                // Waiting on you: its entries out of the folder's Claude Code settings (kept or not), its log and copies gone
                if e.waiting != nil { WaitingOnYou.cleanUp(e.id, folder: WaitingOnYou.folder(e)) }
                WaitingOnYou.removeCopies(e.id)
                // a full look, here: the sign-out must run with the `claude` that is really there (see cancelNew)
                let failed = deleteFolders ? AccountRemoval.deleteFolders(e, claude: ClaudeCLI.find()) : []
                AccountRemoval.removeScripts(e.configDir)
                DispatchQueue.main.async {
                    self.message = !failed.isEmpty ? "Removed \(e.name), but couldn't delete " + failed.joined(separator: ", ")
                        : deleteFolders ? "Removed \(e.name) and deleted its folders" : "Removed \(e.name); its folders are kept"
                }
            }
        }
    }

    func remove(_ id: String) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts.remove(at: i)
        refreshFirstRun()
        if isFirstRun { selection = Self.firstRunID }       // the last profile is gone: Set up cl_audit again
        else if selection == id { selection = accounts.isEmpty ? Self.firstRunID : accounts[max(0, i - 1)].id }
    }

    func revert() {
        accounts = saved.isEmpty ? accounts : saved
        refreshFirstRun()
        if !accounts.contains(where: { $0.id == selection }) { selection = accounts.first?.id }
        message = ""
    }

    /// A name or label edit being saved (its Dock icon app is renamed or rebuilt), why the last one couldn't be,
    /// and what the last one did, for the top strip's display.
    @Published var saving = false
    @Published var unsaved: String?
    @Published var savedNote: String?
    private var savedNoteClear: DispatchWorkItem?

    /// A setting just changed and is about to be saved (a moment after the change).
    @Published var autosaving = false

    /// "Saved · <what>" in the main display for a moment, then the profile's state again.
    func showSaved(_ what: String, for seconds: Double = 2) {
        savedNote = what
        savedNoteClear?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.savedNote = nil }
        savedNoteClear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// Saves a name or label change at once (no Apply): the Dock icon apps follow, then the display says so.
    func saveNow(_ what: String) {
        saving = true
        unsaved = nil
        apply { [weak self] in
            guard let self else { return }
            self.saving = false
            self.showSaved(what)
        }
    }

    /// The profile whose Usage in the Dock was just switched, until the Dock really has its icon in or out: the main
    /// display says "Restarting the Dock…" and the profile keys wait, so quick flips can't start changes that undo
    /// each other.
    @Published var dockRestarting: String?
    /// A Usage in the Dock change that didn't get done: why, for its switch (taken once, by dockProgress).
    private var dockFailed: [String: String] = [:]
    private var dockWatch: Timer?
    /// How long the agent gets to install or remove a Dock icon and restart the Dock (a busy Mac is slow).
    static let dockLimit: TimeInterval = 90

    /// Usage in the Dock: on, a Dock icon in the Dock; off, none. The agent does it (off: it quits, unpins and removes
    /// the Dock icon app, remembering its place; on: it pins it back there and starts it) and reads the usage either
    /// way; this saves the switch and, turning it on, installs the app. The profile's settings are kept either way.
    func setUsageInDock(_ id: String, _ on: Bool) {
        guard dockRestarting == nil, let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        let before = accounts[i]
        accounts[i].iconHidden = !on
        if let n = SettingNotes.note(from: before, to: accounts[i]) { showNote(n) }
        let e = accounts[i]
        DockManager.markChange(Installer.appURL(e))
        dockLog.log("\(e.id, privacy: .public): Usage in the Dock \(on ? "on" : "off", privacy: .public)")
        if on && !FileManager.default.fileExists(atPath: Installer.appURL(e).path) { apply() }   // no app yet: install it
        dockRestarting = id
        dockFailed[id] = nil
        // done when the Dock really has it (its app there and pinned) or really hasn't (app gone, unpinned, quit);
        // not done in time: put the setting back, so the agent puts the Dock back as it was
        let since = Date()
        dockWatch?.invalidate()
        dockWatch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self, self.dockRestarting == id, let e = self.accounts.first(where: { $0.id == id }) else { t.invalidate(); return }
            if Self.dockSettled(e, on) {
                t.invalidate()
                self.dockRestarting = nil
                self.showSaved("Usage in the Dock \(on ? "on" : "off")")
            } else if Date().timeIntervalSince(since) > Self.dockLimit {
                t.invalidate()
                self.dockRestarting = nil
                self.dockFailed[id] = Self.dockWhy(on)
                dockLog.log("\(id, privacy: .public): Usage in the Dock \(on ? "on" : "off", privacy: .public) not done in \(Int(Self.dockLimit), privacy: .public) s, put back")
                if let i = self.accounts.firstIndex(where: { $0.id == id }) { self.accounts[i].iconHidden = on }
            }
        }
    }

    /// Usage in the Dock's change really done: on, its app is there and pinned (the agent starts it too); off, its
    /// app is gone, unpinned and not running.
    static func dockSettled(_ e: AccountEntry, _ on: Bool) -> Bool {
        let app = Installer.appURL(e)
        let there = FileManager.default.fileExists(atPath: app.path)
        if on { return there && DockManager.isPinned(app) }
        return !there && !Installer.isRunning(e) && !DockManager.isPinned(app)
    }

    /// Why, in words short enough for one line under the switch in a narrow column.
    static func dockWhy(_ on: Bool) -> String {
        if case .stopped = Agent.health() { return "The agent isn't running" }
        return on ? "Not in the Dock after \(Int(dockLimit)) s" : "Still in the Dock after \(Int(dockLimit)) s"
    }

    /// For Usage in the Dock's switch: how far its change has got.
    func dockProgress(_ id: String, _ on: Bool) -> SwitchProgress {
        if let why = dockFailed.removeValue(forKey: id) { return .failed(why) }
        return dockRestarting == id ? .working : .done
    }

    /// Claude window: on, the profile has a Claude window signed in to its account; off, none. Turning it off keeps
    /// the window's folder and sign-in, if it has any (DesktopMode.hasKept): a profile made with the window off has
    /// neither until the window is turned on, which makes the folder; the sign-in comes with its first start.
    func setClaudeWindow(_ id: String, _ on: Bool) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        let before = accounts[i]
        accounts[i].claudeWindow = on
        if let n = SettingNotes.note(from: before, to: accounts[i]) { showNote(n) }
        let e = accounts[i]
        if on, e.desktop == .separate, !e.desktopDataDir.isEmpty {
            // a profile made without one gets its window's folder now (its sign-in comes with the first start)
            try? FileManager.default.createDirectory(at: URL(fileURLWithPath: expand(e.desktopDataDir)), withIntermediateDirectories: true)
        }
        showSaved("Claude window \(on ? "on" : "off")")
    }

    /// Checks only: false saves the list and installs nothing (no icon apps, no Dock).
    nonisolated(unsafe) static var applyInstalls = true

    func apply(then done: (() -> Void)? = nil) {
        guard problem == nil else { return }
        do {
            try saveMerged()
            guard Self.applyInstalls else { done?(); return }
            message = "Applying…"
            let list = accounts
            DispatchQueue.main.async {
                let log = Installer.sync(list)
                self.message = log.isEmpty ? "Icons are up to date" : log.joined(separator: ", ")
                DockManager.afterAccountsChanged(list)       // pins a new icon into the group, when managed
                done?()
            }
        } catch {
            message = "Couldn't save: \(PlainWords.why(error))"
        }
    }

    /// The choices for a picker, always including the current value.
    func choices(_ list: [FolderChoice], current: String) -> [FolderChoice] {
        if current.isEmpty || list.contains(where: { $0.path == current }) { return list }
        return list + [FolderChoice(path: current, detail: current.contains(".claude") ? Account.expectedEmail(configDir: current) : nil)]
    }
}

// MARK: - Page

struct SettingsPage: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.face) private var face

    @ObservedObject private var uninstall = UninstallUI.shared

    var body: some View {
        Group {
            if model.isFirstRun {
                // no profile yet: only the first-run page, no tiles to pick from
                GeometryReader { geo in
                    ScrollView { FirstRunPage(model: model, width: geo.size.width).padding(.horizontal, 16).padding(.vertical, 14) }
                }
            } else { page }
        }
        .sheet(item: $model.pendingRemoval) { e in RemoveAccountSheet(entry: e, model: model) }
        .sheet(isPresented: $uninstall.show) { UninstallSheet(model: model) }
        .sheet(isPresented: $model.installHelp) { ClaudeInstallSheet(model: model) }
    }

    var page: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        DashboardTile(selected: model.selection == SettingsModel.dashboardID)
                            .onTapGesture { model.selection = SettingsModel.dashboardID }
                        ProfileTiles(model: model)       // drag one to change the order (ProfileOrder.swift)
                        if model.draft != nil {
                            NewTile(selected: model.selection == SettingsModel.newID).onTapGesture { model.selection = SettingsModel.newID }
                        }
                        Button(action: model.startNew) {
                            TileKey(selected: false, leading: 0, trailing: 0) {
                                Image(systemName: "plus").font(.system(size: 15, weight: .light)).frame(width: 42)
                            }
                        }
                        .buttonStyle(PressableKey()).help("Add a profile")
                        ProfileOrderInfo()
                    }
                    .padding(.vertical, 3).padding(.horizontal, 2)
                }
                applyBar
            }
            .padding(8)
            .background(SurfaceShape(surface: face.strip, radius: 7))
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
            if model.selection == SettingsModel.newID, model.draft != nil {
                // The add-account page scrolls itself, so its action bar can stay pinned at the bottom.
                NewAccountView(draft: Binding(get: { model.draft ?? NewAccountDraft() }, set: { model.draft = $0 }), model: model)
            } else { GeometryReader { geo in ScrollViewReader { proxy in ScrollView {
                let w = geo.size.width - 32
                if model.selection == SettingsModel.dashboardID {
                    DashboardSettings(width: w, model: model).padding(.horizontal, 16).padding(.vertical, 14)
                } else if model.selection == SettingsModel.defaultProfileID, let r = model.defaultProfile {
                    DefaultProfilePage(model: model, runner: r, width: w).padding(.horizontal, 16).padding(.vertical, 14)
                } else if model.selection == SettingsModel.switchID, let t = model.switchTarget {
                    SwitchPage(entry: t.entry, standby: t.standby, model: model, runner: model.runner(of: t.entry.id), width: w)
                        .id(model.switching)        // one page per pick: nothing of another pick's state carries over
                        .padding(.horizontal, 16).padding(.vertical, 14)
                } else if model.selection == SettingsModel.restoreID, let t = model.restoreTarget {
                    RestorePage(entry: t.entry, key: t.key, model: model, runner: model.restoreRunner(t.key), width: w)
                        .padding(.horizontal, 16).padding(.vertical, 14)
                } else if model.selection == SettingsModel.exportID, let p = model.exportingProfile, let e = model.accounts.first(where: { $0.id == p }) {
                    ExportPage(entry: e, model: model, runner: model.exportRunner(for: p), width: w)
                        .padding(.horizontal, 16).padding(.vertical, 14)
                } else if model.selection == SettingsModel.importID, let p = model.importingProfile, let e = model.accounts.first(where: { $0.id == p }) {
                    ImportPage(entry: e, model: model, runner: model.importRunner(for: p), width: w)
                        .padding(.horizontal, 16).padding(.vertical, 14)
                } else if let id = model.selection, let entry = model.binding(id) {
                    // one identity per profile: switching tabs starts with fresh view state (a half-typed name, the
                    // Dock restart pulse, an open (i)), so nothing from one profile shows up, or is saved, on another
                    AccountSettings(entry: entry, model: model, width: w).id(id).padding(.horizontal, 16).padding(.vertical, 14)
                } else {
                    Text("Add a profile with ＋").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(40)
                }
            }
            // a link's section (SettingsLink): scrolled to once the profile's page is drawn, then forgotten
            .task(id: model.scrollTo) {
                guard let id = model.scrollTo else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                model.scrollTo = nil
            }
            // (a page left before its scroll ran: the link's section isn't kept for a later visit)
            .onDisappear { model.scrollTo = nil }
            } }
            } // the setting note floats over the whole window (MainWindowView), so the Emails key shows it on the dashboard too
        }
    }

    /// The same page without scroll views, for rendering to an image (image rendering skips scroll views).
    var snapshot: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                DashboardTile(selected: model.selection == SettingsModel.dashboardID)
                ProfileTiles(model: model)
                TileKey(selected: false, leading: 0, trailing: 0) { Image(systemName: "plus").font(.system(size: 15, weight: .light)).frame(width: 42) }
                ProfileOrderInfo()
                Spacer()
                applyBar
            }
            .padding(8)
            .background(SurfaceShape(surface: face.strip, radius: 7))
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
            if model.selection == SettingsModel.dashboardID { DashboardSettings().padding(14) }
            else if let id = model.selection, let entry = model.binding(id) { AccountSettings(entry: entry, model: model).id(id).padding(14) }
        }
    }

    var applyBar: some View {
        HStack(spacing: 8) {
            // why a name or label wasn't saved, or what the last save did
            if let p = model.problem {
                Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(face.danger).font(.caption).lineLimit(2)
            } else if let u = model.unsaved {
                Label(u, systemImage: "exclamationmark.triangle.fill").foregroundStyle(face.danger).font(.caption).lineLimit(2)
            } else if !model.message.isEmpty {
                Text(model.message).font(.caption).foregroundStyle(face.muted).lineLimit(1)
            }
        }
        .fixedSize()
    }
}

/// "What this does now": the setting note after a change, floating at the bottom of the window on every page.
struct SettingNoteOverlay: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if let n = model.note {
                SettingNoteBanner(note: n, hover: model.hoverNote, close: model.hideNote)
                    .id(n.id)
                    .padding(.horizontal, 16).padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

/// The main display in the window's top strip, by priority: a change in progress (saving, the Dock restarting, what
/// was just saved), then a problem, then what the selected profile is doing now.
struct SettingsStatus: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let w: CGFloat = 246, h = TopStrip.height
        let _ = model.tick                        // the profile's state is read again every few seconds
        Group {
            if model.saving || model.autosaving { DisplayWindow(text: "Saving…", tone: .amber, height: h, width: w) }
            else if model.dockRestarting != nil { DisplayWindow(text: "Restarting the Dock…", tone: .amber, height: h, width: w) }
            else if let done = model.savedNote { DisplayWindow(text: "Saved", dim: "· \(done)", tone: .ok, height: h, width: w) }
            else if model.unsaved != nil || model.problem != nil { DisplayWindow(text: "Not saved", dim: "· see below", tone: .warn, height: h, width: w) }
            else if model.selection == SettingsModel.newID { DisplayWindow(text: "New profile", dim: "· not added yet", height: h, width: w) }
            else if model.selection == SettingsModel.switchID { DisplayWindow(text: "Switch", dim: "· nothing changes yet", height: h, width: w) }
            else if model.selection == SettingsModel.restoreID { DisplayWindow(text: "Restore", dim: "· nothing is overwritten", height: h, width: w) }
            else if model.selection == SettingsModel.exportID { DisplayWindow(text: "Export", dim: "· nothing is changed", height: h, width: w) }
            else if model.selection == SettingsModel.importID { DisplayWindow(text: "Import", dim: "· nothing is overwritten", height: h, width: w) }
            else if let id = model.selection, let e = model.accounts.first(where: { $0.id == id }) { profileState(e, w: w, h: h) }
            else { DisplayWindow(text: "Saved", dim: "· as you change", height: h, width: w) }
        }
        .help(model.unsaved ?? model.problem ?? "Settings are saved as you change them; a name or label when you press Return")
    }

    /// What the selected profile is doing now: its usage (read by the agent) and, with one, its Dock icon.
    @ViewBuilder func profileState(_ e: AccountEntry, w: CGFloat, h: CGFloat) -> some View {
        // the agent first, in the dashboard's words
        let health = Agent.health()
        if case .stopped = health, AgentStarter.shared.failures >= 3, !AgentStarter.shared.starting {
            DisplayWindow(text: "Not updating", dim: "· agent won't start", tone: .warn, height: h, width: w)
        } else if case .stopped = health {
            DisplayWindow(text: "Starting the agent…", tone: .amber, height: h, width: w)
        } else if case let .paused(until) = health {
            DisplayWindow(text: "Not updating", dim: "· agent paused until \(StripState.time(until))", tone: .amber, height: h, width: w)
        } else {
            switch UsageIconState.of(e) {
            case .off: DisplayWindow(text: "Reading usage", dim: "· every \(max(e.pollMinutes, 1)) min", tone: .ok, height: h, width: w)
            case .missing: DisplayWindow(text: "Missing", dim: "· reinstall", tone: .warn, height: h, width: w, dimTone: .warn)
            case .inDock: DisplayWindow(text: "Running", dim: "· in the Dock", tone: .ok, height: h, width: w)
            case .notPinned: DisplayWindow(text: "Running", dim: "· not in the Dock", tone: .ok, height: h, width: w, dimTone: .amber)
            case .notRunning:
                if DockManager.isPinned(Installer.appURL(e)) { DisplayWindow(text: "Stopped", dim: "· in the Dock", height: h, width: w) }
                else { DisplayWindow(text: "Stopped", dim: "· not in the Dock", height: h, width: w, dimTone: .amber) }
            }
        }
    }
}

/// The strip's tile for an account being set up.
struct NewTile: View {
    let selected: Bool
    var body: some View {
        // a wide key like the other tiles, text only
        TileKey(selected: selected) { TileText(title: "New profile", sub: "not added yet") }
    }
}

struct AccountTile: View {
    let entry: AccountEntry
    let selected: Bool
    @ObservedObject var model: SettingsModel
    @ObservedObject private var privacy = AddressPrivacy.shared      // (its second line names an account: drawn again when Show emails changes)

    var body: some View {
        HStack(spacing: 0) {
            TileKey(selected: selected, leading: 5) {
                HStack(spacing: 9) {
                    Image(nsImage: preview(entry, status: Store.status(for: entry), tick: model.tick)).resizable().frame(width: 32, height: 32)
                    TileText(title: entry.name.isEmpty ? "New profile" : entry.name, sub: sub, lamp: ProfileLED(color: entry.ownColor))
                }
            }
            .onTapGesture { model.selection = entry.id }
            .contextMenu { Button("Remove \(entry.name)…", role: .destructive) { model.askRemove(entry.id) } }
            // flush on its right while its Switch page is open, or a switch of it is unfinished (SwitchView.swift)
            SwitchTileDisplay(entry: entry, model: model)
        }
    }

    private var sub: String { Self.subtitle(entry) }

    /// The tile's second line: "~/.claude", and with more than one account, the one in use: "~/.claude · ultra-1"; a
    /// usage-only profile adds its mode after them ("~/.claude · usage only"), a profile on its own Claude window says so
    /// last, so two profiles are told apart at a glance. `shown`: a test's Show emails (nil: the app's).
    static func subtitle(_ entry: AccountEntry, shown: Bool? = nil) -> String {
        let own = entry.desktop == .separate && entry.claudeWindow ? " · \(DesktopMode.ownMark)" : ""
        let mode = entry.usageOnly ? " · usage only" : ""
        guard !entry.standby.isEmpty, let email = entry.seat?.email, !email.isEmpty else { return entry.configDir + mode + own }
        let short = shown.map { AccountNames.shortName(email, shown: $0) } ?? AccountNames.short(email)
        return "\(entry.configDir) · \(short)" + mode + own
    }
}

/// A tile in the profile strip: a wide key; the chosen one latched down with its strip lit.
struct TileKey<Content: View>: View {
    let selected: Bool
    var leading: CGFloat = 12
    var trailing: CGFloat = 12
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    var body: some View {
        content
            .foregroundStyle(face.legend)
            .shadow(color: face.legendShadow, radius: 0, y: face.legendShadowY)
            .padding(.leading, leading).padding(.trailing, trailing)
            .frame(minHeight: 42)
            .background(RaisedShape(finish: selected ? face.keyDown : face.key, radius: 4, pressed: selected))
            .overlay { if selected { LampStrip() } }
            .contentShape(Rectangle())
    }
}

/// A tile's two lines: its name in spaced capitals and a quieter line under it.
struct TileText: View {
    let title: String
    let sub: String
    /// A profile's tile: its own light before the name (ProfileLED); nil for the General and New profile tiles.
    var lamp: ProfileLED? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let lamp { lamp }
                Text(title).font(.system(size: 10.5, weight: .bold)).tracking(1).textCase(.uppercase).lineLimit(1)
            }
            Text(sub).font(.system(size: 10.5)).opacity(0.65).lineLimit(1)
        }
        .fixedSize()
    }
}

// MARK: - Cards and rows

/// A settings card: a raised module with a printed label, an engraved rule after it, and its rows.
struct SCard<Content: View>: View {
    let title: String
    var info: String? = nil
    /// An amber band at the top of the card (the split's, Settings ▸ Accounts): it starts at the card's top edge, inside
    /// its rounded corners, edge to edge, and holds the card's header (its hairline tinted amber, the one line) and then
    /// `top`; what it holds keeps the card's own padding.
    var top: AnyView? = nil
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let top {
                VStack(alignment: .leading, spacing: 8) { SectionHeader(title: title, info: info, inBand: true); top }
                    .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TopBandFill(radius: face.moduleRadius))
                VStack(spacing: 0) { content }.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
            } else {
                VStack(alignment: .leading, spacing: 4) { SectionHeader(title: title, info: info); VStack(spacing: 0) { content } }
                    .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }
}

/// A section's header in a card: the printed title, its (i) and the hairline after it, the section's one line (the row
/// under it starts with no separator of its own: SRow `first`). Inside the split's amber band the title is a light amber
/// and the hairline one amber line, not the engraved pair.
struct SectionHeader: View {
    let title: String
    var info: String? = nil
    var inBand = false
    @Environment(\.face) private var face

    var body: some View {
        HStack(spacing: 8) {
            if inBand {
                Text(title).font(.system(size: 9.5, weight: .semibold)).tracking(9.5 * 0.16).textCase(.uppercase)
                    .foregroundStyle(face.light ? Color.hex(0x8a4b00) : Color.hex(0xffe3b0)).lineLimit(1).fixedSize()
            } else {
                Printed(text: title)
            }
            if let info { InfoDot(text: info) }
            if inBand {
                Rectangle().fill(SplitAmber.base.opacity(face.light ? 0.45 : 0.25)).frame(minWidth: 12).frame(height: 1)
            } else {
                EngravedRule(dark: face.light ? .black(0.28) : nil).frame(minWidth: 12)
            }
        }
        .padding(.bottom, inBand ? 2 : 4)
    }
}

/// A settings row: the label in a fixed column and the control right after it (never pushed to the card's
/// far edge), or, for wide controls, the label above the control.
extension VerticalAlignment {
    private enum RowLine: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    /// The line a settings row's label lines up with: the middle of its control, or a field's own line when the field
    /// has a message under it.
    static let rowLine = VerticalAlignment(RowLine.self)
}

struct SRow<Control: View>: View {
    let label: String
    var info: String? = nil
    var first = false
    var stacked = false
    var picture: AnyView? = nil        // a small illustration inside the (i)
    @ViewBuilder let control: Control
    @Environment(\.face) private var face

    static var labelWidth: CGFloat { 146 }      // the longest label with its (i): "Usage in the Dock"
    /// A card with long values (accounts, paths, the address row) narrower than this stacks its rows, so they show
    /// whole: New profile's Claude Code card and Settings ▸ a profile ▸ Claude Code (one rule for both).
    static var stackBelow: CGFloat { 480 }

    var body: some View {
        VStack(spacing: 0) {
            if !first { EngravedRule() }
            if stacked {
                VStack(alignment: .leading, spacing: 6) { title; control }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .rowLine, spacing: 10) {
                    title.frame(width: Self.labelWidth, alignment: .leading)
                    control
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)     // no spacer: its spacing would take 10 pt
            }
        }
    }

    private var title: some View {
        HStack(spacing: 5) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(face.soft).lineLimit(1)
            if let info { InfoDot(text: info, picture: picture) }
        }
    }
}

/// Hands its content the width of the settings column it's in (SettingsColumns sets it), read where the card is drawn:
/// a card built by a page above the columns can't read the column's environment itself.
struct InSettingsColumn<Content: View>: View {
    @Environment(\.settingsColumnWidth) private var width
    @ViewBuilder let content: (CGFloat) -> Content
    var body: some View { content(width) }
}

/// Signing in to another account, in one line like the Folder row: the address in a well as wide as the value column,
/// then Sign in and Cancel at the row's end, the same height as a pop-up and its key. In a narrow column Cancel is a
/// small × instead of wrapping. Return signs in, Esc cancels.
struct AddressRow: View {
    @Binding var email: String
    let canSignIn: Bool
    /// The key's words: "Sign in" (a new profile's sign-in).
    var signInTitle = "Sign in"
    /// The field's grey words; New profile's says the address is optional.
    var placeholder = "name@example.com"
    let signIn: () -> Void
    let cancel: () -> Void

    /// The field never gets narrower than this beside its keys: an address has to stay readable while it's typed.
    static let fieldMin: CGFloat = 160

    var body: some View {
        // one line with Cancel, one line with ×, or (narrow) the field on its own line with the keys under it. The
        // field's ideal width is fixed, so the column decides the form, not the address typed (no jump mid-typing).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { field.frame(minWidth: Self.fieldMin, idealWidth: Self.fieldMin, maxWidth: .infinity); signInKey; cancelKey }
            HStack(spacing: 6) { field.frame(minWidth: Self.fieldMin, idealWidth: Self.fieldMin, maxWidth: .infinity); signInKey; closeKey }
            VStack(alignment: .leading, spacing: 6) {
                field
                HStack(spacing: 6) { signInKey; closeKey }
            }
        }
    }

    private var field: some View {
        WellField(placeholder: placeholder, text: $email, onSubmit: signIn, onCancel: cancel)
    }
    private var signInKey: some View {
        Button(signInTitle, action: signIn)
            .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).disabled(!canSignIn).fixedSize()
    }
    private var cancelKey: some View {
        Button("Cancel", action: cancel).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
    }
    private var closeKey: some View {
        Button(action: cancel) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().help("Cancel")
    }
}

/// A small text field for settings rows (name, icon label), on an engraved line. Without `commit` every keystroke
/// goes straight to `text`. With it, the edit is kept here until Return or leaving the field, then handed to
/// `commit`, which saves it or returns why it can't; Esc puts the old text back. While an edit isn't saved the line
/// turns into an amber hairline with "Return saves · Esc undoes" under it (the caps clickable), like a validation message;
/// red with the reason when it can't be saved.
struct SField: View {
    let placeholder: String
    @Binding var text: String
    var width: CGFloat? = 180           // nil: as wide as the value column, so its right edge lines up with the pop-ups
    var mono = false
    var transform: (String) -> String = { $0 }
    var commit: ((String) -> String?)? = nil
    var cancel: (() -> Void)? = nil
    @State private var draft: String?
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.face) private var face

    /// Typed but not saved yet.
    private var pending: Bool { commit != nil && draft != nil && draft != text }
    private var lineColor: Color? { problem != nil ? face.danger : pending ? face.caution : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField(placeholder, text: Binding(get: { draft ?? text }, set: { v in
                if commit == nil { text = transform(v) } else { draft = transform(v); problem = nil }
            }))
                .textFieldStyle(.plain).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(face.text)
                .focused($focused)
                .onSubmit(finish)
                .onExitCommand(perform: undo)
                .onChange(of: focused) { f in if !f { finish() } }
                .onDisappear(perform: finish)       // leaving the page counts as clicking elsewhere, for this field's profile
                .padding(.vertical, 3)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Rectangle().fill(lineColor ?? (face.light ? Color.black(0.35) : Color.black(0.5))).frame(height: 1)
                        Rectangle().fill(face.light ? Color.white(0.6) : Color.white(0.04)).frame(height: 1)
                    }
                    .offset(y: 2)
                }
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }   // the label stays level with the text
            if let problem {
                Text(problem).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize().padding(.top, 2)
            } else if pending {
                HStack(spacing: 4) {
                    KeyCap(text: "Return", color: face.caution, help: "Save it") { finish(); focused = true }
                    Text("saves ·")
                    KeyCap(text: "Esc", color: face.caution, help: "Put the saved text back") { undo(); focused = true }
                    Text("undoes")
                }
                .font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize().padding(.top, 2)
            }
        }
        .help(problem ?? (commit != nil ? "Return or click elsewhere saves it; Esc puts it back" : ""))
    }

    private func undo() { draft = nil; problem = nil; cancel?() }

    private func finish() {
        guard let commit, let d = draft else { return }
        if d == text { draft = nil; problem = nil; return }
        if let p = commit(d) { problem = p } else { draft = nil; problem = nil }
    }
}

/// A key named in a hint ("Return", "Esc"), drawn as a small key cap in the hint's colour; clicking it does what the
/// key does. It never takes the focus, so clicking it isn't "clicking elsewhere" for the field.
struct KeyCap: View {
    let text: String
    let color: Color
    var help = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(hover ? 0.24 : 0.12)))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(hover ? 1 : 0.55), lineWidth: 0.75))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// The (i) next to a setting: click it for a short explanation in a popover (hover shows it too).
struct InfoDot: View {
    let text: String
    var picture: AnyView? = nil
    @State private var open = false
    @State private var hover = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: open ? "info.circle.fill" : "info.circle")
                .font(.system(size: 10.5))
                .foregroundStyle(hover || open ? Color.secondary : Color.secondary.opacity(0.6))
                .frame(width: 16, height: 16)          // a bigger target than the glyph
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(text)
        .accessibilityLabel("About this setting")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 9) {
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if let picture { picture }
            }
            .frame(width: 260, alignment: .leading).padding(12)
        }
    }
}

/// The one stepper: − and + keys round a display window that is as wide as the widest value the row can show
/// (`values`), so the keys stay put as the value changes, and line up across rows handed the same set. The same gap on
/// both sides of the display; it sits at the start of the value column like every control there.
struct ValueStepper: View {
    let text: String
    /// Every value the row can show (or several rows' together, to line their keys up): the display fits the widest.
    let values: [String]
    let down: () -> Void
    let up: () -> Void

    static let gap: CGFloat = 6

    /// The value the display is sized for: the longest (the display's type is monospaced, so the longest is the widest).
    static func widest(_ values: [String]) -> String { values.max { $0.count < $1.count } ?? "" }

    var body: some View {
        HStack(spacing: Self.gap) {
            Button(action: down) { Image(systemName: "minus").font(.system(size: 9, weight: .bold)).frame(width: 8) }
                .accessibilityLabel("Less")
            // sized by the widest value (hidden), the value drawn over it at that width
            DisplayWindow(text: Self.widest(values + [text])).hidden()
                .overlay(alignment: .leading) { DisplayWindow(text: text, fill: true) }
            Button(action: up) { Image(systemName: "plus").font(.system(size: 9, weight: .bold)).frame(width: 8) }
                .accessibilityLabel("More")
        }
        .buttonStyle(PillButtonStyle(tint: nil, compact: true))
    }
}

extension View {
    /// The on/off switch: a small key with an LED, green while on.
    func smallSwitch() -> some View {
        toggleStyle(LEDSwitchStyle()).labelsHidden()
    }
    func smallMenu() -> some View { labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize() }
}

extension ClickAction {
    var shortTitle: String {
        switch self {
        case .peekThenOpen: return "Usage, then Claude"
        case .open: return "Open Claude"
        case .details: return "Details panel"
        }
    }
}

extension PanelDesign {
    var shortTitle: String {
        switch self {
        case .glow: return "Glow"
        case .rings: return "Rings"
        case .numbers: return "Numbers"
        case .segments: return "Segments"
        case .pace: return "Pace"
        }
    }
}

// MARK: - The selected account

struct AccountSettings: View {
    @Binding var entry: AccountEntry
    @ObservedObject var model: SettingsModel
    var width: CGFloat = 1280
    @Environment(\.face) private var face
    /// What the folders from before hold, counted off the main thread (Leftovers.swift).
    @ObservedObject private var leftoverCounts = LeftoverCounts.shared
    /// Its lines and notes name the accounts by the setting (AddressSettings.words): redrawn when it changes.
    @ObservedObject private var privacy = AddressPrivacy.shared

    /// `picked`: a standby account selected from the start (renders only).
    init(entry: Binding<AccountEntry>, model: SettingsModel, width: CGFloat = 1280, picked: String? = nil) {
        _entry = entry; self.model = model; self.width = width
        _picked = State(initialValue: picked)
    }

    var status: StatusRecord? { _ = model.tick; return Store.status(for: entry) }
    /// Claude Code's own record (its numbers even in the split, SplitUsage): for its own row only, never the IN USE box.
    var codeStatus: StatusRecord? { _ = model.tick; return Store.status(for: entry, headline: false) }
    /// What the folder's .claude.json names, as the profile's record has it (the agent's reader wrote it).
    var expected: String? { status?.expectedEmail }
    var mismatch: Bool {
        guard let a = status?.loginEmail, let b = expected else { return false }
        return a.lowercased() != b.lowercased()
    }

    /// Layout A: each part is one card, its switch first, one title per card. Left: Profile, Claude Code, Claude window,
    /// Alerts, Sessions (its backups, SessionsCard.swift); middle: the Dock icon (when it runs, a click, the usage panel, its look, a preview); right: the menu bar
    /// icon. A part that's off folds its card to the switch row. Two columns: the left cards with the menu bar under
    /// them, the Dock icon beside; one column: everything in that order. What the profile is doing now is in the main
    /// display at the top.
    var body: some View {
        // the left column: Profile, Claude Code, Claude window, Alerts, then Sessions (operator, 2026-11-15)
        // Waiting on you after Sessions, open like the others (WaitingViews.swift)
        SettingsColumns(width: width, groups: [
            [AnyView(accountCard), AnyView(codeCard), AnyView(windowCard), AnyView(updatesCard), AnyView(SessionsCard(entry: entry, model: model)), AnyView(WaitingCard(entry: $entry))],
            [AnyView(dockIconCard)],
            [AnyView(MenuBarCard(entry: $entry))]],
            two: [[AnyView(accountCard), AnyView(codeCard), AnyView(windowCard), AnyView(updatesCard), AnyView(SessionsCard(entry: entry, model: model)), AnyView(WaitingCard(entry: $entry)), AnyView(MenuBarCard(entry: $entry))],
                  [AnyView(dockIconCard)]])
    }

    // Account
    var accountCard: some View {
        SCard(title: "Profile", info: "Who this profile is in cl_audit: its name, the label on its icons, its colour, and whether Fable's own weekly limit shows.") {
            SRow(label: "Name", info: "What cl_audit calls this profile; its Dock icon app is “cl_audit \(entry.name.isEmpty ? "…" : entry.name)”. Saved when you press Return or click elsewhere (Esc puts it back); saving restarts that Dock icon.", first: true) {
                SField(placeholder: "name", text: $entry.name, width: nil,
                       commit: { v in save("Dock icon renamed") { $0.name = v } }, cancel: { model.unsaved = nil })
            }
            SRow(label: "Icon label", info: "Up to 6 letters printed on this profile's Dock icon, like MAIN or WORK, so you can tell the icons apart. Saved when you press Return or click elsewhere (Esc puts it back).") {
                SField(placeholder: "LABEL", text: $entry.label, width: nil, mono: true,
                       transform: { String($0.uppercased().filter { !$0.isWhitespace }.prefix(6)) },
                       commit: { v in save("icon label changed") { $0.label = v } }, cancel: { model.unsaved = nil })
            }
            SRow(label: "Colour", info: "This profile's colour inside cl_audit: the dot by its name on the dashboard and in the launcher, its Show key, its share of the history charts and the dot on its usage panel. The Dock icon's own colour is under Icon.") {
                SwatchRow(colors: TileColor.accents, selected: entry.accentColor) { if let c = $0 { entry.accent = c } }
            }
            SRow(label: "Fable's limit", info: "Fable's own weekly limit (Max and Ultra plans, premium Team and Enterprise seats): shown on this profile's dashboard card, usage panels, Dock and menu bar menus and the widget, with its alerts. Off: left out everywhere; it still counts in Anthropic's limits.") {
                SSwitch(isOn: $entry.showFable, on: "shown and alerted", off: "left out")
            }
            Button("Remove profile") { model.askRemove(entry.id) }
                .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(face.danger)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .overlay(alignment: .top) { EngravedRule() }
        }
    }

    // Claude Code and window
    /// Claude Code, like New profile's card: Account first (the account Claude Code in the folder is signed in to, and
    /// everything about it), then the Folder it lives in, then what that folder shares from another one. Rows stack
    /// (label above, the control the card's full width) when the card is narrow, so accounts and paths show whole.
    var codeCard: some View {
        InSettingsColumn { columnWidth in codeCard(stacked: columnWidth < SRow<EmptyView>.stackBelow) }
    }

    /// Claude Code's card in two sections: ACCOUNTS (the accounts this profile has; in the split by hand the amber band
    /// from the card's top edge, the header inside it) and FOLDER (the Claude Code folder, with Share from and Shared).
    /// Each section header's hairline is its one line: no separator right under it.
    private func codeCard(stacked: Bool) -> some View {
        VStack(spacing: SettingsColumns.spacing) {
          SCard(title: "Accounts", info: loginInfo,
                // the split by hand: the amber band from the card's top edge, the ACCOUNTS header inside it
                top: splitBand ? view.codeRow.map { AnyView(splitBandRows($0)) } : nil) {
            accountRows
          }
          // FOLDER, a card of its own: its header's hairline is the one line, so its first row has no separator of its own
          SCard(title: "Folder", info: "The Claude Code folder for this profile, like ~/.claude: its sign-in, settings and history live there. One profile per folder; folders are used where they are (Claude Code names a folder's Keychain sign-in after its path). Its Claude window comes with it: the usual Claude app for the profile using ~/.claude, its own Claude window (own sign-in, chats and settings) for any other.") {
            SRow(label: "Folder", first: true, stacked: stacked) {
                // the folder key beside the pop-up while the whole path fits; in a narrow column the pop-up alone (its
                // menu has "Choose another folder…" too)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        folderMenu
                        Button { useFolder(pickFolder()) } label: { Image(systemName: "folder").font(.system(size: 10.5)) }
                            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).help("Choose another folder…")
                            .fixedSize()                              // the key stays at the row's end
                    }
                    folderMenu
                }
            }
            shareRows(stacked: stacked)
          }
        }
    }

    /// The Folder pop-up, worded like New profile's: each folder with who is signed in there, the one in use ticked,
    /// other profiles' dimmed with their name, then "Choose another folder…".
    private var folderMenu: some View {
        Menu {
            ForEach(model.choices(model.configFolders, current: entry.configDir), id: \.path) { c in
                if let owner = FolderRules.configOwner(c.path, among: model.accounts, except: entry.id) {
                    Button("\(c.path)   \(owner.name)'s") {}.disabled(true)
                } else if FolderKey.canonical(c.path) == FolderKey.canonical(entry.configDir) {
                    Toggle("\(c.path)   \(NewAccountSetup.folderWho(c.path))", isOn: .constant(true))   // the menu's own tick
                } else {
                    Button("\(c.path)   \(NewAccountSetup.folderWho(c.path))") { useFolder(c.path) }
                }
            }
            Divider()
            Button("Choose another folder…") { useFolder(pickFolder()) }
        } label: { MenuWell(text: entry.configDir.isEmpty ? "Choose…" : entry.configDir, mono: true, fill: true) }
        .faceMenuFill()
        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }

    /// Share from and Shared, as New profile shows them for a new folder, here read from the folder as it is: which
    /// items are links into another Claude Code folder. Only for a folder that shares from another (not ~/.claude, the
    /// usual source). Read only in this release: cl_audit can't tell its own links from ones made by hand, and it
    /// never deletes or moves anything in a Claude Code folder, so the line under them says how to change them.
    @ViewBuilder func shareRows(stacked: Bool) -> some View {
        let items = NewAccountSetup.sharedItems(in: entry.configDir)
        let linked = items.compactMap { i -> (SharedItem, String)? in
            if case .linked(let from) = i.state { return (i.item, from) }
            return nil
        }
        let sources = Array(Set(linked.map(\.1))).sorted()
        if !Account(entry).isDefaultDir {
            SRow(label: "Share from", info: "The Claude Code folder this profile's folder links some items from (instructions, agents, skills, commands, memory & history), so edits there show up here too. Sign-in, plugins and usage stay separate.", stacked: stacked) {
                Text(sources.isEmpty ? "nothing: every item is its own" : sources.joined(separator: ", "))
                    .font(sources.isEmpty ? .system(size: 12) : .system(size: 11.5, design: .monospaced))
                    .foregroundStyle(sources.isEmpty ? face.muted : face.soft)
                    .lineLimit(1).truncationMode(.tail)
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            if !linked.isEmpty {
                SRow(label: "Shared", info: "The items that are links into the folder above; the rest are this folder's own. cl_audit makes these links when it creates a folder (New profile) and doesn't change them afterwards.", stacked: stacked) {
                    Text(linked.map(\.0.title).joined(separator: ", "))
                        .font(.system(size: 12)).foregroundStyle(face.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
                }
            }
            if !sources.isEmpty {
                rowLine("To change them, add or remove the links in \(entry.configDir) in Finder.")
            }
        }
    }

    /// The profile's one value (ProfileShow, as the card, the menu bar and the Dock icon draw it): the in-use box draws it.
    var show: ProfileShow { _ = model.tick; return ProfileShow.load(entry) }

    /// The profile's account as its record says it (AccountResolver): the in-use box and its lines show this.
    var view: AccountView { show.view }
    /// The in-use box's profile as the card has it (its lamp, line, numbers and notice with its key): the box draws this.
    var inUseRow: AccountRow { AccountRow(entry: entry, show: show) }
    /// The in-use box's plan: the record's (ProfileShow.plan), or in the split the one the profile remembers for the app's
    /// account (activePlan).
    var inUsePlan: String? { entry.activePlan(view, recordPlan: show.plan) }
    /// The red in-use box's key: Sign in… when the value has a key (as the card's); none while the box isn't red.
    var inUseSignInKey: Bool {
        guard let n = UsageNotice.of(inUseRow), n.tone == .red else { return false }
        return n.key == .signIn
    }

    /// Account: one row for everything about this folder's sign-in, first in the card (as on New profile). Its value is
    /// the pop-up, drawn like the Folder one; only when something needs a choice, the keys for it sit under the pop-up
    /// in the same row (wrapping in a narrow column), with one grey line under the row. Renew sign-in is a pop-up item.
    @ViewBuilder var accountRows: some View {
        // "was X, now on standby": only while X is on standby in the boxes too (never the active account or Claude Code's)
        let linkedLately: (was: String, at: Date)? = entry.seat.flatMap { s in
            guard let was = s.was, let at = s.linkedAt, Date().timeIntervalSince(at) < 7 * 86400,
                  view.mayCallStandby(was, id: entry.standby.first { ($0.seat?.email ?? $0.email).lowercased() == was.lowercased() }?.seat?.account)
            else { return nil }
            return (was, at)
        }
        // the accounts: the boxes take the card's width, under the card's own ACCOUNTS header (no label of their own)
            VStack(alignment: .leading, spacing: 8) {
                ClaudeMissingLine(model: model)          // every sign-in key below needs Claude Code: say so when it isn't there
                // a switch of this profile running, or refused before anything: one line, the Switch page's strip words
                SwitchStripLine(runner: model.runner(of: entry.id))
                if let n = entry.accountNote { accountNoteRow(n) }
                // the split by hand: Terminal's account and the Claude app's are in the amber band at the card's top (codeCard)
                if !splitBand {
                    inUseBox
                        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.top] }
                    // Claude Code's account while the Claude app is still on another (right after a switch): its own row
                    if let code = view.codeRow { codeBox(code) }
                }
                // the others, the one a full limit offers first on top (held still while one is selected); click one to
                // select it, again to deselect
                ForEach(standbyOrder) { s in standbyBox(s) }
                if !standbyOrder.isEmpty, picked == nil {
                    Text("Click a standby account to select it, then Switch account.")
                        .font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                }
                addAccountRow
                usualAppNote
                leftoverRows
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        // one grey line, worded like New profile's and short enough for one line in a 460 pt column
        if mismatch {
            rowLine("The Keychain's sign-in is another account than the folder's .claude.json names.")
        } else if status?.state == "denied" {
            rowLine(FetchState.deniedWords, color: face.caution)
        } else if status?.state == "unreadable" {
            rowLine(Self.unreadableWords(version: model.claudeVersion), color: face.caution)
        } else if let l = linkedLately {
            rowLine(linkedWords(was: l.was, at: l.at))
        }
        // (the account in use being another profile's too is said in its IN USE box: inUseBox, FolderRules.inUseNote)
        // the Claude app on another account than Claude Code: the in-use box shows the app's account and says whose the
        // numbers are ("Usage: Claude Code on b…"), no red, nothing to choose
    }


    // MARK: Accounts (Accounts.swift): the one in use, the standby ones found on this Mac (AccountList.swift)

    /// The IN USE box's last line: which other profiles have the profile's linked account too (FolderRules.inUseNote), by
    /// the profiles file's links, as the list's line did; the box itself reads no seat (its account is the record's answer).
    var sharedInUseNote: String? {
        FolderRules.inUseNote(FolderRules.seatSharers(entry.seat, among: model.accounts, except: entry.id))
    }

    /// The account in use: its address as the pop-up it always was (the account Claude Code in the folder is signed in
    /// to, ticked; logging back in to the profile's own; Renew sign-in), its plan, IN USE, its limits as bars, and the one
    /// key a problem needs.
    var inUseBox: some View {
        // the active account and the one line of state, from the profile's record (AccountResolver)
        let v = view
        // Claude Code on another account than the Claude app: this box is the app's account, whatever Claude Code's sign-in
        // says (expired, another address); that is said, with its key, on Claude Code's own row (codeBox)
        let split = v.codeRow != nil
        let title = Self.inUseTitle(v, state: status?.state, loginEmail: status?.loginEmail, expected: expected, mismatch: mismatch)
        let (tint, icon): (Color?, String?) = title.tone == .danger ? (face.danger, "exclamationmark.triangle.fill")
            : title.tone == .caution ? (face.caution, "clock.badge.exclamationmark") : (nil, nil)
        let shown = title.text
        let plan = inUsePlan.map(Account.planWords)
        // the one value: the lamp (off while the sign-in needs the person, can't be read, or is on another account or
        // another profile's, whether or not that profile is still found by its name), the key, the line, the numbers
        let row = inUseRow, show = row.show
        let ok = row.lit
        // the card's notice (CardParts.swift): red when Terminal's sign-in is on another account or gone, amber when it
        // can't be read yet or a switch waits for the Claude app
        let notice = UsageNotice.of(row)
        let red = notice?.tone == .red
        let switching = show.display.split?.switchWaits == true
        return AccountBox(lamp: ok ? FaceTheme.ledOn : nil, badge: "In use", badgeTone: red ? .warn : ok ? .ok : .warn,
                          detail: [plan].compactMap { $0 }.joined(separator: " · "), inUse: true,
                          rest: picked != nil && !red, alert: red,
                          // while a standby is selected, a click anywhere on it (not its address pop-up or keys) clears
                          // the selection, as a second click on the selected row does; with nothing selected, nothing
                          tap: StandbyPick.inUseTap(picked) { clearPick() },
                          tapHelp: StandbyPick.clearHelp, tapName: StandbyPick.clearName) {
            loginPopUp(shown, tint: tint, icon: icon)
        } content: {
            if red, let notice {
                // the sign-in is on another account or gone: the card's heading and sentence, and the reddish Sign in…
                VStack(alignment: .leading, spacing: 3) {
                    Text(notice.heading).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.danger)
                    BoxNote(text: notice.line, size: 12, tone: .danger).fixedSize(horizontal: false, vertical: true)
                }
                // the value's key, as the card's (none in the split with the app's account known by its id only: the line
                // says what to do)
                if inUseSignInKey { logInKey(email: show.loginAddress) }
            } else if switching, let code = v.codeRow {
                // a switch waits for the Claude app: this account stays in use until then (Claude Code's row is lit below)
                BoxNote(text: "In use until the switch to \(AddressSettings.words(code)) finishes.", size: 11.5)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // signed out or expired: that one line, in the box only, with Log in… (never "no numbers yet")
                limitsOrWhy(row.limits, credits: row.usage?.credits, status, none: status?.state == "noLogin" ? noSignInWords
                                                       : status?.state == "expired" ? "The sign-in ran out: Sign in…, or turn on Renew sign-in." : nil,
                            creditsOld: row.show.creditsOld())
                // signed out or expired: that line alone says it (no "Claude Code's account shows" beside it)
                if let n = row.line, !["noLogin", "expired"].contains(status?.state) {
                    BoxNote(text: n, size: 10.5).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !red && !split { signInKeys(email: inUseKeyAddress) }
            signInAgainLine
            // another profile has this account too (shared seats): a fact, the box's last line in the info cyan, the way a
            // standby box ends with "Last used on …"; nothing under the list
            if let shared = sharedInUseNote {
                BoxNote(text: shared, tone: .info).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The in-use account's address as the pop-up it always was (the account Claude Code in the folder is signed in to,
    /// ticked; logging back in to the profile's own; Renew sign-in): the in-use box's title, and the Claude app's row's in
    /// the split's band.
    func loginPopUp(_ shown: String, tint: Color? = nil, icon: String? = nil) -> some View {
        Menu {
            ForEach(loginItems) { it in
                switch it.kind {
                case .divider: Divider()
                case .toggle(let on):
                    Toggle(it.title, isOn: Binding(get: { on }, set: { _ in it.action() })).disabled(!it.enabled)
                case .item:
                    if it.checked { Toggle(it.title, isOn: .constant(true)) }      // drawn with the menu's own tick
                    else { Button(it.title, action: it.action).disabled(!it.enabled) }
                }
            }
        } label: { AccountBoxTitle(text: shown, tint: tint, icon: icon) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: the split by hand (the Claude app and Terminal on different accounts): both rows in one amber band

    /// The split by hand, Terminal signed in and no switch waiting for the Claude app (the card's link says it, UsageNotice):
    /// Terminal's account and the Claude app's sit in one amber band, each with the key for the sign-in it is missing. A switch
    /// waiting for the app, or Terminal signed out or expired, keep the rows as they were.
    var splitBand: Bool { view.codeRow != nil && UsageNotice.of(inUseRow)?.link != nil }

    /// The band: the amber headline and the two lines under it once, then Terminal's account, then the Claude app's. At the very
    /// top of the Claude Code panel (SCard's `top`: the fill from the panel's top edge, inside its rounded corners, edge to
    /// edge), no bar on its left; the boxes inside stay the normal dark. A link to the profile's Settings ▸ Accounts lands
    /// here (SettingsLink.splitBand).
    func splitBandRows(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SplitUsage.bandHead).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(SplitAmber.headline(face))
                Text(SplitUsage.bandWhy).font(.system(size: 11.5)).foregroundStyle(SplitAmber.sub(face))
                Text(SplitUsage.bandFix).font(.system(size: 11.5)).foregroundStyle(SplitAmber.sub(face))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 2)
            splitTerminalBox(code)
            splitAppBox
        }
        .id(SettingsLink.splitBand)
    }

    /// One of the band's two keys: the metal compact key with an amber dot, its label centred in the width both labels
    /// share: both labels laid in one place, hidden, under the shown one, so the two keys are one width (the wider label's,
    /// in the key's own font on every face) and still sized to their labels.
    func splitKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(SplitUsage.appSignInKey).hidden()
                Text(SplitUsage.terminalSignInKey).hidden()
                Text(title)
            }
        }
        .buttonStyle(PillButtonStyle(tint: FaceTheme.ledAmber, compact: true)).fixedSize()
    }

    /// Terminal's account in the band: amber lamp, TERMINAL lit green and APP red, its numbers (read through Terminal's
    /// sign-in), and "Sign the Claude app in", which opens the Switch page for it (always offered: AccountEntry.codeTarget;
    /// the page says what's missing). Not selectable: while a standby is selected, a click on it (not its key) clears that,
    /// as on the normal in-use box; otherwise a click does nothing.
    func splitTerminalBox(_ code: String) -> some View {
        let own = codeStatus
        let pick = splitSwitchTarget(code)
        return AccountBox(lamp: FaceTheme.ledAmber, badge: "", detail: (own?.plan).map(Account.planWords), inUse: true, split: .terminal,
                          tap: StandbyPick.inUseTap(picked) { clearPick() },
                          tapHelp: StandbyPick.clearHelp, tapName: StandbyPick.clearName) {
            AccountBoxTitle(text: code)
        } content: {
            limitsOrWhy(own, entry: entry, none: nil)
            splitKey(SplitUsage.appSignInKey) { if let p = pick { model.showSwitch(AccountEntry.switchKey(entry.id, p.id)) } }
                .disabled(pick == nil)
                .help("Opens the Switch page. The Claude window closes, its sessions move to Terminal's account, and you sign the app in there.")
        }
    }

    /// The Switch page key of Terminal's account in the band: its standby entry, else Terminal's own account (codeTarget).
    func splitSwitchTarget(_ code: String) -> StandbyAccount? {
        entry.standby.first { ($0.seat?.email ?? $0.email).lowercased() == code.lowercased() } ?? entry.codeTarget(view)
    }

    /// The Claude app's account in the band: amber lamp, TERMINAL bright red and APP lit green, no numbers (cl_audit reads
    /// only through Terminal), its address as the in-use pop-up, and "Sign Terminal in": Terminal's own sign-in with the
    /// app's address filled in (ProfileShow.loginAddress); while the app's account is known by its id only, one line instead.
    var splitAppBox: some View {
        let v = view
        // while a standby is selected, a click on it (not its key or address pop-up) clears that; otherwise nothing
        return AccountBox(lamp: FaceTheme.ledAmber, badge: "", detail: inUsePlan.map(Account.planWords), inUse: true, split: .app,
                          tap: StandbyPick.inUseTap(picked) { clearPick() },
                          tapHelp: StandbyPick.clearHelp, tapName: StandbyPick.clearName) {
            loginPopUp(v.label ?? (v.recordTooLarge ? "account not known (record too large)" : "not signed in yet"))
        } content: {
            if let address = show.loginAddress {
                splitKey(SplitUsage.terminalSignInKey) { signInAgain(email: address) }
                    .disabled(signingIn)
                    .help("Sign Terminal in to this account.")
            } else {
                // the app's account known by its id only: a sign-in can't be filled in, so one line instead of the key
                BoxNote(text: SplitUsage.appUnknownWords).fixedSize(horizontal: false, vertical: true)
            }
            signInAgainLine
        }
    }

    /// The address the in-use box's Log in… fills in (ProfileShow.loginAddress).
    var inUseKeyAddress: String? { show.loginAddress }
    /// The address Claude Code's own row's Log in… fills in: that row is about Claude Code's own account, the folder's.
    var codeKeyAddress: String? { expected }

    /// The one key Claude Code's sign-in needs, under the box of the account it is on: Log in… (another address, signed
    /// out, expired), or Refresh now (the Keychain's read denied, or not readable). `email`: the address its Log in… fills in
    /// (the in-use box's: ProfileShow.loginAddress; Claude Code's own row's: the folder's own, `expected`).
    @ViewBuilder func signInKeys(email: String?) -> some View {
        if mismatch || status?.state == "noLogin" || status?.state == "expired" {
            logInKey(email: email)
        } else if status?.state == "denied" || status?.state == "unreadable" {
            // the sign-in is there: not Log in…, but a fresh read (Refresh now), after allowing cl_audit Agent
            Button("Refresh now") { DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: entry.id, userInfo: nil, deliverImmediately: true) }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true))
        }
    }

    enum TitleTone { case plain, danger, caution }
    /// The IN USE box's title. While Claude Code is on another account than the Claude app (AccountView.codeRow), always the
    /// active account: Claude Code's address, expired or not, is its own row's. Otherwise as before: another address than
    /// the folder's, an expired sign-in, else the active account.
    static func inUseTitle(_ v: AccountView, state: String?, loginEmail: String?, expected: String?, mismatch: Bool) -> (text: String, tone: TitleTone) {
        let active = v.label ?? (v.recordTooLarge ? "account not known (record too large)" : "not signed in yet")
        if v.codeRow != nil { return (active, .plain) }
        if mismatch { return (loginEmail ?? "another account", .danger) }
        if state == "expired" { return (loginEmail ?? expected ?? "expired", .caution) }
        return (active, .plain)
    }

    /// Sign in… on the account in use (its box's key, its pop-up's item): the same watch a switch has (SwitchRunner),
    /// said here while it runs and when it ended.
    @ViewBuilder var signInAgainLine: some View {
        let r = model.runner(of: entry.id)
        if signingIn {
            // this profile's sign-in window is open (SignInWindow): its line and Cancel come first, whatever an earlier switch's
            // line (ended, or never reset) says
            HStack(spacing: 8) {
                BoxNote(text: "Signing in: finish it in Terminal and the browser.", tone: .caution).lineLimit(1)
                Spacer(minLength: 6)
                Button("Cancel") { model.cancelSignIn(entry.id) }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            }
        } else if r.goal?.again == true {
            switch r.phase {
            case .waiting:
                HStack(spacing: 8) {
                    BoxNote(text: "Signing in: finish it in Terminal and the browser.", tone: .caution).lineLimit(1)
                    Spacer(minLength: 6)
                    Button("Cancel") { r.cancel() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                }
            // ended: the account it had or the Claude app's (asked for) muted and for a while, another account amber with its
            // address, no sign-in and a failure as they were (SwitchRunner.againLine); a sign-in again moves nothing
            case .reached, .other, .timedOut, .failed, .ready, .closing, .moving, .undone: AgainEndedLine(runner: r)
            }
        } else if let shown = model.signIns[entry.id] {
            // a sign-in window of Settings' own keys (SignInWindow), in the same words and tones as the one above
            switch shown {
            case .waiting: EmptyView()          // (above)
            case .said(let said):
                // a signed-in result is the one asked for: muted, whoever else has the account (said once, in the IN USE box)
                BoxNote(text: said.text, size: said.kind == .signedIn ? 10.5 : 11.5, tone: said.tone)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A standby account: its address (a pop-up with Switch to it… and Forget…), its plan, STANDBY, and when it was last
    /// in use. No limits: it is remembered signed out, so nothing reads it.
    func standbyBox(_ s: StandbyAccount) -> some View {
        let name = entry.name.isEmpty ? "this profile" : entry.name
        // unlit; clicked, its row lights and the Switch account key takes the place of "Standby"
        let selected = picked == s.id
        let line = standbyWords(s, name: name)
        return AccountBox(lamp: nil, badge: "Standby", detail: s.plan.map(Account.planWords),
                          unlit: !selected, selected: selected, litBadge: "Switch account",
                          litAction: { model.showSwitch(AccountEntry.switchKey(entry.id, s.id)) },
                          // a click anywhere on the row selects it (again: deselects); the address pop-up and the lit
                          // key are their own controls and never select or deselect
                          tap: { toggle(s) }, tapHelp: selected ? "Click to deselect" : "Click to select, then Switch account") {
            Menu {
                Button("Switch to it…") { model.showSwitch(AccountEntry.switchKey(entry.id, s.id)) }
                Divider()
                Button("Forget…") { forgetStandby(s) }
            } label: { AccountBoxTitle(text: s.label) }
            // hugs the address (a long one shortens with "…" rather than pushing the badge out)
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
        } content: {
            BoxNote(text: line + ".").fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A standby box's one line, all it says under its address: when it was last in use here, never any numbers (a standby
    /// account is never read).
    func standbyWords(_ s: StandbyAccount, name: String) -> String {
        s.lastInUse.map { "Last used on \(name) " + AccountBook.ago($0) }
            ?? (s.seat == nil ? "Remembered by its address: it signs in when you switch to it" : "Not used on \(name) yet")
    }

    /// Selects a standby account, or deselects it on a second click (the order is held still while one is selected).
    private func toggle(_ s: StandbyAccount) {
        let next = StandbyPick.afterRowClick(picked, row: s.id)
        if next == nil { clearPick(); return }
        if picked == nil { heldOrder = AccountBook.offerOrder(entry.standby).map(\.id) }
        picked = next
    }

    /// Back to nothing selected (the in-use box's click, or a second click on the selected row).
    private func clearPick() { picked = nil; heldOrder = [] }

    /// Claude Code's account while the Claude app is still on another one (AccountView.codeRow): its address, its plan, the
    /// numbers (they are its, read through Claude Code's sign-in) and what's left to do. Unlit: the active account is the
    /// app's (the in-use box above).
    func codeBox(_ code: String) -> some View {
        let r = model.runner(of: entry.id)
        let goal = [SwitchRunner.Phase.ready, .undone].contains(r.phase) ? nil : r.goal
        let target = Self.switchTarget(goal: goal, newest: newestSwitch, standby: entry.standby, code: code, codeAccount: view.codeAccount)
        // Claude Code's own record: in the split the profile's headline record has no numbers (SplitUsage), its row has them
        let own = codeStatus
        // a switch to it waiting for the Claude app: lit SWITCHING TO, whose key opens the Switch page (which says what's
        // left); the row itself takes no click. A split by hand: a standby account signed in to Claude Code in Terminal,
        // so it shows its numbers
        let switching = target.map { $0.lowercased() == code.lowercased() } ?? false
        // its standby entry, else (none: a switch made elsewhere put the folder on it) Claude Code's own account as the target
        let pick = entry.standby.first { ($0.seat?.email ?? $0.email).lowercased() == code.lowercased() } ?? entry.codeTarget(view)
        // like every standby row: a click anywhere selects it (again: deselects), and the lit key opens the Switch page
        let chosen = !switching && pick.map { picked == $0.id } == true
        return AccountBox(lamp: nil, badge: "Standby", detail: (own?.plan).map(Account.planWords), unlit: !(switching || chosen),
                          selected: switching || chosen, litBadge: switching ? "Switching to" : "Switch account",
                          litAction: pick.map { p in { model.showSwitch(AccountEntry.switchKey(entry.id, p.id)) } },
                          tap: switching ? nil : pick.map { p in { toggle(p) } },
                          tapHelp: switching || pick == nil ? nil : chosen ? "Click to deselect" : "Click to select, then Switch account") {
            AccountBoxTitle(text: code)
        } content: {
            // its sign-in signed out or expired: that one line (A3), with its key; else the numbers (they are its)
            limitsOrWhy(own, entry: entry, none: own?.state == "noLogin" ? noSignInWords
                                                : own?.state == "expired" ? "The sign-in ran out: Sign in…, or turn on Renew sign-in." : nil)
            if let n = AccountView.of(own).line, !["noLogin", "expired"].contains(own?.state) {
                BoxNote(text: n, size: 10.5).fixedSize(horizontal: false, vertical: true)
            }
            // only a switch that didn't finish says more here (the Switch page has the rest)
            if let t = target, t.lowercased() != code.lowercased() {
                BoxNote(text: AccountView.codeRowWords(code: code, target: t), size: 10.5, tone: .caution).fixedSize(horizontal: false, vertical: true)
            }
            signInKeys(email: codeKeyAddress)
        }
        // the profile's newest switch, read off the main thread (as the Sessions card reads them), again as things change
        .task(id: "\(entry.id) \(model.tick) \(model.switchChanges)") {
            let id = entry.id
            // another profile shown: the last one's switch goes at once, not on the next load
            if let n = newestSwitch, n.profile != id { newestSwitch = nil }
            let found = await Task.detached(priority: .utility) { SwitchEngine.receipts(profile: id).first }.value
            // a load for a profile no longer shown (the task was cancelled meanwhile) never lands on the new one
            guard !Task.isCancelled, found.map({ $0.profile == id }) ?? true else { return }
            newestSwitch = found
        }
    }
    @State private var newestSwitch: SwitchReceipt?

    /// The account the profile's current switch went for: the runner's goal while it has one going or just ended (nil for a
    /// sign-in again); else (after a restart) the profile's newest switch: when it went to Claude Code's account (`code`,
    /// id `codeAccount`), linked or still open, that account (the finish line: only the Claude app is left); when it is
    /// still open and went to another, that one, by the standby entry it names, else by its account ("didn't finish").
    /// nil otherwise: an older switch never names it, a closed one to another account neither, and a sign-in by hand has
    /// none. A linked switch says it for a day after it was linked (the resolver's split keeps the same day): after that the
    /// Claude app left on the other account is no longer "the finish line" of that switch.
    static func switchTarget(goal: SwitchRunner.Goal?, newest: SwitchReceipt?, standby: [StandbyAccount],
                             code: String?, codeAccount: String?, now: Date = Date()) -> String? {
        if let g = goal { return g.standby == nil || g.wantedEmail.isEmpty ? nil : g.wantedEmail }
        guard let r = newest, r.undone == nil, r.leftAsIs == nil else { return nil }
        let linkedLately = r.linkedLately(now: now) ?? false
        if let c = code, let id = codeAccount, AccountID.same(r.to.account, id), linkedLately || r.unfinished { return c }
        guard r.unfinished else { return nil }
        let s = standby.first { $0.id == r.standby } ?? standby.first { s in s.seat.map { r.to.same($0) } ?? false }
        return s.map { $0.seat?.email ?? $0.email }
    }

    /// In the order a full limit offers them (AccountBook.offerOrder); while one is selected, the order it had then, so the
    /// boxes don't move under the pointer.
    private var standbyOrder: [StandbyAccount] {
        let now = AccountBook.offerOrder(entry.standbyRows(by: view))    // never the account in use, nor Claude Code's, on standby too
        guard picked != nil, !heldOrder.isEmpty else { return now }
        let at = Dictionary(heldOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return now.enumerated().sorted { (at[$0.element.id] ?? Int.max, $0.offset) < (at[$1.element.id] ?? Int.max, $1.offset) }.map(\.element)
    }

    /// The limits as the dashboard draws them, or one line why there are none yet.
    @ViewBuilder func limitsOrWhy(_ st: StatusRecord?, entry e: AccountEntry, none: String?) -> some View {
        limitsOrWhy(Limit.card(st, entry: e), credits: st?.credits, st, none: none,
                    creditsOld: st?.creditsOld(pollMinutes: e.pollMinutes) ?? false)
    }

    /// The same for limits already decided (the in-use box: the one value's, AccountRow.limits); `st`: the record, for its
    /// problem's words; `creditsOld`: the credits read past the bars' grey threshold (their bar in grey).
    @ViewBuilder func limitsOrWhy(_ limits: [Limit], credits: Credits?, _ st: StatusRecord?, none: String?, creditsOld: Bool = false) -> some View {
        if limits.contains(where: { $0.p != nil }) {
            CardLimits(limits: limits, design: DashboardPrefs.shared.cardStyle, credits: credits, creditsOld: creditsOld)
        } else {
            BoxNote(text: none ?? st?.problem ?? "No numbers yet: the agent reads them within a few minutes.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// No Add account: the accounts found on this Mac are listed by themselves (AccountList). A brand-new account: Claude
    /// Code's own sign-in on the profile's folder with no address filled in; what signs in is the account in use (the one
    /// before goes on standby).
    @ViewBuilder var addAccountRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { newAccountKey; oneAtATime }
            VStack(alignment: .leading, spacing: 5) { newAccountKey; oneAtATime }
        }
    }

    private var oneAtATime: some View {
        Text("Accounts found on this Mac are listed here by themselves.").font(.system(size: 11)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var newAccountKey: some View {
        Button("+ Sign in with another account…") {
            // a folder that is gone is never made again: nothing starts, the line says so (A4)
            if let why = ClaudeCLI.goneLine(entry.configDir) { model.message = why }
            else if let claude = model.requireClaude() { model.startSignIn(claude, entry: entry, email: nil) }
        }
        .buttonStyle(.link).font(.system(size: 12)).fixedSize()      // a link, not a big key (approved sketch)
        .disabled(signingIn)                                         // one sign-in at a time on a folder
        .help("Claude Code's sign-in in Terminal on \(entry.configDir), no address filled in. The account that signs in becomes the one \(entry.name.isEmpty ? "this profile" : entry.name) works on; the one before goes on standby.")
    }

    /// Forget… on a standby account: asks first, then takes it off this profile, and the accounts found on this Mac don't
    /// bring it back. Nothing on disk changes; it is the account in use again whenever it signs in to this profile's folder.
    func forgetStandby(_ s: StandbyAccount) {
        guard Self.forgetAlert(s, profile: entry.name).runModal() == .alertFirstButtonReturn else { return }
        entry.standby.removeAll { $0.id == s.id }
        if let seat = s.seat {
            let k = AccountList.key(seat)
            if !entry.forgotten.contains(k) { entry.forgotten.append(k) }
        }
        if picked == s.id { picked = nil }
    }

    /// The Forget… question for a standby account. An alert's text can't blur, so while addresses are hidden it says "hidden
    /// address" and the address itself sits in an accessory view that shows it only while the pointer is on it (AddressLabel,
    /// which follows Show emails); with Show emails on the address is in the text. `blur`: a test override of the setting.
    static func forgetAlert(_ s: StandbyAccount, profile: String, blur: Bool? = nil) -> NSAlert {
        let a = NSAlert()
        let hidden = AddressSettings.hides(s.label) && (blur ?? AddressPrivacy.shared.blur)
        a.messageText = AddressText.sentence("Forget {}?", addresses: [s.label], blur: hidden)
        if hidden { a.accessoryView = AddressLabel(address: s.label, blur: blur) }
        a.informativeText = "\(profile.isEmpty ? "This profile" : profile) stops listing it. Nothing on this Mac changes; signing in to it in this profile's folder brings it back."
        a.addButton(withTitle: "Forget"); a.addButton(withTitle: "Cancel")
        return a
    }

    /// Login's (i): what it is, the pop-up, and Renew sign-in (now an item in the pop-up).
    var loginInfo: String {
        "The claude.ai accounts this profile has. Its Claude Code folder holds one sign-in at a time: IN USE is the account signed in there, and the only one whose limits cl_audit reads. The others are STANDBY: signed out, with no folder of their own, so they show no limits, only when they were last used. They are found on this Mac by themselves, the way claude-transplant finds them: the Claude window's sessions folders, Claude Code's records and their backups, and the transcripts; Forget… takes one off. Switching to one (the Switch page) moves the Claude window's Code sessions and scheduled tasks to it inside this profile's folder, with a backup first and Undo, then signs Claude Code in again on the same folder as that account; the account it leaves goes on standby. Whatever account signs in to the folder, even from Terminal, is the one in use: cl_audit follows it at once. An account can be in more than one profile. Each of them shows the same numbers. cl_audit's background agent reads the sign-in from the Keychain, read-only, the same way Claude Code does; no new Keychain permission, and no sign-in is ever copied. cl_audit itself never reads or writes Keychain items during a switch; Claude Code's own sign-in updates its own item.\n\nRenew sign-in (in the account in use's pop-up): Claude Code's sign-in uses a short-lived access key, which Claude Code swaps for a fresh one whenever it runs. cl_audit only reads that key, so after a while without Claude Code it runs out and the usage stops updating. On: cl_audit then runs Claude Code once in the background (a one-line prompt, \"Reply with OK.\", on Haiku, nothing saved) so it swaps the key; at most every 30 min, using a sliver of this profile's usage. Off: the usage waits until you next use Claude Code."
            + (model.claudeKnownMissing ? " Needs Claude Code installed; it wasn't found." : "")
            + (status?.renewNote.map { "\nLast: \($0)" } ?? "")
    }

    /// The standby account clicked in Accounts: its row lights and its Switch account key opens the Switch page.
    @State var picked: String?
    @State private var heldOrder: [String] = []


    /// The account in use is also the one the usual Claude app is signed in to (~/.claude holds it), but this profile opens its
    /// own window: said once on the Accounts card, with the way to the default-profile offer. Gone once the offer is dismissed.
    @ViewBuilder var usualAppNote: some View {
        let usual = Account.signedInSeat(configDir: "~/.claude")  // drawn every few seconds: the record is read when it changed
        // Claude Code's account as the profile's record says it, and only while it is the account shown in use: never a
        // note about the stored account under another address
        let v = view
        let code = v.numbersOwner?.lowercased()
        if entry.desktop == .separate, entry.claudeWindow, !DefaultProfile.dismissed, !["noLogin", "expired"].contains(status?.state),
           let code, code == usual?.email?.lowercased(),
           code == v.label?.lowercased() {
            VStack(alignment: .leading, spacing: 5) {
                Text("This account is also what the usual Claude app and the claude command in Terminal use (~/.claude), but \(entry.name.isEmpty ? "this profile" : entry.name) opens its own window, so Claude opened from the Dock shows other sessions.")
                    .font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
                Button("Default profile") { model.showDefaultProfile() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Make the default profile")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
        }
    }

    /// What "no sign-in" says: the folder has none (its standby accounts are kept).
    var noSignInWords: String {
        entry.standby.isEmpty ? "No Claude Code sign-in in this folder yet."
                              : "Signed out: no Claude Code sign-in in this folder. Its standby accounts are remembered."
    }

    /// The sign-in is there but isn't in a form cl_audit knows: with Claude Code's version when it's known.
    static func unreadableWords(version: String?) -> String {
        guard let v = version, !v.isEmpty else { return FetchState.unreadableWords }
        return "Signed in, but the sign-in isn't in a form cl_audit knows (Claude Code \(v)): Refresh now, or sign in again from Terminal."
    }

    /// "Sign in…" (the one key for a lost, expired or signed-out sign-in, as everywhere): Claude Code's own sign-in in
    /// Terminal on the profile's folder, with the account in use's address filled in, watched like a switch
    /// (SwitchRunner.signInAgain); with no account known, a plain sign-in.
    func logInKey(email: String?) -> some View {
        Button("Sign in") { signInAgain(email: email) }
            .buttonStyle(FaceKeyStyle(tint: .red))
            .disabled(signingIn)
    }

    /// This profile's sign-in window (SignInWindow) is open: its other sign-in keys wait for it (one sign-in at a time on a
    /// folder; its own line below has Cancel).
    var signingIn: Bool { model.signIns[entry.id] == .waiting }

    /// `email`: the address to sign in to, as given (the in-use box's: ProfileShow.loginAddress); nil: the plain sign-in with no address filled in, as the card's.
    func signInAgain(email: String?) {
        guard !signingIn else { return }          // its window is open: no second sign-in on the folder
        // a folder that is gone is never made again: nothing starts, the line says so (A4)
        if let why = ClaudeCLI.goneLine(entry.configDir) { model.message = why; return }
        if let email { model.runner(of: entry.id).signInAgain(email: email); return }
        if let claude = model.requireClaude() { model.startSignIn(claude, entry: entry, email: nil) }
    }

    /// The folders an earlier cl_audit made for this profile's accounts (Leftovers.swift), each still there: Move to
    /// Trash… (asks first, says what is in it, names its Keychain item), or Show in Finder for one that holds sessions
    /// (never offered for the Trash); Keep it (cl_audit stops asking).
    @ViewBuilder var leftoverRows: some View {
        let list: [Leftovers.Folder] = { _ = model.tick; return Leftovers.offered(entry, among: model.accounts, inside: { leftoverCounts.inside($0) }) }()
        let paths = list.map(\.path)
        let key = paths.map { "\($0)|\(LeftoverCounts.stamp($0).hashValue)" }.joined(separator: "\n")
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Folders from before").font(.system(size: 9, weight: .semibold)).tracking(1.4).textCase(.uppercase)
                    .foregroundStyle(face.muted)
                ForEach(list) { f in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Leftovers.line(f)).font(.system(size: 11.5)).foregroundStyle(face.soft)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            Button("Keep it") { entry = Leftovers.dropping(f.path, from: entry) }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize()
                                .help("Keeps the folder and stops this list asking about it")
                            if f.trashable {
                                Button("Move to Trash") { trashLeftover(f) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            } else {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expand(f.path))]) }
                                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(face.text.opacity(0.05)))
                }
            }
            .padding(.top, 4)
            .onAppear { leftoverCounts.recount(paths) }
            .task(id: key) { leftoverCounts.refresh(paths) }
        }
    }

    func trashLeftover(_ f: Leftovers.Folder) {
        let q = Leftovers.question(f)
        let a = NSAlert()
        a.messageText = q.title
        a.informativeText = q.detail
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if let why = Leftovers.trash(f, among: model.accounts) { model.message = why; return }
        entry = Leftovers.dropping(f.path, from: entry)
    }

    /// An account that moved between this profile and another one (AccountNote): the line and OK, which takes it away.
    func accountNoteRow(_ n: AccountNote) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                BoxNote(text: n.words, tone: .caution).lineLimit(1)
                Spacer(minLength: 6)
                Button("OK") { entry.accountNote = nil }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                BoxNote(text: n.words, tone: .caution).fixedSize(horizontal: false, vertical: true)
                Button("OK") { entry.accountNote = nil }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            }
        }
    }

    /// One grey line under a row, the card's width.
    func rowLine(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
    }

    /// "Linked today 14:32 · was …. Stays with …: …, and the window's earlier Code sessions (how-to). To watch … again,
    /// give it a profile with New profile."
    func linkedWords(was: String, at: Date) -> AttributedString {
        let w = AddressSettings.words(was)
        var a = AttributedString("Switched \(Self.when(at)) · was \(w), now on standby. Stays with \(w): a CI token from claude setup-token, connectors, cloud sessions, and the sessions it ran (")
        var howTo = AttributedString("how-to")
        howTo.link = URL(string: "https://github.com/n-uf/cl_audit#moving-a-profile-to-another-account")
        a += howTo + AttributedString(").")
        return a
    }

    func rowLine(_ s: AttributedString) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
    }

    /// One line of the Account pop-up.
    struct LoginItem: Identifiable {
        enum Kind { case item, divider, toggle(Bool) }
        var id: String
        var title = ""
        var checked = false
        var enabled = true
        var kind = Kind.item
        var action: () -> Void = {}
    }

    /// The address the pop-up's Sign in… signs in to: the one value's (ProfileShow.loginAddress: the folder's, in the split
    /// the Claude app's), never the account the sign-in happens to be on (that can be the wrong one). Nil (the split with the
    /// app's account known by its id only): the plain sign-in with no address filled in, as the card's.
    var popUpSignInAddress: String? { show.loginAddress }

    /// What the account in use's pop-up lists, telling the same story as its label (the account Claude Code in this
    /// folder is signed in to, ticked), then Sign in… and Renew sign-in. Other accounts are listed by themselves (AccountList).
    var loginItems: [LoginItem] {
        let here = view.numbersOwner ?? status?.loginEmail ?? expected
        let plan = show.plan.map(Account.planWords)
        let canSignIn = !model.claudeKnownMissing
        func line(_ email: String, _ detail: [String?]) -> String {
            ([AddressSettings.words(email)] + [detail.compactMap { $0 }.joined(separator: " · ")].filter { !$0.isEmpty }).joined(separator: "   ")
        }
        var items: [LoginItem] = []
        if let here {
            items.append(LoginItem(id: "here", title: line(here, [plan, "this profile"]), checked: true))
        }
        // other accounts are the standby boxes below: this pop-up is about the account in use
        items.append(LoginItem(id: "d2", kind: .divider))
        // without Claude Code the items that need it are greyed; this one, right above them, says why
        if !canSignIn { items.append(LoginItem(id: "install", title: ClaudeInstall.missingInstall) { model.showInstallHelp() }) }
        items.append(LoginItem(id: "again", title: "Sign in…", enabled: canSignIn && !signingIn) { signInAgain(email: popUpSignInAddress) })
        items.append(LoginItem(id: "renew", title: "Renew sign-in by itself", enabled: canSignIn, kind: .toggle(entry.autoRenew)) {
            entry.autoRenew.toggle()
        })
        return items
    }

    /// "today 14:32", "Mon 14:32".
    static func when(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "'today' HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }

    // Dock icon: when it runs (the agent starts and quits it, whether or not cl_audit is open) and what a click on it
    // does. One card for everything about the Dock icon but its look (Icon, below it).
    var dockIconCard: some View {
        let name = entry.name.isEmpty ? "this profile" : entry.name
        return SCard(title: "Dock icon", info: "Everything about \(name)'s Dock icon: whether it's there, when it runs, what a click on it does, its usage panel and its look. The cl_audit agent starts and quits it, whether or not cl_audit is open; starting or quitting it never stops the usage, which cl_audit reads for every profile, always. Double-click or ⌥-click always opens the large panel.") {
            SRow(label: "Usage in the Dock", info: "On: a Dock icon shows \(name)'s usage; click it for details. Off: no Dock icon: it quits, is unpinned and its app is removed; the usage still shows on the dashboard, in the launcher and in alerts, and turning it back on brings the icon back to its place, with the same look and click settings. Changing it restarts the Dock once.", first: true) {
                // pulses until the Dock really has the icon or hasn't (dockProgress); another profile's change under
                // way: clicks wait, but the key isn't dimmed
                SSwitch(isOn: Binding(get: { !entry.iconHidden }, set: { model.setUsageInDock(entry.id, $0) }),
                        on: "shows the usage", off: "no Dock icon",
                        progress: { on, _ in model.dockProgress(entry.id, on) })
                    .allowsHitTesting(model.dockRestarting == nil || model.dockRestarting == entry.id)
            }
            if !entry.iconHidden {
                SRow(label: "Runs", info: Self.runsInfo(name: name)) {
                    Menu {
                        Picker("", selection: $entry.dockRuns) { ForEach(DockRuns.allCases) { Text($0.title).tag($0) } }
                            .pickerStyle(.inline).labelsHidden()
                    } label: { MenuWell(text: entry.dockRuns.title, fill: true) }
                    .faceMenuFill()
                }
                runsLine
                clickRows
                SRow(label: "Press and hold", info: "Press and hold the icon for its details panel and a short menu. Double-click or ⌥-click also opens the panel; right-click shows the full menu.") {
                    SSwitch(isOn: $entry.longPressDetails, on: "details and menu", off: "off")
                }
                SRow(label: "Usage panel", info: "How the usage panel looks when you click or press and hold this Dock icon. The dashboard's cards have one style for all profiles, in General.", stacked: true) {
                    // a large thing: Card style's control, with the panel's limits as Card style shows them (this
                    // profile's numbers once read)
                    SLooks(options: PanelDesign.allCases, selection: $entry.panelDesign, title: { $0.shortTitle }) { d in
                        CardLimits(limits: sampleInfo.limits, design: d, credits: sampleInfo.credits)
                            .padding(12)
                            .faceWindow(radius: 5)
                    }
                }
                SRow(label: "Icon", info: "How \(name)'s Dock icon draws the usage: numbers, rings, the panels' looks, or tiles in the level colours.", stacked: true) {
                    STiles(tiles: IconStyle.allCases.map { st in
                        .init(id: st, title: st.shortTitle, help: "\(st.title): \(st.blurb)",
                              picture: AnyView(Image(nsImage: Painter.image(iconModel(st), pixels: 96)).resizable().frame(width: 34, height: 34)))
                    }, selected: entry.style, minWidth: 70) { entry.style = $0 }
                }
                SRow(label: "Colour", info: "The colour of this profile's Dock icon: its label and tiles. By usage (the last swatch): it follows the 5-hour level, green to crimson. The profile's colour inside cl_audit is under Profile.") {
                    SwatchRow(colors: TileColor.allCases, selected: entry.color) { if let c = $0 { entry.color = c } }
                }
                SRow(label: "Frame", info: "A thin ring in this colour round the Dock icon, to spot it quickly among the others. The crossed circle: no ring.") {
                    SwatchRow(colors: TileColor.allCases, selected: entry.frame, none: true) { entry.frame = $0 }
                }
                SRow(label: "Claude open dot", info: "An orange dot at the Dock icon's top-left corner while this profile's Claude window is open.") {
                    SSwitch(isOn: $entry.windowDot, on: "while its window is open", off: "none", onShort: "window open")
                }
                PreviewStrip(caption: "not running, then as the limit fills up", items: dockPreview)
            }
        }
    }

    /// Runs' help: it applies only when the Dock can't draw the icon itself (the agent starts no Dock icon app while the
    /// Dock draws its tile: TileTracker, Rules.swift).
    static func runsInfo(name: String) -> String {
        "Normally the Dock draws \(name)'s icon itself, so no app needs to run and Runs has no effect. If it can't (Dock Tiles turned off in System Settings ▸ General ▸ Login Items & Extensions), the Dock icon app draws it, and Runs says when that app runs. At login: always, from when you sign in to the Mac. With its window: while \(name)'s Claude window is open, quitting 10 s after it closes (a Claude update restarts the window). When started: only when you start it (a click on its Dock tile, or its switch on the dashboard)."
    }

    /// The grey line under Runs: what runs now. While the Dock draws the icon (its tile's heartbeat is fresh) no app needs
    /// to run, whatever Runs says; otherwise Runs applies, in the choice's own words. Read again every 15 s, so it follows
    /// the heartbeat.
    private var runsLine: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            SRowLine(text: Self.runsWords(entry, dockDraws: DockTile.drawn(entry.id)))
        }
    }

    static func runsWords(_ e: AccountEntry, dockDraws: Bool) -> String {
        if dockDraws { return "The Dock draws the icon itself, so its app needn't run: a click starts it." }
        let rule: String
        switch e.dockRuns {
        case .atLogin: rule = "always there, from when you sign in."
        case .withWindow:
            rule = e.claudeWindow ? "it starts with the Claude window and quits 10 s after it." : "no Claude window, so only when you start it."
        case .whenStarted: rule = "only when you start it: its Dock tile, or its switch on the dashboard."
        }
        return "The Dock isn't drawing the icon (yet), so Runs applies: " + rule
    }

    /// Click and, after a brief usage panel, how long it shows. With Opens from ▸ Only when asked (or no Claude window)
    /// the Claude choices are off: the Dock icon shows the usage only, and the stored choice comes back with the window.
    @ViewBuilder private var clickRows: some View {
        let opens = entry.dockClickOpensWindow
        // what a click does now (without the window: "Open Claude" shows the details panel, as the Dock icon does)
        let shown = opens ? entry.clickAction.shortTitle
            : entry.clickAction == .details || (entry.clickAction == .open && !entry.claudeWindow) ? "Details panel" : "Usage panel"
        let brief = opens ? entry.clickAction == .peekThenOpen : shown == "Usage panel"     // the usage briefly: its duration
        SRow(label: "Click", info: "Usage, then Claude: the usage panel for a moment, then the Claude window. Open Claude: the Claude window straight away. Details panel: the large usage panel, and Claude only when you ask. Without a Claude window, or with Claude window ▸ Opens from ▸ Only when asked, a click shows the usage only: Usage panel (briefly) or Details panel.", picture: AnyView(ClickPicture(action: entry.clickAction, seconds: entry.peekSeconds))) {
            Menu {
                if opens {
                    Picker("", selection: $entry.clickAction) { ForEach(ClickAction.allCases) { Text($0.shortTitle).tag($0) } }
                        .pickerStyle(.inline).labelsHidden()
                } else {
                    Toggle("Usage panel", isOn: Binding(get: { shown == "Usage panel" }, set: { _ in
                        if entry.clickAction == .details || !entry.claudeWindow { entry.clickAction = .peekThenOpen }
                    }))
                    Toggle("Details panel", isOn: Binding(get: { shown == "Details panel" }, set: { _ in entry.clickAction = .details }))
                    Divider()
                    Button("Usage, then Claude") {}.disabled(true)
                    Button("Open Claude") {}.disabled(true)
                }
            } label: { MenuWell(text: shown, fill: true) }
            .faceMenuFill()
        }
        if entry.claudeWindow && !entry.opensFromDock {
            SRowLine(text: "Claude choices are off: Claude window ▸ Opens from is “Only when asked”.")
        } else if !entry.claudeWindow {
            SRowLine(text: "No Claude window: a click shows the usage only.")
        }
        if brief {
            SRow(label: "Usage shows for", info: "How long the usage panel stays up after a click" + (opens ? ", before the Claude window opens." : ".")) {
                ValueStepper(text: PeekDuration.text(entry.peekSeconds), values: PeekDuration.all.map(PeekDuration.text),
                             down: { entry.peekSeconds = PeekDuration.down(entry.peekSeconds) },
                             up: { entry.peekSeconds = PeekDuration.up(entry.peekSeconds) })
            }
        }
    }

    /// The Dock icon in a style, at the profile's numbers (samples when there are none yet).
    private func iconModel(_ st: IconStyle, _ h: Double? = nil, _ w: Double? = nil, countdown: TileCountdown? = nil) -> TileModel {
        TileModel(label: entry.label.isEmpty ? "?" : entry.label, fiveHour: h ?? status?.fiveHour ?? 58,
                  weekly: w ?? status?.weekly ?? 62, stale: false, style: st, tint: entry.color, frame: entry.frame,
                  fiveHourElapsed: 45, weeklyElapsed: 60, windowOpen: entry.windowDot, countdown: countdown)
    }

    /// The Dock icon's preview: not running, then as the limit fills up, full with its countdown.
    private var dockPreview: [PreviewStrip.Item] {
        let label = entry.label.isEmpty ? "?" : entry.label
        func tile(_ m: TileModel) -> AnyView { AnyView(Image(nsImage: Painter.image(m, pixels: 96)).resizable().frame(width: 38, height: 38)) }
        var items = [PreviewStrip.Item(title: "not running",
                                       picture: tile(Painter.notRunning(label: label, style: entry.style, tint: entry.color, frame: entry.frame)))]
        for s in PreviewStrip.states.dropFirst() {
            let full = (s.five ?? 0) >= 100
                ? AtLimit.tileCountdown(fiveHour: s.five, fiveHourResets: Date().addingTimeInterval(102 * 60), weekly: s.week, weeklyResets: nil) : nil
            items.append(.init(title: s.title, picture: tile(iconModel(entry.style, s.five, s.week, countdown: full))))
        }
        return items
    }

    // Claude window: its switch first, then whether it goes with the Dock icon and what may open it (the agent runs
    // this, whether or not cl_audit is open). Off, the card folds to the switch row.
    var windowCard: some View {
        let name = entry.name.isEmpty ? "this profile" : entry.name
        return SCard(title: "Claude window", info: "\(name)'s Claude window: the usual Claude app, or its own (own sign-in, chats and settings). Whether it goes with the Dock icon and what may open it; the cl_audit agent does this, whether or not cl_audit is open.") {
            SRow(label: "Claude window", info: DesktopMode.switchInfo(name: name, mode: entry.desktop, dataDir: entry.desktopDataDir, windowOn: entry.claudeWindow), first: true) {
                SSwitch(isOn: Binding(get: { entry.claudeWindow }, set: { model.setClaudeWindow(entry.id, $0) }),
                        on: entry.desktop == .standard ? "the usual Claude app" : "its own window", off: "none",
                        onShort: entry.desktop == .standard ? "the usual app" : nil)
                    .allowsHitTesting(model.dockRestarting == nil)      // waits for a Dock change, without dimming
            }
            if entry.claudeWindow { SRowLine(text: DesktopMode.opensWords(entry.desktop)) }
            if entry.claudeWindow, entry.desktop == .separate, DefaultProfile.situation(model.accounts)?.old.id == entry.id {
                let key = Button("Default profile") { model.showDefaultProfile() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Make the default profile")
                let why = Text("Then Claude opens with these sessions.").font(.system(size: 10.5)).foregroundStyle(face.muted)
                // one line when it fits, else the words under the key (never cut off)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { key; why.lineLimit(1).fixedSize() }
                    VStack(alignment: .leading, spacing: 4) { key; why.fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3)
            }
            if entry.claudeWindow {
                SRow(label: "With Dock icon", info: "On: quitting \(name)'s Dock icon quits its window too (Claude can ask about unsent work first; the Dock icon's menu then has “Quit and keep Claude window”), and, with Opens from ▸ Dock click too, starting the Dock icon (a click on its Dock tile, or its switch on the dashboard) opens the window. Not at login.") {
                    SSwitch(isOn: $entry.windowFollowsDock, on: entry.opensFromDock ? "opens and quits with it" : "quits with it", off: "on its own",
                            onShort: entry.opensFromDock ? "follows it" : nil)
                        .disabled(entry.iconHidden)
                }
                if entry.iconHidden { SRowLine(text: "No Dock icon to go with: Usage in the Dock is off.") }
                SRow(label: "Opens from", info: "Dock click too: a click on the Dock icon opens the window as its Click says, and so does starting the Dock icon with With Dock icon on. Only when asked: a Dock click shows the usage only; the dashboard's Open window key and tile, Open Claude in the Dock icon's and the menu bar icon's menus, and the details panel open it.") {
                    Menu {
                        Picker("", selection: $entry.opensFromDock) {
                            Text("Dock click too").tag(true)
                            Text("Only when asked").tag(false)
                        }
                        .pickerStyle(.inline).labelsHidden()
                    } label: { MenuWell(text: entry.opensFromDock ? "Dock click too" : "Only when asked", fill: true) }
                    .faceMenuFill()
                }
                if !entry.opensFromDock {
                    SRowLine(text: "A Dock click shows usage only; Open window and the Dock and menu bar menus open it.")
                }
            }
        }
    }

    // Alerts: how often the usage is read and when a notification comes
    var updatesCard: some View {
        SCard(title: "Alerts", info: "How often this profile's usage is read, and its Mac notifications: for the 5-hour, weekly and Fable limits, and for usage credits when they start and run out.") {
            SRow(label: "Refresh every", info: "How often cl_audit asks Anthropic for this profile's usage, with or without its Dock icon. Shorter is fresher; each check is one small request.", first: true) {
                Menu {
                    Picker("", selection: $entry.pollMinutes) { ForEach([2, 5, 10, 15], id: \.self) { Text("\($0) min").tag($0) } }
                        .pickerStyle(.inline).labelsHidden()
                } label: { MenuWell(text: "\(entry.pollMinutes) min", fill: true) }
                .faceMenuFill()
            }
            SRow(label: "Notify at", info: "A Mac notification when this profile's 5-hour, weekly or Fable limit reaches this level, when one is full (with when it's back), and when the profile starts spending usage credits or runs out of them. Off: no notifications.") {
                HStack(spacing: 8) {
                    SSwitch(isOn: $entry.notify, on: "", off: "off")        // on: the level beside it says the rest
                    if entry.notify {
                        ValueStepper(text: "\(entry.notifyPercent)%", values: stride(from: 50, through: 100, by: 5).map { "\($0)%" },
                                     down: { entry.notifyPercent = max(50, entry.notifyPercent - 5) },
                                     up: { entry.notifyPercent = min(100, entry.notifyPercent + 5) })
                    }
                }
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            SRow(label: "Notify when back", info: "One Mac notification when this profile's full 5-hour or weekly limit resets, so you know it works again (\"Claude \(entry.name.isEmpty ? "…" : entry.name) is back\"). Only for a limit that was full; while the other limit is still full, it waits for that one.") {
                SSwitch(isOn: $entry.notifyBack, on: "when a limit resets", off: "off")
            }
        }
    }

    /// A name or label edit, saved at once; if it clashes with another profile it isn't kept and the reason shows.
    func save(_ what: String, _ change: (inout AccountEntry) -> Void) -> String? {
        let old = entry
        change(&entry)
        if let p = model.problem {
            let tried = entry
            entry = old
            // said about this field when the name is the problem: which name is taken
            func key(_ n: String) -> String { n.trimmingCharacters(in: .whitespaces).lowercased() }
            let taken = tried.name != old.name && model.accounts.contains { $0.id != tried.id && key($0.name) == key(tried.name) }
            let said = taken ? "Another profile is called “\(tried.name.trimmingCharacters(in: .whitespaces))”" : p
            model.unsaved = said
            return said
        }
        model.saveNow(what)
        return nil
    }

    /// The panel preview: this account's record's numbers (none for a profile that is signed out, expired, in the split or
    /// without a record). This page is of a saved profile, so never the samples.
    var sampleInfo: DetailsInfo { samplePanel(entry, status: status) }

    /// A folder picked in Finder, used only if no other account has it and it's a Claude Code folder (or empty).
    func useFolder(_ path: String?) {
        guard let path else { return }
        if let owner = FolderRules.configOwner(path, among: model.accounts, except: entry.id) {
            model.message = FolderKey.canonical(owner.configDir) == FolderKey.canonical(path)
                ? "\(path) is already used by “\(owner.name)”." : "\(path) is inside, or contains, “\(owner.name)”'s folder."
            return
        }
        switch FolderKind.of(path) {
        case .other: model.message = "\(path) isn't a Claude Code folder and isn't empty."
        case .missing: model.message = "\(path) doesn't exist."
        default: entry.configDir = path
        }
    }
}

/// All icon styles as tiles with the account's numbers, grouped by family. The chosen style's good → bad
/// lane opens right under its tile, and tile and lane share one surface.
struct IconGallery: View {
    @Binding var entry: AccountEntry
    var status: StatusRecord?
    @Environment(\.face) private var face
    static let states: [(Double, Double)] = [(5, 12), (30, 45), (58, 62), (84, 78), (97, 94)]
    static let columns = 4
    static let spacing: CGFloat = 4
    static let tileHeight: CGFloat = 74

    func model(_ st: IconStyle, _ h: Double? = nil, _ w: Double? = nil) -> TileModel {
        TileModel(label: entry.label.isEmpty ? "?" : entry.label, fiveHour: h ?? status?.fiveHour ?? 58,
                  weekly: w ?? status?.weekly ?? 62, stale: false, style: st, tint: entry.color, frame: entry.frame,
                  fiveHourElapsed: 45, weeklyElapsed: 60, windowOpen: entry.windowDot)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(IconFamily.allCases) { fam in
                Printed(text: fam.title, size: 9).padding(.top, 6).padding(.bottom, 2)
                let rows = stride(from: 0, to: fam.styles.count, by: Self.columns).map {
                    Array(fam.styles[$0..<min($0 + Self.columns, fam.styles.count)])
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    if let col = row.firstIndex(of: entry.style) {
                        ZStack(alignment: .topLeading) {
                            TileLaneShape(column: col, columns: Self.columns, spacing: Self.spacing, tileHeight: Self.tileHeight)
                                .fill(LinearGradient(stops: face.win.stops, startPoint: .top, endPoint: .bottom)
                                    .shadow(.inner(color: face.win.inner, radius: face.win.innerRadius, y: face.win.innerY)))
                            VStack(spacing: 0) {
                                tiles(row)
                                lane.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 9)
                            }
                        }
                        .padding(.bottom, 4)
                    } else {
                        tiles(row)
                    }
                }
            }
        }
        .padding(.bottom, 6)
    }

    func tiles(_ row: [IconStyle]) -> some View {
        HStack(spacing: Self.spacing) {
            ForEach(0..<Self.columns, id: \.self) { i in
                if i < row.count { tile(row[i]) } else { Color.clear.frame(maxWidth: .infinity) }
            }
        }
        .frame(height: Self.tileHeight)
    }

    func tile(_ st: IconStyle) -> some View {
        let on = entry.style == st
        return VStack(spacing: 3) {
            Image(nsImage: Painter.image(model(st), pixels: 112)).resizable().frame(width: 48, height: 48)
            Text(st.shortTitle).font(.system(size: 10, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? face.text : face.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { entry.style = st } }
        .help("\(st.title): \(st.blurb)")
    }

    /// The chosen style at about Dock size: first as the Dock shows it while the app isn't running (its icon
    /// file), then as the 5-hour limit fills up, under a bar in the level colours.
    var lane: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Preview").font(.system(size: 11, weight: .semibold))
                Text("not running, then as the limit fills up").font(.system(size: 10.5)).foregroundStyle(face.muted)
            }
            HStack(alignment: .bottom, spacing: 10) {
                VStack(spacing: 4) {
                    Text("not running").font(.system(size: 9.5)).foregroundStyle(face.muted).fixedSize()
                    Image(nsImage: Painter.image(Painter.notRunning(label: entry.label.isEmpty ? "?" : entry.label, style: entry.style,
                                                                     tint: entry.color, frame: entry.frame), pixels: 96))
                        .resizable().frame(width: 40, height: 40)
                        .help("What the Dock shows while this Dock icon isn't running")
                }
                Rectangle().fill(face.muted.opacity(0.35)).frame(width: 1, height: 56).padding(.bottom, 2)
                fillingUp
            }
        }
    }

    /// The five live tiles under the level bar.
    var fillingUp: some View {
        let segments = [Painter.green, Painter.green, Painter.amber, Painter.red, Painter.crimson]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                ForEach(0..<segments.count, id: \.self) { i in
                    Capsule().fill(Color(nsColor: segments[i])).frame(height: 3)
                }
            }
            .padding(.top, 2)
            HStack {
                Text("plenty left")
                Spacer()
                Text("half used")
                Spacer()
                Text("at limit")
            }
            .font(.system(size: 9.5)).foregroundStyle(face.muted)
            HStack(spacing: 0) {
                ForEach(Array(Self.states.enumerated()), id: \.offset) { _, v in
                    Image(nsImage: Painter.image(model(entry.style, v.0, v.1), pixels: 96)).resizable().frame(width: 40, height: 40)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// One surface for the selected tile and the lane under it: the tile's rounded top flows into the lane
/// with soft inner curves where they meet (none where the tile sits at the card's edge).
struct TileLaneShape: Shape {
    let column: Int
    let columns: Int
    let spacing: CGFloat
    let tileHeight: CGFloat
    var radius: CGFloat = 12
    var fillet: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let w = (rect.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        let x0 = CGFloat(column) * (w + spacing), x1 = x0 + w
        let th = tileHeight, r = radius, f = fillet
        let atLeft = column == 0, atRight = column == columns - 1
        var p = Path()
        p.move(to: CGPoint(x: x0 + r, y: 0))
        p.addLine(to: CGPoint(x: x1 - r, y: 0))
        p.addQuadCurve(to: CGPoint(x: x1, y: r), control: CGPoint(x: x1, y: 0))
        if atRight {
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        } else {
            p.addLine(to: CGPoint(x: x1, y: th - f))
            p.addQuadCurve(to: CGPoint(x: x1 + f, y: th), control: CGPoint(x: x1, y: th))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: th))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: th + r), control: CGPoint(x: rect.maxX, y: th))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        }
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: 0, y: rect.maxY - r), control: CGPoint(x: 0, y: rect.maxY))
        if atLeft {
            p.addLine(to: CGPoint(x: 0, y: r))
        } else {
            p.addLine(to: CGPoint(x: 0, y: th + r))
            p.addQuadCurve(to: CGPoint(x: r, y: th), control: CGPoint(x: 0, y: th))
            p.addLine(to: CGPoint(x: x0 - f, y: th))
            p.addQuadCurve(to: CGPoint(x: x0, y: th - f), control: CGPoint(x: x0, y: th))
            p.addLine(to: CGPoint(x: x0, y: r))
        }
        p.addQuadCurve(to: CGPoint(x: x0 + r, y: 0), control: CGPoint(x: x0, y: 0))
        p.closeSubpath()
        return p
    }
}

struct Swatch: View {
    let color: TileColor
    let selected: Bool
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            if color == .usage {
                Circle().fill(AngularGradient(colors: [Color(nsColor: Painter.green), Color(nsColor: Painter.amber),
                                                       Color(nsColor: Painter.red), Color(nsColor: Painter.crimson), Color(nsColor: Painter.green)],
                                              center: .center))
            } else {
                Circle().fill(Color(nsColor: color.color(fiveHour: nil, stale: false)))
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(Color.black(0.45), lineWidth: 1))
        .overlay { if selected { SwatchRing() } }
        .padding(4)
        .contentShape(Circle())
    }
}

/// The chosen swatch: a ring lit in the LED's orange, a little apart from the colour.
struct SwatchRing: View {
    var body: some View {
        Circle().stroke(FaceTheme.led, lineWidth: 1.5).padding(-3.5)
            .shadow(color: FaceTheme.led.opacity(0.55), radius: 3)
    }
}


struct NoneSwatch: View {
    let selected: Bool
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary, lineWidth: 1.5)
            Rectangle().fill(Color.hex(0xf87171)).frame(width: 1.5, height: size + 2).rotationEffect(.degrees(45))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { if selected { SwatchRing() } }
        .padding(4)
        .contentShape(Circle())
    }
}

/// The account's Dock icon from its record (Store.status(for:)), as its tile draws it: only the record's numbers, none for a
/// profile that is signed out, expired, in the split or without a record (missing, unreadable). Samples (23 % and 41 %) only
/// for a profile that doesn't exist yet (the new-profile flow: `sample` on, no record); an existing profile is never filled in
/// with them. The expected address is the record's, never read from the folder.
func preview(_ e: AccountEntry, status: StatusRecord?, style: IconStyle? = nil, tick: Int = 0, sample: Bool = false) -> NSImage {
    let expected = status?.expectedEmail
    let warn = status?.loginEmail.map { $0.lowercased() != expected?.lowercased() } ?? false
    let sampled = status == nil && sample
    let m = TileModel(label: e.label.isEmpty ? "?" : e.label,
                      fiveHour: status?.fiveHour ?? (sampled ? 23 : nil), weekly: status?.weekly ?? (sampled ? 41 : nil),
                      stale: false, style: style ?? e.style, warn: warn && expected != nil, tint: e.color,
                      frame: e.frame)
    return Painter.image(m, pixels: 128)
}

/// The details panel as Settings previews it: the profile's one value from its saved record (`s`: that record as
/// Store.status(for:) gives it, nil when there is none), drawn as the Dock icon's own panel draws it (DetailsInfo.of): the
/// numbers, their age and grey, the lamp, the line and the key. The samples (5-hour 23 %, week 58 %) only for a profile
/// that doesn't exist yet (`sample` on, no record).
func samplePanel(_ entry: AccountEntry, status s: StatusRecord?, sample: Bool = false, now: Date = Date()) -> DetailsInfo {
    let name = entry.name.isEmpty ? "profile" : entry.name, icon = preview(entry, status: s, sample: sample)
    guard s == nil && sample else {
        // the value of the profile's saved record, as the Dock icon makes it (ProfileShow.load: the record as read, so the
        // split's read time too, which Store.status(for:) leaves out with its numbers); no record: the value of none
        let show = s == nil ? ProfileShow.of(entry, raw: nil, now: now) : ProfileShow.load(entry, now: now)
        return DetailsInfo.of(show, name: name, icon: icon, problem: nil)
    }
    return DetailsInfo(
        name: name, icon: icon, login: nil, expected: nil, mismatch: false, plan: nil,
        fiveHour: 23, fiveHourResets: now.addingTimeInterval(3 * 3600 + 20 * 60),
        weekly: 58, weeklyResets: now.addingTimeInterval(2 * 86400 + 5 * 3600),
        updated: nil, source: nil, problem: nil, renewNote: nil, needsLogin: false,
        design: entry.panelDesign, ownColor: entry.ownColor)
}

/// Settings is a page of the one cl_audit window, not a window of its own.
enum SettingsWindow {
    static func show() {
        (NSApp.delegate as? AppDelegate)?.manager.showMain(page: .settings)
    }
}

/// App and Edit menus, so the settings window gets Quit and copy/paste shortcuts.
enum MainMenu {
    static func install() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettingsWindow), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Uninstall cl_audit…", action: #selector(AppDelegate.showUninstall), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit cl_audit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Dashboard", action: #selector(AppDelegate.showMainScreen), keyEquivalent: "0")
        window.addItem(withTitle: "Launcher", action: #selector(AppDelegate.showLauncher), keyEquivalent: "l")
        window.addItem(.separator())
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        NSApp.mainMenu = main
    }
}
