// Standalone unit & property checks for Sources/ProviderCapabilities.swift and Sources/ToolProfiles.swift.
// Compiles cleanly with Foundation + Darwin only (no UI, no cl_kit, no external fixtures).

import Darwin
import Foundation
import os

@main
enum ToolProfilesCheckMain {
    static let tally = OSAllocatedUnfairLock(initialState: (passed: 0, failed: 0))

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if condition {
            tally.withLock { $0.passed += 1 }
        } else {
            tally.withLock { $0.failed += 1 }
            fputs("FAIL (line \(line)): \(message)\n", stderr)
        }
    }

    static func withTempDir(_ body: (URL) throws -> Void) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("cl-audit-tool-profiles-check-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: dir) }
            try body(dir)
        } catch {
            check(false, "unexpected error in temp dir: \(error)")
        }
    }

    static func posixMode(at path: String) -> mode_t? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return st.st_mode & 0o777
    }

    static func main() {
        testCapabilitiesMatrix()
        testBadgeSymbolValidationAndOmission()
        testCanProbeTruthTable()
        testPollIntervalClamping()
        testCompactLimitProjection()
        testRoundTripUnsupportedAndUnknownFields()
        testAtomicStorePermissionsAndIsolation()
        testSymlinkRefusalAndFailClosedLock()
        testPositionAnchorMergeAndNoCollision()

        let (passed, failed) = tally.withLock { $0 }
        print("tool_profiles_check: \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }

    // MARK: 1. Declarative ProviderCapabilities matrix

    static func testCapabilitiesMatrix() {
        let claude = ProviderKind.claude.capabilities
        let codex = ProviderKind.codex.capabilities
        let agy = ProviderKind.antigravity.capabilities
        let future = ProviderKind.unsupported("future-ai").capabilities

        // Shared cards for known non-Claude providers
        for cap in [codex, agy] {
            check(cap.supportsProfileCard, "\(cap.provider) supports Profile card")
            check(cap.supportsProviderSourceCard, "\(cap.provider) supports Source card")
            check(cap.supportsAlertsCard, "\(cap.provider) supports Alerts card")
            check(cap.supportsDockIconCard, "\(cap.provider) supports Dock icon card")
            check(cap.dockIconUsageOnly, "\(cap.provider) Dock icon is usage-only")
            check(!cap.dockIconDefaultEnabled, "\(cap.provider) Dock icon defaults OFF")
            check(cap.supportsMenuBarCard, "\(cap.provider) supports Menu bar card")
            check(!cap.menuBarDefaultEnabled, "\(cap.provider) Menu bar defaults OFF")
            check(cap.defaultCompactProjection == .worstAcrossVisibleGroups, "\(cap.provider) defaults compact projection to worstAcrossVisibleGroups")

            // All Claude-only features strictly excluded
            for feature in ClaudeOnlyFeature.allCases {
                check(cap.excludes(feature), "\(cap.provider) excludes Claude-only feature \(feature.rawValue)")
            }
            check(cap.excludedClaudeFeatures == Set(ClaudeOnlyFeature.allCases), "\(cap.provider) excludes full Claude-only set")
        }

        // Claude includes all Claude-only features
        for feature in ClaudeOnlyFeature.allCases {
            check(!claude.excludes(feature), "claude includes \(feature.rawValue)")
        }
        check(!claude.dockIconUsageOnly, "claude Dock icon is full (not usage-only)")
        check(claude.dockIconDefaultEnabled, "claude Dock icon defaults ON")
        check(!claude.requiresOptIn, "claude does not require opt-in")

        // Provider-specific details
        check(codex.sourceCardTitle == "Codex", "codex source card title")
        check(!codex.requiresOptIn, "codex does not require opt-in")
        check(codex.supportsTerminalLaunch, "codex supports explicit-click Terminal launch")
        check(codex.pollMinutesBounds == 1...60, "codex poll bounds 1...60")
        check(codex.defaultPollMinutes == 5, "codex default poll 5m")

        check(agy.sourceCardTitle == "Antigravity", "antigravity source card title")
        check(agy.requiresOptIn, "antigravity requires opt-in")
        check(agy.supportsMultiGroupLimits && agy.supportsHiddenGroups, "antigravity supports multi-group & hidden groups")
        check(agy.knownGroupIDs == ["group:gemini", "group:claude-gpt"], "antigravity known group IDs")
        check(agy.pollMinutesBounds == 5...60, "antigravity poll bounds 5...60")
        check(agy.defaultPollMinutes == 15, "antigravity default poll 15m")

        check(!future.supportsProbing, "unsupported provider cannot probe")
        check(future.requiresOptIn, "unsupported provider requires opt-in")
        check(future.excludedClaudeFeatures == Set(ClaudeOnlyFeature.allCases), "unsupported excludes Claude-only features")
    }

    // MARK: 2. Curated 16-symbol badgeSymbol allowlist & omission when nil

    static func testBadgeSymbolValidationAndOmission() {
        check(BadgeSymbolAllowlist.symbols.count == 16, "curated badgeSymbol allowlist has exactly 16 symbols")
        check(BadgeSymbolAllowlist.symbolSet.count == 16, "curated badgeSymbol allowlist has 16 unique symbols")
        check(ProviderCapabilities.curatedBadgeSymbols == BadgeSymbolAllowlist.symbols, "ProviderCapabilities exposes curated 16 symbols")
        check(BadgeSymbolAllowlist.isAllowed("testtube.2"), "macOS 12+ testtube.2 symbol is allowed")
        check(!BadgeSymbolAllowlist.isAllowed("flask"), "macOS 14-only flask symbol is excluded from macOS 13+ allowlist")

        for sym in BadgeSymbolAllowlist.symbols {
            check(BadgeSymbolAllowlist.isAllowed(sym), "allowed symbol accepted: \(sym)")
            check(BadgeSymbolAllowlist.validated(sym) == sym, "validated symbol preserved: \(sym)")
        }

        let invalidSymbols = ["", "not.a.symbol", "flask", "🔥", "trash.fill", "person.crop.circle", "briefcase "]
        for bad in invalidSymbols {
            check(!BadgeSymbolAllowlist.isAllowed(bad), "invalid symbol rejected: '\(bad)'")
            check(BadgeSymbolAllowlist.validated(bad) == nil, "validated rejects: '\(bad)'")
        }

        // Omitted from JSON when nil
        let nilBadgeEntry = ToolProfileEntry(id: "tool-nil-badge", provider: .codex, name: "Codex", label: "CDX", badgeSymbol: nil)
        let enc = ToolProfilesStore.makeEncoder()
        if let data = try? enc.encode(nilBadgeEntry), let text = String(data: data, encoding: .utf8) {
            check(!text.contains("\"badgeSymbol\""), "badgeSymbol key is omitted from JSON when nil")
        } else {
            check(false, "failed to encode nilBadgeEntry")
        }

        // Invalid symbol passed to init or setter resolves to nil and is omitted from JSON
        var invalidEntry = ToolProfileEntry(id: "tool-bad-badge", provider: .codex, name: "Codex", label: "CDX", badgeSymbol: "bogus.symbol")
        check(invalidEntry.badgeSymbol == nil, "invalid badgeSymbol rejected at init")
        invalidEntry.badgeSymbol = "terminal"
        check(invalidEntry.badgeSymbol == "terminal", "valid curated badgeSymbol accepted by setter")
        invalidEntry.badgeSymbol = "emoji🚀"
        check(invalidEntry.badgeSymbol == nil, "invalid badgeSymbol rejected by setter")

        // Valid symbol encodes and decodes cleanly
        let validEntry = ToolProfileEntry(id: "tool-good-badge", provider: .codex, name: "Codex", label: "CDX", badgeSymbol: "sparkles")
        if let data = try? enc.encode(validEntry),
           let text = String(data: data, encoding: .utf8),
           let decoded = try? ToolProfilesStore.makeDecoder().decode(ToolProfileEntry.self, from: data) {
            check(text.contains("\"badgeSymbol\" : \"sparkles\""), "valid badgeSymbol is encoded")
            check(decoded.badgeSymbol == "sparkles", "valid badgeSymbol round-trips")
        } else {
            check(false, "failed to round-trip valid badgeSymbol")
        }

        // Unrecognized badgeSymbol and unrecognized position JSON expose nil / .end to callers
        // while round-tripping losslessly on re-encode until explicitly overwritten.
        let rawUnknownJSON = """
        {
          "id": "tool-json-unknown-badge-pos",
          "provider": "codex",
          "name": "Codex",
          "label": "CDX",
          "accent": "teal",
          "badgeSymbol": "unsupported.glyph",
          "position": { "anchor": "before", "profileId": "work", "weight": 2 }
        }
        """
        if var decoded = try? ToolProfilesStore.makeDecoder().decode(ToolProfileEntry.self, from: Data(rawUnknownJSON.utf8)),
           let reencoded = try? enc.encode(decoded),
           let reText = String(data: reencoded, encoding: .utf8),
           let redecoded = try? ToolProfilesStore.makeDecoder().decode(ToolProfileEntry.self, from: reencoded) {
            check(decoded.badgeSymbol == nil, "unrecognized badgeSymbol in JSON exposes nil to callers")
            check(decoded.position == .end, "unrecognized position object in JSON exposes .end to callers")
            check(reText.contains("\"badgeSymbol\" : \"unsupported.glyph\""), "unrecognized badgeSymbol round-trips losslessly on encode")
            check(reText.contains("\"anchor\" : \"before\""), "unrecognized position anchor round-trips losslessly on encode")
            check(reText.contains("\"profileId\" : \"work\""), "unrecognized position profileId round-trips losslessly on encode")
            check(reText.contains("\"weight\" : 2"), "unrecognized position extra field round-trips losslessly on encode")
            check(redecoded == decoded, "re-decoded unknown badgeSymbol & position entry matches identically")

            // Explicitly overwriting via setters clears the preserved raw values
            decoded.badgeSymbol = nil
            decoded.position = .start
            if let clearedData = try? enc.encode(decoded), let clearedText = String(data: clearedData, encoding: .utf8) {
                check(!clearedText.contains("\"badgeSymbol\""), "explicitly clearing badgeSymbol omits key on encode")
                check(clearedText.contains("\"anchor\" : \"start\"") && !clearedText.contains("\"before\""),
                      "explicitly overwriting position replaces preserved raw position")
            } else {
                check(false, "failed to encode cleared entry")
            }
        } else {
            check(false, "failed to decode rawUnknownJSON with unrecognized badgeSymbol and position")
        }

        // Unrecognized string position also exposes .end and round-trips losslessly
        let rawStringPosJSON = """
        {
          "id": "tool-json-str-pos",
          "provider": "codex",
          "name": "Codex",
          "label": "CDX",
          "accent": "blue",
          "position": "pinned-top"
        }
        """
        if let decoded = try? ToolProfilesStore.makeDecoder().decode(ToolProfileEntry.self, from: Data(rawStringPosJSON.utf8)),
           let reencoded = try? enc.encode(decoded),
           let reText = String(data: reencoded, encoding: .utf8) {
            check(decoded.position == .end, "unrecognized string position exposes .end to callers")
            check(reText.contains("\"position\" : \"pinned-top\""), "unrecognized string position round-trips losslessly")
        } else {
            check(false, "failed to decode rawStringPosJSON")
        }
    }

    // MARK: 3. Exhaustive strict canProbe truth table

    static func testCanProbeTruthTable() {
        let cases: [(ProviderKind, Bool, Bool, Bool)] = [
            // Codex (requiresOptIn == false, supportsProbing == true)
            (.codex, false, false, false),
            (.codex, false, true,  false),
            (.codex, true,  false, true),
            (.codex, true,  true,  true),
            // Antigravity (requiresOptIn == true, supportsProbing == true)
            (.antigravity, false, false, false),
            (.antigravity, false, true,  false),
            (.antigravity, true,  false, false),
            (.antigravity, true,  true,  true),
            // Unsupported future provider (supportsProbing == false, requiresOptIn == true)
            (.unsupported("future-ai"), false, false, false),
            (.unsupported("future-ai"), false, true,  false),
            (.unsupported("future-ai"), true,  false, false),
            (.unsupported("future-ai"), true,  true,  false),
        ]

        for (provider, enabled, consent, expected) in cases {
            let entry = ToolProfileEntry(
                id: "tool-probe-\(provider.rawValue)-\(enabled)-\(consent)",
                provider: provider,
                name: provider.displayName,
                label: "TST",
                enabled: enabled,
                probeConsent: consent
            )
            check(entry.canProbe == expected, "canProbe(\(provider), enabled=\(enabled), consent=\(consent)) == \(expected)")
        }
    }

    // MARK: 4. Antigravity 5...60 min poll clamping & notify defaults

    static func testPollIntervalClamping() {
        // Antigravity init clamping
        let agyLow = ToolProfileEntry(id: "tool-agy-low", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: 1)
        let agyZero = ToolProfileEntry(id: "tool-agy-zero", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: 0)
        let agyNeg = ToolProfileEntry(id: "tool-agy-neg", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: -10)
        let agyMid = ToolProfileEntry(id: "tool-agy-mid", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: 20)
        var agyHigh = ToolProfileEntry(id: "tool-agy-high", provider: .antigravity, name: "AGY", label: "AGY", pollMinutes: 120)

        check(agyLow.pollMinutes == 5, "antigravity pollMinutes 1 clamped to 5")
        check(agyZero.pollMinutes == 5, "antigravity pollMinutes 0 clamped to 5")
        check(agyNeg.pollMinutes == 5, "antigravity pollMinutes -10 clamped to 5")
        check(agyMid.pollMinutes == 20, "antigravity pollMinutes 20 kept")
        check(agyHigh.pollMinutes == 60, "antigravity pollMinutes 120 clamped to 60")

        // Setter clamping
        agyHigh.pollMinutes = 2
        check(agyHigh.pollMinutes == 5, "antigravity setter clamps 2 -> 5")
        agyHigh.pollMinutes = 999
        check(agyHigh.pollMinutes == 60, "antigravity setter clamps 999 -> 60")

        // Decode clamping from JSON
        let rawLowAgy = """
        { "id": "tool-agy-json", "provider": "antigravity", "name": "Antigravity", "label": "AGY", "pollMinutes": 1 }
        """
        if let decoded = try? ToolProfilesStore.makeDecoder().decode(ToolProfileEntry.self, from: Data(rawLowAgy.utf8)) {
            check(decoded.pollMinutes == 5, "antigravity JSON pollMinutes 1 clamped to 5 on decode")
        } else {
            check(false, "failed to decode rawLowAgy")
        }

        // Codex bounds 1...60
        let codexLow = ToolProfileEntry(id: "tool-cdx-low", provider: .codex, name: "Codex", label: "CDX", pollMinutes: 0)
        let codexOne = ToolProfileEntry(id: "tool-cdx-1", provider: .codex, name: "Codex", label: "CDX", pollMinutes: 1)
        let codexHigh = ToolProfileEntry(id: "tool-cdx-hi", provider: .codex, name: "Codex", label: "CDX", pollMinutes: 90)
        check(codexLow.pollMinutes == 1, "codex pollMinutes 0 clamped to 1")
        check(codexOne.pollMinutes == 1, "codex pollMinutes 1 allowed")
        check(codexHigh.pollMinutes == 60, "codex pollMinutes 90 clamped to 60")

        // Auto-discovered vs explicit add notify default
        let autoCodex = ToolProfileEntry(id: "tool-auto", provider: .codex, name: "Codex", label: "CDX", autoDiscovered: true)
        let explicitCodex = ToolProfileEntry(id: "tool-manual", provider: .codex, name: "Codex", label: "CDX", autoDiscovered: false)
        check(autoCodex.notify == false, "auto-discovered tool defaults notify = false")
        check(explicitCodex.notify == true, "explicitly added tool defaults notify = true")
        check(autoCodex.iconHidden == true, "non-Claude tool defaults iconHidden = true (Dock OFF)")
        check(autoCodex.menuBar == false, "non-Claude tool defaults menuBar = false (Menu bar OFF)")
    }

    // MARK: 5. Compact 2-slot limit projection

    static func testCompactLimitProjection() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_003_600)
        let windows: [ToolLimitWindow] = [
            ToolLimitWindow(group: "group:gemini", kind: .fiveHour, usedPercent: 35, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:gemini", kind: .weekly, usedPercent: 80, resetsAt: t2, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .fiveHour, usedPercent: 95, resetsAt: t2, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .weekly, usedPercent: 40, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:claude-gpt", kind: .other("window_43200m"), usedPercent: 100, resetsAt: t1, active: true),
        ]

        // Default worstAcrossVisibleGroups surfaces maxed 95% 5h in claude-gpt AND 80% wk in gemini,
        // and ignores `.other("window_43200m")` cleanly.
        let worst = CompactLimitProjector.project(windows, mode: .worstAcrossVisibleGroups)
        check(worst.fiveHour?.group == "group:claude-gpt" && worst.fiveHour?.usedPercent == 95, "worst 5h picks 95% claude-gpt")
        check(worst.weekly?.group == "group:gemini" && worst.weekly?.usedPercent == 80, "worst weekly picks 80% gemini")

        // Pure `.other` windows yield nil slots
        let onlyOther = CompactLimitProjector.project([
            ToolLimitWindow(group: "all", kind: .other("window_43200m"), usedPercent: 100, resetsAt: t1, active: true)
        ])
        check(onlyOther.fiveHour == nil && onlyOther.weekly == nil, "CompactLimitProjector ignores .other window kinds")

        // Hiding claude-gpt narrows worstAcrossVisibleGroups to gemini
        let hiddenCG = CompactLimitProjector.project(windows, mode: .worstAcrossVisibleGroups, hiddenGroups: ["group:claude-gpt"])
        check(hiddenCG.fiveHour?.group == "group:gemini" && hiddenCG.fiveHour?.usedPercent == 35, "hidden group excluded from 5h worst")
        check(hiddenCG.weekly?.group == "group:gemini" && hiddenCG.weekly?.usedPercent == 80, "visible gemini weekly remains")

        // Pinned group restricts strictly to pinned group when visible
        let pinned = CompactLimitProjector.project(windows, mode: .pinnedGroup("group:gemini"))
        check(pinned.fiveHour?.group == "group:gemini" && pinned.fiveHour?.usedPercent == 35, "pinned gemini 5h")
        check(pinned.weekly?.group == "group:gemini" && pinned.weekly?.usedPercent == 80, "pinned gemini weekly")

        // Pinned group that is hidden falls back to worst-across-visible
        let pinnedHidden = CompactLimitProjector.project(
            windows,
            mode: .pinnedGroup("group:gemini"),
            hiddenGroups: ["group:gemini"]
        )
        check(pinnedHidden.fiveHour?.group == "group:claude-gpt" && pinnedHidden.fiveHour?.usedPercent == 95,
              "hidden pinned group falls back to worst-across-visible 5h")
        check(pinnedHidden.weekly?.group == "group:claude-gpt" && pinnedHidden.weekly?.usedPercent == 40,
              "hidden pinned group falls back to worst-across-visible weekly")

        // All groups hidden guard returns (nil, nil) for both worst and pinned modes
        let allHiddenWorst = CompactLimitProjector.project(
            windows,
            mode: .worstAcrossVisibleGroups,
            hiddenGroups: ["group:gemini", "group:claude-gpt"]
        )
        let allHiddenPinned = CompactLimitProjector.project(
            windows,
            mode: .pinnedGroup("group:gemini"),
            hiddenGroups: ["group:gemini", "group:claude-gpt"]
        )
        check(allHiddenWorst.fiveHour == nil && allHiddenWorst.weekly == nil, "all groups hidden returns nil slots (worst)")
        check(allHiddenPinned.fiveHour == nil && allHiddenPinned.weekly == nil, "all groups hidden returns nil slots (pinned)")

        // Active-vs-idle ordering: active 10% beats idle 95%
        let activeVsIdle = CompactLimitProjector.project([
            ToolLimitWindow(group: "group:idle-high", kind: .fiveHour, usedPercent: 95, resetsAt: t1, active: false),
            ToolLimitWindow(group: "group:active-low", kind: .fiveHour, usedPercent: 10, resetsAt: t2, active: true),
        ])
        check(activeVsIdle.fiveHour?.group == "group:active-low", "active window beats higher-percent idle window")

        // Tie-break 1: sooner resetsAt wins when active and usedPercent tie
        let tieReset = CompactLimitProjector.project([
            ToolLimitWindow(group: "group:alpha", kind: .fiveHour, usedPercent: 50, resetsAt: t2, active: true),
            ToolLimitWindow(group: "group:beta", kind: .fiveHour, usedPercent: 50, resetsAt: t1, active: true),
        ])
        check(tieReset.fiveHour?.group == "group:beta", "sooner resetsAt breaks usedPercent tie")

        // Tie-break 2: non-nil resetsAt beats nil resetsAt
        let tieNilReset = CompactLimitProjector.project([
            ToolLimitWindow(group: "group:alpha", kind: .fiveHour, usedPercent: 50, resetsAt: nil, active: true),
            ToolLimitWindow(group: "group:beta", kind: .fiveHour, usedPercent: 50, resetsAt: t2, active: true),
        ])
        check(tieNilReset.fiveHour?.group == "group:beta", "non-nil resetsAt beats nil resetsAt")

        // Tie-break 3: lexicographically earlier group wins deterministically when all else ties
        let tieLex = CompactLimitProjector.project([
            ToolLimitWindow(group: "group:zeta", kind: .weekly, usedPercent: 60, resetsAt: t1, active: true),
            ToolLimitWindow(group: "group:alpha", kind: .weekly, usedPercent: 60, resetsAt: t1, active: true),
        ])
        check(tieLex.weekly?.group == "group:alpha", "lexicographically earlier group breaks full tie deterministically")
    }

    // MARK: 6. Round-trip encoding/decoding, lossless .unsupported("future-ai"), unknown-field passthrough

    static func testRoundTripUnsupportedAndUnknownFields() {
        let rawToolsJSON = """
        {
          "schemaVersion": 1,
          "futureTopFlag": true,
          "futureTopNested": { "alpha": 42, "tags": ["v2", "beta"] },
          "dismissedDefaults": ["antigravity"],
          "profiles": [
            {
              "id": "tool-future-1",
              "provider": "future-ai",
              "name": "Future AI",
              "label": "FUT",
              "accent": "purple",
              "color": "reserved-dock-face",
              "enabled": true,
              "autoDiscovered": false,
              "notify": true,
              "pollMinutes": 3,
              "position": { "anchor": "after", "profileId": "work" },
              "folder": "/opt/mock/future",
              "hiddenGroups": ["group:legacy"],
              "compactGroup": "group:pro",
              "probeConsent": false,
              "cachedSeatKey": "local-future-0001",
              "iconHidden": true,
              "menuBar": false,
              "vendorExtension": { "tier": "pro", "weights": [1, 2, 3], "note": null },
              "experimentalScore": 99.5
            },
            {
              "id": "tool-agy-1",
              "provider": "antigravity",
              "name": "Antigravity",
              "label": "AGY",
              "accent": "teal",
              "badgeSymbol": "cpu",
              "enabled": true,
              "autoDiscovered": true,
              "notify": false,
              "pollMinutes": 15,
              "position": { "anchor": "start" },
              "folder": "/opt/mock/home",
              "agyPath": "/usr/local/bin/agy",
              "hiddenGroups": ["group:claude-gpt"],
              "probeConsent": true,
              "cachedSeatKey": "local-agy-0002",
              "iconHidden": true,
              "menuBar": false
            }
          ]
        }
        """

        let dec = ToolProfilesStore.makeDecoder()
        let enc = ToolProfilesStore.makeEncoder()

        guard let doc = try? dec.decode(ToolProfilesDocument.self, from: Data(rawToolsJSON.utf8)) else {
            check(false, "failed to decode rawToolsJSON")
            return
        }

        check(doc.schemaVersion == 1, "schemaVersion == 1")
        check(doc.dismissedDefaults == ["antigravity"], "dismissedDefaults decoded")
        check(doc.extraFields["futureTopFlag"] == .bool(true), "unknown top-level bool preserved")
        check(doc.extraFields["futureTopNested"] == .object(["alpha": .int(42), "tags": .array([.string("v2"), .string("beta")])]),
              "unknown top-level nested object preserved")
        check(doc.profiles.count == 2, "2 profiles decoded")

        let p0 = doc.profiles[0]
        check(p0.provider == .unsupported("future-ai"), "lossless .unsupported(\"future-ai\") decoded")
        check(p0.accent == "purple", "accent decoded from \"accent\" JSON key")
        check(p0.extraFields["color"] == .string("reserved-dock-face"), "reserved \"color\" key preserved in extraFields")
        check(p0.pollMinutes == 3, "unsupported provider preserves raw pollMinutes losslessly")
        check(p0.effectivePollMinutes == 5, "unsupported effectivePollMinutes clamps to safe floor 5")
        check(p0.position == .after("work"), "position .after(\"work\") decoded")
        check(p0.compactProjection == .pinnedGroup("group:pro"), "pinned compactGroup decoded")
        check(p0.badgeSymbol == nil, "absent badgeSymbol decodes as nil")
        check(p0.extraFields["experimentalScore"] == .number(99.5), "unknown profile float preserved")
        check(p0.extraFields["vendorExtension"] == .object([
            "tier": .string("pro"),
            "weights": .array([.int(1), .int(2), .int(3)]),
            "note": .null
        ]), "unknown profile nested object preserved")

        let p1 = doc.profiles[1]
        check(p1.provider == .antigravity, "antigravity decoded")
        check(p1.badgeSymbol == "cpu", "badgeSymbol cpu decoded")
        check(p1.position == .start, "position .start decoded")
        check(p1.agyPath == "/usr/local/bin/agy", "agyPath decoded")
        check(p1.probeConsent == true, "probeConsent decoded")

        // Round-trip re-encode and decode again
        guard let reData = try? enc.encode(doc),
              let reDoc = try? dec.decode(ToolProfilesDocument.self, from: reData),
              let reText = String(data: reData, encoding: .utf8) else {
            check(false, "failed to round-trip encode/decode ToolProfilesDocument")
            return
        }

        check(reDoc == doc, "ToolProfilesDocument round-trips identically (including .unsupported and extraFields)")
        check(reText.contains("\"provider\" : \"future-ai\""), "re-encoded JSON preserves \"future-ai\" provider string")
        check(reText.contains("\"accent\" : \"purple\""), "re-encoded JSON emits \"accent\" key")
        check(reText.contains("\"color\" : \"reserved-dock-face\""), "re-encoded JSON preserves reserved \"color\" key")
        check(reText.contains("\"futureTopFlag\" : true"), "re-encoded JSON preserves top-level unknown field")
        check(reText.contains("\"vendorExtension\""), "re-encoded JSON preserves profile-level unknown field")

        // Status record unknown-field, `.other("window_43200m")`, and per-window unknown-field round-trip
        let rawStatus = """
        {
          "profileId": "tool-future-1",
          "provider": "future-ai",
          "state": "ok",
          "updatedAt": "2026-12-25T00:00:00Z",
          "limits": [
            { "group": "all", "kind": "five_hour", "usedPercent": 12.5, "active": true },
            { "group": "all", "kind": "window_43200m", "usedPercent": 61.0, "active": true, "windowMinutes": 43200, "windowMeta": { "tier": "monthly" } }
          ],
          "futureMetric": "v9"
        }
        """
        if let st = try? dec.decode(ToolStatusRecord.self, from: Data(rawStatus.utf8)),
           let stData = try? enc.encode(st),
           let stText = String(data: stData, encoding: .utf8),
           let st2 = try? dec.decode(ToolStatusRecord.self, from: stData) {
            check(st2 == st, "ToolStatusRecord round-trips with .unsupported provider, .other window kind, and unknown fields")
            check(st2.limits.count == 2, "both five_hour and window_43200m windows decoded")
            check(st2.limits[1].kind == .other("window_43200m"), "window_43200m decodes as .other(\"window_43200m\")")
            check(st2.limits[1].extraFields["windowMinutes"] == .int(43200), "per-window unknown int field preserved")
            check(st2.limits[1].extraFields["windowMeta"] == .object(["tier": .string("monthly")]), "per-window unknown nested object preserved")
            check(stText.contains("\"kind\" : \"window_43200m\""), "window_43200m re-encodes losslessly")
            check(stText.contains("\"windowMinutes\" : 43200"), "per-window unknown field re-encodes losslessly")
            check(st2.extraFields["futureMetric"] == .string("v9"), "ToolStatusRecord unknown field preserved")
            let projected = CompactLimitProjector.project(st2.limits)
            check(projected.fiveHour?.usedPercent == 12.5 && projected.weekly == nil,
                  "CompactLimitProjector projects five_hour and ignores window_43200m")
        } else {
            check(false, "failed to round-trip ToolStatusRecord with window_43200m and unknown window fields")
        }
    }

    // MARK: 7. Atomic 0600 permissions & zero mutation of accounts.json / status/

    static func testAtomicStorePermissionsAndIsolation() {
        withTempDir { dir in
            // Use permissive umask(0) to prove explicit fchmod(0600) enforces 0600 regardless of process umask.
            let oldMask = umask(0)
            defer { umask(oldMask) }

            // Seed Claude-only accounts.json and status/claude-1.json
            let accountsURL = dir.appendingPathComponent("accounts.json")
            let statusDir = dir.appendingPathComponent("status", isDirectory: true)
            let claudeStatusURL = statusDir.appendingPathComponent("claude-1.json")
            try FileManager.default.createDirectory(at: statusDir, withIntermediateDirectories: true)

            let accountsBytes = Data("{\"accounts\":[{\"id\":\"claude-1\",\"name\":\"Main\"}]}\n".utf8)
            let claudeStatusBytes = Data("{\"state\":\"ok\",\"fiveHour\":22}\n".utf8)
            try accountsBytes.write(to: accountsURL)
            try claudeStatusBytes.write(to: claudeStatusURL)

            let store = ToolProfilesStore(baseFolder: dir)
            check(store.lock.lockURL.lastPathComponent == "accounts.lock", "default lockURL shares accounts.lock")
            let customLockURL = dir.appendingPathComponent("custom.lock")
            let customStore = ToolProfilesStore(baseFolder: dir, lockURL: customLockURL)
            check(customStore.lock.lockURL == customLockURL, "lockURL remains injectable for tests")
            check((try store.load()).profiles.isEmpty, "empty store loads empty document")

            let codex = ToolProfileEntry(
                id: "tool-codex-1",
                provider: .codex,
                name: "Codex",
                label: "CDX",
                accent: "blue",
                badgeSymbol: "terminal",
                autoDiscovered: true,
                folder: "/opt/mock/codex"
            )
            let agy = ToolProfileEntry(
                id: "tool-agy-1",
                provider: .antigravity,
                name: "Antigravity",
                label: "AGY",
                accent: "teal",
                autoDiscovered: false,
                pollMinutes: 15,
                position: .after("claude-1"),
                folder: "/opt/mock/agy",
                probeConsent: true,
                cachedSeatKey: "local-agy-1"
            )

            try store.edit { doc in
                doc.profiles = [codex, agy]
            }

            check(posixMode(at: store.toolsURL.path) == 0o600, "tools.json has strict 0600 permissions")
            check(posixMode(at: store.lock.lockURL.path) == 0o600, "accounts.lock has strict 0600 permissions")

            let rec = ToolStatusRecord(
                profileID: "tool-codex-1",
                provider: .codex,
                state: "ok",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
                limits: [ToolLimitWindow(group: "all", kind: .fiveHour, usedPercent: 45, active: true)],
                cachedSeatKey: "local-codex-1"
            )
            try store.saveStatus(rec)

            let statusFile = try store.statusURL(for: "tool-codex-1")
            check(posixMode(at: store.statusDirectoryURL.path) == 0o700, "newly created tool-status/ has strict 0700 permissions")
            check(posixMode(at: statusFile.path) == 0o600, "tool-status/<id>.json has strict 0600 permissions")
            check(try store.loadStatus(for: "tool-codex-1") == rec, "tool-status/<id>.json round-trips via store")
            check(try store.listStatusIDs() == ["tool-codex-1"], "listStatusIDs reports saved tool status")

            // Existing permissive tool-status/ directory (0755) is tightened to 0700 via O_NOFOLLOW fchmod
            check(chmod(store.statusDirectoryURL.path, 0o755) == 0, "loosen tool-status/ to 0755 for regression test")
            check(posixMode(at: store.statusDirectoryURL.path) == 0o755, "tool-status/ confirmed 0755 before saveStatus")
            try store.saveStatus(rec)
            check(posixMode(at: store.statusDirectoryURL.path) == 0o700, "existing tool-status/ tightened back to 0700 via fchmod")

            // Remove auto-discovered Codex -> dismisses default & removes its tool-status file
            let afterRemove = try store.removeProfile(id: "tool-codex-1")
            check(afterRemove.profiles.map(\.id) == ["tool-agy-1"], "removed profile gone from tools.json")
            check(afterRemove.dismissedDefaults == ["codex"], "auto-discovered removed profile added to dismissedDefaults")
            check(try store.loadStatus(for: "tool-codex-1") == nil, "removed profile tool-status deleted")

            // Slow probe saving status for removed profile is refused and does not recreate tool-status/<id>.json
            do {
                try store.saveStatus(rec)
                check(false, "saveStatus() should refuse removed profileID")
            } catch ToolStoreError.profileNotFound(let missingID) {
                check(missingID == "tool-codex-1", "saveStatus() throws profileNotFound for removed profileID")
            } catch {
                check(false, "saveStatus() threw unexpected error for removed profileID: \(error)")
            }
            check(try store.loadStatus(for: "tool-codex-1") == nil, "removed profile status file was not recreated")

            // Concurrent edit() calls under shared lock lose zero updates
            let concDir = dir.appendingPathComponent("case-concurrent", isDirectory: true)
            let concStore = ToolProfilesStore(baseFolder: concDir, lockTimeout: 10.0)
            let workerCount = 16
            let concFailures = OSAllocatedUnfairLock(initialState: [String]())
            DispatchQueue.concurrentPerform(iterations: workerCount) { i in
                do {
                    try concStore.edit { doc in
                        doc.profiles.append(ToolProfileEntry(
                            id: "tool-conc-\(i)",
                            provider: .codex,
                            name: "Concurrent \(i)",
                            label: "C\(i)"
                        ))
                    }
                } catch {
                    let said = "\(error)"
                    concFailures.withLock { $0.append(said) }
                }
            }
            let concErrors = concFailures.withLock { $0 }
            check(concErrors.isEmpty, "concurrent edit() calls produced zero errors: \(concErrors)")
            let concDoc = try concStore.load()
            let concIDs = Set(concDoc.profiles.map(\.id))
            let expectedConcIDs = Set((0..<workerCount).map { "tool-conc-\($0)" })
            check(concDoc.profiles.count == workerCount && concIDs == expectedConcIDs,
                  "concurrent edit() calls lost zero updates (got \(concDoc.profiles.count)/\(workerCount))")

            // Future schemaVersion > currentSchemaVersion: readable via load(), refused by edit()/save()/removeProfile()
            let futureDir = dir.appendingPathComponent("case-future-schema", isDirectory: true)
            try FileManager.default.createDirectory(at: futureDir, withIntermediateDirectories: true)
            let futureStore = ToolProfilesStore(baseFolder: futureDir)
            let futureRaw = Data("""
            {
              "schemaVersion": 2,
              "profiles": [
                { "id": "tool-v2", "provider": "codex", "name": "V2 Codex", "label": "CV2", "accent": "blue" }
              ],
              "dismissedDefaults": []
            }
            """.utf8)
            try futureRaw.write(to: futureStore.toolsURL)
            let loadedFuture = try futureStore.load()
            check(loadedFuture.schemaVersion == 2 && loadedFuture.profiles.map(\.id) == ["tool-v2"],
                  "load() still reads future schemaVersion 2 cleanly")

            var futureEditMutated = false
            do {
                try futureStore.edit { _ in futureEditMutated = true }
                check(false, "edit() should refuse schemaVersion > currentSchemaVersion")
            } catch ToolStoreError.futureSchemaVersion(let found, let supported) {
                check(found == 2 && supported == ToolProfilesDocument.currentSchemaVersion && !futureEditMutated,
                      "edit() throws futureSchemaVersion(2, 1) without mutating")
            }

            do {
                try futureStore.save(ToolProfilesDocument())
                check(false, "save() should refuse overwriting schemaVersion > currentSchemaVersion")
            } catch ToolStoreError.futureSchemaVersion(let found, let supported) {
                check(found == 2 && supported == ToolProfilesDocument.currentSchemaVersion,
                      "save() throws futureSchemaVersion(2, 1)")
            }

            do {
                try futureStore.removeProfile(id: "tool-v2")
                check(false, "removeProfile() should refuse schemaVersion > currentSchemaVersion")
            } catch ToolStoreError.futureSchemaVersion(let found, let supported) {
                check(found == 2 && supported == ToolProfilesDocument.currentSchemaVersion,
                      "removeProfile() throws futureSchemaVersion(2, 1)")
            }
            check(try Data(contentsOf: futureStore.toolsURL) == futureRaw,
                  "future schemaVersion tools.json remains untouched byte-for-byte")

            // Verify zero mutation to Claude-only accounts.json and status/
            let accountsAfter = try Data(contentsOf: accountsURL)
            let claudeStatusAfter = try Data(contentsOf: claudeStatusURL)
            let claudeStatusNames = try FileManager.default.contentsOfDirectory(atPath: statusDir.path)
            check(accountsAfter == accountsBytes, "accounts.json is 100% untouched byte-for-byte")
            check(claudeStatusAfter == claudeStatusBytes, "status/claude-1.json is 100% untouched byte-for-byte")
            check(claudeStatusNames == ["claude-1.json"], "zero non-Claude files written into status/")

            // Verify no leftover .tmp files
            let rootNames = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            check(!rootNames.contains(where: { $0.hasSuffix(".tmp") }), "no leftover .tmp files in base dir")
        }
    }

    // MARK: 8. Symlink refusal (O_NOFOLLOW), path traversal rejection & fail-closed lock

    static func testSymlinkRefusalAndFailClosedLock() {
        withTempDir { dir in
            let decoy = dir.appendingPathComponent("decoy.json")
            try Data("{\"decoy\":true}".utf8).write(to: decoy)

            // 8a. Symlink at tools.json refused for both read and write
            let sub1 = dir.appendingPathComponent("case-tools-link", isDirectory: true)
            try FileManager.default.createDirectory(at: sub1, withIntermediateDirectories: true)
            let linkTools = sub1.appendingPathComponent("tools.json")
            try FileManager.default.createSymbolicLink(at: linkTools, withDestinationURL: decoy)
            let store1 = ToolProfilesStore(baseFolder: sub1)

            do {
                _ = try store1.load()
                check(false, "load() should refuse symlink tools.json")
            } catch ToolStoreError.symlinkRefused {
                check(true, "load() refuses symlink tools.json")
            } catch {
                check(false, "load() threw unexpected error on symlink: \(error)")
            }

            do {
                try store1.save(ToolProfilesDocument())
                check(false, "save() should refuse symlink tools.json")
            } catch ToolStoreError.symlinkRefused {
                check(true, "save() refuses symlink tools.json")
            } catch {
                check(false, "save() threw unexpected error on symlink: \(error)")
            }
            check(try Data(contentsOf: decoy) == Data("{\"decoy\":true}".utf8), "decoy target untouched after symlink refusal")

            // 8b. Symlink at tool-status/<id>.json refused for read, write, and delete
            let sub2 = dir.appendingPathComponent("case-status-link", isDirectory: true)
            let statusDir2 = sub2.appendingPathComponent("tool-status", isDirectory: true)
            try FileManager.default.createDirectory(at: statusDir2, withIntermediateDirectories: true)
            let linkStatus = statusDir2.appendingPathComponent("tool-evil.json")
            try FileManager.default.createSymbolicLink(at: linkStatus, withDestinationURL: decoy)
            let store2 = ToolProfilesStore(baseFolder: sub2)
            try store2.save(ToolProfilesDocument(profiles: [
                ToolProfileEntry(id: "tool-evil", provider: .codex, name: "Evil", label: "EVL")
            ]))

            do {
                _ = try store2.loadStatus(for: "tool-evil")
                check(false, "loadStatus() should refuse symlink")
            } catch ToolStoreError.symlinkRefused {
                check(true, "loadStatus() refuses symlink")
            }

            do {
                try store2.saveStatus(ToolStatusRecord(profileID: "tool-evil", provider: .codex, state: "ok"))
                check(false, "saveStatus() should refuse symlink")
            } catch ToolStoreError.symlinkRefused {
                check(true, "saveStatus() refuses symlink")
            }

            do {
                try store2.deleteStatus(for: "tool-evil")
                check(false, "deleteStatus() should refuse symlink")
            } catch ToolStoreError.symlinkRefused {
                check(true, "deleteStatus() refuses symlink")
            }

            // 8c. Symlink at tool-status directory itself refused
            let sub3 = dir.appendingPathComponent("case-status-dir-link", isDirectory: true)
            try FileManager.default.createDirectory(at: sub3, withIntermediateDirectories: true)
            let decoyDir = dir.appendingPathComponent("decoy-dir", isDirectory: true)
            try FileManager.default.createDirectory(at: decoyDir, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: sub3.appendingPathComponent("tool-status"), withDestinationURL: decoyDir)
            let store3 = ToolProfilesStore(baseFolder: sub3)
            try store3.save(ToolProfilesDocument(profiles: [
                ToolProfileEntry(id: "tool-1", provider: .codex, name: "One", label: "ONE")
            ]))

            do {
                try store3.saveStatus(ToolStatusRecord(profileID: "tool-1", provider: .codex, state: "ok"))
                check(false, "saveStatus() should refuse symlinked tool-status directory")
            } catch ToolStoreError.symlinkRefused {
                check(true, "saveStatus() refuses symlinked tool-status directory")
            }

            // 8d. Symlink at lock file refused (fail-closed)
            let sub4 = dir.appendingPathComponent("case-lock-link", isDirectory: true)
            try FileManager.default.createDirectory(at: sub4, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: sub4.appendingPathComponent("tools.lock"), withDestinationURL: decoy)
            let lock4 = ToolFileLock(lockURL: sub4.appendingPathComponent("tools.lock"), timeout: 0.05)
            var ranUnlocked = false
            do {
                try lock4.withLock { ranUnlocked = true }
                check(false, "lock should fail closed on symlink lock file")
            } catch ToolStoreError.symlinkRefused {
                check(!ranUnlocked, "lock refused symlink and never executed body")
            }

            // 8e. Contended flock fails closed on timeout and never runs body unlocked
            let sub5 = dir.appendingPathComponent("case-lock-contended", isDirectory: true)
            let lockURL5 = sub5.appendingPathComponent("tools.lock")
            let lockA = ToolFileLock(lockURL: lockURL5, timeout: 0.5)
            let lockB = ToolFileLock(lockURL: lockURL5, timeout: 0.05)
            let held = try lockA.acquire()
            var bodyExecutedWhileHeld = false
            do {
                try lockB.withLock { bodyExecutedWhileHeld = true }
                check(false, "second flock must fail closed on timeout")
            } catch ToolStoreError.lockTimeout {
                check(!bodyExecutedWhileHeld, "contended flock timed out and never proceeded unlocked")
            }
            held.release()
            // After release, lockB succeeds cleanly
            var bodyExecutedAfterRelease = false
            try lockB.withLock { bodyExecutedAfterRelease = true }
            check(bodyExecutedAfterRelease, "lock succeeds cleanly once prior holder releases")

            // 8f. Path traversal & null-byte IDs rejected
            for badID in ["", "../escape", "a/b", ".hidden", "tool..bad", "a\\b", "space id", "tool\0evil", "\0"] {
                check(!ToolProfilesStore.isValidStatusID(badID), "isValidStatusID rejects '\(badID.debugDescription)'")
                do {
                    _ = try store2.statusURL(for: badID)
                    check(false, "invalid status ID '\(badID.debugDescription)' should be rejected")
                } catch ToolStoreError.invalidIdentifier {
                    check(true, "invalid status ID '\(badID.debugDescription)' rejected")
                }
            }
        }
    }

    // MARK: 9. Position anchor merge & zero collision with Claude profile named "Tool Codex"

    static func testPositionAnchorMergeAndNoCollision() {
        let c1 = ClaudeProfileSummary(id: "work", name: "Work", label: "WRK", enabled: true)
        let c2 = ClaudeProfileSummary(id: "tool-codex", name: "Tool Codex", label: "TCD", enabled: true)
        let c3 = ClaudeProfileSummary(id: "personal", name: "Personal", label: "PRS", enabled: false)

        let tStart1 = ToolProfileEntry(id: "tool-s1", provider: .antigravity, name: "AGY First", label: "AG1", position: .start)
        let tStart2 = ToolProfileEntry(id: "tool-s2", provider: .codex, name: "Codex Start", label: "CS2", position: .start)
        // Deliberately reuse the EXACT same local ID `"tool-codex"` AND name `"Tool Codex"` as Claude profile `c2`!
        let tCollision = ToolProfileEntry(id: "tool-codex", provider: .codex, name: "Tool Codex", label: "CDX", position: .after("work"))
        let tAfterWork2 = ToolProfileEntry(id: "tool-after-work-2", provider: .antigravity, name: "AGY After Work", label: "AGW", position: .after("work"))
        let tChain = ToolProfileEntry(id: "tool-chain", provider: .unsupported("future-ai"), name: "Future Chain", label: "FCH", position: .after("codex:tool-codex"))
        let tMissing = ToolProfileEntry(id: "tool-missing", provider: .codex, name: "Orphan Anchor", label: "ORP", position: .after("does-not-exist"))
        let tEnd = ToolProfileEntry(id: "tool-end", provider: .antigravity, name: "AGY End", label: "AGE", position: .end)

        let merged = ProfileCatalog.merge(
            claudeProfiles: [c1, c2, c3],
            toolProfiles: [tStart1, tStart2, tCollision, tAfterWork2, tChain, tMissing, tEnd]
        )

        let expectedIDs: [String] = [
            "antigravity:tool-s1",
            "codex:tool-s2",
            "claude:work",
            "codex:tool-codex",
            "future-ai:tool-chain",
            "antigravity:tool-after-work-2",
            "claude:tool-codex",
            "claude:personal",
            "codex:tool-missing",
            "antigravity:tool-end"
        ]
        check(merged.map(\.id.rawValue) == expectedIDs, "merged catalog order matches anchor rules: got \(merged.map(\.id.rawValue))")

        // Verify zero collision between Claude "Tool Codex" (id: "tool-codex") and Codex "Tool Codex" (id: "tool-codex")
        let claudeToolCodex = merged.first { $0.provider == .claude && $0.name == "Tool Codex" }
        let codexToolCodex = merged.first { $0.provider == .codex && $0.name == "Tool Codex" }
        check(claudeToolCodex != nil && codexToolCodex != nil, "both Claude \"Tool Codex\" and Codex \"Tool Codex\" exist in catalog")
        check(claudeToolCodex?.id != codexToolCodex?.id, "provider-namespaced CatalogProfileIDs never collide")
        check(ProfileCatalog.members(merged).count == expectedIDs.count, "ProfileCatalog.members() preserves all distinct IDs")
        check(ProfileCatalog.hasMultipleProviders(merged), "catalog detects multiple providers")

        // Cycle resilience: two `.after` tools referencing each other terminate cleanly and fall back to `.end`
        let cycA = ToolProfileEntry(id: "cyc-a", provider: .codex, name: "Cyc A", label: "CA", position: .after("cyc-b"))
        let cycB = ToolProfileEntry(id: "cyc-b", provider: .antigravity, name: "Cyc B", label: "CB", position: .after("cyc-a"))
        let cycMerged = ProfileCatalog.merge(claudeProfiles: [c1], toolProfiles: [cycA, cycB])
        check(cycMerged.map(\.id.rawValue) == ["claude:work", "codex:cyc-a", "antigravity:cyc-b"],
              "cyclic .after anchors terminate and fall back cleanly to .end")
        let cycWithEnd = ProfileCatalog.merge(claudeProfiles: [], toolProfiles: [cycA, tEnd, cycB])
        check(cycWithEnd.map(\.id.rawValue) == ["codex:cyc-a", "antigravity:cyc-b", "antigravity:tool-end"],
              "[a.after(b), E .end, b.after(a)] merges deterministically as [a, b, E]: got \(cycWithEnd.map(\.id.rawValue))")

        // Regression: `.after(X)` when `X` is an `.end` tool
        let rCodex = ToolProfileEntry(id: "codex", provider: .codex, name: "Codex", label: "CDX", position: .after("agy"))
        let rAgy = ToolProfileEntry(id: "agy", provider: .antigravity, name: "Antigravity", label: "AGY", position: .end)
        let afterEnd1 = ProfileCatalog.merge(claudeProfiles: [], toolProfiles: [rCodex, rAgy])
        check(afterEnd1.map(\.id.rawValue) == ["antigravity:agy", "codex:codex"],
              "[Codex .after(agy), Agy .end] yields Agy, Codex: got \(afterEnd1.map(\.id.rawValue))")

        let rA = ToolProfileEntry(id: "A", provider: .codex, name: "A", label: "A", position: .end)
        let rB = ToolProfileEntry(id: "B", provider: .antigravity, name: "B", label: "B", position: .end)
        let rC = ToolProfileEntry(id: "C", provider: .codex, name: "C", label: "C", position: .after("A"))
        let afterEnd2 = ProfileCatalog.merge(claudeProfiles: [], toolProfiles: [rA, rB, rC])
        check(afterEnd2.map(\.id.rawValue) == ["codex:A", "codex:C", "antigravity:B"],
              "[A .end, B .end, C .after(A)] yields A, C, B: got \(afterEnd2.map(\.id.rawValue))")

        // Unified enabled / allDisabled helpers
        let allOff = ProfileCatalog.merge(
            claudeProfiles: [ClaudeProfileSummary(id: "c-off", name: "Off", label: "OFF", enabled: false)],
            toolProfiles: [ToolProfileEntry(id: "t-off", provider: .codex, name: "Off Tool", label: "OT", enabled: false)]
        )
        check(ProfileCatalog.allDisabled(allOff), "allDisabled true when all Claude + tool profiles disabled")
        check(ProfileCatalog.enabled(allOff).isEmpty, "enabled() empty when all disabled")
        check(!ProfileCatalog.allDisabled([]), "allDisabled false for empty catalog")
    }
}
