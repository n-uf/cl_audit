// FirstRun: "Set up cl_audit", the page a fresh install opens on instead of a profile it made by itself.
//
//   1  Claude Code   found (with its version and where), or how to install it, checked again by itself
//   2  Account       ~/.claude when it is signed in (one click: Use), or Sign in… (Claude Code's own browser sign-in
//                    in Terminal, in ~/.claude); the address is optional. The first profile is the default one:
//                    ~/.claude with the usual Claude app (DesktopMode.standard), whatever else is on this Mac
//   3  Name          prefilled from the account (a team's name, else the address's name part), a colour, Done
//
// Who sees it: no profile exists (a fresh install, or every profile removed), or the only profile is the "main" that
// cl_audit 26.11.1 made by itself on ~/.claude when it found no profiles (FirstRun.isImplicitMain: exactly as made, never
// signed in, nothing of its own). Anyone who has set a profile up (a name, a look, a setting, a sign-in) never sees it.
// Done adds the profile like New profile does (NewAccountDraft, NewAccountSetup.createOrConnect, finishNew's seat link),
// and takes the implicit "main" out of the list in the same save, which removes its icon app.
//
// Here: the model's part and what the page is given. The logic is FirstRunLogic.swift's, the page audit_ui's (FirstRunViews.swift).

import AddressPrivacy
import AppKit
import audit_ui
import ProfileCore

// MARK: - The model's part

extension SettingsModel {
    /// The account's folder picked in step 2 (one click): the name is filled in from it.
    func firstRunPick(_ path: String) {
        firstRun.folder = path
        firstRun.problem = nil
        if !firstRun.nameEdited { firstRun.name = FirstRun.suggestedName(folder: path) }
    }

    /// "Change" in step 2: back to choosing.
    func firstRunChangeAccount() {
        firstRun.folder = nil; firstRun.signInAsked = nil; firstRun.seatAtAsk = nil; firstRun.problem = nil
    }

    /// Sign in…: Claude Code's own browser sign-in in Terminal, in ~/.claude when it has no account or else a new folder.
    /// Says why when it can't (the install help opens when Claude Code is missing).
    func firstRunSignIn() {
        if let p = FirstRun.addressProblem(firstRun.email) { firstRun.problem = p; return }
        guard let claude = requireClaude() else { firstRun.problem = claudeLooked ? ClaudeInstall.missing : noClaudeWhy; return }
        let email = firstRun.email.trimmingCharacters(in: .whitespaces)
        // always ~/.claude: the first profile is the default one, never a new folder
        let dir = FirstRun.signInFolder
        let probe = AccountEntry(id: "setup", name: "setup", label: "SETUP", configDir: dir)
        let started = ClaudeLogin.startLogin(claude, account: Account(probe), email: email.isEmpty ? nil : email, creating: true)
        guard started == .opened else {
            firstRun.problem = ClaudeLogin.loginWords(started, folder: dir); return
        }
        firstRun.signInDir = dir
        firstRun.seatAtAsk = Account.signedInSeat(configDir: dir)
        firstRun.signInAsked = Date()
        firstRun.problem = nil
    }

    func firstRunCancelSignIn() {
        if firstRun.signInAsked != nil { AuthReturn.clear(folder: firstRun.signInDir ?? FirstRun.signInFolder) }     // nothing to come back to
        firstRun.signInAsked = nil; firstRun.seatAtAsk = nil; firstRun.problem = nil
    }

    /// Every few seconds: the sign-in started here has landed once the folder names an account other than the one it
    /// had when Sign in… was pressed; the profile then waits for its name.
    func followFirstRun() {
        guard isFirstRun, firstRun.waiting, let asked = firstRun.signInAsked, let dir = firstRun.signInDir else { return }
        if Date().timeIntervalSince(asked) > 3600 { firstRunCancelSignIn(); return }
        guard let seat = Account.signedInSeat(configDir: dir) else { return }
        if let before = firstRun.seatAtAsk, seat.same(before) { return }
        AuthReturn.ended(folder: dir)               // the account is there: the first-run page shows it for the grace (AuthReturn)
        firstRunPick(dir)
    }

    /// Done: the profile on the picked folder, named and coloured, saved and its Dock icon installed; the implicit
    /// "main" of an older version goes in the same save. Returns why it can't, or nil.
    @discardableResult
    func finishFirstRun() -> String? {
        let wasFirstRun = isFirstRun
        if let why = commitFirstRun() { return why }
        guard wasFirstRun else { return nil }
        apply()                                     // saves the list as it is now and installs the Dock icon app
        message = "Set up \(accounts.first?.name ?? "the profile")"
        return nil
    }

    /// Everything Done does except saving and installing (Apply): the folder connected, the profile in the list, the
    /// implicit "main" out of it, the page's choices reset. Apart so the checks can run it without touching the Dock.
    func commitFirstRun() -> String? {
        guard isFirstRun else { return nil }
        guard let folder = firstRun.folder, Account.signedInSeat(configDir: folder) != nil else { return "Choose an account first (step 2)." }
        let name = firstRun.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "Give the profile a name." }
        if name.contains("/") || name.contains(":") { return "The name can't contain / or :." }
        var d = NewAccountDraft()
        d.name = name; d.color = firstRun.color; d.share = []
        d.source = .existing; d.existingDir = folder
        do { try NewAccountSetup.createOrConnect(&d) } catch { return PlainWords.why(error) }
        var e = d.entry
        if var s = Account.signedInSeat(configDir: e.configDir) { s.linkedAt = Date(); e.seat = s }
        // an older version's own "main", exactly as made: nothing in it, and it goes (even when ~/.claude got signed in
        // meanwhile, from this page: that account is the new profile's now)
        accounts.removeAll { FirstRun.isImplicitMain($0, signedInCounts: false) }
        accounts.append(e)
        refreshFirstRun()
        firstRun = FirstRunDraft(color: firstRun.color)
        selection = e.id
        return nil
    }
}

// MARK: - What the page shows, and Claude Code wherever a sign-in needs it

extension ClaudeHere {
    /// Whether Claude Code is on this Mac, as the model last looked.
    @preconcurrency @MainActor static func now(_ model: SettingsModel) -> ClaudeHere {
        if let c = model.claude {
            return .found(line: "Claude Code\(model.claudeVersion.map { " " + $0 } ?? "") · \(c.fromApp ? "from the Claude app" : tilde(c.path))",
                          path: tilde(c.path), fromApp: c.fromApp)
        }
        return model.claudeLooked ? .missing(command: ClaudeInstall.command) : .looking
    }
}

extension ClaudeInstallActions {
    @preconcurrency @MainActor init(_ model: SettingsModel) {
        self.init(copyCommand: { ClaudeInstall.copyCommand() }, openPage: { NSWorkspace.shared.open(ClaudeInstall.docs) },
                  checkAgain: { done in model.detectClaude(force: true) { done() } })
    }
}

extension ClaudeMissingLine {
    init(model: SettingsModel) {
        self.init(live: LiveValue([model]) { model.claudeKnownMissing ? ClaudeInstall.missing : nil }, install: { model.showInstallHelp() },
                  shown: { model.claudeNotes += 1 }, gone: { model.claudeNotes = max(0, model.claudeNotes - 1) })
    }
}

extension ClaudeInstallCard {
    init(model: SettingsModel, title: String = "Claude Code") {
        self.init(live: LiveValue([model]) { .now(model) }, actions: ClaudeInstallActions(model), title: title)
    }
}

extension ClaudeInstallSheet {
    init(model: SettingsModel) {
        self.init(live: LiveValue([model]) { .now(model) }, actions: ClaudeInstallActions(model), face: FacePrefs.shared.face,
                  close: { model.installHelp = false })
    }
}

extension FirstRunPage {
    init(model: SettingsModel, width: CGFloat = 708) {
        self.init(live: LiveValue([model]) { Self.value(model) }, actions: FirstRunActions(
            pick: { model.firstRunPick($0) }, changeAccount: { model.firstRunChangeAccount() },
            setEmail: { model.firstRun.email = $0; model.firstRun.problem = nil }, signIn: { model.firstRunSignIn() },
            showTerminal: { _ = Installer.run("/usr/bin/open", ["-a", "Terminal"]) }, cancelSignIn: { model.firstRunCancelSignIn() },
            setName: { model.firstRun.name = $0; model.firstRun.nameEdited = true },
            setColour: { id in if let c = TileColor(rawValue: id) { model.firstRun.color = c } },
            finish: { model.finishFirstRun() }),
            claude: LiveValue([model]) { .now(model) }, install: ClaudeInstallActions(model), width: width, privacy: AddressPrivacy.shared)
    }

    /// (asked again with the model's every tick: the folders on this Mac are looked at again every few seconds)
    private static func value(_ model: SettingsModel) -> FirstRunValue {
        let d = model.firstRun
        let step = FirstRun.step(claude: model.claude != nil, draft: d)
        return FirstRunValue(
            step: step == .claudeCode ? .claudeCode : step == .account ? .account : .name, ready: model.claude != nil,
            chosen: d.folder.map { .init(path: $0, email: Account.expectedEmail(configDir: $0) ?? "signed in", detail: "") },
            waiting: d.waiting, asked: d.signInDir != nil,
            found: FirstRun.foundFolders(among: model.accounts).map { .init(path: $0.path, email: $0.email, detail: $0.detail) },
            email: d.email, emailWords: AddressSettings.words(d.email), problem: d.problem, name: d.name,
            colours: TileColor.accents.map { .init(id: $0.rawValue, title: $0.title, color: $0.color(fiveHour: nil, stale: false)) }, colour: d.color.rawValue,
            usesDefaultLine: FirstRun.usesDefaultLine, signsIntoDefaultLine: FirstRun.signsIntoDefaultLine)
    }
}
