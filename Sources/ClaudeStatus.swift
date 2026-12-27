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
// - `ClaudeStatus.parse`: the feed's bytes in; nil for anything that isn't a summary (the poll then keeps its last state). The
//   agent-usage library reads the feed (Sources/UsageReplies.swift), so that function is not in this file.
// - `isStale`: a status not fetched for 30 minutes is old and no screen takes it for what is true now.
// - `failureReason`: "Claude reports a problem: Elevated errors on Claude Code", the words a read that failed on the service's side
//   gets while Claude Code, claude.ai or the API has a problem (OldNumbers says them, for those failures only).
// - `notice`: what the screens draw: the mark's tone and the one line, with the resolved line kept for 30 minutes.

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

    /// "14:10" today, "Mon 14:10" within the week, else "3 Dec 14:10" (OldNumbers.time says the numbers' own moments with it too).
    static func clock(_ at: Date, now: Date, calendar: Calendar) -> String {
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

    // (reading the feed is the agent-usage library's: `ClaudeStatus.parse` in Sources/UsageReplies.swift, which the Dock tile plug-in, the
    // Dock icon host and the widget, compiled with this file, do not link)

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
