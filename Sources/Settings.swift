// Settings: the app's side of the Settings page of the cl_audit window: which page is open under the profiles' tiles and what it is given,
// the tiles, the display in the top strip and the note after a change. The page is audit_ui's (SettingsPage.swift), the model
// SettingsModel.swift's, a saved profile's own page AccountSettings.swift's.

import AddressPrivacy
import AppKit
import audit_ui
import Combine
import ProfileCore

extension SettingsPage {
    init(model: SettingsModel) {
        let uninstall = UninstallUI.shared, diagnostics = DiagnosticsUI.shared
        var actions = SettingsPageActions()
        actions.openGeneral = { model.selection = SettingsModel.dashboardID }
        actions.openNew = { model.selection = SettingsModel.newID }
        actions.addProfile = { model.startNew() }
        actions.scrolled = { if model.scrollTo != nil { model.scrollTo = nil } }
        actions.closeRemoval = { model.pendingRemoval = nil }
        actions.closeToolRemoval = { model.pendingToolRemoval = nil }
        actions.setUninstall = { uninstall.show = $0 }
        actions.setInstallHelp = { model.installHelp = $0 }
        actions.setDiagnostics = { diagnostics.show = $0 }
        self.init(live: LiveValue([model, uninstall, diagnostics]) {
            var v = SettingsPageValue()
            v.firstRun = model.isFirstRun
            v.generalChosen = model.selection == SettingsModel.dashboardID
            v.hasNew = model.draft != nil; v.newChosen = model.selection == SettingsModel.newID && model.draft != nil
            v.problem = model.problem ?? model.unsaved; v.message = model.message
            v.scrollTo = model.scrollTo
            v.removing = model.pendingRemoval?.id; v.uninstalls = uninstall.show; v.installHelp = model.installHelp; v.diagnostics = diagnostics.show
            v.removingTool = model.pendingToolRemoval?.id
            return v
        }, actions: actions, parts: SettingsPageParts(
            firstRun: { FirstRunPage(model: model, width: $0) }, tiles: { ProfileTiles(model: model) }, detail: { Self.detail(model, width: $0) },
            newProfile: { NewProfileView(model: model) }, removal: { model.pendingRemoval.map { RemoveAccountSheet(entry: $0, model: model) } },
            toolRemoval: { model.pendingToolRemoval.map { t in
                RemoveToolSheet(name: t.name, folder: tildeNoIds(t.folder), remove: { model.removeToolProfile(t.id) })
            } },
            uninstall: { UninstallSheet(model: model) }, install: { ClaudeInstallSheet(model: model) }, diagnostics: { DoctorView() }))
    }

    /// The page the selection is about; nil: none (no profile to show).
    private static func detail(_ model: SettingsModel, width w: CGFloat) -> SettingsDetail? {
        func profile(_ id: String?) -> AccountEntry? { model.accounts.first { $0.id == id } }
        switch model.selection {
        case SettingsModel.dashboardID: return .general(DashboardSettings(width: w, model: model))
        case SettingsModel.defaultProfileID: if let r = model.defaultProfile { return .defaultProfile(DefaultProfilePage(model: model, runner: r, width: w)) }
        case SettingsModel.switchID:
            if let t = model.switchTarget { return .switching(SwitchPage(entry: t.entry, standby: t.standby, model: model, runner: model.runner(of: t.entry.id), width: w), id: model.switching) }
        case SettingsModel.restoreID:
            if let t = model.restoreTarget { return .restore(RestorePage(entry: t.entry, key: t.key, model: model, runner: model.restoreRunner(t.key), width: w)) }
        case SettingsModel.exportID:
            if let e = profile(model.exportingProfile) { return .export(ExportPage(entry: e, model: model, runner: model.exportRunner(for: e.id), width: w)) }
        case SettingsModel.importID:
            if let e = profile(model.importingProfile) { return .importing(ImportPage(entry: e, model: model, runner: model.importRunner(for: e.id), width: w)) }
        default: break
        }
        if let t = model.selectedTool { return .toolProfile(ToolProfileSettings(tool: t.id, model: model, width: w), id: t.id) }
        return profile(model.selection).map { e in .profile(AccountSettings(entry: e, edit: { model.edit(e.id, $0) }, model: model, width: w), id: e.id) }
    }
}

extension SettingNoteOverlay {
    init(model: SettingsModel) { self.init(live: LiveValue([model]) { model.note }, hover: { model.hoverNote($0) }, close: { model.hideNote() }) }
}

extension SettingsStatus {
    /// (read again with the model's every tick, every few seconds)
    init(model: SettingsModel) {
        self.init(live: LiveValue([model, AppUpdates.shared]) {
            var v = Self.value(model)
            v.help = model.unsaved ?? model.problem ?? "Settings are saved as you change them; a name or label when you press Return"
            // (at rest, a newer release takes the build's place: About has both, and the key to its page)
            if v.copies, let newer = AppUpdates.shared.available {
                v.dim = "· \(newer.version) is out"
                v.help = "cl_audit \(newer.version) is out: General ▸ About has its page"
            }
            return v
        })
    }

    private static func value(_ model: SettingsModel) -> Value {
        if model.saving || model.autosaving { return Value(text: "Saving…", tone: .amber) }
        if model.dockRestarting != nil { return Value(text: "Restarting the Dock…", tone: .amber) }
        if let done = model.savedNote { return Value(text: "Saved", dim: "· \(done)", tone: .ok) }
        if model.unsaved != nil || model.problem != nil { return Value(text: "Not saved", dim: "· see below", tone: .warn) }
        switch model.selection {
        case SettingsModel.newID: return Value(text: "New profile", dim: "· not added yet")
        case SettingsModel.switchID: return Value(text: "Switch", dim: "· nothing changes yet")
        case SettingsModel.restoreID: return Value(text: "Restore", dim: "· nothing is overwritten")
        case SettingsModel.exportID: return Value(text: "Export", dim: "· nothing is changed")
        case SettingsModel.importID: return Value(text: "Import", dim: "· nothing is overwritten")
        default: break
        }
        if let e = model.accounts.first(where: { $0.id == model.selection }) { return profile(e) }
        if let t = model.selectedTool { return tool(t) }
        // idle: the version and build, as About's Version row has them (the help says settings save as you change)
        let v = DashboardSettings.appVersion
        return Value(text: v.version, dim: "· build \(v.build)", copies: true)
    }

    /// What the selected profile is doing now: its usage (read by the agent) and, with one, its Dock icon.
    private static func profile(_ e: AccountEntry) -> Value {
        if !e.enabled { return Value(text: "Disabled", dim: "· not read, all kept") }
        // the agent first, in the dashboard's words
        if let trouble = agentTrouble() { return trouble }
        switch UsageIconState.of(e) {
        case .off: return Value(text: "Reading usage", dim: "· every \(max(e.pollMinutes, 1)) min", tone: .ok)
        case .missing: return Value(text: "Missing", dim: "· reinstall", tone: .warn, dimTone: .warn)
        case .inDock: return Value(text: "Running", dim: "· in the Dock", tone: .ok)
        case .notPinned: return Value(text: "Running", dim: "· not in the Dock", tone: .ok, dimTone: .amber)
        case .notRunning:
            return DockManager.isPinned(Installer.appURL(e)) ? Value(text: "Stopped", dim: "· in the Dock") : Value(text: "Stopped", dim: "· not in the Dock", dimTone: .amber)
        }
    }

    /// Why nothing is read at the moment, when the agent is stopped or paused.
    private static func agentTrouble() -> Value? {
        switch Agent.health() {
        case .stopped:
            return AgentStarter.shared.failures >= 3 && !AgentStarter.shared.starting ? Value(text: "Not updating", dim: "· agent won't start", tone: .warn)
                : Value(text: "Starting the agent…", tone: .amber)
        case .paused(let until): return Value(text: "Not updating", dim: "· agent paused until \(StripState.time(until))", tone: .amber)
        default: return nil
        }
    }

    /// The same for a Codex or Antigravity profile.
    private static func tool(_ t: ToolProfileEntry) -> Value {
        if !t.enabled { return Value(text: "Disabled", dim: "· not read, all kept") }
        if !t.capabilities.supportsProbing { return Value(text: "Unsupported", dim: "· not read", tone: .amber) }
        if !t.canProbe { return Value(text: "Consent needed", dim: "· agy is not run", tone: .amber) }
        return agentTrouble() ?? Value(text: "Reading usage", dim: "· every \(t.effectivePollMinutes) min", tone: .ok)
    }
}

extension AccountTile {
    init(entry: AccountEntry, selected: Bool, model: SettingsModel) {
        // (its second line names an account: drawn again when Show emails changes; its icon is read again with the model's every tick)
        self.init(live: LiveValue([model, AddressPrivacy.shared]) {
            Value(icon: preview(entry, status: Store.status(for: entry)), name: entry.name, sub: Self.subtitle(entry), light: ProfileLED.lamp(entry.ownColor).color, selected: selected,
                  disabled: !entry.enabled)
        }, choose: { model.selection = entry.id }, remove: { model.askRemove(entry.id) }, display: { SwitchTileDisplay(entry: entry, model: model) })
    }

    /// The tile's second line: "~/.claude", and with more than one account, the one in use: "~/.claude · ultra-1"; a
    /// usage-only profile adds its mode after them ("~/.claude · usage only"), a profile on its own Claude window says so
    /// last, so two profiles are told apart at a glance. It goes by the switches as they are stored, on or off: a disabled profile's
    /// line keeps its width under the badge, so no tile after it moves. `shown`: a test's Show emails (nil: the app's).
    static func subtitle(_ entry: AccountEntry, shown: Bool? = nil) -> String {
        let own = entry.desktop == .separate && entry.claudeWindow ? " · \(DesktopMode.ownMark)" : ""
        let mode = entry.iconHidden && !entry.claudeWindow ? " · usage only" : ""
        guard !entry.standby.isEmpty, let email = entry.seat?.email, !email.isEmpty else { return entry.configDir + mode + own }
        let short = shown.map { AccountNames.shortName(email, shown: $0) } ?? AccountNames.short(email)
        return "\(entry.configDir) · \(short)" + mode + own
    }
}

/// The account's Dock icon from its record (Store.status(for:)), as its tile draws it: only the record's numbers, none for a
/// profile that is signed out, expired, in the split or without a record (missing, unreadable). Samples (23 % and 41 %) only
/// for a profile that doesn't exist yet (the new-profile flow: `sample` on, no record); an existing profile is never filled in
/// with them. The expected address is the record's, never read from the folder.
func preview(_ e: AccountEntry, status: StatusRecord?, style: IconStyle? = nil, sample: Bool = false) -> NSImage {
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
@preconcurrency @MainActor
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
    @preconcurrency @MainActor static func show() {
        (NSApp.delegate as? AppDelegate)?.manager.showMain(page: .settings)
    }
}
