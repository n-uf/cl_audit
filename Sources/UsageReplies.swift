// UsageReplies: what Anthropic's and Claude Code's replies say, in the app's types. The reading of them is agent-usage's, the open-source
// Rust library that holds the usage logic (https://github.com/n-uf/agent-usage), called through cl_kit's AgentUsageDirect (UsageRules): how a
// usage reply, the profile reply and Claude's status page are read. No rule is here, only the app's names for the library's answers. The
// library is linked into the app alone: never the widget, the Dock tile plug-in or the Dock icon apps, which read the status file and
// nothing else. None of the calls to it reads a credential, a file or a clock. (The one file read here is the status line's, usage.json:
// UsageParser.fromStatusLine.)

import AgentUsageDirect
import AgentUsageExchange
import Foundation
import ProfileCore

/// What the library refused or could not do, once per call, on stderr (the agent's own log keeps no such thing; a check sees it).
func reportUsage(_ what: String) { fputs("agent-usage: \(what)\n", stderr) }

/// The answer of a call to the library; nil when it refused or failed, which is said.
func usageAnswer<T>(_ what: String, _ call: () throws -> T) -> T? {
    do { return try call() } catch { reportUsage("\(what): \(error)"); return nil }
}

// MARK: - A reading: the app's type and the library's

/// An amount as exact decimal text (4.2 is "4.2", never 4.2000000000000002, and 50 is "50"); nil when it is not finite.
func exactAmount(_ x: Double?) -> ExactDecimal? {
    guard let x, x.isFinite else { return nil }
    var plain = "\(x)"
    if plain.hasSuffix(".0") { plain.removeLast(2) }
    if let d = ExactDecimal(plain) { return d }                      // (nil: written with an exponent)
    var f = String(format: "%.18f", x)
    while f.hasSuffix("0") { f.removeLast() }
    if f.hasSuffix(".") { f.removeLast() }
    return ExactDecimal(f)
}

/// JSON has no NaN and no infinity: a number that isn't one is not known.
private func finite(_ x: Double?) -> Double? { x.flatMap { $0.isFinite ? $0 : nil } }
private func finite(_ d: Date?) -> Date? { d.flatMap { $0.timeIntervalSince1970.isFinite ? $0 : nil } }

extension Credits {
    init(_ c: DirectReading.Credits) {
        self.init(enabled: c.enabled, used: c.used?.approximate, cap: c.cap?.approximate, currency: c.currency, out: c.out, spentAt: c.spentAt)
    }
    var direct: DirectReading.Credits {
        .init(enabled: enabled, used: exactAmount(used), cap: exactAmount(cap), currency: currency, out: out, spentAt: finite(spentAt))
    }
}

extension Usage {
    init(_ r: DirectReading) {
        self.init(fiveHour: r.fiveHour, fiveHourResets: r.fiveHourResets, weekly: r.weekly, weeklyResets: r.weeklyResets, fetchedAt: r.fetchedAt, source: r.source,
                  scoped: r.scoped.map { ScopedLimit(name: $0.name, percent: $0.percent, resets: $0.resetsAt) }, credits: r.credits.map(Credits.init), noFiveHour: r.noFiveHour)
    }
    var direct: DirectReading {
        DirectReading(fiveHour: finite(fiveHour), fiveHourResets: finite(fiveHourResets), weekly: finite(weekly), weeklyResets: finite(weeklyResets), fetchedAt: fetchedAt,
                      source: source, scoped: scoped.map { .init(name: $0.name, percent: finite($0.percent), resetsAt: finite($0.resets)) },
                      credits: credits?.direct, noFiveHour: noFiveHour)
    }
}

// MARK: - The usage reply and the profile reply

enum UsageParser {
    private struct Window: Encodable { var body: [String: JSONValue]; var now = 0; var source = "" }
    private struct Read: Decodable { var reading: DirectReading? }

    /// (one window read as the usage reply's would be: the reply with just that one)
    private static func fiveHour(_ window: JSONValue) -> DirectReading? {
        usageAnswer("usage.parse") { try UsageRules.eval("usage.parse", Window(body: ["five_hour": window]), as: Read?.self) }??.reading
    }

    /// A date as a reply writes it (ISO 8601 text, or epoch seconds or milliseconds), read as the reply would be.
    static func date(_ v: JSONValue?) -> Date? {
        guard let v, v.string != nil || v.double != nil else { return nil }
        return fiveHour(.object(["utilization": 0, "resets_at": v]))?.fiveHourResets
    }

    /// A window's percent under any of its names.
    static func percent(_ window: [String: JSONValue]) -> Double? { fiveHour(.object(window))?.fiveHour }

    /// Accepts {five_hour:{utilization,resets_at}, seven_day:{…}} and a {limits:[{type,percent,resets_at}]} variant.
    /// `now`: when it was read; `source`: how an app names where the numbers came from.
    static func fromAPI(_ data: Data, now: Date = Date(), source: String) -> Usage? {
        (usageAnswer("usage.parse") { try UsageRules.usage(data, now: now, source: source) } ?? nil).map(Usage.init)
    }

    /// The profile reply: whose the sign-in is and its plan facts. nil: it isn't one.
    static func profile(_ data: Data) -> UsageRules.ProfileReply? { usageAnswer("profile.parse") { try UsageRules.profile(data) } ?? nil }
}

// MARK: - The status line file

extension UsageParser {
    private struct StatusLine: Decodable { var five_hour: JSONValue?, seven_day: JSONValue?, updated_at: JSONValue? }

    /// The file the status line script writes: {five_hour:{used_percentage,resets_at}, seven_day:{…}, updated_at}.
    /// Used only while it is fresh: written in the last 15 minutes (Freshness), and dated no further ahead of this clock than any
    /// other observation may be (SurfaceSnapshot.clockSkew, agent-usage's 5 s; Freshness's own 60 s let one in that the shared
    /// readings refuse); otherwise it is ignored as if it weren't there (Claude Code writes it only while it runs, so an old one is
    /// old numbers). A limit whose reset has passed is left out (the week stays when the 5-hour reset just passed); nil when no
    /// limit is left.
    static func fromStatusLine(_ account: Account, now: Date = Date()) -> Usage? {
        let url = URL(fileURLWithPath: account.configDir).appendingPathComponent("usage.json")
        // bounded and never blocking (a FIFO named usage.json returns at once): this runs on the agent's main-thread tick
        guard let data = SafeRead.whole(url.path, max: SafeRead.recordMax),
              let j = try? JSONDecoder().decode(StatusLine.self, from: data),
              let updated = date(j.updated_at), Freshness.isFresh(updated, now: now, skew: SurfaceSnapshot.clockSkew) else { return nil }
        var u = Usage(fetchedAt: updated, source: "Claude Code status line")
        if let w = j.five_hour?.object { u.fiveHour = percent(w); u.fiveHourResets = date(w["resets_at"]) }
        if let w = j.seven_day?.object { u.weekly = percent(w); u.weeklyResets = date(w["resets_at"]) }
        u = u.current(now: now)
        return (u.fiveHour == nil && u.weekly == nil) ? nil : u
    }
}

// MARK: - The plan facts

extension PlanFacts {
    init(_ f: AgentUsageDirect.PlanFacts) {
        orgType = f.orgType; tier = f.tier; billing = f.billing; status = f.status
        subscriptionCreatedAt = f.subscriptionCreatedAt; hasMax = f.hasMax; hasPro = f.hasPro
    }
    /// (what an event of the reader carries: the facts, never the names of the reply's keys)
    var direct: AgentUsageDirect.PlanFacts {
        .init(orgType: orgType, tier: tier, billing: billing, status: status, subscriptionCreatedAt: finite(subscriptionCreatedAt), hasMax: hasMax, hasPro: hasPro)
    }

    /// The facts out of a profile reply; nil when it names none. (The library names the keys the reply's account and organisation objects
    /// have, names only, never values, for the log line.)
    init?(_ reply: UsageRules.ProfileReply) {
        guard let plan = reply.plan else { return nil }
        self.init(plan)
        accountKeys = reply.accountKeys; organizationKeys = reply.organizationKeys
    }
    static func parse(_ data: Data) -> PlanFacts? { UsageParser.profile(data).flatMap { PlanFacts($0) } }

    private struct Reply: Encodable {
        struct AccountFlags: Encodable { var has_claude_max: Bool?, has_claude_pro: Bool? }
        struct Organization: Encodable { var organization_type: String? }
        var account: AccountFlags, organization: Organization
    }
    private struct Asked: Encodable { var body: Reply }
    private struct Said: Decodable { var plan: AgentUsageDirect.PlanFacts? }

    /// What the facts say: a plan, no plan, or not clear (the library's rule, asked with the three fields it decides on).
    var verdict: Verdict {
        let asked = Asked(body: Reply(account: .init(has_claude_max: hasMax, has_claude_pro: hasPro), organization: .init(organization_type: orgType)))
        switch usageAnswer("profile.parse", { try UsageRules.eval("profile.parse", asked, as: Said.self) })?.plan?.verdict {
        case .paid?: return .paid
        case AgentUsageDirect.PlanFacts.Verdict.none?: return .none
        default: return .unclear
        }
    }
}

// MARK: - Claude's status page

extension ClaudeStatus {
    /// The summary feed's bytes as a status fetched at `now`. nil when they aren't a summary at all (not JSON, no `status` object,
    /// or bigger than `maxBytes`), which the poll treats as a failed fetch. Anything inside that is missing or odd is `.unknown`.
    static func parse(_ data: Data, now: Date = Date()) -> ClaudeStatus? {
        guard let r = usageAnswer("claude_status.parse", { try UsageRules.claudeStatus(data, now: now) }) ?? nil else { return nil }
        func level(_ word: String) -> Level { Level(rawValue: word) ?? .unknown }
        return ClaudeStatus(overall: level(r.overall), overallText: r.overallText, claudeCode: level(r.claudeCode), claudeAI: level(r.claudeAI), api: level(r.api),
                            incident: r.incident.map { Incident(name: $0.name, status: $0.status, startedAt: $0.startedAt) }, fetchedAt: now)
    }
}

#if CL_AUDIT_CHECKS
// MARK: - What only the checks look at

extension UsageParser {
    /// Claude Code's answer to a `get_usage` request out of its output, as the library reads it (the app never asks it itself: the library
    /// runs it, UsageExchange.refresh). The contract's cases go through here.
    static func fromClaudeCode(_ output: Data, id: String, now: Date = Date(), source: String) -> Usage? {
        (try? UsageRules.claudeCode(output, request: id, now: now, source: source))?.reading.map(Usage.init)
    }
    static func claudeCodeSaidNoLimits(_ output: Data, id: String) -> Bool {
        (try? UsageRules.claudeCode(output, request: id, now: Date(), source: ""))?.saidNoLimits ?? false
    }
}
#endif
