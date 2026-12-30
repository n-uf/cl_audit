// ToolSettings: the app's side of a Codex or Antigravity profile's page and tile (Settings): what they show of the profile,
// cut down to what its program can do (ProviderCapabilities), and what each choice writes. The views are audit_ui's
// (ToolProfileSettings.swift, SettingsPage.swift). No view here.

import AppKit
import audit_ui
import ProfileCore

extension ToolProfileSettings {
    init(tool id: String, model: SettingsModel, width: CGFloat) {
        let page = SavedTool(id: id, model: model)
        self.init(live: LiveValue([model, DashboardPrefs.shared]) { page.value }, actions: page.actions, width: width,
                  menuBar: { page.menuBarCard })
    }
}

/// What the page is about, read when it is drawn: the profile and how its last reading went.
@preconcurrency @MainActor
struct SavedTool {
    let id: String
    let model: SettingsModel

    private static let pollSteps = [1, 2, 3, 5, 10, 15, 20, 30, 60]

    var value: ToolProfileSettingsValue {
        var v = ToolProfileSettingsValue()
        guard let e = model.tool(id) else { return v }
        let can = e.capabilities
        v.name = e.name; v.label = e.label; v.shownName = e.name.isEmpty ? "this profile" : e.name
        v.accent = e.accent; v.accents = TileColor.accents.map { ColourOption($0) }
        v.badgeSymbol = e.badgeSymbol
        v.badge = e.identityBadge(style: DashboardPrefs.shared.profileBadgeStyle, providers: model.providerCount)
        v.enabled = e.enabled
        v.source = source(e)
        if can.includes(.alerts) { v.alerts = alerts(e) }
        if can.includes(.dockIcon) { v.surfaces = surfaces(e) }
        v.menuBar = can.includes(.menuBar)
        return v
    }

    /// Settings ▸ a tool's Menu bar card: a Claude profile's card, on the tool's own switch and look.
    var menuBarCard: MenuBarCard? {
        guard let e = model.tool(id), e.capabilities.includes(.menuBar) else { return nil }
        let actions = actions
        return MenuBarCard(icon: ToolKeys.key(id), on: e.menuBar, look: e.menuBarLook, label: e.label,
                           accent: TileColor(rawValue: e.accent).flatMap { ProfileLED.lamp($0).color } ?? Painter.orange,
                           info: "An icon for this profile in the menu bar, drawn by the cl_audit agent. Its menu has the limits, \(e.capabilities.supportsTerminalLaunch ? "Open Terminal, " : "")Refresh now and Settings. The icons stand in the order of the profiles in Settings, left to right, and that order wins over a ⌘-drag in the menu bar.",
                           setOn: { actions.setMenuBar($0) }, choose: { actions.setMenuBarLook(MenuBarChoices($0)) })
    }

    private func source(_ e: ToolProfileEntry) -> ToolProfileSettingsValue.Source {
        let kind: ToolProfileSettingsValue.Source.Kind
        switch e.provider {
        case .codex: kind = .codex
        case .antigravity: kind = .antigravity
        case .claude, .unsupported: kind = .unsupported
        }
        var s = ToolProfileSettingsValue.Source(kind: kind)
        s.title = e.capabilities.sourceCardTitle; s.provider = e.provider.displayName
        s.folder = tildeNoIds(e.provider == .antigravity ? ToolMigrationPlanner.antigravityHome(e.folder) : e.folder)
        guard kind != .unsupported else { return s }
        if kind == .antigravity {
            s.consent = e.probeConsent
            s.program = model.toolProgram(e.agyPath).map { tildeNoIds($0) }
            s.programPicked = e.agyPath != nil
            let known = e.capabilities.knownGroupIDs
            let hidden = ToolAlertEvaluator.effectiveHiddenGroups(requestedHiddenGroups: e.hiddenGroups, presentGroups: [], knownGroups: known)
            s.groups = known.map { .init(id: $0, title: ToolLimitWords.group($0), shown: !hidden.contains($0)) }
        }
        s.canRefresh = e.canProbe
        s.reading = model.readingTools.contains(e.id)
        (s.status, s.statusWarns) = status(e)
        s.problem = model.toolProblems[e.id]
        return s
    }

    private func status(_ e: ToolProfileEntry) -> (String, Bool) {
        if !e.enabled { return ("Disabled: not read.", false) }
        if !e.canProbe { return ("Not read until you allow agy.", false) }
        guard let record = model.toolStatus[e.id] else { return ("Not read yet.", false) }
        if let problem = record.problem { return (problem, true) }
        guard let at = record.updatedAt else { return ("No reading yet.", false) }
        return ("Last reading \(TimeWords.when(at))", false)
    }

    private func alerts(_ e: ToolProfileEntry) -> ToolProfileSettingsValue.Alerts {
        var a = ToolProfileSettingsValue.Alerts()
        a.pollMinutes = e.effectivePollMinutes
        a.pollChoices = Self.pollSteps.filter(e.capabilities.pollMinutesBounds.contains)
        a.notify = e.notify; a.notifyPercent = e.effectiveNotifyPercent; a.notifyBack = e.effectiveNotifyBack
        a.resting = !e.enabled || !e.canProbe
        return a
    }

    private func surfaces(_ e: ToolProfileEntry) -> ToolProfileSettingsValue.Surfaces {
        var s = ToolProfileSettingsValue.Surfaces()
        if e.capabilities.supportsMultiGroupLimits {
            s.compact = e.compactProjection.pinnedGroupID ?? ""
            s.compactChoices = [ChoiceOption(id: "", title: "Worst across visible groups")]
                + e.capabilities.knownGroupIDs.map { ChoiceOption(id: $0, title: ToolLimitWords.group($0)) }
        }
        s.dockIcon = !e.iconHidden
        return s
    }

    // MARK: what each choice does

    var actions: ToolProfileSettingsActions {
        let id = id, model = model
        var a = ToolProfileSettingsActions()
        a.rename = { text in
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { return "A profile needs a name." }
            if model.profileNames(except: ToolKeys.key(id)).contains(where: { $0.lowercased() == name.lowercased() }) { return "Another profile has this name." }
            model.editTool(id, saved: "name") { $0.name = name }
            return nil
        }
        a.relabel = { label in model.editTool(id, saved: "label") { $0.label = label }; return nil }
        a.pickAccent = { c in model.editTool(id, saved: "colour") { $0.accent = c } }
        a.pickBadgeSymbol = { s in model.editTool(id, saved: "badge") { $0.badgeSymbol = s } }
        a.setEnabled = { model.setToolEnabled(id, $0) }
        a.remove = { model.askRemoveTool(id) }
        a.chooseFolder = {
            guard let picked = pickFolder() else { return }
            model.setToolFolder(id, expand(picked))
        }
        a.revealFolder = {
            guard let folder = model.tool(id)?.folder, !folder.isEmpty else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
        }
        a.setConsent = { on in model.editTool(id, saved: on ? "agy allowed" : "agy not run") { $0.probeConsent = on } }
        a.chooseProgram = {
            guard let picked = pickProgram() else { return }
            model.setToolProgram(id, picked)
        }
        a.autoProgram = { model.setToolProgram(id, nil) }
        a.setGroup = { model.setToolGroup(id, $0, shown: $1) }
        a.refresh = { model.refreshTool(id) }
        a.setPollMinutes = { minutes in model.editTool(id, saved: "every \(minutes) min") { $0.pollMinutes = minutes } }
        a.setNotify = { on in model.editTool(id, saved: "alerts \(on ? "on" : "off")") { $0.notify = on } }
        a.setNotifyPercent = { percent in model.editTool(id, saved: "alert level") { $0.notifyPercent = percent } }
        a.setNotifyBack = { on in model.editTool(id, saved: "back notice \(on ? "on" : "off")") { $0.notifyBack = on } }
        a.setCompact = { group in model.editTool(id, saved: "compact display") { $0.compactProjection = CompactLimitProjection(groupID: group) } }
        a.setDockIcon = { on in model.editTool(id, saved: "Dock icon \(on ? "on" : "off")") { $0.iconHidden = !on } }
        a.setMenuBar = { on in model.editTool(id, saved: "menu bar \(on ? "on" : "off")") { $0.menuBar = on } }
        a.setMenuBarLook = { choices in model.editTool(id, saved: "menu bar look") { $0.menuBarLook = MenuBarLook(choices) } }
        return a
    }
}

extension ToolTile {
    init(entry: ToolProfileEntry, model: SettingsModel) {
        let id = entry.id
        self.init(live: LiveValue([model, DashboardPrefs.shared]) { Self.value(model.tool(id) ?? entry, model: model) },
                  choose: { model.selection = ToolKeys.key(id) }, remove: { model.askRemoveTool(id) })
    }

    static let consentMark = " · not allowed yet"

    @preconcurrency @MainActor static func value(_ e: ToolProfileEntry, model: SettingsModel) -> Value {
        let folder = e.provider == .antigravity ? ToolMigrationPlanner.antigravityHome(e.folder) : e.folder
        let base = e.folder.isEmpty ? e.provider.displayName : "\(e.provider.displayName) · \(tildeNoIds(folder))"
        let asks = e.capabilities.supportsProbing && e.capabilities.requiresOptIn
        let sub = !e.capabilities.supportsProbing ? "\(base) · can't read" : asks && !e.probeConsent ? base + consentMark : base
        return Value(name: e.name.isEmpty ? "New profile" : e.name, sub: sub, widest: asks ? base + consentMark : sub,
                     light: ProfileLED.lamp(TileColor(rawValue: e.accent)).color, selected: model.selection == ToolKeys.key(e.id),
                     disabled: !e.enabled, badge: e.identityBadge(style: DashboardPrefs.shared.profileBadgeStyle, providers: model.providerCount))
    }
}

/// A Finder panel for choosing a program (hidden folders shown), as its path.
@preconcurrency @MainActor
func pickProgram() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.showsHiddenFiles = true
    panel.resolvesAliases = true
    panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
    panel.prompt = "Use program"
    return panel.runModal() == .OK ? panel.url?.path : nil
}
