// ToolRows: a Codex or Antigravity profile as the dashboard, the launcher and the top strip draw it, from the profile and its last reading
// (ToolReading.swift). Also the list of all profiles, Claude's and the tools', in their one order. Plain values: nothing here opens a tool's
// files, starts a program or writes anything. The views are audit_ui's (ToolProfileCard.swift, LauncherPalette.swift); Launcher.swift gives
// them these.

import AppKit
import audit_ui
import CLUI
import Foundation
import ProfileCore

extension ToolRow {
    static let noSessions = "No Codex sessions found yet"
    static let allowInSettings = "Allow agy in Settings"

    /// The folder as it is said: Antigravity's is its home.
    var folderWords: String {
        guard !entry.folder.isEmpty else { return "" }
        return tildeNoIds(entry.provider == .antigravity ? ToolMigrationPlanner.antigravityHome(entry.folder) : entry.folder)
    }

    /// The launcher's line under the name.
    var subtitle: String {
        if asksConsent { return Self.allowInSettings }
        return folderWords.isEmpty ? provider : "\(provider) · \(folderWords)"
    }

    /// How close it is to a limit (the higher of the two), or nil.
    var worst: Double? {
        let p = primary()
        return [p.fiveHour?.usedPercent, p.weekly?.usedPercent].compactMap { $0 }.max()
    }

    /// The bars by group, as a card draws them.
    func groups(now: Date = Date()) -> [ToolCardValue.Group] {
        sections(now: now).map { ToolCardValue.Group(id: $0.id, title: $0.title, limits: $0.limits) }
    }

    /// The badge, as a Claude profile's; a tool has no Dock tile picture, so that style shows its letters.
    func badge(style: IdentityBadgeStyle, providers: Int) -> IdentityBadgeSpec {
        entry.identityBadge(style: style == .usageTile ? .monogram : style, providers: providers)
    }

    /// The dashboard card in words.
    func card(design: PanelDesign, timeGone: TimeGoneLook, badge style: IdentityBadgeStyle, providers: Int, now: Date = Date()) -> ToolCardValue {
        let kind: ToolCardValue.Kind
        switch entry.provider {
        case .codex: kind = .codex
        case .antigravity: kind = .antigravity
        case .claude, .unsupported: kind = .unsupported
        }
        var v = ToolCardValue(id: id, kind: kind)
        v.name = name; v.provider = provider; v.folder = folderWords; v.light = light
        v.badge = badge(style: style, providers: providers)
        v.design = design; v.timeGone = timeGone
        v.terminal = entry.capabilities.supportsTerminalLaunch
        guard entry.capabilities.supportsProbing else {
            v.note = "This version of cl_audit can't read \(provider). The profile is kept as it is."
            return v
        }
        v.asksConsent = asksConsent
        guard !asksConsent else { return v }
        v.groups = groups(now: now)
        if let at = status?.updatedAt { v.measured = "Measured \(TimeWords.when(at, now: now))" }
        if let left = status?.creditsRemaining { v.credits = ToolLimitWords.credits(left, currency: status?.creditsCurrency) }
        v.problem = failure
        if v.groups.isEmpty {
            v.note = hasNoSessions ? Self.noSessions : failure != nil ? nil : status?.updatedAt == nil ? "No reading yet" : "No limits in the last reading"
        }
        return v
    }
}

/// A profile in a list of all of them: Claude's or a tool's.
enum ListedProfile: Identifiable {
    case claude(AccountRow)
    case tool(ToolRow)

    /// Both kinds in the order of `order` (ids, a tool's its key); one it doesn't name comes after them, as it is. With no tool,
    /// the Claude rows as they are.
    static func ordered(_ claude: [AccountRow], _ tools: [ToolRow], by order: [String]) -> [ListedProfile] {
        let all = claude.map(ListedProfile.claude) + tools.map(ListedProfile.tool)
        guard !tools.isEmpty else { return all }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return all.enumerated().sorted { (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset) }.map(\.element)
    }

    var id: String {
        switch self {
        case .claude(let r): return r.id
        case .tool(let r): return r.id
        }
    }
    var name: String {
        switch self {
        case .claude(let r): return r.entry.name
        case .tool(let r): return r.name
        }
    }
    /// How close it is to a limit, or nil.
    var worst: Double? {
        switch self {
        case .claude(let r): return r.worst
        case .tool(let r): return r.worst
        }
    }
}
