// Adding a Claude account, the rules: the draft of the new profile, what is checked before anything is made, what each step makes and what
// Cancel takes back. The page is audit_ui's (NewAccountView.swift); NewAccount.swift gives it these.

import AddressPrivacy
import AppKit
import audit_ui
import os
import ProfileCore

/// Items that can be shared from ~/.claude by linking them into a new folder.
enum SharedItem: String, CaseIterable, Identifiable {
    case instructions = "CLAUDE.md", agents, skills, commands, memory = "projects"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .instructions: return "instructions"
        case .agents: return "agents"
        case .skills: return "skills"
        case .commands: return "commands"
        case .memory: return "memory & history"
        }
    }
}

enum FolderSource: String { case new, existing }

struct NewAccountDraft: Equatable, Sendable {
    var name = ""
    var color: TileColor = .purple
    var share: Set<SharedItem> = [.instructions, .agents, .skills, .commands]
    var shareFrom = "~/.claude"         // the Claude Code folder the shared items are linked from
    var source: FolderSource = .new
    var existingDir: String?            // the chosen folder, when connecting an existing one
    var continueAnyway = false          // set up while Claude is still running
    var usageInDock = true              // off: no Dock icon, usage read in the background (the last step, "Start reading usage")
    /// Its own menu bar icon (On this Mac). Off by default; New profile's page starts it on (SettingsModel.startNew), first
    /// run and the default profile leave it off.
    var menuBar = false
    var claudeWindow = true             // off: no Claude window, so no Claude app sign-in step
    /// "Sign in to another account…": the address Claude Code's sign-in is filled in with (only filled in: the
    /// browser's claude.ai account decides; empty: none, optional), the address row open, and when Sign in was pressed.
    var email = ""
    var asking = false
    var signInAsked: Date?
    /// The account the folder was signed in to when Sign in was pressed (nil: none), so signing in again in the
    /// folder this setup made waits for another account, not just any sign-in.
    var seatAtAsk: Seat?
    /// How the last sign-in window ended, until the next Sign in (SignInWindow): its line under Account. A signed-in or
    /// wrong-account end says nothing here (the folder's own account tells, below), and an unconfirmed one is never
    /// taken for a sign-in (`unconfirmed`).
    var signInSaid: SignInSaid?
    var unconfirmed: Bool { signInSaid?.kind == .unverified }
    /// The sign-in window is open and followed (SignInWindow): "signing in…" until it ends, whatever the folder's record
    /// says meanwhile (a record that names an account is not yet a confirmed sign-in).
    var signInRunning = false
    /// What this setup did; Cancel undoes exactly this (an existing folder is never deleted or signed out).
    var createdConfigDir: String?
    var createdDataDir: String?
    var connected = false
    var started: Bool { createdConfigDir != nil || createdDataDir != nil || connected }
    /// Something is on disk that this setup made (a folder): Name, Folder and the account choice are fixed then; Cancel and
    /// clean up starts over. A connected existing folder alone writes nothing, so another choice can still replace it.
    var locked: Bool { createdConfigDir != nil || createdDataDir != nil }

    var id: String { Store.newID(from: name, taken: []) }
    var customLabel: String?            // the icon label, if edited (otherwise it comes from the name)
    /// An existing account whose behaviour settings (click, press and hold, panel design, icon style, refresh,
    /// notifications, login item, renewal) the new one starts with, so it acts like the others.
    var template: AccountEntry?
    var label: String { customLabel ?? String(name.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(6)) }
    var newConfigDir: String { "~/.claude-\(id)" }
    var configDir: String { source == .existing ? (existingDir ?? "") : newConfigDir }
    /// The usual Claude app is a profile's already (set when the draft starts): the new profile then gets its own window.
    var standardTaken = false
    /// The window the new profile gets, decided here once and stored in its entry (`entry.desktop`): the usual Claude app
    /// for ~/.claude while no profile has it, its own window otherwise. Never worked out from a folder again afterwards.
    var window: DesktopMode { .forNew(configDir: configDir, standardTaken: standardTaken) }
    var dataDir: String {
        switch window {
        case .separate: return "~/Library/Application Support/Claude-\(id)"
        case .standard: return FolderKey.standardDataDir
        }
    }

    var entry: AccountEntry {
        var e = AccountEntry(id: id, name: name, label: label.isEmpty ? "NEW" : label, configDir: configDir)
        if let t = template {
            e.style = t.style; e.pollMinutes = t.pollMinutes; e.notify = t.notify; e.notifyPercent = t.notifyPercent; e.notifyBack = t.notifyBack
            e.dockRuns = t.dockRuns; e.autoRenew = t.autoRenew; e.dockOpensClaude = t.dockOpensClaude
            e.peekSeconds = t.peekSeconds; e.longPressDetails = t.longPressDetails; e.panelDesign = t.panelDesign
            e.timeGone = t.timeGone
            e.windowDot = t.windowDot
        }
        e.desktop = window
        e.desktopDataDir = window == .separate ? dataDir : ""
        e.color = color
        e.accent = color
        e.iconHidden = !usageInDock
        e.claudeWindow = claudeWindow
        e.menuBar = menuBar
        e.menuBarLook = Self.newMenuBarLook       // (the template's look isn't copied: a new profile starts here)
        return e
    }

    /// A new profile's menu bar icon: Two bars, Levels, the profile's label and Countdown. MenuBarLook's own default (the
    /// carry-over from the old single item, MenuBarLegacy, too) keeps no label.
    static var newMenuBarLook: MenuBarLook {
        var l = MenuBarLook()
        l.label = true
        return l
    }
}

/// One line of the Checks card.
struct SetupCheck: Identifiable {
    /// note: a fact that needs nothing and isn't a passed check either (another profile has this account too).
    enum State { case ok, bad, warn, wait, note }
    enum Section { case account, folder, window, signIn, running }
    let id = UUID()
    let section: Section
    let state: State
    let text: String
    /// A red line blocks Sign in's folder (the profile's and the folder's lines) and Create (the window's clash too); the
    /// desktop-app line (`running`) holds only the Claude window's folder, "Checking…" too: which Claude runs is never
    /// taken for "none" before it has been read.
    var blocks: Bool { state == .bad || section == .running && state == .wait }
}

/// What has been done so far, read from disk each time (so it stays right if things happen elsewhere).
enum NewAccountSetup {
    static func shared(_ d: NewAccountDraft) -> URL { URL(fileURLWithPath: expand(d.shareFrom)) }

    /// The address the Account pop-up's label holds, when it holds one (or an account id): the label draws it through
    /// AddressPrivacy (one fixed blurred stand-in while emails are hidden; a click there opens the pop-up, the address
    /// shows on a click in step 1's "Signed in as" line), never the address under a blur or a mask of it. Its other words ("Choose an account", "not signed in yet") are plain.
    static func wellAddress(_ text: String) -> String? { AddressSettings.hides(text) ? text : nil }

    static func exists(_ path: String) -> Bool { !path.isEmpty && FileManager.default.fileExists(atPath: expand(path)) }

    /// The Claude Code folder is in place: created, or an existing one connected.
    /// A new folder counts only once this setup made it (createdConfigDir): one that was already there is a red line
    /// ("already exists"), never "ready".
    static func codeReady(_ d: NewAccountDraft) -> Bool {
        d.source == .existing ? d.connected : d.createdConfigDir != nil && exists(d.configDir)
    }

    /// The window's data folder is needed for the switch's current value (on, its own window) and isn't there yet.
    static func windowFolderMissing(_ d: NewAccountDraft) -> Bool { d.window == .separate && d.claudeWindow && !exists(d.dataDir) }

    /// The Claude Code folder is in place (created, or an existing one connected) and so is the window's data folder,
    /// which only a profile with a Claude window gets (makeWindowFolder makes it only then). Follows the switch as it is now.
    static func foldersReady(_ d: NewAccountDraft) -> Bool { codeReady(d) && !windowFolderMissing(d) }

    /// New profile's Claude window step is due: the Claude Code folder is in place (Sign in made or connected it) and the
    /// window's own data folder isn't yet. Its look at the desktop app, then that folder (windowStepLook).
    static func windowStepDue(_ d: NewAccountDraft) -> Bool { codeReady(d) && windowFolderMissing(d) }

    /// The Claude window's own sign-in is a step whenever the switch is on (its own window or the usual Claude app).
    static func needsDesktop(_ d: NewAccountDraft) -> Bool { d.claudeWindow }

    /// A red line about the profile or its Claude Code folder (its name, the folder): it holds Sign in's folder (and a
    /// connect). The Claude window's lines (its clash, the desktop app) are its own step's and never hold Sign in.
    @preconcurrency @MainActor static func codeBlocked(_ d: NewAccountDraft, accounts: [AccountEntry]) -> Bool {
        checks(d, accounts: accounts, runs: [], checked: true).contains { $0.blocks && $0.section != .running && $0.section != .window }
    }

    /// What Sign in (and a connect) waits for before it can act, as the grey line under Account says it (a hint, never red):
    /// the name, then the red lines while the Claude Code folder isn't in place. Never the desktop app: it never writes that
    /// folder. nil: it can go.
    @preconcurrency @MainActor static func signInWait(_ d: NewAccountDraft, accounts: [AccountEntry]) -> String? {
        if d.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Name the profile first." }
        // before anything is made or connected (a new folder that is already there, not made here, is a red line, never
        // "ready": signing in there would take a folder that isn't this setup's)
        if !d.started && codeBlocked(d, accounts: accounts) { return "Fix the red lines first." }
        return nil
    }

    /// What the address row's Sign in waits for, on the draft as that sign-in would leave it (forSignIn: often a new folder,
    /// whatever folder is connected now): the name, or the red line that would hold its folder, said as itself (that folder
    /// isn't the one on the page, so "fix the red lines" would point at nothing). nil: it can go.
    @preconcurrency @MainActor static func addressWait(_ d: NewAccountDraft, accounts: [AccountEntry]) -> String? {
        let next = forSignIn(d, email: d.email.trimmingCharacters(in: .whitespaces))
        guard let w = signInWait(next, accounts: accounts) else { return nil }
        if next.name.trimmingCharacters(in: .whitespaces).isEmpty { return w }
        return checks(next, accounts: accounts, runs: [], checked: true)
            .first { $0.blocks && $0.section != .running && $0.section != .window }?.text ?? w
    }

    /// Whether Claude Code's sign-in may run in the draft's folder now: before anything is made (it makes a new folder); in
    /// the folder this setup made (signing in there again); in an existing folder connected with no account in it yet (its
    /// first sign-in). Never in a connected folder that is signed in already: it is used as it is.
    static func signInAllowed(_ d: NewAccountDraft) -> Bool {
        !d.locked || (d.createdConfigDir != nil && d.source == .new) || emptyConnected(d)
    }

    /// An existing folder connected with no confirmed account in it yet (none, or only the guess an unconfirmed sign-in left):
    /// a sign-in runs there (its first, or a retry), never in a new folder.
    static func emptyConnected(_ d: NewAccountDraft) -> Bool {
        d.source == .existing && d.connected && (signedInEmail(d) == nil || d.unconfirmed)
    }

    /// The draft as a sign-in from Account leaves it: a new folder, unless something is made already (signing in again in
    /// the folder this setup made) or a connected folder waits for its first sign-in.
    static func forSignIn(_ d: NewAccountDraft, email: String) -> NewAccountDraft {
        var n = d
        n.email = email
        if !n.locked && !emptyConnected(n) { replaceFolder(&n, existing: nil) }
        return n
    }

    /// Another folder for the draft before anything is made: an existing one (used as it is, connected by the caller once
    /// nothing holds it) or, nil, a new one. What the last folder's sign-in left goes with it (its waiting, its end, its
    /// Continue anyway): it was about that folder, never this one.
    static func replaceFolder(_ d: inout NewAccountDraft, existing path: String?) {
        d.source = path == nil ? .new : .existing
        d.existingDir = path
        d.connected = false
        d.signInAsked = nil; d.seatAtAsk = nil; d.signInSaid = nil; d.signInRunning = false
        d.continueAnyway = false
    }

    /// Whether Create can add the profile now: its folders there for the switches as they are (its window's too), no red
    /// line (the Claude window's clash included; the desktop-app look only holds the window's folder, which foldersReady
    /// covers), no sign-in under way, and nothing being removed (Cancel, the window switch turning off). The page's key and
    /// SettingsModel.finishNew both ask this.
    @preconcurrency @MainActor static func canFinish(_ d: NewAccountDraft, accounts: [AccountEntry], discarding: Bool, windowBusy: Bool) -> Bool {
        foldersReady(d) && !discarding && !windowBusy && !d.signInRunning && !waiting(d)
            && !checks(d, accounts: accounts, runs: [], checked: true).contains { $0.blocks && $0.section != .running }
    }

    /// The line under Name and Folder, which are fixed once the folder is made or connected.
    /// (shown only once something is made, NewAccountDraft.locked: a connected folder alone can still be replaced)
    static func lockedNote(_ d: NewAccountDraft) -> String { "Set when the folder was made. Cancel and clean up starts over." }

    /// Why Create/Connect can't go on when it ran and the folders still aren't ready, or nil when they are: said, never silent.
    static func notReadyWhy(_ d: NewAccountDraft) -> String? {
        guard !foldersReady(d) else { return nil }
        var missing: [String] = []
        if !codeReady(d) { missing.append(d.configDir) }
        if windowFolderMissing(d) { missing.append(d.dataDir) }
        return "The folder isn't ready yet: " + (missing.isEmpty ? "something is missing" : missing.joined(separator: " and ") + (missing.count > 1 ? " aren't there" : " isn't there")) + ". Cancel and start over."
    }

    static func linksReady(_ d: NewAccountDraft) -> Bool {
        d.source == .existing || d.share.allSatisfy { item in
            !FileManager.default.fileExists(atPath: shared(d).appendingPathComponent(item.rawValue).path)
                || exists((d.configDir as NSString).appendingPathComponent(item.rawValue))
        }
    }

    /// Signed in when Claude Code has recorded this folder's account (it writes it right after the login).
    static func signedInEmail(_ d: NewAccountDraft) -> String? {
        exists(d.configDir) || d.configDir == "~/.claude" ? Account.expectedEmail(configDir: d.configDir) : nil
    }

    /// Accounts signed in in Claude Code folders on this Mac that no profile uses, each with its folder (picking one
    /// connects that folder as it is). Other profiles' folders, and folders inside or around them, are left out.
    static func freeAccounts(among accounts: [AccountEntry], folders: [FolderChoice] = Detect.configFolders()) -> [(email: String, path: String)] {
        folders.compactMap { c in
            guard let e = c.detail, FolderRules.configOwner(c.path, among: accounts) == nil else { return nil }
            return (e, c.path)
        }
    }

    /// The Account pop-up's other profiles' accounts, "address   Plan · Name's" and "address   Plan · Name's standby": each
    /// can be picked (shared seats), which signs in to it in the new profile's own folder with its address filled in. One row
    /// per seat (account and organisation, by the one owner rule): the accounts in use first, then the standby ones, each in
    /// profile order; an account in use in one profile and standing by in another shows once, as the in-use one. The address
    /// goes through AddressSettings.words (a menu row is plain text: "hidden address" while addresses are hidden). Two rows
    /// that would read the same (hidden addresses of one profile's standby accounts, or one address in two organisations)
    /// are told apart by a number after the later ones ("Work's standby 2"), which names no address. An empty address on a
    /// seat counts as none (the entry's own, or the folder's, is taken). `blur`: a test override of Show emails.
    @preconcurrency @MainActor
    static func otherAccounts(among accounts: [AccountEntry],
                              plan: (AccountEntry) -> String? = { Store.status($0.id)?.plan },
                              expected: (String) -> String? = { Account.expectedEmail(configDir: $0) },
                              blur: Bool? = nil) -> [(title: String, email: String)] {
        var out: [(title: String, email: String)] = []
        var seen: [AccountIdentity] = []
        var bases: [String] = []            // each row's title before its number
        func add(_ who: AccountIdentity, email: String?, plan: String?, owner: String) {
            guard let email, !email.isEmpty, !seen.contains(where: { $0.sameAccount(who) }) else { return }
            seen.append(who)
            let detail = [plan.map(Account.planWords), owner].compactMap { $0 }
            let base = AddressSettings.words(email, blur: blur) + "   " + detail.joined(separator: " · ")
            let same = bases.filter { $0 == base }.count
            bases.append(base)
            out.append((same > 0 ? base + " \(same + 1)" : base, email))
        }
        for o in accounts {
            let e = o.seat?.email.flatMap { $0.isEmpty ? nil : $0 } ?? expected(o.configDir)
            var who = o.seat.map { AccountIdentity($0) } ?? AccountIdentity(account: nil, email: e, organization: nil, source: .guessed)
            if (who.email ?? "").isEmpty { who.email = e }
            add(who, email: e, plan: plan(o), owner: o.name + "'s")
        }
        for o in accounts {
            for s in o.standby {
                add(s.identity, email: s.identity.email, plan: s.plan, owner: o.name + "'s standby")
            }
        }
        return out
    }

    /// The address row's field and its grey line: the address only fills in the sign-in, the browser's account decides.
    static let addressPlaceholder = "name@example.com (optional)"
    static let addressHelp = "Leave it empty to choose the account in your browser."

    /// On this Mac's grey line under a Claude window that's on.
    static func windowWords(standard: Bool) -> String {
        standard ? "The usual Claude app, with its sign-in and Code sidebar." : "Its own window, with its own sign-in and Code sidebar."
    }
    /// On this Mac's grey line under a menu bar icon that's on.
    static let menuBarWords = "Style and colours: in Settings after."

    /// Why Sign in (the address route) can't go with this address, or nil: only an address that isn't one. The address is
    /// optional: empty signs in with none, and the account picked in the browser is the folder's, read afterwards. Another
    /// profile's account is no problem (shared seats): `addressNote` says so.
    static func addressProblem(_ email: String) -> String? {
        let e = email.trimmingCharacters(in: .whitespaces)
        if e.isEmpty { return nil }
        guard e.contains("@"), !e.hasPrefix("@"), !e.hasSuffix("@"), !e.contains(" ") else { return "That isn't an email address. Leave it empty to pick the account in the browser." }
        return nil
    }

    /// The tone of the shared notes below (under Account and in Sign in's step): a fact, never a fault (muted, never amber).
    static let sharedNoteTone: BoxNote.Tone = .muted

    /// The muted note for an address typed that another profile has, in use or standing by (FolderRules.sharedNote), or nil.
    /// The address only fills in the sign-in, so this is the early, by-address part; afterwards the account and organisation
    /// ids decide (`signInNote`).
    @preconcurrency @MainActor
    static func addressNote(_ email: String, among accounts: [AccountEntry],
                            signedIn: (String) -> Seat? = Account.signedInSeat) -> String? {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard !e.isEmpty, addressProblem(e) == nil else { return nil }      // no address: the folder's account decides afterwards
        let typed = AccountIdentity(account: nil, email: e, organization: nil, source: .guessed)
        return FolderRules.sharedNote(FolderRules.seatSharers(typed, among: accounts, signedIn: signedIn))
    }

    /// The muted note for the account the draft's folder is signed in to, when another profile has it too, or nil.
    @preconcurrency @MainActor
    static func signInNote(_ d: NewAccountDraft, among accounts: [AccountEntry],
                           signedIn: (String) -> Seat? = Account.signedInSeat) -> String? {
        guard signedInEmail(d) != nil else { return nil }
        return FolderRules.sharedNote(FolderRules.seatSharers(signedIn(d.configDir), among: accounts, signedIn: signedIn))
    }

    /// A free folder already signed in to this address, if any: picking it connects that folder, no new sign-in.
    static func freeFolder(for email: String, among accounts: [AccountEntry], folders: [FolderChoice] = Detect.configFolders()) -> String? {
        let e = email.trimmingCharacters(in: .whitespaces).lowercased()
        guard !e.isEmpty else { return nil }
        return freeAccounts(among: accounts, folders: folders).first { $0.email.lowercased() == e }?.path
    }

    /// Sign in was pressed and the folder doesn't name another account yet: nothing signed in, or still the account it
    /// had when Sign in was pressed. Stops waiting after an hour (Sign in can be pressed again).
    static func waiting(_ d: NewAccountDraft, now: Date = Date(), signedIn: (String) -> Seat? = Account.signedInSeat) -> Bool {
        guard let asked = d.signInAsked, now.timeIntervalSince(asked) < 3600 else { return false }
        guard exists(d.configDir) || d.configDir == "~/.claude", let s = signedIn(d.configDir) else { return true }
        return d.seatAtAsk.map { s.same($0) } ?? false
    }

    /// Who is signed in in a folder, for the Folder pop-ups (New profile and Settings ▸ a profile ▸ Claude Code).
    @preconcurrency @MainActor static func folderWho(_ p: String) -> String {
        switch FolderKind.of(p) {
        case .claudeCode(let e): return e.map { AddressSettings.words($0) } ?? "not signed in"
        case .empty: return "empty"
        case .missing: return "doesn't exist"
        case .other: return "not a Claude Code folder"
        }
    }

    /// What a Claude Code folder has of the items New profile can link: linked from another folder (which one), its own,
    /// or not there. Read only: it looks at the links and changes nothing.
    enum SharedState: Equatable { case linked(from: String), own, missing }

    static func sharedItems(in configDir: String) -> [(item: SharedItem, state: SharedState)] {
        let dir = expand(configDir), fm = FileManager.default
        return SharedItem.allCases.map { item in
            let p = (dir as NSString).appendingPathComponent(item.rawValue)
            if let dest = try? fm.destinationOfSymbolicLink(atPath: p) {
                let target = dest.hasPrefix("/") ? dest : ((dir as NSString).appendingPathComponent(dest) as NSString).standardizingPath
                return (item, .linked(from: tilde((target as NSString).deletingLastPathComponent)))
            }
            return (item, fm.fileExists(atPath: p) ? .own : .missing)
        }
    }

    /// The red line while which Claude runs couldn't be checked.
    static let failedWords = RunsMonitor.failedWords + ", so the Claude window's folder isn't made yet"

    /// What keeps the Claude window's data folder from being made on a look made at the click, or nil: the desktop-app line
    /// when it blocks. `runs` nil: which Claude runs couldn't be checked.
    @preconcurrency @MainActor static func runsBlock(_ d: NewAccountDraft, accounts: [AccountEntry], runs: [ClaudeRun]?) -> String? {
        checks(d, accounts: accounts, runs: (runs ?? []).filter { $0.kind != .terminal }, checked: runs != nil, failed: runs == nil)
            .first { $0.section == .running && $0.blocks }?.text
    }

    /// Every line about the draft, in order: the name, the folder, the window, the sign-in, the desktop app. A `.bad` line
    /// blocks (SetupCheck.blocks). `failed`: which Claude runs couldn't be checked (RunsMonitor.failed): a red line, never
    /// "the desktop app is closed".
    /// (Main thread: its lines name accounts as Show emails lets them.)
    @preconcurrency @MainActor static func checks(_ d: NewAccountDraft, accounts: [AccountEntry], runs: [ClaudeRun], checked: Bool, failed: Bool = false) -> [SetupCheck] {
        var out: [SetupCheck] = []
        let name = d.name.trimmingCharacters(in: .whitespaces)
        // no name: nothing can be made without one (a grey hint, `.wait`); emptied after a folder was connected, a red line,
        // so Create can't add a profile with no name
        if name.isEmpty { out.append(.init(section: .account, state: d.started ? .bad : .wait, text: "Name the profile first.")) }
        // the name: only a clash is worth a line (the caption under the field says what it's for)
        if accounts.contains(where: { $0.name.lowercased() == name.lowercased() }) { out.append(.init(section: .account, state: .bad, text: "Another profile is already called “\(name)”")) }

        // the Claude Code folder
        if d.source == .new {
            if let owner = FolderRules.configOwner(d.configDir, among: accounts) {
                out.append(.init(section: .folder, state: .bad, text: "\(d.configDir) overlaps “\(owner.name)”'s folder. Pick another name."))
            } else if exists(d.configDir) && d.createdConfigDir == nil {
                out.append(.init(section: .folder, state: .bad, text: "\(d.configDir) already exists. Choose “Existing folder” to connect it, or pick another name."))
            } else if !name.isEmpty {
                out.append(.init(section: .folder, state: .ok, text: "New folder \(d.configDir)"))
            }
        } else if let dir = d.existingDir {
            if let owner = FolderRules.configOwner(dir, among: accounts) {
                let same = FolderKey.canonical(owner.configDir) == FolderKey.canonical(dir)
                out.append(.init(section: .folder, state: .bad, text: same ? "\(dir) is already used by “\(owner.name)”." : "\(dir) is inside, or contains, “\(owner.name)”'s folder."))
            } else {
                switch FolderKind.of(dir) {
                case .missing: out.append(.init(section: .folder, state: .bad, text: "\(dir) doesn't exist."))
                case .other: out.append(.init(section: .folder, state: .bad, text: "\(dir) isn't a Claude Code folder and isn't empty."))
                case .empty:
                    out.append(.init(section: .folder, state: .ok, text: "Free · empty, Claude Code sets it up when you sign in"))
                case .claudeCode:
                    out.append(.init(section: .folder, state: .ok, text: "Free · a Claude Code folder"))
                }
            }
        } else {
            out.append(.init(section: .folder, state: .wait, text: "Pick the folder to connect"))
        }

        // the desktop window
        do {
            if let owner = FolderRules.windowOwner(d.window, d.dataDir, among: accounts) {
                out.append(.init(section: .window, state: .bad, text: d.window == .standard ? "The usual Claude app is “\(owner.name)”'s window" : "\(d.dataDir) is already “\(owner.name)”'s window"))
            } else {
                let standardOwner = FolderRules.windowOwner(.standard, FolderKey.standardDataDir, among: accounts)
                out.append(.init(section: .window, state: .ok, text: d.window == .standard ? "The usual Claude app and its sign-in"
                                 : "Own window and sign-in" + (standardOwner.map { " · standard is \($0.name)'s" } ?? "")))
            }
        }

        // the sign-in: the account (account and organisation ids, from the folder's .claude.json) may be another profile's
        // too (shared seats): a muted note (a fact, .note: neither passed nor a problem), never a block; the address typed only filled in the sign-in, so another one is
        // said, not refused
        if let email = signedInEmail(d) {
            if !d.email.isEmpty, d.email.lowercased() != email.lowercased() {
                out.append(.init(section: .signIn, state: .warn, text: "Signed in as \(AddressSettings.words(email)), not \(AddressSettings.words(d.email)): the browser's claude.ai account decided"))
            } else {
                out.append(.init(section: .signIn, state: .ok, text: "Signed in as \(AddressSettings.words(email))"))
            }
            if let note = signInNote(d, among: accounts) { out.append(.init(section: .signIn, state: .note, text: note)) }
        }

        // The desktop app open: it writes sign-in and settings into a window's data folder, which matters only until the
        // new window's own folder exists (New profile's Claude window step). The Claude Code folder is never in its way:
        // the desktop app never writes it (its Code tab uses ~/.claude, sign-in runs in Terminal, shared items are links),
        // so Sign in makes it without this check. Claude Code in Terminal doesn't get in the way.
        let appRuns = runs.filter { $0.kind != .terminal }
        if !windowFolderMissing(d) { return out }
        if failed { out.append(.init(section: .running, state: .bad, text: failedWords)) }
        else if !checked { out.append(.init(section: .running, state: .wait, text: "Checking whether the desktop app is open…")) }
        else if appRuns.isEmpty { out.append(.init(section: .running, state: .ok, text: "The desktop app is closed")) }
        else {
            let apps = appRuns.filter { $0.kind == .desktop }.count
            out.append(.init(section: .running, state: d.continueAnyway ? .warn : .bad,
                             text: "The desktop app is open (\(apps) window\(apps == 1 ? "" : "s"))"))
        }
        return out
    }

    /// A connected folder after Cancel: "~/.claude-x stays as it is, signed in" (it is never signed out or deleted).
    static func keptWords(_ d: NewAccountDraft) -> String {
        "\(d.configDir) stays as it is" + (signedInEmail(d) != nil && !d.unconfirmed ? ", signed in" : "")   // (a guess isn't "signed in")
    }

    /// What Cancel will undo, for the confirmation.
    @preconcurrency @MainActor static func discardSummary(_ d: NewAccountDraft) -> String {
        guard d.locked else { return d.connected ? keptWords(d) + "." : "Nothing has been created yet." }
        var parts: [String] = []
        if d.createdConfigDir != nil, let e = signedInEmail(d) { parts.append("signs out the Claude Code sign-in (\(AddressSettings.words(e)))") }
        if let a = ownWindow(d), ClaudeWindow.isOpen(a) { parts.append("quits its Claude window") }
        let dirs = [d.createdConfigDir, d.createdDataDir.map { _ in "its desktop data folder" }].compactMap { $0 }
        if !dirs.isEmpty { parts.append("deletes " + dirs.joined(separator: " and ")) }
        let first = parts.joined(separator: ", ")
        let kept = d.source == .existing ? " \(d.configDir) is left as it is." : " Nothing in ~/.claude is touched."
        return first.prefix(1).uppercased() + first.dropFirst() + "." + kept
    }

    /// Undoes what this setup created: the window it opened, the login it made, the folders it created. Folders that existed
    /// before are left alone. False, with nothing changed, when its window didn't quit in time (it may be asking about work
    /// under way): its folders are never deleted under it, and Cancel can be pressed again. Blocks; call off the main thread.
    @discardableResult
    static func discard(_ d: NewAccountDraft, claude: String?) -> Bool {
        let fm = FileManager.default
        // the window started on the window folder this setup made quits first, confirmed by identity (pid and start time);
        // never another window (ownWindow)
        if let a = ownWindow(d), !ClaudeWindow.quitAndWait(a, seconds: discardWait) { return false }
        // Never the default folder: ~/.claude's sign-in (Claude Code's own "Claude Code-credentials", which the usual Claude
        // app and `claude` in Terminal use) and its folder are never this draft's to sign out or delete, whatever it recorded.
        let ownConfig = d.createdConfigDir.flatMap { Account.isDefault(configDir: $0) ? nil : $0 }
        if let dir = ownConfig, let claude, signedInEmail(d) != nil { ClaudeCLI.logout(claude, configDir: dir) }
        // opened again meanwhile (the sign-out takes a moment): its folders stay; Cancel again quits it
        if let a = ownWindow(d), ClaudeWindow.isOpen(a) { return false }
        if let dir = ownConfig {
            try? fm.removeItem(at: URL(fileURLWithPath: expand(dir)))      // removes the links, not what they point to
            try? fm.removeItem(at: ClaudeCLI.loginScript(dir))
        }
        if let dir = d.createdDataDir { try? fm.removeItem(at: URL(fileURLWithPath: expand(dir))) }
        return true
    }
    /// How long Cancel waits for the window to quit (a check's seam).
    static var discardWait: TimeInterval {
        get { discardWaitHeld.withLock { $0 } }
        set { discardWaitHeld.withLock { $0 = newValue } }
    }
    private static let discardWaitHeld = OSAllocatedUnfairLock<TimeInterval>(initialState: 4)
    static let windowKept = "The window didn't quit; its folders are kept. Quit it, then Cancel again."

    /// The window Cancel quits: the one started on the window folder this setup made (by that folder, whatever the draft's name
    /// says now), or none. Never the usual Claude window (the standard data folder), which a new profile never owns here.
    static func ownWindow(_ d: NewAccountDraft) -> Account? {
        guard let dir = d.createdDataDir, !dir.isEmpty,
              FolderKey.canonical(expand(dir)) != FolderKey.canonical(expand(FolderKey.standardDataDir)) else { return nil }
        var e = d.entry
        e.desktop = .separate; e.desktopDataDir = dir
        return Account(e)
    }

    /// Whether this account's own Claude window is signed in, and to the same claude.ai account as Claude Code.
    enum DesktopSignIn { case notChecked, notSignedIn, same, different, unknown }

    /// Reads the window's config.json (AppSignIn.storedSignIn) only for whether a login is stored and which account it last
    /// used (an account id, not the organisation); nothing from it is kept or shown. The usual Claude app is checked too.
    static func desktopSignIn(_ d: NewAccountDraft) -> DesktopSignIn {
        guard d.claudeWindow, foldersReady(d) else { return .notChecked }
        switch AppSignIn.storedSignIn(dataDir: expand(d.dataDir)) {
        case .none: return .notSignedIn
        case .unknown: return .unknown
        case .account(let desktop):
            guard let code = Account.expectedAccountUuid(configDir: d.configDir) else { return .unknown }
            return desktop == code.lowercased() ? .same : .different
        }
    }

    static func windowOpen(_ d: NewAccountDraft) -> Bool {
        Launcher.activity(for: [Account(d.entry)])[expand(d.configDir)]?.desktopOpen ?? false
    }

    /// Creates the new folder (with links from ~/.claude) or connects the existing one, and creates the separate window's
    /// data folder: first run and the default profile, which make both at once. Records what it created, so Cancel can
    /// remove exactly that.
    static func createOrConnect(_ d: inout NewAccountDraft) throws {
        try createCode(&d)
        try makeWindowFolder(&d)                                            // no Claude window: no folder for one
    }

    /// The Claude Code folder alone: the new folder with its links, or the existing one connected. New profile's Sign in
    /// makes it first, with no look at the desktop app (which never writes it); the window's folder is its own step.
    static func createCode(_ d: inout NewAccountDraft) throws {
        let fm = FileManager.default
        if d.source == .new {
            let config = URL(fileURLWithPath: expand(d.configDir))
            if !exists(d.configDir) { try fm.createDirectory(at: config, withIntermediateDirectories: true); d.createdConfigDir = d.configDir }
            for item in d.share {
                let src = shared(d).appendingPathComponent(item.rawValue)
                let dst = config.appendingPathComponent(item.rawValue)
                guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path),
                      (try? fm.destinationOfSymbolicLink(atPath: dst.path)) == nil else { continue }
                try fm.createSymbolicLink(at: dst, withDestinationURL: src)
            }
        } else {
            d.connected = true
        }
    }

    /// The separate window's data folder, made when the switch is on and it isn't there, and recorded so Cancel and the
    /// switch remove exactly that. createOrConnect (first run, the default profile) and New profile's Claude window step
    /// (windowStepLook, only after its look found the desktop app closed) both make it here.
    static func makeWindowFolder(_ d: inout NewAccountDraft) throws {
        guard windowFolderMissing(d) else { return }
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: expand(d.dataDir)), withIntermediateDirectories: true)
        d.createdDataDir = d.dataDir
    }

    /// The Claude window turned on: its step (windowStepDue) makes its folder once the Claude Code folder is in place, after
    /// its own look at the desktop app, asked again whatever an earlier Continue anyway said. Makes nothing.
    static func windowOn(_ d: inout NewAccountDraft) {
        d.claudeWindow = true
        d.continueAnyway = false
    }

    /// The Claude window step: the look made at the click (`runs` nil: which Claude runs couldn't be checked) and, only when
    /// it found nothing in the way, the window's folder (makeWindowFolder). The line that held it, or nil when the folder is
    /// there now.
    /// `anyway`: its Continue anyway, taken for this look only and kept on the draft only once this look ran (never a flag
    /// left set by a look that didn't happen).
    @preconcurrency @MainActor static func windowStepLook(_ d: inout NewAccountDraft, accounts: [AccountEntry], runs: [ClaudeRun]?, anyway: Bool = false) -> String? {
        guard windowStepDue(d) else { return nil }
        var asked = d
        if anyway { asked.continueAnyway = true }
        if let why = runsBlock(asked, accounts: accounts, runs: runs) { return why }
        if anyway { d.continueAnyway = true }
        do { try makeWindowFolder(&d) } catch { return PlainWords.why(error) }
        return nil
    }

    /// Why the Claude window can't be turned off after the folder is made, or nil: a window this setup didn't start (on a
    /// window folder it didn't make) is open, and it is never quit from here.
    static func windowOffBlock(_ d: NewAccountDraft, isOpen: (Account) -> Bool = ClaudeWindow.isOpen) -> String? {
        guard d.claudeWindow, d.window == .separate, d.createdDataDir == nil, exists(d.dataDir), isOpen(Account(d.entry)) else { return nil }
        return notOurWindow
    }
    static let notOurWindow = "A Claude window this setup didn't start is open on its folder.\nThe switch stays on."
    static let windowQuitFirst = "The Claude window this setup started was quit first."
    static let windowDidntQuit = "The Claude window didn't quit in time.\nThe switch stays on. Quit the window, then turn the switch off again."
    static let windowFolderKept = "The window's folder couldn't be removed.\nThe switch stays on."

    enum WindowOff: Equatable { case off(quit: Bool), kept(String) }

    /// Turning the Claude window off after the folder is made: the window this setup started quits first, then that folder
    /// goes. Which window is this setup's goes by the folder it made (ownWindow: createdDataDir), as Cancel's clean-up does;
    /// pid plus start time only confirm that the instances asked to quit are gone (ClaudeWindow.quitAndWait).
    /// A folder it didn't make stays, and a window it didn't start is never quit (windowOffBlock). `kept`: the switch stays
    /// on and the draft is unchanged (its window may have quit). Blocks; call off the main thread, then `turnedOff` on the draft.
    static func windowOff(_ d: NewAccountDraft) -> WindowOff {
        if let why = windowOffBlock(d) { return .kept(why) }
        var quit = false
        if let a = ownWindow(d), ClaudeWindow.isOpen(a) {
            guard ClaudeWindow.quitAndWait(a, seconds: discardWait) else { return .kept(windowDidntQuit) }
            quit = true
        }
        if let a = ownWindow(d), ClaudeWindow.isOpen(a) { return .kept(windowDidntQuit) }     // opened again meanwhile
        if let dir = ownWindow(d).flatMap({ _ in d.createdDataDir }) {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: expand(dir)))
            // still there: the switch stays on and createdDataDir stays, so Cancel or the switch can try again
            if exists(dir) { return .kept(windowFolderKept) }
        }
        return .off(quit: quit)
    }

    /// The draft after windowOff said `off`: no window, and no window folder of its own to clean up.
    static func turnedOff(_ d: inout NewAccountDraft) {
        d.claudeWindow = false
        d.createdDataDir = nil
    }
}
