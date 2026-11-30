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

    /// The amounts from extra_usage when spend gave none (spend's money fields, read by the kit's Credits.parse, come first):
    /// used_credits and monthly_limit, numbers in units of 10^-decimal_places. That unit is a reading of the field's name
    /// only, not seen with credits on (the probe of 2026-11-29 had them off), so the amounts are taken only where
    /// decimal_places is given, a whole number from 0 to 6, and each amount is a plain number of 0 or more.
    static func creditAmounts(_ c: Credits, _ j: [String: Any]) -> Credits {
        guard c.used == nil, c.cap == nil, let e = j["extra_usage"] as? [String: Any],
              let d = e["decimal_places"] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID(),
              d.doubleValue == d.doubleValue.rounded(), (0...6).contains(d.intValue) else { return c }
        func amount(_ key: String) -> Double? {
            guard let n = e[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue >= 0
            else { return nil }
            return n.doubleValue / pow(10, Double(d.intValue))
        }
        var out = c
        out.used = amount("used_credits"); out.cap = amount("monthly_limit")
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
