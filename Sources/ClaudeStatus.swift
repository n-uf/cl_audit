// Claude's own service status, as data: what https://status.claude.com/api/v2/summary.json (a public Statuspage feed, no key)
// says about the parts cl_audit's readers care about, and the words for it. No view, no network: the poll that fetches it
// is ClaudeStatusPoller.swift (the agent's), and the screens that show it are in Modules/audit_ui.
//
// This file is compiled into the Dock tile plug-in and the widget too (StatusRecord carries the model as one optional
// field), so it imports Foundation only and reaches no network, process or Keychain code.
//
// - `ClaudeStatus`: the overall indicator, the three components (Claude Code, claude.ai, the API that serves usage), the
//   active incident and when it was fetched. Components are matched by name and defensively: a renamed or missing one is
//   `.unknown`, never an outage.
// - `ClaudeStatus.parse`: the feed's bytes in; nil for anything that isn't a summary (the poll then keeps its last state).
// - `isStale`: a status not fetched for 30 minutes is old and no screen takes it for what is true now.
// - `failureReason`: "Claude reports a problem: Elevated errors on Claude Code", the words a failed usage read gets while the
//   API or Claude Code has a problem (OldNumbers says them).

import Foundation

struct ClaudeStatus: Codable, Equatable {
    /// How well a part works. Ordered by how bad: `unknown` is not a level of its own, it means "not known".
    enum Level: String, Codable, Equatable {
        case unknown, operational, maintenance, degraded, partialOutage, majorOutage

        /// A word this build doesn't know (a newer record's) reads as unknown.
        init(from decoder: Decoder) throws {
            self = Level(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .unknown
        }

        /// The part is not working as it should (planned maintenance is not a fault).
        var isProblem: Bool { self == .degraded || self == .partialOutage || self == .majorOutage }

        fileprivate var rank: Int {
            switch self {
            case .unknown: return 0
            case .operational: return 1
            case .maintenance: return 2
            case .degraded: return 3
            case .partialOutage: return 4
            case .majorOutage: return 5
            }
        }
    }

    /// The active incident: its name as Claude's status page words it, its status ("investigating", "identified",
    /// "monitoring"…) and when it started.
    struct Incident: Codable, Equatable {
        var name: String
        var status: String
        var startedAt: Date?
    }

    /// The page's overall indicator (all systems operational, minor, major, critical, maintenance).
    var overall: Level
    /// The page's own sentence for it ("All Systems Operational"), as it came.
    var overallText: String?
    var claudeCode: Level
    var claudeAI: Level
    /// The API that serves usage (api.anthropic.com).
    var api: Level
    var incident: Incident?
    /// When the feed was last fetched well: this state is that old.
    var fetchedAt: Date

    /// Older than this, nothing says what the service is doing now.
    static let staleAfter: TimeInterval = 30 * 60

    func isStale(now: Date = Date()) -> Bool { now.timeIntervalSince(fetchedAt) > Self.staleAfter }

    // MARK: the words

    /// What is wrong with the API or Claude Code now, short: the incident's name, else which one and how. nil while both are
    /// fine or not known, or when the state is stale. One that is only under maintenance, or a part not named in the feed, is
    /// no problem here.
    func readersProblem(now: Date = Date()) -> String? {
        guard !isStale(now: now) else { return nil }
        let worst = [(claudeCode, "Claude Code"), (api, "The Claude API")].filter { $0.0.isProblem }.max { $0.0.rank < $1.0.rank }
        guard let worst else { return nil }
        if let name = incident?.name { return name }
        return worst.1 + (worst.0 == .degraded ? " is slower than usual" : " is having problems")
    }

    /// "Claude reports a problem: Elevated errors on Claude Code": the reason a failed usage read gets, nil when there is none.
    func failureReason(now: Date = Date()) -> String? {
        readersProblem(now: now).map { Self.reportsPrefix + $0 }
    }

    static let reportsPrefix = "Claude reports a problem: "

    // MARK: reading the feed

    /// The status page's address (the feed the poll fetches).
    static let feedURL = URL(string: "https://status.claude.com/api/v2/summary.json")!

    /// The summary feed's bytes as a status fetched at `now`. nil when they aren't a summary at all (not JSON, or no `status`
    /// object), which the poll treats as a failed fetch. Anything inside that is missing or odd is `.unknown`, so a renamed
    /// component or a new field never makes a false outage.
    static func parse(_ data: Data, now: Date = Date()) -> ClaudeStatus? {
        guard data.count <= 2_000_000, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = root["status"] as? [String: Any] else { return nil }
        let overall: Level
        switch (status["indicator"] as? String)?.lowercased() {
        case "none": overall = .operational
        case "minor": overall = .degraded
        case "major": overall = .partialOutage
        case "critical": overall = .majorOutage
        case "maintenance": overall = .maintenance
        default: overall = .unknown
        }
        var out = ClaudeStatus(overall: overall, overallText: status["description"].flatMap { $0 as? String }.flatMap { clean($0, 80) },
                               claudeCode: .unknown, claudeAI: .unknown, api: .unknown, incident: nil, fetchedAt: now)
        // components, matched by name (lower case); a part named by several entries takes the worst of them
        var code: [Level] = [], ai: [Level] = [], api: [Level] = []
        for c in (root["components"] as? [[String: Any]]) ?? [] {
            guard c["group"] as? Bool != true, let name = c["name"] as? String else { continue }
            let level = componentLevel(c["status"] as? String)
            switch part(name) {
            case .claudeCode: code.append(level)
            case .claudeAI: ai.append(level)
            case .api: api.append(level)
            case nil: break
            }
        }
        out.claudeCode = worst(code); out.claudeAI = worst(ai); out.api = worst(api)
        out.incident = activeIncident((root["incidents"] as? [[String: Any]]) ?? [])
        return out
    }

    private enum Part { case claudeCode, claudeAI, api }

    /// Which of the three a component's name is, or nil (platform.claude.com, Claude for Government…). By the name's words,
    /// so a changed suffix or case still matches; anything that doesn't is not one of them.
    private static func part(_ name: String) -> Part? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        if n.hasPrefix("claude code") { return .claudeCode }
        if n == "claude.ai" || n.hasPrefix("claude.ai ") || n.hasPrefix("claude.ai(") { return .claudeAI }
        if n.contains("api.anthropic.com") || n == "claude api" || n.hasPrefix("claude api ") || n.hasPrefix("claude api(") || n == "api" { return .api }
        return nil
    }

    private static func componentLevel(_ s: String?) -> Level {
        switch s?.lowercased() {
        case "operational": return .operational
        case "degraded_performance": return .degraded
        case "partial_outage": return .partialOutage
        case "major_outage": return .majorOutage
        case "under_maintenance": return .maintenance
        default: return .unknown
        }
    }

    /// The worst known level; unknown when none is known (no such component, or none with a status we know).
    private static func worst(_ levels: [Level]) -> Level { levels.max { $0.rank < $1.rank } ?? .unknown }

    /// The incident to show: among the unresolved ones, a worse impact first, one that touches Claude Code or the API before one
    /// that doesn't, then the newest. nil when none is active.
    private static func activeIncident(_ list: [[String: Any]]) -> Incident? {
        struct Candidate { var incident: Incident; var touches: Bool; var impact: Int; var started: Date }
        var best: [Candidate] = []
        for i in list {
            let status = (i["status"] as? String)?.lowercased() ?? ""
            guard !["resolved", "postmortem", "completed"].contains(status), let name = (i["name"] as? String).flatMap({ clean($0, 120) }) else { continue }
            let started = (i["started_at"] as? String).flatMap(date) ?? (i["created_at"] as? String).flatMap(date)
            let names = ((i["components"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            let touches = names.contains { [.claudeCode, .api].contains(part($0)) }
            let impact = ["none": 0, "minor": 1, "major": 2, "critical": 3][(i["impact"] as? String)?.lowercased() ?? ""] ?? 0
            best.append(Candidate(incident: Incident(name: name, status: status.isEmpty ? "investigating" : status, startedAt: started),
                                  touches: touches, impact: impact, started: started ?? .distantPast))
        }
        return best.max { a, b in
            (a.touches ? 1 : 0, a.impact, a.started) < (b.touches ? 1 : 0, b.impact, b.started)
        }?.incident
    }

    /// Statuspage's times: ISO 8601 with fractional seconds and an offset ("2026-12-03T10:15:00.000-08:00"), or without.
    private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// Text from outside, made safe to draw on one line: control characters and runs of spaces become one space, cut at
    /// `limit` characters; nil when nothing is left.
    private static func clean(_ s: String, _ limit: Int) -> String? {
        let one = s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : String($0) }.joined()
        let words = one.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return words.isEmpty ? nil : String(words.prefix(limit))
    }

    /// The status as a view may draw it: nil when its fetch time is absurd, an incident time that is left out, and the
    /// words cut (a broken or hostile record never traps a view). StatusCodec.drawable applies it.
    func drawable(now: Date = Date()) -> ClaudeStatus? {
        func time(_ d: Date?) -> Date? { d.flatMap { abs($0.timeIntervalSince(now)) < 100 * 365 * 86400 ? $0 : nil } }
        guard time(fetchedAt) != nil else { return nil }
        var s = self
        s.overallText = overallText.flatMap { Self.clean($0, 80) }
        s.incident = incident.flatMap { i in
            Self.clean(i.name, 120).map { Incident(name: $0, status: Self.clean(i.status, 30) ?? "investigating", startedAt: time(i.startedAt)) }
        }
        return s
    }
}
