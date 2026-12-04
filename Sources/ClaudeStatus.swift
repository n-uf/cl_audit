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

        init(name: String, status: String, startedAt: Date?) { self.name = name; self.status = status; self.startedAt = startedAt }

        /// Tolerant: a status or time of another shape is a plain default; no name at all throws (the status then has no incident).
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try c.decode(String.self, forKey: .name)
            status = (try? c.decode(String.self, forKey: .status)) ?? "investigating"
            startedAt = try? c.decode(Date.self, forKey: .startedAt)
        }
        private enum Keys: String, CodingKey { case name, status, startedAt }
    }

    /// The most a summary may be, in bytes: the poll stops a bigger reply early and the parser refuses one.
    static let maxBytes = 2_000_000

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

    /// Claude Code, claude.ai or the API is not working as it should (the page's overall indicator is not used: it also
    /// covers the Console, the cloud platforms and Government). Planned maintenance is no problem here.
    var hasProblem: Bool { [claudeCode, claudeAI, api].contains { $0.isProblem } }

    /// One of the three is in a major outage: the mark is red and the words say "an outage".
    var isOutage: Bool { [claudeCode, claudeAI, api].contains(.majorOutage) }

    /// What is wrong, short: the incident's name, else which part and how. nil while all three are fine or not known, or when
    /// the state is stale.
    func readersProblem(now: Date = Date()) -> String? {
        guard !isStale(now: now), hasProblem else { return nil }
        return problemTitle
    }

    /// The incident's name, else the worst part's own words ("Claude Code is slower than usual", "claude.ai is unavailable").
    private var problemTitle: String {
        if let name = incident?.name { return name }
        let parts = [(claudeCode, "Claude Code"), (claudeAI, "claude.ai"), (api, "The Claude API")]
        let worst = parts.filter { $0.0.isProblem }.max { $0.0.rank < $1.0.rank }
        return (worst?.1 ?? "Claude") + (worst?.0 == .degraded ? " is slower than usual" : worst?.0 == .majorOutage ? " is unavailable" : " is having problems")
    }

    /// "Claude reports a problem: Elevated errors on Claude Code" ("an outage" for a major one): the reason a failed usage
    /// read gets, nil when there is none.
    func failureReason(now: Date = Date()) -> String? {
        readersProblem(now: now).map { reportsWords + ": " + $0 }
    }

    /// "Claude reports a problem" / "Claude reports an outage", with no title: the menu's short failed-refresh reason.
    var reportsWords: String { isOutage ? "Claude reports an outage" : "Claude reports a problem" }

    /// What the screens draw: the mark's colour, the one line and whether it is the muted, resolved one. Built from the three
    /// parts only; nil when nothing is reported, when the feed can't be read (stale), and for a resolved one after 30 minutes.
    /// Nothing ever says "all fine".
    struct Notice: Equatable {
        enum Kind: Equatable { case problem, outage, resolved }
        var kind: Kind
        var text: String
        /// The mark on the icon and the card: a dot, amber or red; a resolved one has none (it is gone at once).
        var hasMark: Bool { kind != .resolved }
    }

    static let resolvedStays: TimeInterval = 30 * 60

    func notice(now: Date = Date(), calendar: Calendar = .current) -> Notice? {
        guard !isStale(now: now) else { return nil }
        if hasProblem {
            let since = incident?.startedAt.map { " · since " + Self.clock($0, now: now, calendar: calendar) } ?? ""
            return Notice(kind: isOutage ? .outage : .problem, text: reportsWords + ": " + problemTitle + since)
        }
        if let r = resolved, now.timeIntervalSince(r.at) <= Self.resolvedStays {
            return Notice(kind: .resolved, text: "Claude resolved a problem at " + Self.clock(r.at, now: now, calendar: calendar) + ": " + r.name)
        }
        return nil
    }

    /// "14:10" today, "Mon 14:10" within the week, else "3 Dec 14:10".
    private static func clock(_ at: Date, now: Date, calendar: Calendar) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_GB")
        f.dateFormat = calendar.isDate(at, inSameDayAs: now) ? "HH:mm" : now.timeIntervalSince(at) < 6 * 86400 ? "EEE HH:mm" : "d MMM HH:mm"
        return f.string(from: at)
    }

    /// A problem that has ended, kept for 30 minutes so a stall just before isn't a mystery: its title and when the poll saw it end.
    struct Resolved: Codable, Equatable {
        var name: String
        var at: Date
    }
    /// The last problem to end, within the last 30 minutes (the poll sets it when a fetch finds the parts well again after one
    /// that found a problem; a new problem clears it).
    var resolved: Resolved?

    /// This state fetched at `now` after `old`: a problem that has just ended is remembered as resolved (its title and `now`),
    /// an earlier one is carried while it is under 30 minutes old, and a problem now open clears it.
    func following(_ old: ClaudeStatus?, now: Date) -> ClaudeStatus {
        var s = self
        if s.hasProblem { s.resolved = nil; return s }
        if let old, old.hasProblem { s.resolved = Resolved(name: old.problemTitle, at: now) }
        else if let r = old?.resolved, now.timeIntervalSince(r.at) <= Self.resolvedStays { s.resolved = r }
        else { s.resolved = nil }
        return s
    }

    // MARK: reading the feed

    /// The status page's address (the feed the poll fetches).
    static let feedURL = URL(string: "https://status.claude.com/api/v2/summary.json")!

    /// The summary feed's bytes as a status fetched at `now`. nil when they aren't a summary at all (not JSON, or no `status`
    /// object), which the poll treats as a failed fetch. Anything inside that is missing or odd is `.unknown`, so a renamed
    /// component or a new field never makes a false outage.
    static func parse(_ data: Data, now: Date = Date()) -> ClaudeStatus? {
        guard data.count <= maxBytes, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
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
        let problem = Set([(Part.claudeCode, out.claudeCode), (.claudeAI, out.claudeAI), (.api, out.api)].filter { $0.1.isProblem }.map(\.0))
        out.incident = activeIncident((root["incidents"] as? [[String: Any]]) ?? [], problem: problem)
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

    /// The incident to name: among the unresolved ones, only one that touches a part that has a problem now (`problem`), the
    /// worse impact first, then the newest. nil when none does: another incident (the Console, a cloud platform) is never named
    /// for a part it doesn't touch, and the part's own words are used instead.
    private static func activeIncident(_ list: [[String: Any]], problem: Set<Part>) -> Incident? {
        struct Candidate { var incident: Incident; var impact: Int; var started: Date }
        var best: [Candidate] = []
        for i in list {
            let status = (i["status"] as? String)?.lowercased() ?? ""
            guard !["resolved", "postmortem", "completed"].contains(status), let name = (i["name"] as? String).flatMap({ clean($0, 120) }) else { continue }
            let names = ((i["components"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
            guard names.contains(where: { part($0).map(problem.contains) == true }) else { continue }
            let started = (i["started_at"] as? String).flatMap(date) ?? (i["created_at"] as? String).flatMap(date)
            let impact = ["none": 0, "minor": 1, "major": 2, "critical": 3][(i["impact"] as? String)?.lowercased() ?? ""] ?? 0
            best.append(Candidate(incident: Incident(name: name, status: status.isEmpty ? "investigating" : status, startedAt: started),
                                  impact: impact, started: started ?? .distantPast))
        }
        return best.max { a, b in (a.impact, a.started) < (b.impact, b.started) }?.incident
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
        s.resolved = resolved.flatMap { r in Self.clean(r.name, 120).flatMap { n in time(r.at).map { Resolved(name: n, at: $0) } } }
        s.incident = incident.flatMap { i in
            Self.clean(i.name, 120).map { Incident(name: $0, status: Self.clean(i.status, 30) ?? "investigating", startedAt: time(i.startedAt)) }
        }
        return s
    }

    /// The same state apart from when it was fetched: what decides whether the records need writing again.
    func sameContent(as other: ClaudeStatus) -> Bool {
        var a = self
        a.fetchedAt = other.fetchedAt
        return a == other
    }
}

extension ClaudeStatus {
    enum CodingKeys: String, CodingKey { case overall, overallText, claudeCode, claudeAI, api, incident, fetchedAt, resolved }

    /// Decoded tolerantly and never throwing: a record's `claudeStatus` of another shape (a build that renamed or dropped a field,
    /// a null, a string) must not fail the whole status record, which the Dock tile and the widget read with whatever build they
    /// are. What can't be read is unknown, an incident or resolved memory that can't be read is left out, and a fetch time that
    /// is missing is `.distantPast`, which `drawable` drops (the status is then nil, as if not fetched).
    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        func level(_ k: CodingKeys) -> Level { (try? c?.decode(Level.self, forKey: k)) ?? .unknown }
        self.init(overall: level(.overall), overallText: (try? c?.decode(String.self, forKey: .overallText)) ?? nil,
                  claudeCode: level(.claudeCode), claudeAI: level(.claudeAI), api: level(.api),
                  incident: (try? c?.decode(Incident.self, forKey: .incident)) ?? nil,
                  fetchedAt: (try? c?.decode(Date.self, forKey: .fetchedAt)) ?? .distantPast)
        resolved = (try? c?.decode(Resolved.self, forKey: .resolved)) ?? nil
    }
}
