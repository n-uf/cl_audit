// ToolProfiles: strictly additive sidecar store (`tools.json` + `tool-status/<id>.json`),
// fail-closed `O_NOFOLLOW` + `flock` locking, atomic `0600` persistence, and pure unified
// `ProfileCatalog` membership/ordering merge for non-Claude profiles in cl_audit.
//
// Invariants:
// - Strictly separate from Claude-only `accounts.json` and `status/` (never reads or mutates them).
// - All files are written atomically with `O_NOFOLLOW` + temp + `F_FULLFSYNC` + rename + `fchmod(0600)`.
// - Locks fail closed on symlink, open failure, or timeout — never proceed unlocked.
// - Unknown provider kinds and unknown JSON fields round-trip losslessly.
// - No SwiftUI imports or view types (Foundation + Darwin only).

import Darwin
import Foundation

// MARK: - Anchor Position

/// Placement anchor for a non-Claude profile within the unified profile catalog.
enum ToolProfilePosition: Codable, Equatable, Hashable, Sendable {
    case start
    case after(String)
    case end

    private enum CodingKeys: String, CodingKey {
        case anchor
        case profileId
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let raw = try? single.decode(String.self) {
            switch raw {
            case "start": self = .start
            case "end": self = .end
            default: self = .end
            }
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let anchor = try c.decodeIfPresent(String.self, forKey: .anchor) ?? "end"
        switch anchor {
        case "start":
            self = .start
        case "after":
            if let pid = try c.decodeIfPresent(String.self, forKey: .profileId), !pid.isEmpty {
                self = .after(pid)
            } else {
                self = .end
            }
        default:
            self = .end
        }
    }

    /// Interprets raw JSON into a known `ToolProfilePosition` plus optional raw JSON to preserve
    /// losslessly across re-encodes when the representation is unrecognized or carries extra fields.
    static func parseLossless(_ raw: ToolJSONValue) -> (position: ToolProfilePosition, rawUnknown: ToolJSONValue?) {
        switch raw {
        case .string("start"):
            return (.start, nil)
        case .string("end"):
            return (.end, nil)
        case .object(let dict):
            guard case .string(let anchor)? = dict["anchor"] else {
                return (.end, raw)
            }
            switch anchor {
            case "start":
                return (.start, dict.count == 1 ? nil : raw)
            case "end":
                return (.end, dict.count == 1 ? nil : raw)
            case "after":
                if case .string(let pid)? = dict["profileId"], !pid.isEmpty {
                    return (.after(pid), dict.count == 2 ? nil : raw)
                }
                return (.end, raw)
            default:
                return (.end, raw)
            }
        default:
            return (.end, raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .start:
            try c.encode("start", forKey: .anchor)
        case .after(let profileId):
            try c.encode("after", forKey: .anchor)
            try c.encode(profileId, forKey: .profileId)
        case .end:
            try c.encode("end", forKey: .anchor)
        }
    }
}

// MARK: - Tool Profile Entry & Document (`tools.json`)

/// One non-Claude tool profile stored in sidecar `tools.json`.
struct ToolProfileEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var provider: ProviderKind
    var name: String
    var label: String
    /// Profile identity colour (JSON key `"accent"`, matching `AccountEntry`; `"color"` is reserved for Dock face colour).
    var accent: String

    private var _badgeSymbol: String?
    private var _rawUnknownBadgeSymbol: String?
    /// Optional curated SF Symbol override; validated against `BadgeSymbolAllowlist` and omitted from JSON when `nil`.
    /// Unrecognized badge symbols decoded from newer versions expose `nil` to callers while round-tripping
    /// losslessly in JSON until overwritten via this setter.
    var badgeSymbol: String? {
        get { _badgeSymbol }
        set {
            _badgeSymbol = BadgeSymbolAllowlist.validated(newValue)
            _rawUnknownBadgeSymbol = nil
        }
    }

    var enabled: Bool
    var autoDiscovered: Bool
    var notify: Bool

    private var _pollMinutes: Int
    /// Poll interval in minutes; automatically clamped to provider bounds for known providers.
    var pollMinutes: Int {
        get { _pollMinutes }
        set {
            _pollMinutes = provider.isKnown ? provider.capabilities.clampedPollMinutes(newValue) : newValue
        }
    }

    private var _position: ToolProfilePosition
    private var _rawUnknownPosition: ToolJSONValue?
    /// Catalog placement anchor. Unrecognized position JSON decoded from newer versions exposes `.end`
    /// to callers while round-tripping losslessly in JSON until overwritten via this setter.
    var position: ToolProfilePosition {
        get { _position }
        set {
            _position = newValue
            _rawUnknownPosition = nil
        }
    }

    var folder: String
    var agyPath: String?
    var hiddenGroups: [String]
    var compactProjection: CompactLimitProjection
    var probeConsent: Bool
    var cachedSeatKey: String?
    var iconHidden: Bool
    var menuBar: Bool
    /// The menu bar icon's look as the file has it (JSON key `"menuBarLook"`); nil: the default look, and nothing is written. Kept as
    /// JSON: this file knows no look (ToolReading.swift reads and writes it as one), so what a newer version wrote is written back.
    var menuBarLookJSON: ToolJSONValue?

    /// The alert level as the file has it (`nil`: none written). Kept as read, so a value outside the bounds round-trips.
    private var _notifyPercent: Int?
    /// The use, in percent, an alert is sent at; clamped to `notifyPercentBounds`. `nil`: the default, omitted from JSON.
    var notifyPercent: Int? {
        get { _notifyPercent.map(Self.clampedNotifyPercent) }
        set { _notifyPercent = newValue.map(Self.clampedNotifyPercent) }
    }
    /// Whether a limit that has room again is told about. `nil`: the default, omitted from JSON.
    var notifyBack: Bool?

    static let notifyPercentBounds: ClosedRange<Int> = 10...100
    static let defaultNotifyPercent = 90
    static func clampedNotifyPercent(_ percent: Int) -> Int {
        min(notifyPercentBounds.upperBound, max(notifyPercentBounds.lowerBound, percent))
    }
    var effectiveNotifyPercent: Int { notifyPercent ?? Self.defaultNotifyPercent }
    var effectiveNotifyBack: Bool { notifyBack ?? true }

    /// Unknown fields preserved verbatim across decode -> encode round-trips.
    var extraFields: [String: ToolJSONValue]

    var capabilities: ProviderCapabilities { provider.capabilities }

    /// Effective poll interval clamped by provider bounds (including for `.unsupported` providers).
    var effectivePollMinutes: Int { capabilities.clampedPollMinutes(_pollMinutes) }

    /// Convenience view of `compactProjection`'s pinned group ID (`nil` when `.worstAcrossVisibleGroups`).
    var compactGroup: String? {
        get { compactProjection.pinnedGroupID }
        set { compactProjection = CompactLimitProjection(groupID: newValue) }
    }

    /// What a reading of this profile is read from: the program, its folder and the picked command. A reading or an alert
    /// state of another source is not this profile's.
    var sourceID: String { [provider.rawValue, folder, agyPath ?? ""].joined(separator: "\u{0}") }

    /// Strict probing gate:
    /// requires a probe-capable provider, `enabled == true`, and explicit `probeConsent` when `requiresOptIn` is true.
    var canProbe: Bool {
        capabilities.supportsProbing && enabled && (!capabilities.requiresOptIn || probeConsent)
    }

    init(
        id: String = "tool-\(UUID().uuidString.lowercased())",
        provider: ProviderKind,
        name: String,
        label: String,
        accent: String = "blue",
        badgeSymbol: String? = nil,
        enabled: Bool = true,
        autoDiscovered: Bool = false,
        notify: Bool? = nil,
        pollMinutes: Int? = nil,
        position: ToolProfilePosition = .end,
        folder: String = "",
        agyPath: String? = nil,
        hiddenGroups: [String] = [],
        compactProjection: CompactLimitProjection = .worstAcrossVisibleGroups,
        probeConsent: Bool = false,
        cachedSeatKey: String? = nil,
        iconHidden: Bool? = nil,
        menuBar: Bool? = nil,
        notifyPercent: Int? = nil,
        notifyBack: Bool? = nil,
        extraFields: [String: ToolJSONValue] = [:]
    ) {
        let caps = provider.capabilities
        self.id = id
        self.provider = provider
        self.name = name
        self.label = label
        self.accent = accent
        self._badgeSymbol = BadgeSymbolAllowlist.validated(badgeSymbol)
        self._rawUnknownBadgeSymbol = nil
        self.enabled = enabled
        self.autoDiscovered = autoDiscovered
        // Auto-discovered profiles default to silent alerts (`false`); explicit adds default to `true`.
        self.notify = notify ?? !autoDiscovered
        let rawPoll = pollMinutes ?? caps.defaultPollMinutes
        self._pollMinutes = provider.isKnown ? caps.clampedPollMinutes(rawPoll) : rawPoll
        self._position = position
        self._rawUnknownPosition = nil
        self.folder = folder
        self.agyPath = agyPath
        self.hiddenGroups = hiddenGroups
        self.compactProjection = compactProjection
        self.probeConsent = probeConsent
        self.cachedSeatKey = cachedSeatKey
        self.iconHidden = iconHidden ?? !caps.dockIconDefaultEnabled
        self.menuBar = menuBar ?? caps.menuBarDefaultEnabled
        self._notifyPercent = notifyPercent.map(Self.clampedNotifyPercent)
        self.notifyBack = notifyBack
        self.extraFields = extraFields
    }

    private enum KnownKey: String, CodingKey, CaseIterable {
        case id
        case provider
        case name
        case label
        case accent
        case badgeSymbol
        case enabled
        case autoDiscovered
        case notify
        case pollMinutes
        case position
        case folder
        case agyPath
        case hiddenGroups
        case compactGroup
        case probeConsent
        case cachedSeatKey
        case iconHidden
        case menuBar
        case menuBarLook
        case notifyPercent
        case notifyBack

        static let allNames: Set<String> = Set(allCases.map(\.rawValue))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KnownKey.self)
        let id = try c.decode(String.self, forKey: .id)
        let provider = try c.decode(ProviderKind.self, forKey: .provider)
        let caps = provider.capabilities

        let name = try c.decode(String.self, forKey: .name)
        let label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        let accent = try c.decodeIfPresent(String.self, forKey: .accent) ?? "blue"
        let rawBadge = try c.decodeIfPresent(String.self, forKey: .badgeSymbol)
        let enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let autoDiscovered = try c.decodeIfPresent(Bool.self, forKey: .autoDiscovered) ?? false
        let notify = try c.decodeIfPresent(Bool.self, forKey: .notify) ?? !autoDiscovered
        let rawPoll = try c.decodeIfPresent(Int.self, forKey: .pollMinutes) ?? caps.defaultPollMinutes
        let rawPosition = try c.decodeIfPresent(ToolJSONValue.self, forKey: .position)
        let parsedPosition: (position: ToolProfilePosition, rawUnknown: ToolJSONValue?)
        if let rawPosition {
            parsedPosition = ToolProfilePosition.parseLossless(rawPosition)
        } else {
            parsedPosition = (.end, nil)
        }
        let folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        let agyPath = try c.decodeIfPresent(String.self, forKey: .agyPath)
        let hiddenGroups = try c.decodeIfPresent([String].self, forKey: .hiddenGroups) ?? []
        let compactGroup = try c.decodeIfPresent(String.self, forKey: .compactGroup)
        let probeConsent = try c.decodeIfPresent(Bool.self, forKey: .probeConsent) ?? false
        let cachedSeatKey = try c.decodeIfPresent(String.self, forKey: .cachedSeatKey)
        let iconHidden = try c.decodeIfPresent(Bool.self, forKey: .iconHidden) ?? !caps.dockIconDefaultEnabled
        let menuBar = try c.decodeIfPresent(Bool.self, forKey: .menuBar) ?? caps.menuBarDefaultEnabled
        let notifyPercent = try c.decodeIfPresent(Int.self, forKey: .notifyPercent)
        let notifyBack = try c.decodeIfPresent(Bool.self, forKey: .notifyBack)

        let dynamic = try decoder.container(keyedBy: ToolDynamicCodingKey.self)
        var extras: [String: ToolJSONValue] = [:]
        for key in dynamic.allKeys where !KnownKey.allNames.contains(key.stringValue) {
            extras[key.stringValue] = try dynamic.decode(ToolJSONValue.self, forKey: key)
        }

        self.id = id
        self.provider = provider
        self.name = name
        self.label = label
        self.accent = accent
        if let rawBadge {
            if let validBadge = BadgeSymbolAllowlist.validated(rawBadge) {
                self._badgeSymbol = validBadge
                self._rawUnknownBadgeSymbol = nil
            } else {
                self._badgeSymbol = nil
                self._rawUnknownBadgeSymbol = rawBadge
            }
        } else {
            self._badgeSymbol = nil
            self._rawUnknownBadgeSymbol = nil
        }
        self.enabled = enabled
        self.autoDiscovered = autoDiscovered
        self.notify = notify
        self._pollMinutes = provider.isKnown ? caps.clampedPollMinutes(rawPoll) : rawPoll
        self._position = parsedPosition.position
        self._rawUnknownPosition = parsedPosition.rawUnknown
        self.folder = folder
        self.agyPath = agyPath
        self.hiddenGroups = hiddenGroups
        self.compactProjection = CompactLimitProjection(groupID: compactGroup)
        self.probeConsent = probeConsent
        self.cachedSeatKey = cachedSeatKey
        self.iconHidden = iconHidden
        self.menuBar = menuBar
        self.menuBarLookJSON = try c.decodeIfPresent(ToolJSONValue.self, forKey: .menuBarLook)
        self._notifyPercent = notifyPercent
        self.notifyBack = notifyBack
        self.extraFields = extras
    }

    func encode(to encoder: Encoder) throws {
        var dynamic = encoder.container(keyedBy: ToolDynamicCodingKey.self)
        for key in extraFields.keys.sorted() where !KnownKey.allNames.contains(key) {
            if let value = extraFields[key] {
                try dynamic.encode(value, forKey: ToolDynamicCodingKey(key))
            }
        }

        var c = encoder.container(keyedBy: KnownKey.self)
        try c.encode(id, forKey: .id)
        try c.encode(provider, forKey: .provider)
        try c.encode(name, forKey: .name)
        try c.encode(label, forKey: .label)
        try c.encode(accent, forKey: .accent)
        // Explicitly omit `badgeSymbol` when nil, unless preserving a decoded unrecognized symbol losslessly.
        if let badge = _badgeSymbol {
            try c.encode(badge, forKey: .badgeSymbol)
        } else if let rawUnknown = _rawUnknownBadgeSymbol {
            try c.encode(rawUnknown, forKey: .badgeSymbol)
        }
        try c.encode(enabled, forKey: .enabled)
        try c.encode(autoDiscovered, forKey: .autoDiscovered)
        try c.encode(notify, forKey: .notify)
        try c.encode(_pollMinutes, forKey: .pollMinutes)
        if let rawUnknownPosition = _rawUnknownPosition {
            try c.encode(rawUnknownPosition, forKey: .position)
        } else {
            try c.encode(_position, forKey: .position)
        }
        try c.encode(folder, forKey: .folder)
        if let agyPath {
            try c.encode(agyPath, forKey: .agyPath)
        }
        try c.encode(hiddenGroups, forKey: .hiddenGroups)
        if let pinned = compactProjection.pinnedGroupID {
            try c.encode(pinned, forKey: .compactGroup)
        }
        try c.encode(probeConsent, forKey: .probeConsent)
        if let cachedSeatKey {
            try c.encode(cachedSeatKey, forKey: .cachedSeatKey)
        }
        try c.encode(iconHidden, forKey: .iconHidden)
        try c.encode(menuBar, forKey: .menuBar)
        if let menuBarLookJSON { try c.encode(menuBarLookJSON, forKey: .menuBarLook) }
        if let _notifyPercent { try c.encode(_notifyPercent, forKey: .notifyPercent) }
        if let notifyBack { try c.encode(notifyBack, forKey: .notifyBack) }
    }
}

/// Top-level `tools.json` sidecar document (`schemaVersion: 1`).
struct ToolProfilesDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var profiles: [ToolProfileEntry]
    var dismissedDefaults: [String]
    /// Unknown top-level fields preserved verbatim on round-trip.
    var extraFields: [String: ToolJSONValue]

    init(
        schemaVersion: Int = ToolProfilesDocument.currentSchemaVersion,
        profiles: [ToolProfileEntry] = [],
        dismissedDefaults: [String] = [],
        extraFields: [String: ToolJSONValue] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
        self.dismissedDefaults = dismissedDefaults
        self.extraFields = extraFields
    }

    private enum KnownKey: String, CodingKey, CaseIterable {
        case schemaVersion
        case profiles
        case dismissedDefaults

        static let allNames: Set<String> = Set(allCases.map(\.rawValue))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KnownKey.self)
        let schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        let profiles = try c.decodeIfPresent([ToolProfileEntry].self, forKey: .profiles) ?? []
        let dismissedDefaults = try c.decodeIfPresent([String].self, forKey: .dismissedDefaults) ?? []

        let dynamic = try decoder.container(keyedBy: ToolDynamicCodingKey.self)
        var extras: [String: ToolJSONValue] = [:]
        for key in dynamic.allKeys where !KnownKey.allNames.contains(key.stringValue) {
            extras[key.stringValue] = try dynamic.decode(ToolJSONValue.self, forKey: key)
        }

        self.schemaVersion = schemaVersion
        self.profiles = profiles
        self.dismissedDefaults = dismissedDefaults
        self.extraFields = extras
    }

    func encode(to encoder: Encoder) throws {
        var dynamic = encoder.container(keyedBy: ToolDynamicCodingKey.self)
        for key in extraFields.keys.sorted() where !KnownKey.allNames.contains(key) {
            if let value = extraFields[key] {
                try dynamic.encode(value, forKey: ToolDynamicCodingKey(key))
            }
        }

        var c = encoder.container(keyedBy: KnownKey.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(profiles, forKey: .profiles)
        try c.encode(dismissedDefaults, forKey: .dismissedDefaults)
    }
}

// MARK: - Tool Status Snapshot (`tool-status/<id>.json`)

/// Pre-evaluated status record for one non-Claude tool profile, stored in `tool-status/<id>.json`.
struct ToolStatusRecord: Codable, Equatable, Sendable {
    /// The extra field that keeps the `sourceID` of the profile as it was read.
    static let sourceFieldName = "readFrom"

    var profileID: String
    var provider: ProviderKind
    var state: String
    var updatedAt: Date?
    var limits: [ToolLimitWindow]
    var creditsRemaining: Double?
    var creditsCurrency: String?
    var problem: String?
    var cachedSeatKey: String?
    var extraFields: [String: ToolJSONValue]

    init(
        profileID: String,
        provider: ProviderKind,
        state: String,
        updatedAt: Date? = nil,
        limits: [ToolLimitWindow] = [],
        creditsRemaining: Double? = nil,
        creditsCurrency: String? = nil,
        problem: String? = nil,
        cachedSeatKey: String? = nil,
        extraFields: [String: ToolJSONValue] = [:]
    ) {
        self.profileID = profileID
        self.provider = provider
        self.state = state
        self.updatedAt = updatedAt
        self.limits = limits
        self.creditsRemaining = creditsRemaining
        self.creditsCurrency = creditsCurrency
        self.problem = problem
        self.cachedSeatKey = cachedSeatKey
        self.extraFields = extraFields
    }

    private enum KnownKey: String, CodingKey, CaseIterable {
        case profileID = "profileId"
        case provider
        case state
        case updatedAt
        case limits
        case creditsRemaining
        case creditsCurrency
        case problem
        case cachedSeatKey

        static let allNames: Set<String> = Set(allCases.map(\.rawValue))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KnownKey.self)
        let profileID = try c.decode(String.self, forKey: .profileID)
        let provider = try c.decode(ProviderKind.self, forKey: .provider)
        let state = try c.decode(String.self, forKey: .state)
        let updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        let limits = try c.decodeIfPresent([ToolLimitWindow].self, forKey: .limits) ?? []
        let creditsRemaining = try c.decodeIfPresent(Double.self, forKey: .creditsRemaining)
        let creditsCurrency = try c.decodeIfPresent(String.self, forKey: .creditsCurrency)
        let problem = try c.decodeIfPresent(String.self, forKey: .problem)
        let cachedSeatKey = try c.decodeIfPresent(String.self, forKey: .cachedSeatKey)

        let dynamic = try decoder.container(keyedBy: ToolDynamicCodingKey.self)
        var extras: [String: ToolJSONValue] = [:]
        for key in dynamic.allKeys where !KnownKey.allNames.contains(key.stringValue) {
            extras[key.stringValue] = try dynamic.decode(ToolJSONValue.self, forKey: key)
        }

        self.profileID = profileID
        self.provider = provider
        self.state = state
        self.updatedAt = updatedAt
        self.limits = limits
        self.creditsRemaining = creditsRemaining
        self.creditsCurrency = creditsCurrency
        self.problem = problem
        self.cachedSeatKey = cachedSeatKey
        self.extraFields = extras
    }

    func encode(to encoder: Encoder) throws {
        var dynamic = encoder.container(keyedBy: ToolDynamicCodingKey.self)
        for key in extraFields.keys.sorted() where !KnownKey.allNames.contains(key) {
            if let value = extraFields[key] {
                try dynamic.encode(value, forKey: ToolDynamicCodingKey(key))
            }
        }

        var c = encoder.container(keyedBy: KnownKey.self)
        try c.encode(profileID, forKey: .profileID)
        try c.encode(provider, forKey: .provider)
        try c.encode(state, forKey: .state)
        if let updatedAt { try c.encode(updatedAt, forKey: .updatedAt) }
        try c.encode(limits, forKey: .limits)
        if let creditsRemaining { try c.encode(creditsRemaining, forKey: .creditsRemaining) }
        if let creditsCurrency { try c.encode(creditsCurrency, forKey: .creditsCurrency) }
        if let problem { try c.encode(problem, forKey: .problem) }
        if let cachedSeatKey { try c.encode(cachedSeatKey, forKey: .cachedSeatKey) }
    }
}

// MARK: - Store Errors, Fail-Closed Lock & Atomic 0600 I/O

enum ToolStoreError: Error, Equatable, CustomStringConvertible {
    case symlinkRefused(String)
    case notRegularFile(String)
    case lockOpenFailed(Int32)
    case lockTimeout(TimeInterval)
    case ioFailed(String, Int32)
    case invalidIdentifier(String)
    case profileNotFound(String)
    case futureSchemaVersion(found: Int, supported: Int)
    case fileTooLarge(Int)
    case decodeFailed(String)
    case encodeFailed(String)

    var description: String {
        switch self {
        case .symlinkRefused(let path): return "symlink refused: \(path)"
        case .notRegularFile(let path): return "not a regular file: \(path)"
        case .lockOpenFailed(let code): return "lock open failed: \(String(cString: strerror(code)))"
        case .lockTimeout(let secs): return "lock timed out after \(secs)s"
        case .ioFailed(let op, let code): return "\(op) failed: \(String(cString: strerror(code)))"
        case .invalidIdentifier(let id): return "invalid profile identifier: \(id)"
        case .profileNotFound(let id): return "profile not found in tools.json: \(id)"
        case .futureSchemaVersion(let found, let supported):
            return "tools.json schemaVersion \(found) is newer than supported version \(supported)"
        case .fileTooLarge(let size): return "file exceeds read limit (\(size) bytes)"
        case .decodeFailed(let reason): return "decode failed: \(reason)"
        case .encodeFailed(let reason): return "encode failed: \(reason)"
        }
    }
}

/// Fail-closed advisory lock using `O_NOFOLLOW` + `flock`.
///
/// Refuses symlinks, non-regular files, open failures, and lock timeouts — never proceeds unlocked.
struct ToolFileLock: Sendable {
    let lockURL: URL
    let timeout: TimeInterval

    init(lockURL: URL, timeout: TimeInterval = 5.0) {
        self.lockURL = lockURL
        self.timeout = max(0, timeout)
    }

    final class Held {
        private var fd: Int32

        fileprivate init(fd: Int32) {
            self.fd = fd
        }

        func release() {
            guard fd >= 0 else { return }
            _ = flock(fd, LOCK_UN)
            _ = Darwin.close(fd)
            fd = -1
        }

        deinit {
            release()
        }
    }

    func acquire() throws -> Held {
        let dirURL = lockURL.deletingLastPathComponent()
        try ToolAtomicIO.ensureDirectoryNoSymlink(dirURL)

        let dirFD = try ToolAtomicIO.openDirectoryNoFollow(dirURL)
        defer { _ = Darwin.close(dirFD) }

        let fileName = lockURL.lastPathComponent
        var fd: Int32 = -1
        var openAttempts = 0
        while true {
            fd = openat(dirFD, fileName, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            if fd >= 0 { break }
            let code = errno
            if code == ELOOP { throw ToolStoreError.symlinkRefused(lockURL.path) }
            if code == EINTR { continue }
            // APFS can transiently return ENOENT/EEXIST when multiple threads race on O_CREAT | O_NOFOLLOW.
            if (code == ENOENT || code == EEXIST) && openAttempts < 8 {
                openAttempts += 1
                usleep(5_000)
                continue
            }
            throw ToolStoreError.lockOpenFailed(code)
        }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            let code = errno
            _ = Darwin.close(fd)
            throw ToolStoreError.lockOpenFailed(code)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            _ = Darwin.close(fd)
            throw ToolStoreError.notRegularFile(lockURL.path)
        }
        if fchmod(fd, 0o600) != 0 {
            let code = errno
            _ = Darwin.close(fd)
            throw ToolStoreError.ioFailed("fchmod(\(lockURL.path))", code)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                return Held(fd: fd)
            }
            let code = errno
            if code == EINTR { continue }
            if code != EWOULDBLOCK && code != EAGAIN {
                _ = Darwin.close(fd)
                throw ToolStoreError.lockOpenFailed(code)
            }
            if Date() >= deadline {
                _ = Darwin.close(fd)
                throw ToolStoreError.lockTimeout(timeout)
            }
            usleep(10_000)
        }
    }

    func withLock<T>(_ body: () throws -> T) throws -> T {
        let held = try acquire()
        defer { held.release() }
        return try body()
    }
}

/// Low-level atomic `0600` file I/O using `O_NOFOLLOW`, private temp file, `F_FULLFSYNC`,
/// `renameat`, and `fchmod(0600)`.
enum ToolAtomicIO {
    static let defaultMaxReadBytes = 4 * 1024 * 1024

    static func ensureDirectoryNoSymlink(_ dirURL: URL, mode: mode_t? = nil) throws {
        var st = stat()
        if lstat(dirURL.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw ToolStoreError.symlinkRefused(dirURL.path)
            }
            if (st.st_mode & S_IFMT) != S_IFDIR {
                throw ToolStoreError.ioFailed("stat(\(dirURL.path))", ENOTDIR)
            }
        } else {
            do {
                try FileManager.default.createDirectory(
                    at: dirURL,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: Int(mode ?? 0o700)]
                )
            } catch {
                throw ToolStoreError.ioFailed("mkdir(\(dirURL.path))", errno != 0 ? errno : EIO)
            }
        }
        if let mode {
            let dirFD = try openDirectoryNoFollow(dirURL)
            defer { _ = Darwin.close(dirFD) }
            if fchmod(dirFD, mode) != 0 {
                throw ToolStoreError.ioFailed("fchmod(\(dirURL.path))", errno)
            }
        }
    }

    static func openDirectoryNoFollow(_ dirURL: URL) throws -> Int32 {
        let dirFD = Darwin.open(dirURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if dirFD < 0 {
            let code = errno
            if code == ELOOP { throw ToolStoreError.symlinkRefused(dirURL.path) }
            throw ToolStoreError.ioFailed("open(\(dirURL.path))", code)
        }
        return dirFD
    }

    /// Reads a regular file without following symlinks on either the parent directory or file itself.
    /// Returns `nil` if the file or parent directory does not exist.
    static func readRegularFile(at url: URL, maxBytes: Int = defaultMaxReadBytes) throws -> Data? {
        let dirURL = url.deletingLastPathComponent()
        var dirSt = stat()
        if lstat(dirURL.path, &dirSt) != 0 {
            let code = errno
            if code == ENOENT { return nil }
            throw ToolStoreError.ioFailed("lstat(\(dirURL.path))", code)
        }
        if (dirSt.st_mode & S_IFMT) == S_IFLNK {
            throw ToolStoreError.symlinkRefused(dirURL.path)
        }

        let dirFD = try openDirectoryNoFollow(dirURL)
        defer { _ = Darwin.close(dirFD) }

        let fileName = url.lastPathComponent
        let fd = openat(dirFD, fileName, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let code = errno
            if code == ENOENT { return nil }
            if code == ELOOP { throw ToolStoreError.symlinkRefused(url.path) }
            throw ToolStoreError.ioFailed("openat(\(url.path))", code)
        }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            throw ToolStoreError.ioFailed("fstat(\(url.path))", errno)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw ToolStoreError.notRegularFile(url.path)
        }
        if st.st_size > maxBytes {
            throw ToolStoreError.fileTooLarge(Int(st.st_size))
        }

        var result = Data()
        result.reserveCapacity(max(0, Int(st.st_size)))
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let n = buffer.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, ptr.count)
            }
            if n == 0 { break }
            if n < 0 {
                let code = errno
                if code == EINTR { continue }
                throw ToolStoreError.ioFailed("read(\(url.path))", code)
            }
            if result.count + n > maxBytes {
                throw ToolStoreError.fileTooLarge(result.count + n)
            }
            result.append(buffer, count: n)
        }
        return result
    }

    /// Writes `data` atomically to `url` with `O_NOFOLLOW` + temp + `F_FULLFSYNC` + rename + `fchmod(0600)`.
    /// Refuses symlinks at the parent directory or destination path.
    static func writeAtomic(_ data: Data, to url: URL, mode: mode_t = 0o600, directoryMode: mode_t? = nil) throws {
        let dirURL = url.deletingLastPathComponent()
        try ensureDirectoryNoSymlink(dirURL, mode: directoryMode)

        let dirFD = try openDirectoryNoFollow(dirURL)
        defer { _ = Darwin.close(dirFD) }

        let fileName = url.lastPathComponent
        try refuseSymlinkDestination(dirFD: dirFD, fileName: fileName, fullPath: url.path)

        let tempName = ".\(fileName).\(UUID().uuidString).tmp"
        let tmpFD = openat(dirFD, tempName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard tmpFD >= 0 else {
            throw ToolStoreError.ioFailed("openat(\(tempName))", errno)
        }

        var tempClosed = false
        var renamed = false
        defer {
            if !tempClosed { _ = Darwin.close(tmpFD) }
            if !renamed { _ = unlinkat(dirFD, tempName, 0) }
        }

        if fchmod(tmpFD, mode) != 0 {
            throw ToolStoreError.ioFailed("fchmod(\(tempName))", errno)
        }

        try writeAll(fd: tmpFD, data: data, target: tempName)

        if fcntl(tmpFD, F_FULLFSYNC) != 0 {
            let code = errno
            if code == ENOTSUP || code == EINVAL {
                if fsync(tmpFD) != 0 {
                    throw ToolStoreError.ioFailed("fsync(\(tempName))", errno)
                }
            } else {
                throw ToolStoreError.ioFailed("F_FULLFSYNC(\(tempName))", code)
            }
        }

        if Darwin.close(tmpFD) != 0 {
            tempClosed = true
            throw ToolStoreError.ioFailed("close(\(tempName))", errno)
        }
        tempClosed = true

        // Re-check right before rename so a symlink planted in the window is refused.
        try refuseSymlinkDestination(dirFD: dirFD, fileName: fileName, fullPath: url.path)

        guard renameat(dirFD, tempName, dirFD, fileName) == 0 else {
            throw ToolStoreError.ioFailed("renameat(\(fileName))", errno)
        }
        renamed = true

        // Enforce 0600 on the final file descriptor opened with O_NOFOLLOW.
        let finalFD = openat(dirFD, fileName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if finalFD < 0 {
            let code = errno
            if code == ELOOP { throw ToolStoreError.symlinkRefused(url.path) }
            throw ToolStoreError.ioFailed("openat(\(fileName))", code)
        }
        defer { _ = Darwin.close(finalFD) }

        var finalSt = stat()
        guard fstat(finalFD, &finalSt) == 0 else {
            throw ToolStoreError.ioFailed("fstat(\(fileName))", errno)
        }
        guard (finalSt.st_mode & S_IFMT) == S_IFREG else {
            throw ToolStoreError.notRegularFile(url.path)
        }
        if fchmod(finalFD, mode) != 0 {
            throw ToolStoreError.ioFailed("fchmod(\(fileName))", errno)
        }
        _ = fsync(dirFD)
    }

    /// Deletes a regular file at `url` without following symlinks. No-op if absent.
    static func removeRegularFile(at url: URL) throws {
        let dirURL = url.deletingLastPathComponent()
        var dirSt = stat()
        if lstat(dirURL.path, &dirSt) != 0 {
            if errno == ENOENT { return }
            throw ToolStoreError.ioFailed("lstat(\(dirURL.path))", errno)
        }
        if (dirSt.st_mode & S_IFMT) == S_IFLNK {
            throw ToolStoreError.symlinkRefused(dirURL.path)
        }

        let dirFD = try openDirectoryNoFollow(dirURL)
        defer { _ = Darwin.close(dirFD) }

        let fileName = url.lastPathComponent
        var st = stat()
        if fstatat(dirFD, fileName, &st, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return }
            throw ToolStoreError.ioFailed("fstatat(\(url.path))", errno)
        }
        if (st.st_mode & S_IFMT) == S_IFLNK {
            throw ToolStoreError.symlinkRefused(url.path)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw ToolStoreError.notRegularFile(url.path)
        }
        if unlinkat(dirFD, fileName, 0) != 0, errno != ENOENT {
            throw ToolStoreError.ioFailed("unlinkat(\(url.path))", errno)
        }
    }

    private static func refuseSymlinkDestination(dirFD: Int32, fileName: String, fullPath: String) throws {
        var st = stat()
        if fstatat(dirFD, fileName, &st, AT_SYMLINK_NOFOLLOW) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                throw ToolStoreError.symlinkRefused(fullPath)
            }
            if (st.st_mode & S_IFMT) != S_IFREG {
                throw ToolStoreError.notRegularFile(fullPath)
            }
        } else if errno != ENOENT {
            throw ToolStoreError.ioFailed("fstatat(\(fullPath))", errno)
        }
    }

    private static func writeAll(fd: Int32, data: Data, target: String) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var written = 0
            while written < rawBuffer.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuffer.count - written)
                if n < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    throw ToolStoreError.ioFailed("write(\(target))", code)
                }
                if n == 0 {
                    throw ToolStoreError.ioFailed("write(\(target))", EIO)
                }
                written += n
            }
        }
    }
}

// MARK: - Sidecar Store (`tools.json` + `tool-status/<id>.json`)

/// Sidecar store for non-Claude profiles (`tools.json`) and their pre-evaluated status
/// snapshots (`tool-status/<id>.json`). Strictly isolated from Claude-only `accounts.json` and `status/`.
struct ToolProfilesStore: Sendable {
    let baseFolder: URL
    let toolsURL: URL
    let statusDirectoryURL: URL
    let lock: ToolFileLock

    /// Creates a sidecar store rooted at `baseFolder`.
    ///
    /// By default, `lockURL` shares `accounts.lock` with `Store.edit` (`Sources/Config.swift`).
    /// `flock` on separate file descriptors is not re-entrant: never call a `ToolProfilesStore`
    /// write (`save`, `edit`, `removeProfile`, `saveStatus`, `deleteStatus`) inside a `Store.edit`
    /// closure (or vice versa), as it will deadlock until `lockTimeout` expires.
    init(baseFolder: URL, lockURL: URL? = nil, lockTimeout: TimeInterval = 5.0) {
        self.baseFolder = baseFolder
        self.toolsURL = baseFolder.appendingPathComponent("tools.json", isDirectory: false)
        self.statusDirectoryURL = baseFolder.appendingPathComponent("tool-status", isDirectory: true)
        self.lock = ToolFileLock(
            lockURL: lockURL ?? baseFolder.appendingPathComponent("accounts.lock", isDirectory: false),
            timeout: lockTimeout
        )
    }

    static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return enc
    }

    static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }

    /// Validates that a profile ID is safe to use as a flat `<id>.json` filename under `tool-status/`.
    static func isValidStatusID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 128, !id.hasPrefix("."), !id.contains("..") else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) // 0-9
                || (v >= 0x41 && v <= 0x5A) // A-Z
                || (v >= 0x61 && v <= 0x7A) // a-z
                || v == 0x2D                // -
                || v == 0x5F                // _
                || v == 0x2E                // .
        }
    }

    func statusURL(for profileID: String) throws -> URL {
        guard Self.isValidStatusID(profileID) else {
            throw ToolStoreError.invalidIdentifier(profileID)
        }
        return statusDirectoryURL.appendingPathComponent("\(profileID).json", isDirectory: false)
    }

    // MARK: `tools.json`

    /// Loads `tools.json`, returning an empty schema-v1 document if the file does not exist yet.
    func load() throws -> ToolProfilesDocument {
        guard let data = try ToolAtomicIO.readRegularFile(at: toolsURL) else {
            return ToolProfilesDocument()
        }
        do {
            return try Self.makeDecoder().decode(ToolProfilesDocument.self, from: data)
        } catch {
            throw ToolStoreError.decodeFailed("\(error)")
        }
    }

    private struct SchemaVersionProbe: Decodable {
        let schemaVersion: Int?
    }

    private func checkOnDiskSchemaVersionUnlocked() throws {
        guard let data = try ToolAtomicIO.readRegularFile(at: toolsURL) else { return }
        if let probe = try? Self.makeDecoder().decode(SchemaVersionProbe.self, from: data),
           let version = probe.schemaVersion,
           version > ToolProfilesDocument.currentSchemaVersion {
            throw ToolStoreError.futureSchemaVersion(
                found: version,
                supported: ToolProfilesDocument.currentSchemaVersion
            )
        }
    }

    /// Atomically saves `document` to `tools.json` (`0600`) under the fail-closed lock.
    /// Refuses to overwrite an on-disk `tools.json` with a newer `schemaVersion`.
    func save(_ document: ToolProfilesDocument) throws {
        try lock.withLock {
            try checkOnDiskSchemaVersionUnlocked()
            try saveUnlocked(document)
        }
    }

    /// Acquires the fail-closed lock, loads `tools.json`, applies `mutate`, and writes atomically (`0600`).
    /// Refuses to edit an on-disk `tools.json` with a newer `schemaVersion`.
    /// A profile whose source (`sourceID`) the edit changed loses its seat key and its reading under the same lock.
    @discardableResult
    func edit(_ mutate: (inout ToolProfilesDocument) throws -> Void) throws -> ToolProfilesDocument {
        try lock.withLock {
            try checkOnDiskSchemaVersionUnlocked()
            var doc = try load()
            if doc.schemaVersion > ToolProfilesDocument.currentSchemaVersion {
                throw ToolStoreError.futureSchemaVersion(
                    found: doc.schemaVersion,
                    supported: ToolProfilesDocument.currentSchemaVersion
                )
            }
            let sources = Dictionary(doc.profiles.map { ($0.id, $0.sourceID) }, uniquingKeysWith: { a, _ in a })
            try mutate(&doc)
            for i in doc.profiles.indices {
                let id = doc.profiles[i].id
                guard let was = sources[id], was != doc.profiles[i].sourceID else { continue }
                doc.profiles[i].cachedSeatKey = nil
                if Self.isValidStatusID(id) {
                    try ToolAtomicIO.removeRegularFile(at: statusDirectoryURL.appendingPathComponent("\(id).json"))
                }
            }
            try saveUnlocked(doc)
            return doc
        }
    }

    /// Writes what was read from `source`: the status record, and a new seat key in `tools.json`. Both only while the
    /// profile is still there, may still be read and still has that source, checked and written under one lock.
    /// `nil`: the reading is of something the profile no longer is, and nothing was written.
    func saveReading(
        for profileID: String,
        source: String,
        seatKey: String?,
        record make: (ToolProfileEntry, ToolStatusRecord?) -> ToolStatusRecord
    ) throws -> ToolStatusRecord? {
        let url = try statusURL(for: profileID)
        return try lock.withLock {
            var doc = try load()
            guard let i = doc.profiles.firstIndex(where: { $0.id == profileID }) else {
                throw ToolStoreError.profileNotFound(profileID)
            }
            let profile = doc.profiles[i]
            guard profile.canProbe, profile.sourceID == source else { return nil }
            let record = make(profile, try? loadStatus(for: profileID))
            let data: Data
            do {
                data = try Self.makeEncoder().encode(record)
            } catch {
                throw ToolStoreError.encodeFailed("\(error)")
            }
            try ToolAtomicIO.writeAtomic(data, to: url, mode: 0o600, directoryMode: 0o700)
            if let seatKey, profile.cachedSeatKey != seatKey {
                try checkOnDiskSchemaVersionUnlocked()
                doc.profiles[i].cachedSeatKey = seatKey
                try saveUnlocked(doc)
            }
            return record
        }
    }

    /// Removes a non-Claude profile from `tools.json`, deletes its `tool-status/<id>.json` file,
    /// and optionally records its provider in `dismissedDefaults` if it was auto-discovered.
    @discardableResult
    func removeProfile(id: String, recordDismissedDefault: Bool = true) throws -> ToolProfilesDocument {
        try lock.withLock {
            try checkOnDiskSchemaVersionUnlocked()
            var doc = try load()
            if doc.schemaVersion > ToolProfilesDocument.currentSchemaVersion {
                throw ToolStoreError.futureSchemaVersion(
                    found: doc.schemaVersion,
                    supported: ToolProfilesDocument.currentSchemaVersion
                )
            }
            if let idx = doc.profiles.firstIndex(where: { $0.id == id }) {
                let removed = doc.profiles.remove(at: idx)
                if recordDismissedDefault, removed.autoDiscovered,
                   !doc.dismissedDefaults.contains(removed.provider.rawValue) {
                    doc.dismissedDefaults.append(removed.provider.rawValue)
                }
            }
            try saveUnlocked(doc)
            if Self.isValidStatusID(id) {
                try ToolAtomicIO.removeRegularFile(at: statusDirectoryURL.appendingPathComponent("\(id).json"))
            }
            return doc
        }
    }

    private func saveUnlocked(_ document: ToolProfilesDocument) throws {
        let data: Data
        do {
            data = try Self.makeEncoder().encode(document)
        } catch {
            throw ToolStoreError.encodeFailed("\(error)")
        }
        try ToolAtomicIO.writeAtomic(data, to: toolsURL, mode: 0o600)
    }

    // MARK: `tool-status/<id>.json`

    /// Loads `tool-status/<profileID>.json`, returning `nil` if absent. Refuses symlinks.
    func loadStatus(for profileID: String) throws -> ToolStatusRecord? {
        let url = try statusURL(for: profileID)
        guard let data = try ToolAtomicIO.readRegularFile(at: url) else { return nil }
        do {
            return try Self.makeDecoder().decode(ToolStatusRecord.self, from: data)
        } catch {
            throw ToolStoreError.decodeFailed("\(error)")
        }
    }

    /// Atomically saves `record` to `tool-status/<record.profileID>.json` (`0600`) under the fail-closed lock.
    /// Verifies `record.profileID` is still a member of `tools.json` inside the lock so slow probes
    /// cannot recreate status files for removed profiles, and enforces `0700` on `tool-status/`.
    func saveStatus(_ record: ToolStatusRecord) throws {
        let url = try statusURL(for: record.profileID)
        try lock.withLock {
            let doc = try load()
            guard doc.profiles.contains(where: { $0.id == record.profileID }) else {
                throw ToolStoreError.profileNotFound(record.profileID)
            }
            let data: Data
            do {
                data = try Self.makeEncoder().encode(record)
            } catch {
                throw ToolStoreError.encodeFailed("\(error)")
            }
            try ToolAtomicIO.writeAtomic(data, to: url, mode: 0o600, directoryMode: 0o700)
        }
    }

    /// Removes `tool-status/<profileID>.json` if present, refusing symlinks.
    func deleteStatus(for profileID: String) throws {
        let url = try statusURL(for: profileID)
        try lock.withLock {
            try ToolAtomicIO.removeRegularFile(at: url)
        }
    }

    /// Lists all regular `.json` status IDs present in `tool-status/`, skipping symlinks and non-regular files.
    func listStatusIDs() throws -> [String] {
        var dirSt = stat()
        if lstat(statusDirectoryURL.path, &dirSt) != 0 {
            if errno == ENOENT { return [] }
            throw ToolStoreError.ioFailed("lstat(\(statusDirectoryURL.path))", errno)
        }
        if (dirSt.st_mode & S_IFMT) == S_IFLNK {
            throw ToolStoreError.symlinkRefused(statusDirectoryURL.path)
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: statusDirectoryURL.path)
        var ids: [String] = []
        for name in names.sorted() where name.hasSuffix(".json") {
            let full = statusDirectoryURL.appendingPathComponent(name)
            var st = stat()
            if lstat(full.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                let id = String(name.dropLast(".json".count))
                if Self.isValidStatusID(id) { ids.append(id) }
            }
        }
        return ids
    }
}

// MARK: - Pure Unified ProfileCatalog

/// Provider-namespaced profile identifier (`"<provider>:<localID>"`).
///
/// Prevents any collision between a Claude profile (even one named `"Tool Codex"` or sharing an
/// identical local ID string) and a non-Claude tool profile.
struct CatalogProfileID: Hashable, Codable, Sendable, CustomStringConvertible {
    let provider: ProviderKind
    let localID: String

    var rawValue: String { "\(provider.rawValue):\(localID)" }
    var description: String { rawValue }
}

/// Pure, `AccountEntry`-independent summary of a Claude profile for unified catalog merging.
struct ClaudeProfileSummary: Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var label: String
    var enabled: Bool
    var accent: String
    var badgeSymbol: String?

    init(
        id: String,
        name: String,
        label: String,
        enabled: Bool = true,
        accent: String = "orange",
        badgeSymbol: String? = nil
    ) {
        self.id = id
        self.name = name
        self.label = label
        self.enabled = enabled
        self.accent = accent
        self.badgeSymbol = BadgeSymbolAllowlist.validated(badgeSymbol)
    }
}

/// Unified profile item produced by `ProfileCatalog.merge(claudeProfiles:toolProfiles:)`.
enum CatalogProfile: Identifiable, Equatable, Hashable, Sendable {
    case claude(ClaudeProfileSummary)
    case tool(ToolProfileEntry)

    var id: CatalogProfileID {
        switch self {
        case .claude(let c): return CatalogProfileID(provider: .claude, localID: c.id)
        case .tool(let t): return CatalogProfileID(provider: t.provider, localID: t.id)
        }
    }

    var localID: String {
        switch self {
        case .claude(let c): return c.id
        case .tool(let t): return t.id
        }
    }

    var provider: ProviderKind {
        switch self {
        case .claude: return .claude
        case .tool(let t): return t.provider
        }
    }

    var capabilities: ProviderCapabilities { provider.capabilities }

    var name: String {
        switch self {
        case .claude(let c): return c.name
        case .tool(let t): return t.name
        }
    }

    var label: String {
        switch self {
        case .claude(let c): return c.label
        case .tool(let t): return t.label
        }
    }

    var enabled: Bool {
        switch self {
        case .claude(let c): return c.enabled
        case .tool(let t): return t.enabled
        }
    }

    var accent: String {
        switch self {
        case .claude(let c): return c.accent
        case .tool(let t): return t.accent
        }
    }

    var badgeSymbol: String? {
        switch self {
        case .claude(let c): return c.badgeSymbol
        case .tool(let t): return t.badgeSymbol
        }
    }

    /// Whether this profile is currently eligible to be probed/collected.
    var canProbe: Bool {
        switch self {
        case .claude(let c): return c.enabled
        case .tool(let t): return t.canProbe
        }
    }
}

/// Pure membership and anchor-based ordering merge across Claude and non-Claude profiles.
enum ProfileCatalog {
    /// Merges `claudeProfiles` (in `accounts.json` order) and `toolProfiles` (in `tools.json` order)
    /// into one deterministic ordered catalog with provider-namespaced `CatalogProfileID`s.
    ///
    /// Ordering rules:
    /// - `.start` tools are placed before `claudeProfiles`, preserving their relative order.
    /// - `.after(anchorID)` tools are inserted immediately after their matching anchor (matching
    ///   first by exact namespaced `CatalogProfileID.rawValue`, then Claude `localID`, then non-Claude
    ///   `localID`). Multiple tools sharing the same anchor preserve their relative `tools.json` order.
    /// - `.end` tools are placed in the tail in their relative `tools.json` order.
    /// - Unresolved `.after(missingID)` roots and broken cycles are promoted into the tail at their
    ///   relative `tools.json` position among tail anchors, and remaining `.after` dependents then
    ///   resolve immediately after the promoted entry (e.g. `[a.after(b), E .end, b.after(a)]`
    ///   merges deterministically as `[a, b, E]`).
    /// - Duplicate `CatalogProfileID`s are ignored (first occurrence wins).
    static func merge(
        claudeProfiles: [ClaudeProfileSummary],
        toolProfiles: [ToolProfileEntry]
    ) -> [CatalogProfile] {
        var seen = Set<CatalogProfileID>()
        var uniqueClaude: [CatalogProfile] = []
        for c in claudeProfiles {
            let item = CatalogProfile.claude(c)
            if seen.insert(item.id).inserted {
                uniqueClaude.append(item)
            }
        }

        var uniqueTools: [ToolProfileEntry] = []
        var toolOrder: [CatalogProfileID: Int] = [:]
        for t in toolProfiles {
            let cid = CatalogProfileID(provider: t.provider, localID: t.id)
            if seen.insert(cid).inserted {
                toolOrder[cid] = uniqueTools.count
                uniqueTools.append(t)
            }
        }

        var startItems: [CatalogProfile] = []
        var afterTools: [ToolProfileEntry] = []
        var endItems: [CatalogProfile] = []

        for t in uniqueTools {
            switch t.position {
            case .start:
                startItems.append(.tool(t))
            case .after:
                afterTools.append(t)
            case .end:
                endItems.append(.tool(t))
            }
        }

        // Place `.end` items in `result` up front so `.after(X)` resolves cleanly when `X` is an `.end` tool.
        var result = startItems + uniqueClaude + endItems
        var tailAnchorIDs = Set(endItems.map(\.id))

        // Resolve `.after(anchor)` iteratively so chains (tool B after tool A after Claude/end C) work cleanly.
        var pending = afterTools
        while !pending.isEmpty {
            var placedAny = false
            var stillPending: [ToolProfileEntry] = []
            // Group ready items by the index of their resolved anchor in `result`, preserving order.
            var buckets: [Int: [CatalogProfile]] = [:]

            for t in pending {
                guard case .after(let anchorID) = t.position else {
                    stillPending.append(t)
                    continue
                }
                if let idx = resolveAnchorIndex(anchorID, in: result) {
                    buckets[idx, default: []].append(.tool(t))
                    placedAny = true
                } else {
                    stillPending.append(t)
                }
            }

            if placedAny {
                // Insert from highest index downward so earlier indices stay valid.
                for idx in buckets.keys.sorted(by: >) {
                    if let group = buckets[idx] {
                        result.insert(contentsOf: group, at: idx + 1)
                    }
                }
                pending = stillPending
            } else {
                // Remaining `.after` tools target missing or cyclic IDs: promote one root into the tail
                // preserving `tools.json` relative order among tail anchors, then continue resolving dependents.
                let promoteIdx = pending.firstIndex(where: { entry in
                    guard case .after(let anchorID) = entry.position else { return true }
                    return !pendingContainsAnchor(anchorID, in: pending)
                }) ?? 0
                let stuck = pending.remove(at: promoteIdx)
                let stuckItem = CatalogProfile.tool(stuck)
                let stuckOrder = toolOrder[stuckItem.id] ?? Int.max
                if let insertIdx = result.firstIndex(where: { item in
                    tailAnchorIDs.contains(item.id) && (toolOrder[item.id] ?? Int.max) > stuckOrder
                }) {
                    result.insert(stuckItem, at: insertIdx)
                } else {
                    result.append(stuckItem)
                }
                tailAnchorIDs.insert(stuckItem.id)
            }
        }

        return result
    }

    private static func pendingContainsAnchor(_ anchorID: String, in pending: [ToolProfileEntry]) -> Bool {
        pending.contains { entry in
            CatalogProfileID(provider: entry.provider, localID: entry.id).rawValue == anchorID
                || entry.id == anchorID
        }
    }

    /// Resolves `anchorID` against already-placed items:
    /// 1. Exact namespaced `CatalogProfileID.rawValue` (e.g. `"claude:work"` or `"codex:tool-1"`).
    /// 2. Claude profile `localID`.
    /// 3. Non-Claude profile `localID`.
    private static func resolveAnchorIndex(_ anchorID: String, in placed: [CatalogProfile]) -> Int? {
        if let exact = placed.firstIndex(where: { $0.id.rawValue == anchorID }) {
            return exact
        }
        if let claudeMatch = placed.firstIndex(where: { $0.provider == .claude && $0.localID == anchorID }) {
            return claudeMatch
        }
        if let toolMatch = placed.firstIndex(where: { $0.provider != .claude && $0.localID == anchorID }) {
            return toolMatch
        }
        return nil
    }

    static func members(_ catalog: [CatalogProfile]) -> Set<CatalogProfileID> {
        Set(catalog.map(\.id))
    }

    static func enabled(_ catalog: [CatalogProfile]) -> [CatalogProfile] {
        catalog.filter(\.enabled)
    }

    static func allDisabled(_ catalog: [CatalogProfile]) -> Bool {
        !catalog.isEmpty && !catalog.contains(where: \.enabled)
    }

    /// True when the catalog spans two or more distinct providers (gates automatic corner provider pip).
    static func hasMultipleProviders(_ catalog: [CatalogProfile]) -> Bool {
        Set(catalog.map(\.provider)).count >= 2
    }
}
