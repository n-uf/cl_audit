// Adding a Claude account, the app's side of New profile's page: the account lives in a new Claude Code folder or in one
// that already exists (the default ~/.claude too); a folder and a desktop window can belong to only one
// account, which the page's checks verify live. The desktop app open: the step that writes its window's folder waits until it's quit
// (Claude Code in Terminal doesn't matter).
// The Account card leads with the account: one signed in in a folder no profile uses (connecting that folder), or
// "Sign in to another account…" in a new folder, with the address filled in if one is typed. Folders stay where they are.
// Steps: sign in (the folder first), the Claude window (its folder, then its own sign-in), the Dock icon.
// The rules are NewAccountSetup.swift's, the page audit_ui's (NewAccountView.swift).

import AddressPrivacy
import AppKit
import audit_ui
import Combine

/// What lives as long as the page: its looks at the desktop app and the lines about them.
@preconcurrency @MainActor
final class NewAccountState: ObservableObject {
    let monitor = RunsMonitor()
    /// The click-time look before the window's folder is made; Cancel and leaving call it off.
    let gate = ClickGate()
    @Published var error: String?
    /// Why Sign in (the address route) can't go yet.
    @Published var addressProblem: String?
    /// The Claude window switch's line after it was turned on or off.
    @Published var windowNote: WindowNote?
    /// Turning the window off: its window quitting, its folder going.
    @Published var windowBusy = false
    @Published var customFolders: [String] = []
    private var changes: [AnyCancellable] = []

    init() {
        changes = [monitor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
                   gate.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }]
    }

    /// The switch's line, tied to the draft as it is now and whether its window is open: either changing hides it.
    struct WindowNote { let text: String; let draft: NewAccountDraft; let open: Bool }
}

extension NewAccountView {
    init(model: SettingsModel) {
        self.init(draft: { model.draft ?? NewAccountDraft() }, set: { model.draft = $0 }, model: model)
    }

    init(draft: @escaping () -> NewAccountDraft, set: @escaping (NewAccountDraft) -> Void, model: SettingsModel) {
        func page(_ o: LiveOwner) -> NewAccountFacts { NewAccountFacts(read: draft, write: set, model: model, state: o.object as! NewAccountState) }
        // (checked again with the model's every tick, every few seconds)
        self.init(owner: LiveOwner(NewAccountState()), live: LiveValue([model, AddressPrivacy.shared]) {}, value: { page($0).value }, actions: { page($0).actions },
                  folders: { page($0).folders }, shareSources: { NewAccountFacts.shareSources(among: model.accounts) },
                  claudeMissing: { ClaudeMissingLine(model: model) }, privacy: AddressPrivacy.shared)
    }
}

@preconcurrency @MainActor
struct NewAccountFacts {
    let read: () -> NewAccountDraft
    let write: (NewAccountDraft) -> Void
    let model: SettingsModel
    let state: NewAccountState

    private var draft: NewAccountDraft { read() }
    private func edit(_ change: (inout NewAccountDraft) -> Void) { var d = read(); change(&d); write(d) }

    /// The draft as the page shows it, looked at once per draw.
    private struct Look {
        let d: NewAccountDraft
        let checks: [SetupCheck]
        /// A red line about the profile, its name or its Claude Code folder: it holds Sign in's folder (NewAccountSetup.codeBlocked).
        /// The Claude window's lines (its clash, the desktop app) are its own step's.
        let blocked: Bool
        /// Only the Claude desktop app (with its Code tab) gets in the way; Claude Code in Terminal doesn't.
        let appRuns: [ClaudeRun]
        /// The Claude Code folder is in place: Sign in made it (or connected the existing one); and its links.
        let made: Bool, folders: Bool
        /// Who Claude Code in the folder is signed in to; nobody while its last sign-in ended unconfirmed (the folder's record
        /// alone is a guess: Sign in again, or Refresh now in Settings once the profile is made).
        let signedIn: String?
        /// Sign in was pressed and the folder doesn't name a new account yet.
        let waiting: Bool
        /// The Claude window's folder isn't made yet while the Claude Code folder is (NewAccountSetup.windowStepDue).
        let windowDue: Bool
        /// The desktop app open while the window's folder isn't made yet (the step live).
        let windowHeld: Bool
        let desktop: NewAccountSetup.DesktopSignIn

        @MainActor init(_ d: NewAccountDraft, _ accounts: [AccountEntry], _ monitor: RunsMonitor) {
            self.d = d
            appRuns = monitor.runs.filter { $0.kind != .terminal }
            checks = NewAccountSetup.checks(d, accounts: accounts, runs: appRuns, checked: monitor.checked, failed: monitor.failed)
            blocked = NewAccountSetup.codeBlocked(d, accounts: accounts)
            made = NewAccountSetup.codeReady(d); folders = made && NewAccountSetup.linksReady(d)
            signedIn = checks.contains { $0.section == .folder && $0.blocks } || d.unconfirmed ? nil : NewAccountSetup.signedInEmail(d)
            waiting = d.signInRunning || NewAccountSetup.waiting(d)
            windowDue = NewAccountSetup.windowStepDue(d)
            windowHeld = windowDue && signedIn != nil && !waiting && monitor.checked && !appRuns.isEmpty && !d.continueAnyway
            desktop = NewAccountSetup.desktopSignIn(d)
        }
        func checks(_ s: SetupCheck.Section) -> [SetupCheck] { checks.filter { $0.section == s } }
        /// The Claude window step is live: its folder is due and step 1 is done (signed in). Before, it waits, its keys off:
        /// never two steps live while Terminal waits for the browser.
        var windowLive: Bool { windowDue && signedIn != nil && !waiting }
        /// No name yet: every Sign in is off (the row key, the pop-up's picks), with one grey line under Account.
        var unnamed: Bool { d.name.trimmingCharacters(in: .whitespaces).isEmpty }
        var desktopDone: Bool { !NewAccountSetup.needsDesktop(d) || desktop == .same || desktop == .unknown }
        /// The last sign-in window's end when it gave no account (unconfirmed, declined, failed, no sign-in in time), or nil.
        var signInFailed: SignInSaid? {
            guard !waiting, signedIn == nil, let s = d.signInSaid, s.kind != .signedIn, s.kind != .wrongAccount else { return nil }
            return s
        }
        /// What's next: 1 Sign in (the Claude Code folder, then its sign-in in Terminal), 2 the Claude window (its folder after
        /// a look at the desktop app, then its own sign-in; only with a Claude window), 3 the Dock icon (or reading the usage).
        var current: Int {
            if !folders || signedIn == nil || waiting { return 1 }       // (signing in again: step 1, whatever the folder still names)
            if windowDue || !desktopDone { return 2 }
            return 3
        }
    }
    private var look: Look { Look(draft, model.accounts, state.monitor) }

    // MARK: what the page shows

    var value: NewAccountValue {
        let l = look, d = l.d, accounts = model.accounts
        var v = NewAccountValue()
        v.name = d.name; v.newFolder = d.newConfigDir; v.template = d.template?.name ?? "the other profiles'"
        v.nameFixed = d.locked || l.waiting
        v.nameProblem = l.checks(.account).first { $0.state == .bad }?.text
        v.colour = d.color.rawValue; v.colours = TileColor.accents.map { ColourOption($0) }
        v.windowOn = d.claudeWindow; v.usualWindow = d.window == .standard; v.windowLine = windowLine(l)
        v.dockIcon = d.usageInDock; v.menuBar = d.menuBar; v.menuBarWords = NewAccountSetup.menuBarWords
        v.busy = state.windowBusy || model.discarding; v.removing = model.discarding
        // its account
        v.asking = d.asking; v.waiting = l.waiting; v.unnamed = l.unnamed; v.blocked = l.blocked
        v.email = d.email; v.emailPlaceholder = NewAccountSetup.addressPlaceholder
        v.canSignIn = !d.asking || NewAccountSetup.addressWait(d, accounts: accounts) == nil
        v.account = account(l)
        v.others = NewAccountSetup.otherAccounts(among: accounts).map { ChoiceOption(id: $0.email, title: $0.title) }
        let free = NewAccountSetup.freeAccounts(among: accounts)
        v.free = free.map { a in
            let picked = d.source == .existing && isChosen(a.path, d)
            return .init(path: a.path, title: AddressSettings.words(a.email) + "   in " + a.path, kind: picked ? .current : .free)
        }
        v.fixed = d.locked; v.canSignInAgain = !d.locked || NewAccountSetup.signInAllowed(d)
        v.install = model.claudeKnownMissing ? ClaudeInstall.missingInstall : nil
        v.accountLine = accountLine(l, noFree: free.isEmpty)
        // its folder
        v.newFolderChosen = d.source == .new; v.existingFolder = d.existingDir
        v.folderFixed = d.locked ? NewAccountSetup.lockedNote(d) : nil
        v.folderLine = l.checks(.folder).first { $0.state == .bad || $0.state == .warn }.map { .init($0.text, $0.state == .bad ? .danger : .caution) }
        v.shareFrom = d.shareFrom; v.sharedItems = SharedItem.allCases.map { .init(id: $0.rawValue, title: $0.title, on: d.share.contains($0)) }; v.made = l.made
        // the steps
        v.signInStep = signInStep(l); v.signInDetail = signInDetail(l); v.signIn = l.folders || l.waiting ? signInLines(l) : nil
        v.windowStep = windowStep(l); v.windowStillOpen = l.windowHeld; v.window = window(l); v.sidebarWords = sidebarWords(d)
        v.finishStep = l.current == 3 ? .now : .todo
        v.finishTitle = d.usageInDock ? "Add the Dock icon" : "Start reading usage"
        v.finishDetail = d.usageInDock ? "Create installs “cl_audit \(d.name.isEmpty ? "…" : d.name)” and puts it in the Dock"
            : "cl_audit reads its usage from now on; nothing is installed and the Dock isn't touched"
        v.looking = state.gate.busy
        // the bar
        v.error = state.error; v.hint = hint(l)
        // the one rule, the model's too (NewAccountSetup.canFinish)
        v.ready = l.current == 3; v.canFinish = NewAccountSetup.canFinish(d, accounts: accounts, discarding: model.discarding, windowBusy: state.windowBusy)
        v.finishHelp = !l.made ? "Sign in first, in Account." : l.windowDue ? "Set up the Claude window first, or turn it off." : "Sign-in can be finished later from Settings."
        v.cancelKey = d.locked ? "Cancel and clean up" : "Cancel setup"; v.cancelSummary = NewAccountSetup.discardSummary(d)
        return v
    }

    /// The account the folder is signed in to, or the one about to be: the label of the Account pop-up.
    private func account(_ l: Look) -> NewAccountValue.Account {
        let d = l.d
        func shown(_ text: String, ok: Bool = false, warns: Bool = false) -> NewAccountValue.Account {
            .init(text: text, address: NewAccountSetup.wellAddress(text), ok: ok, warns: warns)
        }
        if let email = l.signedIn {
            return !d.email.isEmpty && d.email.lowercased() != email.lowercased() ? shown(email, warns: true) : shown(email, ok: true)
        }
        if d.source == .existing, let dir = d.existingDir {
            if case .claudeCode(let e?) = FolderKind.of(dir) { return shown(e) }
            return shown("not signed in yet")
        }
        return shown(d.email.isEmpty ? "Choose an account" : d.email)
    }

    private func windowLine(_ l: Look) -> NewAccountValue.Line? {
        let d = l.d
        if let n = state.windowNote, n.draft == d, n.open == ClaudeWindow.isOpen(Account(d.entry)) { return .init(n.text, .caution) }
        guard d.claudeWindow else { return nil }
        if let clash = l.checks(.window).first(where: { $0.state != .ok }) { return .init(clash.text, clash.state == .bad ? .danger : .caution) }
        return .init(NewAccountSetup.windowWords(standard: d.window == .standard))
    }

    /// One grey line under Account: what the choice does, or what's happening.
    private func accountLine(_ l: Look, noFree: Bool) -> NewAccountValue.Line? {
        let d = l.d, accounts = model.accounts
        // the name comes first: until then every Sign in is off, and this one grey line says why (emptied after a connect,
        // the red line under Name says it, once)
        if l.unnamed { return d.started ? nil : .init("Name the profile first.") }
        // how the last sign-in window ended, when the folder's own account doesn't say it (below): unconfirmed, declined,
        // failed, no sign-in in time, replaced by another sign-in
        if !d.asking, !l.waiting, let s = d.signInSaid, s.kind != .signedIn, s.kind != .wrongAccount {
            return .init(s.text, s.danger ? .danger : .caution)
        }
        if d.asking {
            // what its Sign in waits for, on the folder it would sign in to (NewAccountSetup.addressWait): the name a grey
            // hint, a red line about that folder in red
            if let w = NewAccountSetup.addressWait(d, accounts: accounts) { return .init(w, w == "Name the profile first." ? .muted : .danger) }
            if let p = state.addressProblem { return .init(p, .danger) }
            // another profile's account typed or picked: taken all the same, said once, muted
            if let note = NewAccountSetup.addressNote(d.email, among: accounts) { return .init(note) }
            if let dir = NewAccountSetup.freeFolder(for: d.email, among: accounts), !d.locked {
                return .init("\(AddressSettings.words(d.email)) is signed in in \(dir) already: pick it in the pop-up to use that folder as it is.")
            }
            return .init(NewAccountSetup.addressHelp)
        }
        if l.waiting {
            if d.email.isEmpty { return .init("Finish in the browser with the claude.ai account this profile is for.") }
            return .init("Finish in the browser as \(AddressSettings.words(d.email)); switch its claude.ai account first if needed.")
        }
        // an existing folder chosen: connected at once (or once what holds it clears: the line above says what), used as
        // it is; with no account in it yet, its first sign-in follows from the pop-up
        if d.source == .existing, let dir = d.existingDir, l.signedIn == nil || NewAccountSetup.signInNote(d, among: accounts) == nil {
            if !d.connected { return .init("\(dir) is connected as it is once the red lines are fixed.") }
            if l.signedIn == nil { return .init("Connected \(dir) as it is, with no account in it yet: Sign in to another account… in the pop-up signs in there.") }
            return .init("Connected \(dir) as it is: its sign-in, settings and history stay.")
        }
        if let email = l.signedIn {
            // another profile's account too (shared seats): the one muted note, no address in it (the field shows it)
            if let note = NewAccountSetup.signInNote(d, among: accounts) { return .init(note) }
            if !d.email.isEmpty, d.email.lowercased() != email.lowercased() {
                return .init("Signed in as \(AddressSettings.words(email)), not \(AddressSettings.words(d.email)): the browser's claude.ai account decided. Keep it, or sign in again from the pop-up after switching the browser.", .caution)
            }
            return nil
        }
        return noFree ? .init("No free folder here is signed in: Sign in to another account… in the pop-up.") : nil
    }

    // MARK: its steps

    /// Step 1's mark: waiting for the browser amber, a sign-in that failed red.
    private func signInStep(_ l: Look) -> NewAccountValue.Step {
        if l.waiting { return .held }                 // first: signing in again, the old account still in the folder
        if l.folders && l.signedIn != nil { return .done }
        if let s = l.signInFailed, s.danger { return .bad }
        return l.current == 1 ? .now : .todo
    }

    private func signInLines(_ l: Look) -> NewAccountValue.SignIn {
        if l.waiting { return .waiting }
        if let email = l.signedIn {
            return .done(address: email, already: l.d.source == .existing && !l.d.locked, note: NewAccountSetup.signInNote(l.d, among: model.accounts))
        }
        return l.signInFailed.map { .failed($0.text, danger: $0.danger) } ?? .toDo
    }

    /// Step 1's line while its folder isn't made: what Sign in makes first (the step that used to be "Create the folder and
    /// links"), or the red lines that hold it.
    private func signInDetail(_ l: Look) -> String {
        let d = l.d
        if l.folders { return d.configDir }
        if l.unnamed { return "after the profile's name" }          // (its folder is named after it: no folder to say yet)
        if l.blocked { return "fix the red lines first" }
        if d.source == .existing {
            let dir = d.existingDir ?? d.configDir
            return l.signedIn == nil ? "\(dir) as it is, then Claude Code in Terminal" : "\(dir) as it is, already signed in"
        }
        let links = d.share.isEmpty ? "" : ", sharing \(d.share.count) item\(d.share.count == 1 ? "" : "s") from \(d.shareFrom)"
        return "\(d.newConfigDir)\(links), then Claude Code in Terminal"
    }

    /// Step 2's mark: held by the desktop app amber, a look that failed red, its sign-in on another account amber.
    private func windowStep(_ l: Look) -> NewAccountValue.Step {
        if !l.made || l.signedIn == nil || l.waiting { return .todo }
        if l.windowDue { return state.monitor.failed ? .bad : l.windowHeld ? .held : l.current == 2 ? .now : .todo }
        return l.desktopDone ? .done : l.desktop == .different ? .warn : l.current == 2 ? .now : .todo
    }

    private func window(_ l: Look) -> NewAccountValue.Window {
        guard l.made, let email = l.signedIn, !l.waiting else { return .later }
        if l.windowDue {
            let c = l.checks(.running).first, failed = state.monitor.failed
            return .folder(c.map { .init($0.text, failed ? .danger : $0.state == .bad || $0.state == .warn ? .caution : .muted) },
                           help: runLines(l.appRuns).joined(separator: "\n"), keys: failed ? .failed : l.windowHeld ? .held : .setUp)
        }
        switch l.desktop {
        case .same: return .same
        case .unknown: return .signedIn
        case .different:
            return .other("The Claude window is signed in to another account: in that window, Settings ▸ Sign out, then sign in as \(AddressSettings.words(email))")
        case .notChecked, .notSignedIn:
            return .signIn("Sign in to it as \(AddressSettings.words(email)): the window has its own sign-in", open: NewAccountSetup.foldersReady(l.d) && NewAccountSetup.windowOpen(l.d))
        }
    }

    /// "Its Code sidebar starts empty: …" with the how-to link (the one used after linking a profile to another account).
    private func sidebarWords(_ d: NewAccountDraft) -> AttributedString {
        var a = AttributedString(d.window == .standard
            ? "Its Code sidebar shows this account's Code sessions only; earlier ones stay with the account they were made under ("
            : "Its Code sidebar starts empty: Code sessions stay in the window they were made in (")
        var link = AttributedString("how-to")
        link.link = URL(string: "https://github.com/n-uf/cl_audit#moving-a-profile-to-another-account")
        a += link + AttributedString(").")
        return a
    }

    private func hint(_ l: Look) -> String {
        switch l.current {
        case 1:
            // what Sign in and a connect wait for: the name, then the red lines
            if let w = NewAccountSetup.signInWait(l.d, accounts: model.accounts) { return w.replacingOccurrences(of: " first.", with: " next.") }
            return l.waiting ? "Finish signing in in the browser." : "Sign in from Account next."
        case 2:
            if l.windowDue { return state.monitor.failed ? "Which Claude runs couldn't be checked. Check again." : l.windowHeld ? "Quit the desktop app, or continue anyway." : "Set up the Claude window next." }
            return l.desktop == .different ? "Its Claude window uses another account." : "Sign in to the Claude window next."
        default: return l.d.usageInDock ? "Add the Dock icon next." : "Start reading usage next."
        }
    }

    /// What's open, by place: the desktop app's windows and their Code tab sessions.
    private func runLines(_ appRuns: [ClaudeRun]) -> [String] {
        var out: [String] = []
        let apps = appRuns.filter { $0.kind == .desktop }.map { r -> String in
            if r.folder == ClaudeRun.unknownFolder { return "a window whose folder couldn't be read" }
            let key = FolderKey.canonical(r.folder)
            let owner = model.accounts.first { FolderRules.windowKey($0.desktop, $0.desktopDataDir) == key }
            let which = key == FolderKey.canonical(FolderKey.standardDataDir) ? "standard window" : "separate window"
            return (owner.map { "\($0.name) · " } ?? "") + which
        }
        if !apps.isEmpty { out.append((apps.count == 1 ? "Desktop app: " : "Desktop apps: ") + apps.joined(separator: ", ")) }
        let tabs = Dictionary(grouping: appRuns.filter { $0.kind == .codeTab }, by: \.folder).sorted { $0.key < $1.key }
        if !tabs.isEmpty { out.append("Code tab: " + tabs.map { "\($0.value.count) session\($0.value.count == 1 ? "" : "s") · \($0.key)" }.joined(separator: ", ")) }
        return out
    }

    // MARK: folders

    /// The folders on this Mac, plus any picked with “Choose another folder…”.
    private var folderChoices: [String] {
        var list = Detect.configFolders().map(\.path)
        for p in state.customFolders where !list.contains(where: { FolderKey.canonical($0) == FolderKey.canonical(p) }) { list.append(p) }
        return list
    }

    /// The Folder pop-up's: each with who is signed in there (other profiles' with their name).
    var folders: [NewAccountValue.Folder] {
        let d = draft
        return folderChoices.map { p in
            if let owner = FolderRules.configOwner(p, among: model.accounts) { return .init(path: p, title: "\(p)   \(owner.name)'s", kind: .taken) }
            return .init(path: p, title: "\(p)   \(NewAccountSetup.folderWho(p))", kind: isChosen(p, d) ? .current : canTake(p) ? .free : .unfit)
        }
    }

    /// Claude Code folders the shared items can be linked from.
    static func shareSources(among accounts: [AccountEntry]) -> [ChoiceOption] {
        Detect.configFolders().map(\.path).filter { if case .claudeCode = FolderKind.of($0) { return true }; return false }.map { p in
            let owner = accounts.first { FolderKey.canonical($0.configDir) == FolderKey.canonical(p) }
            return ChoiceOption(id: p, title: p + (owner.map { "   \($0.name)'s" } ?? ""))
        }
    }

    /// A folder this account can connect: no other account uses it, and it's a Claude Code folder or empty.
    private func canTake(_ path: String) -> Bool {
        switch FolderKind.of(path) { case .claudeCode, .empty: return true; default: return false }
    }

    private func isChosen(_ path: String, _ d: NewAccountDraft) -> Bool {
        d.existingDir.map { FolderKey.canonical($0) == FolderKey.canonical(path) } ?? false
    }

    // MARK: what its keys do

    var actions: NewAccountActions {
        var a = NewAccountActions()
        a.opened = { state.monitor.start(folders: model.accounts.map(\.configDir)) }
        a.closed = { state.gate.cancel(); state.monitor.stop() }
        a.setName = { name in edit { $0.name = name } }
        a.setColour = { c in if let c = TileColor(rawValue: c) { edit { $0.color = c } } }
        a.setWindow = { setWindow($0) }
        a.setDockIcon = { on in edit { $0.usageInDock = on } }
        a.setMenuBar = { on in edit { $0.menuBar = on } }
        a.ask = { askAddress() }
        a.stopAsking = { state.gate.cancel(); edit { $0.asking = false }; state.addressProblem = nil }
        a.setEmail = { email in edit { $0.email = email } }
        a.signIn = { startAddressSignIn() }
        a.cancelSignIn = { model.cancelNewSignIn() }
        // another profile's account picked: the address route with its address filled in (the note under it says it's shared)
        a.pickOther = { email in edit { $0.email = email }; askAddress() }
        a.showInstallHelp = { model.showInstallHelp() }
        a.useNewFolder = { replaceFolder(existing: nil) }
        // an existing folder chosen (a found account in Account, or a folder in the Folder pop-up): used as it is, connected at
        // once (nothing is written, so another choice can still replace it until something is made), or as soon as what holds
        // it clears (connectPicked runs again when the name or the red lines change)
        a.useFolder = { replaceFolder(existing: $0) }
        a.chooseFolder = {
            guard let p = pickFolder() else { return }
            if !folderChoices.contains(where: { FolderKey.canonical($0) == FolderKey.canonical(p) }) { state.customFolders.append(p) }
            replaceFolder(existing: folderChoices.first { FolderKey.canonical($0) == FolderKey.canonical(p) } ?? p)
        }
        a.connect = { connectPicked() }
        a.setShareFrom = { from in edit { $0.shareFrom = from } }
        a.share = { id in
            guard let item = SharedItem(rawValue: id) else { return }
            edit { if $0.share.contains(item) { $0.share.remove(item) } else { $0.share.insert(item) } }
        }
        a.setUpWindow = { lookForWindow(anyway: $0) }
        a.checkAgain = { state.monitor.refresh() }
        a.quitDesktopApp = {
            ClaudeRuns.quitDesktopApps()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { state.monitor.refresh() }
        }
        a.openWindow = { Launcher.openClaude(Account(draft.entry)) }
        a.askCancel = { state.gate.cancel() }
        a.cancel = { model.cancelNew() }
        a.finish = { model.finishNew(windowBusy: state.windowBusy) }
        return a
    }

    /// Another folder before anything is made (NewAccountSetup.replaceFolder): a sign-in still running for the last one ends
    /// first (the choices are off while one waits, so only a stale one), then the chosen existing folder connects.
    private func replaceFolder(existing path: String?) {
        if draft.signInRunning { model.cancelNewSignIn() }
        edit { d in
            NewAccountSetup.replaceFolder(&d, existing: path)
            d.email = ""; d.asking = false
        }
        connectPicked()
    }

    /// Connects the chosen existing folder once nothing holds it (signInWait: a name, no red line).
    private func connectPicked() {
        let d = draft
        guard d.source == .existing, d.existingDir != nil, !d.connected, NewAccountSetup.signInWait(d, accounts: model.accounts) == nil else { return }
        edit { try? NewAccountSetup.createCode(&$0) }
        model.tick += 1
    }

    /// The Claude window switch. Before any folder is made it only flips. After: on, the Claude window step's look runs at
    /// once and makes the window's folder only when the desktop app is closed (windowStepLook); off, the window this setup started quits first
    /// and the folder it made goes (NewAccountSetup.windowOff), or the switch stays on with the line saying why.
    private func setWindow(_ on: Bool) {
        guard on != draft.claudeWindow, !state.windowBusy else { return }
        state.windowNote = nil
        // a look under way (the Claude window step's) does nothing when it lands, and the line says so
        let stopped = state.gate.busy ? Self.lookStopped : nil
        state.gate.cancel()
        state.error = nil
        if on {
            edit { NewAccountSetup.windowOn(&$0) }
            noteWindow(stopped)
            if look.windowLive { lookForWindow() }          // (before Sign in is done the step waits: its look comes then)
            return
        }
        guard draft.started else { edit { $0.claudeWindow = false }; noteWindow(stopped); return }
        let d = draft
        state.windowBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = NewAccountSetup.windowOff(d)
            DispatchQueue.main.async {
                state.windowBusy = false
                switch r {
                case .off(let quit):
                    edit { NewAccountSetup.turnedOff(&$0) }
                    noteWindow([stopped, quit ? NewAccountSetup.windowQuitFirst : nil].compactMap { $0 }.joined(separator: "\n"))
                case .kept(let why):
                    noteWindow([stopped, why].compactMap { $0 }.joined(separator: "\n"))
                }
                model.tick += 1
            }
        }
    }
    static let lookStopped = "The desktop app check under way was stopped, so nothing was made."

    private func noteWindow(_ text: String?) {
        guard let text, !text.isEmpty else { state.windowNote = nil; return }
        let d = draft
        state.windowNote = .init(text: text, draft: d, open: ClaudeWindow.isOpen(Account(d.entry)))
    }

    /// The Claude window step's look, made now (`anyway`: its Continue anyway, for this look only): the window's folder is
    /// made only on its answer (windowStepLook); Cancel, the switch or leaving the page meanwhile drops it.
    private func lookForWindow(anyway: Bool = false) {
        guard !state.gate.busy, !state.windowBusy, look.windowLive else { return }   // never while the switch is turning the window off
        state.gate.look(state.monitor) { fresh in
            // Continue anyway counts for this look only, kept on the draft once the look ran (windowStepLook)
            var why: String?
            edit { why = NewAccountSetup.windowStepLook(&$0, accounts: model.accounts, runs: fresh, anyway: anyway) }
            // the desktop app's line shows in the window step itself; only another reason (the folder couldn't be made) goes to the bar
            state.error = why == NewAccountSetup.runsBlock(draft, accounts: model.accounts, runs: fresh) ? nil : why
            model.tick += 1
        }
    }

    /// Sign in (the address route): the new folder is made if it isn't yet, then Terminal runs Claude Code's sign-in
    /// for it with the address filled in, if one was typed. The result is checked afterwards, by account and organisation ids.
    /// Nothing of the draft changes until every gate has passed (Return with no name or a red line leaves the choices as
    /// they were).
    private func startAddressSignIn() {
        let d = draft
        guard !state.gate.busy else { return }
        if let p = NewAccountSetup.addressProblem(d.email) { state.addressProblem = p; return }
        let e = d.email.trimmingCharacters(in: .whitespaces)
        // a folder connected as it was is never signed in again from here; the folder this setup made can be, and a
        // connected folder with no account yet gets its first sign-in (NewAccountSetup.signInAllowed)
        guard NewAccountSetup.signInAllowed(d) else { state.addressProblem = "This profile uses \(d.configDir) as it is. Cancel the setup to sign in to another account."; return }
        // the draft as this sign-in would leave it: nothing made yet means a new folder (NewAccountSetup.forSignIn)
        var next = NewAccountSetup.forSignIn(d, email: e)
        // not yet (no name, a red line): the key is dimmed and the grey line says what comes first (signInWait); Return in
        // the field ends here too, with the draft untouched
        guard NewAccountSetup.signInWait(next, accounts: model.accounts) == nil else { state.addressProblem = nil; return }
        guard let claude = model.requireClaude() else { state.addressProblem = model.noClaudeWhy; return }
        // the Claude Code folder first, with no look at the desktop app (it never writes this folder); the window's folder
        // is the Claude window step's
        if !next.started { do { try NewAccountSetup.createCode(&next) } catch { state.addressProblem = PlainWords.why(error); return } }
        write(next)
        // Claude Code's sign-in in Terminal with the address filled in, or none (the account picked in the browser), followed
        // to its end (SignInWindow): the sign-in window ending any other way than on an account says so under Account (a
        // refused start included). Either way the folder's account is read afterwards and taken (signedInEmail, signInNote).
        state.addressProblem = nil
        model.startNewSignIn(claude, email: e.isEmpty ? nil : e)
    }

    /// "Sign in to another account…": the one-line address row, in place of the pop-up. Its Sign in decides the folder
    /// (NewAccountSetup.forSignIn): a new one before anything is made, the folder this setup made, or a connected folder
    /// waiting for its first sign-in.
    private func askAddress() {
        // only the row opens: the folder changes (NewAccountSetup.forSignIn) once Sign in passes its gates, so Cancel here
        // leaves a connected folder as it was. The address typed before stays: often the same one, again
        edit { $0.asking = true }
        state.addressProblem = nil
    }
}

/// A Finder panel for choosing a folder (hidden folders shown), as a path with ~.
@preconcurrency @MainActor
func pickFolder() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.showsHiddenFiles = true
    panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
    panel.prompt = "Use folder"
    return panel.runModal() == .OK ? panel.url.map { tilde($0.path) } : nil
}
