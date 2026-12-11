// UsageParser: Anthropic's usage reply read into numbers (cl_audit's; it came from cl_kit's ProfileCore, Core/Parsing.swift).

import Foundation
import ProfileCore

enum UsageParser {
    static func date(_ v: Any?) -> Date? {
        if let n = v as? NSNumber {
            let x = n.doubleValue
            return Date(timeIntervalSince1970: x > 1e12 ? x / 1000 : x)
        }
        guard let s = v as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    static func percent(_ w: [String: Any]) -> Double? {
        for key in ["utilization", "used_percentage", "percent"] {
            if let n = w[key] as? NSNumber { return n.doubleValue }
        }
        return nil
    }

    /// Accepts {five_hour:{utilization,resets_at}, seven_day:{…}} and a {limits:[{type,percent,resets_at}]} variant.
    /// `now`: when it was read; `source`: how an app names where the numbers came from. In limits[], any kind naming
    /// "seven" or "week" is the week.
    static func fromAPI(_ data: Data, now: Date = Date(), source: String) -> Usage? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var u = Usage(fetchedAt: now, source: source)
        if let w = j["five_hour"] as? [String: Any] { u.fiveHour = percent(w); u.fiveHourResets = date(w["resets_at"]) }
        if let w = j["seven_day"] as? [String: Any] { u.weekly = percent(w); u.weeklyResets = date(w["resets_at"]) }
        if u.fiveHour == nil, u.weekly == nil, let limits = j["limits"] as? [[String: Any]] {
            for w in limits {
                let kind = ((w["type"] ?? w["name"] ?? w["window"]) as? String ?? "").lowercased()
                if kind.contains("five") || kind.contains("5h") || kind.contains("session") {
                    u.fiveHour = percent(w); u.fiveHourResets = date(w["resets_at"])
                } else if kind.contains("seven") || kind.contains("week") {
                    u.weekly = percent(w); u.weeklyResets = date(w["resets_at"])
                }
            }
        }
        guard u.fiveHour != nil || u.weekly != nil else { return nil }
        u.scoped = scoped(j)
        u.credits = Credits.parse(j).map { creditAmounts($0, j) }
        u.noFiveHour = noFiveHour(j)
        return u
    }

    /// Claude Code's own answer to a `get_usage` control request, read from its output (stream-json, one JSON object a line):
    /// the `control_response` for request `id`, its `response.response.rate_limits` the usage endpoint's own body (the same
    /// field names), so `fromAPI` reads it. Where it differs from the endpoint's body:
    /// - an idle five-hour window (no five-hour number, while `limits[]` lists a session limit: the plan has one) is 0%, with
    ///   no reset, not "no number"; a number is kept whether or not it has a reset, and an answer with no `limits[]` leaves
    ///   the five-hour limit without a number; a plan whose `limits[]` list no session limit has none (`noFiveHour`);
    /// - the model limits come from `model_scoped` ([{display_name, utilization, resets_at}]) when `limits` named none.
    /// nil: no such answer, an error answer, `rate_limits` null or empty of numbers. Never reads, logs or keeps a token.
    static func fromClaudeCode(_ output: Data, id: String, now: Date = Date(), source: String) -> Usage? {
        for raw in output.split(separator: 0x0A) {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any], o["type"] as? String == "control_response",
                  let r = o["response"] as? [String: Any], r["request_id"] as? String == id else { continue }
            guard r["subtype"] as? String == "success", let limits = (r["response"] as? [String: Any])?["rate_limits"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: limits), var u = fromAPI(data, now: now, source: source)
            else { return nil }
            // (the answer lists its limits and names no five-hour number: the window is idle. A real number is kept whatever
            // its reset; with no limits[] in the answer nothing says the window exists, so it stays without a number)
            if u.fiveHour == nil, !u.noFiveHour, !((limits["limits"] as? [Any]) ?? []).isEmpty { u.fiveHour = 0 }
            if u.scoped.isEmpty, let rows = limits["model_scoped"] as? [[String: Any]] {
                u.scoped = rows.compactMap { w in
                    guard let name = w["display_name"] as? String, !name.isEmpty else { return nil }
                    return ScopedLimit(name: name, percent: percent(w), resets: date(w["resets_at"]))
                }
            }
            return u
        }
        return nil
    }

    /// Claude Code answered the `get_usage` request for `id` successfully, with `rate_limits` null (or not there): what it says
    /// for a folder with no plan, and for one with no sign-in at all. Never for an error answer, no answer, or limits with no
    /// numbers in them.
    static func claudeCodeSaidNoLimits(_ output: Data, id: String) -> Bool {
        for raw in output.split(separator: 0x0A) {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any], o["type"] as? String == "control_response",
                  let r = o["response"] as? [String: Any], r["request_id"] as? String == id else { continue }
            guard r["subtype"] as? String == "success" else { return false }
            let body = r["response"] as? [String: Any]
            return body != nil && (body?["rate_limits"] == nil || body?["rate_limits"] is NSNull)
        }
        return false
    }

    /// What extra_usage adds where spend (read first, by the kit's Credits.parse) gave nothing:
    /// - on or off: extra_usage's is_enabled when spend is there without its own `enabled` boolean (an empty spend);
    /// - each amount on its own, the amount spent (used_credits) only where spend gave none and the cap (monthly_limit) the
    ///   same, numbers in units of 10^-decimal_places. That unit is a reading of the field's name only, not seen with
    ///   credits on (the probe of 2026-11-29 had them off), so they are taken only where decimal_places is a whole number
    ///   from 0 to 6, each amount a plain number of 0 or more, and extra_usage names a currency that agrees with spend's
    ///   (or spend named none): amounts in two currencies are never put side by side.
    static func creditAmounts(_ c: Credits, _ j: [String: Any]) -> Credits {
        guard let e = j["extra_usage"] as? [String: Any] else { return c }
        func flag(_ v: Any?) -> Bool? { (v as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil } }
        var out = c
        if let s = j["spend"] as? [String: Any], flag(s["enabled"]) == nil, let on = flag(e["is_enabled"]) { out.enabled = on }
        guard c.used == nil || c.cap == nil,
              let d = e["decimal_places"] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID(),
              d.doubleValue == d.doubleValue.rounded(), (0...6).contains(d.intValue),
              let code = (e["currency"] as? String)?.uppercased(), !code.isEmpty,
              c.currency.map({ $0.uppercased() == code }) ?? true else { return out }
        func amount(_ key: String) -> Double? {
            guard let n = e[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue >= 0
            else { return nil }
            return n.doubleValue / pow(10, Double(d.intValue))
        }
        if out.used == nil { out.used = amount("used_credits") }
        if out.cap == nil { out.cap = amount("monthly_limit") }
        if out.currency == nil, out.used != nil || out.cap != nil { out.currency = code }
        return out
    }

    /// The plan has no 5-hour limit at all (Ultra): no five_hour window and no "session" kind in limits[]. A plan
    /// that has one but no session open (Max) still lists the session limit, so it isn't taken for this.
    static func noFiveHour(_ j: [String: Any]) -> Bool {
        guard j["five_hour"] as? [String: Any] == nil, let limits = j["limits"] as? [[String: Any]], !limits.isEmpty
        else { return false }
        return !limits.contains { ($0["kind"] as? String) == "session" || ($0["group"] as? String) == "session" }
    }

    /// The model limits in limits[]: {kind: "weekly_scoped", percent, resets_at, scope: {model: {display_name}}}.
    static func scoped(_ j: [String: Any]) -> [ScopedLimit] {
        guard let limits = j["limits"] as? [[String: Any]] else { return [] }
        return limits.compactMap { w in
            guard (w["kind"] as? String) == "weekly_scoped",
                  let model = (w["scope"] as? [String: Any])?["model"] as? [String: Any],
                  let name = (model["display_name"] as? String) ?? (model["id"] as? String), !name.isEmpty
            else { return nil }
            return ScopedLimit(name: name, percent: percent(w), resets: date(w["resets_at"]))
        }
    }

    /// First e-mail address anywhere in the profile reply (it sits under account.email_address / email).
    static func email(_ data: Data) -> String? {
        func find(_ v: Any) -> String? {
            if let d = v as? [String: Any] {
                for (k, x) in d where k.lowercased().contains("email") { if let s = x as? String, s.contains("@") { return s } }
                for (_, x) in d { if let s = find(x) { return s } }
            } else if let a = v as? [Any] {
                for x in a { if let s = find(x) { return s } }
            }
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)).flatMap(find)
    }

    /// The account's id in the profile reply (account.uuid), or nil when it names none (or an empty one).
    static func accountID(_ data: Data) -> String? {
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let id = (reply?["account"] as? [String: Any])?["uuid"] as? String, !id.isEmpty else { return nil }
        return id
    }

    /// The account's organisation id in the profile reply (organization.uuid, what Claude Code writes into .claude.json as
    /// organizationUuid), or nil when it names none (or an empty one).
    static func organizationID(_ data: Data) -> String? {
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let id = (reply?["organization"] as? [String: Any])?["uuid"] as? String, !id.isEmpty else { return nil }
        return id
    }
}
