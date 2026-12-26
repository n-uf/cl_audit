// Launcher: what the "cl_audit" app itself shows.
//   Click on its Dock icon  → the launcher palette: every account with its real icon and mini bars.
//   Press and hold          → the main screen: a card per account plus a summary.
//   Click an account's icon → opens Claude for that account (desktop window).
// Both read the status the icon apps save, so they need no login of their own.
// Here: opening Claude and Terminal, and what audit_ui's views (LauncherPalette.swift, MainWindow.swift, TopStrip.swift, AccountCard.swift,
// ProfileControls.swift) show of the profiles (LauncherModel.swift) and do. When each window opens is ManagerUI.swift's.

import AddressPrivacy
import AppKit
import audit_ui
import CLUI
import ClaudeAuth
import Combine
import ProfileCore

// MARK: - Opening Claude for an account

enum Launcher {
    static let claudeBundleID = Handover.claudeID

    /// The data folder a running Claude desktop app was started with (nil = the standard window), as one
    /// comparable key. Exact, so "Claude-work" never matches "Claude-work-2". Its arguments come from the kernel
    /// (Processes): no helper process, so it's safe to call while SwiftUI draws.
    static func dataDirKey(of pid: pid_t) -> String {
        let dir = Processes.arguments(of: pid).first { $0.hasPrefix("--user-data-dir=") }.map { String($0.dropFirst("--user-data-dir=".count)) }
        return FolderKey.canonical(dir ?? FolderKey.standardDataDir)
    }

    /// The key of the window an account opens (its own data folder, or the standard one).
    static func dataDirKey(of account: Account) -> String {
        FolderKey.canonical(account.claudeUserDataDir ?? FolderKey.standardDataDir)
    }

    /// Whether a running Claude desktop app is this account's window (its own data folder, or the standard one).
    static func isWindow(of account: Account, _ app: NSRunningApplication) -> Bool {
        dataDirKey(of: app.processIdentifier) == dataDirKey(of: account)
    }

    /// Brings the account's Claude window to the front, or starts it. activate: false starts it behind the window in
    /// front (the agent reopening windows after a Claude update). `front`: the app in front, when it isn't this one (the Dock icon
    /// clicked): whatever opens comes in its place (Handover).
    static func openClaude(_ account: Account, activate: Bool = true, inPlaceOf front: NSRunningApplication? = nil) {
        guard account.hasWindow else { return }        // a profile without a Claude window never opens one
        // a restore (or an import's re-point, the default-profile move) is writing its files: the window stays closed
        // meanwhile; asked for by a click, cl_audit shows that run's page
        if let m = SwitchMarker.blocking(account) {
            if activate { Installer.openSwitch(AccountEntry.switchKey(m.profile, m.standby), inPlaceOf: front) }
            return
        }
        // a switch moved its sessions and closed the window, and isn't settled yet (Undo, the sign-in, Leave it as it is): the
        // Claude app must not run on sessions that aren't linked; asked for by a click, cl_audit shows that switch's page
        let windowKey = dataDirKey(of: account)
        if let r = SwitchLedger.keepsClosed(matchingDataDir: { FolderKey.canonical($0) == windowKey }) {
            if activate { Installer.openSwitch(AccountEntry.switchKey(r.profile, r.standby), inPlaceOf: front) }
            return
        }
        let running = Processes.claudeApps()
        if let app = running.first(where: { isWindow(of: account, $0) }) {
            app.unhide()
            Handover.bring(app, inPlaceOf: front, options: [.activateAllWindows])
            return
        }
        // its Claude Code folder gone: not started with it (the app's own claude would make it again); asked for by a click,
        // the alert says why, in the sign-in keys' words
        guard FolderGuard.mayLaunch("window", account.configDir) else {
            if activate, let why = ClaudeCLI.goneLine(account.configDir, nothing: "the Claude window wasn't opened") { ClaudeCLI.tellGone(why) }
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = activate
        cfg.createsNewApplicationInstance = !running.isEmpty || account.claudeUserDataDir != nil
        if let dir = account.claudeUserDataDir { cfg.arguments = ["--user-data-dir=\(dir)"] }
        if !account.isDefaultDir {
            var env = ProcessInfo.processInfo.environment
            env["CLAUDE_CONFIG_DIR"] = account.configDir
            cfg.environment = env
        }
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in }
    }

    /// Whether the account's Claude desktop window is running (matched by its data folder).
    struct Activity {
        var desktopOpen = false
    }

    static func activity(for accounts: [Account]) -> [String: Activity] {
        let running = Processes.claudeApps()
        let keys = Set(running.map { dataDirKey(of: $0.processIdentifier) })
        var result: [String: Activity] = [:]
        for a in accounts { result[a.configDir] = Activity(desktopOpen: keys.contains(dataDirKey(of: a))) }
        return result
    }

    /// Opens Terminal running Claude Code with the account's settings folder.
    static func openTerminal(_ account: Account) {
        openTerminal(account, what: "terminal", script: terminalScript(account)) { claude, file in
            SignInScript.write(Data((terminalLines(account, claude: claude).joined(separator: "\n") + "\n").utf8), to: file)
        }
    }

    /// The one way cl_audit opens Terminal on a profile's folder for Claude Code itself (the Terminal key, Use a week reset…:
    /// WeekReset): the folder gone, the alert says why (as the sign-in keys do); `claude` looked for off the main thread (a
    /// login shell can take seconds); the folder guard asked as `what`; then `write` makes the script at `file` (made new,
    /// owner only, never through a link; false: nothing opens) and Terminal opens it. `launched` runs (off the main thread)
    /// only once Terminal was opened.
    static func openTerminal(_ account: Account, what: String, script file: URL, write: @escaping (_ claude: String, _ file: URL) -> Bool,
                             launched: (() -> Void)? = nil) {
        if let why = ClaudeCLI.goneLine(account.configDir, nothing: "nothing was started") { ClaudeCLI.tellGone(why); return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let claude = ClaudeCLI.find() else { ClaudeInstall.showAlert(); return }
            guard FolderGuard.mayLaunch(what, account.configDir), write(claude, file) else { return }
            if ClaudeCLI.openTerminal(file) { launched?() }
        }
    }

    /// The Terminal key's script, line by line: plain `claude` in the shell's place, on the folder.
    static func terminalLines(_ account: Account, claude: String) -> [String] {
        let q = SignInScript.q
        // the script runs when Terminal opens it (a stale one may stay in TMPDIR): it checks the folder again itself
        let recheck = "[ -d \"$CLAUDE_CONFIG_DIR\" ] && [ ! -L \"$CLAUDE_CONFIG_DIR\" ] || { echo \(q("\(tilde(account.configDir)) isn't there any more; nothing started.")); exit 1; }"
        return ["#!/bin/zsh -l", "cd ~"]
            + (account.isDefaultDir ? ["unset CLAUDE_CONFIG_DIR"] : ["export CLAUDE_CONFIG_DIR=\(q(account.configDir))", recheck])
            + ["exec \(q(claude))"]
    }

    /// The Terminal key's script file for a folder: TMPDIR and the folder's short hash.
    static func terminalScript(_ account: Account) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-claude-\(Account.sha8(account.configDir)).command")
    }
}

// MARK: - The top strip

extension AccountChips {
    /// `moveProfile`: a key dropped: the profiles in this order (saved; LauncherActions.moveProfile). No default, so every strip saves.
    init(model: LauncherModel, moveProfile: @escaping ([String]) -> Void) {
        // (every profile has a key, a hidden one's is unlatched, so a drop's place is its place among all of them)
        self.init(live: LiveValue([model]) {
            model.rows.map { Chip(id: $0.id, name: $0.entry.name, light: ProfileLED.lamp($0.entry.ownColor).color, on: !model.hidden.contains($0.id)) }
        }, toggle: { model.toggle($0) }, move: { model.move($0, to: $1, among: $2, save: moveProfile) })
    }
}

extension TopStrip {
    /// `settings`: on the Settings page, whether everything is saved; on the dashboard, that a card or key dropped was. `moveProfile`: a
    /// profile key dropped: the profiles in this order (saved); no default, so every strip saves.
    init(model: LauncherModel, settings: SettingsModel? = nil, dashboard: Bool, fill: Bool = false, refresh: @escaping () -> Void,
         openGeneral: @escaping () -> Void = {}, moveProfile: @escaping ([String]) -> Void) {
        let starter = AgentStarter.shared
        self.init(
            live: LiveValue([model, starter]) { TopStripValue(model, starter) },
            chips: { AccountChips(model: model, moveProfile: moveProfile) },
            status: dashboard ? nil : settings.map { s in { SettingsStatus(model: s) } },
            saved: LiveValue(settings.map { [$0] } ?? []) { settings?.savedNote == "order" }, fill: fill,
            // the strip's one key: make the numbers current. It refreshes; with the agent down it starts it first (and tries again after
            // three failed starts); paused, it starts it now
            refresh: {
                switch StripState.of(model, starter) {
                case .paused: starter.startNow(then: refresh)
                case .wontStart: starter.start(reason: "the key", then: refresh)
                default:
                    if Agent.isAlive(Agent.readMark()) { refresh() } else { starter.start(reason: "the key", then: refresh) }
                }
            }, openGeneral: openGeneral)
    }
}

extension TopStripValue {
    init(_ model: LauncherModel, _ starter: AgentStarter) {
        let state = StripState.of(model, starter), w = state.words
        var opens = false, waiting = false, updating = false
        let help: String
        switch state {
        case .wontStart: opens = true; help = "Try again"
        case .allDisabled: opens = true; help = "Nothing to refresh: every profile is disabled"
        case .starting: waiting = true; help = "Waiting for the agent to start"
        case .paused: help = "Start the agent now, skipping the pause"
        case .updating: updating = true; help = "Updating…"
        default: help = Agent.isAlive(model.agent) ? "Refresh now (⌘R)" : "Start the agent and refresh (⌘R)"
        }
        // (one profile needs no key, unless it is a hidden one: with the others disabled its key is the only way to its card)
        self.init(keys: model.rows.count > 1 || (!model.rows.isEmpty && model.shownRows.isEmpty), words: StripWords(text: w.text, dim: w.dim, tone: w.tone, help: w.help, opens: opens),
                  key: Key(waiting: waiting, updating: updating, refreshing: model.refreshing, help: help))
    }
}

// MARK: - Every profile disabled

extension LauncherModel {
    /// What the Dashboard and the launcher say while every profile is disabled; nil: not so.
    var allDisabledWords: DisabledNote.Words? {
        allDisabled.map { _ in .init(title: ActiveProfiles.allDisabledTitle, detail: ActiveProfiles.allDisabledDetail) }
    }
}

extension LauncherActions {
    /// Settings; while every profile is disabled, at the first one's page, whose Profile card turns it on.
    func openSettings(_ model: LauncherModel) {
        if let id = model.allDisabled { settingsLink(SettingsLink(profile: id)) } else { settings() }
    }
}

// MARK: - The launcher palette

extension DetailsController {
    /// The height a panel may take: the visible part of its screen, less the gap kept at both edges (as `frame(for:)`). A panel not yet
    /// opened has the screen the pointer is on; one that is open, its own.
    static func availableHeight(on own: NSScreen? = nil) -> CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = own ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        return screen.visibleFrame.height - 16
    }
}

extension PaletteFit {
    static func apply(to host: PanelHostingView<PaletteView>, model: LauncherModel, week: WeekSummary, actions: LauncherActions,
                      available: CGFloat) -> (cap: CGFloat?, size: NSSize) {
        apply(to: host, available: available) { PaletteView(model: model, week: week, actions: actions, rowsCap: $0) }
    }
}

extension PaletteView {
    init(model: LauncherModel, week: WeekSummary, actions: LauncherActions, rowsCap: CGFloat? = nil) {
        let capacity = CapacityBilling.shared, face = FacePrefs.shared
        var a = PaletteActions()
        a.open = { id in if let row = model.rows.first(where: { $0.id == id }) { actions.open(row) } }
        a.select = { model.selected = $0 }
        a.setQuery = { model.query = $0 }
        a.filtered = { model.selectMostRoom() }
        a.settings = actions.settings
        a.enable = { actions.openSettings(model) }
        a.dismiss = actions.dismiss
        // the capacity block on top: whether the launcher shows it (Settings ▸ General ▸ Capacity ▸ In the launcher) and whether there is
        // anything to say (no profile: no block and no gap); the block observes its own value
        self.init(live: LiveValue([model, capacity.choices, capacity.present, face]) {
            var v = PaletteValue()
            v.rows = model.filtered.map { PaletteValue.Row($0) }
            v.selected = model.selected; v.profiles = model.rows.count; v.query = model.query
            v.allDisabled = model.allDisabledWords
            v.showsBlock = capacity.choices.value.launcher && capacity.present.value && !model.rows.isEmpty
            v.face = face.face
            return v
        }, actions: a, block: { CapacityLauncherBlock(feed: capacity.launcher, privacy: AddressPrivacy.shared, open: actions.capacityCard) },
        week: { DashboardCard(week: week, open: actions.mainScreen) }, privacy: AddressPrivacy.shared, rowsCap: rowsCap)
    }
}

extension PaletteValue.Row {
    init(_ row: AccountRow) {
        self.init(id: row.id, icon: row.icon)
        name = row.entry.name; light = ProfileLED.lamp(row.entry.ownColor).color
        open = row.activity.desktopOpen; subtitle = row.subtitle; needsSignIn = row.needsLogin
        full = row.full.map { .init(words: $0.countdown() ?? "full", help: "\($0.title) · \($0.both())") }
        guard !row.show.planEnded else { return }
        let limits = row.limits
        if row.status?.noFiveHour != true { five = .init(row.fiveHour, elapsed: Limit.markElapsed("5h", in: limits)) }
        week = .init(row.weekly, elapsed: Limit.markElapsed("wk", in: limits))
    }
}

// MARK: - The window and the Dashboard

extension MainWindowView {
    init(nav: WindowNav, model: LauncherModel, stats: StatsModel, settings: SettingsModel, actions: LauncherActions) {
        let capacity = CapacityBilling.shared, face = FacePrefs.shared
        var a = MainWindowActions()
        a.setPage = { nav.page = $0 }
        a.pageChanged = { nav.changed(to: $0, settings: settings, actions: actions) }
        self.init(
            // (where the capacity card sits, Settings ▸ General ▸ Capacity: a change of the place is followed at once; and only whether it has
            // anything to say: the window is not redrawn each time the card's numbers move)
            live: LiveValue([nav, face, capacity.choices, capacity.present]) {
                MainWindowValue(page: nav.page, face: face.face, capacityPanel: nav.page == .dashboard
                                && CapacityBilling.placement(capacity.choices.value) == .topStrip && capacity.present.value)
            }, actions: a, parts: MainWindowParts(
                strip: { dashboard, fill in
                    TopStrip(model: model, settings: settings, dashboard: dashboard, fill: fill, refresh: actions.refreshAll, openGeneral: { actions.openSettings(model) }, moveProfile: actions.moveProfile)
                },
                capacity: { CapacityTopPanel(feed: capacity.card, privacy: AddressPrivacy.shared, billing: capacity.source) },
                dashboard: { MainScreenView(model: model, stats: stats, actions: actions, jump: nav) },
                settings: { SettingsPage(model: settings) }, note: { SettingNoteOverlay(model: settings) }))
    }
}

extension WindowNav {
    /// The page keys, or code (showMain), changed the page.
    fileprivate func changed(to p: MainPage, settings: SettingsModel, actions: LauncherActions) {
        // the person's own page key (not showMain's): another page than the one a sign-in left is the person going elsewhere
        if setByCode == p { setByCode = nil }
        else if let pending = AuthReturn.pending, pending.place.page != (p == .dashboard ? .dashboard : .settings) { AuthReturn.clear() }
        if p == .dashboard { actions.refresh() }
        else if keepSettingsSelection { keepSettingsSelection = false }
        // the Settings key with a sign-in pending: the page it left, not Settings ▸ General
        else if let place = AuthReturn.decide(.menuSettings(profile: nil, section: nil)).place, place.page == .settings { settings.landOn(place) }
        else { settings.openDefault() }
    }
}

extension MainScreenView {
    /// `jump`: the window's, whose launcher block was clicked (WindowNav.jumpToCapacity).
    init(model: LauncherModel, stats: StatsModel? = nil, actions: LauncherActions, jump nav: WindowNav? = nil) {
        let capacity = CapacityBilling.shared, prefs = DashboardPrefs.shared, others = OtherProducts.shared
        var a = MainScreenActions()
        a.settings = { actions.openSettings(model) }
        // Capacity reads the profiles' files while the Dashboard shows a place for it (any but Off), whether or not it has a card to draw
        // at the moment: with no profile the card is gone, and the first one added must bring it back with no relaunch
        a.capacityShown = { capacity.shown() }; a.capacityHidden = { capacity.hidden() }
        a.othersShown = { others.shown() }; a.othersHidden = { others.hidden() }
        a.jumped = { nav?.jumpToCapacity = false }
        self.init(
            // (Usage history off: no history section; where the capacity card sits, followed at once, and whether it has anything to say)
            live: LiveValue([model, prefs, capacity.choices, capacity.present]) {
                MainScreenValue(place: .init(CapacityBilling.placement(capacity.choices.value)), capacityPresent: capacity.present.value,
                                noProfiles: model.rows.isEmpty && model.allDisabled == nil, noneShown: !model.rows.isEmpty && model.shownRows.isEmpty,
                                allDisabled: model.allDisabledWords, history: prefs.history)
            },
            jump: LiveValue(nav.map { [$0] } ?? []) { nav?.jumpToCapacity ?? false }, actions: a,
            parts: MainScreenParts(
                cards: { ProfileCards(model: model, actions: actions) },
                capacity: { CapacityCard(feed: capacity.card, privacy: AddressPrivacy.shared, billing: capacity.source, form: $0) },
                // other AI tools signed in on this Mac: nothing at all with none
                others: { OtherProductsCard(feed: others.card, show: { others.show($0) }, hide: { others.hide($0) }) },
                stats: stats.map { s in { StatsSection(stats: s) } }))
    }
}

extension MainScreenValue.Place {
    init(_ p: Capacity.Placement) {
        switch p {
        case .off: self = .off
        case .topStrip: self = .topStrip
        case .top: self = .top
        case .firstCard: self = .firstCard
        case .aboveHistory: self = .aboveHistory
        }
    }
}

extension ProfileCards {
    /// The dashboard's cards (audit_ui's grid of them, dragged into another order: ProfileOrderViews.swift), each an AccountCard.
    init(model: LauncherModel, actions: LauncherActions) {
        self.init(live: LiveValue([model]) { model.shownRows.map { AccountCard.slots($0) } },
                  move: { model.move($0, to: $1, among: $2, save: actions.moveProfile) }) { id in
            if let row = model.shownRows.first(where: { $0.id == id }) { AccountCard(row: row, actions: actions) }
        }
    }
}

// MARK: - A profile's card

extension AccountCard {
    init(row: AccountRow, actions: LauncherActions) {
        let prefs = DashboardPrefs.shared, card = CardFacts(row: row)
        var a = AccountCardActions()
        a.open = { actions.open(row) }
        a.terminal = { actions.terminal(row) }
        a.signIn = { actions.logIn(row) }
        a.refresh = { actions.refreshAll() }
        a.settings = { actions.profileSettings(row) }
        a.control = { act in
            switch act {
            case .openWindow: actions.open(row)
            case .quitWindow: actions.quitWindow(row)
            case .showWindow: actions.showClaude(row)
            case .startIcon: actions.startUsage(row)
            case .quitIcon: actions.quitUsage(row)
            }
        }
        a.link = actions.settingsLink
        a.openStatus = { ClaudeStatusSetting.openPage() }
        a.openJump = { if let from = row.status?.limitMarks?.jump?.from { LimitFocus.shared.open(profile: row.entry.id, from: from) } }
        a.weekReset = { actions.weekReset(row) }
        a.popAccounts = { card.switchAccountMenu(actions).pop(from: $0) }
        // (its menu titles and words name accounts by the setting: drawn again when it changes)
        self.init(live: LiveValue([prefs, AddressPrivacy.shared]) { card.value(prefs) }, actions: a,
                  waiting: { WaitingCardList(lines: row.status?.waitingLines ?? [], profile: row.entry.id, now: Date(), notify: row.entry.waiting?.notify) },
                  privacy: AddressPrivacy.shared)
    }

    /// What this card puts in slots: one per limit and the Credits bar, as its CardLimits draws them (a notice that takes the
    /// limits' place keeps their room, without Credits), and whether its limits show as a full limit's rows.
    static func slots(_ row: AccountRow, now: Date = Date()) -> CardSlots {
        let notice = UsageNotice.of(row)
        let bar = (notice == nil || notice?.link != nil) && row.status?.credits?.row(limitFull: false) != nil
        return CardSlots(count: row.limits.count + (bar ? 1 : 0), credits: bar,
                         fullRows: AtLimit.blocker(row.limits, now: now) != nil, card: row.id)
    }

    /// The ticked account's row: its address and plan (ProfileShow.plan).
    static func tickedTitle(label: String, plan: String?) -> String {
        label + (plan.map { "  " + Account.planWords($0) } ?? "")
    }
}

/// A profile's card in words, from its row: the card decides nothing itself (AccountRow), nor what a key says.
struct CardFacts {
    let row: AccountRow

    /// What the card says in place of its numbers, or nil while it has them (CardParts.swift).
    private var notice: UsageNotice? { UsageNotice.of(row) }
    /// A limit full, with the numbers read: the Switch account key under the full box.
    private var showsSwitch: Bool { notice == nil && row.full != nil }
    /// The week full, with the numbers read and a sign-in that reads: Use reset, right before Switch account.
    var showsReset: Bool { notice == nil && WeekReset.asKey(row.show, now: Date()) }
    /// The window key is the amber face key while the window is on another account than Terminal (the split by hand: the
    /// window is the part that's out of line).
    var windowKeyAmber: Bool { notice?.windowAmber == true }
    /// Terminal in the row only while the card is as usual or its notice has no key; otherwise (a notice with its key, or
    /// the Switch account key) it steps into ⋯ so the row stays one line at 340 pt.
    var terminalInRow: Bool {
        !row.entry.usageOnly && !showsSwitch && (notice == nil || notice?.key == UsageNotice.Key.none)
    }
    /// Terminal in ⋯, saying whose sign-in it opens on.
    var terminalWords: String {
        if notice?.signedOut == true { return "Terminal (asks to sign in first)" }
        if let s = row.show.splitWords, !s.switched { return "Terminal (signed in as \(AddressSettings.words(s.code)))" }
        return "Terminal"
    }
    var signInHelp: String {
        guard let a = row.show.loginAddress, a.contains("@") else {
            return "Sign Claude Code in Terminal in, on \(row.entry.name)'s folder"
        }
        return "Sign Claude Code in Terminal in to \(AddressSettings.words(a))"
    }

    /// The Switch account menu, an NSMenu (SwitchAccountMenu.swift: its account rows are the kit's MenuAccountRowViews).
    func switchAccountMenu(_ actions: LauncherActions) -> SwitchAccountMenu {
        let standby = row.entry.listed(by: row.view).cardTrays().map(\.offer.standby)
        let id = row.entry.id, row = row
        return SwitchAccountMenu(label: row.show.view.label, plan: row.show.plan,
                                 standby: standby.map { .init(key: AccountEntry.switchKey(id, $0.id), address: $0.label) },
                                 pick: { actions.switchAccount($0) }, newAccount: { actions.newAccount(row) })
    }

    func value(_ prefs: DashboardPrefs) -> AccountCardValue {
        let notice = notice, show = row.show, linked = notice?.link != nil
        // old numbers that show (ProfileShow.old): the badge's age and the line under the bars; none while a notice takes the numbers' place
        let old = notice == nil || linked ? show.old() : nil
        let tone: DisplayWindow.Tone = notice?.tone == .amber ? .amber : (notice?.tone == .red || row.full != nil) ? .warn : .normal
        var v = AccountCardValue(id: row.id, icon: row.icon,
                                 badge: PlanBadge(plan: show.plan, updated: row.status?.updatedAt, tone: tone, oldSince: old?.at, ended: show.planEnded, endedSince: show.planEndedSince),
                                 controls: ProfileControlsValue(row))
        v.name = row.entry.name; v.light = ProfileLED.lamp(row.entry.ownColor).color
        if let n = show.claudeNotice(), n.hasMark { v.claudeDot = n.tone }
        v.ownWindow = row.entry.desktop == .separate && row.entry.claudeWindow ? DesktopMode.ownMark : nil
        // the split by hand: the line names Terminal's account (the one read), "· Terminal"; its lamp stays the usual one
        let splitCode = linked ? show.splitWords?.code : nil
        v.account = splitCode ?? show.view.label ?? row.status?.expectedEmail
        v.lit = row.lit; v.terminalMark = splitCode != nil; v.line = notice == nil ? row.line : nil
        v.subtitle = row.subtitle; v.needsSignIn = row.needsLogin
        v.notice = notice; v.keepsNumbers = linked || row.sharedNumbers
        v.limits = row.limits; v.credits = row.status?.credits; v.creditsOld = show.creditsOld()
        v.design = prefs.cardStyle; v.timeGone = prefs.timeGone.look
        if notice == nil || linked, let l = show.numbersLine() {
            v.numbers = .init(text: l.text, old: l.old, claude: show.numbersLineSaysClaude() ? show.claudeNotice()?.tone : nil)
        }
        v.claude = show.claudeLine().map { .init(text: $0.text, tone: $0.tone) }
        if notice == nil, row.status?.limitMarks?.jump != nil { v.jump = row.jumpLine(); v.jumpOpens = prefs.history }
        v.signInHelp = signInHelp
        v.hasWindow = row.entry.claudeWindow; v.windowOpen = row.activity.desktopOpen
        v.windowInRow = row.entry.claudeWindow && notice?.signedOut != true      // (signed out or expired: it waits in ⋯ with Terminal)
        v.hasTerminal = !row.entry.usageOnly; v.terminalInRow = terminalInRow; v.terminalWords = terminalWords
        v.reset = showsReset ? LookOption(id: "reset", title: WeekReset.keyWords, help: WeekReset.help) : nil
        v.showsSwitch = showsSwitch; v.hasStandby = !row.entry.listed(by: row.view).cardTrays().isEmpty
        return v
    }
}

extension ProfileControlsValue {
    /// What the profile has (AccountEntry.runs): its Claude window and its Dock icon, each a switch; usage only, one
    /// display. The usage itself is read by the agent whatever these do.
    init(_ row: AccountRow) {
        let r = row.entry.runs
        self.init(window: !r.usageOnly && r.window ? Self.window(row) : nil, dock: !r.usageOnly && r.dockIcon ? Self.dock(row) : nil)
    }

    private static func window(_ row: AccountRow) -> Chip {
        let open = row.activity.desktopOpen
        if let c = row.busy?.isWindow == true ? row.busy : row.windowFollowing {
            return Chip(c.text, on: c.target, .busy(c.target, help: row.windowFollowing != nil ? "Following its Dock icon (profile settings ▸ Claude window)" : "Working on it…"))
        }
        switch row.notice {
        case .openFailed?: return Chip("didn't open", on: false, warn: true, .fix("Retry", help: nil, .openWindow))
        case .claudeAsking?:
            return Chip("Claude is asking", on: true, warn: true,
                        .fix("Show", help: "Claude asks before quitting, for example about unsent work; answer it there", .showWindow))
        case nil:
            return Chip(open ? "open" : "closed", on: open,
                        .toggle(open, help: open ? "Quit this profile's Claude window" : "Open this profile's Claude window", on: .openWindow, off: .quitWindow))
        }
    }

    /// The Dock icon switch starts and quits only the Dock icon app: the usage keeps being read. It never touches pins,
    /// so the Dock is never restarted; Usage in the Dock (in profile settings) takes it in or out. Only a missing app
    /// gets an orange button.
    private static func dock(_ row: AccountRow) -> Chip {
        let s = row.usageIcon
        let running = s == .inDock || s == .notPinned
        let follows = row.entry.runs.withWindow
        if let c = row.busy, !c.isWindow { return Chip(c.text, on: c.target, .busy(c.target, help: "Working on it…")) }
        if row.followStarting && s == .notRunning { return Chip("starting…", on: true, .busy(true, help: "Starting with its Claude window")) }
        if s == .missing { return Chip("missing", on: false, warn: true, .fix("Reinstall", help: nil, .startIcon)) }
        let sub: String = {
            if running, let t = row.followQuitIn { return t < 0.5 ? "quitting…" : "quits in \(Int(t.rounded(.up))) s" }
            if running { return "running" }
            return follows && !row.activity.desktopOpen ? "starts with its window" : "stopped"
        }()
        let help = row.followQuitIn != nil ? "It quits with its Claude window (profile settings ▸ Dock icon ▸ Runs)"
            : running ? "Quit the Dock icon; its usage keeps being read and its Dock pin stays"
            : follows ? "It starts when its Claude window opens; or start it now" : "Start it"
        return Chip(sub, on: running, .toggle(running, help: help, on: .startIcon, off: .quitIcon))
    }
}
