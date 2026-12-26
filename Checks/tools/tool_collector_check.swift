// Standalone Swift 6 unit & concurrency checks for Sources/ToolCollector.swift.
// Compiles cleanly with Foundation + Darwin only (no UI, no cl_kit, no external fixtures).

import Darwin
import Foundation

/// Thread-safe synchronization helper for async collector tests (zero nonisolated(unsafe)).
private actor AsyncGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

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

    static func withTempDir(_ body: (URL) throws -> Void) {
        let dir = URL(fileURLWithPath: "/tmp/cl-audit-tool-collector-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            defer { cleanupDir(dir) }
            try body(dir)
        } catch {
            check(false, "unexpected error in temp dir: \(error)")
        }
    }

    static func withTempDirAsync(_ body: (URL) async throws -> Void) async {
        let dir = URL(fileURLWithPath: "/tmp/cl-audit-tool-collector-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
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
        testLexicalPathNormalization()
        testCollectionGate()
        testCollectionSchedule()
        testMigrationPlanner()
        await testProfileCollectorGateAndSerialization()
        await testProfileCollectorSeatKeyPreservesConcurrentEdits()
        await testProfileCollectorCloseDrainZeroPostCloseWrites()
        await testProfileCollectorCollectDue()
        testAlertEvaluator()
        testTerminalLaunch()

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

        // Nil lastCollectedAt -> immediately due
        check(sched.isDue(profile: codexDefault, lastCollectedAt: nil, now: now), "nil lastCollectedAt is due")
        check(sched.nextDueDate(for: codexDefault, lastCollectedAt: nil, now: now) == now, "nil lastCollectedAt nextDueDate == now")

        // Exact due boundary
        let exactDue = now.addingTimeInterval(-300)
        let justBeforeDue = now.addingTimeInterval(-299.999)
        check(sched.isDue(profile: codexDefault, lastCollectedAt: exactDue, now: now), "exact boundary isDue == true")
        check(!sched.isDue(profile: codexDefault, lastCollectedAt: justBeforeDue, now: now), "1 ms before boundary isDue == false")
        check(sched.nextDueDate(for: codexDefault, lastCollectedAt: exactDue, now: now) == now, "exact boundary nextDueDate == now")
        check(sched.nextDueDate(for: codexDefault, lastCollectedAt: justBeforeDue, now: now) == justBeforeDue.addingTimeInterval(300),
              "before boundary nextDueDate == lastCollectedAt + interval")

        // 5 s future clock-skew tolerance
        let withinSkew = now.addingTimeInterval(5.0)
        let beyondSkew = now.addingTimeInterval(5.001)
        check(!sched.isDue(profile: codexDefault, lastCollectedAt: withinSkew, now: now), "+5.0 s future timestamp within skew -> not due")
        check(sched.nextDueDate(for: codexDefault, lastCollectedAt: withinSkew, now: now) == withinSkew.addingTimeInterval(300),
              "+5.0 s future timestamp schedules from lastCollectedAt + interval")
        check(sched.isDue(profile: codexDefault, lastCollectedAt: beyondSkew, now: now), "+5.001 s future timestamp beyond skew -> due (self-heal)")
        check(sched.nextDueDate(for: codexDefault, lastCollectedAt: beyondSkew, now: now) == now, "+5.001 s beyond skew nextDueDate == now")

        // Gated profiles are never due and skipped by nextDueDate
        let gatedDisabled = ToolProfileEntry(id: "s-disabled", provider: .codex, name: "Off", label: "OFF", enabled: false)
        let gatedUnconsented = ToolProfileEntry(id: "s-agy-unconsented", provider: .antigravity, name: "AGY", label: "AGY", enabled: true, probeConsent: false)
        let gatedUnsupported = ToolProfileEntry(id: "s-future", provider: .unsupported("future-ai"), name: "Future", label: "FUT", enabled: true, probeConsent: true)

        check(!sched.isDue(profile: gatedDisabled, lastCollectedAt: nil, now: now), "disabled profile is never due")
        check(!sched.isDue(profile: gatedUnconsented, lastCollectedAt: nil, now: now), "unconsented Antigravity is never due")
        check(!sched.isDue(profile: gatedUnsupported, lastCollectedAt: nil, now: now), "unsupported profile is never due")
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
    }

    // MARK: 3. ToolMigrationPlanner

    static func testMigrationPlanner() {
        withTempDir { dir in
            let codexDir = dir.appendingPathComponent("codex-home", isDirectory: true)
            let sessionsDir = codexDir.appendingPathComponent("sessions", isDirectory: true)
            let authFile = codexDir.appendingPathComponent("auth.json", isDirectory: false)
            try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
            try Data("{\"token\":\"synthetic\"}\n".utf8).write(to: authFile)

            let agyDir = dir.appendingPathComponent("agy-home", isDirectory: true)
            try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
            let agyBin = dir.appendingPathComponent("agy", isDirectory: false)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: agyBin)
            check(Darwin.chmod(agyBin.path, 0o755) == 0, "chmod 755 mock agy binary")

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
            try FileManager.default.createDirectory(at: badSessionsRoot, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: badSessionsRoot.appendingPathComponent("sessions"),
                withDestinationURL: sessionsDir
            )
            try Data("{}".utf8).write(to: badSessionsRoot.appendingPathComponent("auth.json"))
            if case .symlinkRejected = ToolMigrationPlanner.probeCodexFolder(at: badSessionsRoot.path) {
                check(true, "probeCodexFolder rejects symlink sessions directory")
            } else {
                check(false, "probeCodexFolder should reject symlink sessions directory")
            }

            let badAuthRoot = dir.appendingPathComponent("codex-bad-auth", isDirectory: true)
            try FileManager.default.createDirectory(at: badAuthRoot.appendingPathComponent("sessions"), withIntermediateDirectories: true)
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
                existingDocument: nil,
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
                existingDocument: nil,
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
                existingDocument: nil,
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
                existingDocument: nil,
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

            // 3g. Idempotent when existingDocument != nil
            let existing = ToolProfilesDocument(profiles: [], dismissedDefaults: ["codex"])
            let rerun = ToolMigrationPlanner.plan(ToolMigrationInput(
                existingDocument: existing,
                codexFolder: codexDir.path,
                antigravityFolder: agyDir.path,
                antigravityBinaryCandidates: [agyBin.path],
                legacyAntigravityPreference: "shown"
            ))
            check(rerun == .alreadyMigrated, "non-nil existingDocument returns .alreadyMigrated with zero changes")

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

    // MARK: 4. actor ToolProfileCollector

    static func testProfileCollectorGateAndSerialization() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let p1 = ToolProfileEntry(id: "tool-c1", provider: .codex, name: "Codex 1", label: "C1", folder: "/opt/mock/c1")
            let p2 = ToolProfileEntry(id: "tool-c2", provider: .codex, name: "Codex 2", label: "C2", folder: "/opt/mock/c2")
            let pDisabled = ToolProfileEntry(id: "tool-off", provider: .codex, name: "Off", label: "OFF", enabled: false)
            let pUnconsented = ToolProfileEntry(id: "tool-agy-no", provider: .antigravity, name: "AGY", label: "AGY", enabled: true, probeConsent: false)
            let pUnsupported = ToolProfileEntry(id: "tool-fut", provider: .unsupported("future-ai"), name: "Future", label: "FUT", enabled: true, probeConsent: true)

            try store.save(ToolProfilesDocument(profiles: [p1, p2, pDisabled, pUnconsented, pUnsupported]))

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
            async let c = collector.collect(profile: p1)
            async let d = collector.collect(profile: p2)
            let results = await [a, b, c, d]

            for res in results {
                if case .collected(let rec) = res {
                    check(rec.state == "ok", "serialized collect persisted status ok for \(rec.profileID)")
                } else {
                    check(false, "expected .collected, got \(res)")
                }
            }
            check(await recorder.maxObserved == 1, "actor ToolProfileCollector strictly serialized concurrent runs (maxObserved == 1)")
            check(await recorder.invocationOrder.count == 4, "all 4 eligible runs executed")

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

    static func testProfileCollectorCloseDrainZeroPostCloseWrites() async {
        await withTempDirAsync { dir in
            let store = ToolProfilesStore(baseFolder: dir)
            let p1 = ToolProfileEntry(id: "tool-drain-1", provider: .codex, name: "Codex 1", label: "D1")
            let p2 = ToolProfileEntry(id: "tool-drain-2", provider: .codex, name: "Codex 2", label: "D2")
            try store.save(ToolProfilesDocument(profiles: [p1, p2]))

            let runnerEntered = AsyncGate()
            let allowRunnerFinish = AsyncGate()
            let recorder = ConcurrencyRecorder()

            let collector = ToolProfileCollector(
                store: store,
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
            // Give queuedTask a moment to enter actor and queue behind p1
            try? await Task.sleep(nanoseconds: 15_000_000)

            let closeCompleted = AsyncGate()
            let closeTask = Task {
                await collector.close()
                await closeCompleted.open()
            }

            // While runner is still blocked, close() must still be waiting (draining)
            try? await Task.sleep(nanoseconds: 20_000_000)
            check(await collector.isClosed == true, "collector marks closed immediately")

            // Release the in-flight runner and wait for close() to return
            await allowRunnerFinish.open()
            await closeTask.value

            let r1 = await inFlightTask.value
            let r2 = await queuedTask.value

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

    // MARK: 5. ToolAlertEvaluator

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
        let eval1 = ToolAlertEvaluator.evaluate(profile: agy, windows: baseWindows, config: cfg, priorState: ToolAlertState())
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
        let eval2 = ToolAlertEvaluator.evaluate(profile: agy, windows: baseWindows, config: cfg, priorState: eval1.nextState)
        check(eval2.events.isEmpty, "no duplicate alert while still armed above threshold")

        // 5c. Independent recovery for gemini 5h while claude-gpt weekly stays armed
        let recoveryWindows: [ToolLimitWindow] = [
            ToolLimitWindow(group: "group:gemini", kind: .fiveHour, usedPercent: 12, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:gemini", kind: .weekly, usedPercent: 45, resetsAt: t2, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .fiveHour, usedPercent: 60, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .weekly, usedPercent: 96, resetsAt: t2, active: true),
        ]
        let eval3 = ToolAlertEvaluator.evaluate(profile: agy, windows: recoveryWindows, config: cfg, priorState: eval2.nextState)
        check(eval3.events.count == 1, "only recovered slot emits recovery event")
        check(eval3.events.first?.groupID == "group:gemini" && eval3.events.first?.windowKind == .fiveHour && eval3.events.first?.kind == .recovered,
              "recovery event tagged with group:gemini / fiveHour / recovered")
        check(eval3.nextState.armedSlots == [ToolAlertSlotKey(profileID: agy.id, groupID: "group:claude-gpt", windowKind: .weekly)],
              "claude-gpt weekly remains armed while gemini 5h disarmed")

        // 5d. notifyBack == false suppresses recovery event while still disarming slot
        let noBackCfg = ToolAlertConfig(notifyPercent: 90, notifyBack: false)
        let evalNoBack = ToolAlertEvaluator.evaluate(profile: agy, windows: recoveryWindows, config: noBackCfg, priorState: eval2.nextState)
        check(evalNoBack.events.isEmpty, "notifyBack == false emits 0 recovery events")
        check(evalNoBack.nextState.armedSlots == [ToolAlertSlotKey(profileID: agy.id, groupID: "group:claude-gpt", windowKind: .weekly)],
              "notifyBack == false still disarms recovered slot so future crossing re-alerts")

        // 5e. Hidden group excluded from alerts & compact projection; pinned group projection
        var pinnedAgy = agy
        pinnedAgy.compactProjection = .pinnedGroup("group:gemini")
        let evalPinned = ToolAlertEvaluator.evaluate(profile: pinnedAgy, windows: baseWindows, config: cfg)
        check(evalPinned.compactLimits.fiveHour?.group == "group:gemini" && evalPinned.compactLimits.weekly?.group == "group:gemini",
              "pinnedGroup projection restricts both slots to group:gemini")

        var hideOneAgy = agy
        hideOneAgy.hiddenGroups = ["group:claude-gpt"]
        let evalHideOne = ToolAlertEvaluator.evaluate(profile: hideOneAgy, windows: baseWindows, config: cfg)
        check(evalHideOne.visibleGroups == ["group:gemini"], "hiding claude-gpt leaves gemini visible")
        check(evalHideOne.events.count == 1 && evalHideOne.events[0].groupID == "group:gemini", "hidden group emits 0 alerts")
        check(evalHideOne.compactLimits.weekly?.group == "group:gemini" && evalHideOne.compactLimits.weekly?.usedPercent == 45,
              "hidden group excluded from compact weekly projection")

        // 5f. All-hidden fail-safe guard retains ALL groups
        var hideAllAgy = agy
        hideAllAgy.hiddenGroups = ["group:gemini", "group:claude-gpt"]
        let evalHideAll = ToolAlertEvaluator.evaluate(profile: hideAllAgy, windows: baseWindows, config: cfg)
        check(evalHideAll.effectiveHiddenGroups.isEmpty, "all-hidden fail-safe resets effectiveHiddenGroups to empty")
        check(evalHideAll.visibleGroups == ["group:gemini", "group:claude-gpt"], "all-hidden fail-safe retains all groups")
        check(evalHideAll.events.count == 2, "all-hidden fail-safe evaluates both retained groups")
        check(evalHideAll.compactLimits.weekly?.group == "group:claude-gpt", "all-hidden fail-safe preserves compact limits")

        // 5g. !notify and !enabled produce 0 alerts and preserve priorState
        var silentAgy = agy
        silentAgy.notify = false
        let evalSilent = ToolAlertEvaluator.evaluate(profile: silentAgy, windows: baseWindows, config: cfg, priorState: eval1.nextState)
        check(evalSilent.events.isEmpty, "!notify emits 0 alerts")
        check(evalSilent.nextState == eval1.nextState, "!notify preserves priorState")

        var disabledAgy = agy
        disabledAgy.enabled = false
        let evalDisabled = ToolAlertEvaluator.evaluate(profile: disabledAgy, windows: baseWindows, config: cfg, priorState: eval1.nextState)
        check(evalDisabled.events.isEmpty, "!enabled emits 0 alerts")
        check(evalDisabled.nextState == eval1.nextState, "!enabled preserves priorState")
    }

    // MARK: 6. ToolTerminalLaunch

    static func testTerminalLaunch() {
        withTempDir { dir in
            let validCodexDir = dir.appendingPathComponent("codex-home", isDirectory: true)
            try FileManager.default.createDirectory(at: validCodexDir, withIntermediateDirectories: true)

            // 6a. Valid Codex directory with trailing slash & dot normalizes cleanly and sets CODEX_HOME env
            let profile = ToolProfileEntry(
                id: "term-cdx",
                provider: .codex,
                name: "Codex",
                label: "CDX",
                folder: validCodexDir.path + "/./"
            )
            do {
                let launch = try ToolTerminalLaunch.build(for: profile)
                check(launch.executablePath == "/usr/bin/open", "executablePath is /usr/bin/open (no shell)")
                check(launch.arguments == ["-a", "Terminal", validCodexDir.path], "arguments use explicit argv array")
                check(launch.environment == ["CODEX_HOME": validCodexDir.path], "environment passes CODEX_HOME explicitly")
                check(launch.validatedCodexHome == validCodexDir.path, "validatedCodexHome is lexically normalized")
            } catch {
                check(false, "valid Codex Terminal launch should succeed, got \(error)")
            }

            // 6b. Zero shell interpolation even with shell metacharacters in directory name
            let metacharDir = dir.appendingPathComponent("codex; echo $(id) `uname`", isDirectory: true)
            try FileManager.default.createDirectory(at: metacharDir, withIntermediateDirectories: true)
            do {
                let launch = try ToolTerminalLaunch.build(provider: .codex, codexHome: metacharDir.path)
                check(!launch.executablePath.hasSuffix("sh") && !launch.executablePath.contains("osascript"),
                      "never invokes a shell or osascript")
                check(!launch.arguments.contains("-c"), "never passes shell -c flag")
                check(launch.arguments.last == metacharDir.path, "metacharacter dir passed verbatim as single argv element")
                check(launch.environment["CODEX_HOME"] == metacharDir.path, "metacharacter dir passed verbatim via CODEX_HOME env")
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
}
