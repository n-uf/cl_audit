// ToolCollector: collection, migration, alerts and Terminal launch for non-Claude tool profiles in cl_audit.
//
// Components:
// - ToolLexicalPath: pure UTF-8 lexical path normalization (never Foundation's own path standardizing).
// - ToolDirectorySecurity: the one way a folder is trusted: every path component walked without following
//   links, then ownership and mode checked on the opened descriptor.
// - ToolCollectionGate: single execution gate enforcing enabled + supportsProbing + opt-in consent.
// - ToolCollectionSchedule: cadence scheduler over attempt times, with provider poll bounds and 5 s
//   clock-skew tolerance.
// - ToolMigrationPlanner: idempotent passive migration from legacy preferences into tools.json (never over an
//   unreadable one), stat-only Codex detection, accent auto-pick, and canonical (provider, folder) deduplication.
// - ToolProfileCollector: off-main serialized actor with a runner deadline, cancellation, a bounded close()
//   drain, and ToolProfilesStore writes that preserve concurrent user edits.
// - ToolAlertEvaluator: group-aware alerts (one per reset window, with hysteresis) and compact 2-slot
//   projection with an all-hidden guard.
// - ToolTerminalLaunch: fail-closed explicit-click Codex Terminal launch through an owner-only .command script.
//
// Strictly Foundation + Darwin only (no UI frameworks, no networking, no Data hashing, no unsafe isolation
// opt-outs). All POSIX calls are explicitly qualified with `Darwin.`.

import Darwin
import Foundation

// MARK: - Pure UTF-8 Lexical Path Normalization

/// Pure UTF-8 lexical path helper that never delegates to Foundation's path standardizing
/// (which resolves symlinks when `..` is present).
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

    /// `true` when `text` holds an ASCII control byte (`0x00...0x1F` or `0x7F`), which has no place in a
    /// path that is written into a script.
    static func containsControlBytes(_ text: String) -> Bool {
        text.utf8.contains { $0 < 0x20 || $0 == 0x7F }
    }
}

// MARK: - Directory Security

/// Why a folder is not trusted.
enum ToolDirectorySecurityError: Error, Equatable, Hashable, Sendable {
    case invalidPath
    case notFound
    case symlinkRejected(String)
    case notDirectory(String)
    case ownershipMismatch(expectedUID: uid_t, actualUID: uid_t)
    case insecurePermissions(path: String, mode: mode_t)
    /// A failed system call. `ESTALE`: the path named another folder by the time it was opened.
    case ioError(Int32)
}

/// Opens folders without following a symlink anywhere in their path, and trusts only those the expected
/// user owns and nobody else can write to.
enum ToolDirectorySecurity {
    /// Mode bits that let anyone but the owner write.
    static let foreignWriteBits: mode_t = 0o022

    /// Opens `rawPath` as a verified directory. The caller closes `fd`.
    ///
    /// - The path is normalized lexically; relative paths, NUL bytes and `..` are refused.
    /// - Every component from `/` down is checked with `fstatat(AT_SYMLINK_NOFOLLOW)`, opened relative to its
    ///   parent with `O_NOFOLLOW`, and must still be the same directory (`st_dev`, `st_ino`) once opened.
    /// - The folders above the final one are opened for search only: passing through them needs no right to
    ///   list them, which a `0711` parent or a sandbox rule may withhold.
    /// - The final directory must be owned by `expectedUID`, without group or world write, and the full path
    ///   must still lead to it.
    static func openVerifiedOwnedDirectory(
        at rawPath: String,
        expectedUID: uid_t = Darwin.geteuid()
    ) throws(ToolDirectorySecurityError) -> (fd: Int32, normalizedPath: String, stat: Darwin.stat) {
        guard let normalized = ToolLexicalPath.normalize(rawPath, rejectParentTraversal: true) else {
            throw .invalidPath
        }

        // Split by bytes: a "/" followed by a combining mark is one Character, but still a separator.
        let segments = normalized.utf8.split(separator: 0x2F)
        let rootAccess = segments.isEmpty ? O_RDONLY | O_DIRECTORY : Darwin.O_SEARCH
        var curFD = Darwin.open("/", rootAccess | O_CLOEXEC)
        guard curFD >= 0 else { throw .ioError(Darwin.errno) }
        var handedOver = false
        defer { if !handedOver { _ = Darwin.close(curFD) } }

        var finalFSt = Darwin.stat()
        guard Darwin.fstat(curFD, &finalFSt) == 0 else { throw .ioError(Darwin.errno) }

        var walked = ""
        for (index, segment) in segments.enumerated() {
            let name = String(decoding: segment, as: UTF8.self)
            walked += "/" + name
            let next = try openDirectoryComponent(
                parentFD: curFD, name: name, displayPath: walked, traverseOnly: index < segments.count - 1)
            _ = Darwin.close(curFD)
            curFD = next.fd
            finalFSt = next.stat
        }

        try requireOwnedAndUnshared(finalFSt, path: normalized, expectedUID: expectedUID)

        var finalLSt = Darwin.stat()
        guard Darwin.lstat(normalized, &finalLSt) == 0 else { throw .ioError(Darwin.errno) }
        guard isSameFile(finalLSt, finalFSt) else { throw .ioError(ESTALE) }

        handedOver = true
        return (fd: curFD, normalizedPath: normalized, stat: finalFSt)
    }

    /// Opens the directory `name` directly inside `parentFD`, never through a symlink, and proves that what was
    /// opened is what was checked. The caller closes `fd`. With `traverseOnly`, `fd` is good for opening and
    /// checking what is inside, not for listing it.
    static func openDirectoryComponent(
        parentFD: Int32,
        name: String,
        displayPath: String,
        traverseOnly: Bool = false
    ) throws(ToolDirectorySecurityError) -> (fd: Int32, stat: Darwin.stat) {
        var segLSt = Darwin.stat()
        if Darwin.fstatat(parentFD, name, &segLSt, AT_SYMLINK_NOFOLLOW) != 0 {
            throw failure(Darwin.errno, path: displayPath)
        }
        let type = segLSt.st_mode & S_IFMT
        if type == S_IFLNK { throw .symlinkRejected(displayPath) }
        if type != S_IFDIR { throw .notDirectory(displayPath) }

        let access = traverseOnly ? Darwin.O_SEARCH : O_RDONLY | O_DIRECTORY
        let fd = Darwin.openat(parentFD, name, access | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { throw failure(Darwin.errno, path: displayPath) }

        var segFSt = Darwin.stat()
        if Darwin.fstat(fd, &segFSt) != 0 {
            let code = Darwin.errno
            _ = Darwin.close(fd)
            throw .ioError(code)
        }
        guard (segFSt.st_mode & S_IFMT) == S_IFDIR else {
            _ = Darwin.close(fd)
            throw .notDirectory(displayPath)
        }
        guard isSameFile(segLSt, segFSt) else {
            _ = Darwin.close(fd)
            throw .ioError(ESTALE)
        }
        return (fd: fd, stat: segFSt)
    }

    /// Refuses anything `expectedUID` doesn't own or that its group or others can write to.
    static func requireOwnedAndUnshared(
        _ st: Darwin.stat,
        path: String,
        expectedUID: uid_t
    ) throws(ToolDirectorySecurityError) {
        guard st.st_uid == expectedUID else {
            throw .ownershipMismatch(expectedUID: expectedUID, actualUID: st.st_uid)
        }
        guard (st.st_mode & foreignWriteBits) == 0 else {
            throw .insecurePermissions(path: path, mode: st.st_mode & 0o7777)
        }
    }

    static func isSameFile(_ a: Darwin.stat, _ b: Darwin.stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    private static func failure(_ code: Int32, path: String) -> ToolDirectorySecurityError {
        switch code {
        case ENOENT: return .notFound
        case ELOOP: return .symlinkRejected(path)
        case ENOTDIR: return .notDirectory(path)
        default: return .ioError(code)
        }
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

/// When a profile was last tried, kept in `ToolStatusRecord.extraFields["lastAttemptAt"]` as an ISO-8601 string
/// with fractional seconds. `ToolStatusRecord.updatedAt` is another thing: when the reading was observed, which
/// can be hours before the attempt that found it.
enum ToolAttemptTimestamp {
    static let fieldName = "lastAttemptAt"

    static func encode(_ date: Date) -> String {
        formatter(fractionalSeconds: true).string(from: date)
    }

    static func decode(_ text: String) -> Date? {
        formatter(fractionalSeconds: true).date(from: text) ?? formatter(fractionalSeconds: false).date(from: text)
    }

    /// The attempt time `record` carries. Only a record without the field at all (written before it existed) falls
    /// back to `updatedAt`; a malformed one gives `nil`, so the profile is due and the next attempt repairs it.
    static func lastAttempt(in record: ToolStatusRecord) -> Date? {
        guard let raw = record.extraFields[fieldName] else { return record.updatedAt }
        guard case .string(let text) = raw else { return nil }
        return decode(text)
    }

    private static func formatter(fractionalSeconds: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractionalSeconds ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter
    }
}

/// Pure cadence scheduler for non-Claude tool profiles, strictly from the time of the last attempt (whether it
/// succeeded or not), never from the age of the reading: an old reading must not make a profile due again at once.
///
/// Clock-skew contract (`maxClockSkew = 5.0` s):
/// - `lastAttemptAt == nil`: immediately due (`isDue == true`, `nextDueDate == now`).
/// - `lastAttemptAt > now + maxClockSkew`: timestamp is beyond the benign future skew window
///   (e.g. clock stepped backwards or corrupt future metadata); treated as immediately due so
///   collection self-heals instead of stalling indefinitely.
/// - `now < lastAttemptAt <= now + maxClockSkew`: within benign clock skew; treated as fresh
///   (`isDue == false`) with next due date `lastAttemptAt + pollInterval`.
/// - `lastAttemptAt <= now`: due iff `now >= lastAttemptAt + pollInterval` (exact boundary due).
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
    func isDue(profile: ToolProfileEntry, lastAttemptAt: Date?, now: Date) -> Bool {
        guard ToolCollectionGate.evaluate(profile).isAllowed else {
            return false
        }
        guard let lastAttemptAt else {
            return true
        }
        // Future timestamp beyond skew tolerance -> treat as due immediately to self-heal.
        if lastAttemptAt > now.addingTimeInterval(maxClockSkew) {
            return true
        }
        // Within future clock skew -> not due yet.
        if lastAttemptAt > now {
            return false
        }
        let dueDate = lastAttemptAt.addingTimeInterval(pollInterval(for: profile))
        return now >= dueDate
    }

    /// Earliest date at or after `now` when `profile` is due, or `nil` if gated.
    func nextDueDate(for profile: ToolProfileEntry, lastAttemptAt: Date?, now: Date) -> Date? {
        guard ToolCollectionGate.evaluate(profile).isAllowed else {
            return nil
        }
        guard let lastAttemptAt else {
            return now
        }
        if lastAttemptAt > now.addingTimeInterval(maxClockSkew) {
            return now
        }
        let dueDate = lastAttemptAt.addingTimeInterval(pollInterval(for: profile))
        return dueDate <= now ? now : dueDate
    }

    /// Coalesced earliest due date across all gate-allowed profiles, or `nil` if none are eligible.
    func nextDueDate(
        for profiles: [ToolProfileEntry],
        lastAttempts: [String: Date],
        now: Date
    ) -> Date? {
        profiles.compactMap { nextDueDate(for: $0, lastAttemptAt: lastAttempts[$0.id], now: now) }.min()
    }

    /// The same, from the attempt times the status records carry (`ToolAttemptTimestamp`).
    func nextDueDate(
        for profiles: [ToolProfileEntry],
        statuses: [String: ToolStatusRecord],
        now: Date
    ) -> Date? {
        nextDueDate(
            for: profiles,
            lastAttempts: statuses.compactMapValues { ToolAttemptTimestamp.lastAttempt(in: $0) },
            now: now
        )
    }

    /// Returns gate-allowed profiles that are currently due at `now`, preserving input order.
    func dueProfiles(
        from profiles: [ToolProfileEntry],
        statuses: [String: ToolStatusRecord],
        now: Date
    ) -> [ToolProfileEntry] {
        profiles.filter { profile in
            isDue(profile: profile, lastAttemptAt: statuses[profile.id].flatMap { ToolAttemptTimestamp.lastAttempt(in: $0) }, now: now)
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
    case ownershipMismatch(expectedUID: uid_t, actualUID: uid_t)
    case insecurePermissions(path: String, mode: mode_t)
    case ioError(Int32)

    init(_ error: ToolDirectorySecurityError) {
        switch error {
        case .invalidPath: self = .invalidPath
        case .notFound: self = .notFound
        case .symlinkRejected(let path): self = .symlinkRejected(path)
        case .notDirectory(let path): self = .notDirectory(path)
        case .ownershipMismatch(let expected, let actual): self = .ownershipMismatch(expectedUID: expected, actualUID: actual)
        case .insecurePermissions(let path, let mode): self = .insecurePermissions(path: path, mode: mode)
        case .ioError(let code): self = .ioError(code)
        }
    }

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

/// What is on disk where `tools.json` belongs. A file that is there but can't be read is never "missing":
/// migration would write over the user's profiles.
enum ToolProfilesFileState: Equatable, Sendable {
    case missing
    case present(ToolProfilesDocument)
    case unreadable(String)
}

/// Inputs for one-time passive migration into `tools.json`.
struct ToolMigrationInput: Equatable, Sendable {
    /// Default profile identity accents in hue order (excluding plain red/green usage-level colors).
    static let defaultAccentPalette: [String] = [
        "orange", "yellow", "lime", "teal", "cyan", "blue", "indigo", "purple", "fuchsia", "pink"
    ]

    /// State of `tools.json` (`ToolMigrationPlanner.inspectStoreFileState`); only `.missing` lets migration create it.
    var fileState: ToolProfilesFileState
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
        fileState: ToolProfilesFileState = .missing,
        codexFolder: String? = nil,
        antigravityFolder: String? = nil,
        antigravityBinaryCandidates: [String] = [],
        legacyAntigravityPreference: String? = nil,
        dismissedDefaults: [String] = [],
        usedAccents: [String] = [],
        accentPalette: [String] = ToolMigrationInput.defaultAccentPalette
    ) {
        self.fileState = fileState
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
    /// `tools.json` is there but can't be read (the reason inside); nothing may be written over it.
    case unreadableExistingFile(String)
}

/// Validation failures when adding a manual non-Claude profile (`+ Add profile`).
enum ManualProfileValidationError: Error, Equatable, Hashable, Sendable {
    case invalidProvider(ProviderKind)
    case invalidID(String)
    case duplicateID(String)
    case invalidFolder(String)
    case invalidAgyPath(String)
    case duplicateProfile(provider: ProviderKind, canonicalFolder: String)
}

/// Pure, idempotent planner for one-time passive migration into `tools.json`, passive folder probing,
/// accent auto-selection, and canonical `(provider, folder)` deduplication.
enum ToolMigrationPlanner {
    /// The accents a new profile's color is picked from (`ToolMigrationInput.defaultAccentPalette`).
    static let defaultAccentPalette = ToolMigrationInput.defaultAccentPalette

    /// The HOME of an Antigravity profile's folder: what holds `.gemini/antigravity-cli` or `.gemini`, or the folder
    /// itself. `agy` is run with it, so two folders of one home are one account.
    static func antigravityHome(_ folder: String) -> String {
        for tail in ["/.gemini/antigravity-cli", "/.gemini"] where folder.hasSuffix(tail) { return String(folder.dropLast(tail.count)) }
        return folder
    }

    /// Stat-only passive Codex folder probe.
    ///
    /// Verification steps:
    /// 1. `ToolDirectorySecurity.openVerifiedOwnedDirectory` on the folder: no symlink in any path component,
    ///    owned by `expectedUID`, not writable by group or others.
    /// 2. `sessions` inside it, held to the same rules relative to the opened folder.
    /// 3. `auth.json` inside it: `Darwin.fstatat(..., AT_SYMLINK_NOFOLLOW)` alone, verifying a real regular file
    ///    under the same ownership and mode rules. It is **never** opened or read, so a `000`-mode `auth.json`
    ///    detects cleanly.
    static func probeCodexFolder(at rawPath: String, expectedUID: uid_t = Darwin.geteuid()) -> CodexFolderProbe {
        do {
            let root = try ToolDirectorySecurity.openVerifiedOwnedDirectory(at: rawPath, expectedUID: expectedUID)
            defer { _ = Darwin.close(root.fd) }

            guard let sessionsPath = ToolLexicalPath.joinSingleComponent(root.normalizedPath, child: "sessions"),
                  let authPath = ToolLexicalPath.joinSingleComponent(root.normalizedPath, child: "auth.json") else {
                return .invalidPath
            }

            let sessions = try ToolDirectorySecurity.openDirectoryComponent(
                parentFD: root.fd,
                name: "sessions",
                displayPath: sessionsPath
            )
            _ = Darwin.close(sessions.fd)
            try ToolDirectorySecurity.requireOwnedAndUnshared(sessions.stat, path: sessionsPath, expectedUID: expectedUID)

            var authSt = Darwin.stat()
            if Darwin.fstatat(root.fd, "auth.json", &authSt, AT_SYMLINK_NOFOLLOW) != 0 {
                let code = Darwin.errno
                return code == ENOENT ? .notFound : .ioError(code)
            }
            let authType = authSt.st_mode & S_IFMT
            if authType == S_IFLNK { return .symlinkRejected(authPath) }
            if authType != S_IFREG { return .notRegularFile(authPath) }
            try ToolDirectorySecurity.requireOwnedAndUnshared(authSt, path: authPath, expectedUID: expectedUID)

            return .detected(folder: root.normalizedPath)
        } catch {
            return CodexFolderProbe(error)
        }
    }

    /// Passively checks whether a verified Antigravity directory (`ToolDirectorySecurity`) and a trusted
    /// executable `agy` binary are present on disk. Never launches `agy`.
    static func probeAntigravityInstall(
        folder: String?,
        binaryCandidates: [String],
        expectedUID: uid_t = Darwin.geteuid()
    ) -> (folder: String, agyPath: String)? {
        guard let rawFolder = folder,
              let verified = try? ToolDirectorySecurity.openVerifiedOwnedDirectory(at: rawFolder, expectedUID: expectedUID) else {
            return nil
        }
        _ = Darwin.close(verified.fd)
        for candidate in binaryCandidates {
            if let normalizedBinary = probeExecutableBinary(at: candidate, expectedUID: expectedUID) {
                return (folder: verified.normalizedPath, agyPath: normalizedBinary)
            }
        }
        return nil
    }

    /// Tells a `tools.json` that isn't there yet from one that is there but can't be used. Only a plain "no such
    /// file" in a real folder counts as missing.
    static func inspectStoreFileState(at store: ToolProfilesStore) -> ToolProfilesFileState {
        // A symlink in the folder's place (dangling ones too) would make the file look missing.
        var baseSt = Darwin.stat()
        if Darwin.lstat(store.baseFolder.path, &baseSt) != 0 {
            let code = Darwin.errno
            return code == ENOENT ? .missing : .unreadable("lstat failed: \(String(cString: Darwin.strerror(code)))")
        }
        guard (baseSt.st_mode & S_IFMT) == S_IFDIR else {
            return .unreadable("the folder of tools.json is not a real folder")
        }

        var st = Darwin.stat()
        if Darwin.lstat(store.toolsURL.path, &st) != 0 {
            let code = Darwin.errno
            return code == ENOENT ? .missing : .unreadable("lstat failed: \(String(cString: Darwin.strerror(code)))")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            return .unreadable("tools.json is not a regular file")
        }
        do {
            return .present(try store.load())
        } catch {
            return .unreadable("\(error)")
        }
    }

    /// Plans one-time passive migration into `tools.json`.
    ///
    /// - `.present`: returns `.alreadyMigrated` immediately with zero changes.
    /// - `.unreadable`: returns `.unreadableExistingFile`, never a document to write.
    /// - Seeds Codex when `probeCodexFolder` detects a valid folder and `"codex"` is not dismissed.
    /// - Maps legacy Antigravity preference (`"shown"` | `"hidden"` | `nil`) with passive folder/binary checks.
    static func plan(_ input: ToolMigrationInput) -> ToolMigrationPlan {
        switch input.fileState {
        case .missing: break
        case .present: return .alreadyMigrated
        case .unreadable(let reason): return .unreadableExistingFile(reason)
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
    /// - An ID that is safe as a status file name and not taken. Compared without case: two IDs that differ only
    ///   in case would share one status file on a case-insensitive volume.
    /// - Pure UTF-8 lexically normalized absolute folder with zero `..` traversal.
    /// - Canonical `(provider, folder)` uniqueness across `existingProfiles`.
    /// - A given `agyPath` is held to the same path rules; a bad one throws instead of being dropped.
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
        guard ToolProfilesStore.isValidStatusID(id) else {
            throw ManualProfileValidationError.invalidID(id)
        }
        guard !existingProfiles.contains(where: { $0.id.lowercased() == id.lowercased() }) else {
            throw ManualProfileValidationError.duplicateID(id)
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
            guard let normalized = ToolLexicalPath.normalize(rawAgy, rejectParentTraversal: true) else {
                throw ManualProfileValidationError.invalidAgyPath(rawAgy)
            }
            normalizedAgyPath = normalized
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

    /// The normalized path of a CLI binary that root or `expectedUID` owns, nobody else can write to, and this
    /// process may run; `nil` for anything else. Never runs it.
    static func probeExecutableBinary(at rawPath: String, expectedUID: uid_t = Darwin.geteuid()) -> String? {
        guard let normalized = ToolLexicalPath.normalize(rawPath, rejectParentTraversal: true) else {
            return nil
        }
        // CLI binaries (e.g. Homebrew/npm shims) may legitimately be symlinks to regular executables, so the
        // checks are on the file the link leads to.
        var st = Darwin.stat()
        guard Darwin.fstatat(AT_FDCWD, normalized, &st, 0) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == 0 || st.st_uid == expectedUID,
              (st.st_mode & ToolDirectorySecurity.foreignWriteBits) == 0,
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
    /// Optional explicit observation timestamp of a successful reading; defaults to the attempt time when `nil`.
    /// It never affects when the profile is due again.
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
    /// The calling task was cancelled; nothing was written.
    case cancelled(profileID: String)
    /// The runner didn't finish in time and was cancelled; the attempt is recorded as a failure.
    case timedOut(profileID: String)
    case storeFailed(profileID: String, message: String)
}

/// Off-main serialized collector for non-Claude tool profiles.
///
/// Concurrency & durability guarantees:
/// - Strict FIFO turns: one collection at a time, from the profile's reload to its last write.
/// - The profile is reloaded from `tools.json` and `ToolCollectionGate` asked again once the turn has come, so
///   consent, a folder or an interval changed while waiting counts.
/// - The runner has a deadline (`runnerTimeout`). One that is late is cancelled and left behind, so it can't hold
///   up the other profiles; whatever it returns later is dropped.
/// - Cancelling the calling task gives up its place in the queue, or cancels its runner.
/// - `close()` turns every waiting and new call away, cancels the runner in flight, and waits for that turn to
///   end. A runner that ignores its cancellation is waited for `cancellationGrace` seconds, no longer. Nothing is
///   written to `ToolProfilesStore` after `close()` returned.
/// - Store calls block on file locks and disk syncs, so they run on a private serial queue, never on Swift's
///   cooperative threads. Status goes through `saveStatus(_:)` (`0600`), then `cachedSeatKey` through `edit(_:)`,
///   only when a non-empty `seatKey` came back, preserving concurrent edits to `tools.json`.
actor ToolProfileCollector {
    typealias Runner = @Sendable (ToolProfileEntry) async -> ToolCollectionOutcome
    typealias Clock = @Sendable () -> Date

    static let defaultMinForcedGap: TimeInterval = 10.0
    static let defaultRunnerTimeout: TimeInterval = 30.0
    static let defaultCancellationGrace: TimeInterval = 2.0

    private enum TurnGrant: Sendable {
        case granted
        case closed
        case cancelled
    }

    private struct TurnWaiter {
        let id: UInt64
        let continuation: CheckedContinuation<TurnGrant, Never>
    }

    private enum RunVerdict: Sendable {
        case finished(ToolCollectionOutcome)
        case deadlineReached
    }

    /// The runner in flight. Whoever settles it first (the runner or the deadline) resumes `continuation`.
    private struct ActiveRun {
        let id: UInt64
        let runnerTask: Task<ToolCollectionOutcome, Never>
        var deadlineTask: Task<Void, Never>
        var isWindingDown = false
        let continuation: CheckedContinuation<RunVerdict, Never>
    }

    private let store: ToolProfilesStore
    private let schedule: ToolCollectionSchedule
    private let minForcedGap: TimeInterval
    private let runnerTimeout: TimeInterval
    private let cancellationGrace: TimeInterval
    private let clock: Clock
    private let runner: Runner
    private let storeQueue = DispatchQueue(label: "n-uf.cl-audit.tool-collector.store", qos: .utility)

    private var closed = false
    private var isRunning = false
    private var waiters: [TurnWaiter] = []
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var activeRun: ActiveRun?
    private var lastID: UInt64 = 0
    /// Attempts made by this collector. They hold the schedule even when a status file couldn't be written.
    private var lastAttemptByProfile: [String: Date] = [:]

    /// - Parameters:
    ///   - minForcedGap: seconds after an attempt in which even a forced collection is refused.
    ///   - runnerTimeout: seconds a runner may take before it is cancelled and left behind.
    ///   - cancellationGrace: seconds a cancelled runner is waited for before it is left behind.
    init(
        store: ToolProfilesStore,
        schedule: ToolCollectionSchedule = ToolCollectionSchedule(),
        minForcedGap: TimeInterval = ToolProfileCollector.defaultMinForcedGap,
        runnerTimeout: TimeInterval = ToolProfileCollector.defaultRunnerTimeout,
        cancellationGrace: TimeInterval = ToolProfileCollector.defaultCancellationGrace,
        clock: @escaping Clock = { Date() },
        runner: @escaping Runner
    ) {
        self.store = store
        self.schedule = schedule
        self.minForcedGap = max(0, minForcedGap)
        self.runnerTimeout = Self.clampedDelay(runnerTimeout)
        self.cancellationGrace = Self.clampedDelay(cancellationGrace)
        self.clock = clock
        self.runner = runner
    }

    var isClosed: Bool { closed }

    /// How many calls wait for their turn.
    var queuedCount: Int { waiters.count }

    /// Closes the collector: turns waiting and new calls away, cancels the runner in flight, waits for its turn to
    /// end (bounded by `cancellationGrace`), and guarantees zero writes to `ToolProfilesStore` after returning.
    func close() async {
        closed = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.continuation.resume(returning: .closed)
        }
        if let run = activeRun {
            windDownRun(run.id)
        }
        if isRunning {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                closeWaiters.append(cont)
            }
        }
    }

    /// Collects one profile. A profile the gate already denies as passed is turned away at once; the one that is
    /// collected is the one in `tools.json` when the turn comes.
    ///
    /// Not due yet: `.notDue`, without a run. `force` skips the profile's own interval but not `minForcedGap`.
    func collect(profile: ToolProfileEntry, force: Bool = false) async -> ToolCollectionResult {
        if closed {
            return .skippedClosed(profileID: profile.id)
        }
        let gate = ToolCollectionGate.evaluate(profile)
        guard gate.isAllowed else {
            return .denied(profileID: profile.id, reason: gate)
        }
        return await collect(profileID: profile.id, force: force)
    }

    /// Collects the profile `profileID` as `tools.json` has it when the turn comes.
    func collect(profileID: String, force: Bool = false) async -> ToolCollectionResult {
        switch await acquireTurn() {
        case .closed: return .skippedClosed(profileID: profileID)
        case .cancelled: return .cancelled(profileID: profileID)
        case .granted: break
        }
        defer { releaseTurn() }
        return await performSerializedCollect(profileID: profileID, force: force)
    }

    /// Loads `tools.json` and collects every gate-allowed profile that is currently due.
    func collectDue() async -> [ToolCollectionResult] {
        if closed { return [] }

        let profileIDs: [String]
        do {
            profileIDs = try await onStoreQueue { try $0.load().profiles.map(\.id) }
        } catch {
            return [.storeFailed(profileID: "", message: "\(error)")]
        }

        var results: [ToolCollectionResult] = []
        for id in profileIDs {
            let result = await collect(profileID: id)
            results.append(result)
            if closed || Task.isCancelled { break }
        }
        return results
    }

    /// Computes the coalesced next due date across all gate-allowed profiles in `tools.json`.
    func nextDueDate() async throws -> Date? {
        let (profiles, statuses) = try await onStoreQueue { store in
            let profiles = try store.load().profiles
            var statuses: [String: ToolStatusRecord] = [:]
            for profile in profiles {
                statuses[profile.id] = try? store.loadStatus(for: profile.id)
            }
            return (profiles, statuses)
        }
        let now = clock()
        var lastAttempts: [String: Date] = [:]
        for profile in profiles {
            lastAttempts[profile.id] = lastAttempt(for: profile.id, status: statuses[profile.id], now: now)
        }
        return schedule.nextDueDate(for: profiles, lastAttempts: lastAttempts, now: now)
    }

    // MARK: Turns

    private func acquireTurn() async -> TurnGrant {
        if closed { return .closed }
        if Task.isCancelled { return .cancelled }
        if !isRunning {
            isRunning = true
            return .granted
        }
        let id = takeID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<TurnGrant, Never>) in
                // (cancelled after this check: `cancelWaiter` runs on the actor, so only once the waiter is in line)
                if Task.isCancelled {
                    cont.resume(returning: .cancelled)
                } else {
                    waiters.append(TurnWaiter(id: id, continuation: cont))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(returning: .cancelled)
    }

    private func releaseTurn() {
        if !closed, !waiters.isEmpty {
            // Baton handoff: `isRunning` stays `true`. A `close()` or a cancellation before the next caller resumes is
            // seen by `performSerializedCollect`, which gives the turn back.
            waiters.removeFirst().continuation.resume(returning: .granted)
            return
        }
        isRunning = false
        let pendingClose = closeWaiters
        closeWaiters.removeAll()
        for cont in pendingClose {
            cont.resume()
        }
    }

    /// Why the turn's holder must stop now, if it must.
    private func interruption(_ profileID: String) -> ToolCollectionResult? {
        if closed { return .skippedClosed(profileID: profileID) }
        if Task.isCancelled { return .cancelled(profileID: profileID) }
        return nil
    }

    private func takeID() -> UInt64 {
        lastID += 1
        return lastID
    }

    // MARK: The runner and its deadline

    /// Runs the runner in a task of its own and waits for it or for `runnerTimeout`, whichever is first.
    private func runWithDeadline(_ profile: ToolProfileEntry) async -> RunVerdict {
        let runID = takeID()
        let runner = self.runner
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<RunVerdict, Never>) in
                let runnerTask = Task.detached { await runner(profile) }
                activeRun = ActiveRun(
                    id: runID,
                    runnerTask: runnerTask,
                    deadlineTask: startDeadline(for: runID, after: runnerTimeout),
                    continuation: cont
                )
                Task.detached { [weak self] in
                    let outcome = await runnerTask.value
                    await self?.settleRun(runID, .finished(outcome))
                }
            }
        } onCancel: {
            Task { await self.windDownRun(runID) }
        }
    }

    private func startDeadline(for runID: UInt64, after seconds: TimeInterval) -> Task<Void, Never> {
        Task.detached { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            } catch {
                return
            }
            await self?.settleRun(runID, .deadlineReached)
        }
    }

    /// Ends the wait for run `runID`; the later of the runner and the deadline finds nothing to settle.
    private func settleRun(_ runID: UInt64, _ verdict: RunVerdict) {
        guard let run = activeRun, run.id == runID else { return }
        activeRun = nil
        run.runnerTask.cancel()
        run.deadlineTask.cancel()
        run.continuation.resume(returning: verdict)
    }

    /// Cancels the runner of run `runID` and gives it `cancellationGrace` instead of what was left of its time.
    private func windDownRun(_ runID: UInt64) {
        guard var run = activeRun, run.id == runID, !run.isWindingDown else { return }
        run.isWindingDown = true
        run.runnerTask.cancel()
        run.deadlineTask.cancel()
        run.deadlineTask = startDeadline(for: runID, after: cancellationGrace)
        activeRun = run
    }

    // MARK: One collection

    private func performSerializedCollect(profileID: String, force: Bool) async -> ToolCollectionResult {
        if let stop = interruption(profileID) { return stop }

        // The profile as it is now, not as it was when the call was made or queued.
        let latest: ToolProfileEntry?
        let status: ToolStatusRecord?
        do {
            (latest, status) = try await onStoreQueue { store in
                let profile = try store.load().profiles.first { $0.id == profileID }
                return (profile, try? store.loadStatus(for: profileID))
            }
        } catch {
            return .storeFailed(profileID: profileID, message: "\(error)")
        }
        if let stop = interruption(profileID) { return stop }

        guard let profile = latest else {
            lastAttemptByProfile[profileID] = nil
            return .profileRemoved(profileID: profileID)
        }
        let gate = ToolCollectionGate.evaluate(profile)
        guard gate.isAllowed else {
            return .denied(profileID: profileID, reason: gate)
        }
        let now = clock()
        let previousAttempt = lastAttempt(for: profileID, status: status, now: now)
        if force {
            if let previousAttempt, now < previousAttempt.addingTimeInterval(minForcedGap) {
                return .notDue(profileID: profileID, nextDueDate: previousAttempt.addingTimeInterval(minForcedGap))
            }
        } else if !schedule.isDue(profile: profile, lastAttemptAt: previousAttempt, now: now) {
            let next = schedule.nextDueDate(for: profile, lastAttemptAt: previousAttempt, now: now) ?? now
            return .notDue(profileID: profileID, nextDueDate: next)
        }

        let verdict = await runWithDeadline(profile)
        let attemptTime = clock()
        lastAttemptByProfile[profileID] = attemptTime
        // Closed or cancelled while the runner was in flight: nothing is written.
        if let stop = interruption(profileID) { return stop }

        switch verdict {
        case .finished(let outcome):
            return await persist(outcome, for: profile, attemptTime: attemptTime)
        case .deadlineReached:
            let late = ToolCollectionOutcome.failure(
                problem: "Timed out after \(String(format: "%g", runnerTimeout)) s"
            )
            let result = await persist(late, for: profile, attemptTime: attemptTime)
            if case .collected = result { return .timedOut(profileID: profileID) }
            return result
        }
    }

    private func persist(
        _ outcome: ToolCollectionOutcome,
        for profile: ToolProfileEntry,
        attemptTime: Date
    ) async -> ToolCollectionResult {
        let profileID = profile.id
        let trimmedSeatKey = outcome.seatKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let newSeatKey = (trimmedSeatKey?.isEmpty == false) ? trimmedSeatKey : nil

        // Write 1: the status snapshot (`0600` atomic, verifies profile membership).
        let record: ToolStatusRecord
        do {
            record = try await onStoreQueue { store in
                let record = Self.statusRecord(
                    for: profile,
                    outcome: outcome,
                    newSeatKey: newSeatKey,
                    prior: try? store.loadStatus(for: profileID),
                    attemptTime: attemptTime
                )
                try store.saveStatus(record)
                return record
            }
        } catch ToolStoreError.profileNotFound {
            lastAttemptByProfile[profileID] = nil
            return .profileRemoved(profileID: profileID)
        } catch {
            return .storeFailed(profileID: profileID, message: "\(error)")
        }

        // Write 2: `cachedSeatKey`, only a new one, in the latest `tools.json` so concurrent user edits are preserved.
        if let newSeatKey {
            if closed {
                return .skippedClosed(profileID: profileID)
            }
            do {
                try await onStoreQueue { store in
                    let current = (try? store.load())?.profiles.first { $0.id == profileID }
                    guard let current, current.cachedSeatKey != newSeatKey else { return }
                    try store.edit { doc in
                        guard let idx = doc.profiles.firstIndex(where: { $0.id == profileID }) else { return }
                        doc.profiles[idx].cachedSeatKey = newSeatKey
                    }
                }
            } catch {
                return .storeFailed(profileID: profileID, message: "\(error)")
            }
        }

        return .collected(record)
    }

    /// The record an attempt leaves behind. A failed attempt changes the state, the problem and the attempt time
    /// only: the last good reading stays, with the time it was observed.
    private static func statusRecord(
        for profile: ToolProfileEntry,
        outcome: ToolCollectionOutcome,
        newSeatKey: String?,
        prior: ToolStatusRecord?,
        attemptTime: Date
    ) -> ToolStatusRecord {
        var record = ToolStatusRecord(
            profileID: profile.id,
            provider: profile.provider,
            state: outcome.state,
            problem: outcome.problem,
            extraFields: outcome.extraFields
        )
        if outcome.state == "ok" {
            record.updatedAt = outcome.collectedAt ?? attemptTime
            record.limits = outcome.limits
            record.creditsRemaining = outcome.creditsRemaining
            record.creditsCurrency = outcome.creditsCurrency
            record.cachedSeatKey = newSeatKey ?? profile.cachedSeatKey
        } else {
            // (a record another provider left under the same ID is no reading of this profile)
            let lastGood = prior?.provider == profile.provider ? prior : nil
            record.updatedAt = lastGood?.updatedAt
            record.limits = lastGood?.limits ?? []
            record.creditsRemaining = lastGood?.creditsRemaining
            record.creditsCurrency = lastGood?.creditsCurrency
            record.cachedSeatKey = newSeatKey ?? lastGood?.cachedSeatKey ?? profile.cachedSeatKey
            record.extraFields = (lastGood?.extraFields ?? [:]).merging(outcome.extraFields) { _, new in new }
        }
        record.extraFields[ToolAttemptTimestamp.fieldName] = .string(ToolAttemptTimestamp.encode(attemptTime))
        return record
    }

    /// The latest attempt known, from this collector or from the status file. Times too far in the future (the clock
    /// was set back) don't count, so the profile is due again instead of stalling.
    private func lastAttempt(for profileID: String, status: ToolStatusRecord?, now: Date) -> Date? {
        let latestCredible = now.addingTimeInterval(schedule.maxClockSkew)
        return [lastAttemptByProfile[profileID], status.flatMap { ToolAttemptTimestamp.lastAttempt(in: $0) }]
            .compactMap { $0 }
            .filter { $0 <= latestCredible }
            .max()
    }

    private func onStoreQueue<T: Sendable>(
        _ body: @escaping @Sendable (ToolProfilesStore) throws -> T
    ) async throws -> T {
        let store = self.store
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, any Error>) in
            storeQueue.async {
                cont.resume(with: Result { try body(store) })
            }
        }
    }

    /// At least 10 ms, and at most a day so it can be counted in nanoseconds.
    private static func clampedDelay(_ seconds: TimeInterval) -> TimeInterval {
        min(86_400, max(0.01, seconds))
    }
}

// MARK: - 5. ToolAlertEvaluator

/// Threshold and recovery policy for tool profile alerts.
struct ToolAlertConfig: Equatable, Hashable, Sendable {
    static let defaultMaxReadingAge: TimeInterval = 1800.0

    var notifyPercent: Double
    var notifyBack: Bool
    /// How far below `notifyPercent` the use must fall, inside one reset window, to count as recovered (`0...50`).
    var hysteresisMargin: Double
    /// Reset times this close together are the same reset: providers report it with a wobble.
    var resetJitterTolerance: TimeInterval
    /// A reading this old, or older, says nothing about now.
    var maxReadingAge: TimeInterval
    /// How far in the future a reading may claim to be.
    var maxClockSkew: TimeInterval

    init(
        notifyPercent: Double = 90.0,
        notifyBack: Bool = true,
        hysteresisMargin: Double = 5.0,
        resetJitterTolerance: TimeInterval = 600.0,
        maxReadingAge: TimeInterval = ToolAlertConfig.defaultMaxReadingAge,
        maxClockSkew: TimeInterval = 5.0
    ) {
        self.notifyPercent = min(100.0, max(1.0, notifyPercent))
        self.notifyBack = notifyBack
        self.hysteresisMargin = min(50.0, max(0.0, hysteresisMargin))
        self.resetJitterTolerance = max(0, resetJitterTolerance)
        self.maxReadingAge = maxReadingAge > 0 ? maxReadingAge : Self.defaultMaxReadingAge
        self.maxClockSkew = max(0, maxClockSkew)
    }
}

/// Stable per-slot tracking key `(profileID, groupID, windowKind)`.
struct ToolAlertSlotKey: Hashable, Codable, Sendable {
    let profileID: String
    let groupID: String
    let windowKind: ToolLimitWindowKind
}

/// What one slot already alerted about.
struct ToolAlertSlotState: Equatable, Hashable, Codable, Sendable {
    /// Over the threshold and not recovered since.
    var isArmed: Bool
    /// The reset time of the window that was alerted; stays after a recovery, so that window never alerts twice.
    var alertedResetAt: Date?
    /// The UTC day of the alert: the window's identity for a limit that reports no reset time.
    var alertedDayBucket: Int?

    init(isArmed: Bool = false, alertedResetAt: Date? = nil, alertedDayBucket: Int? = nil) {
        self.isArmed = isArmed
        self.alertedResetAt = alertedResetAt
        self.alertedDayBucket = alertedDayBucket
    }
}

/// Alert state across evaluations, tracked independently per `(profileID, groupID, windowKind)`.
struct ToolAlertState: Equatable, Codable, Sendable {
    var slots: [ToolAlertSlotKey: ToolAlertSlotState]

    init(slots: [ToolAlertSlotKey: ToolAlertSlotState] = [:]) {
        self.slots = slots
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
    /// - Returns `0` events, and `priorState` unchanged, for a reading of unknown time (`observedAt == nil`), one
    ///   `maxReadingAge` old or older, or one from the future beyond `maxClockSkew`.
    /// - Evaluates each visible `(groupID, windowKind)` independently; a window whose reset has passed says nothing
    ///   about the present one and leaves its slot as it was.
    /// - Emits `.thresholdCrossed` once per reset window, on `active && usedPercent >= notifyPercent`. A new window
    ///   that is already over the threshold alerts again.
    /// - Emits `.recovered` (with `config.notifyBack`) when armed and either active at or below
    ///   `notifyPercent - hysteresisMargin`, or in a new window below `notifyPercent`; always disarms the slot then.
    /// - Projects compact `(fiveHour, weekly)` limits using `CompactLimitProjector.project(_:mode:hiddenGroups:)`.
    ///
    /// `observedAt` is the time of the reading (`ToolStatusRecord.updatedAt`), not of the attempt.
    static func evaluate(
        profile: ToolProfileEntry,
        windows: [ToolLimitWindow],
        observedAt: Date?,
        now: Date,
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

        guard profile.enabled, profile.notify, isCurrent(observedAt, now: now, config: config) else {
            return ToolAlertEvaluation(
                events: [],
                nextState: priorState,
                visibleGroups: visibleGroupOrder,
                effectiveHiddenGroups: sortedHidden,
                compactLimits: compact
            )
        }

        // Deduplicate per visible (groupID, windowKind) keeping the highest-pressure window that hasn't reset yet.
        var slotOrder: [ToolAlertSlotKey] = []
        var bestBySlot: [ToolAlertSlotKey: ToolLimitWindow] = [:]
        for window in windows where !hiddenSet.contains(window.group) {
            if let resetsAt = window.resetsAt, resetsAt <= now { continue }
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

        let today = Int(floor(now.timeIntervalSince1970 / 86400.0))
        let recoveryPercent = max(0, config.notifyPercent - config.hysteresisMargin)

        for key in slotOrder {
            guard let window = bestBySlot[key] else { continue }
            let slot = nextState.slots[key] ?? ToolAlertSlotState()
            let sameWindow = isAlertedWindow(window, slot: slot, today: today, config: config)

            let kind: ToolAlertKind
            if window.active && window.usedPercent >= config.notifyPercent {
                if sameWindow { continue }
                kind = .thresholdCrossed
                // (a reading without a reset time keeps the last known one, so a provider that reports it only now and
                // then doesn't make the same window look new each time)
                nextState.slots[key] = ToolAlertSlotState(
                    isArmed: true,
                    alertedResetAt: window.resetsAt ?? slot.alertedResetAt,
                    alertedDayBucket: today
                )
            } else if slot.isArmed, sameWindow, window.active, window.usedPercent <= recoveryPercent {
                kind = .recovered
                nextState.slots[key]?.isArmed = false
            } else if slot.isArmed, !sameWindow, window.usedPercent < config.notifyPercent {
                kind = .recovered
                nextState.slots[key] = nil
            } else {
                continue
            }

            if kind == .recovered && !config.notifyBack { continue }
            events.append(
                ToolAlertEvent(
                    profileID: profile.id,
                    profileName: profile.name,
                    provider: profile.provider,
                    groupID: window.group,
                    groupLabel: groupLabel(for: window.group),
                    windowKind: window.kind,
                    kind: kind,
                    usedPercent: window.usedPercent,
                    thresholdPercent: config.notifyPercent,
                    resetsAt: window.resetsAt
                )
            )
        }

        return ToolAlertEvaluation(
            events: events,
            nextState: nextState,
            visibleGroups: visibleGroupOrder,
            effectiveHiddenGroups: sortedHidden,
            compactLimits: compact
        )
    }

    /// `true` when a reading observed at `observedAt` still says something about `now`.
    private static func isCurrent(_ observedAt: Date?, now: Date, config: ToolAlertConfig) -> Bool {
        guard let observedAt else { return false }
        return now.timeIntervalSince(observedAt) < config.maxReadingAge
            && observedAt <= now.addingTimeInterval(config.maxClockSkew)
    }

    /// `true` when `window` is the one `slot` alerted about: the same reset time, give or take the jitter, or, for a
    /// limit without one, the same UTC day.
    private static func isAlertedWindow(
        _ window: ToolLimitWindow,
        slot: ToolAlertSlotState,
        today: Int,
        config: ToolAlertConfig
    ) -> Bool {
        guard let resetsAt = window.resetsAt else { return slot.alertedDayBucket == today }
        guard let alerted = slot.alertedResetAt else { return false }
        return abs(resetsAt.timeIntervalSince(alerted)) <= config.resetJitterTolerance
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
    case insecurePermissions(path: String, mode: mode_t)
    case ioError(Int32)

    init(_ error: ToolDirectorySecurityError, path: String) {
        switch error {
        case .invalidPath: self = .invalidPath(path)
        case .notFound: self = .directoryNotFound(path)
        case .symlinkRejected(let at): self = .symlinkRejected(at)
        case .notDirectory(let at): self = .notDirectory(at)
        case .ownershipMismatch(let expected, let actual): self = .ownershipMismatch(expectedUID: expected, actualUID: actual)
        case .insecurePermissions(let at, let mode): self = .insecurePermissions(path: at, mode: mode)
        case .ioError(let code): self = .ioError(code)
        }
    }
}

/// Explicit-click Codex Terminal launch: an owner-only `.command` script that sets `CODEX_HOME` and starts Codex,
/// and the `/usr/bin/open` call that opens it in Terminal. `open` passes no environment on to Terminal, so the
/// folder has to be in the script; it is single-quoted there, and never on a command line.
struct ToolTerminalLaunch: Equatable, Hashable, Sendable {
    static let defaultExecutablePath = "/usr/bin/open"
    static let defaultTerminalApp = "Terminal"

    let executablePath: String
    let arguments: [String]
    /// Absolute path of the script. `build` only names it; `writeScript` creates it.
    let scriptPath: String
    let scriptLines: [String]
    let validatedCodexHome: String

    var scriptContent: String { scriptLines.joined(separator: "\n") + "\n" }

    /// The user's temporary folder by its real path: `/var` and `/tmp` are system symlinks, which
    /// `ToolDirectorySecurity` refuses like any other.
    static func defaultScriptDirectory() -> String {
        let path = FileManager.default.temporaryDirectory.path
        return path == "/tmp" || path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
    }

    /// `s` as one single-quoted shell word (`'` becomes `'\''`). Works on bytes, as the shell does: a string search
    /// passes over a quote that a combining mark follows, and that quote would end the word.
    static func shellQuote(_ s: String) -> String {
        let quote = UInt8(ascii: "'")
        var out: [UInt8] = [quote]
        for byte in s.utf8 {
            if byte == quote {
                out.append(contentsOf: "'\\''".utf8)
            } else {
                out.append(byte)
            }
        }
        out.append(quote)
        return String(decoding: out, as: UTF8.self)
    }

    /// Builds a validated Terminal launch plan for `profile`.
    static func build(
        for profile: ToolProfileEntry,
        codexExecutable: String? = nil,
        scriptDirectory: String = ToolTerminalLaunch.defaultScriptDirectory(),
        expectedUID: uid_t = Darwin.geteuid()
    ) throws -> ToolTerminalLaunch {
        try build(
            provider: profile.provider,
            codexHome: profile.folder,
            codexExecutable: codexExecutable,
            scriptDirectory: scriptDirectory,
            expectedUID: expectedUID
        )
    }

    /// Validates everything fail-closed and writes nothing:
    /// - `provider.capabilities.supportsTerminalLaunch`.
    /// - `codexHome`: no control bytes, and a folder `ToolDirectorySecurity` trusts.
    /// - `codexExecutable`, if given: no control bytes, and a binary `ToolMigrationPlanner.probeExecutableBinary`
    ///   trusts. Without it the script runs the `codex` of the user's login shell.
    ///
    /// The script may run later than it was written, so it checks the folder again itself.
    static func build(
        provider: ProviderKind,
        codexHome: String,
        codexExecutable: String? = nil,
        scriptDirectory: String = ToolTerminalLaunch.defaultScriptDirectory(),
        expectedUID: uid_t = Darwin.geteuid()
    ) throws -> ToolTerminalLaunch {
        guard provider.capabilities.supportsTerminalLaunch else {
            throw ToolTerminalLaunchError.unsupportedProvider(provider)
        }
        guard !ToolLexicalPath.containsControlBytes(codexHome) else {
            throw ToolTerminalLaunchError.invalidPath(codexHome)
        }
        let home = try openDirectory(codexHome, expectedUID: expectedUID)
        _ = Darwin.close(home.fd)

        var command = "exec codex"
        if let codexExecutable {
            guard !ToolLexicalPath.containsControlBytes(codexExecutable),
                  let binary = ToolMigrationPlanner.probeExecutableBinary(at: codexExecutable, expectedUID: expectedUID) else {
                throw ToolTerminalLaunchError.invalidPath(codexExecutable)
            }
            command = "exec \(shellQuote(binary))"
        }

        guard !ToolLexicalPath.containsControlBytes(scriptDirectory),
              let directory = ToolLexicalPath.normalize(scriptDirectory, rejectParentTraversal: true),
              let scriptPath = ToolLexicalPath.joinSingleComponent(directory, child: scriptName(for: home.path)) else {
            throw ToolTerminalLaunchError.invalidPath(scriptDirectory)
        }

        return ToolTerminalLaunch(
            executablePath: Self.defaultExecutablePath,
            arguments: ["-a", Self.defaultTerminalApp, scriptPath],
            scriptPath: scriptPath,
            scriptLines: [
                "#!/bin/zsh -l",
                "cd ~",
                "export CODEX_HOME=\(shellQuote(home.path))",
                "[ -d \"$CODEX_HOME\" ] && [ ! -L \"$CODEX_HOME\" ] && [ -O \"$CODEX_HOME\" ]"
                    + " || { echo 'Codex folder is unavailable; nothing started.'; exit 1; }",
                command,
            ],
            validatedCodexHome: home.path
        )
    }

    /// Writes the script, executable and readable by its owner alone (`0700`).
    ///
    /// The folder is held to `ToolDirectorySecurity`. The script is written to a new temporary file there and moved
    /// into place, so whatever was at `scriptPath` is replaced: a symlink is never written through, and Terminal
    /// never finds half a script.
    static func writeScript(_ launch: ToolTerminalLaunch, expectedUID: uid_t = Darwin.geteuid()) throws {
        let path = launch.scriptPath
        guard let slash = path.utf8.lastIndex(of: 0x2F) else { throw ToolTerminalLaunchError.invalidPath(path) }
        let fileName = String(path[path.utf8.index(after: slash)...])
        let directory = try openDirectory(slash == path.startIndex ? "/" : String(path[..<slash]), expectedUID: expectedUID)
        let dirFD = directory.fd
        defer { _ = Darwin.close(dirFD) }

        let tmpName = ".\(fileName).\(UUID().uuidString).tmp"
        let fd = Darwin.openat(dirFD, tmpName, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o700)
        guard fd >= 0 else { throw ToolTerminalLaunchError.ioError(Darwin.errno) }
        var isOpen = true
        var isInPlace = false
        defer {
            if isOpen { _ = Darwin.close(fd) }
            if !isInPlace { _ = Darwin.unlinkat(dirFD, tmpName, 0) }
        }

        let bytes = Array(launch.scriptContent.utf8)
        var written = 0
        while written < bytes.count {
            let n = bytes[written...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                let code = Darwin.errno
                if code == EINTR { continue }
                throw ToolTerminalLaunchError.ioError(code)
            }
            if n == 0 { throw ToolTerminalLaunchError.ioError(EIO) }
            written += n
        }

        // (the mode given to `openat` passed through the umask)
        guard Darwin.fchmod(fd, 0o700) == 0 else { throw ToolTerminalLaunchError.ioError(Darwin.errno) }
        guard Darwin.fsync(fd) == 0 else { throw ToolTerminalLaunchError.ioError(Darwin.errno) }
        isOpen = false
        guard Darwin.close(fd) == 0 else { throw ToolTerminalLaunchError.ioError(Darwin.errno) }
        guard Darwin.renameat(dirFD, tmpName, dirFD, fileName) == 0 else {
            throw ToolTerminalLaunchError.ioError(Darwin.errno)
        }
        isInPlace = true
    }

    /// Builds the launch for `profile` and writes its script: ready to run `executablePath` with `arguments`.
    static func prepareAndWrite(
        for profile: ToolProfileEntry,
        codexExecutable: String? = nil,
        scriptDirectory: String = ToolTerminalLaunch.defaultScriptDirectory(),
        expectedUID: uid_t = Darwin.geteuid()
    ) throws -> ToolTerminalLaunch {
        let launch = try build(
            for: profile,
            codexExecutable: codexExecutable,
            scriptDirectory: scriptDirectory,
            expectedUID: expectedUID
        )
        try writeScript(launch, expectedUID: expectedUID)
        return launch
    }

    private static func openDirectory(_ path: String, expectedUID: uid_t) throws -> (fd: Int32, path: String) {
        do {
            let verified = try ToolDirectorySecurity.openVerifiedOwnedDirectory(at: path, expectedUID: expectedUID)
            return (fd: verified.fd, path: verified.normalizedPath)
        } catch {
            throw ToolTerminalLaunchError(error, path: path)
        }
    }

    /// One script file per folder, so launches of two profiles don't replace each other's (FNV-1a, 64 bits: a name,
    /// not a secret).
    private static func scriptName(for codexHome: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in codexHome.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return "cl-audit-codex-" + String(repeating: "0", count: 16 - hex.count) + hex + ".command"
    }
}
