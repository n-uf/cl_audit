// ToolReading: a Codex or Antigravity profile with its last reading, and what follows from the two wherever it is shown (the groups shown,
// the two limits a small place has room for, how old it is, the words): the Dashboard and the launcher (ToolRows.swift), the menu bar
// (ToolMenuBar.swift), the Dock menu and the limit history. Also the keys by which all profiles, Claude's and the tools', are named in
// their one order. Plain values: nothing here opens a tool's files, starts a program or writes anything.

import AppKit
import audit_ui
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

    /// The limits of one of the program's groups of models; `title` nil: the program has one group.
    struct Section: Equatable {
        let id: String
        let title: String?
        let limits: [Limit]
    }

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
    /// The name with its program, said once: "Codex", "Codex Work".
    var fullName: String { name.localizedCaseInsensitiveContains(provider) ? name : "\(provider) \(name)" }
    var light: NSColor? { ProfileLED.lamp(TileColor(rawValue: entry.accent)).color }

    /// Its program is one this version reads and has not been allowed yet (Antigravity).
    var asksConsent: Bool { entry.capabilities.supportsProbing && entry.capabilities.requiresOptIn && !entry.probeConsent }
    /// What was read may be shown: a program this version reads, allowed where it has to be.
    var mayShow: Bool { entry.capabilities.supportsProbing && !asksConsent }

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

    /// The full limit of the two that holds the profile back, or nil.
    func full(now: Date = Date()) -> FullLimit? {
        let two = compact(now: now)
        return FullLimit.holding([two.five, two.week].compactMap { $0 }, now: now)
    }

    /// Its numbers are old (ProfileCore's FreshnessPolicy). A profile read less often than that policy's age is given its own interval
    /// and a little more, so a reading on time is never old. Numbers that may not be shown are never old: nothing is said of them.
    func isOld(now: Date = Date()) -> Bool {
        guard mayShow, let at = status?.updatedAt else { return false }
        var policy = FreshnessPolicy.standard
        policy.maxAge = max(policy.maxAge, TimeInterval(entry.effectivePollMinutes * 60 + 5 * 60))
        return (policy.stage(observedAt: at, now: now) ?? .stale) == .stale
    }

    /// Codex with no session file yet: the reading says so as a problem, which is nothing to warn about.
    var hasNoSessions: Bool {
        entry.provider == .codex && status?.updatedAt == nil
            && (status == nil || status?.state == "empty" || status?.problem?.hasPrefix("\(provider) gave no reading") == true)
    }

    /// How the last read failed, or nil.
    var failure: String? {
        guard !hasNoSessions, let problem = status?.problem else { return nil }
        return status?.updatedAt == nil ? problem : "Last refresh failed: \(problem)"
    }

    /// One limit's row: after its reset has passed it has no number.
    static func row(_ kind: ToolLimitWindowKind, used: Double?, resets: Date?, now: Date) -> Limit {
        let w = ToolLimitWords.window(kind), passed = resets.map { $0 <= now } ?? false
        return Limit(id: w.id, title: w.title, name: w.name, p: passed ? nil : used, resets: passed ? nil : resets, window: w.length)
    }

    /// The bars by group, the program's known groups first. A program with one group has no section header.
    func sections(now: Date = Date()) -> [Section] {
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
            return Section(id: group, title: oneUnnamed ? nil : ToolLimitWords.group(group), limits: rows)
        }
    }
}

extension FullLimit {
    /// The full limit among a tool's 5-hour and weekly rows, or nil. Full: 100% as it reads and not yet reset. Of two, the one
    /// that resets last holds (an unknown reset counts as last, and the week wins a tie).
    static func holding(_ limits: [Limit], now: Date = Date()) -> FullLimit? {
        func full(_ id: String) -> Limit? {
            limits.first { $0.id == id }.flatMap { reads($0.p) && ($0.resets ?? .distantFuture) > now ? $0 : nil }
        }
        switch (full("5h"), full("wk")) {
        case (nil, nil): return nil
        case (let five?, nil): return FullLimit(kind: .fiveHour, resets: five.resets)
        case (nil, let week?): return FullLimit(kind: .week, resets: week.resets)
        case (let five?, let week?):
            let fiveLater = (five.resets ?? .distantFuture) > (week.resets ?? .distantFuture)
            return fiveLater ? FullLimit(kind: .fiveHour, resets: five.resets, alsoFull: .week)
                             : FullLimit(kind: .week, resets: week.resets, alsoFull: .fiveHour)
        }
    }

    /// Whether a percent reads 100, as a person reads it.
    static func reads(_ full: Double?) -> Bool { (full?.rounded() ?? 0) >= 100 }
}

extension ToolProfileEntry {
    /// The menu bar icon's look; the default one when the file has none. Setting the default writes none, and keeps what a newer
    /// version wrote beside the fields this one knows.
    var menuBarLook: MenuBarLook {
        get {
            guard let menuBarLookJSON, let data = try? JSONEncoder().encode(menuBarLookJSON),
                  let look = try? JSONDecoder().decode(MenuBarLook.self, from: data) else { return MenuBarLook() }
            return look
        }
        set {
            var fields: [String: ToolJSONValue] = [:]
            if case .object(let kept)? = menuBarLookJSON { fields = kept }
            for key in ["style", "colours", "label", "whenFull"] { fields[key] = nil }
            if newValue != MenuBarLook() {
                fields["style"] = .string(newValue.style.rawValue)
                fields["colours"] = .string(newValue.colours.rawValue)
                fields["label"] = .bool(newValue.label)
                fields["whenFull"] = .string(newValue.whenFull.rawValue)
            }
            menuBarLookJSON = fields.isEmpty ? nil : .object(fields)
        }
    }
}

extension ToolProfilesStore {
    /// The limit history beside this store (LimitHistory's folder) for the tool profile `id`, or nil when a Claude profile has that
    /// id: a history file is named by the id alone, and a Claude profile's is never a tool's to write or remove.
    func limitHistoryFolder(for id: String) -> URL? {
        let claude = Store.loadFile(at: baseFolder.appendingPathComponent("accounts.json"))?.accounts ?? []
        guard !claude.contains(where: { $0.id == id }) else { return nil }
        return baseFolder.appendingPathComponent("limit-history")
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
