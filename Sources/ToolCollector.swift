// ToolCollector: Phase 3 foundation for non-Claude tool profiles in cl_audit.
//
// Components:
// - ToolLexicalPath: pure UTF-8 lexical path normalization (never calls URL.standardizedFileURL or .standardized).
// - ToolCollectionGate: single execution gate enforcing enabled + supportsProbing + opt-in consent.
// - ToolCollectionSchedule: cadence scheduler with provider poll bounds and 5 s clock-skew tolerance.
// - ToolMigrationPlanner: idempotent passive migration from legacy preferences into tools.json,
//   stat-only Codex detection, accent auto-pick, and canonical (provider, folder) deduplication.
// - ToolProfileCollector: off-main serialized actor with fail-closed close() drain and non-reentrant
//   ToolProfilesStore writes that preserve concurrent user edits.
// - ToolAlertEvaluator: group-aware alert & compact 2-slot projection evaluator with all-hidden guard.
// - ToolTerminalLaunch: fail-closed explicit-click Codex Terminal launch builder with env-passed CODEX_HOME.
//
// Strictly Foundation + Darwin only (no SwiftUI, no AppKit, no URLSession/URLCache, no Data hashing,
// no nonisolated(unsafe)). All POSIX calls are explicitly qualified with `Darwin.`.

import Darwin
import Foundation

// MARK: - Pure UTF-8 Lexical Path Normalization

/// Pure UTF-8 lexical path helper that never delegates to `URL.standardizedFileURL`,
/// `URL.standardized`, or `NSString.standardizingPath` (which resolve symlinks when `..` is present).
enum ToolLexicalPath {
    /// Lexically normalizes an absolute POSIX path using UTF-8 bytes only.
    ///
    /// - Rejects empty strings, embedded NUL bytes (`0x00`), and non-absolute paths.
    /// - Collapses repeated `/` separators, drops `.` segments, and strips trailing `/` (preserving `"/"`).
    /// - When `rejectParentTraversal` is `true`, rejects any `..` path segment fail-closed (`nil`).
    /// - When `rejectParentTraversal` is `false`, resolves `..` purely lexically without filesystem I/O.
    static func normalize(_ rawPath: String, rejectParentTraversal: Bool = false) -> String? {
        let bytes = Array(rawPath.utf8)
        guard !bytes.isEmpty, bytes[0] == 0x2F else { return nil } // Must start with '/'
        if bytes.contains(0x00) { return nil }                     // Reject embedded NUL

        var segments: [[UInt8]] = []
        var i = 0
        let count = bytes.count
        while i < count {
            while i < count && bytes[i] == 0x2F { i += 1 }
            if i >= count { break }
            let start = i
            while i < count && bytes[i] != 0x2F { i += 1 }
            let seg = Array(bytes[start..<i])

            if seg.count == 1 && seg[0] == 0x2E { // "."
                continue
            }
            if seg.count == 2 && seg[0] == 0x2E && seg[1] == 0x2E { // ".."
                if rejectParentTraversal {
                    return nil
                }
                if !segments.isEmpty {
                    segments.removeLast()
                }
                continue
            }
            segments.append(seg)
        }

        if segments.isEmpty {
            return "/"
        }

        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for seg in segments {
            out.append(0x2F)
            out.append(contentsOf: seg)
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Joins a lexically normalized absolute directory path with one flat child name.
    /// Rejects empty names, names containing `/` or NUL, `.` and `..`.
    static func joinSingleComponent(_ normalizedDir: String, child: String) -> String? {
        let childBytes = Array(child.utf8)
        guard !childBytes.isEmpty else { return nil }
        if childBytes.contains(0x00) || childBytes.contains(0x2F) { return nil }
        if child == "." || child == ".." { return nil }
        guard let dir = normalize(normalizedDir, rejectParentTraversal: true) else { return nil }
        return dir == "/" ? "/\(child)" : "\(dir)/\(child)"
    }
}

// MARK: - 1. ToolCollectionGate

/// Single execution gate deciding whether a tool profile is permitted to run a probe/collection.
///
/// Enforces:
/// `profile.enabled && profile.capabilities.supportsProbing && (!profile.capabilities.requiresOptIn || profile.probeConsent)`.
enum ToolCollectionGate: Equatable, Hashable, Sendable {
    case allowed
    case disabled
    case unsupportedProvider
    case missingProbeConsent

    var isAllowed: Bool { self == .allowed }

    static func evaluate(_ profile: ToolProfileEntry) -> ToolCollectionGate {
        if !profile.enabled {
            return .disabled
        }
        let caps = profile.capabilities
        if !caps.supportsProbing {
            return .unsupportedProvider
        }
        if caps.requiresOptIn && !profile.probeConsent {
            return .missingProbeConsent
        }
        return .allowed
    }
}

// MARK: - 2. ToolCollectionSchedule

/// Pure cadence scheduler for non-Claude tool profiles.
///
/// Clock-skew contract (`maxClockSkew = 5.0` s):
/// - `lastCollectedAt == nil`: immediately due (`isDue == true`, `nextDueDate == now`).
/// - `lastCollectedAt > now + maxClockSkew`: timestamp is beyond the benign future skew window
///   (e.g. clock stepped backwards or corrupt future metadata); treated as immediately due so
///   collection self-heals instead of stalling indefinitely.
/// - `now < lastCollectedAt <= now + maxClockSkew`: within benign clock skew; treated as fresh
///   (`isDue == false`) with next due date `lastCollectedAt + pollInterval`.
/// - `lastCollectedAt <= now`: due iff `now >= lastCollectedAt + pollInterval` (exact boundary due).
struct ToolCollectionSchedule: Equatable, Hashable, Sendable {
    static let defaultMaxClockSkew: TimeInterval = 5.0

    let maxClockSkew: TimeInterval

    init(maxClockSkew: TimeInterval = ToolCollectionSchedule.defaultMaxClockSkew) {
        self.maxClockSkew = max(0, maxClockSkew)
    }

    /// Effective poll cadence in seconds (`effectivePollMinutes * 60`).
    func pollInterval(for profile: ToolProfileEntry) -> TimeInterval {
        TimeInterval(profile.effectivePollMinutes) * 60.0
    }

    /// Strict due check for one profile at `now`.
    /// Profiles denied by `ToolCollectionGate` are never due.
    func isDue(profile: ToolProfileEntry, lastCollectedAt: Date?, now: Date) -> Bool {
        guard ToolCollectionGate.evaluate(profile).isAllowed else {
            return false
        }
        guard let lastCollectedAt else {
            return true
        }
        // Future timestamp beyond skew tolerance -> treat as due immediately to self-heal.
        if lastCollectedAt > now.addingTimeInterval(maxClockSkew) {
            return true
        }
        // Within future clock skew -> not due yet.
        if lastCollectedAt > now {
            return false
        }
        let dueDate = lastCollectedAt.addingTimeInterval(pollInterval(for: profile))
        return now >= dueDate
    }

    /// Earliest date at or after `now` when `profile` is due, or `nil` if gated.
    func nextDueDate(for profile: ToolProfileEntry, lastCollectedAt: Date?, now: Date) -> Date? {
        guard ToolCollectionGate.evaluate(profile).isAllowed else {
            return nil
        }
        guard let lastCollectedAt else {
            return now
        }
        if lastCollectedAt > now.addingTimeInterval(maxClockSkew) {
            return now
        }
        let dueDate = lastCollectedAt.addingTimeInterval(pollInterval(for: profile))
        return dueDate <= now ? now : dueDate
    }

    /// Coalesced earliest due date across all gate-allowed profiles, or `nil` if none are eligible.
    func nextDueDate(
        for profiles: [ToolProfileEntry],
        statuses: [String: ToolStatusRecord],
        now: Date
    ) -> Date? {
        var earliest: Date?
        for profile in profiles {
            let lastCollectedAt = statuses[profile.id]?.updatedAt
            guard let candidate = nextDueDate(for: profile, lastCollectedAt: lastCollectedAt, now: now) else {
                continue
            }
            if let current = earliest {
                if candidate < current {
                    earliest = candidate
                }
            } else {
                earliest = candidate
            }
        }
        return earliest
    }

    /// Returns gate-allowed profiles that are currently due at `now`, preserving input order.
    func dueProfiles(
        from profiles: [ToolProfileEntry],
        statuses: [String: ToolStatusRecord],
        now: Date
    ) -> [ToolProfileEntry] {
        profiles.filter { profile in
            isDue(profile: profile, lastCollectedAt: statuses[profile.id]?.updatedAt, now: now)
        }
    }
}

// MARK: - 3. ToolMigrationPlanner

/// Result of passive stat-only Codex folder detection.
enum CodexFolderProbe: Equatable, Hashable, Sendable {
    case detected(folder: String)
    case invalidPath
    case notFound
    case symlinkRejected(String)
    case notDirectory(String)
    case notRegularFile(String)
    case ioError(Int32)

    var isDetected: Bool {
        if case .detected = self { return true }
        return false
    }

    var normalizedPath: String? {
        if case .detected(let folder) = self { return folder }
        return nil
    }
}

/// Canonical `(provider, folder)` deduplication key built via pure UTF-8 lexical normalization.
struct CanonicalProfileKey: Hashable, Equatable, Sendable {
    let provider: ProviderKind
    let canonicalFolder: String
}

/// Inputs for one-time passive migration into `tools.json`.
struct ToolMigrationInput: Equatable, Sendable {
    /// Non-nil when `tools.json` already exists on disk; triggers `.alreadyMigrated`.
    var existingDocument: ToolProfilesDocument?
    /// Candidate Codex folder (e.g. `<home>/.codex`), checked via stat-only `probeCodexFolder`.
    var codexFolder: String?
    /// Candidate Antigravity folder (e.g. `<home>/.gemini`), checked passively without symlink following.
    var antigravityFolder: String?
    /// Candidate paths to the `agy` CLI binary.
    var antigravityBinaryCandidates: [String]
    /// Legacy Antigravity preference (`"shown"`, `"hidden"`, or `nil`).
    var legacyAntigravityPreference: String?
    /// Providers already dismissed by the user (e.g. `["codex"]`).
    var dismissedDefaults: [String]
    /// Accents already in use (e.g. from existing Claude profiles) so seeded profiles avoid collisions.
    var usedAccents: [String]
    /// Ordered accent palette used for automatic color assignment.
    var accentPalette: [String]

    init(
        existingDocument: ToolProfilesDocument? = nil,
        codexFolder: String? = nil,
        antigravityFolder: String? = nil,
        antigravityBinaryCandidates: [String] = [],
        legacyAntigravityPreference: String? = nil,
        dismissedDefaults: [String] = [],
        usedAccents: [String] = [],
        accentPalette: [String] = ToolMigrationPlanner.defaultAccentPalette
    ) {
        self.existingDocument = existingDocument
        self.codexFolder = codexFolder
        self.antigravityFolder = antigravityFolder
        self.antigravityBinaryCandidates = antigravityBinaryCandidates
        self.legacyAntigravityPreference = legacyAntigravityPreference
        self.dismissedDefaults = dismissedDefaults
        self.usedAccents = usedAccents
        self.accentPalette = accentPalette
    }
}

/// Output of `ToolMigrationPlanner.plan(_:)`.
enum ToolMigrationPlan: Equatable, Sendable {
    /// `tools.json` already exists; migration performs zero changes.
    case alreadyMigrated
    /// Initial `tools.json` document to write on first run.
    case create(ToolProfilesDocument)
}

/// Validation failures when adding a manual non-Claude profile (`+ Add profile`).
enum ManualProfileValidationError: Error, Equatable, Hashable, Sendable {
    case invalidProvider(ProviderKind)
    case invalidFolder(String)
    case duplicateProfile(provider: ProviderKind, canonicalFolder: String)
}

/// Pure, idempotent planner for one-time passive migration into `tools.json`, passive folder probing,
/// accent auto-selection, and canonical `(provider, folder)` deduplication.
enum ToolMigrationPlanner {
    /// Default profile identity accents in hue order (excluding plain red/green usage-level colors).
    static let defaultAccentPalette: [String] = [
        "orange", "yellow", "lime", "teal", "cyan", "blue", "indigo", "purple", "fuchsia", "pink"
    ]

    /// Stat-only passive Codex folder probe.
    ///
    /// Verification steps:
    /// 1. Pure UTF-8 lexical normalization rejecting `..` traversal and NUL bytes.
    /// 2. `Darwin.lstat` + `Darwin.open(..., O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` + `Darwin.fstat`
    ///    verifying the root folder is a real non-symlink directory.
    /// 3. `Darwin.fstatat(..., AT_SYMLINK_NOFOLLOW)` + `Darwin.openat(..., O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)`
    ///    + `Darwin.fstat` verifying `sessions` is a real non-symlink directory.
    /// 4. `Darwin.lstat` + `Darwin.fstatat(..., AT_SYMLINK_NOFOLLOW)` verifying `auth.json` is a real non-symlink
    ///    regular file — **never** opens or reads `auth.json`, so a `000`-mode `auth.json` detects cleanly.
    static func probeCodexFolder(at rawPath: String) -> CodexFolderProbe {
        guard let normalized = ToolLexicalPath.normalize(rawPath, rejectParentTraversal: true) else {
            return .invalidPath
        }

        var rootLSt = Darwin.stat()
        if Darwin.lstat(normalized, &rootLSt) != 0 {
            let code = Darwin.errno
            if code == ENOENT || code == ENOTDIR { return .notFound }
            return .ioError(code)
        }
        let rootType = rootLSt.st_mode & S_IFMT
        if rootType == S_IFLNK { return .symlinkRejected(normalized) }
        if rootType != S_IFDIR { return .notDirectory(normalized) }

        let rootFD = Darwin.open(normalized, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if rootFD < 0 {
            let code = Darwin.errno
            if code == ELOOP { return .symlinkRejected(normalized) }
            if code == ENOENT { return .notFound }
            if code == ENOTDIR { return .notDirectory(normalized) }
            return .ioError(code)
        }
        defer { _ = Darwin.close(rootFD) }

        var rootFSt = Darwin.stat()
        guard Darwin.fstat(rootFD, &rootFSt) == 0 else {
            return .ioError(Darwin.errno)
        }
        guard (rootFSt.st_mode & S_IFMT) == S_IFDIR else {
            return .notDirectory(normalized)
        }

        guard let sessionsPath = ToolLexicalPath.joinSingleComponent(normalized, child: "sessions"),
              let authPath = ToolLexicalPath.joinSingleComponent(normalized, child: "auth.json") else {
            return .invalidPath
        }

        // Verify `sessions` is a non-symlink directory via fd-anchored fstatat + openat(O_NOFOLLOW) + fstat.
        var sessAtSt = Darwin.stat()
        if Darwin.fstatat(rootFD, "sessions", &sessAtSt, AT_SYMLINK_NOFOLLOW) != 0 {
            let code = Darwin.errno
            if code == ENOENT { return .notFound }
            return .ioError(code)
        }
        let sessAtType = sessAtSt.st_mode & S_IFMT
        if sessAtType == S_IFLNK { return .symlinkRejected(sessionsPath) }
        if sessAtType != S_IFDIR { return .notDirectory(sessionsPath) }

        let sessionsFD = Darwin.openat(rootFD, "sessions", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if sessionsFD < 0 {
            let code = Darwin.errno
            if code == ELOOP { return .symlinkRejected(sessionsPath) }
            if code == ENOENT { return .notFound }
            if code == ENOTDIR { return .notDirectory(sessionsPath) }
            return .ioError(code)
        }
        defer { _ = Darwin.close(sessionsFD) }

        var sessionsFSt = Darwin.stat()
        guard Darwin.fstat(sessionsFD, &sessionsFSt) == 0 else {
            return .ioError(Darwin.errno)
        }
        guard (sessionsFSt.st_mode & S_IFMT) == S_IFDIR else {
            return .notDirectory(sessionsPath)
        }

        // Verify `auth.json` is a non-symlink regular file using stat-only calls (never open/read).
        var authLSt = Darwin.stat()
        if Darwin.lstat(authPath, &authLSt) != 0 {
            let code = Darwin.errno
            if code == ENOENT || code == ENOTDIR { return .notFound }
            return .ioError(code)
        }
        let authLType = authLSt.st_mode & S_IFMT
        if authLType == S_IFLNK { return .symlinkRejected(authPath) }
        if authLType != S_IFREG { return .notRegularFile(authPath) }

        var authAtSt = Darwin.stat()
        if Darwin.fstatat(rootFD, "auth.json", &authAtSt, AT_SYMLINK_NOFOLLOW) != 0 {
            let code = Darwin.errno
            if code == ENOENT { return .notFound }
            return .ioError(code)
        }
        let authAtType = authAtSt.st_mode & S_IFMT
        if authAtType == S_IFLNK { return .symlinkRejected(authPath) }
        if authAtType != S_IFREG { return .notRegularFile(authPath) }

        return .detected(folder: normalized)
    }

    /// Passively checks whether an Antigravity directory (non-symlink real directory) and an executable
    /// `agy` binary are present on disk. Never launches `agy`.
    static func probeAntigravityInstall(
        folder: String?,
        binaryCandidates: [String]
    ) -> (folder: String, agyPath: String)? {
        guard let rawFolder = folder,
              let normalizedFolder = probeNonSymlinkDirectory(at: rawFolder) else {
            return nil
        }
        for candidate in binaryCandidates {
            if let normalizedBinary = probeExecutableBinary(at: candidate) {
                return (folder: normalizedFolder, agyPath: normalizedBinary)
            }
        }
        return nil
    }

    /// Plans one-time passive migration into `tools.json`.
    ///
    /// - If `input.existingDocument != nil`, returns `.alreadyMigrated` immediately with zero changes.
    /// - Seeds Codex when `probeCodexFolder` detects a valid folder and `"codex"` is not dismissed.
    /// - Maps legacy Antigravity preference (`"shown"` | `"hidden"` | `nil`) with passive folder/binary checks.
    static func plan(_ input: ToolMigrationInput) -> ToolMigrationPlan {
        if input.existingDocument != nil {
            return .alreadyMigrated
        }

        var profiles: [ToolProfileEntry] = []
        var dismissed = input.dismissedDefaults
        var takenAccents = input.usedAccents

        // 1. Passive Codex seeding
        if !dismissed.contains(ProviderKind.codex.rawValue),
           let codexPath = input.codexFolder,
           case .detected(let normalizedCodex) = probeCodexFolder(at: codexPath) {
            let accent = nextUnusedAccent(usedAccents: takenAccents, palette: input.accentPalette)
            takenAccents.append(accent)
            profiles.append(
                ToolProfileEntry(
                    id: "tool-codex-default",
                    provider: .codex,
                    name: "Codex",
                    label: "CDX",
                    accent: accent,
                    enabled: true,
                    autoDiscovered: true,
                    notify: false,
                    pollMinutes: ProviderKind.codex.capabilities.defaultPollMinutes,
                    position: .end,
                    folder: normalizedCodex,
                    probeConsent: false,
                    iconHidden: true,
                    menuBar: false
                )
            )
        }

        // 2. Legacy Antigravity preference mapping
        let legacyPref = input.legacyAntigravityPreference?.trimmingCharacters(in: .whitespacesAndNewlines)
        if legacyPref == "hidden" {
            if !dismissed.contains(ProviderKind.antigravity.rawValue) {
                dismissed.append(ProviderKind.antigravity.rawValue)
            }
        } else if !dismissed.contains(ProviderKind.antigravity.rawValue),
                  let detected = probeAntigravityInstall(
                    folder: input.antigravityFolder,
                    binaryCandidates: input.antigravityBinaryCandidates
                  ) {
            let accent = nextUnusedAccent(usedAccents: takenAccents, palette: input.accentPalette)
            takenAccents.append(accent)
            let consented = (legacyPref == "shown")
            profiles.append(
                ToolProfileEntry(
                    id: "tool-antigravity-default",
                    provider: .antigravity,
                    name: "Antigravity",
                    label: "AGY",
                    accent: accent,
                    enabled: true,
                    autoDiscovered: true,
                    notify: false,
                    pollMinutes: ProviderKind.antigravity.capabilities.defaultPollMinutes,
                    position: .end,
                    folder: detected.folder,
                    agyPath: detected.agyPath,
                    probeConsent: consented,
                    iconHidden: true,
                    menuBar: false
                )
            )
        }

        return .create(
            ToolProfilesDocument(
                schemaVersion: ToolProfilesDocument.currentSchemaVersion,
                profiles: profiles,
                dismissedDefaults: dismissed
            )
        )
    }

    /// Selects the next unused accent from `palette` given `usedAccents`.
    /// When all palette colors are already used, chooses the least-used color in palette order.
    static func nextUnusedAccent(
        usedAccents: [String],
        palette: [String] = defaultAccentPalette
    ) -> String {
        guard !palette.isEmpty else { return "blue" }
        var counts: [String: Int] = [:]
        for raw in usedAccents {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty {
                counts[key, default: 0] += 1
            }
        }
        for candidate in palette {
            let key = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if counts[key, default: 0] == 0 {
                return candidate
            }
        }
        // All palette colors used: select least-used, breaking ties by palette order.
        var best = palette[0]
        var bestCount = counts[best.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), default: 0]
        for candidate in palette.dropFirst() {
            let c = counts[candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), default: 0]
            if c < bestCount {
                best = candidate
                bestCount = c
            }
        }
        return best
    }

    /// Builds a canonical `(provider, folder)` key using pure UTF-8 lexical normalization.
    static func canonicalKey(provider: ProviderKind, folder: String) -> CanonicalProfileKey? {
        guard let normalized = ToolLexicalPath.normalize(folder, rejectParentTraversal: false) else {
            return nil
        }
        return CanonicalProfileKey(provider: provider, canonicalFolder: normalized)
    }

    /// Returns `true` iff `existing` already contains a profile with the same canonical `(provider, folder)`.
    static func isDuplicate(
        provider: ProviderKind,
        folder: String,
        in existing: [ToolProfileEntry]
    ) -> Bool {
        guard let candidate = canonicalKey(provider: provider, folder: folder) else {
            return false
        }
        return existing.contains { entry in
            canonicalKey(provider: entry.provider, folder: entry.folder) == candidate
        }
    }

    /// Validates and creates a manually added non-Claude profile (`+ Add profile`).
    ///
    /// Enforces:
    /// - Known non-Claude provider (`.codex` or `.antigravity`).
    /// - Pure UTF-8 lexically normalized absolute folder with zero `..` traversal.
    /// - Canonical `(provider, folder)` uniqueness across `existingProfiles`.
    /// - Manual defaults: `autoDiscovered: false`, `notify: true`, `iconHidden: true`, `menuBar: false`.
    static func makeManualProfile(
        id: String = "tool-\(UUID().uuidString.lowercased())",
        provider: ProviderKind,
        name: String,
        label: String,
        folder: String,
        agyPath: String? = nil,
        probeConsent: Bool = false,
        pollMinutes: Int? = nil,
        accent: String? = nil,
        usedAccents: [String] = [],
        palette: [String] = defaultAccentPalette,
        existingProfiles: [ToolProfileEntry] = []
    ) throws -> ToolProfileEntry {
        guard provider.isKnown && !provider.isClaude else {
            throw ManualProfileValidationError.invalidProvider(provider)
        }
        guard let normalizedFolder = ToolLexicalPath.normalize(folder, rejectParentTraversal: true) else {
            throw ManualProfileValidationError.invalidFolder(folder)
        }
        if isDuplicate(provider: provider, folder: normalizedFolder, in: existingProfiles) {
            throw ManualProfileValidationError.duplicateProfile(
                provider: provider,
                canonicalFolder: normalizedFolder
            )
        }

        let allUsed = usedAccents + existingProfiles.map(\.accent)
        let chosenAccent = accent ?? nextUnusedAccent(usedAccents: allUsed, palette: palette)
        let normalizedAgyPath: String?
        if let rawAgy = agyPath {
            normalizedAgyPath = ToolLexicalPath.normalize(rawAgy, rejectParentTraversal: true)
        } else {
            normalizedAgyPath = nil
        }

        return ToolProfileEntry(
            id: id,
            provider: provider,
            name: name,
            label: label,
            accent: chosenAccent,
            enabled: true,
            autoDiscovered: false,
            notify: true,
            pollMinutes: pollMinutes ?? provider.capabilities.defaultPollMinutes,
            position: .end,
            folder: normalizedFolder,
            agyPath: normalizedAgyPath,
            probeConsent: probeConsent,
            iconHidden: true,
            menuBar: false
        )
    }

    private static func probeNonSymlinkDirectory(at rawPath: String) -> String? {
        guard let normalized = ToolLexicalPath.normalize(rawPath, rejectParentTraversal: true) else {
            return nil
        }
        var lSt = Darwin.stat()
        guard Darwin.lstat(normalized, &lSt) == 0,
              (lSt.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }
        let fd = Darwin.open(normalized, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }
        var fSt = Darwin.stat()
        guard Darwin.fstat(fd, &fSt) == 0,
              (fSt.st_mode & S_IFMT) == S_IFDIR else {
            return nil
        }
        return normalized
    }

    private static func probeExecutableBinary(at rawPath: String) -> String? {
        guard let normalized = ToolLexicalPath.normalize(rawPath, rejectParentTraversal: true) else {
            return nil
        }
        // CLI binaries (e.g. Homebrew/npm shims) may legitimately be symlinks to regular executables.
        var st = Darwin.stat()
        guard Darwin.fstatat(AT_FDCWD, normalized, &st, 0) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              Darwin.access(normalized, X_OK) == 0 else {
            return nil
        }
        return normalized
    }
}

// MARK: - 4. actor ToolProfileCollector

/// Result returned by an injectable probe/collection runner closure.
struct ToolCollectionOutcome: Equatable, Sendable {
    var state: String
    var limits: [ToolLimitWindow]
    var creditsRemaining: Double?
    var creditsCurrency: String?
    var problem: String?
    /// Non-empty trimmed seat key updates `cachedSeatKey` on both the status record and `tools.json`.
    var seatKey: String?
    /// Optional explicit observation timestamp; defaults to the collector's injected clock when `nil`.
    var collectedAt: Date?
    var extraFields: [String: ToolJSONValue]

    init(
        state: String,
        limits: [ToolLimitWindow] = [],
        creditsRemaining: Double? = nil,
        creditsCurrency: String? = nil,
        problem: String? = nil,
        seatKey: String? = nil,
        collectedAt: Date? = nil,
        extraFields: [String: ToolJSONValue] = [:]
    ) {
        self.state = state
        self.limits = limits
        self.creditsRemaining = creditsRemaining
        self.creditsCurrency = creditsCurrency
        self.problem = problem
        self.seatKey = seatKey
        self.collectedAt = collectedAt
        self.extraFields = extraFields
    }

    static func ok(
        limits: [ToolLimitWindow],
        creditsRemaining: Double? = nil,
        creditsCurrency: String? = nil,
        seatKey: String? = nil,
        collectedAt: Date? = nil
    ) -> ToolCollectionOutcome {
        ToolCollectionOutcome(
            state: "ok",
            limits: limits,
            creditsRemaining: creditsRemaining,
            creditsCurrency: creditsCurrency,
            problem: nil,
            seatKey: seatKey,
            collectedAt: collectedAt
        )
    }

    static func failure(
        state: String = "error",
        problem: String,
        seatKey: String? = nil,
        collectedAt: Date? = nil
    ) -> ToolCollectionOutcome {
        ToolCollectionOutcome(
            state: state,
            limits: [],
            problem: problem,
            seatKey: seatKey,
            collectedAt: collectedAt
        )
    }
}

/// Outcome of a single collector invocation.
enum ToolCollectionResult: Equatable, Sendable {
    case collected(ToolStatusRecord)
    case denied(profileID: String, reason: ToolCollectionGate)
    case notDue(profileID: String, nextDueDate: Date)
    case skippedClosed(profileID: String)
    case profileRemoved(profileID: String)
    case storeFailed(profileID: String, message: String)
}

/// Off-main serialized collector for non-Claude tool profiles.
///
/// Concurrency & durability guarantees:
/// - Strict FIFO serialization across `await runner(profile)` suspension points (no overlapping runs).
/// - Enforces `ToolCollectionGate` before invoking `runner`.
/// - `close() async` flips `closed = true`, rejects waiting/new runs, awaits any single in-flight
///   runner to complete, aborts persistence before writing if closed while in flight, and guarantees
///   zero writes to `ToolProfilesStore` after `close()` returns.
/// - Non-reentrant `ToolProfilesStore` calls: writes status via `saveStatus(_:)` (`0600`), then
///   separately updates `cachedSeatKey` via `edit(_:)` only when a non-empty `seatKey` is returned,
///   preserving concurrent edits to user preferences and other fields in `tools.json`.
actor ToolProfileCollector {
    typealias Runner = @Sendable (ToolProfileEntry) async -> ToolCollectionOutcome
    typealias Clock = @Sendable () -> Date

    private let store: ToolProfilesStore
    private let schedule: ToolCollectionSchedule
    private let clock: Clock
    private let runner: Runner

    private var closed = false
    private var isRunning = false
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        store: ToolProfilesStore,
        schedule: ToolCollectionSchedule = ToolCollectionSchedule(),
        clock: @escaping Clock = { Date() },
        runner: @escaping Runner
    ) {
        self.store = store
        self.schedule = schedule
        self.clock = clock
        self.runner = runner
    }

    var isClosed: Bool { closed }

    /// Closes the collector: prevents new runs, cancels queued waiters, awaits any in-flight
    /// collection, and guarantees zero writes to `ToolProfilesStore` after returning.
    func close() async {
        closed = true
        let pending = waiters
        waiters.removeAll()
        for cont in pending {
            cont.resume(returning: false)
        }
        if isRunning {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                closeWaiters.append(cont)
            }
        }
    }

    /// Collects one profile (enforcing `ToolCollectionGate` and serialization).
    ///
    /// When `force` is `false`, skips invoking `runner` if the profile is not yet due according to
    /// `schedule` and the on-disk `ToolStatusRecord.updatedAt`.
    func collect(profile: ToolProfileEntry, force: Bool = true) async -> ToolCollectionResult {
        if closed {
            return .skippedClosed(profileID: profile.id)
        }
        let gate = ToolCollectionGate.evaluate(profile)
        guard gate.isAllowed else {
            return .denied(profileID: profile.id, reason: gate)
        }

        guard await acquireTurn() else {
            return .skippedClosed(profileID: profile.id)
        }
        defer { releaseTurn() }

        return await performSerializedCollect(profile: profile, force: force)
    }

    /// Loads `tools.json` and collects every gate-allowed profile that is currently due.
    func collectDue() async -> [ToolCollectionResult] {
        if closed { return [] }

        let doc: ToolProfilesDocument
        do {
            doc = try store.load()
        } catch {
            return [.storeFailed(profileID: "", message: "\(error)")]
        }

        let profileIDs = doc.profiles.map(\.id)
        var results: [ToolCollectionResult] = []
        for id in profileIDs {
            if closed {
                results.append(.skippedClosed(profileID: id))
                break
            }
            let latestDoc: ToolProfilesDocument
            do {
                latestDoc = try store.load()
            } catch {
                results.append(.storeFailed(profileID: id, message: "\(error)"))
                continue
            }
            guard let profile = latestDoc.profiles.first(where: { $0.id == id }) else {
                results.append(.profileRemoved(profileID: id))
                continue
            }
            let gate = ToolCollectionGate.evaluate(profile)
            guard gate.isAllowed else {
                results.append(.denied(profileID: profile.id, reason: gate))
                continue
            }
            let result = await collect(profile: profile, force: false)
            results.append(result)
        }
        return results
    }

    /// Computes the coalesced next due date across all gate-allowed profiles in `tools.json`.
    func nextDueDate() throws -> Date? {
        let doc = try store.load()
        var statuses: [String: ToolStatusRecord] = [:]
        for profile in doc.profiles {
            if let status = try? store.loadStatus(for: profile.id) {
                statuses[profile.id] = status
            }
        }
        return schedule.nextDueDate(for: doc.profiles, statuses: statuses, now: clock())
    }

    // MARK: Private serialization helpers

    private func acquireTurn() async -> Bool {
        if closed { return false }
        if !isRunning {
            isRunning = true
            return true
        }
        let granted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            waiters.append(cont)
        }
        if !granted {
            return false
        }
        // Baton was handed off (`isRunning == true`). If `close()` ran before this task resumed,
        // release the baton immediately so `close()` can drain cleanly.
        if closed {
            releaseTurn()
            return false
        }
        return true
    }

    private func releaseTurn() {
        if !closed, !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume(returning: true) // Baton handoff: `isRunning` stays `true`.
        } else {
            isRunning = false
            let pendingWaiters = waiters
            waiters.removeAll()
            for cont in pendingWaiters {
                cont.resume(returning: false)
            }
            let pendingClose = closeWaiters
            closeWaiters.removeAll()
            for cont in pendingClose {
                cont.resume()
            }
        }
    }

    private func performSerializedCollect(
        profile: ToolProfileEntry,
        force: Bool
    ) async -> ToolCollectionResult {
        if closed {
            return .skippedClosed(profileID: profile.id)
        }

        // Re-check due schedule inside the serialized turn when not forced.
        if !force {
            let now = clock()
            let existingUpdatedAt = (try? store.loadStatus(for: profile.id))?.updatedAt
            if !schedule.isDue(profile: profile, lastCollectedAt: existingUpdatedAt, now: now) {
                let next = schedule.nextDueDate(for: profile, lastCollectedAt: existingUpdatedAt, now: now) ?? now
                return .notDue(profileID: profile.id, nextDueDate: next)
            }
        }

        // Invoke the async runner off-main while holding the serialized execution turn.
        let outcome = await runner(profile)

        // Strict close() fence: if closed while runner was in flight, write NOTHING to the store.
        if closed {
            return .skippedClosed(profileID: profile.id)
        }

        let trimmedSeatKey = outcome.seatKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptySeatKey = (trimmedSeatKey?.isEmpty == false) ? trimmedSeatKey : nil

        let record = ToolStatusRecord(
            profileID: profile.id,
            provider: profile.provider,
            state: outcome.state,
            updatedAt: outcome.collectedAt ?? clock(),
            limits: outcome.limits,
            creditsRemaining: outcome.creditsRemaining,
            creditsCurrency: outcome.creditsCurrency,
            problem: outcome.problem,
            cachedSeatKey: nonEmptySeatKey ?? profile.cachedSeatKey,
            extraFields: outcome.extraFields
        )

        // Non-reentrant write 1: persist status snapshot (`0600` atomic, verifies profile membership).
        do {
            try store.saveStatus(record)
        } catch ToolStoreError.profileNotFound {
            return .profileRemoved(profileID: profile.id)
        } catch {
            return .storeFailed(profileID: profile.id, message: "\(error)")
        }

        // Non-reentrant write 2: update `cachedSeatKey` only when runner returned a non-empty seat key,
        // reloading the latest `tools.json` inside `store.edit` so concurrent user edits are preserved.
        if let seatKey = nonEmptySeatKey {
            if closed {
                return .skippedClosed(profileID: profile.id)
            }
            let needsEdit: Bool
            if let current = (try? store.load())?.profiles.first(where: { $0.id == profile.id }) {
                needsEdit = current.cachedSeatKey != seatKey
            } else {
                needsEdit = false
            }
            if needsEdit {
                do {
                    try store.edit { doc in
                        guard let idx = doc.profiles.firstIndex(where: { $0.id == profile.id }) else {
                            return
                        }
                        doc.profiles[idx].cachedSeatKey = seatKey
                    }
                } catch {
                    return .storeFailed(profileID: profile.id, message: "\(error)")
                }
            }
        }

        return .collected(record)
    }
}

// MARK: - 5. ToolAlertEvaluator

/// Threshold and recovery policy for tool profile alerts.
struct ToolAlertConfig: Equatable, Hashable, Sendable {
    var notifyPercent: Double
    var notifyBack: Bool

    init(notifyPercent: Double = 90.0, notifyBack: Bool = true) {
        self.notifyPercent = min(100.0, max(1.0, notifyPercent))
        self.notifyBack = notifyBack
    }
}

/// Stable per-slot tracking key `(profileID, groupID, windowKind)`.
struct ToolAlertSlotKey: Hashable, Codable, Sendable {
    let profileID: String
    let groupID: String
    let windowKind: ToolLimitWindowKind
}

/// Prior armed state across evaluations, tracked independently per `(profileID, groupID, windowKind)`.
struct ToolAlertState: Equatable, Codable, Sendable {
    var armedSlots: Set<ToolAlertSlotKey>

    init(armedSlots: Set<ToolAlertSlotKey> = []) {
        self.armedSlots = armedSlots
    }
}

/// Kind of alert transition emitted by `ToolAlertEvaluator`.
enum ToolAlertKind: String, Equatable, Hashable, Sendable {
    case thresholdCrossed
    case recovered
}

/// One group- and window-tagged alert transition event.
struct ToolAlertEvent: Equatable, Hashable, Sendable {
    let profileID: String
    let profileName: String
    let provider: ProviderKind
    let groupID: String
    let groupLabel: String
    let windowKind: ToolLimitWindowKind
    let kind: ToolAlertKind
    let usedPercent: Double
    let thresholdPercent: Double
    let resetsAt: Date?
}

/// Complete pure result of evaluating alerts and compact projection for a tool profile.
struct ToolAlertEvaluation: Equatable, Sendable {
    let events: [ToolAlertEvent]
    let nextState: ToolAlertState
    let visibleGroups: [String]
    let effectiveHiddenGroups: [String]
    let compactLimits: CompactLimitPair
}

/// Pure, group-aware alert and compact 2-slot projection evaluator.
enum ToolAlertEvaluator {
    /// Normalizes hidden groups with an all-hidden fail-safe guard:
    /// if `requestedHiddenGroups` would hide every known/present group, returns `[]` (retains all groups).
    static func effectiveHiddenGroups(
        requestedHiddenGroups: [String],
        presentGroups: [String],
        knownGroups: [String] = []
    ) -> Set<String> {
        let requested = Set(requestedHiddenGroups.filter { !$0.isEmpty })
        guard !requested.isEmpty else { return [] }
        let universe = Set(presentGroups).union(knownGroups)
        guard !universe.isEmpty else { return requested }
        if universe.isSubset(of: requested) {
            return []
        }
        return requested
    }

    /// Ordered distinct visible group IDs present in `windows` after applying the fail-safe hidden guard.
    static func visibleGroups(
        in windows: [ToolLimitWindow],
        hiddenGroups: [String],
        knownGroups: [String] = []
    ) -> [String] {
        let hidden = effectiveHiddenGroups(
            requestedHiddenGroups: hiddenGroups,
            presentGroups: windows.map(\.group),
            knownGroups: knownGroups
        )
        var seen = Set<String>()
        var result: [String] = []
        for window in windows {
            if !hidden.contains(window.group), seen.insert(window.group).inserted {
                result.append(window.group)
            }
        }
        return result
    }

    /// Human-readable label for a limit group ID (e.g. `"group:gemini"` -> `"Gemini"`).
    static func groupLabel(for groupID: String) -> String {
        switch groupID {
        case "all":
            return "All"
        case "group:gemini":
            return "Gemini"
        case "group:claude-gpt":
            return "Claude & GPT"
        default:
            let suffix: Substring
            if groupID.hasPrefix("group:") {
                suffix = groupID.dropFirst("group:".count)
            } else {
                suffix = Substring(groupID)
            }
            let words = suffix
                .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
                .map { token -> String in
                    let lower = token.lowercased()
                    if lower == "gpt" || lower == "ai" || lower == "cli" {
                        return lower.uppercased()
                    }
                    return lower.prefix(1).uppercased() + lower.dropFirst()
                }
            return words.isEmpty ? groupID : words.joined(separator: " ")
        }
    }

    /// Evaluates visible-group alerts and compact 2-slot projection for `profile`.
    ///
    /// - Returns `0` events when `!profile.enabled || !profile.notify` (preserving `priorState`).
    /// - Evaluates each visible `(groupID, windowKind)` independently.
    /// - Emits `.thresholdCrossed` on transition into `active && usedPercent >= notifyPercent`.
    /// - Emits `.recovered` when previously armed and now below `notifyPercent` (or inactive),
    ///   provided `config.notifyBack == true`; always disarms the slot on recovery.
    /// - Projects compact `(fiveHour, weekly)` limits using `CompactLimitProjector.project(_:mode:hiddenGroups:)`.
    static func evaluate(
        profile: ToolProfileEntry,
        windows: [ToolLimitWindow],
        config: ToolAlertConfig = ToolAlertConfig(),
        priorState: ToolAlertState = ToolAlertState()
    ) -> ToolAlertEvaluation {
        let hiddenSet = effectiveHiddenGroups(
            requestedHiddenGroups: profile.hiddenGroups,
            presentGroups: windows.map(\.group),
            knownGroups: profile.capabilities.knownGroupIDs
        )
        let sortedHidden = hiddenSet.sorted()
        let visibleGroupOrder = visibleGroups(
            in: windows,
            hiddenGroups: sortedHidden,
            knownGroups: profile.capabilities.knownGroupIDs
        )
        let compact = CompactLimitProjector.project(
            windows,
            mode: profile.compactProjection,
            hiddenGroups: sortedHidden
        )

        guard profile.enabled && profile.notify else {
            return ToolAlertEvaluation(
                events: [],
                nextState: priorState,
                visibleGroups: visibleGroupOrder,
                effectiveHiddenGroups: sortedHidden,
                compactLimits: compact
            )
        }

        // Deduplicate per visible (groupID, windowKind) keeping the highest-pressure window.
        var slotOrder: [ToolAlertSlotKey] = []
        var bestBySlot: [ToolAlertSlotKey: ToolLimitWindow] = [:]
        for window in windows where !hiddenSet.contains(window.group) {
            let key = ToolAlertSlotKey(
                profileID: profile.id,
                groupID: window.group,
                windowKind: window.kind
            )
            if let existing = bestBySlot[key] {
                if isMoreSevere(window, than: existing) {
                    bestBySlot[key] = window
                }
            } else {
                slotOrder.append(key)
                bestBySlot[key] = window
            }
        }

        var nextState = priorState
        var events: [ToolAlertEvent] = []

        for key in slotOrder {
            guard let window = bestBySlot[key] else { continue }
            let isAtOrAbove = window.active && window.usedPercent >= config.notifyPercent
            let wasArmed = nextState.armedSlots.contains(key)

            if isAtOrAbove {
                if !wasArmed {
                    nextState.armedSlots.insert(key)
                    events.append(
                        ToolAlertEvent(
                            profileID: profile.id,
                            profileName: profile.name,
                            provider: profile.provider,
                            groupID: window.group,
                            groupLabel: groupLabel(for: window.group),
                            windowKind: window.kind,
                            kind: .thresholdCrossed,
                            usedPercent: window.usedPercent,
                            thresholdPercent: config.notifyPercent,
                            resetsAt: window.resetsAt
                        )
                    )
                }
            } else if wasArmed {
                nextState.armedSlots.remove(key)
                if config.notifyBack {
                    events.append(
                        ToolAlertEvent(
                            profileID: profile.id,
                            profileName: profile.name,
                            provider: profile.provider,
                            groupID: window.group,
                            groupLabel: groupLabel(for: window.group),
                            windowKind: window.kind,
                            kind: .recovered,
                            usedPercent: window.usedPercent,
                            thresholdPercent: config.notifyPercent,
                            resetsAt: window.resetsAt
                        )
                    )
                }
            }
        }

        return ToolAlertEvaluation(
            events: events,
            nextState: nextState,
            visibleGroups: visibleGroupOrder,
            effectiveHiddenGroups: sortedHidden,
            compactLimits: compact
        )
    }

    private static func isMoreSevere(_ candidate: ToolLimitWindow, than current: ToolLimitWindow) -> Bool {
        if candidate.active != current.active { return candidate.active }
        return candidate.usedPercent > current.usedPercent
    }
}

// MARK: - 6. ToolTerminalLaunch

/// Fail-closed validation errors when building an explicit-click Codex Terminal launch.
enum ToolTerminalLaunchError: Error, Equatable, Hashable, Sendable {
    case unsupportedProvider(ProviderKind)
    case invalidPath(String)
    case directoryNotFound(String)
    case symlinkRejected(String)
    case notDirectory(String)
    case ownershipMismatch(expectedUID: uid_t, actualUID: uid_t)
    case ioError(Int32)
}

/// Safe explicit-click Codex Terminal launch specification with explicit `executablePath`,
/// structured `arguments` array, and env-passed `CODEX_HOME` (zero raw shell-string interpolation).
struct ToolTerminalLaunch: Equatable, Hashable, Sendable {
    static let defaultExecutablePath = "/usr/bin/open"
    static let defaultTerminalApp = "Terminal"

    let executablePath: String
    let arguments: [String]
    let environment: [String: String]
    let validatedCodexHome: String

    /// Builds a validated Terminal launch plan for `profile`.
    static func build(
        for profile: ToolProfileEntry,
        expectedUID: uid_t = Darwin.geteuid()
    ) throws -> ToolTerminalLaunch {
        try build(
            provider: profile.provider,
            codexHome: profile.folder,
            expectedUID: expectedUID
        )
    }

    /// Validates `provider.capabilities.supportsTerminalLaunch` and `codexHome` fail-closed:
    /// - Pure UTF-8 lexical normalization rejecting `..` traversal, relative paths, and NUL bytes.
    /// - `Darwin.lstat` rejecting symlinks, missing directories, and non-directories.
    /// - `Darwin.open(..., O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` + `Darwin.fstat`
    ///   verifying `S_IFDIR` and `st_uid == expectedUID`.
    /// - Emits explicit `executablePath`, `arguments`, and `environment: ["CODEX_HOME": validatedPath]`
    ///   with zero shell-string interpolation.
    static func build(
        provider: ProviderKind,
        codexHome: String,
        expectedUID: uid_t = Darwin.geteuid()
    ) throws -> ToolTerminalLaunch {
        guard provider.capabilities.supportsTerminalLaunch else {
            throw ToolTerminalLaunchError.unsupportedProvider(provider)
        }
        guard let normalized = ToolLexicalPath.normalize(codexHome, rejectParentTraversal: true) else {
            throw ToolTerminalLaunchError.invalidPath(codexHome)
        }

        var lSt = Darwin.stat()
        if Darwin.lstat(normalized, &lSt) != 0 {
            let code = Darwin.errno
            if code == ENOENT { throw ToolTerminalLaunchError.directoryNotFound(normalized) }
            if code == ENOTDIR { throw ToolTerminalLaunchError.notDirectory(normalized) }
            throw ToolTerminalLaunchError.ioError(code)
        }
        let lType = lSt.st_mode & S_IFMT
        if lType == S_IFLNK { throw ToolTerminalLaunchError.symlinkRejected(normalized) }
        if lType != S_IFDIR { throw ToolTerminalLaunchError.notDirectory(normalized) }

        let fd = Darwin.open(normalized, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let code = Darwin.errno
            if code == ELOOP { throw ToolTerminalLaunchError.symlinkRejected(normalized) }
            if code == ENOENT { throw ToolTerminalLaunchError.directoryNotFound(normalized) }
            if code == ENOTDIR { throw ToolTerminalLaunchError.notDirectory(normalized) }
            throw ToolTerminalLaunchError.ioError(code)
        }
        defer { _ = Darwin.close(fd) }

        var fSt = Darwin.stat()
        guard Darwin.fstat(fd, &fSt) == 0 else {
            throw ToolTerminalLaunchError.ioError(Darwin.errno)
        }
        guard (fSt.st_mode & S_IFMT) == S_IFDIR else {
            throw ToolTerminalLaunchError.notDirectory(normalized)
        }
        guard fSt.st_uid == expectedUID else {
            throw ToolTerminalLaunchError.ownershipMismatch(expectedUID: expectedUID, actualUID: fSt.st_uid)
        }

        return ToolTerminalLaunch(
            executablePath: Self.defaultExecutablePath,
            arguments: ["-a", Self.defaultTerminalApp, normalized],
            environment: ["CODEX_HOME": normalized],
            validatedCodexHome: normalized
        )
    }
}
