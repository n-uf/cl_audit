// UsageCore: the Swift end of agent-usage, the open-source Rust library that holds the usage logic (https://github.com/n-uf/agent-usage):
// how a usage reply, Claude Code's answer, the profile reply and Claude's status page are read, and when the reader reads (the
// state machine, ReaderMachine.swift). It is vendored as a static library (Vendor/AGENT_USAGE, scripts/vendor.sh) and linked into the
// app only: never the widget, never the Dock tile plug-in, which read the status file and nothing else.
//
// What lives here is the boundary and nothing of the rules: the app's types (Usage, Credits, Seat, PlanFacts, ClaudeStatus) go to the
// core as JSON and come back as the same types, and the names the rest of the app and the checks always used (UsageParser,
// PlanFacts.parse, ClaudeStatus.parse) are kept, each one a call. The core never reads a credential, a file or a clock: every
// call here carries its `now`. Reader.swift still does the Keychain read, the HTTP requests and running `claude`; it hands the
// bodies and answers to the core.
//
// Times cross as seconds since 1970 (a Date's own `timeIntervalSince1970`, so a time that went through the core comes back to the
// same second and fraction it was given); an unbounded time in the core's state is the words "distantPast" / "distantFuture".
// Money crosses as exact decimal text. A number that is not finite crosses as "unknown" (JSON has no NaN).

import AgentUsage
import Foundation
import ProfileCore

enum UsageCore {
    // MARK: the calls

    /// One host operation of the core (`au_eval`): its JSON object, or nil when the core answers null (no limits in the reply,
    /// not a profile, not a status feed) or refuses the input (said on stderr: an input of ours the core does not take).
    static func eval(_ op: String, _ input: [String: Any]) -> [String: Any]? {
        guard let text = json(input), let raw = au_eval(op, text) else { return nil }
        defer { au_free(raw) }
        guard let out = object(String(cString: raw)) else { return nil }
        if let why = out["error"] as? String { report("\(op): \(why)"); return nil }
        return out
    }

    /// An operation that answers one word (`reader.belongs`), or nil.
    static func word(_ op: String, _ input: [String: Any]) -> String? {
        guard let text = json(input), let raw = au_eval(op, text) else { return nil }
        defer { au_free(raw) }
        return (try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8), options: [.fragmentsAllowed])) as? String
    }

    /// What the core refused or could not do, once per call, on stderr (the agent's own log keeps no such thing; a check sees it).
    static func report(_ what: String) { fputs("agent-usage: \(what)\n", stderr) }

    /// The core's version (the library's own word).
    static var version: String { String(cString: au_version()) }

    // MARK: JSON

    static func json(_ o: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) else {
            report("an input that is not JSON: \(o)")
            return nil
        }
        return String(data: d, encoding: .utf8)
    }

    static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) as? [String: Any]
    }

    /// A body's text for the core (`bodyText`: the core reads the JSON itself, and anything that is not JSON reads as nothing);
    /// nil when the bytes are not UTF-8 text.
    static func text(_ data: Data) -> String? { String(data: data, encoding: .utf8) }

    // MARK: values out (Swift to JSON)

    /// A number the core may read: unknown (null) when there is none or it is not finite.
    static func n(_ x: Double?) -> Any { x.flatMap { $0.isFinite ? $0 : nil } ?? NSNull() }
    /// A time as seconds since 1970, null when there is none.
    static func t(_ d: Date?) -> Any { n(d?.timeIntervalSince1970) }
    static func s(_ x: String?) -> Any { x ?? NSNull() }

    /// An amount as exact decimal text (4.2 is "4.2", never 4.2000000000000002); nil when it is not finite.
    static func decimal(_ x: Double?) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        let plain = "\(x)"
        guard plain.contains("e") || plain.contains("E") else { return plain }
        var f = String(format: "%.18f", x)
        while f.hasSuffix("0") { f.removeLast() }
        if f.hasSuffix(".") { f.removeLast() }
        return f
    }

    static func seat(_ x: Seat?) -> Any {
        guard let x else { return NSNull() }
        return ["provider": "claude", "account": x.account, "organization": s(x.organization), "email": s(x.email)] as [String: Any]
    }

    /// A reading in the core's form (what an event carries).
    static func usage(_ u: Usage?) -> Any {
        guard let u else { return NSNull() }
        return ["fiveHour": n(u.fiveHour), "fiveHourResets": t(u.fiveHourResets), "weekly": n(u.weekly), "weeklyResets": t(u.weeklyResets),
                "fetchedAt": t(u.fetchedAt), "source": u.source, "noFiveHour": u.noFiveHour,
                "scoped": u.scoped.map { ["name": $0.name, "percent": n($0.percent), "resetsAt": t($0.resets)] as [String: Any] },
                "credits": credits(u.credits)] as [String: Any]
    }

    static func credits(_ c: Credits?) -> Any {
        guard let c else { return NSNull() }
        return ["enabled": c.enabled, "used": decimal(c.used), "cap": decimal(c.cap), "currency": s(c.currency), "out": c.out,
                "spentAt": t(c.spentAt)] as [String: Any]
    }

    static func facts(_ f: PlanFacts?) -> Any {
        guard let f else { return NSNull() }
        return ["orgType": s(f.orgType), "tier": s(f.tier), "billing": s(f.billing), "status": s(f.status),
                "subscriptionCreatedAt": t(f.subscriptionCreatedAt), "hasMax": f.hasMax.map { $0 as Any } ?? NSNull(),
                "hasPro": f.hasPro.map { $0 as Any } ?? NSNull()] as [String: Any]
    }

    // MARK: values in (JSON to Swift)

    static func double(_ v: Any?) -> Double? {
        guard let x = v as? NSNumber, CFGetTypeID(x) != CFBooleanGetTypeID() else { return nil }
        return x.doubleValue
    }
    static func int(_ v: Any?) -> Int? { double(v).map { Int($0) } }
    static func bool(_ v: Any?) -> Bool? {
        guard let x = v as? NSNumber, CFGetTypeID(x) == CFBooleanGetTypeID() else { return nil }
        return x.boolValue
    }

    /// A time: a number, or the core's words for an unbounded one.
    static func date(_ v: Any?) -> Date? {
        if let w = v as? String { return w == "distantPast" ? .distantPast : w == "distantFuture" ? .distantFuture : nil }
        return double(v).map { Date(timeIntervalSince1970: $0) }
    }

    static func seat(_ o: [String: Any]?) -> Seat? {
        guard let o, let account = o["account"] as? String else { return nil }
        return Seat(account: account, organization: o["organization"] as? String, email: o["email"] as? String)
    }

    /// A reading from the core's own form (events, actions and the reader's state: `fiveHourResets`, `scoped[].resetsAt`, the
    /// amounts as text).
    static func usage(state o: [String: Any]?) -> Usage? {
        guard let o, let at = date(o["fetchedAt"]) else { return nil }
        var u = Usage(fiveHour: double(o["fiveHour"]), fiveHourResets: date(o["fiveHourResets"]), weekly: double(o["weekly"]),
                      weeklyResets: date(o["weeklyResets"]), fetchedAt: at, source: o["source"] as? String ?? "")
        u.scoped = scoped(o["scoped"])
        u.credits = credits(state: o["credits"] as? [String: Any])
        u.noFiveHour = bool(o["noFiveHour"]) ?? false
        return u
    }

    static func credits(state c: [String: Any]?) -> Credits? {
        c.map { c in
            Credits(enabled: bool(c["enabled"]) ?? false, used: amount(c["used"]), cap: amount(c["cap"]), currency: c["currency"] as? String,
                    out: bool(c["out"]) ?? false, spentAt: date(c["spentAt"]))
        }
    }

    private static func scoped(_ v: Any?) -> [ScopedLimit] {
        ((v as? [[String: Any]]) ?? []).compactMap { w in
            (w["name"] as? String).map { ScopedLimit(name: $0, percent: double(w["percent"]), resets: date(w["resetsAt"])) }
        }
    }

    /// An exact amount (text, or a number) as the Double the app keeps.
    private static func amount(_ v: Any?) -> Double? { (v as? String).flatMap { Double($0) } ?? double(v) }

    static func facts(state o: [String: Any]?) -> PlanFacts? {
        guard let o else { return nil }
        var f = PlanFacts()
        f.orgType = o["orgType"] as? String; f.tier = o["tier"] as? String; f.billing = o["billing"] as? String
        f.status = o["status"] as? String; f.subscriptionCreatedAt = date(o["subscriptionCreatedAt"])
        f.hasMax = bool(o["hasMax"]); f.hasPro = bool(o["hasPro"])
        return f
    }
}

// MARK: - The usage replies (what UsageParser always did, now the core's)

/// Anthropic's usage reply, Claude Code's answer and the profile reply read into the app's types. Each function is one call of the
/// core; the rules (the windows, the model limits, the credits, which plans have no five-hour limit, the dates) are its.
enum UsageParser {
    /// A date as a reply writes it (ISO 8601 text, or epoch seconds or milliseconds), read as the reply would be.
    static func date(_ v: Any?) -> Date? {
        guard v is String || v is NSNumber else { return nil }
        return fiveHour(["utilization": 0, "resets_at": v as Any])?.fiveHourResets
    }

    /// A window's percent under any of its names.
    static func percent(_ w: [String: Any]) -> Double? { fiveHour(w)?.fiveHour }

    /// (a window read through the core: the reply with just this one window)
    private static func fiveHour(_ w: [String: Any]) -> Usage? {
        guard JSONSerialization.isValidJSONObject(w) else { return nil }
        return UsageCore.usage(state: UsageCore.eval("usage.parse", ["body": ["five_hour": w], "now": 0, "source": ""])?["reading"] as? [String: Any])
    }

    /// Accepts {five_hour:{utilization,resets_at}, seven_day:{…}} and a {limits:[{type,percent,resets_at}]} variant.
    /// `now`: when it was read; `source`: how an app names where the numbers came from.
    static func fromAPI(_ data: Data, now: Date = Date(), source: String) -> Usage? {
        guard let text = UsageCore.text(data) else { return nil }
        return UsageCore.usage(state: UsageCore.eval("usage.parse", ["bodyText": text, "now": UsageCore.t(now), "source": source])?["reading"] as? [String: Any])
    }

    /// Claude Code's own answer to a `get_usage` control request, read from its output (stream-json, one JSON object a line): the
    /// numbers in the `control_response` for request `id`. nil: no such answer, an error answer, `rate_limits` null or empty of
    /// numbers. Never reads, logs or keeps a token.
    static func fromClaudeCode(_ output: Data, id: String, now: Date = Date(), source: String) -> Usage? {
        guard let out = claudeCode(output, id: id, now: now, source: source) else { return nil }
        return UsageCore.usage(state: (out["usage"] as? [String: Any])?["reading"] as? [String: Any])
    }

    /// Claude Code answered the `get_usage` request for `id` successfully, with `rate_limits` null (or not there): what it says
    /// for a folder with no plan, and for one with no sign-in at all. Never for an error answer, no answer, or limits with no
    /// numbers in them.
    static func claudeCodeSaidNoLimits(_ output: Data, id: String) -> Bool {
        claudeCode(output, id: id, now: Date(), source: "")?["saidNoLimits"] as? Bool ?? false
    }

    private static func claudeCode(_ output: Data, id: String, now: Date, source: String) -> [String: Any]? {
        // (decoded one line at a time: an output cut inside a multi-byte character, by the ask's timeout or its size cap, loses that
        // last line and nothing else, so the answer before it, and the "no limits" word, still count. The lines that decode go as
        // one text, `output`, which the core splits and parses itself; its `lines` input takes parsed objects, not text)
        let text = output.split(separator: 0x0A).compactMap { String(data: Data($0), encoding: .utf8) }.joined(separator: "\n")
        return UsageCore.eval("usage.claude_code", ["output": text, "requestId": id, "now": UsageCore.t(now), "source": source])
    }

    /// First e-mail address anywhere in the profile reply (it sits under account.email_address / email).
    static func email(_ data: Data) -> String? { profile(data)?["email"] as? String }

    /// The account's id in the profile reply (account.uuid), or nil when it names none (or an empty one).
    static func accountID(_ data: Data) -> String? { profile(data)?["accountId"] as? String }

    /// The account's organisation id in the profile reply (organization.uuid), or nil when it names none (or an empty one).
    static func organizationID(_ data: Data) -> String? { profile(data)?["organizationId"] as? String }

    /// The profile reply read by the core: its ids, address and plan facts.
    static func profile(_ data: Data) -> [String: Any]? {
        guard let text = UsageCore.text(data) else { return nil }
        return UsageCore.eval("profile.parse", ["bodyText": text])
    }
}

// MARK: - The plan facts

extension PlanFacts {
    /// The facts out of a profile reply's bytes; nil when it isn't a JSON object. (The core reads the plan and names the keys the
    /// reply's account and organisation objects have, names only, never values, for the log line.)
    static func parse(_ data: Data) -> PlanFacts? {
        guard let reply = UsageParser.profile(data), var f = UsageCore.facts(state: reply["plan"] as? [String: Any]) else { return nil }
        f.accountKeys = reply["accountKeys"] as? [String] ?? []
        f.organizationKeys = reply["organizationKeys"] as? [String] ?? []
        return f
    }

    /// What the facts say: a plan, no plan, or not clear (the core's rule, asked with the three fields it decides on).
    var verdict: Verdict {
        var account: [String: Any] = [:], organization: [String: Any] = [:]
        if let hasMax { account["has_claude_max"] = hasMax }
        if let hasPro { account["has_claude_pro"] = hasPro }
        if let orgType { organization["organization_type"] = orgType }
        let plan = UsageCore.eval("profile.parse", ["body": ["account": account, "organization": organization]])?["plan"] as? [String: Any]
        switch plan?["verdict"] as? String {
        case "paid": return .paid
        case "none": return .none
        default: return .unclear
        }
    }
}

// MARK: - Claude's status page

extension ClaudeStatus {
    /// The summary feed's bytes as a status fetched at `now`. nil when they aren't a summary at all (not JSON, no `status` object,
    /// or bigger than `maxBytes`), which the poll treats as a failed fetch. Anything inside that is missing or odd is `.unknown`.
    static func parse(_ data: Data, now: Date = Date()) -> ClaudeStatus? {
        guard let text = UsageCore.text(data),
              let o = UsageCore.eval("claude_status.parse", ["feedText": text, "now": UsageCore.t(now)]) else { return nil }
        func level(_ k: String) -> Level { Level(rawValue: o[k] as? String ?? "") ?? .unknown }
        var status = ClaudeStatus(overall: level("overall"), overallText: o["overallText"] as? String, claudeCode: level("claudeCode"),
                                  claudeAI: level("claudeAI"), api: level("api"), incident: nil, fetchedAt: now)
        if let i = o["incident"] as? [String: Any], let name = i["name"] as? String {
            status.incident = Incident(name: name, status: i["status"] as? String ?? "investigating", startedAt: UsageCore.date(i["startedAt"]))
        }
        return status
    }
}
