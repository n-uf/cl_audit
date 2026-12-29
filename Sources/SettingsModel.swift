// The settings page's model: the profiles as they are edited, saved and applied, which page is open, Claude Code on this Mac, the runs
// under way. Changes are saved as you make them; only a new name or label, or adding and removing accounts, needs Apply (that installs,
// renames or removes icon apps).

import AddressPrivacy
import AppKit
import audit_ui
import ClaudeAuth
import CLUI
import Combine
import os
import ProfileCore
import WidgetKit

/// (On the main actor: its timers run on the main run loop, and every notice it hears is asked for on the main queue.)
@preconcurrency @MainActor
final class SettingsModel: ObservableObject, SwitchHost, ExportHost, ImportHost, DefaultProfileHost {
    @Published var accounts: [AccountEntry] { didSet { scheduleSave() } }
    @Published var selection: String? {
        didSet {
            guard oldValue != selection else { return }
            if note != nil { hideNote() }
            unsaved = nil            // why another profile's name or label wasn't saved
            leftSignInPage()
        }
    }
    /// A place is being shown (AuthReturn): the selection changing is the return, not the person going elsewhere.
    var landing = false
    static let dashboardID = "__dashboard__"
    /// A section of the selected profile's page to scroll to once it is drawn (a link's: SettingsLink.section, the view's
    /// id); cleared once scrolled.
    @Published var scrollTo: String?
    @Published var message = ""
    @Published var tick = 0                 // bumped every few seconds so icon status re-reads
    private(set) var saved: [AccountEntry]
    // MARK: the Codex and Antigravity profiles (SettingsTools.swift)

    /// As tools.json has them: a change is written as it is made.
    @Published var tools: [ToolProfileEntry] = []
    /// What was last read of each, from tool-status.
    @Published var toolStatus: [String: ToolStatusRecord] = [:]
    /// Where they are kept; nil: none is read, written or listened for (offscreen renders).
    var toolStore: ToolProfilesStore?
    /// Asks the agent to read one tool now; nil: nothing is asked. This window reads no tool itself: the agent's reading
    /// is the one that can alert, and one written from here would put its next one off.
    var askRead: (@MainActor @Sendable (String) -> Void)?
    /// Asks macOS to let cl_audit notify, when a tool's alerts come on.
    var askToolAlerts: @MainActor @Sendable () -> Void = {}
    /// What each tool in `readingTools` was asked about: its source, the record it had then, and which ask this is.
    var readAsks: [String: (source: String, before: ToolStatusRecord?, number: Int)] = [:]
    var readAskCount = 0
    /// How long "Reading…" waits for the agent's word.
    var readPatience: TimeInterval = 45
    /// The home the tools' folders and `agy` are looked for in.
    var toolHome = NSHomeDirectory()
    /// The tools a Refresh now is under way for.
    @Published var readingTools: Set<String> = []
    /// Why a folder or a program picked for a tool was refused, until the next pick.
    @Published var toolProblems: [String: String] = [:]
    /// The tool waiting for "Remove" to be confirmed.
    @Published var pendingToolRemoval: ToolProfileEntry?
    /// ＋ Add profile: whose profile is being added, and what is chosen for a tool's.
    @Published var newProvider: ProviderKind = .claude
    @Published var toolDrafts: [ProviderKind: NewToolDraft] = [:]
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
    func detectClaude(force: Bool = false, then done: (@MainActor @Sendable () -> Void)? = nil) {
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
    private let notices = NoticeTokens()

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
        note = n                    // (it slides in and out: audit_ui's SettingNoteOverlay)
        scheduleNoteHide()
    }
    func hideNote() {
        noteHide?.cancel()
        note = nil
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
        if Self.followsDock {
            toolStore = ToolService.shared.store
            askRead = { DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: $0, userInfo: nil, deliverImmediately: true) }
            askToolAlerts = { WaitingOnYou.askNotifications() }
        }
        tools = (try? toolStore?.load().profiles) ?? []
        isFirstRun = tools.isEmpty && FirstRun.needed(saved)          // decided here and at the events below, not on every redraw
        selection = isFirstRun ? Self.firstRunID : Self.dashboardID
        firstRun.color = TileColor.accents.first ?? .purple
        loadToolStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated {
                self.tick += 1
                self.noteAccounts()
                self.followFirstRun()
                self.watchClaude()
                if Self.followsDock { self.resolveWithoutAgent(); self.signInFiles?.watch(ActiveProfiles.enabled(self.accounts)) }
            }
        }
        if Self.followsDock {
            detectClaude(force: true)
            // a sign-in changed in Terminal or the Claude app: followed within a second (SignInFiles)
            signInFiles = SignInFiles(onChange: { [weak self] in self?.tick += 1; self?.noteAccounts(); self?.resolveWithoutAgent() })
            signInFiles?.watch(ActiveProfiles.enabled(accounts))
            discoverAccounts()
        }
        // after the change, not inside it: an animated note started while the window is redrawing for the
        // change itself left the Emails key and the cards showing the old state
        // saved elsewhere (the agent recording a Dock icon dragged out by hand): take it in at once, so this copy never
        // saves an older one over it
        notices.hear(Store.changed, from: DistributedNotificationCenter.default()) { [weak self] in self?.takeInOutsideChanges() }
        // tools.json or a tool's reading written by the agent (or by this window)
        if Self.followsDock { notices.hear(ToolService.changed, from: DistributedNotificationCenter.default()) { [weak self] in self?.reloadTools() } }
        emailsWatch = AddressPrivacy.shared.$blur.map { !$0 }.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.showNote(SettingNotes.emails(on)) }
    }

    /// Off in offscreen renders, which must never save.
    static var followsDock: Bool {
        get { followsDockHeld.withLock { $0 } }
        set { followsDockHeld.withLock { $0 = newValue } }
    }
    private static let followsDockHeld = OSAllocatedUnfairLock(initialState: true)

    /// The agent writes each profile's account answer (AccountResolver) into its record. While it isn't running, this
    /// window answers with the same function, so its screens still have one answer; never a different rule. The answer is
    /// kept in memory only (Store.hold): the agent alone writes the record, and its next one wins.
    func resolveWithoutAgent() {
        guard !isFirstRun, !Agent.isAlive(Agent.readMark()) else { return }
        let list = accounts
        for e in list where e.enabled {
            let stamp = Store.stamp(e.id)            // before the read: a write landing meanwhile is the agent's, newer
            let s = Store.status(e.id)
            // (no reader here keeps the reading's sign-in: the saved reading isn't a verified word, the record decides)
            var r = AccountResolver.resolve(e, among: list, app: AppSignIn.cached(for: e), code: Account.codeRecord(configDir: e.configDir).account,
                                            loginEmail: s?.readingOwner, loginAccount: s?.readingAccount,
                                            loginOrganization: s?.readingOrganization, readingVerified: false, names: AccountList.names(),
                                            recordTooLarge: Account.recordTooLarge(configDir: e.configDir),
                                            newestSwitch: SwitchLedger.receipts(profile: e.id).first)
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
        guard let e = accounts.first(where: { $0.id == id }), e.enabled else { return }
        let stamp = Store.stamp(id)                  // before the read: a write landing meanwhile is the agent's, newer
        let s = Store.status(id)
        // (the saved reading is from before the switch or log-in: its sign-in isn't the kept one, so not a verified word)
        var r = AccountResolver.resolve(e, among: accounts, app: AppSignIn.cached(for: e), code: Account.codeRecord(configDir: e.configDir).account,
                                        loginEmail: s?.readingOwner, loginAccount: s?.readingAccount,
                                        loginOrganization: s?.readingOrganization, readingVerified: false, names: AccountList.names(),
                                        recordTooLarge: Account.recordTooLarge(configDir: e.configDir),
                                        newestSwitch: SwitchLedger.receipts(profile: e.id).first)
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
        SwitchEngine.linkReached(ActiveProfiles.enabled(accounts), signedIn: { Account.signedInSeat(configDir: $0) })
        let noted = FolderRules.noteAccounts(accounts)
        if noted != accounts { accounts = noted }
    }

    private var signInFiles: SignInFiles?

    /// The accounts found on this Mac (AccountList) on each profile's standby list, once at the start (the agent does it
    /// every minute): read off the main thread, taken in here like any other change.
    func discoverAccounts() {
        let list = ActiveProfiles.enabled(accounts)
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
            || ToolKeys.id(id).map { tool in tools.contains { $0.id == tool } } == true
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

    /// The restore of a default-profile move was undone (or never started): the window kind and link go back, the profile the
    /// move made goes. Everything else about the profile is as it is.
    func defaultMoveUndone(_ recordID: String, quiet: Bool = false) {
        guard var r = DefaultProfile.all().first(where: { $0.id == recordID }), r.undone == nil, r.leftAsIs == nil else { return }
        if DefaultProfile.undoRefusal(r) != nil { return }
        // files were written and the restore wasn't undone: the window kind stays with them (Finish or Undo on the restore's page)
        if let rc = DefaultProfile.restoreFor(r), rc.undone == nil { return }
        if let i = accounts.firstIndex(where: { $0.id == r.profile }) {
            if r.created { accounts.remove(at: i); refreshFirstRun(); if selection == r.profile { selection = accounts.first?.id } }
            else { accounts[i] = DefaultProfile.reverted(accounts[i], r) }
        }
        r.undone = Date()
        DefaultProfile.save(r)
        apply()
        if !quiet { message = "Undid the move to the default profile" }
    }

    /// "Leave it as it is" on the card "The move stopped" (DefaultProfile.leaveAsIs): refused while the move runs; a Restore
    /// page kept on its restore then shows it left. Its words go in the message line (the card goes with the open move).
    func defaultMoveLeft(_ recordID: String) {
        if let d = defaultProfile, d.underWay { message = "The move to the default profile is under way. Wait for it to end."; return }
        let rc = DefaultProfile.all().first { $0.id == recordID }.flatMap(DefaultProfile.restoreFor)?.id
        do {
            let words = try DefaultProfile.leaveAsIs(recordID)
            if let rc { restoreLeft(rc) }
            if !words.isEmpty { message = words }
        } catch { message = PlainWords.why(error) }
        objectWillChange.send()
    }

    /// The Switch page (Switch.swift): which profile and which of its standby accounts ("<profile>~<id>").
    @Published var switching: String?
    static let switchID = "__switch__"

    /// The profile and standby account the Switch page is about. Once its switch has reached that account (it's no longer
    /// on standby), the page keeps showing it from the copy the runner took. A disabled profile is no target (a switch that was
    /// already running when it was disabled is shown to its end).
    var switchTarget: (entry: AccountEntry, standby: StandbyAccount)? {
        guard let k = switching, let p = SwitchOffer.parse(k), let e = accounts.first(where: { $0.id == p.profile }),
              e.enabled || runners[p.profile]?.isRunning == true else { return nil }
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
            // (an end comes on the main queue, always: SignInWindow.start)
            MainActor.assumeIsolated { self?.signInEnded(end, id, folder: folder, previous: previous, generation: generation) }
        }
    }

    private func signInEnded(_ end: SignInWindow.End, _ id: String, folder: String, previous: String?, generation: Int) {
        guard signInGenerations[id] == generation else { return }
        // another profile's account that signed in is taken like any other (shared seats); which profiles have it too
        // is said once, by the IN USE box's last line (FolderRules.inUseNote), never again on this line
        let said = SignInSaid(end, configDir: folder, previous: previous)
        signIns[id] = said.map { .said($0) }
        tick += 1
        // every line is only for a while, never a stale one: the box's own lines say who is signed in and what the agent
        // found (the agent confirms the account on its own within seconds; "Signed in." goes first, the rest after a minute)
        if let said {
            let life = said.kind == .signedIn ? SignInLine.life.signedIn : SignInLine.life.other
            DispatchQueue.main.asyncAfter(deadline: .now() + life) { [weak self] in
                guard let self, self.signInGenerations[id] == generation, case .said? = self.signIns[id] else { return }
                self.signIns[id] = nil
                self.tick += 1
            }
        }
    }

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
            MainActor.assumeIsolated { self?.newSignInEnded(end, generation: generation, folder: folder) }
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
    /// Held weakly: a window's model that is gone is no one's.
    private(set) static weak var current: SettingsModel?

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
                                         notify: e.map { $0.enabled && $0.notify } ?? false)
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
        // (asked for from an alert or a menu made before its profile was disabled: the profile's page, where it is turned on)
        if switchTarget == nil, let e = accounts.first(where: { $0.id == SwitchOffer.parse(key)?.profile }), !e.enabled { selection = e.id; return }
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

    /// A change made on the profile's page: of the profile as it is now, with the note that says what it does.
    func edit(_ id: String, _ change: (inout AccountEntry) -> Void) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        let old = accounts[i]
        var new = old
        change(&new)
        // Waiting on you on, and the profile moved to another Claude Code folder: cl_audit's helper taken out of the
        // old folder's settings, and it's turned off (the new folder's settings are changed only after another Allow)
        if old.waiting != nil, FolderKey.canonical(old.configDir) != FolderKey.canonical(new.configDir) {
            new.waiting = nil
            let f = WaitingOnYou.folder(old)
            DispatchQueue.global(qos: .userInitiated).async { WaitingOnYou.cleanUp(id, folder: f) }
            message = "Waiting on you is off: its helper was taken out of the old folder. Turn it on again for this one."
        }
        accounts[i] = new
        if let n = SettingNotes.note(from: old, to: new) { showNote(n) }
    }

    /// Each profile's newest switch, as its Accounts card last asked (Claude Code's own row says what is left of it).
    @Published private(set) var newestSwitches: [String: SwitchReceipt] = [:]
    /// Reads it off the main thread (as the Sessions card reads them).
    func loadNewestSwitch(_ id: String) async {
        let found = await Task.detached(priority: .utility) { SwitchLedger.receipts(profile: id).first }.value
        guard !Task.isCancelled, found != newestSwitches[id] else { return }
        newestSwitches[id] = found
    }

    func add() {
        var n = accounts.count + 1
        while accounts.contains(where: { $0.name == "profile \(n)" }) { n += 1 }
        let name = "profile \(n)"
        let id = Store.newID(from: name, taken: accounts.map(\.id) + Store.unreadIDs())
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
        let now = tools.isEmpty && FirstRun.needed(accounts, signedInCounts: !isFirstRun)
        if now != isFirstRun { isFirstRun = now }
    }

    func startNew() {
        if draft == nil {
            newProvider = .claude
            toolDrafts = [:]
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
        guard d.started else { draft = nil; selection = accounts.first?.id ?? homeSelection; return }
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
                self.selection = self.accounts.first?.id ?? self.homeSelection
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

    /// Drops the account and applies at once: DockIconSync.sync quits and deletes its icon app and everything macOS
    /// keeps for it. Then its Terminal scripts go and, if asked, its folders (signed out first). Other changes
    /// waiting for Apply are applied with it.
    func removeAccount(_ e: AccountEntry, deleteFolders: Bool) {
        cancelSignIn(e.id)                                   // its sign-in window ends and its line goes, as cancelling New profile does
        removeKeepingToolOrder(e.id)
        DefaultProfile.noteOldRemoved(profile: e.id)         // a default-profile move that carried it over can't be undone now
        var hidden = UserDefaults.standard.stringArray(forKey: "dashboardHidden") ?? []
        hidden.removeAll { $0 == e.id }
        UserDefaults.standard.set(hidden, forKey: "dashboardHidden")
        WaitingCardList.forget(e.id)                     // its card's Waiting on you list: open or not, and its filter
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
        else if selection == id { selection = accounts.isEmpty ? homeSelection : accounts[max(0, i - 1)].id }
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
        guard dockRestarting == nil, let i = accounts.firstIndex(where: { $0.id == id }), accounts[i].enabled else { return }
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
            if MainActor.assumeIsolated({ self?.dockChangeOver(id, on, since: since) ?? true }) { t.invalidate() }
        }
    }

    /// One look at a Usage in the Dock change under way: whether it is over, done or given up.
    private func dockChangeOver(_ id: String, _ on: Bool, since: Date) -> Bool {
        guard dockRestarting == id, let e = accounts.first(where: { $0.id == id }) else { return true }
        // disabled meanwhile: its icon goes whatever the switch says, and the switch stays as it was just set
        guard e.enabled else { dockRestarting = nil; return true }
        if Self.dockSettled(e, on) {
            dockRestarting = nil
            showSaved("Usage in the Dock \(on ? "on" : "off")")
            return true
        }
        guard Date().timeIntervalSince(since) > Self.dockLimit else { return false }
        dockRestarting = nil
        dockFailed[id] = Self.dockWhy(on)
        dockLog.log("\(id, privacy: .public): Usage in the Dock \(on ? "on" : "off", privacy: .public) not done in \(Int(Self.dockLimit), privacy: .public) s, put back")
        if let i = accounts.firstIndex(where: { $0.id == id }) { accounts[i].iconHidden = on }
        return true
    }

    // MARK: a profile on or off

    /// The profile's Enabled switch. Off, cl_audit stops working for it (ActiveProfiles.swift): the agent stops its reader and takes
    /// its Dock and menu bar icons away, and every list but Settings' leaves it out. Nothing of it is deleted, and nothing in its
    /// Claude Code folder is changed. On again, it goes on as it was. Saved at once, so what follows the file follows now.
    func setEnabled(_ id: String, _ on: Bool) {
        guard let i = accounts.firstIndex(where: { $0.id == id }), accounts[i].enabled != on else { return }
        if !on, signIns[id] == .waiting { cancelSignIn(id) }        // (nothing would follow where it ends)
        let before = accounts[i]
        accounts[i].enabled = on
        if let n = SettingNotes.note(from: before, to: accounts[i]) { showNote(n) }
        agentLog.log("\(id, privacy: .public): profile \(on ? "enabled" : "disabled", privacy: .public)")
        if on { bringDockIconBack(id) }
        saveAtOnce("profile \(on ? "enabled" : "disabled")")
        if Self.followsDock { WidgetCenter.shared.reloadAllTimelines() }     // (placed widgets redraw now, not at their next look in 5 min)
    }

    /// Saves the change just made without the usual moment's wait, unless something else on the page waits for Apply or can't be saved
    /// (then it is saved with that, as any change).
    private func saveAtOnce(_ what: String) {
        // (it is in the file already: bringing the Dock icon back saved it, and only the wait is left to end)
        let done = accounts == saved
        guard done || (!needsApply && problem == nil) else { return }
        saveWork?.cancel()
        autosaving = false
        guard !done else { showSaved(what); return }
        do { try saveMerged(); showSaved(what) } catch { message = "Couldn't save: \(PlainWords.why(error))" }
    }

    /// The Dock icon app of a profile that is on again is installed (the agent then pins it in its place and starts it). A little later
    /// once more: the agent may still have been taking the old one away.
    private func bringDockIconBack(_ id: String) {
        func missing() -> Bool {
            guard let e = accounts.first(where: { $0.id == id }), e.runs.dockIcon else { return false }
            return !FileManager.default.fileExists(atPath: Installer.appURL(e).path)
        }
        guard Self.applyInstalls else { return }
        if let e = accounts.first(where: { $0.id == id }), e.runs.dockIcon { DockManager.markChange(Installer.appURL(e)) }
        if missing() { apply() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if missing() { self?.apply() } }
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
    static var applyInstalls: Bool {
        get { installing.withLockUnchecked { $0.on } }
        set { installing.withLockUnchecked { $0.on = newValue } }
    }
    /// Makes the Dock icon apps follow the list just saved, and says what it did. A check that lets it install gives a stand-in: no
    /// check touches /Applications.
    static var install: ([AccountEntry]) -> [String] {
        get { installing.withLockUnchecked { $0.run } }
        set {
            let old = installing.withLockUnchecked { now in let was = now.run; now.run = newValue; return was }
            withExtendedLifetime(old) {}                    // (let go of once the lock is free)
        }
    }
    /// The lock guards only whether and how it installs; the installing itself runs outside it.
    private struct Installing { var on = true; var run: ([AccountEntry]) -> [String] = { DockIconSync.sync($0) } }
    private static let installing = OSAllocatedUnfairLock(uncheckedState: Installing())

    func apply(then done: (() -> Void)? = nil) {
        guard problem == nil else { return }
        do {
            try saveMerged()
            guard Self.applyInstalls else { done?(); return }
            message = "Applying…"
            let list = accounts
            DispatchQueue.main.async {
                let log = Self.install(list)
                // nothing to sync says nothing; a message set meanwhile ("Added …") stays
                if !log.isEmpty { self.message = log.joined(separator: ", ") }
                else if self.message == "Applying…" { self.message = "" }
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
