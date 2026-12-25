// ProviderCapabilities: declarative provider identity, capability matrix, compact 2-slot limit
// projection, and curated badge-symbol allowlist for cl_audit multi-provider profiles.
//
// Strictly Foundation-only (no SwiftUI, no AppKit, no cl_kit dependencies) so pure domain logic
// and standalone checks can compile and verify it in isolation.

import Foundation

/// Provider identity for a managed profile.
///
/// Unknown future provider strings decode and re-encode losslessly via `.unsupported(String)`
/// so downgrading or sharing `tools.json` across versions never fails decode or drops entries.
enum ProviderKind: Hashable, Codable, Sendable, CustomStringConvertible {
    case claude
    case codex
    case antigravity
    case unsupported(String)

    init(rawValue: String) {
        switch rawValue {
        case "claude": self = .claude
        case "codex": self = .codex
        case "antigravity": self = .antigravity
        default: self = .unsupported(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .antigravity: return "antigravity"
        case .unsupported(let raw): return raw
        }
    }

    var description: String { rawValue }

    /// Whether this build natively understands this provider.
    var isKnown: Bool {
        switch self {
        case .claude, .codex, .antigravity: return true
        case .unsupported: return false
        }
    }

    var isClaude: Bool { self == .claude }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .unsupported(let raw): return raw.isEmpty ? "Unknown" : raw
        }
    }

    var capabilities: ProviderCapabilities {
        ProviderCapabilities.forProvider(self)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.init(rawValue: raw)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Settings cards gated by `ProviderCapabilities`.
enum ProviderSettingsCard: String, CaseIterable, Hashable, Codable, Sendable {
    case profile
    case providerSource
    case alerts
    case dockIcon
    case menuBar
    case claudeCode
    case claudeWindow
    case waitingOnYou
    case sessions
    case fable
    case capacityBilling
    case stats
}

/// Claude-only features and surfaces strictly excluded from non-Claude profiles.
enum ClaudeOnlyFeature: String, CaseIterable, Hashable, Codable, Sendable {
    case claudeCode = "Claude Code"
    case claudeWindow = "Claude window"
    case waitingOnYou = "Waiting on you"
    case sessions = "Sessions"
    case fable = "Fable"
    case capacityBilling = "Capacity/Billing"
    case stats = "Stats"
}

/// How multi-group provider limits (e.g. Antigravity's Gemini + Claude & GPT buckets)
/// project onto compact 2-slot surfaces (Launcher row, Dock tile, Menu bar, LimitHistory).
enum CompactLimitProjection: Equatable, Hashable, Sendable, Codable {
    /// Independently surface the highest-pressure active 5-hour and weekly limits across visible groups.
    case worstAcrossVisibleGroups
    /// Restrict compact 2-slot projection to a single pinned group ID (e.g. `"group:gemini"`).
    case pinnedGroup(String)

    init(groupID: String?) {
        let trimmed = groupID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            self = .worstAcrossVisibleGroups
        } else {
            self = .pinnedGroup(trimmed)
        }
    }

    var pinnedGroupID: String? {
        switch self {
        case .worstAcrossVisibleGroups: return nil
        case .pinnedGroup(let id): return id
        }
    }

    private enum CodingKeys: String, CodingKey {
        case mode
        case groupId
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() {
                self = .worstAcrossVisibleGroups
                return
            }
            if let str = try? single.decode(String.self) {
                if str.isEmpty || str == "worstAcrossVisibleGroups" || str == "worst" {
                    self = .worstAcrossVisibleGroups
                } else {
                    self = .pinnedGroup(str)
                }
                return
            }
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mode = try container.decodeIfPresent(String.self, forKey: .mode) ?? "worstAcrossVisibleGroups"
        if mode == "pinnedGroup", let groupID = try container.decodeIfPresent(String.self, forKey: .groupId),
           !groupID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self = .pinnedGroup(groupID.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            self = .worstAcrossVisibleGroups
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .worstAcrossVisibleGroups:
            try container.encode("worstAcrossVisibleGroups", forKey: .mode)
        case .pinnedGroup(let groupID):
            try container.encode("pinnedGroup", forKey: .mode)
            try container.encode(groupID, forKey: .groupId)
        }
    }
}

/// Curated 16-symbol SF Symbol allowlist for optional per-profile badge overrides.
///
/// Restricting overrides to a vetted 16-symbol set guarantees crisp vector rendering across
/// macOS 13+, High Contrast legibility, and zero arbitrary emoji/image asset leakage.
enum BadgeSymbolAllowlist {
    static let symbols: [String] = [
        "briefcase",
        "house",
        "terminal",
        "sparkles",
        "bolt",
        "flask",
        "globe",
        "building.2",
        "wrench",
        "cpu",
        "star",
        "flame",
        "shield",
        "leaf",
        "cube",
        "paperplane"
    ]

    static let symbolSet: Set<String> = Set(symbols)

    /// Returns true iff `symbol` is non-nil and present in the curated 16-symbol allowlist.
    static func isAllowed(_ symbol: String?) -> Bool {
        guard let symbol, !symbol.isEmpty else { return false }
        return symbolSet.contains(symbol)
    }

    /// Returns `symbol` if it belongs to the curated 16-symbol allowlist, otherwise `nil`.
    static func validated(_ symbol: String?) -> String? {
        guard let symbol, symbolSet.contains(symbol) else { return nil }
        return symbol
    }
}

/// Declarative provider capability matrix gating Settings cards, collector behavior,
/// poll bounds, compact 2-slot projection defaults, and Claude-only exclusions.
struct ProviderCapabilities: Equatable, Sendable {
    let provider: ProviderKind

    /// Title of the provider's source settings card (`"Claude Code"`, `"Codex"`, `"Antigravity"`, …).
    let sourceCardTitle: String

    // MARK: Shared Settings cards
    let supportsProfileCard: Bool
    let supportsProviderSourceCard: Bool
    let supportsAlertsCard: Bool
    let supportsDockIconCard: Bool
    /// True for non-Claude profiles: Dock icon shows usage only (omits Claude window/peek/runs controls).
    let dockIconUsageOnly: Bool
    /// Default enabled state for Dock icon on newly created profiles (`false` for non-Claude).
    let dockIconDefaultEnabled: Bool
    let supportsMenuBarCard: Bool
    /// Default enabled state for Menu bar on newly created profiles (`false` for non-Claude).
    let menuBarDefaultEnabled: Bool

    // MARK: Claude-only exclusions
    let supportsClaudeCode: Bool
    let supportsClaudeWindow: Bool
    let supportsWaitingOnYou: Bool
    let supportsSessions: Bool
    let supportsFable: Bool
    let supportsCapacityBilling: Bool
    let supportsStats: Bool

    // MARK: Provider-specific ergonomics
    /// Explicit-click Codex Terminal launch (env-passed `CODEX_HOME`, never raw shell interpolation).
    let supportsTerminalLaunch: Bool
    /// Whether the provider exposes multiple limit groups that can be selectively hidden.
    let supportsMultiGroupLimits: Bool
    let supportsHiddenGroups: Bool
    let knownGroupIDs: [String]

    // MARK: Probing, opt-in & poll interval bounds
    /// Whether this build knows how to probe/collect limits for this provider.
    let supportsProbing: Bool
    /// Whether explicit user opt-in (`probeConsent == true`) is mandatory before any probe runs.
    let requiresOptIn: Bool
    /// Inclusive poll interval bounds in minutes (Antigravity enforces a `5...60` min CLI floor).
    let pollMinutesBounds: ClosedRange<Int>
    let defaultPollMinutes: Int

    // MARK: Compact 2-slot projection
    let defaultCompactProjection: CompactLimitProjection

    /// Curated 16-symbol SF Symbol allowlist shared across all providers.
    static var curatedBadgeSymbols: [String] { BadgeSymbolAllowlist.symbols }
    static func isValidBadgeSymbol(_ symbol: String?) -> Bool { BadgeSymbolAllowlist.isAllowed(symbol) }
    static func validatedBadgeSymbol(_ symbol: String?) -> String? { BadgeSymbolAllowlist.validated(symbol) }

    /// Clamps a requested poll interval to this provider's valid minute bounds.
    func clampedPollMinutes(_ minutes: Int) -> Int {
        min(pollMinutesBounds.upperBound, max(pollMinutesBounds.lowerBound, minutes))
    }

    /// Whether a Settings card should be displayed for this provider.
    func includes(_ card: ProviderSettingsCard) -> Bool {
        switch card {
        case .profile: return supportsProfileCard
        case .providerSource: return supportsProviderSourceCard
        case .alerts: return supportsAlertsCard
        case .dockIcon: return supportsDockIconCard
        case .menuBar: return supportsMenuBarCard
        case .claudeCode: return supportsClaudeCode
        case .claudeWindow: return supportsClaudeWindow
        case .waitingOnYou: return supportsWaitingOnYou
        case .sessions: return supportsSessions
        case .fable: return supportsFable
        case .capacityBilling: return supportsCapacityBilling
        case .stats: return supportsStats
        }
    }

    /// Ordered Settings cards visible for this provider.
    var visibleSettingsCards: [ProviderSettingsCard] {
        ProviderSettingsCard.allCases.filter(includes)
    }

    /// Whether a Claude-only feature is excluded for this provider.
    func excludes(_ feature: ClaudeOnlyFeature) -> Bool {
        switch feature {
        case .claudeCode: return !supportsClaudeCode
        case .claudeWindow: return !supportsClaudeWindow
        case .waitingOnYou: return !supportsWaitingOnYou
        case .sessions: return !supportsSessions
        case .fable: return !supportsFable
        case .capacityBilling: return !supportsCapacityBilling
        case .stats: return !supportsStats
        }
    }

    /// Set of Claude-only features excluded for this provider.
    var excludedClaudeFeatures: Set<ClaudeOnlyFeature> {
        Set(ClaudeOnlyFeature.allCases.filter(excludes))
    }

    static func forProvider(_ provider: ProviderKind) -> ProviderCapabilities {
        switch provider {
        case .claude:
            return ProviderCapabilities(
                provider: .claude,
                sourceCardTitle: "Claude Code",
                supportsProfileCard: true,
                supportsProviderSourceCard: true,
                supportsAlertsCard: true,
                supportsDockIconCard: true,
                dockIconUsageOnly: false,
                dockIconDefaultEnabled: true,
                supportsMenuBarCard: true,
                menuBarDefaultEnabled: false,
                supportsClaudeCode: true,
                supportsClaudeWindow: true,
                supportsWaitingOnYou: true,
                supportsSessions: true,
                supportsFable: true,
                supportsCapacityBilling: true,
                supportsStats: true,
                supportsTerminalLaunch: false,
                supportsMultiGroupLimits: false,
                supportsHiddenGroups: false,
                knownGroupIDs: [],
                supportsProbing: true,
                requiresOptIn: false,
                pollMinutesBounds: 1...60,
                defaultPollMinutes: 5,
                defaultCompactProjection: .worstAcrossVisibleGroups
            )

        case .codex:
            return ProviderCapabilities(
                provider: .codex,
                sourceCardTitle: "Codex",
                supportsProfileCard: true,
                supportsProviderSourceCard: true,
                supportsAlertsCard: true,
                supportsDockIconCard: true,
                dockIconUsageOnly: true,
                dockIconDefaultEnabled: false,
                supportsMenuBarCard: true,
                menuBarDefaultEnabled: false,
                supportsClaudeCode: false,
                supportsClaudeWindow: false,
                supportsWaitingOnYou: false,
                supportsSessions: false,
                supportsFable: false,
                supportsCapacityBilling: false,
                supportsStats: false,
                supportsTerminalLaunch: true,
                supportsMultiGroupLimits: false,
                supportsHiddenGroups: false,
                knownGroupIDs: [],
                supportsProbing: true,
                requiresOptIn: false,
                pollMinutesBounds: 1...60,
                defaultPollMinutes: 5,
                defaultCompactProjection: .worstAcrossVisibleGroups
            )

        case .antigravity:
            return ProviderCapabilities(
                provider: .antigravity,
                sourceCardTitle: "Antigravity",
                supportsProfileCard: true,
                supportsProviderSourceCard: true,
                supportsAlertsCard: true,
                supportsDockIconCard: true,
                dockIconUsageOnly: true,
                dockIconDefaultEnabled: false,
                supportsMenuBarCard: true,
                menuBarDefaultEnabled: false,
                supportsClaudeCode: false,
                supportsClaudeWindow: false,
                supportsWaitingOnYou: false,
                supportsSessions: false,
                supportsFable: false,
                supportsCapacityBilling: false,
                supportsStats: false,
                supportsTerminalLaunch: false,
                supportsMultiGroupLimits: true,
                supportsHiddenGroups: true,
                knownGroupIDs: ["group:gemini", "group:claude-gpt"],
                supportsProbing: true,
                requiresOptIn: true,
                pollMinutesBounds: 5...60,
                defaultPollMinutes: 15,
                defaultCompactProjection: .worstAcrossVisibleGroups
            )

        case .unsupported(let raw):
            let label = raw.isEmpty ? "Unknown Source" : "\(raw) Source"
            return ProviderCapabilities(
                provider: .unsupported(raw),
                sourceCardTitle: label,
                supportsProfileCard: true,
                supportsProviderSourceCard: false,
                supportsAlertsCard: false,
                supportsDockIconCard: false,
                dockIconUsageOnly: true,
                dockIconDefaultEnabled: false,
                supportsMenuBarCard: false,
                menuBarDefaultEnabled: false,
                supportsClaudeCode: false,
                supportsClaudeWindow: false,
                supportsWaitingOnYou: false,
                supportsSessions: false,
                supportsFable: false,
                supportsCapacityBilling: false,
                supportsStats: false,
                supportsTerminalLaunch: false,
                supportsMultiGroupLimits: false,
                supportsHiddenGroups: false,
                knownGroupIDs: [],
                supportsProbing: false,
                requiresOptIn: true,
                pollMinutesBounds: 5...60,
                defaultPollMinutes: 15,
                defaultCompactProjection: .worstAcrossVisibleGroups
            )
        }
    }
}

// MARK: - Compact 2-Slot Limit Projection

/// Window bucket kind for tool status snapshots and compact 2-slot projection.
enum ToolLimitWindowKind: String, Codable, Equatable, Hashable, Sendable {
    case fiveHour = "five_hour"
    case weekly = "weekly"
}

/// One measured limit window inside a non-Claude tool status snapshot.
struct ToolLimitWindow: Codable, Equatable, Hashable, Sendable {
    var group: String
    var kind: ToolLimitWindowKind
    var usedPercent: Double
    var resetsAt: Date?
    var active: Bool

    init(
        group: String = "all",
        kind: ToolLimitWindowKind,
        usedPercent: Double,
        resetsAt: Date? = nil,
        active: Bool = true
    ) {
        self.group = group
        self.kind = kind
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.active = active
    }
}

/// Deterministic 2-slot compact surface projection result.
struct CompactLimitPair: Equatable, Hashable, Sendable {
    var fiveHour: ToolLimitWindow?
    var weekly: ToolLimitWindow?
}

/// Pure deterministic projection of multi-group tool limits onto compact 2-slot surfaces
/// (Launcher row, Dock tile, Menu bar, LimitHistory).
enum CompactLimitProjector {
    /// Projects `limits` onto `(fiveHour, weekly)` according to `mode` and `hiddenGroups`.
    ///
    /// - `.pinnedGroup(groupID)`: restricts strictly to limits matching `groupID`.
    /// - `.worstAcrossVisibleGroups`: excludes `hiddenGroups` and picks the highest-pressure
    ///   limit per slot (tie-break: active over idle -> highest `usedPercent` -> soonest
    ///   `resetsAt` -> lexicographical `group`).
    static func project(
        _ limits: [ToolLimitWindow],
        mode: CompactLimitProjection = .worstAcrossVisibleGroups,
        hiddenGroups: [String] = []
    ) -> CompactLimitPair {
        let candidates: [ToolLimitWindow]
        switch mode {
        case .pinnedGroup(let groupID):
            candidates = limits.filter { $0.group == groupID }
        case .worstAcrossVisibleGroups:
            let hidden = Set(hiddenGroups)
            candidates = limits.filter { !hidden.contains($0.group) }
        }

        let fiveHour = best(candidates.filter { $0.kind == .fiveHour })
        let weekly = best(candidates.filter { $0.kind == .weekly })
        return CompactLimitPair(fiveHour: fiveHour, weekly: weekly)
    }

    private static func best(_ windows: [ToolLimitWindow]) -> ToolLimitWindow? {
        windows.max(by: isLessUrgent)
    }

    /// Returns true iff `lhs` is strictly less urgent than `rhs`.
    private static func isLessUrgent(_ lhs: ToolLimitWindow, _ rhs: ToolLimitWindow) -> Bool {
        if lhs.active != rhs.active { return !lhs.active && rhs.active }
        if lhs.usedPercent != rhs.usedPercent { return lhs.usedPercent < rhs.usedPercent }
        switch (lhs.resetsAt, rhs.resetsAt) {
        case (nil, .some): return true
        case (.some, nil): return false
        case let (.some(a), .some(b)) where a != b: return a > b // sooner reset is more urgent
        default: break
        }
        return lhs.group > rhs.group // lexicographically earlier group wins deterministically
    }
}
