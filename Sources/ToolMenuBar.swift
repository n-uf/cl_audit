// ToolMenuBar: a Codex or Antigravity profile's icon in the menu bar and its menu, as the agent puts them up beside Claude's
// (MenuBarItems.swift): what they draw and say of the profile and its last reading (ToolReading.swift), and what the menu's rows do.
// Its menu has nothing that is Claude's alone: no account, window or switch. tools.json and the readings are read here and nothing is
// written; accounts.json is read for the one order of all profiles. The row at the top of the menu is audit_ui's (ToolMenuRow.swift).

import AppKit
import audit_ui
import Foundation
import ProfileCore

@preconcurrency @MainActor
final class ToolMenuBar: NSObject {
    static let consentWords = "Consent needed in Settings"
    static let noSessionsWords = "No sessions yet"
    static let terminalTitle = "Open Terminal", refreshTitle = "Refresh now", dashboardTitle = "Dashboard", settingsTitle = "Settings…"

    private let store: ToolProfilesStore
    private let claude: () -> [AccountEntry]
    private let refresh: (String) -> Void
    private let terminal: (ToolProfileEntry) -> Void

    /// `refresh`: the agent reads that tool profile now. `terminal`: Codex in Terminal on the profile's folder (a check hands in its own).
    init(store: ToolProfilesStore, claude: @escaping () -> [AccountEntry] = { Store.loadRaw() ?? [] }, refresh: @escaping (String) -> Void,
         terminal: @escaping (ToolProfileEntry) -> Void = { Launcher.openCodex($0) }) {
        self.store = store
        self.claude = claude
        self.refresh = refresh
        self.terminal = terminal
    }

    /// What MenuBarItems takes of them.
    var extras: MenuBarItems.Extras {
        MenuBarItems.Extras(icons: { [weak self] now in self?.icons(now: now) ?? [] },
                            order: { [weak self] in self?.order() ?? [] },
                            fill: { [weak self] id, menu, now in self?.fill(menu, id: id, now: now) ?? false })
    }

    private var profiles: [ToolProfileEntry] { (try? store.load())?.profiles ?? [] }

    /// The enabled profiles with their menu bar switch on, each with its last reading.
    func rows() -> [ToolRow] {
        profiles.filter { $0.enabled && $0.menuBar && $0.capabilities.supportsMenuBarCard }
            .map { ToolRow(entry: $0, status: ToolRow.reading(of: $0, in: store)) }
    }

    /// Every profile's key in the one order (ProfileCatalog): a disabled one, or one with no icon, still says where the others stand.
    func order() -> [String] {
        ProfileCatalog.merge(claudeProfiles: claude().map(\.catalogSummary), toolProfiles: profiles).map(\.stripID)
    }

    func icons(now: Date) -> [MenuBarItems.Extra] {
        rows().map { MenuBarItems.Extra(id: $0.id, look: $0.entry.menuBarLook, item: Self.item($0, now: now), words: Self.words($0, now: now)) }
    }

    // MARK: what the icon draws and says

    static func item(_ row: ToolRow, now: Date = Date()) -> MenuBarGlyph.Item {
        let two = row.primary(now: now), old = row.isOld(now: now)
        return MenuBarGlyph.Item(
            label: row.entry.label, accent: TileColor(rawValue: row.entry.accent).flatMap { ProfileLED.lamp($0).color } ?? Painter.orange,
            five: two.fiveHour?.usedPercent, week: two.weekly?.usedPercent,
            countdown: row.full(now: now).map { f in f.resets.map { TimeWords.countdown($0, now: now) } ?? "full" },
            noFive: two.fiveHour == nil && two.weekly != nil, stale: old,
            oldAge: old ? row.status?.updatedAt.map { OldNumbers.tiny($0, now: now) } : nil)
    }

    static func words(_ row: ToolRow, now: Date = Date()) -> String {
        var words = "\(row.fullName): "
        let two = row.primary(now: now)
        if let why = note(row) {
            words += why
        } else if let full = row.full(now: now) {
            words += "\(full.title) · \(full.both(now))"
        } else if two.fiveHour == nil, two.weekly == nil {
            words += "no 5-hour or weekly limit in the last reading"
        } else {
            words += [two.fiveHour.map { "5-hour \(Painter.pct($0.usedPercent))" }, two.weekly.map { "week \(Painter.pct($0.usedPercent))" }]
                .compactMap { $0 }.joined(separator: " · ")
        }
        if row.isOld(now: now), let at = row.status?.updatedAt { words += ". Numbers \(OldNumbers.age(at, now: now))" }
        return words
    }

    /// Why there are no limits to show, or nil when there are some.
    private static func note(_ row: ToolRow) -> String? {
        if row.asksConsent { return consentWords }
        guard row.visibleLimits.isEmpty else { return nil }
        if row.hasNoSessions { return noSessionsWords }
        if row.status?.updatedAt == nil { return row.entry.provider == .codex ? noSessionsWords : "No reading yet" }
        return "No limits in the last reading"
    }

    // MARK: its menu

    /// The row at the top of the menu, in words.
    static func value(_ row: ToolRow, now: Date = Date()) -> ToolMenuRowValue {
        var v = ToolMenuRowValue()
        v.title = row.fullName; v.light = row.light
        let old = row.isOld(now: now)
        v.groups = row.sections(now: now).map { section in
            ToolMenuRowValue.Group(id: section.id, title: section.title, lines: section.limits.map { limit in
                var l = limit; l.stale = old
                return ToolMenuRowValue.Line(limit: l, resets: l.resets.map { FullLimit.reads(l.p) ? TimeWords.back($0, now: now) : "in \(TimeWords.countdown($0, now: now))" } ?? "")
            })
        }
        v.note = note(row)
        guard row.mayShow else { return v }
        v.full = row.full(now: now).map { f in f.resets.map { "\(f.title) · in \(TimeWords.countdown($0, now: now))" } ?? f.title }
        if let at = row.status?.updatedAt {
            if old { v.oldAge = OldNumbers.age(at, now: now) } else { v.readAt = OldNumbers.updatedAgo(at, now: now) }
        }
        if let left = row.status?.creditsRemaining { v.credits = ToolLimitWords.credits(left, currency: row.status?.creditsCurrency) }
        v.problem = row.failure
        // (a failure with nothing read says why itself)
        if v.problem != nil, row.status?.updatedAt == nil { v.note = nil }
        return v
    }

    /// The menu of the icon `key` (ToolKeys); false: it is no tool's.
    func fill(_ menu: NSMenu, id key: String, now: Date = Date()) -> Bool {
        guard let id = ToolKeys.id(key) else { return false }
        guard let row = rows().first(where: { $0.entry.id == id }) else { return true }
        func add(_ title: String, _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; i.representedObject = id; menu.addItem(i)
        }
        let top = NSMenuItem(); top.view = ToolMenuRow(value: Self.value(row, now: now)).menuView()
        menu.addItem(top)
        menu.addItem(.separator())
        let opens = row.entry.capabilities.supportsTerminalLaunch, reads = row.entry.canProbe
        if opens { add(Self.terminalTitle, #selector(openTerminal(_:))) }
        if reads { add(Self.refreshTitle, #selector(refreshNow(_:))) }
        if opens || reads { menu.addItem(.separator()) }
        add(Self.dashboardTitle, #selector(openDashboard(_:)))
        add(Self.settingsTitle, #selector(openSettings(_:)))
        DockTileMenu.tag(menu)
        return true
    }

    @objc private func openTerminal(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let e = profiles.first(where: { $0.id == id }) else { return }
        terminal(e)
    }
    @objc private func refreshNow(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { refresh(id) }
    }
    @objc private func openDashboard(_ sender: NSMenuItem) { Installer.openDashboard() }
    @objc private func openSettings(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { Installer.openSettings(account: ToolKeys.key(id)) }
    }
}
