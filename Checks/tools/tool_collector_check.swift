// Standalone Swift 6 unit & concurrency checks for Sources/ToolCollector.swift.
// Compiles cleanly with Foundation + Darwin only (no UI, no cl_kit, no external fixtures).

import Darwin
import Foundation

/// Thread-safe synchronization helper for async collector tests (zero nonisolated(unsafe)).
private actor AsyncGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var isOpen: Bool { opened }

    /// Ignores cancellation on purpose: a runner blocked here is a hung one.
    func wait() async {
        if opened { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waiters.append(cont)
        }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for cont in pending {
            cont.resume()
        }
    }
}

/// Thread-safe concurrency tracker for proving strict serialization inside ToolProfileCollector.
private actor ConcurrencyRecorder {
    private(set) var active = 0
    private(set) var maxObserved = 0
    private(set) var invocationOrder: [String] = []

    func enter(_ id: String) {
        active += 1
        if active > maxObserved {
            maxObserved = active
        }
        invocationOrder.append(id)
    }

    func leave() {
        active -= 1
    }
}

/// A clock the test moves by hand.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date { lock.withLock { current } }

    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

/// The outcome the next run returns, set by the test, with a count of the runs.
private actor OutcomeScript {
    private var next: ToolCollectionOutcome
    private(set) var runs = 0

    init(_ first: ToolCollectionOutcome) { next = first }

    func set(_ outcome: ToolCollectionOutcome) { next = outcome }

    func run() -> ToolCollectionOutcome {
        runs += 1
        return next
    }
}

@main
@MainActor
enum ToolCollectorCheck {
    static var passed = 0
    static var failed = 0

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if condition {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL (line \(line)): \(message)\n", stderr)
        }
    }

    /// Real (symlink-free) temporary base folder: `TMPDIR` when set and every ancestor allows
    /// `ToolDirectorySecurity`'s walk, otherwise `/private/tmp`
    /// (`/tmp` is a symlink which the code under test refuses).
    static func tempBasePath() -> String {
        if let env = ProcessInfo.processInfo.environment["TMPDIR"], !env.isEmpty {
            var trimmed = env
            while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
            if !trimmed.isEmpty {
                let resolved: String
                if let ptr = realpath(trimmed, nil) {
                    defer { free(ptr) }
                    resolved = String(cString: ptr)
                } else if trimmed == "/tmp" || trimmed.hasPrefix("/tmp/") || trimmed.hasPrefix("/var/") {
                    resolved = "/private" + trimmed
                } else {
                    resolved = trimmed
                }
                if let opened = try? ToolDirectorySecurity.openVerifiedOwnedDirectory(at: resolved) {
                    _ = Darwin.close(opened.fd)
                    return opened.normalizedPath
                }
            }
        }
        return "/private/tmp"
    }

    static func newTempDirURL() -> URL {
        URL(fileURLWithPath: tempBasePath(), isDirectory: true)
            .appendingPathComponent("cl-audit-tool-collector-\(UUID().uuidString)", isDirectory: true)
    }

    /// Makes a folder that is the owner's alone whatever the umask is.
    static func makeDir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        guard Darwin.chmod(url.path, 0o700) == 0 else { throw POSIXError(.EPERM) }
    }

    static func makeFile(_ url: URL, _ text: String, mode: mode_t = 0o600) throws {
        try Data(text.utf8).write(to: url)
        guard Darwin.chmod(url.path, mode) == 0 else { throw POSIXError(.EPERM) }
    }

    /// A folder `probeCodexFolder` detects.
    static func makeCodexHome(_ url: URL) throws {
        try makeDir(url)
        try makeDir(url.appendingPathComponent("sessions", isDirectory: true))
        try makeFile(url.appendingPathComponent("auth.json"), "{\"token\":\"synthetic\"}\n")
    }

    /// Waits for a condition the code under test must reach; fails the check if it never does.
    static func until(_ what: String, line: Int = #line, _ condition: () async -> Bool) async {
        for _ in 0..<20_000 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        check(false, "never happened: \(what)", line: line)
    }

    static func withTempDir(_ body: (URL) throws -> Void) {
        let dir = newTempDirURL()
        do {
            try makeDir(dir)
            defer { cleanupDir(dir) }
            try body(dir)
        } catch {
            check(false, "unexpected error in temp dir: \(error)")
        }
    }

    static func withTempDirAsync(_ body: (URL) async throws -> Void) async {
        let dir = newTempDirURL()
        do {
            try makeDir(dir)
            defer { cleanupDir(dir) }
            try await body(dir)
        } catch {
            check(false, "unexpected error in async temp dir: \(error)")
        }
    }

    static func cleanupDir(_ dir: URL) {
        // Restore writable modes on any 000 test fixtures before recursive removal.
        if let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                _ = Darwin.chmod(url.path, 0o700)
            }
        }
        try? FileManager.default.removeItem(at: dir)
    }

    static func posixMode(at path: String) -> mode_t? {
        var st = Darwin.stat()
        guard Darwin.lstat(path, &st) == 0 else { return nil }
        return st.st_mode & 0o777
    }

    static func main() async {
        // A deadlock in the collector would hang the check: end it as a failure instead.
        DispatchQueue.global().asyncAfter(deadline: .now() + 180) {
            fputs("FAIL: the checks hang (180 s)\n", stderr)
            Darwin.exit(2)
        }

        testLexicalPathNormalization()
        testDirectorySecurity()
        testCollectionGate()
        testCollectionSchedule()
        testAttemptTimestamp()
        testMigrationPlanner()
        testMigrationFileState()
        testManualProfileValidation()
        await testProfileCollectorGateAndSerialization()
        await testProfileCollectorSeatKeyPreservesConcurrentEdits()
        await testProfileCollectorDropsStaleSource()
        await testProfileCollectorCloseDrainZeroPostCloseWrites()
        await testProfileCollectorCollectDue()
        await testProfileCollectorReloadsQueuedProfiles()
        await testProfileCollectorRunnerTimeout()
        await testProfileCollectorCloseWithHungRunner()
        await testProfileCollectorCancellation()
        await testProfileCollectorHandoffCloseRace()
        await testProfileCollectorAttemptScheduling()
        testAlertEvaluator()
        testAlertWindows()
        testTerminalLaunch()
        testTerminalScript()

        print("tool_collector_check: \(passed) passed, \(failed) failed")
        if failed > 0 { Darwin.exit(1) }
    }

    // MARK: 0. Pure UTF-8 Lexical Path Normalization

    static func testLexicalPathNormalization() {
        check(ToolLexicalPath.normalize("/") == "/", "root path normalizes to /")
        check(ToolLexicalPath.normalize("///") == "/", "repeated slashes collapse to /")
        check(ToolLexicalPath.normalize("/tmp//alpha/./beta/") == "/tmp/alpha/beta", "slashes, dot, trailing slash normalized")
        check(ToolLexicalPath.normalize("/tmp/café/codex/") == "/tmp/café/codex", "UTF-8 multibyte path preserved")
        check(ToolLexicalPath.normalize("/tmp/a/b/../c", rejectParentTraversal: false) == "/tmp/a/c", "lexical .. resolves when allowed")
        check(ToolLexicalPath.normalize("/tmp/a/b/../c", rejectParentTraversal: true) == nil, ".. rejected fail-closed when disallowed")
        check(ToolLexicalPath.normalize("relative/codex") == nil, "relative path rejected")
        check(ToolLexicalPath.normalize("") == nil, "empty path rejected")
        check(ToolLexicalPath.normalize("/tmp/bad\0path") == nil, "embedded NUL byte rejected")
    }

    // MARK: 0b. ToolDirectorySecurity, and the three paths that rely on it

    /// Opens and closes `path`; the error it was refused with, or `nil`.
    static func directoryError(_ path: String, expectedUID: uid_t = Darwin.geteuid()) -> ToolDirectorySecurityError? {
        do {
            _ = Darwin.close(try ToolDirectorySecurity.openVerifiedOwnedDirectory(at: path, expectedUID: expectedUID).fd)
            return nil
        } catch {
            return error
        }
    }

    static func launchError(_ path: String, expectedUID: uid_t = Darwin.geteuid()) -> ToolTerminalLaunchError? {
        do {
            _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: path, expectedUID: expectedUID)
            return nil
        } catch {
            return error as? ToolTerminalLaunchError
        }
    }

    /// The number the next opened descriptor gets: unchanged when nothing leaked.
    static func nextDescriptor() -> Int32 {
        let fd = Darwin.open("/dev/null", O_RDONLY | O_CLOEXEC)
        _ = Darwin.close(fd)
        return fd
    }

    static func testDirectorySecurity() {
        withTempDir { dir in
            let home = dir.appendingPathComponent("home", isDirectory: true)
            try makeCodexHome(home)
            let agyBin = dir.appendingPathComponent("agy")
            try makeFile(agyBin, "#!/bin/sh\nexit 0\n", mode: 0o755)
            let uid = Darwin.geteuid()
            let firstFree = nextDescriptor()

            /// `path` is refused with `error` by the helper and by all three of its users.
            @MainActor func checkRefused(
                _ path: String, _ error: ToolDirectorySecurityError, expectedUID: uid_t = Darwin.geteuid(), _ what: String, line: Int = #line
            ) {
                check(directoryError(path, expectedUID: expectedUID) == error, "\(what): helper refuses", line: line)
                check(ToolMigrationPlanner.probeCodexFolder(at: path, expectedUID: expectedUID) == CodexFolderProbe(error),
                      "\(what): Codex probe refuses", line: line)
                check(ToolMigrationPlanner.probeAntigravityInstall(folder: path, binaryCandidates: [agyBin.path], expectedUID: expectedUID) == nil,
                      "\(what): Antigravity probe refuses", line: line)
                check(launchError(path, expectedUID: expectedUID) == ToolTerminalLaunchError(error, path: path),
                      "\(what): Terminal launch refuses", line: line)
            }

            // Accepted, and the descriptor is the folder the path names
            let opened = try ToolDirectorySecurity.openVerifiedOwnedDirectory(at: home.path + "//./")
            var byPath = Darwin.stat(), byFD = Darwin.stat()
            check(Darwin.lstat(home.path, &byPath) == 0 && Darwin.fstat(opened.fd, &byFD) == 0, "stat the opened folder")
            check(opened.normalizedPath == home.path, "helper returns the normalized path")
            check(opened.stat.st_dev == byPath.st_dev && opened.stat.st_ino == byPath.st_ino, "returned stat has the path's device and inode")
            check(byFD.st_dev == byPath.st_dev && byFD.st_ino == byPath.st_ino, "descriptor has the path's device and inode")
            check(ToolMigrationPlanner.probeCodexFolder(at: home.path) == .detected(folder: home.path), "Codex probe accepts the fixture")
            check(ToolMigrationPlanner.probeAntigravityInstall(folder: home.path, binaryCandidates: [agyBin.path])?.folder == home.path,
                  "Antigravity probe accepts the fixture")
            check(launchError(home.path) == nil, "Terminal launch accepts the fixture")

            // The folder swapped for a link after it was opened: the descriptor stays on the old one, the path is refused
            let moved = dir.appendingPathComponent("moved", isDirectory: true)
            try FileManager.default.moveItem(at: home, to: moved)
            try FileManager.default.createSymbolicLink(at: home, withDestinationURL: moved)
            check(Darwin.fstat(opened.fd, &byFD) == 0 && byFD.st_ino == byPath.st_ino, "descriptor outlives a swapped path")
            checkRefused(home.path, .symlinkRejected(home.path), "folder swapped for a symlink")
            checkRefused(home.path + "/", .symlinkRejected(home.path), "symlink with a trailing slash")
            _ = Darwin.close(opened.fd)
            try FileManager.default.removeItem(at: home)
            try FileManager.default.moveItem(at: moved, to: home)

            // A symlink anywhere above the folder
            let systemSymlink: String? = home.path.hasPrefix("/private/var/")
                ? "/var"
                : (home.path.hasPrefix("/private/tmp/") ? "/tmp" : nil)
            check(systemSymlink != nil, "fixture is under the real temporary folder")
            if let systemSymlink {
                checkRefused(
                    String(home.path.dropFirst("/private".count)),
                    .symlinkRejected(systemSymlink),
                    "\(systemSymlink) is a symlink"
                )
            }
            checkRefused("/tmp", .symlinkRejected("/tmp"), "/tmp is a symlink")
            let linkParent = dir.appendingPathComponent("link_parent")
            let realParent = dir.appendingPathComponent("real_parent", isDirectory: true)
            try makeDir(realParent)
            try makeCodexHome(realParent.appendingPathComponent("child", isDirectory: true))
            try FileManager.default.createSymbolicLink(at: linkParent, withDestinationURL: realParent)
            check(directoryError(realParent.path + "/child") == nil, "the same folder by its real path is accepted")
            checkRefused(linkParent.path + "/child", .symlinkRejected(linkParent.path), "symlinked parent")

            // Someone else's folder
            checkRefused(home.path, .ownershipMismatch(expectedUID: uid + 1, actualUID: uid), expectedUID: uid + 1, "another user's folder")
            if uid != 0 {
                checkRefused("/Users", .ownershipMismatch(expectedUID: uid, actualUID: 0), "root's folder on the data volume")
                checkRefused("/", .ownershipMismatch(expectedUID: uid, actualUID: 0), "the root folder")
            }

            // Writable by others
            for mode: mode_t in [0o720, 0o702] {
                check(Darwin.chmod(home.path, mode) == 0, "chmod \(String(mode, radix: 8))")
                checkRefused(home.path, .insecurePermissions(path: home.path, mode: mode), "mode \(String(mode, radix: 8))")
            }
            check(Darwin.chmod(home.path, 0o755) == 0 && directoryError(home.path) == nil, "readable by others is fine")
            check(Darwin.chmod(home.path, 0o700) == 0, "restore 0700")

            // Missing, not a folder, and bad paths
            checkRefused(home.path + "/none", .notFound, "missing folder")
            checkRefused(home.path + "/auth.json", .notDirectory(home.path + "/auth.json"), "a file")
            checkRefused(home.path + "/auth.json/x", .notDirectory(home.path + "/auth.json"), "a file as a parent")
            for bad in ["", "relative", home.path + "/../home", home.path + "\0"] {
                checkRefused(bad, .invalidPath, "bad path")
            }

            // What the Codex probe checks inside the folder
            let sessions = home.appendingPathComponent("sessions").path, auth = home.appendingPathComponent("auth.json").path
            for mode: mode_t in [0o720, 0o702] {
                check(Darwin.chmod(sessions, mode) == 0, "chmod sessions")
                check(ToolMigrationPlanner.probeCodexFolder(at: home.path) == .insecurePermissions(path: sessions, mode: mode),
                      "sessions of mode \(String(mode, radix: 8)) refused")
            }
            check(Darwin.chmod(sessions, 0o700) == 0, "restore sessions")
            for mode: mode_t in [0o620, 0o602] {
                check(Darwin.chmod(auth, mode) == 0, "chmod auth.json")
                check(ToolMigrationPlanner.probeCodexFolder(at: home.path) == .insecurePermissions(path: auth, mode: mode),
                      "auth.json of mode \(String(mode, radix: 8)) refused")
            }
            check(Darwin.chmod(auth, 0o600) == 0, "restore auth.json")

            // The agy binary: ours or root's, and nobody else's to write
            check(ToolMigrationPlanner.probeExecutableBinary(at: agyBin.path) == agyBin.path, "own binary accepted")
            check(ToolMigrationPlanner.probeExecutableBinary(at: "/bin/ls") == "/bin/ls", "root's binary accepted")
            if uid != 0 {
                check(ToolMigrationPlanner.probeExecutableBinary(at: agyBin.path, expectedUID: uid + 1) == nil, "another user's binary refused")
            }
            let agyLink = dir.appendingPathComponent("agy-link")
            try FileManager.default.createSymbolicLink(at: agyLink, withDestinationURL: agyBin)
            check(ToolMigrationPlanner.probeExecutableBinary(at: agyLink.path) == agyLink.path, "a link to a trusted binary accepted")
            for mode: mode_t in [0o775, 0o757, 0o600] {
                check(Darwin.chmod(agyBin.path, mode) == 0, "chmod agy")
                check(ToolMigrationPlanner.probeExecutableBinary(at: agyBin.path) == nil, "agy of mode \(String(mode, radix: 8)) refused")
                check(ToolMigrationPlanner.probeExecutableBinary(at: agyLink.path) == nil, "a link to it refused too")
                check(ToolMigrationPlanner.probeAntigravityInstall(folder: home.path, binaryCandidates: [agyBin.path]) == nil,
                      "Antigravity probe refuses agy of mode \(String(mode, radix: 8))")
            }

            check(nextDescriptor() == firstFree, "no descriptor leaked, refused or accepted")
        }
        testSearchOnlyAncestor()
    }

    /// A folder above the trusted one may be passable but not listable. The modes leave the owner without read
    /// permission too: the fixtures are ours, so 0711 alone would still let the check list them.
    static func testSearchOnlyAncestor() {
        withTempDir { dir in
            let parent = dir.appendingPathComponent("search_only", isDirectory: true)
            try makeDir(parent)
            let home = parent.appendingPathComponent("home", isDirectory: true)
            try makeCodexHome(home)
            let target = parent.appendingPathComponent("target", isDirectory: true)
            try makeDir(target)
            try makeDir(target.appendingPathComponent("child", isDirectory: true))
            let link = parent.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            let file = parent.appendingPathComponent("file")
            try makeFile(file, "x\n")

            // Restored before the temporary folder is removed.
            defer { _ = Darwin.chmod(parent.path, 0o700) }
            let firstFree = nextDescriptor()
            for mode: mode_t in [0o311, 0o111] {
                let label = "ancestor of mode \(String(mode, radix: 8))"
                check(Darwin.chmod(parent.path, mode) == 0, "chmod \(label)")
                let listing = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                let listingError = Darwin.errno
                if listing >= 0 { _ = Darwin.close(listing) }
                if Darwin.geteuid() != 0 {
                    check(listing < 0 && listingError == EACCES, "\(label) can't be listed")
                }
                check(directoryError(home.path) == nil, "\(label): the folder below is accepted")
                check(ToolMigrationPlanner.probeCodexFolder(at: home.path) == .detected(folder: home.path),
                      "\(label): Codex probe detects the folder below")
                check(directoryError(link.path + "/child") == .symlinkRejected(link.path),
                      "\(label): a symlink inside it is refused")
                check(directoryError(link.path) == .symlinkRejected(link.path), "\(label): a symlink as the folder is refused")
                check(directoryError(file.path + "/child") == .notDirectory(file.path), "\(label): a file as a parent is refused")
                check(directoryError(parent.path) == .ioError(EACCES) || Darwin.geteuid() == 0,
                      "\(label): as the trusted folder itself it must be readable")
            }
            check(nextDescriptor() == firstFree, "no descriptor leaked below a search-only ancestor")
        }
    }

    // MARK: 1. ToolCollectionGate

    static func testCollectionGate() {
        let disabledCodex = ToolProfileEntry(
            id: "gate-disabled-codex",
            provider: .codex,
            name: "Codex",
            label: "CDX",
            enabled: false,
            probeConsent: true
        )
        check(ToolCollectionGate.evaluate(disabledCodex) == .disabled, "disabled Codex denied with .disabled")
        check(!ToolCollectionGate.evaluate(disabledCodex).isAllowed, "disabled isAllowed == false")

        let disabledUnsupported = ToolProfileEntry(
            id: "gate-disabled-unsupported",
            provider: .unsupported("future-ai"),
            name: "Future",
            label: "FUT",
            enabled: false,
            probeConsent: false
        )
        check(ToolCollectionGate.evaluate(disabledUnsupported) == .disabled, "disabled takes precedence over unsupported")

        let unsupported = ToolProfileEntry(
            id: "gate-unsupported",
            provider: .unsupported("future-ai"),
            name: "Future",
            label: "FUT",
            enabled: true,
            probeConsent: true
        )
        check(ToolCollectionGate.evaluate(unsupported) == .unsupportedProvider, "unsupported provider denied with .unsupportedProvider")

        let unconsentedAgy = ToolProfileEntry(
            id: "gate-agy-no-consent",
            provider: .antigravity,
            name: "Antigravity",
            label: "AGY",
            enabled: true,
            probeConsent: false
        )
        check(ToolCollectionGate.evaluate(unconsentedAgy) == .missingProbeConsent, "Antigravity without consent denied with .missingProbeConsent")

        let consentedAgy = ToolProfileEntry(
            id: "gate-agy-consent",
            provider: .antigravity,
            name: "Antigravity",
            label: "AGY",
            enabled: true,
            probeConsent: true
        )
        check(ToolCollectionGate.evaluate(consentedAgy) == .allowed, "Antigravity with consent allowed")
        check(ToolCollectionGate.evaluate(consentedAgy).isAllowed, "consented Antigravity isAllowed == true")

        let enabledCodexNoConsent = ToolProfileEntry(
            id: "gate-codex-allowed",
            provider: .codex,
            name: "Codex",
            label: "CDX",
            enabled: true,
            probeConsent: false
        )
        check(ToolCollectionGate.evaluate(enabledCodexNoConsent) == .allowed, "Codex allowed without opt-in consent")

        // Exhaustive equivalence with ToolProfileEntry.canProbe
        let allProfiles = [disabledCodex, disabledUnsupported, unsupported, unconsentedAgy, consentedAgy, enabledCodexNoConsent]
        for p in allProfiles {
            check(ToolCollectionGate.evaluate(p).isAllowed == p.canProbe, "gate agrees with canProbe for \(p.id)")
        }
    }

    // MARK: 2. ToolCollectionSchedule

    static func testCollectionSchedule() {
        let sched = ToolCollectionSchedule()
        check(sched.maxClockSkew == 5.0, "default maxClockSkew is 5.0 s")

        let now = Date(timeIntervalSince1970: 1_750_000_000)

        // Codex 1...60 min (default 5 min = 300 s)
        let codexDefault = ToolProfileEntry(id: "s-cdx-def", provider: .codex, name: "Codex", label: "CDX")
        let codexMin = ToolProfileEntry(id: "s-cdx-min", provider: .codex, name: "Codex", label: "CDX", pollMinutes: 0)
        let codexMax = ToolProfileEntry(id: "s-cdx-max", provider: .codex, name: "Codex", label: "CDX", pollMinutes: 99)
        check(sched.pollInterval(for: codexDefault) == 300, "Codex default interval 300 s")
        check(sched.pollInterval(for: codexMin) == 60, "Codex clamped min interval 60 s")
        check(sched.pollInterval(for: codexMax) == 3600, "Codex clamped max interval 3600 s")

        // Antigravity 5...60 min floor (default 15 min = 900 s)
        let agyDefault = ToolProfileEntry(id: "s-agy-def", provider: .antigravity, name: "AGY", label: "AGY", probeConsent: true)
        let agyFloor = ToolProfileEntry(id: "s-agy-min", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: 1, probeConsent: true)
        let agyMax = ToolProfileEntry(id: "s-agy-max", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: 120, probeConsent: true)
        check(sched.pollInterval(for: agyDefault) == 900, "Antigravity default interval 900 s")
        check(sched.pollInterval(for: agyFloor) == 300, "Antigravity floor enforces 5 min = 300 s")
        check(sched.pollInterval(for: agyMax) == 3600, "Antigravity max enforces 60 min = 3600 s")

        // Nil lastAttemptAt -> immediately due
        check(sched.isDue(profile: codexDefault, lastAttemptAt: nil, now: now), "nil lastAttemptAt is due")
        check(sched.nextDueDate(for: codexDefault, lastAttemptAt: nil, now: now) == now, "nil lastAttemptAt nextDueDate == now")

        // Exact due boundary
        let exactDue = now.addingTimeInterval(-300)
        let justBeforeDue = now.addingTimeInterval(-299.999)
        check(sched.isDue(profile: codexDefault, lastAttemptAt: exactDue, now: now), "exact boundary isDue == true")
        check(!sched.isDue(profile: codexDefault, lastAttemptAt: justBeforeDue, now: now), "1 ms before boundary isDue == false")
        check(sched.nextDueDate(for: codexDefault, lastAttemptAt: exactDue, now: now) == now, "exact boundary nextDueDate == now")
        check(sched.nextDueDate(for: codexDefault, lastAttemptAt: justBeforeDue, now: now) == justBeforeDue.addingTimeInterval(300),
              "before boundary nextDueDate == lastAttemptAt + interval")

        // 5 s future clock-skew tolerance
        let withinSkew = now.addingTimeInterval(5.0)
        let beyondSkew = now.addingTimeInterval(5.001)
        check(!sched.isDue(profile: codexDefault, lastAttemptAt: withinSkew, now: now), "+5.0 s future timestamp within skew -> not due")
        check(sched.nextDueDate(for: codexDefault, lastAttemptAt: withinSkew, now: now) == withinSkew.addingTimeInterval(300),
              "+5.0 s future timestamp schedules from lastAttemptAt + interval")
        check(sched.isDue(profile: codexDefault, lastAttemptAt: beyondSkew, now: now), "+5.001 s future timestamp beyond skew -> due (self-heal)")
        check(sched.nextDueDate(for: codexDefault, lastAttemptAt: beyondSkew, now: now) == now, "+5.001 s beyond skew nextDueDate == now")

        // Gated profiles are never due and skipped by nextDueDate
        let gatedDisabled = ToolProfileEntry(id: "s-disabled", provider: .codex, name: "Off", label: "OFF", enabled: false)
        let gatedUnconsented = ToolProfileEntry(id: "s-agy-unconsented", provider: .antigravity, name: "AGY", label: "AGY", enabled: true, probeConsent: false)
        let gatedUnsupported = ToolProfileEntry(id: "s-future", provider: .unsupported("future-ai"), name: "Future", label: "FUT", enabled: true, probeConsent: true)

        check(!sched.isDue(profile: gatedDisabled, lastAttemptAt: nil, now: now), "disabled profile is never due")
        check(!sched.isDue(profile: gatedUnconsented, lastAttemptAt: nil, now: now), "unconsented Antigravity is never due")
        check(!sched.isDue(profile: gatedUnsupported, lastAttemptAt: nil, now: now), "unsupported profile is never due")
        check(sched.nextDueDate(for: [gatedDisabled, gatedUnconsented, gatedUnsupported], statuses: [:], now: now) == nil,
              "nextDueDate returns nil when all profiles are gated")

        // Coalesced nextDueDate picks earliest among eligible profiles and skips gated ones
        let statuses: [String: ToolStatusRecord] = [
            codexDefault.id: ToolStatusRecord(profileID: codexDefault.id, provider: .codex, state: "ok", updatedAt: now.addingTimeInterval(-100)),
            agyDefault.id: ToolStatusRecord(profileID: agyDefault.id, provider: .antigravity, state: "ok", updatedAt: now.addingTimeInterval(-800)),
        ]
        // codexDefault due in +200 s; agyDefault due in +100 s -> coalesced == now + 100 s
        let coalesced = sched.nextDueDate(
            for: [gatedDisabled, gatedUnconsented, codexDefault, agyDefault, gatedUnsupported],
            statuses: statuses,
            now: now
        )
        check(coalesced == now.addingTimeInterval(100), "coalesced nextDueDate skips gated profiles and picks earliest (+100 s)")

        // An old reading tried just now is not due: the attempt counts, not the reading
        let oldReading = ToolStatusRecord(
            profileID: codexDefault.id, provider: .codex, state: "ok", updatedAt: now.addingTimeInterval(-3 * 3600),
            extraFields: [ToolAttemptTimestamp.fieldName: .string(ToolAttemptTimestamp.encode(now))]
        )
        check(sched.dueProfiles(from: [codexDefault], statuses: [codexDefault.id: oldReading], now: now).isEmpty,
              "dueProfiles goes by lastAttemptAt")
        check(sched.nextDueDate(for: [codexDefault], statuses: [codexDefault.id: oldReading], now: now) == now.addingTimeInterval(300),
              "nextDueDate goes by lastAttemptAt")
        check(sched.dueProfiles(from: [codexDefault, agyDefault, gatedDisabled], statuses: [:], now: now) == [codexDefault, agyDefault],
              "profiles never tried are due, gated ones not")
    }

    static func testAttemptTimestamp() {
        let time = Date(timeIntervalSince1970: 1_750_000_000.25)
        let text = ToolAttemptTimestamp.encode(time)
        check(text == "2025-06-15T15:06:40.250Z", "attempt time is ISO-8601 with fractional seconds: \(text)")
        check(ToolAttemptTimestamp.decode(text) == time, "attempt time round-trips")
        check(ToolAttemptTimestamp.decode("2025-06-15T15:06:40Z") == Date(timeIntervalSince1970: 1_750_000_000), "whole seconds are read too")
        check(ToolAttemptTimestamp.decode("yesterday") == nil, "nonsense is no time")

        var record = ToolStatusRecord(profileID: "t", provider: .codex, state: "ok", updatedAt: time)
        check(ToolAttemptTimestamp.lastAttempt(in: record) == time, "a record without the field falls back to updatedAt")
        record.extraFields[ToolAttemptTimestamp.fieldName] = .string(ToolAttemptTimestamp.encode(time.addingTimeInterval(60)))
        check(ToolAttemptTimestamp.lastAttempt(in: record) == time.addingTimeInterval(60), "the field wins over updatedAt")
        for bad: ToolJSONValue in [.string("yesterday"), .int(5), .null] {
            record.extraFields[ToolAttemptTimestamp.fieldName] = bad
            check(ToolAttemptTimestamp.lastAttempt(in: record) == nil, "a malformed field never falls back to updatedAt")
        }
    }

    // MARK: 3. ToolMigrationPlanner

    static func testMigrationPlanner() {
        withTempDir { dir in
            let codexDir = dir.appendingPathComponent("codex-home", isDirectory: true)
            let sessionsDir = codexDir.appendingPathComponent("sessions", isDirectory: true)
            let authFile = codexDir.appendingPathComponent("auth.json", isDirectory: false)
            try makeCodexHome(codexDir)

            let agyDir = dir.appendingPathComponent("agy-home", isDirectory: true)
            try makeDir(agyDir)
            let agyBin = dir.appendingPathComponent("agy", isDirectory: false)
            try makeFile(agyBin, "#!/bin/sh\nexit 0\n", mode: 0o755)

            // 3a. chmod 000 auth.json still detects cleanly (proves stat-only, never opens/reads auth.json)
            check(Darwin.chmod(authFile.path, 0o000) == 0, "chmod 000 auth.json")
            let zeroProbe = ToolMigrationPlanner.probeCodexFolder(at: codexDir.path + "/")
            check(zeroProbe == .detected(folder: codexDir.path), "probeCodexFolder detects 000-mode auth.json stat-only with trailing slash normalized")
            check(Darwin.chmod(authFile.path, 0o600) == 0, "restore auth.json 0600")

            // 3b. Symlink rejections on root folder, sessions, and auth.json + .. traversal rejection
            let rootLink = dir.appendingPathComponent("codex-link", isDirectory: false)
            try FileManager.default.createSymbolicLink(at: rootLink, withDestinationURL: codexDir)
            if case .symlinkRejected = ToolMigrationPlanner.probeCodexFolder(at: rootLink.path + "/") {
                check(true, "probeCodexFolder rejects symlink root folder even with trailing slash")
            } else {
                check(false, "probeCodexFolder should reject symlink root folder")
            }

            let badSessionsRoot = dir.appendingPathComponent("codex-bad-sessions", isDirectory: true)
            try makeDir(badSessionsRoot)
            try FileManager.default.createSymbolicLink(
                at: badSessionsRoot.appendingPathComponent("sessions"),
                withDestinationURL: sessionsDir
            )
            try makeFile(badSessionsRoot.appendingPathComponent("auth.json"), "{}")
            if case .symlinkRejected = ToolMigrationPlanner.probeCodexFolder(at: badSessionsRoot.path) {
                check(true, "probeCodexFolder rejects symlink sessions directory")
            } else {
                check(false, "probeCodexFolder should reject symlink sessions directory")
            }

            let badAuthRoot = dir.appendingPathComponent("codex-bad-auth", isDirectory: true)
            try makeDir(badAuthRoot)
            try makeDir(badAuthRoot.appendingPathComponent("sessions"))
            try FileManager.default.createSymbolicLink(
                at: badAuthRoot.appendingPathComponent("auth.json"),
                withDestinationURL: authFile
            )
            if case .symlinkRejected = ToolMigrationPlanner.probeCodexFolder(at: badAuthRoot.path) {
                check(true, "probeCodexFolder rejects symlink auth.json")
            } else {
                check(false, "probeCodexFolder should reject symlink auth.json")
            }

            check(ToolMigrationPlanner.probeCodexFolder(at: codexDir.path + "/../codex-home") == .invalidPath,
                  "probeCodexFolder rejects .. traversal")

            // 3c. Legacy Antigravity "shown" -> probeConsent: true + Codex seeded
            let shownPlan = ToolMigrationPlanner.plan(ToolMigrationInput(
                fileState: .missing,
                codexFolder: codexDir.path,
                antigravityFolder: agyDir.path,
                antigravityBinaryCandidates: [agyBin.path],
                legacyAntigravityPreference: "shown",
                usedAccents: ["orange"]
            ))
            if case .create(let doc) = shownPlan {
                check(doc.profiles.count == 2, "shown plan seeds Codex + Antigravity")
                let cdx = doc.profiles.first(where: { $0.provider == .codex })
                let agy = doc.profiles.first(where: { $0.provider == .antigravity })
                check(cdx?.enabled == true && cdx?.autoDiscovered == true && cdx?.notify == false && cdx?.iconHidden == true && cdx?.menuBar == false,
                      "seeded Codex has expected passive auto-discovered defaults")
                check(cdx?.accent == "yellow", "Codex picks next unused accent after orange -> yellow")
                check(agy?.enabled == true && agy?.probeConsent == true && agy?.autoDiscovered == true && agy?.notify == false && agy?.iconHidden == true && agy?.menuBar == false,
                      "shown Antigravity has probeConsent == true and auto-discovered defaults")
                check(agy?.accent == "lime", "Antigravity picks next unused accent after orange, yellow -> lime")
                check(agy?.agyPath == agyBin.path, "Antigravity records detected agyPath")
            } else {
                check(false, "shownPlan should return .create")
            }

            // 3d. Legacy Antigravity "hidden" -> omitted & recorded in dismissedDefaults
            let hiddenPlan = ToolMigrationPlanner.plan(ToolMigrationInput(
                fileState: .missing,
                codexFolder: codexDir.path,
                antigravityFolder: agyDir.path,
                antigravityBinaryCandidates: [agyBin.path],
                legacyAntigravityPreference: "hidden"
            ))
            if case .create(let doc) = hiddenPlan {
                check(doc.profiles.map(\.provider) == [.codex], "hidden plan omits Antigravity")
                check(doc.dismissedDefaults.contains("antigravity"), "hidden plan records antigravity in dismissedDefaults")
            } else {
                check(false, "hiddenPlan should return .create")
            }

            // 3e. Legacy Antigravity nil (folder + agyPath present) -> probeConsent: false
            let nilPlan = ToolMigrationPlanner.plan(ToolMigrationInput(
                fileState: .missing,
                codexFolder: codexDir.path,
                antigravityFolder: agyDir.path,
                antigravityBinaryCandidates: [agyBin.path],
                legacyAntigravityPreference: nil
            ))
            if case .create(let doc) = nilPlan {
                let agy = doc.profiles.first(where: { $0.provider == .antigravity })
                check(agy != nil, "nil legacy preference seeds Antigravity when folder + agyPath present")
                check(agy?.enabled == true && agy?.probeConsent == false && agy?.autoDiscovered == true && agy?.notify == false && agy?.iconHidden == true && agy?.menuBar == false,
                      "nil legacy Antigravity has probeConsent == false and auto-discovered defaults")
            } else {
                check(false, "nilPlan should return .create")
            }

            // 3f. dismissedDefaults prevents Codex and Antigravity seeding
            let dismissedPlan = ToolMigrationPlanner.plan(ToolMigrationInput(
                fileState: .missing,
                codexFolder: codexDir.path,
                antigravityFolder: agyDir.path,
                antigravityBinaryCandidates: [agyBin.path],
                legacyAntigravityPreference: "shown",
                dismissedDefaults: ["codex", "antigravity"]
            ))
            if case .create(let doc) = dismissedPlan {
                check(doc.profiles.isEmpty, "dismissedDefaults suppresses both Codex and Antigravity")
            } else {
                check(false, "dismissedPlan should return .create")
            }

            // 3g. Idempotent when tools.json is present
            let existing = ToolProfilesDocument(profiles: [], dismissedDefaults: ["codex"])
            let rerun = ToolMigrationPlanner.plan(ToolMigrationInput(
                fileState: .present(existing),
                codexFolder: codexDir.path,
                antigravityFolder: agyDir.path,
                antigravityBinaryCandidates: [agyBin.path],
                legacyAntigravityPreference: "shown"
            ))
            check(rerun == .alreadyMigrated, "a present tools.json returns .alreadyMigrated with zero changes")

            // 3h. Accent auto-pick & wrap-around
            let smallPalette = ["orange", "blue", "teal"]
            check(ToolMigrationPlanner.nextUnusedAccent(usedAccents: [], palette: smallPalette) == "orange", "first accent picked when none used")
            check(ToolMigrationPlanner.nextUnusedAccent(usedAccents: ["ORANGE"], palette: smallPalette) == "blue", "case-insensitive accent skip")
            check(ToolMigrationPlanner.nextUnusedAccent(usedAccents: ["orange", "blue", "teal", "orange"], palette: smallPalette) == "blue",
                  "least-used accent picked when palette exhausted")

            // 3i. Manual + Add profile defaults & canonical (provider, folder) duplicate rejection
            do {
                let manual = try ToolMigrationPlanner.makeManualProfile(
                    id: "tool-manual-cdx",
                    provider: .codex,
                    name: "Work Codex",
                    label: "WCD",
                    folder: codexDir.path + "/./",
                    usedAccents: ["orange"],
                    existingProfiles: []
                )
                check(manual.autoDiscovered == false, "manual profile autoDiscovered == false")
                check(manual.notify == true, "manual profile notify == true")
                check(manual.iconHidden == true, "manual profile iconHidden == true")
                check(manual.menuBar == false, "manual profile menuBar == false")
                check(manual.folder == codexDir.path, "manual profile stores lexically normalized folder")
                check(manual.accent == "yellow", "manual profile auto-picks next unused accent")

                // Duplicate with trailing slash & repeated slash rejected
                do {
                    _ = try ToolMigrationPlanner.makeManualProfile(
                        id: "tool-manual-dup",
                        provider: .codex,
                        name: "Dup Codex",
                        label: "DUP",
                        folder: codexDir.path + "//",
                        existingProfiles: [manual]
                    )
                    check(false, "duplicate (provider, folder) should be rejected")
                } catch ManualProfileValidationError.duplicateProfile(let provider, let canonical) {
                    check(provider == .codex && canonical == codexDir.path, "duplicateProfile error reports canonical folder")
                }

                // Different provider with same folder is allowed
                let agySameFolder = try ToolMigrationPlanner.makeManualProfile(
                    id: "tool-manual-agy-same",
                    provider: .antigravity,
                    name: "AGY Same",
                    label: "AGS",
                    folder: codexDir.path,
                    existingProfiles: [manual]
                )
                check(agySameFolder.provider == .antigravity, "different provider with same folder is not a duplicate")
            } catch {
                check(false, "unexpected error in manual profile check: \(error)")
            }
        }
    }

    static func testMigrationFileState() {
        withTempDir { dir in
            let codexDir = dir.appendingPathComponent("codex-home", isDirectory: true)
            try makeCodexHome(codexDir)
            let base = dir.appendingPathComponent("store", isDirectory: true)
            let store = ToolProfilesStore(baseFolder: base)

            func plan() -> ToolMigrationPlan {
                ToolMigrationPlanner.plan(ToolMigrationInput(
                    fileState: ToolMigrationPlanner.inspectStoreFileState(at: store),
                    codexFolder: codexDir.path
                ))
            }
            @MainActor func checkUnreadable(_ what: String, line: Int = #line) {
                if case .unreadable = ToolMigrationPlanner.inspectStoreFileState(at: store) {
                    check(true, what)
                } else {
                    check(false, "\(what): expected .unreadable", line: line)
                }
                if case .unreadableExistingFile(let reason) = plan() {
                    check(!reason.isEmpty, "\(what): the plan says why", line: line)
                } else {
                    check(false, "\(what): expected .unreadableExistingFile, never .create", line: line)
                }
            }

            // Missing: no folder yet, and a folder without the file
            check(ToolMigrationPlanner.inspectStoreFileState(at: store) == .missing, "no folder: missing")
            try makeDir(base)
            check(ToolMigrationPlanner.inspectStoreFileState(at: store) == .missing, "no file: missing")
            guard case .create(let doc) = plan() else {
                check(false, "a missing file is created")
                return
            }
            check(doc.profiles.map(\.provider) == [.codex], "the created document seeds Codex")

            // Present, also when it lists nothing
            try store.save(ToolProfilesDocument())
            check(ToolMigrationPlanner.inspectStoreFileState(at: store) == .present(ToolProfilesDocument()), "an empty document is present")
            check(plan() == .alreadyMigrated, "a present file is never migrated again")

            // Unreadable: corrupt, empty, no permission, a symlink (dangling too), a folder
            try makeFile(store.toolsURL, "{ \"profiles\": [")
            checkUnreadable("corrupt tools.json")
            check(try String(contentsOf: store.toolsURL, encoding: .utf8) == "{ \"profiles\": [", "the corrupt file is left as it was")
            try makeFile(store.toolsURL, "")
            checkUnreadable("empty tools.json")
            if Darwin.geteuid() != 0 {
                try makeFile(store.toolsURL, "{}", mode: 0o000)
                checkUnreadable("tools.json without read permission")
            }
            try FileManager.default.removeItem(at: store.toolsURL)
            let elsewhere = dir.appendingPathComponent("elsewhere.json")
            try FileManager.default.createSymbolicLink(at: store.toolsURL, withDestinationURL: elsewhere)
            checkUnreadable("dangling symlink at tools.json")
            try makeFile(elsewhere, "{}")
            checkUnreadable("symlink at tools.json")
            try FileManager.default.removeItem(at: store.toolsURL)
            try makeDir(store.toolsURL)
            checkUnreadable("folder at tools.json")

            // The store's folder a symlink: the file only looks missing
            try FileManager.default.removeItem(at: base)
            try FileManager.default.createSymbolicLink(at: base, withDestinationURL: dir.appendingPathComponent("nowhere"))
            checkUnreadable("dangling symlink at the store's folder")
        }
    }

    static func testManualProfileValidation() {
        let taken = ToolProfileEntry(id: "tool-taken", provider: .codex, name: "Taken", label: "TKN", folder: "/opt/mock/taken")

        func error(id: String = "tool-new", folder: String = "/opt/mock/new", agyPath: String? = nil) -> ManualProfileValidationError? {
            do {
                _ = try ToolMigrationPlanner.makeManualProfile(
                    id: id, provider: .antigravity, name: "New", label: "NEW", folder: folder, agyPath: agyPath, existingProfiles: [taken]
                )
                return nil
            } catch {
                return error as? ManualProfileValidationError
            }
        }

        check(error() == nil, "a valid manual profile is made")
        for bad in ["", "../escape", "a/b", ".hidden", "with space", "ünï", String(repeating: "x", count: 129)] {
            check(error(id: bad) == .invalidID(bad), "invalid ID refused: '\(bad.prefix(20))'")
        }
        check(error(id: "tool-taken") == .duplicateID("tool-taken"), "duplicate ID refused, whatever the provider and folder")
        check(error(id: "Tool-Taken") == .duplicateID("Tool-Taken"), "an ID that differs only in case refused")
        for bad in ["", "agy", "/opt/mock/../agy", "/opt/mock/agy\0"] {
            check(error(agyPath: bad) == .invalidAgyPath(bad), "invalid agyPath refused, not dropped")
        }
        let made = try? ToolMigrationPlanner.makeManualProfile(
            id: "tool-new", provider: .antigravity, name: "New", label: "NEW", folder: "/opt/mock/new", agyPath: "/opt/mock//bin/./agy"
        )
        check(made?.agyPath == "/opt/mock/bin/agy", "a valid agyPath is normalized")
    }

    // MARK: 4. actor ToolProfileCollector

    static func testProfileCollectorGateAndSerialization() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let p1 = ToolProfileEntry(id: "tool-c1", provider: .codex, name: "Codex 1", label: "C1", folder: "/opt/mock/c1")
            let p2 = ToolProfileEntry(id: "tool-c2", provider: .codex, name: "Codex 2", label: "C2", folder: "/opt/mock/c2")
            let p3 = ToolProfileEntry(id: "tool-c3", provider: .codex, name: "Codex 3", label: "C3", folder: "/opt/mock/c3")
            let p4 = ToolProfileEntry(id: "tool-c4", provider: .codex, name: "Codex 4", label: "C4", folder: "/opt/mock/c4")
            let pDisabled = ToolProfileEntry(id: "tool-off", provider: .codex, name: "Off", label: "OFF", enabled: false)
            let pUnconsented = ToolProfileEntry(id: "tool-agy-no", provider: .antigravity, name: "AGY", label: "AGY", enabled: true, probeConsent: false)
            let pUnsupported = ToolProfileEntry(id: "tool-fut", provider: .unsupported("future-ai"), name: "Future", label: "FUT", enabled: true, probeConsent: true)

            try store.save(ToolProfilesDocument(profiles: [p1, p2, p3, p4, pDisabled, pUnconsented, pUnsupported]))

            let recorder = ConcurrencyRecorder()
            let fixedNow = Date(timeIntervalSince1970: 1_750_001_000)

            let collector = ToolProfileCollector(
                store: store,
                clock: { fixedNow },
                runner: { profile in
                    await recorder.enter(profile.id)
                    try? await Task.sleep(nanoseconds: 25_000_000) // 25 ms overlap window
                    await recorder.leave()
                    return .ok(
                        limits: [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 42, active: true)],
                        seatKey: "local-\(profile.id)"
                    )
                }
            )

            // Gate enforcement: runner must never be invoked for gated profiles
            let rOff = await collector.collect(profile: pDisabled)
            let rNoConsent = await collector.collect(profile: pUnconsented)
            let rUnsupported = await collector.collect(profile: pUnsupported)
            check(rOff == .denied(profileID: pDisabled.id, reason: .disabled), "collector denies disabled profile")
            check(rNoConsent == .denied(profileID: pUnconsented.id, reason: .missingProbeConsent), "collector denies unconsented Antigravity")
            check(rUnsupported == .denied(profileID: pUnsupported.id, reason: .unsupportedProvider), "collector denies unsupported provider")
            check(await recorder.invocationOrder.isEmpty, "runner was NEVER invoked for gated profiles")

            // Concurrent serialization: fire 4 overlapping collect calls; maxObserved must be 1
            async let a = collector.collect(profile: p1)
            async let b = collector.collect(profile: p2)
            async let c = collector.collect(profile: p3)
            async let d = collector.collect(profileID: p4.id)
            let results = await [a, b, c, d]

            for res in results {
                if case .collected(let rec) = res {
                    check(rec.state == "ok", "serialized collect persisted status ok for \(rec.profileID)")
                } else {
                    check(false, "expected .collected, got \(res)")
                }
            }
            check(await recorder.maxObserved == 1, "actor ToolProfileCollector strictly serialized concurrent runs (maxObserved == 1)")
            check(await recorder.invocationOrder.sorted() == [p1.id, p2.id, p3.id, p4.id], "all 4 eligible runs executed")

            let statusURL = try store.statusURL(for: p1.id)
            check(posixMode(at: statusURL.path) == 0o600, "collected tool-status file has strict 0600 permissions")
            check(posixMode(at: store.statusDirectoryURL.path) == 0o700, "tool-status directory has strict 0700 permissions")
        }
    }

    static func testProfileCollectorSeatKeyPreservesConcurrentEdits() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let initial = ToolProfileEntry(
                id: "tool-agy-edit",
                provider: .antigravity,
                name: "Antigravity",
                label: "AGY",
                accent: "blue",
                autoDiscovered: true,
                notify: false,
                folder: "/opt/mock/agy",
                hiddenGroups: [],
                probeConsent: true,
                cachedSeatKey: nil
            )
            try store.save(ToolProfilesDocument(profiles: [initial]))

            let runnerEntered = AsyncGate()
            let allowRunnerFinish = AsyncGate()

            let collector = ToolProfileCollector(
                store: store,
                clock: { Date(timeIntervalSince1970: 1_750_002_000) },
                runner: { _ in
                    await runnerEntered.open()
                    await allowRunnerFinish.wait()
                    return .ok(
                        limits: [ToolLimitWindow(group: "group:gemini", kind: .fiveHour, usedPercent: 30, active: true)],
                        seatKey: "local-agy-seat-777"
                    )
                }
            )

            let collectTask = Task { await collector.collect(profile: initial) }
            await runnerEntered.wait()

            // Concurrent user edits while runner is in flight
            try store.edit { doc in
                doc.profiles[0].name = "Personal Antigravity"
                doc.profiles[0].notify = true
                doc.profiles[0].hiddenGroups = ["group:claude-gpt"]
                doc.profiles[0].accent = "purple"
            }

            await allowRunnerFinish.open()
            let result = await collectTask.value

            if case .collected(let rec) = result {
                check(rec.cachedSeatKey == "local-agy-seat-777", "status record carries new seatKey")
            } else {
                check(false, "expected .collected after concurrent edit, got \(result)")
            }

            let reloaded = try store.load()
            guard let updated = reloaded.profiles.first(where: { $0.id == initial.id }) else {
                check(false, "profile missing after collector edit")
                return
            }
            check(updated.cachedSeatKey == "local-agy-seat-777", "cachedSeatKey updated in tools.json")
            check(updated.name == "Personal Antigravity", "concurrent user edit to name preserved")
            check(updated.notify == true, "concurrent user edit to notify preserved")
            check(updated.hiddenGroups == ["group:claude-gpt"], "concurrent user edit to hiddenGroups preserved")
            check(updated.accent == "purple", "concurrent user edit to accent preserved")

            // Empty/whitespace seatKey must NOT overwrite existing cachedSeatKey
            let emptyKeyCollector = ToolProfileCollector(
                store: store,
                clock: { Date(timeIntervalSince1970: 1_750_003_000) },
                runner: { _ in
                    .ok(limits: [], seatKey: "   ")
                }
            )
            _ = await emptyKeyCollector.collect(profile: updated)
            let afterEmpty = try store.load().profiles.first(where: { $0.id == initial.id })
            check(afterEmpty?.cachedSeatKey == "local-agy-seat-777", "empty seatKey leaves existing cachedSeatKey untouched")
        }
    }

    static func testProfileCollectorDropsStaleSource() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let initial = ToolProfileEntry(id: "tool-moved", provider: .codex, name: "Codex", label: "CDX", folder: "/opt/mock/old")
            let changes: [(String, @Sendable (inout ToolProfileEntry) -> Void)] = [
                ("another folder", { $0.folder = "/opt/mock/new" }),
                ("another command", { $0.agyPath = "/opt/mock/agy" }),
                ("turned off", { $0.enabled = false }),
            ]
            for (what, change) in changes {
                try? store.save(ToolProfilesDocument(profiles: [initial]))
                let entered = AsyncGate(), finish = AsyncGate()
                let collector = ToolProfileCollector(store: store, runner: { _ in
                    await entered.open()
                    await finish.wait()
                    return .ok(limits: [], seatKey: "local-old-seat")
                })
                let task = Task { await collector.collect(profileID: initial.id) }
                await entered.wait()
                _ = try? store.edit { change(&$0.profiles[0]) }
                await finish.open()
                let result = await task.value
                check(result == .superseded(profileID: initial.id), "\(what) while it is read: dropped (\(result))")
                check((try? store.loadStatus(for: initial.id)) == nil && (try? store.load())?.profiles.first?.cachedSeatKey == nil,
                      "\(what): neither a status nor a seat key is written")
            }

            // a new folder is due at once, whenever the old one was read
            try? store.save(ToolProfilesDocument(profiles: [initial]))
            let script = OutcomeScript(.ok(limits: []))
            let collector = ToolProfileCollector(store: store, runner: { _ in await script.run() })
            _ = await collector.collect(profileID: initial.id)
            _ = try? store.edit { $0.profiles[0].folder = "/opt/mock/new" }
            _ = await collector.collect(profileID: initial.id)
            let runs = await script.runs
            check(runs == 2, "another folder is read at once (\(runs))")
        }
    }

    static func testProfileCollectorCloseDrainZeroPostCloseWrites() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let p1 = ToolProfileEntry(id: "tool-drain-1", provider: .codex, name: "Codex 1", label: "D1")
            let p2 = ToolProfileEntry(id: "tool-drain-2", provider: .codex, name: "Codex 2", label: "D2")
            try store.save(ToolProfilesDocument(profiles: [p1, p2]))

            let runnerEntered = AsyncGate()
            let allowRunnerFinish = AsyncGate()
            let recorder = ConcurrencyRecorder()

            // (a grace far longer than the test: close() can only return because the runner did)
            let collector = ToolProfileCollector(
                store: store,
                runnerTimeout: 3600,
                cancellationGrace: 3600,
                clock: { Date(timeIntervalSince1970: 1_750_004_000) },
                runner: { profile in
                    await recorder.enter(profile.id)
                    await runnerEntered.open()
                    await allowRunnerFinish.wait()
                    await recorder.leave()
                    return .ok(
                        limits: [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 55, active: true)],
                        seatKey: "local-should-not-write"
                    )
                }
            )

            // Start p1 (in-flight), queue p2 behind it, then call close()
            let inFlightTask = Task { await collector.collect(profile: p1) }
            await runnerEntered.wait()

            let queuedTask = Task { await collector.collect(profile: p2) }
            await until("p2 queues behind p1") { await collector.queuedCount == 1 }

            let closeCompleted = AsyncGate()
            let closeTask = Task {
                await collector.close()
                await closeCompleted.open()
            }

            // close() turns the queue away at once, but itself waits for the runner, which is still blocked
            await until("close() begins") { await collector.isClosed }
            let r2 = await queuedTask.value
            check(!(await closeCompleted.isOpen), "close() waits while the runner is in flight")

            // Release the in-flight runner and wait for close() to return
            await allowRunnerFinish.open()
            await closeTask.value

            let r1 = await inFlightTask.value

            check(r1 == .skippedClosed(profileID: p1.id), "in-flight collect aborts before writing when closed")
            check(r2 == .skippedClosed(profileID: p2.id), "queued collect skipped when closed")
            check(await recorder.invocationOrder == [p1.id], "queued runner never started after close()")
            check(try store.loadStatus(for: p1.id) == nil, "zero status written for p1 during close drain")
            check(try store.loadStatus(for: p2.id) == nil, "zero status written for p2 during close drain")
            check(try store.load().profiles.first(where: { $0.id == p1.id })?.cachedSeatKey == nil,
                  "zero cachedSeatKey written to tools.json during close drain")

            // Remove store directory completely and prove post-close calls do ZERO writes or recreation
            try FileManager.default.removeItem(at: dir)
            let rAfter = await collector.collect(profile: p1)
            let dueAfter = await collector.collectDue()
            check(rAfter == .skippedClosed(profileID: p1.id), "post-close collect returns .skippedClosed")
            check(dueAfter.isEmpty, "post-close collectDue returns empty")
            check(!FileManager.default.fileExists(atPath: dir.path), "zero writes / directory recreation after close()")
        }
    }

    static func testProfileCollectorCollectDue() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let now = Date(timeIntervalSince1970: 1_750_005_000)

            let pDue = ToolProfileEntry(id: "tool-due", provider: .codex, name: "Due", label: "DUE", pollMinutes: 5)
            let pFresh = ToolProfileEntry(id: "tool-fresh", provider: .codex, name: "Fresh", label: "FRS", pollMinutes: 10)
            let pGated = ToolProfileEntry(id: "tool-gated", provider: .antigravity, name: "AGY", label: "AGY", probeConsent: false)
            try store.save(ToolProfilesDocument(profiles: [pDue, pFresh, pGated]))
            try store.saveStatus(ToolStatusRecord(profileID: pFresh.id, provider: .codex, state: "ok", updatedAt: now.addingTimeInterval(-60)))

            let recorder = ConcurrencyRecorder()
            let collector = ToolProfileCollector(
                store: store,
                clock: { now },
                runner: { profile in
                    await recorder.enter(profile.id)
                    await recorder.leave()
                    return .ok(limits: [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 18, active: true)])
                }
            )

            let results = await collector.collectDue()
            check(results.count == 3, "collectDue reports outcome for each profile")
            check(await recorder.invocationOrder == [pDue.id], "collectDue invokes runner only for due eligible profile")
            if case .collected(let rec) = results[0] {
                check(rec.profileID == pDue.id, "first profile collected")
            } else {
                check(false, "expected pDue to collect, got \(results[0])")
            }
            if case .notDue(let id, _) = results[1] {
                check(id == pFresh.id, "fresh profile reported .notDue")
            } else {
                check(false, "expected pFresh .notDue, got \(results[1])")
            }
            check(results[2] == .denied(profileID: pGated.id, reason: .missingProbeConsent), "gated profile reported .denied")
        }
    }

    static let okLimits = [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 40, active: true)]

    /// Whatever changed in tools.json while a call waited for its turn counts when the turn comes.
    static func testProfileCollectorReloadsQueuedProfiles() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let blocker = ToolProfileEntry(id: "tool-first", provider: .codex, name: "First", label: "1ST")
            let revoked = ToolProfileEntry(id: "tool-revoked", provider: .antigravity, name: "AGY", label: "AGY", folder: "/opt/mock/agy", probeConsent: true)
            let disabled = ToolProfileEntry(id: "tool-disabled", provider: .codex, name: "Off", label: "OFF")
            let removed = ToolProfileEntry(id: "tool-removed", provider: .codex, name: "Gone", label: "GON")
            let moved = ToolProfileEntry(id: "tool-moved", provider: .antigravity, name: "Moved", label: "MOV", folder: "/opt/mock/old",
                                         agyPath: "/opt/mock/old/agy", probeConsent: true)
            let slower = ToolProfileEntry(id: "tool-slower", provider: .codex, name: "Slower", label: "SLO", pollMinutes: 1)
            let now = Date(timeIntervalSince1970: 1_750_006_000)
            try store.save(ToolProfilesDocument(profiles: [blocker, revoked, disabled, removed, moved, slower]))
            try store.saveStatus(ToolStatusRecord(profileID: slower.id, provider: .codex, state: "ok", updatedAt: now.addingTimeInterval(-120)))

            let entered = AsyncGate(), release = AsyncGate()
            let recorder = ConcurrencyRecorder()
            let collector = ToolProfileCollector(
                store: store,
                clock: { now },
                runner: { profile in
                    await recorder.enter("\(profile.id) \(profile.folder) \(profile.agyPath ?? "-")")
                    if profile.id == "tool-first" {
                        await entered.open()
                        await release.wait()
                    }
                    await recorder.leave()
                    return .ok(limits: [])
                }
            )

            let first = Task { await collector.collect(profile: blocker) }
            await entered.wait()
            var queued: [Task<ToolCollectionResult, Never>] = []
            for profile in [revoked, disabled, removed, moved, slower] {
                queued.append(Task { await collector.collect(profile: profile) })
                await until("\(profile.id) queues") { await collector.queuedCount == queued.count }
            }

            try store.edit { doc in
                for i in doc.profiles.indices {
                    switch doc.profiles[i].id {
                    case revoked.id: doc.profiles[i].probeConsent = false
                    case disabled.id: doc.profiles[i].enabled = false
                    case moved.id:
                        doc.profiles[i].folder = "/opt/mock/new"
                        doc.profiles[i].agyPath = "/opt/mock/new/agy"
                    case slower.id: doc.profiles[i].pollMinutes = 60
                    default: break
                    }
                }
            }
            try store.removeProfile(id: removed.id)
            await release.open()

            if case .collected = await first.value { check(true, "first") } else { check(false, "the profile in flight is collected") }
            check(await queued[0].value == .denied(profileID: revoked.id, reason: .missingProbeConsent), "consent revoked while queued: denied")
            check(await queued[1].value == .denied(profileID: disabled.id, reason: .disabled), "disabled while queued: denied")
            check(await queued[2].value == .profileRemoved(profileID: removed.id), "removed while queued: profileRemoved")
            if case .collected = await queued[3].value { check(true, "moved") } else { check(false, "a moved profile is collected") }
            check(await queued[4].value == .notDue(profileID: slower.id, nextDueDate: now.addingTimeInterval(3480)),
                  "a longer interval set while queued counts")
            check(await recorder.invocationOrder == ["tool-first  -", "tool-moved /opt/mock/new /opt/mock/new/agy"],
                  "only allowed profiles ran, with the folder and agyPath of the reloaded profile")
        }
    }

    static func testProfileCollectorRunnerTimeout() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let hung = ToolProfileEntry(id: "tool-hung", provider: .codex, name: "Hung", label: "HNG")
            let next = ToolProfileEntry(id: "tool-next", provider: .codex, name: "Next", label: "NXT")
            let now = Date(timeIntervalSince1970: 1_750_007_000)
            try store.save(ToolProfilesDocument(profiles: [hung, next]))
            let goodTime = now.addingTimeInterval(-7200)
            try store.saveStatus(ToolStatusRecord(profileID: hung.id, provider: .codex, state: "ok", updatedAt: goodTime, limits: okLimits, creditsRemaining: 7))

            let release = AsyncGate(), sawCancellation = AsyncGate(), lateReturn = AsyncGate()
            let collector = ToolProfileCollector(
                store: store,
                runnerTimeout: 0.05,
                clock: { now },
                runner: { profile in
                    guard profile.id == "tool-hung" else { return .ok(limits: []) }
                    await release.wait()
                    if Task.isCancelled { await sawCancellation.open() }
                    await lateReturn.open()
                    return .ok(limits: [], seatKey: "local-too-late")
                }
            )

            let results = await collector.collectDue()
            check(results.first == .timedOut(profileID: hung.id), "a hung runner times out")
            if case .collected? = results.last { check(true, "next") } else { check(false, "the next profile is collected after a timeout") }
            check(!(await lateReturn.isOpen), "the hung runner is still hanging then")

            let status = try store.loadStatus(for: hung.id)
            check(status?.state == "error" && status?.problem == "Timed out after 0.05 s", "the timeout is recorded as a failure")
            check(status?.limits == okLimits && status?.creditsRemaining == 7 && status?.updatedAt == goodTime, "the last good reading stays")
            check(status.flatMap { ToolAttemptTimestamp.lastAttempt(in: $0) } == now, "the timeout counts as an attempt")
            check(await collector.collect(profile: hung) == .notDue(profileID: hung.id, nextDueDate: now.addingTimeInterval(300)),
                  "a timed out profile waits for its interval")

            // What the runner returns after its deadline goes nowhere
            await release.open()
            await lateReturn.wait()
            check(await sawCancellation.isOpen, "the late runner had been cancelled")
            await collector.close()
            check(try store.loadStatus(for: hung.id) == status, "a late outcome isn't written")
            check(try store.load().profiles[0].cachedSeatKey == nil, "nor is a late seat key")
        }
    }

    static func testProfileCollectorCloseWithHungRunner() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let profile = ToolProfileEntry(id: "tool-hung", provider: .codex, name: "Hung", label: "HNG")
            try store.save(ToolProfilesDocument(profiles: [profile]))

            // One that heeds its cancellation: close() needs neither its hour of sleep nor the grace
            let sleeping = AsyncGate()
            let polite = ToolProfileCollector(store: store, runnerTimeout: 3600, cancellationGrace: 3600, runner: { _ in
                await sleeping.open()
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
                return .ok(limits: [], seatKey: "local-closed")
            })
            let politeTask = Task { await polite.collect(profile: profile) }
            await sleeping.wait()
            await polite.close()
            check(await politeTask.value == .skippedClosed(profileID: profile.id), "close() cancels the runner")
            await polite.close()
            check(await polite.isClosed, "close() twice is fine")

            // One that ignores it: close() leaves it behind after the grace
            let hanging = AsyncGate(), release = AsyncGate(), finished = AsyncGate()
            let stubborn = ToolProfileCollector(store: store, runnerTimeout: 3600, cancellationGrace: 0.05, runner: { _ in
                await hanging.open()
                await release.wait()
                await finished.open()
                return .ok(limits: [], seatKey: "local-closed")
            })
            let stubbornTask = Task { await stubborn.collect(profile: profile) }
            await hanging.wait()
            await stubborn.close()
            check(!(await finished.isOpen), "close() returns although the runner still hangs")
            check(await stubbornTask.value == .skippedClosed(profileID: profile.id), "the call ends too")
            await release.open()
            await finished.wait()
            _ = await stubborn.isClosed // (the late runner's report has had its turn on the actor, or finds nothing)
            check(try store.loadStatus(for: profile.id) == nil, "nothing written by either")
            check(try store.load().profiles[0].cachedSeatKey == nil, "no seat key written by either")
        }
    }

    static func testProfileCollectorCancellation() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let p1 = ToolProfileEntry(id: "tool-1", provider: .codex, name: "One", label: "1")
            let p2 = ToolProfileEntry(id: "tool-2", provider: .codex, name: "Two", label: "2")
            let p3 = ToolProfileEntry(id: "tool-3", provider: .codex, name: "Three", label: "3")
            try store.save(ToolProfilesDocument(profiles: [p1, p2, p3]))

            let entered = AsyncGate(), release = AsyncGate(), sleeping = AsyncGate()
            let recorder = ConcurrencyRecorder()
            let collector = ToolProfileCollector(store: store, runnerTimeout: 3600, cancellationGrace: 3600, runner: { profile in
                await recorder.enter(profile.id)
                if profile.id == "tool-1" {
                    await entered.open()
                    await release.wait()
                } else if profile.id == "tool-3" {
                    await sleeping.open()
                    try? await Task.sleep(nanoseconds: 3_600_000_000_000)
                }
                await recorder.leave()
                return .ok(limits: [])
            })

            // Cancelled in the queue: ends at once, while p1 still runs
            let first = Task { await collector.collect(profile: p1) }
            await entered.wait()
            let queued = Task { await collector.collect(profile: p2) }
            await until("p2 queues") { await collector.queuedCount == 1 }
            queued.cancel()
            check(await queued.value == .cancelled(profileID: p2.id), "a cancelled waiter returns .cancelled")
            check(await collector.queuedCount == 0, "and leaves the queue")
            check(await recorder.active == 1, "while the profile before it still runs")

            // Cancelled before it asked
            let asked = AsyncGate()
            let early = Task {
                await asked.wait()
                return await collector.collect(profile: p2)
            }
            early.cancel()
            await asked.open()
            check(await early.value == .cancelled(profileID: p2.id), "a call from a cancelled task doesn't queue")

            await release.open()
            if case .collected = await first.value { check(true, "p1") } else { check(false, "p1 is not affected") }

            // Cancelled in flight: the runner is cancelled, nothing is written, the turn is given back
            let running = Task { await collector.collect(profile: p3) }
            await sleeping.wait()
            running.cancel()
            check(await running.value == .cancelled(profileID: p3.id), "a call cancelled in flight returns .cancelled")
            check(try store.loadStatus(for: p3.id) == nil, "and writes nothing")
            check(await recorder.invocationOrder == [p1.id, p3.id], "the runner never saw the cancelled waiter")
            if case .collected = await collector.collect(profile: p2) { check(true, "p2") } else { check(false, "the turn is free again") }
        }
    }

    /// Every file under `dir` with its contents.
    static func contents(of dir: URL) -> [String: Data] {
        var files: [String: Data] = [:]
        for case let path as String in FileManager.default.enumerator(atPath: dir.path) ?? .init() {
            if let data = FileManager.default.contents(atPath: dir.appendingPathComponent(path).path) { files[path] = data }
        }
        return files
    }

    /// p1 ends and hands its turn to p2 while close() (and, every third time, a cancellation of p2) comes in. Whoever is
    /// first, close() returns, and nothing starts or is written after it.
    static func testProfileCollectorHandoffCloseRace() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let p1 = ToolProfileEntry(id: "tool-1", provider: .codex, name: "One", label: "1")
            let p2 = ToolProfileEntry(id: "tool-2", provider: .codex, name: "Two", label: "2")
            try store.save(ToolProfilesDocument(profiles: [p1, p2]))
            let clock = TestClock(Date(timeIntervalSince1970: 1_750_008_000))

            for round in 0..<90 {
                clock.advance(3600)
                let entered = AsyncGate(), release = AsyncGate()
                let recorder = ConcurrencyRecorder()
                let collector = ToolProfileCollector(store: store, cancellationGrace: 3600, clock: { clock.now }, runner: { profile in
                    await recorder.enter(profile.id)
                    if profile.id == "tool-1" {
                        await entered.open()
                        await release.wait()
                    }
                    await recorder.leave()
                    return .ok(limits: [], seatKey: "local-\(round)")
                })
                let first = Task { await collector.collect(profile: p1) }
                await entered.wait()
                let second = Task { await collector.collect(profile: p2) }
                await until("p2 queues") { await collector.queuedCount == 1 }

                let releasing = Task.detached { await release.open() }
                if round % 3 == 0 { second.cancel() }
                // (the store writes of p1 take a few ms: a later close() meets the handoff, an early one the runner)
                if round % 2 == 0 { try? await Task.sleep(nanoseconds: UInt64(round) * 200_000) }
                await collector.close()

                let runs = await recorder.invocationOrder
                let files = contents(of: dir)
                await releasing.value
                let r1 = await first.value, r2 = await second.value
                check(await recorder.invocationOrder == runs, "round \(round): no runner starts after close()")
                check(contents(of: dir) == files, "round \(round): nothing written after close()")
                for (result, id) in [(r1, p1.id), (r2, p2.id)] {
                    switch result {
                    case .collected(let record): check(record.profileID == id, "round \(round): collected before close()")
                    case .skippedClosed(id), .cancelled(id): check(true, "turned away")
                    default: check(false, "round \(round): unexpected \(result)")
                    }
                }
                check(await recorder.maxObserved == 1, "round \(round): never two at once")
            }
        }
    }

    static func testProfileCollectorAttemptScheduling() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let profile = ToolProfileEntry(id: "tool-cdx", provider: .codex, name: "Codex", label: "CDX", pollMinutes: 5)
            try store.save(ToolProfilesDocument(profiles: [profile]))
            let start = Date(timeIntervalSince1970: 1_750_009_000)
            let clock = TestClock(start)
            let observed = start.addingTimeInterval(-3 * 3600)
            let script = OutcomeScript(.ok(limits: okLimits, creditsRemaining: 12.5, creditsCurrency: "USD", seatKey: "local-seat", collectedAt: observed))
            func newCollector(gap: TimeInterval = 10) -> ToolProfileCollector {
                ToolProfileCollector(store: store, minForcedGap: gap, clock: { clock.now }, runner: { _ in await script.run() })
            }
            @MainActor func record(_ result: ToolCollectionResult, line: Int = #line) -> ToolStatusRecord? {
                if case .collected(let record) = result { return record }
                check(false, "expected .collected, got \(result)", line: line)
                return nil
            }
            let collector = newCollector()

            // A reading 3 h old: its own time is kept, and the next run is an interval from the attempt
            let old = record(await collector.collect(profile: profile))
            check(old?.updatedAt == observed, "updatedAt is when the reading was observed")
            check(old.flatMap { ToolAttemptTimestamp.lastAttempt(in: $0) } == start, "lastAttemptAt is when it was tried")
            check(try await collector.nextDueDate() == start.addingTimeInterval(300), "next due an interval after the attempt")
            check(await collector.collect(profile: profile) == .notDue(profileID: profile.id, nextDueDate: start.addingTimeInterval(300)),
                  "an old reading doesn't make the profile due at once (force is off by default)")
            check(await collector.collect(profileID: profile.id) == .notDue(profileID: profile.id, nextDueDate: start.addingTimeInterval(300)),
                  "nor when named by its ID")
            check(try await newCollector().nextDueDate() == start.addingTimeInterval(300), "a new collector reads it from the status file")
            check(await script.runs == 1, "one run so far")

            // A failure changes the state only
            clock.advance(300)
            await script.set(ToolCollectionOutcome(state: "error", limits: [], problem: "offline", collectedAt: clock.now))
            let failed = record(await collector.collect(profile: profile))
            check(failed?.state == "error" && failed?.problem == "offline", "the failure is recorded")
            check(failed?.limits == okLimits && failed?.creditsRemaining == 12.5 && failed?.creditsCurrency == "USD", "limits and credits stay")
            check(failed?.updatedAt == observed, "and the time they were observed")
            check(failed?.cachedSeatKey == "local-seat", "and the seat key")
            check(try await collector.nextDueDate() == start.addingTimeInterval(600), "a failure counts as an attempt")
            check(try store.loadStatus(for: profile.id) == failed, "the file holds the same")

            // force skips the interval, not the gap
            clock.advance(9)
            check(await collector.collect(profile: profile, force: true) == .notDue(profileID: profile.id, nextDueDate: start.addingTimeInterval(310)),
                  "forced 9 s after an attempt: refused")
            check(await newCollector().collect(profile: profile, force: true) == .notDue(profileID: profile.id, nextDueDate: start.addingTimeInterval(310)),
                  "by a new collector too")
            clock.advance(1)
            await script.set(.failure(problem: "signed out", seatKey: " local-other "))
            let forced = record(await collector.collect(profile: profile, force: true))
            check(forced?.cachedSeatKey == "local-other" && forced?.limits == okLimits, "forced 10 s after: runs, and a new seat key replaces the old")
            check(try store.load().profiles[0].cachedSeatKey == "local-other", "in tools.json too")
            check(await collector.collect(profile: profile) == .notDue(profileID: profile.id, nextDueDate: start.addingTimeInterval(610)),
                  "unforced still waits for the interval")
            await script.set(.ok(limits: []))
            let recovered = record(await newCollector(gap: -5).collect(profile: profile, force: true))
            check(recovered?.limits == [] && recovered?.problem == nil && recovered?.updatedAt == clock.now, "a success replaces it all; a gap below 0 is none")

            // A status that can't be written doesn't make the collector spin
            try FileManager.default.removeItem(at: store.statusDirectoryURL)
            try makeFile(store.statusDirectoryURL, "in the way")
            clock.advance(600)
            let runs = await script.runs
            if case .storeFailed = await collector.collect(profile: profile) { check(true, "store") } else { check(false, "expected .storeFailed") }
            check(await collector.collect(profile: profile) == .notDue(profileID: profile.id, nextDueDate: clock.now.addingTimeInterval(300)),
                  "the collector remembers the attempt itself")
            check(await script.runs == runs + 1, "one run, not two")

            // The clock set back beyond the skew: due again instead of stalling
            clock.advance(-86_400)
            if case .notDue = await collector.collect(profile: profile) { check(false, "a future attempt must not stall the profile") }
            check(await script.runs == runs + 2, "it ran")
        }
    }

    // MARK: 5. ToolAlertEvaluator

    /// Evaluates a reading taken this moment, before any of the test's windows reset.
    static func evaluateFresh(
        profile: ToolProfileEntry,
        windows: [ToolLimitWindow],
        config: ToolAlertConfig,
        priorState: ToolAlertState = ToolAlertState()
    ) -> ToolAlertEvaluation {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        return ToolAlertEvaluator.evaluate(
            profile: profile, windows: windows, observedAt: now, now: now, config: config, priorState: priorState
        )
    }

    static func armed(_ state: ToolAlertState) -> Set<ToolAlertSlotKey> {
        Set(state.slots.filter(\.value.isArmed).keys)
    }

    /// One slot followed over time: `step` feeds a reading and gives the alerts it caused.
    struct AlertRun {
        var now = Date(timeIntervalSince1970: 1_750_000_000)
        var state = ToolAlertState()
        var config = ToolAlertConfig()

        static let profile = ToolProfileEntry(id: "alert-cdx", provider: .codex, name: "Codex", label: "CDX", notify: true)

        mutating func step(
            _ used: Double, active: Bool = true, resetsAt: Date?, age: TimeInterval? = 0, line: Int = #line
        ) -> [ToolAlertKind] {
            let result = ToolAlertEvaluator.evaluate(
                profile: Self.profile,
                windows: [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: used, resetsAt: resetsAt, active: active)],
                observedAt: age.map { now.addingTimeInterval(-$0) },
                now: now,
                config: config,
                priorState: state
            )
            state = result.nextState
            return result.events.map(\.kind)
        }
    }

    static func testAlertWindows() {
        let reset = Date(timeIntervalSince1970: 1_750_010_000)
        let nextReset = reset.addingTimeInterval(5 * 3600)

        let clamped = ToolAlertConfig(hysteresisMargin: 80, resetJitterTolerance: -1, maxReadingAge: 0, maxClockSkew: -1)
        check(clamped.hysteresisMargin == 50 && clamped.resetJitterTolerance == 0 && clamped.maxReadingAge == 1800 && clamped.maxClockSkew == 0,
              "config values are kept in range")
        let standard = ToolAlertConfig()
        check(standard.hysteresisMargin == 5 && standard.resetJitterTolerance == 600 && standard.maxReadingAge == 1800 && standard.maxClockSkew == 5,
              "config defaults")

        // Wavering at the threshold
        var run = AlertRun()
        check(run.step(90, resetsAt: reset) == [.thresholdCrossed], "90 crosses")
        check(run.step(89.9, resetsAt: reset).isEmpty, "89.9 is no recovery")
        check(run.step(90, resetsAt: reset).isEmpty, "90 again is no second alert")
        check(run.step(85.1, resetsAt: reset).isEmpty, "85.1 is within the margin")

        // The same window recovers once, and never alerts again
        check(run.step(85, resetsAt: reset) == [.recovered], "85 = 90 - 5 recovers")
        check(run.step(96, resetsAt: reset).isEmpty, "re-rise in the same window is quiet")
        check(run.step(10, resetsAt: reset).isEmpty, "and so is falling again")

        // The next window alerts anew
        check(run.step(95, resetsAt: nextReset) == [.thresholdCrossed], "a new window alerts after a recovery")

        // `active` going on and off
        run = AlertRun()
        check(run.step(95, active: false, resetsAt: reset).isEmpty, "inactive at 95 doesn't alert")
        check(run.step(95, resetsAt: reset) == [.thresholdCrossed], "active at 95 does")
        check(run.step(95, active: false, resetsAt: reset).isEmpty, "inactive at 95 is no recovery")
        check(run.step(95, resetsAt: reset).isEmpty, "active again is no second alert")
        check(run.step(20, active: false, resetsAt: reset).isEmpty, "inactive in the same window never recovers")
        check(run.step(20, resetsAt: reset) == [.recovered], "active at 20 does")

        // Reset jitter: both ways within 10 minutes the same window, beyond it another
        run = AlertRun()
        check(run.step(95, resetsAt: reset) == [.thresholdCrossed], "first alert")
        for wobble in [0.4, -600.0, 600.0] {
            check(run.step(95, resetsAt: reset.addingTimeInterval(wobble)).isEmpty, "a reset \(wobble) s off is the same window")
        }
        check(run.step(95, resetsAt: reset.addingTimeInterval(601)) == [.thresholdCrossed], "601 s off is another window")

        // A new window that starts over the threshold alerts although the slot is still armed
        run = AlertRun()
        check(run.step(95, resetsAt: reset) == [.thresholdCrossed], "first window")
        run.now = reset.addingTimeInterval(60)
        check(run.step(95, resetsAt: nextReset) == [.thresholdCrossed], "the new window starts at 95: one new alert")
        check(run.step(97, resetsAt: nextReset).isEmpty, "and only one")

        // A new window below the threshold recovers, without the margin, and leaves no mark
        run.now = nextReset.addingTimeInterval(60)
        let third = nextReset.addingTimeInterval(5 * 3600)
        check(run.step(89, resetsAt: third) == [.recovered], "a new window at 89 recovers")
        check(run.state.slots.isEmpty, "the old window's mark is cleared")
        check(run.step(90, resetsAt: third) == [.thresholdCrossed], "the new window can still alert")

        // Expired: the reading is about a window that is over
        run = AlertRun()
        check(run.step(95, resetsAt: reset) == [.thresholdCrossed], "alert before the reset")
        run.now = reset
        var before = run.state
        check(run.step(95, resetsAt: reset).isEmpty && run.state == before, "at the reset time: no alert, state unchanged")
        check(run.step(5, resetsAt: reset.addingTimeInterval(-7200)).isEmpty && run.state == before, "past reset at 5: no recovery either")
        run = AlertRun()
        check(run.step(99, resetsAt: run.now).isEmpty && run.state == ToolAlertState(), "an expired window never alerts")

        // An expired reading doesn't hide a current one of the same slot
        let mixed = ToolAlertEvaluator.evaluate(
            profile: AlertRun.profile,
            windows: [
                ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 99, resetsAt: run.now.addingTimeInterval(-1)),
                ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 91, resetsAt: reset),
            ],
            observedAt: run.now, now: run.now
        )
        check(mixed.events.map(\.usedPercent) == [91], "the current window of the slot is the one that counts")

        // Stale, from the future, or of unknown time: nothing is said and nothing changes
        run = AlertRun()
        for age: TimeInterval? in [1800, 7200, -5.001, nil] {
            check(run.step(95, resetsAt: reset, age: age).isEmpty && run.state == ToolAlertState(), "reading of age \(String(describing: age)) doesn't alert")
        }
        check(run.step(95, resetsAt: reset, age: 1799.9) == [.thresholdCrossed], "just under 30 min does")
        before = run.state
        check(run.step(5, resetsAt: reset, age: 1800).isEmpty && run.state == before, "a stale reading doesn't recover")
        check(run.step(5, resetsAt: reset, age: -5) == [.recovered], "5 s ahead is within the clock skew")
        let stale = ToolAlertEvaluator.evaluate(
            profile: AlertRun.profile,
            windows: [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 95, resetsAt: reset)],
            observedAt: nil, now: run.now
        )
        check(stale.compactLimits.fiveHour?.usedPercent == 95 && stale.visibleGroups == ["all"], "a stale reading is still projected")

        // No reset time: one alert a UTC day
        run = AlertRun()
        run.now = Date(timeIntervalSince1970: 86_400 * 20_000 + 3600)
        check(run.step(95, resetsAt: nil) == [.thresholdCrossed], "without a reset time it alerts")
        run.now += 80_000
        check(run.step(96, resetsAt: nil).isEmpty, "once a day")
        check(run.step(50, resetsAt: nil) == [.recovered], "recovers the same day")
        check(run.step(96, resetsAt: nil).isEmpty, "and stays quiet that day")
        run.now += 3600
        check(run.step(96, resetsAt: nil) == [.thresholdCrossed], "the next day alerts again")

        // A reset time reported only now and then doesn't alert each time
        run = AlertRun()
        check(run.step(95, resetsAt: reset) == [.thresholdCrossed], "with a reset time")
        check(run.step(95, resetsAt: nil).isEmpty && run.step(95, resetsAt: reset).isEmpty, "without, and with it again: the same window")

        // The state survives being saved
        let data = (try? JSONEncoder().encode(run.state)) ?? Data()
        check((try? JSONDecoder().decode(ToolAlertState.self, from: data)) == run.state, "alert state round-trips through JSON")
    }

    static func testAlertEvaluator() {
        let t1 = Date(timeIntervalSince1970: 1_750_010_000)
        let t2 = Date(timeIntervalSince1970: 1_750_020_000)

        let baseWindows: [ToolLimitWindow] = [
            ToolLimitWindow(group: "group:gemini", kind: .fiveHour, usedPercent: 92, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:gemini", kind: .weekly, usedPercent: 45, resetsAt: t2, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .fiveHour, usedPercent: 60, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .weekly, usedPercent: 96, resetsAt: t2, active: true),
        ]

        let agy = ToolProfileEntry(
            id: "alert-agy",
            provider: .antigravity,
            name: "Antigravity",
            label: "AGY",
            enabled: true,
            autoDiscovered: false,
            notify: true,
            hiddenGroups: [],
            compactProjection: .worstAcrossVisibleGroups,
            probeConsent: true
        )
        let cfg = ToolAlertConfig(notifyPercent: 90, notifyBack: true)

        // 5a. Multi-group independent threshold crossing + worst-visible compact projection
        let eval1 = evaluateFresh(profile: agy, windows: baseWindows, config: cfg, priorState: ToolAlertState())
        check(eval1.events.count == 2, "two independent groups cross threshold simultaneously")
        check(eval1.events[0].groupID == "group:gemini" && eval1.events[0].groupLabel == "Gemini" && eval1.events[0].windowKind == .fiveHour && eval1.events[0].kind == .thresholdCrossed,
              "first event tagged with group:gemini / Gemini / fiveHour / thresholdCrossed")
        check(eval1.events[1].groupID == "group:claude-gpt" && eval1.events[1].groupLabel == "Claude & GPT" && eval1.events[1].windowKind == .weekly && eval1.events[1].kind == .thresholdCrossed,
              "second event tagged with group:claude-gpt / Claude & GPT / weekly / thresholdCrossed")
        check(eval1.compactLimits.fiveHour?.group == "group:gemini" && eval1.compactLimits.fiveHour?.usedPercent == 92,
              "worst-visible compact 5h selects 92% gemini")
        check(eval1.compactLimits.weekly?.group == "group:claude-gpt" && eval1.compactLimits.weekly?.usedPercent == 96,
              "worst-visible compact weekly selects 96% claude-gpt")

        // 5b. No duplicate alert while remaining above threshold
        let eval2 = evaluateFresh(profile: agy, windows: baseWindows, config: cfg, priorState: eval1.nextState)
        check(eval2.events.isEmpty, "no duplicate alert while still armed above threshold")

        // 5c. Independent recovery for gemini 5h while claude-gpt weekly stays armed
        let recoveryWindows: [ToolLimitWindow] = [
            ToolLimitWindow(group: "group:gemini", kind: .fiveHour, usedPercent: 12, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:gemini", kind: .weekly, usedPercent: 45, resetsAt: t2, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .fiveHour, usedPercent: 60, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .weekly, usedPercent: 96, resetsAt: t2, active: true),
        ]
        let eval3 = evaluateFresh(profile: agy, windows: recoveryWindows, config: cfg, priorState: eval2.nextState)
        check(eval3.events.count == 1, "only recovered slot emits recovery event")
        check(eval3.events.first?.groupID == "group:gemini" && eval3.events.first?.windowKind == .fiveHour && eval3.events.first?.kind == .recovered,
              "recovery event tagged with group:gemini / fiveHour / recovered")
        check(armed(eval3.nextState) == [ToolAlertSlotKey(profileID: agy.id, groupID: "group:claude-gpt", windowKind: .weekly)],
              "claude-gpt weekly remains armed while gemini 5h disarmed")

        // 5d. notifyBack == false suppresses recovery event while still disarming slot
        let noBackCfg = ToolAlertConfig(notifyPercent: 90, notifyBack: false)
        let evalNoBack = evaluateFresh(profile: agy, windows: recoveryWindows, config: noBackCfg, priorState: eval2.nextState)
        check(evalNoBack.events.isEmpty, "notifyBack == false emits 0 recovery events")
        check(armed(evalNoBack.nextState) == [ToolAlertSlotKey(profileID: agy.id, groupID: "group:claude-gpt", windowKind: .weekly)],
              "notifyBack == false still disarms recovered slot")

        // 5e. Hidden group excluded from alerts & compact projection; pinned group projection
        var pinnedAgy = agy
        pinnedAgy.compactProjection = .pinnedGroup("group:gemini")
        let evalPinned = evaluateFresh(profile: pinnedAgy, windows: baseWindows, config: cfg)
        check(evalPinned.compactLimits.fiveHour?.group == "group:gemini" && evalPinned.compactLimits.weekly?.group == "group:gemini",
              "pinnedGroup projection restricts both slots to group:gemini")

        var hideOneAgy = agy
        hideOneAgy.hiddenGroups = ["group:claude-gpt"]
        let evalHideOne = evaluateFresh(profile: hideOneAgy, windows: baseWindows, config: cfg)
        check(evalHideOne.visibleGroups == ["group:gemini"], "hiding claude-gpt leaves gemini visible")
        check(evalHideOne.events.count == 1 && evalHideOne.events[0].groupID == "group:gemini", "hidden group emits 0 alerts")
        check(evalHideOne.compactLimits.weekly?.group == "group:gemini" && evalHideOne.compactLimits.weekly?.usedPercent == 45,
              "hidden group excluded from compact weekly projection")

        // 5f. All-hidden fail-safe guard retains ALL groups
        var hideAllAgy = agy
        hideAllAgy.hiddenGroups = ["group:gemini", "group:claude-gpt"]
        let evalHideAll = evaluateFresh(profile: hideAllAgy, windows: baseWindows, config: cfg)
        check(evalHideAll.effectiveHiddenGroups.isEmpty, "all-hidden fail-safe resets effectiveHiddenGroups to empty")
        check(evalHideAll.visibleGroups == ["group:gemini", "group:claude-gpt"], "all-hidden fail-safe retains all groups")
        check(evalHideAll.events.count == 2, "all-hidden fail-safe evaluates both retained groups")
        check(evalHideAll.compactLimits.weekly?.group == "group:claude-gpt", "all-hidden fail-safe preserves compact limits")

        // 5g. !notify and !enabled produce 0 alerts and preserve priorState
        var silentAgy = agy
        silentAgy.notify = false
        let evalSilent = evaluateFresh(profile: silentAgy, windows: baseWindows, config: cfg, priorState: eval1.nextState)
        check(evalSilent.events.isEmpty, "!notify emits 0 alerts")
        check(evalSilent.nextState == eval1.nextState, "!notify preserves priorState")

        var disabledAgy = agy
        disabledAgy.enabled = false
        let evalDisabled = evaluateFresh(profile: disabledAgy, windows: baseWindows, config: cfg, priorState: eval1.nextState)
        check(evalDisabled.events.isEmpty, "!enabled emits 0 alerts")
        check(evalDisabled.nextState == eval1.nextState, "!enabled preserves priorState")
    }

    // MARK: 6. ToolTerminalLaunch

    static func testTerminalLaunch() {
        withTempDir { dir in
            let validCodexDir = dir.appendingPathComponent("codex-home", isDirectory: true)
            try makeDir(validCodexDir)

            // 6a. Valid Codex directory with trailing slash & dot normalizes cleanly and is exported by the script
            let profile = ToolProfileEntry(
                id: "term-cdx",
                provider: .codex,
                name: "Codex",
                label: "CDX",
                folder: validCodexDir.path + "/./"
            )
            do {
                let launch = try ToolTerminalLaunch.build(for: profile, scriptDirectory: dir.path + "/")
                check(launch.executablePath == "/usr/bin/open", "executablePath is /usr/bin/open (no shell)")
                check(launch.arguments == ["-a", "Terminal", launch.scriptPath], "arguments open the script in Terminal")
                check(launch.scriptPath.hasPrefix(dir.path + "/cl-audit-codex-") && launch.scriptPath.hasSuffix(".command"),
                      "the script is a .command file in the given folder")
                check(launch.validatedCodexHome == validCodexDir.path, "validatedCodexHome is lexically normalized")
                check(launch.scriptLines == [
                    "#!/bin/zsh -l",
                    "cd ~",
                    "export CODEX_HOME='\(validCodexDir.path)'",
                    "[ -d \"$CODEX_HOME\" ] && [ ! -L \"$CODEX_HOME\" ] && [ -O \"$CODEX_HOME\" ] || { echo 'Codex folder is unavailable; nothing started.'; exit 1; }",
                    "exec codex",
                ], "the script, line by line")
                check(launch.scriptContent == launch.scriptLines.joined(separator: "\n") + "\n", "scriptContent is the lines")
                check(!FileManager.default.fileExists(atPath: launch.scriptPath), "build writes nothing")
                check(try ToolTerminalLaunch.build(for: profile, scriptDirectory: dir.path) == launch, "building is deterministic")
                check(try ToolTerminalLaunch.build(provider: .codex, codexHome: dir.path, scriptDirectory: dir.path).scriptPath != launch.scriptPath,
                      "another folder has another script")
            } catch {
                check(false, "valid Codex Terminal launch should succeed, got \(error)")
            }

            // 6b. Shell metacharacters in the directory name stay in single quotes, and off the command line
            let metacharDir = dir.appendingPathComponent("codex; echo $(id) `uname`", isDirectory: true)
            try makeDir(metacharDir)
            do {
                let launch = try ToolTerminalLaunch.build(provider: .codex, codexHome: metacharDir.path, scriptDirectory: dir.path)
                check(!launch.executablePath.hasSuffix("sh") && !launch.executablePath.contains("osascript"),
                      "never invokes a shell or osascript")
                check(!launch.arguments.contains("-c"), "never passes shell -c flag")
                check(!launch.arguments.contains { $0.contains("$(id)") }, "the folder's name is in no argument")
                check(launch.scriptLines[2] == "export CODEX_HOME='\(metacharDir.path)'", "metacharacters are single-quoted in the script")
            } catch {
                check(false, "metacharacter directory launch failed: \(error)")
            }

            // 6c. Symlink rejection (bare and trailing slash)
            let symDir = dir.appendingPathComponent("codex-symlink", isDirectory: false)
            try FileManager.default.createSymbolicLink(at: symDir, withDestinationURL: validCodexDir)
            for candidate in [symDir.path, symDir.path + "/", symDir.path + "/."] {
                do {
                    _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: candidate)
                    check(false, "symlink \(candidate) should be rejected")
                } catch ToolTerminalLaunchError.symlinkRejected {
                    check(true, "symlink rejected: \(candidate)")
                } catch {
                    check(false, "expected symlinkRejected for \(candidate), got \(error)")
                }
            }

            // 6d. .. traversal & relative path rejection
            for badPath in [validCodexDir.path + "/../codex-home", "relative/codex", "", "/tmp/bad\0dir"] {
                do {
                    _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: badPath)
                    check(false, "invalid path '\(badPath)' should be rejected")
                } catch ToolTerminalLaunchError.invalidPath {
                    check(true, "invalid path rejected: '\(badPath)'")
                } catch {
                    check(false, "expected invalidPath for '\(badPath)', got \(error)")
                }
            }

            // 6e. Missing directory & regular file (non-directory) rejection
            do {
                _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: dir.appendingPathComponent("missing").path)
                check(false, "missing directory should be rejected")
            } catch ToolTerminalLaunchError.directoryNotFound {
                check(true, "missing directory rejected with directoryNotFound")
            } catch {
                check(false, "expected directoryNotFound, got \(error)")
            }

            let regFile = dir.appendingPathComponent("not-a-dir", isDirectory: false)
            try Data("hello".utf8).write(to: regFile)
            do {
                _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: regFile.path)
                check(false, "regular file should be rejected")
            } catch ToolTerminalLaunchError.notDirectory {
                check(true, "regular file rejected with notDirectory")
            } catch {
                check(false, "expected notDirectory, got \(error)")
            }

            // 6f. Wrong-provider rejection
            for provider in [ProviderKind.antigravity, ProviderKind.claude, ProviderKind.unsupported("future-ai")] {
                do {
                    _ = try ToolTerminalLaunch.build(provider: provider, codexHome: validCodexDir.path)
                    check(false, "provider \(provider) should not allow Terminal launch")
                } catch ToolTerminalLaunchError.unsupportedProvider(let p) {
                    check(p == provider, "provider \(provider) rejected with unsupportedProvider")
                } catch {
                    check(false, "expected unsupportedProvider for \(provider), got \(error)")
                }
            }

            // 6g. Wrong UID ownership rejection
            let wrongUID = Darwin.geteuid() &+ 1
            do {
                _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: validCodexDir.path, expectedUID: wrongUID)
                check(false, "mismatched UID should be rejected")
            } catch ToolTerminalLaunchError.ownershipMismatch(let expected, let actual) {
                check(expected == wrongUID && actual == Darwin.geteuid(), "ownershipMismatch reports expected and actual UID")
            } catch {
                check(false, "expected ownershipMismatch, got \(error)")
            }

            if Darwin.geteuid() != 0 {
                do {
                    _ = try ToolTerminalLaunch.build(provider: .codex, codexHome: "/usr")
                    check(false, "root-owned /usr should be rejected for non-root euid")
                } catch ToolTerminalLaunchError.ownershipMismatch(_, let actual) {
                    check(actual == 0, "root-owned /usr rejected with actualUID == 0")
                } catch {
                    check(false, "expected ownershipMismatch for /usr, got \(error)")
                }
            }
        }
    }

    /// Runs `script` as Terminal would, but without the user's own shell startup files.
    static func runScript(_ script: String) throws -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", script]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func testTerminalScript() {
        withTempDir { dir in
            let scripts = dir.appendingPathComponent("scripts", isDirectory: true)
            try makeDir(scripts)

            // Quoting. (a quote that a combining mark follows is one character with it, but still ends a shell word)
            check(ToolTerminalLaunch.shellQuote("a'b") == "'a'\\''b'", "a quote is escaped")
            check(ToolTerminalLaunch.shellQuote("'\u{301}").utf8.elementsEqual("''\\''\u{301}'".utf8), "also before a combining mark")

            // The real shell gives every folder name back as it is, to a codex whose own path needs quoting too
            let fakeCodex = dir.appendingPathComponent("the codex's $HOME")
            try makeFile(fakeCodex, "#!/bin/sh\nprintf '%s' \"$CODEX_HOME\"\n", mode: 0o755)
            for name in ["plain", "it's", "'", "$HOME", "$(id)", "`id`", "a; exit 7", "\"q\" \\ *", "'\u{301}; exit 7; '", "caf\u{e9}"] {
                let home = dir.appendingPathComponent("homes", isDirectory: true).path + "/" + name
                try makeDir(URL(fileURLWithPath: home, isDirectory: true))
                check(Darwin.chmod(dir.path + "/homes", 0o700) == 0, "chmod homes")
                let profile = ToolProfileEntry(id: "t", provider: .codex, name: "T", label: "T", folder: home)
                let launch = try ToolTerminalLaunch.prepareAndWrite(for: profile, codexExecutable: fakeCodex.path, scriptDirectory: scripts.path)
                check(launch.scriptLines.count == 5, "a folder's name adds no line: \(name)")
                check(launch.scriptLines.last == "exec '\(dir.path)/the codex'\\''s $HOME'", "the given codex is run, quoted")
                let result = try runScript(launch.scriptPath)
                check(result.status == 0 && result.output.utf8.elementsEqual(launch.validatedCodexHome.utf8), "the script exports the folder verbatim: \(name)")
            }

            // What the script checks itself, when it runs later
            let home = dir.appendingPathComponent("home", isDirectory: true)
            try makeDir(home)
            let profile = ToolProfileEntry(id: "t", provider: .codex, name: "T", label: "T", folder: home.path)
            let launch = try ToolTerminalLaunch.prepareAndWrite(for: profile, codexExecutable: fakeCodex.path, scriptDirectory: scripts.path)
            let moved = dir.appendingPathComponent("moved", isDirectory: true)
            try FileManager.default.moveItem(at: home, to: moved)
            var late = try runScript(launch.scriptPath)
            check(late.status == 1 && late.output == "Codex folder is unavailable; nothing started.\n", "folder gone: nothing starts")
            try FileManager.default.createSymbolicLink(at: home, withDestinationURL: moved)
            late = try runScript(launch.scriptPath)
            check(late.status == 1 && late.output == "Codex folder is unavailable; nothing started.\n", "folder now a symlink: nothing starts")
            try FileManager.default.removeItem(at: home)
            try FileManager.default.moveItem(at: moved, to: home)

            // Control bytes, in any of the paths
            for byte in ["\n", "\r", "\t", "\0", "\u{1b}", "\u{7f}", "\r\n"] {
                for bad in [home.path + byte, dir.path + "/a\(byte)b"] {
                    check(launchError(bad) == .invalidPath(bad), "control byte in the folder refused")
                    for (codex, folder) in [(bad, scripts.path), (fakeCodex.path, bad)] {
                        do {
                            _ = try ToolTerminalLaunch.build(for: profile, codexExecutable: codex, scriptDirectory: folder)
                            check(false, "control byte should be refused")
                        } catch {
                            check(error as? ToolTerminalLaunchError == .invalidPath(bad), "control byte in the codex or script path refused")
                        }
                    }
                }
            }
            // A codex that isn't there, or that others can write to
            let shared = dir.appendingPathComponent("shared-codex")
            try makeFile(shared, "#!/bin/sh\n", mode: 0o775)
            for bad in ["codex", dir.path + "/none", shared.path, dir.path] {
                do {
                    _ = try ToolTerminalLaunch.build(for: profile, codexExecutable: bad, scriptDirectory: scripts.path)
                    check(false, "codex at \(bad) should be refused")
                } catch {
                    check(error as? ToolTerminalLaunchError == .invalidPath(bad), "untrusted codex refused")
                }
            }

            // The file: owner only whatever the umask, and nothing else left in the folder
            let plain = try ToolTerminalLaunch.build(for: profile, scriptDirectory: scripts.path)
            for mask: mode_t in [0o277, 0] {
                let oldMask = Darwin.umask(mask)
                defer { _ = Darwin.umask(oldMask) }
                try ToolTerminalLaunch.writeScript(plain)
                check(posixMode(at: plain.scriptPath) == 0o700, "the script is 0700 with umask \(String(mask, radix: 8))")
            }
            check(try String(contentsOfFile: plain.scriptPath, encoding: .utf8) == plain.scriptContent, "and holds the content")
            check(try FileManager.default.contentsOfDirectory(atPath: scripts.path).allSatisfy { $0.hasSuffix(".command") }, "no temporary file stays")

            // A symlink planted at the script's path is replaced, never written through
            let victim = dir.appendingPathComponent("victim")
            try makeFile(victim, "precious", mode: 0o644)
            try FileManager.default.removeItem(atPath: plain.scriptPath)
            try FileManager.default.createSymbolicLink(atPath: plain.scriptPath, withDestinationPath: victim.path)
            try ToolTerminalLaunch.writeScript(plain)
            var st = Darwin.stat()
            check(Darwin.lstat(plain.scriptPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG && (st.st_mode & 0o777) == 0o700,
                  "the symlink became the script")
            check(try String(contentsOf: victim, encoding: .utf8) == "precious" && posixMode(at: victim.path) == 0o644, "its target is untouched")

            // A failure leaves no temporary file: a folder in the script's place can't be replaced
            try FileManager.default.removeItem(atPath: plain.scriptPath)
            try makeDir(URL(fileURLWithPath: plain.scriptPath, isDirectory: true))
            let before = try FileManager.default.contentsOfDirectory(atPath: scripts.path).sorted()
            do {
                try ToolTerminalLaunch.writeScript(plain)
                check(false, "writing over a folder should fail")
            } catch {
                check(error as? ToolTerminalLaunchError == .ioError(EISDIR), "writing over a folder fails: \(error)")
            }
            check(try FileManager.default.contentsOfDirectory(atPath: scripts.path).sorted() == before, "and cleans up")

            // The script's folder is held to the same rules as any other
            func writeError(_ folder: String, expectedUID: uid_t = Darwin.geteuid()) -> ToolTerminalLaunchError? {
                do {
                    try ToolTerminalLaunch.writeScript(try ToolTerminalLaunch.build(for: profile, scriptDirectory: folder), expectedUID: expectedUID)
                    return nil
                } catch {
                    return error as? ToolTerminalLaunchError
                }
            }
            let uid = Darwin.geteuid()
            let link = dir.appendingPathComponent("scripts-link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scripts)
            check(writeError(link.path) == .symlinkRejected(link.path), "symlinked script folder refused")
            check(writeError(dir.path + "/none") == .directoryNotFound(dir.path + "/none"), "missing script folder refused")
            check(writeError(scripts.path, expectedUID: uid + 1) == .ownershipMismatch(expectedUID: uid + 1, actualUID: uid), "another user's script folder refused")
            check(Darwin.chmod(scripts.path, 0o702) == 0, "chmod scripts")
            check(writeError(scripts.path) == .insecurePermissions(path: scripts.path, mode: 0o702), "world-writable script folder refused")
            check(Darwin.chmod(scripts.path, 0o700) == 0, "restore scripts")

            // The default folder has no symlink in its path
            check(!ToolTerminalLaunch.defaultScriptDirectory().hasPrefix("/var/"), "the default script folder is a real path")
        }
    }
}
