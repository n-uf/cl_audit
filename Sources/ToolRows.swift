// ToolRows: a Codex or Antigravity profile as the dashboard, the launcher and the top strip draw it: the profile as tools.json has it,
// its last reading, and what follows from the two (the groups shown, the two limits a small place has room for, the words). Also the
// list of all profiles, Claude's and the tools', in their one order. Plain values: nothing here opens a tool's files, starts a program
// or writes anything. The views are audit_ui's (ToolProfileCard.swift, LauncherPalette.swift); Launcher.swift gives them these.

import AppKit
import audit_ui
import CLUI
import Foundation
import ProfileCore

/// The words for a tool's limit groups and windows.
enum ToolLimitWords {
    static let groupTitles = ["group:gemini": "Gemini", "group:claude-gpt": "Claude and GPT"]

    static func group(_ id: String) -> String { groupTitles[id] ?? ToolAlertEvaluator.groupLabel(for: id) }

    /// A window's row: its id in the panels ("5h" and "wk" as Claude's, so a full one is told the same way), its names and its length
    /// (0: not known). "window_43200m" is the length a tool gave, said in its own round unit.
    static func window(_ kind: ToolLimitWindowKind) -> (id: String, title: String, name: String, length: TimeInterval) {
        switch kind {
        case .fiveHour: return ("5h", "5-hour session", "5-hour", 5 * 3600)
        case .weekly: return ("wk", "Week", "Week", 7 * 86400)
        case .other(let raw):
            guard raw.hasPrefix("window_"), raw.hasSuffix("m"), let m = Int(raw.dropFirst(7).dropLast()), m > 0 else { return (raw, raw, raw, 0) }
            let name = m % 1440 == 0 ? "\(m / 1440)-day" : m % 60 == 0 ? "\(m / 60)-hour" : "\(m)-minute"
            return (raw, name, name, TimeInterval(m) * 60)
        }
    }

    static func order(_ kind: ToolLimitWindowKind) -> Int { kind == .fiveHour ? 0 : kind == .weekly ? 1 : 2 }

    /// "12.5 left", "3.2 USD left".
    static func credits(_ remaining: Double, currency: String?) -> String {
        let amount = remaining.formatted(.number.precision(.fractionLength(0...2)))
        guard let currency, !currency.isEmpty, currency.lowercased() != "credits" else { return "\(amount) left" }
        return "\(amount) \(currency) left"
    }
}

/// An enabled Codex or Antigravity profile and what was last read of it.
struct ToolRow: Identifiable, Equatable {
    let entry: ToolProfileEntry
    /// Its last reading; nil: none yet.
    var status: ToolStatusRecord? = nil

    static let noSessions = "No Codex sessions found yet"
    static let allowInSettings = "Allow agy in Settings"

    /// The reading kept for `entry`, when it is of the profile as it is now.
    static func reading(of entry: ToolProfileEntry, in store: ToolProfilesStore) -> ToolStatusRecord? {
        guard let record = try? store.loadStatus(for: entry.id), record.provider == entry.provider else { return nil }
        if let source = record.extraFields[ToolStatusRecord.sourceFieldName], source != .string(entry.sourceID) { return nil }
        return record
    }

    /// Named apart from every Claude profile (ToolKeys).
    var id: String { ToolKeys.key(entry.id) }
    var provider: String { entry.provider.displayName }
    var name: String { entry.name.isEmpty ? provider : entry.name }
    var light: NSColor? { ProfileLED.lamp(TileColor(rawValue: entry.accent)).color }

    /// Its program is one this version reads and has not been allowed yet (Antigravity).
    var asksConsent: Bool { entry.capabilities.supportsProbing && entry.capabilities.requiresOptIn && !entry.probeConsent }
    /// What was read may be shown: a program this version reads, allowed where it has to be.
    var mayShow: Bool { entry.capabilities.supportsProbing && !asksConsent }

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

    var hiddenGroups: Set<String> {
        ToolAlertEvaluator.effectiveHiddenGroups(requestedHiddenGroups: entry.hiddenGroups, presentGroups: (status?.limits ?? []).map(\.group),
                                                 knownGroups: entry.capabilities.knownGroupIDs)
    }

    /// The reading's limits of the groups shown.
    var visibleLimits: [ToolLimitWindow] {
        guard mayShow else { return [] }
        let hidden = hiddenGroups
        return (status?.limits ?? []).filter { !hidden.contains($0.group) }
    }

    /// The two limits a place with room for one 5-hour and one weekly number shows: the worst of each over the groups shown, or the
    /// pinned group's own (ProfileCore's PrimaryLimits).
    func primary(now: Date = Date()) -> PrimaryLimits {
        let limits = visibleLimits.compactMap { w in
            PrimaryLimits.Window(rawValue: w.kind.rawValue).map {
                PrimaryLimits.Limit(group: w.group, window: $0, usedPercent: w.usedPercent, resetsAt: w.resetsAt, isActive: w.active)
            }
        }
        return PrimaryLimits.project(limits, selection: .init(pinnedGroup: entry.compactGroup), hiddenGroups: hiddenGroups, now: now)
    }

    /// The same as the rows a bar draws.
    func compact(now: Date = Date()) -> (five: Limit?, week: Limit?) {
        func row(_ l: PrimaryLimits.Limit?, _ kind: ToolLimitWindowKind) -> Limit? {
            l.map { Self.row(kind, used: $0.usedPercent, resets: $0.resetsAt, now: now) }
        }
        let p = primary(now: now)
        return (row(p.fiveHour, .fiveHour), row(p.weekly, .weekly))
    }

    /// How close it is to a limit (the higher of the two), or nil.
    var worst: Double? {
        let p = primary()
        return [p.fiveHour?.usedPercent, p.weekly?.usedPercent].compactMap { $0 }.max()
    }

    /// One limit's row: after its reset has passed it has no number.
    private static func row(_ kind: ToolLimitWindowKind, used: Double?, resets: Date?, now: Date) -> Limit {
        let w = ToolLimitWords.window(kind), passed = resets.map { $0 <= now } ?? false
        return Limit(id: w.id, title: w.title, name: w.name, p: passed ? nil : used, resets: passed ? nil : resets, window: w.length)
    }

    /// The bars by group, the program's known groups first. A program with one group has no section header.
    func groups(now: Date = Date()) -> [ToolCardValue.Group] {
        let limits = visibleLimits
        var ids = entry.capabilities.knownGroupIDs.filter { id in limits.contains { $0.group == id } }
        for l in limits where !ids.contains(l.group) { ids.append(l.group) }
        let oneUnnamed = ids == ["all"]
        return ids.map { group in
            var seen = Set<String>()
            let rows = limits.filter { $0.group == group }
                .sorted { (ToolLimitWords.order($0.kind), $0.kind.rawValue, -$0.usedPercent) < (ToolLimitWords.order($1.kind), $1.kind.rawValue, -$1.usedPercent) }
                .filter { seen.insert($0.kind.rawValue).inserted }
                .map { Self.row($0.kind, used: $0.usedPercent, resets: $0.resetsAt, now: now) }
            return ToolCardValue.Group(id: group, title: oneUnnamed ? nil : ToolLimitWords.group(group), limits: rows)
        }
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
        // (Codex with no session file yet: the reading says so as a problem, which is nothing to warn about)
        let unread = status?.updatedAt == nil
        let noSessions = kind == .codex && unread
            && (status == nil || status?.state == "empty" || status?.problem?.hasPrefix("\(provider) gave no reading") == true)
        let problem = noSessions ? nil : status?.problem
        if let problem { v.problem = unread ? problem : "Last refresh failed: \(problem)" }
        if v.groups.isEmpty {
            v.note = noSessions ? Self.noSessions : problem != nil ? nil : unread ? "No reading yet" : "No limits in the last reading"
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

extension AccountEntry {
    /// The profile as the one catalog of all profiles takes it (ProfileCatalog).
    var catalogSummary: ClaudeProfileSummary {
        ClaudeProfileSummary(id: id, name: name, label: label, enabled: enabled, accent: accentColor.rawValue, badgeSymbol: badgeSymbol)
    }
}

extension CatalogProfile {
    /// What names it where both kinds are named by one string: a Claude profile's own id, a tool's key (ToolKeys).
    var stripID: String {
        switch self {
        case .claude(let c): return c.id
        case .tool(let t): return ToolKeys.key(t.id)
        }
    }
}
