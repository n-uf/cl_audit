// AccountSettings: the app's side of a saved profile's page (Settings ▸ a profile): what its cards show of the profile, its accounts, its
// folder, its window and its Dock icon, the words that name the accounts, and what each choice does. The page is audit_ui's
// (AccountSettings.swift). Changes are saved as you make them (SettingsModel).

import AddressPrivacy
import AppKit
import audit_ui
import CLUI
import ProfileCore

/// Changes the profile a page is of, from how it is now (never from an older copy of it).
typealias EntryEdit = (_ change: (inout AccountEntry) -> Void) -> Void

extension AccountSettings {
    /// `picked`: a standby account selected from the start (renders only).
    init(entry: AccountEntry, edit: @escaping EntryEdit, model: SettingsModel, width: CGFloat = 1280, picked: String? = nil) {
        let page = SavedProfile(entry: entry, edit: edit, model: model)
        let runner = model.runner(of: entry.id)
        self.init(
            // (its lines and notes name the accounts by the setting: drawn again when it changes; what the folders from before hold is
            // counted off the main thread)
            live: LiveValue([model, runner, MainActor.assumeIsolated { LeftoverCounts.shared }, AddressPrivacy.shared]) { page.value }, actions: page.actions,
            parts: AccountSettingsParts(
                waiting: { WaitingCard(entry: entry, set: { choice in edit { $0.waiting = choice } }, renderState: nil, renderDenied: false) },
                sessions: { SessionsCard(entry: entry, model: model) },
                menuBar: { MenuBarCard(entry: entry, edit: edit) },
                claudeMissing: { ClaudeMissingLine(model: model) },
                strip: { SwitchStripLine(runner: runner) },
                ended: { AgainEndedLine(runner: runner) },
                billing: { AccountBilling(profile: entry.id, source: CapacityBilling.shared.source,
                                          appear: { CapacityBilling.shared.shown() }, disappear: { CapacityBilling.shared.hidden() }) },
                folders: { page.folders }, runsWords: { Self.runsWords(entry, dockDraws: DockTile.drawn(entry.id)) }),
            privacy: AddressPrivacy.shared, width: width, picked: picked)
    }
}

/// What the page is about, read when it is drawn: the profile and its record.
struct SavedProfile {
    let entry: AccountEntry
    let edit: EntryEdit
    let model: SettingsModel

    private var name: String { entry.name.isEmpty ? "this profile" : entry.name }
    private var status: StatusRecord? { Store.status(for: entry) }
    /// Claude Code's own record (its numbers even in the split, SplitUsage): for its own row only, never the IN USE box.
    private var codeStatus: StatusRecord? { Store.status(for: entry, headline: false) }
    /// What the folder's .claude.json names, as the profile's record has it (the agent's reader wrote it).
    private var expected: String? { status?.expectedEmail }
    private func mismatch(_ s: StatusRecord?) -> Bool {
        guard let a = s?.loginEmail, let b = s?.expectedEmail else { return false }
        return a.lowercased() != b.lowercased()
    }

    /// The profile's one value (ProfileShow, as the card, the menu bar and the Dock icon draw it): the in-use box draws it.
    var show: ProfileShow { ProfileShow.load(entry) }
    /// The profile's account as its record says it (AccountResolver): the in-use box and its lines show this.
    var view: AccountView { show.view }
    /// The in-use box's profile as the card has it (its lamp, line, numbers and notice with its key): the box draws this.
    var inUseRow: AccountRow { AccountRow(entry: entry, show: show) }
    /// The in-use box's plan: the record's (ProfileShow.plan), or in the split the one the profile remembers for the app's account (activePlan).
    var inUsePlan: String? { plan(show) }
    private func plan(_ show: ProfileShow) -> String? { entry.activePlan(show.view, recordPlan: show.plan) }
    /// The red in-use box's key: Sign in… when the value has a key (as the card's); none while the box isn't red.
    var inUseSignInKey: Bool {
        guard let n = UsageNotice.of(inUseRow), n.tone == .red else { return false }
        return n.key == .signIn
    }
    /// The address the in-use box's Sign in… fills in (ProfileShow.loginAddress: the folder's, in the split the Claude app's), and its
    /// pop-up's: never the account the sign-in happens to be on (that can be the wrong one). Nil (the split with the app's account known
    /// by its id only): the plain sign-in with no address filled in, as the card's.
    var inUseKeyAddress: String? { show.loginAddress }
    var popUpSignInAddress: String? { show.loginAddress }
    /// The address Claude Code's own row's Sign in… fills in: that row is about Claude Code's own account, the folder's.
    var codeKeyAddress: String? { expected }

    // MARK: what the page shows

    var value: AccountSettingsValue {
        let status = status
        var v = AccountSettingsValue()
        v.name = entry.name; v.label = entry.label; v.shownName = name
        v.choices = ProfileChoices(entry)
        v.accent = entry.accentColor.rawValue; v.accents = TileColor.accents.map { ColourOption($0) }
        v.accounts = accounts(status)
        v.accountsID = AuthReturn.accountsCard; v.bandID = SettingsLink.splitBand
        v.folder = entry.configDir
        // only for a folder that can share from another (not ~/.claude, the usual source): which items are links
        if !Account(entry).isDefaultDir {
            let linked = NewAccountSetup.sharedItems(in: entry.configDir).compactMap { i -> (SharedItem, String)? in
                if case .linked(let from) = i.state { return (i.item, from) }
                return nil
            }
            v.sharedFrom = Array(Set(linked.map(\.1))).sorted(); v.sharedItems = linked.map(\.0.title)
        }
        v.dock = dock(status)
        v.window = window
        return v
    }

    /// The Folder pop-up, worded like New profile's: each folder with who is signed in there, the one in use, other profiles' with their name.
    var folders: [AccountSettingsValue.Folder] {
        model.choices(model.configFolders, current: entry.configDir).map { c in
            if let owner = FolderRules.configOwner(c.path, among: model.accounts, except: entry.id) { return .init(path: c.path, title: "\(c.path)   \(owner.name)'s", kind: .taken) }
            return .init(path: c.path, title: "\(c.path)   \(NewAccountSetup.folderWho(c.path))",
                         kind: FolderKey.canonical(c.path) == FolderKey.canonical(entry.configDir) ? .current : .free)
        }
    }

    private var window: AccountSettingsValue.Window {
        var w = AccountSettingsValue.Window()
        w.on = entry.claudeWindow; w.usual = entry.desktop == .standard; w.waits = model.dockRestarting != nil
        w.info = DesktopMode.switchInfo(name: name, mode: entry.desktop, dataDir: entry.desktopDataDir, windowOn: entry.claudeWindow)
        w.opens = DesktopMode.opensWords(entry.desktop)
        w.offersDefault = entry.claudeWindow && entry.desktop == .separate && DefaultProfile.situation(model.accounts)?.old.id == entry.id
        return w
    }

    private func dock(_ status: StatusRecord?) -> AccountSettingsValue.Dock {
        var d = AccountSettingsValue.Dock()
        d.on = !entry.iconHidden
        d.waits = !(model.dockRestarting == nil || model.dockRestarting == entry.id)
        guard d.on else { return d }                       // (folded to its switch: nothing else shows)
        let opens = entry.dockClickOpensWindow
        d.clickOpensWindow = opens; d.openClaudeInfo = AccountSettings.openClaudeInfo(name: name); d.openClaudeWords = entry.openClaudeOnWords
        d.peek = PeekDuration.text(entry.peekShown); d.peeks = PeekDuration.all(none: opens).map(PeekDuration.text)
        // the panel's limits as this account's record has them (none for a profile that is signed out, expired, in the split or without a
        // record). This page is of a saved profile, so never the samples
        let sample = samplePanel(entry, status: status)
        d.sample = sample.limits; d.sampleCredits = sample.credits
        d.styles = IconStyle.allCases.map { st in
            .init(option: LookOption(id: st.rawValue, title: st.shortTitle, help: "\(st.title): \(st.blurb)"), image: Painter.image(icon(st, status), pixels: 96))
        }
        d.drawsTimeGone = entry.style == .pace
        d.colours = TileColor.allCases.map { ColourOption($0) }
        d.runs = DockRuns.offered(claudeWindow: entry.claudeWindow).map { ChoiceOption(id: $0.rawValue, title: $0.title) }
        d.runsInfo = AccountSettings.runsInfo(name: name, claudeWindow: entry.claudeWindow)
        d.preview = preview(status)
        return d
    }

    /// The Dock icon in a style, at the profile's numbers (samples when there are none yet).
    private func icon(_ st: IconStyle, _ status: StatusRecord?, _ h: Double? = nil, _ w: Double? = nil, countdown: TileCountdown? = nil) -> TileModel {
        TileModel(label: entry.label.isEmpty ? "?" : entry.label, fiveHour: h ?? status?.fiveHour ?? 58,
                  weekly: w ?? status?.weekly ?? 62, stale: false, style: st, tint: entry.color, frame: entry.frame,
                  fiveHourElapsed: 45, weeklyElapsed: 60, timeGone: entry.timeGone, windowOpen: entry.windowDot && entry.claudeWindow, countdown: countdown)
    }

    /// The Dock icon's preview: not running, then as the limit fills up, full with its countdown.
    private func preview(_ status: StatusRecord?) -> [AccountSettingsValue.Picture] {
        let label = entry.label.isEmpty ? "?" : entry.label
        return [.init(title: "not running", image: Painter.image(Painter.notRunning(label: label, style: entry.style, tint: entry.color, frame: entry.frame), pixels: 96))]
            + PreviewStates.all.dropFirst().map { s in
                let full = AtLimit.isFull(s.five)
                    ? AtLimit.tileCountdown(fiveHour: s.five, fiveHourResets: Date().addingTimeInterval(102 * 60), weekly: s.week, weeklyResets: nil) : nil
                return .init(title: s.title, image: Painter.image(icon(entry.style, status, s.five, s.week, countdown: full), pixels: 96))
            }
    }

    // MARK: its accounts

    private func accounts(_ status: StatusRecord?) -> AccountsValue {
        let row = inUseRow, show = row.show, view = show.view
        let notice = UsageNotice.of(row)
        var a = AccountsValue()
        a.info = AccountSettings.accountsInfo + (model.claudeKnownMissing ? " Needs Claude Code installed; it wasn't found." : "") + (status?.renewNote.map { "\nLast: \($0)" } ?? "")
        a.moved = entry.accountNote?.words
        // the split by hand, Terminal signed in and no switch waiting for the Claude app (the card's link says it, UsageNotice): both in one
        // band. A switch waiting for the app, or Terminal signed out or expired, keep the rows as they were
        if let code = view.codeRow, notice?.link != nil { a.band = band(code, show) }
        a.inUse = inUse(row, notice, status)
        a.code = view.codeRow.map { self.code($0, view) }
        a.standby = AccountBook.offerOrder(entry.standbyRows(by: view)).map {                // (never the account in use, nor Claude Code's, on standby too)
            .init(id: $0.id, address: $0.label, hides: AddressSettings.hides($0.label), plan: $0.plan.map(Account.planWords), line: standbyWords($0) + ".")
        }
        a.offerOrder = AccountBook.offerOrder(entry.standby).map(\.id)
        a.menu = loginItems(show, status)
        a.signIn = signIn; a.signingIn = signingIn
        a.signInHelp = "Claude Code's sign-in in Terminal on \(entry.configDir), no address filled in. The account that signs in becomes the one \(name) works on; the one before goes on standby."
        a.usualApp = usualApp(view, status)
        let left = leftovers
        a.leftovers = left.map { .init(id: $0.path, line: Leftovers.line($0), trashable: $0.trashable) }
        a.leftoversKey = left.map { "\($0.path)|\(LeftoverCounts.stamp($0.path).hashValue)" }.joined(separator: "\n")
        a.line = line(status, view)
        return a
    }

    private func numbers(_ limits: [Limit], _ credits: Credits?, old: Bool, _ st: StatusRecord?, none: String?) -> AccountsValue.Numbers {
        var n = AccountsValue.Numbers()
        n.limits = limits; n.credits = credits; n.creditsOld = old
        n.design = DashboardPrefs.shared.cardStyle; n.timeGone = DashboardPrefs.shared.timeGone.look
        n.none = none ?? (st?.noPlan == true ? NoPlanWords.limitsLine(st?.noPlanSince) : nil) ?? st?.problem ?? "No numbers yet: the agent reads them within a few minutes."
        return n
    }
    /// A record's own limits (Claude Code's row).
    private func numbers(_ st: StatusRecord?, none: String?) -> AccountsValue.Numbers {
        numbers(Limit.card(st, entry: entry), st?.credits, old: st?.creditsOld(pollMinutes: entry.pollMinutes) ?? false, st, none: none)
    }
    /// What a sign-in that is gone says in place of the numbers.
    private func goneWords(_ state: String?) -> String? {
        state == "noLogin" ? noSignInWords : state == "expired" ? "The sign-in ran out: Sign in…, or turn on Renew sign-in." : nil
    }
    /// What "no sign-in" says: the folder has none (its standby accounts are kept).
    private var noSignInWords: String {
        entry.standby.isEmpty ? "No Claude Code sign-in in this folder yet."
                              : "Signed out: no Claude Code sign-in in this folder. Its standby accounts are remembered."
    }
    /// The one key Claude Code's sign-in needs: Sign in… (another address, signed out, expired), or Refresh now (the Keychain's read denied,
    /// or not readable: the sign-in is there, so a fresh read, after allowing cl_audit Agent).
    private func key(_ st: StatusRecord?) -> AccountsValue.Key {
        if mismatch(st) || st?.state == "noLogin" || st?.state == "expired" { return .signIn }
        return st?.state == "denied" || st?.state == "unreadable" ? .refresh : .none
    }

    private func inUse(_ row: AccountRow, _ notice: UsageNotice?, _ status: StatusRecord?) -> AccountsValue.InUse {
        let show = row.show, view = show.view
        var u = AccountsValue.InUse()
        let title = AccountSettings.inUseTitle(view, state: status?.state, loginEmail: status?.loginEmail, expected: status?.expectedEmail, mismatch: mismatch(status))
        u.title = title.text; u.tone = title.tone; u.hides = AddressSettings.hides(title.text)
        u.plan = plan(show).map(Account.planWords)
        // the one value: the lamp (off while the sign-in needs the person, can't be read, or is on another account or another profile's,
        // whether or not that profile is still found by its name), the key, the line, the numbers
        u.lit = row.lit
        // the card's notice (CardParts.swift): red when Terminal's sign-in is on another account or gone
        if let notice, notice.tone == .red { u.problem = (notice.heading, notice.line); u.problemKey = notice.key == .signIn }
        if show.display.split?.switchWaits == true, let code = view.codeRow { u.switching = AddressSettings.words(code) }
        u.numbers = numbers(row.limits, row.usage?.credits, old: show.creditsOld(), status, none: goneWords(status?.state))
        if !["noLogin", "expired"].contains(status?.state) { u.line = row.line }
        // Claude Code on another account than the Claude app: this box is the app's account, whatever Claude Code's sign-in says; that is
        // said, with its key, on Claude Code's own row
        u.key = view.codeRow == nil ? key(status) : .none
        u.others = sharedInUseLine
        return u
    }

    /// The IN USE box's last line: which other profiles have the profile's linked account too (FolderRules.inUseNote), by
    /// the profiles file's links, as the list's line did; the box itself reads no seat (its account is the record's answer). A fact worth
    /// noticing that needs nothing, in BoxNote's info tone.
    var sharedInUseLine: BoxNote? {
        FolderRules.inUseNote(FolderRules.seatSharers(entry.seat, among: model.accounts, except: entry.id)).map { BoxNote(text: $0, tone: .info) }
    }

    /// Claude Code's account while the Claude app is still on another one (AccountView.codeRow).
    private func code(_ code: String, _ view: AccountView) -> AccountsValue.CodeRow {
        let r = model.runner(of: entry.id)
        let goal = [SwitchRunner.Phase.ready, .undone].contains(r.phase) ? nil : r.goal
        let target = AccountSettings.switchTarget(goal: goal, newest: model.newestSwitches[entry.id], standby: entry.standby, code: code, codeAccount: view.codeAccount)
        // Claude Code's own record: in the split the profile's headline record has no numbers (SplitUsage), its row has them
        let own = codeStatus
        var c = AccountsValue.CodeRow()
        c.address = code; c.plan = (own?.plan).map(Account.planWords)
        c.pick = splitSwitchTarget(code, view)?.id
        c.switching = target.map { $0.lowercased() == code.lowercased() } ?? false
        c.numbers = numbers(own, none: goneWords(own?.state))
        if !["noLogin", "expired"].contains(own?.state) { c.line = AccountView.of(own).line }
        if let t = target, !c.switching { c.unfinished = AccountView.codeRowWords(code: code, target: t) }
        c.key = key(status)
        c.loadKey = "\(entry.id) \(model.tick) \(model.switchChanges)"
        return c
    }

    /// The Switch page key of Claude Code's own account: its standby entry, else (none: a switch made elsewhere put the folder on it) Claude
    /// Code's own account as the target (AccountEntry.codeTarget; the page says what's missing).
    private func splitSwitchTarget(_ code: String, _ view: AccountView) -> StandbyAccount? {
        entry.standby.first { ($0.seat?.email ?? $0.email).lowercased() == code.lowercased() } ?? entry.codeTarget(view)
    }

    private func band(_ code: String, _ show: ProfileShow) -> AccountsValue.Band {
        let own = codeStatus, view = show.view
        var b = AccountsValue.Band()
        b.head = SplitUsage.bandHead; b.why = SplitUsage.bandWhy; b.fix = SplitUsage.bandFix
        b.appKey = SplitUsage.appSignInKey; b.terminalKey = SplitUsage.terminalSignInKey
        b.terminal = code; b.terminalPlan = (own?.plan).map(Account.planWords); b.numbers = numbers(own, none: nil)
        b.pick = splitSwitchTarget(code, view)?.id
        b.app = view.label ?? (view.recordTooLarge ? "account not known (record too large)" : "not signed in yet"); b.appHides = AddressSettings.hides(b.app)
        b.appPlan = plan(show).map(Account.planWords)
        b.canSignIn = show.loginAddress != nil; b.unknown = SplitUsage.appUnknownWords
        return b
    }

    /// A standby box's one line, all it says under its address: when it was last in use here, never any numbers (a standby
    /// account is never read).
    func standbyWords(_ s: StandbyAccount) -> String {
        s.lastInUse.map { "Last used on \(name) " + AccountBook.ago($0) }
            ?? (s.seat == nil ? "Remembered by its address: it signs in when you switch to it" : "Not used on \(name) yet")
    }

    /// Sign in… on the account in use (its box's key, its pop-up's item): the same watch a switch has (SwitchRunner),
    /// said here while it runs and when it ended.
    private var signIn: AccountsValue.SignIn {
        let r = model.runner(of: entry.id)
        if signingIn { return .waiting }
        if r.goal?.again == true { return r.phase == .waiting ? .waitingAgain : .ended }
        // a sign-in window of Settings' own keys (SignInWindow)
        if case .said(let said)? = model.signIns[entry.id] { return .said(said.note) }
        return .none
    }

    /// This profile's sign-in window (SignInWindow) is open: its other sign-in keys wait for it (one sign-in at a time on a
    /// folder; its own line below has Cancel).
    var signingIn: Bool { model.signIns[entry.id] == .waiting }

    /// The account in use is also the one the usual Claude app is signed in to (~/.claude holds it), but this profile opens its own window.
    private func usualApp(_ view: AccountView, _ status: StatusRecord?) -> String? {
        // Claude Code's account as the profile's record says it, and only while it is the account shown in use: never a
        // note about the stored account under another address
        guard entry.desktop == .separate, entry.claudeWindow, !DefaultProfile.dismissed, !["noLogin", "expired"].contains(status?.state),
              let code = view.numbersOwner?.lowercased(), code == view.label?.lowercased(),
              code == Account.signedInSeat(configDir: "~/.claude")?.email?.lowercased() else { return nil }        // (the record is read when it changed)
        return "This account is also what the usual Claude app and the claude command in Terminal use (~/.claude), but \(name) opens its own window, so Claude opened from the Dock shows other sessions."
    }

    /// The one line under the boxes.
    private func line(_ status: StatusRecord?, _ view: AccountView) -> AccountsValue.Line? {
        if mismatch(status) { return .init("The Keychain's sign-in is another account than the folder's .claude.json names.") }
        if status?.state == "denied" { return .init(AttributedString(FetchState.deniedWords), caution: true) }
        if status?.state == "unreadable" { return .init(AttributedString(AccountSettings.unreadableWords(version: model.claudeVersion)), caution: true) }
        // "was X, now on standby": only while X is on standby in the boxes too (never the active account or Claude Code's)
        guard let s = entry.seat, let was = s.was, let at = s.linkedAt, Date().timeIntervalSince(at) < 7 * 86400,
              view.mayCallStandby(was, id: entry.standby.first { ($0.seat?.email ?? $0.email).lowercased() == was.lowercased() }?.seat?.account) else { return nil }
        return .init(linkedWords(was: was, at: at))
    }

    /// "Linked today 14:32 · was …. Stays with …: …, and the window's earlier Code sessions (how-to). To watch … again,
    /// give it a profile with New profile."
    func linkedWords(was: String, at: Date) -> AttributedString {
        let w = AddressSettings.words(was)
        var a = AttributedString("Switched \(AccountSettings.when(at)) · was \(w), now on standby. Stays with \(w): a CI token from claude setup-token, connectors, cloud sessions, and the sessions it ran (")
        var howTo = AttributedString("how-to")
        howTo.link = URL(string: "https://github.com/n-uf/cl_audit#moving-a-profile-to-another-account")
        a += howTo + AttributedString(").")
        return a
    }

    /// What the account in use's pop-up lists, telling the same story as its label (the account Claude Code in this
    /// folder is signed in to, ticked), then Sign in… and Renew sign-in. Other accounts are listed by themselves (AccountList).
    var loginItems: [AccountsValue.MenuItem] { loginItems(show, status) }
    private func loginItems(_ show: ProfileShow, _ status: StatusRecord?) -> [AccountsValue.MenuItem] {
        let canSignIn = !model.claudeKnownMissing
        var items: [AccountsValue.MenuItem] = []
        if let here = show.view.numbersOwner ?? status?.loginEmail ?? status?.expectedEmail {
            let detail = [show.plan.map(Account.planWords), "this profile"].compactMap { $0 }.joined(separator: " · ")
            items.append(.init(id: "here", title: AddressSettings.words(here) + "   " + detail, checked: true))
        }
        // other accounts are the standby boxes below: this pop-up is about the account in use
        items.append(.init(id: "d2", kind: .divider))
        // without Claude Code the items that need it are greyed; this one, right above them, says why
        if !canSignIn { items.append(.init(id: "install", title: ClaudeInstall.missingInstall)) }
        items.append(.init(id: "again", title: "Sign in…", enabled: canSignIn && !signingIn))
        items.append(.init(id: "renew", title: "Renew sign-in by itself", enabled: canSignIn, kind: .toggle(entry.autoRenew)))
        return items
    }

    // MARK: what its keys do

    var actions: AccountSettingsActions {
        let id = entry.id
        var a = AccountSettingsActions()
        a.rename = { v in save("Dock icon renamed") { $0.name = v } }
        a.relabel = { v in save("icon label changed") { $0.label = v } }
        a.dropEdit = { model.unsaved = nil }
        // (Enabled is the model's: the icons, the agent and the widgets follow it at once)
        a.choose = { now, was in
            if now.enabled != was.enabled { model.setEnabled(id, now.enabled) } else { edit { $0.take(now, was: was) } }
        }
        a.pickAccent = { c in if let c = TileColor(rawValue: c) { edit { $0.accent = c } } }
        a.remove = { model.askRemove(id) }
        a.useFolder = { useFolder($0) }
        a.chooseFolder = { useFolder(pickFolder()) }
        a.putNoteAway = { edit { $0.accountNote = nil } }
        a.menu = { item in
            switch item {
            case "install": model.showInstallHelp()
            case "again": signInAgain(email: popUpSignInAddress)
            case "renew": edit { $0.autoRenew.toggle() }
            default: break
            }
        }
        a.signIn = { signInAgain(email: inUseKeyAddress) }
        a.signInCode = { signInAgain(email: codeKeyAddress) }
        a.refresh = { DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: id, userInfo: nil, deliverImmediately: true) }
        a.cancelSignIn = { model.cancelSignIn(id) }
        a.cancelSignInAgain = { model.runner(of: id).cancel() }
        a.signInAnother = {
            // a folder that is gone is never made again: nothing starts, the line says so (A4)
            if let why = ClaudeCLI.goneLine(entry.configDir) { model.message = why }
            else if let claude = model.requireClaude() { model.startSignIn(claude, entry: entry, email: nil) }
        }
        a.switchTo = { model.showSwitch(AccountEntry.switchKey(id, $0)) }
        a.forget = { s in entry.standby.first { $0.id == s }.map(forgetStandby) ?? false }
        a.loadSwitch = { await model.loadNewestSwitch(id) }
        a.showDefaultProfile = { model.showDefaultProfile() }
        a.keepLeftover = { path in edit { $0 = Leftovers.dropping(path, from: $0) } }
        a.trashLeftover = { trashLeftover($0) }
        a.revealLeftover = { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expand($0))]) }
        a.recountLeftovers = { MainActor.assumeIsolated { LeftoverCounts.shared.recount(leftoverPaths) } }
        a.refreshLeftovers = { MainActor.assumeIsolated { LeftoverCounts.shared.refresh(leftoverPaths) } }
        a.setInDock = { model.setUsageInDock(id, $0) }
        a.dockProgress = { on, _ in model.dockProgress(id, on) }
        a.peekDown = { edit { $0.peekSeconds = PeekDuration.down($0.peekShown, none: $0.dockClickOpensWindow) } }
        a.peekUp = { edit { $0.peekSeconds = PeekDuration.up($0.peekShown) } }
        a.setWindow = { model.setClaudeWindow(id, $0) }
        return a
    }

    /// The folders from before, with what each holds (counted off the main thread; the page and its keys are on it).
    private var leftovers: [Leftovers.Folder] {
        MainActor.assumeIsolated { Leftovers.offered(entry, among: model.accounts, inside: { LeftoverCounts.shared.inside($0) }) }
    }
    private var leftoverPaths: [String] { leftovers.map(\.path) }

    /// `email`: the address to sign in to, as given (the in-use box's: ProfileShow.loginAddress); nil: the plain sign-in with no address filled in, as the card's.
    func signInAgain(email: String?) {
        guard !signingIn else { return }          // its window is open: no second sign-in on the folder
        // a folder that is gone is never made again: nothing starts, the line says so (A4)
        if let why = ClaudeCLI.goneLine(entry.configDir) { model.message = why; return }
        if let email { model.runner(of: entry.id).signInAgain(email: email); return }
        if let claude = model.requireClaude() { model.startSignIn(claude, entry: entry, email: nil) }
    }

    /// Forget… on a standby account: asks first, then takes it off this profile, and the accounts found on this Mac don't
    /// bring it back. Nothing on disk changes; it is the account in use again whenever it signs in to this profile's folder.
    private func forgetStandby(_ s: StandbyAccount) -> Bool {
        guard AccountSettings.forgetAlert(s, profile: entry.name).runModal() == .alertFirstButtonReturn else { return false }
        edit { e in
            e.standby.removeAll { $0.id == s.id }
            if let seat = s.seat {
                let k = AccountList.key(seat)
                if !e.forgotten.contains(k) { e.forgotten.append(k) }
            }
        }
        return true
    }

    private func trashLeftover(_ path: String) {
        guard let f = leftovers.first(where: { $0.path == path }) else { return }
        let q = Leftovers.question(f)
        let a = NSAlert()
        a.messageText = q.title
        a.informativeText = q.detail
        a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if let why = Leftovers.trash(f, among: model.accounts) { model.message = why; return }
        edit { $0 = Leftovers.dropping(f.path, from: $0) }
    }

    /// A name or label edit, saved at once; if it clashes with another profile it isn't kept and the reason shows.
    private func save(_ what: String, _ change: (inout AccountEntry) -> Void) -> String? {
        let old = model.accounts.first { $0.id == entry.id } ?? entry
        edit(change)
        if let p = model.problem {
            let tried = model.accounts.first { $0.id == entry.id } ?? entry
            edit { $0 = old }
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

    /// A folder picked in Finder, used only if no other account has it and it's a Claude Code folder (or empty).
    private func useFolder(_ path: String?) {
        guard let path else { return }
        if let owner = FolderRules.configOwner(path, among: model.accounts, except: entry.id) {
            model.message = FolderKey.canonical(owner.configDir) == FolderKey.canonical(path)
                ? "\(path) is already used by “\(owner.name)”." : "\(path) is inside, or contains, “\(owner.name)”'s folder."
            return
        }
        switch FolderKind.of(path) {
        case .other: model.message = "\(path) isn't a Claude Code folder and isn't empty."
        case .missing: model.message = "\(path) doesn't exist."
        default: edit { $0.configDir = path }
        }
    }
}

// MARK: - The plain choices

extension ProfileChoices {
    init(_ e: AccountEntry) {
        self.init()
        enabled = e.enabled
        showFable = e.showFable; dockOpensClaude = e.dockOpensClaude; longPressDetails = e.longPressDetails; windowDot = e.windowDot
        notify = e.notify; notifyBack = e.notifyBack; notifyPercent = e.notifyPercent; pollMinutes = e.pollMinutes
        panelDesign = e.panelDesign; timeGone = e.timeGone.look
        colour = e.color.rawValue; frame = e.frame?.rawValue
        style = e.style.rawValue; runs = AccountSettings.runsShown(e).rawValue
    }
}

extension AccountEntry {
    /// The choices the page handed back: the ones that changed.
    mutating func take(_ c: ProfileChoices, was: ProfileChoices) {
        if c.showFable != was.showFable { showFable = c.showFable }
        if c.dockOpensClaude != was.dockOpensClaude { dockOpensClaude = c.dockOpensClaude }
        if c.longPressDetails != was.longPressDetails { longPressDetails = c.longPressDetails }
        if c.windowDot != was.windowDot { windowDot = c.windowDot }
        if c.notify != was.notify { notify = c.notify }
        if c.notifyBack != was.notifyBack { notifyBack = c.notifyBack }
        if c.notifyPercent != was.notifyPercent { notifyPercent = c.notifyPercent }
        if c.pollMinutes != was.pollMinutes { pollMinutes = c.pollMinutes }
        if c.panelDesign != was.panelDesign { panelDesign = c.panelDesign }
        if c.timeGone != was.timeGone { timeGone = c.timeGone == .bar ? .bar : .mark }
        if c.colour != was.colour, let v = TileColor(rawValue: c.colour) { color = v }
        if c.frame != was.frame { frame = c.frame.flatMap(TileColor.init) }
        if c.style != was.style, let v = IconStyle(rawValue: c.style) { style = v }
        if c.runs != was.runs, let v = DockRuns(rawValue: c.runs) { dockRuns = v }
    }
}

// MARK: - The words

extension AccountSettings {
    /// The Accounts card's (i): what it is, the pop-up, and Renew sign-in (an item in the pop-up).
    static let accountsInfo = "The claude.ai accounts this profile has. Its Claude Code folder holds one sign-in at a time: IN USE is the account signed in there, and the only one whose limits cl_audit reads. The others are STANDBY: signed out, with no folder of their own, so they show no limits, only when they were last used. They are found on this Mac by themselves, the way claude-transplant finds them: the Claude window's sessions folders, Claude Code's records and their backups, and the transcripts; Forget… takes one off. Switching to one (the Switch page) moves the Claude window's Code sessions and scheduled tasks to it inside this profile's folder, with a backup first and Undo, then signs Claude Code in again on the same folder as that account; the account it leaves goes on standby. Whatever account signs in to the folder, even from Terminal, is the one in use: cl_audit follows it at once. An account can be in more than one profile. Each of them shows the same numbers. cl_audit's background agent reads the sign-in from the Keychain, read-only, the same way Claude Code does; no new Keychain permission, and no sign-in is ever copied. cl_audit itself never reads or writes Keychain items during a switch; Claude Code's own sign-in updates its own item.\n\nRenew sign-in (in the account in use's pop-up): Claude Code's sign-in uses a short-lived access key, which Claude Code swaps for a fresh one whenever it runs. cl_audit only reads that key, so after a while without Claude Code it runs out and the usage stops updating. On: cl_audit then runs Claude Code once in the background (a one-line prompt, \"Reply with OK.\", on Haiku, nothing saved) so it swaps the key; at most every 30 min, using a sliver of this profile's usage. Off: the usage waits until you next use Claude Code."

    /// The IN USE box's title. While Claude Code is on another account than the Claude app (AccountView.codeRow), always the
    /// active account: Claude Code's address, expired or not, is its own row's. Otherwise as before: another address than
    /// the folder's, an expired sign-in, else the active account.
    static func inUseTitle(_ v: AccountView, state: String?, loginEmail: String?, expected: String?, mismatch: Bool) -> (text: String, tone: AccountsValue.TitleTone) {
        let active = v.label ?? (v.recordTooLarge ? "account not known (record too large)" : "not signed in yet")
        if v.codeRow != nil { return (active, .plain) }
        if mismatch { return (loginEmail ?? "another account", .danger) }
        if state == "expired" { return (loginEmail ?? expected ?? "expired", .caution) }
        return (active, .plain)
    }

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

    /// The Forget… question for a standby account. An alert's text can't blur, so while addresses are hidden it says "hidden
    /// address" and the address itself sits in an accessory view that shows it after a click on it (AddressLabel,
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

    /// The sign-in is there but isn't in a form cl_audit knows: with Claude Code's version when it's known.
    static func unreadableWords(version: String?) -> String {
        guard let v = version, !v.isEmpty else { return FetchState.unreadableWords }
        return "Signed in, but the sign-in isn't in a form cl_audit knows (Claude Code \(v)): Refresh now, or sign in again from Terminal."
    }

    /// "today 14:32", "Mon 14:32".
    static func when(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "'today' HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }

    /// Dock app runs' help: the Dock icon's own app, not Claude. It applies only when the Dock can't draw the icon itself
    /// (the agent starts no Dock icon app while the Dock draws its tile: TileTracker, Rules.swift). With Claude is named
    /// only while the profile has a Claude window, as it's offered only then.
    static func runsInfo(name: String, claudeWindow: Bool) -> String {
        "When \(name)'s Dock icon app runs: the Dock icon's own app, not Claude. Normally the Dock draws the icon itself, so the app needn't run: a click starts it. If the Dock can't (Dock Tiles turned off in System Settings ▸ General ▸ Login Items & Extensions), the app draws it, and this says when it runs. At login: all the time, from when you sign in to the Mac. "
            + (claudeWindow ? "With Claude: while \(name)'s Claude is open, quitting 10 s after it closes. " : "")
            + "When you start it: a click on its Dock tile, or its switch on the dashboard."
    }

    /// The choice as it applies: With Claude, saved, is When you start it while the Claude window is off (not offered then).
    static func runsShown(_ e: AccountEntry) -> DockRuns { !e.claudeWindow && e.dockRuns == .withWindow ? .whenStarted : e.dockRuns }

    static func runsWords(_ e: AccountEntry, dockDraws: Bool) -> String {
        if dockDraws { return "The Dock draws the icon itself, so its app needn't run: a click starts it." }
        let rule: String
        switch runsShown(e) {
        case .atLogin: rule = "all the time, from when you sign in."
        case .withWindow: rule = "while Claude is open, quitting 10 s after it closes."
        case .whenStarted: rule = "only when you start it: its Dock tile, or its switch on the dashboard."
        }
        return "The Dock isn't drawing the icon (yet), so its app runs " + rule
    }

    /// Open Claude's (i): a click, and what used to be With Dock icon (starting and quitting together), in one switch.
    static func openClaudeInfo(name: String) -> String {
        "On: a click on \(name)'s Dock icon shows the usage for Usage shows for, then opens its Claude window (with Usage shows for ▸ none, at once); starting the Dock icon (a click on its stopped tile, or its switch on the dashboard; not at login) opens the window, and quitting the Dock icon quits it too (Claude can ask about unsent work; the Dock icon's menu then has Claude window ▸ Quit and keep). Off: a click shows the usage only; the dashboard and the menus open the window. The details panel: Press and hold, a double-click or ⌥-click."
    }
}
