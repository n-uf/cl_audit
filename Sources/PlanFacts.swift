// PlanFacts: what Anthropic's profile reply says about the account's plan (the same reply the reader already asks for the
// account's address, id and organisation), and what that means: a plan, no plan, or not clear.
//
// A fixed-term plan that ended leaves the account signed in with no plan: Claude Code's own record can still say "Max" for a
// day (it refreshes it only when it runs), and the usage endpoint says "busy" or nothing, so the reader asks the profile
// reply. The fields are read defensively (a field may be missing, of another type, or new): a missing field is "not known",
// never "no plan" by itself.
//
// "No plan" is a profile reply that was read (200) whose account has neither Max nor Pro and whose organisation's type isn't
// a paid one. Never from a busy answer alone, never from Claude Code's record alone. Never reads, keeps or logs an id, an
// address, a name or a token: the log line has only the plan words and the key names.

import Foundation

struct PlanFacts: Equatable {
    /// organization.organization_type ("claude_max", "claude_pro", "claude_team", "claude_enterprise", …).
    var orgType: String?
    /// organization.rate_limit_tier ("default_claude_max_20x", …).
    var tier: String?
    /// organization.billing_type ("stripe_subscription", "none", …).
    var billing: String?
    /// organization.subscription_status ("active", …), when the reply has one.
    var status: String?
    /// organization.subscription_created_at, when the reply has one and it reads as a date.
    var subscriptionCreatedAt: Date?
    /// account.has_claude_max / account.has_claude_pro; nil: the reply doesn't say.
    var hasMax: Bool?
    var hasPro: Bool?
    /// The key names the reply has under `account` and under `organization` (names only, never values), sorted.
    var accountKeys: [String] = []
    var organizationKeys: [String] = []

    enum Verdict: Equatable {
        /// A plan: Max or Pro on the account, or a paid organisation type.
        case paid
        /// Neither Max nor Pro on the account, and the organisation's type is said to be a free one.
        case none
        /// The reply doesn't settle it (no organisation type, no flag that is true).
        case unclear
    }

    /// Organisation types that are no plan: empty, "free…", "none". Every other type is a paid one (claude_max, claude_pro,
    /// claude_team, claude_enterprise and any a later Claude adds). The one place the rule is tuned.
    static func isFreeType(_ type: String?) -> Bool {
        let t = (type ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return t.isEmpty || t.contains("free") || t == "none"
    }

    /// The organisation's type is a paid plan's.
    var paidType: Bool { !Self.isFreeType(orgType) }

    var verdict: Verdict {
        if hasMax == true || hasPro == true || paidType { return .paid }
        // neither flag is true and the type isn't a paid one. "No plan" needs the reply to SAY the organisation is a free one
        // ("claude_free", "none"): a missing type is never free (a Team seat has false flags and a paid type; a reply that
        // lost its type must not read as no plan), and at least one flag to say false (a reply with no flags settles nothing)
        let flagsSayNo = hasMax == false || hasPro == false
        return flagsSayNo && orgType != nil && Self.isFreeType(orgType) ? .none : .unclear
    }

    /// The facts out of a profile reply's bytes; nil when it isn't a JSON object.
    static func parse(_ data: Data) -> PlanFacts? {
        guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let account = reply["account"] as? [String: Any] ?? [:]
        let org = reply["organization"] as? [String: Any] ?? [:]
        func flag(_ v: Any?) -> Bool? {
            guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            return n.boolValue
        }
        func word(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }
        var f = PlanFacts()
        f.orgType = word(org["organization_type"]); f.tier = word(org["rate_limit_tier"]); f.billing = word(org["billing_type"])
        f.status = word(org["subscription_status"]); f.subscriptionCreatedAt = UsageParser.date(org["subscription_created_at"])
        f.hasMax = flag(account["has_claude_max"]); f.hasPro = flag(account["has_claude_pro"])
        f.accountKeys = account.keys.sorted(); f.organizationKeys = org.keys.sorted()
        return f
    }

    // MARK: the log line

    /// A word as the log carries it: lower-case letters, digits and `_` only, with at least one letter, 40 characters at
    /// most, and no run of 8 or more hex digits (an id, a hash, a token's start); anything else is "?". ("-": not in the
    /// reply.)
    static func logWord(_ s: String?) -> String {
        guard let s else { return "-" }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_")
        guard !s.isEmpty, s.count <= 40, s.allSatisfy({ allowed.contains($0) }), s.contains(where: { $0.isLetter }) else { return "?" }
        var run = 0
        for c in s {
            run = c.isHexDigit ? run + 1 : 0
            if run >= 8 { return "?" }
        }
        return s
    }

    /// `org_type=… tier=… billing=… max=… pro=…` and the rest of the plan fields, then the key names the reply has: what the
    /// agent logs once per lookup and profile (after "reader <id>: plan from profile: "). Nothing else of the reply.
    var logFields: String {
        func b(_ v: Bool?) -> String { v.map { $0 ? "true" : "false" } ?? "-" }
        let day: String = subscriptionCreatedAt.map {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"; return f.string(from: $0)
        } ?? "-"
        func names(_ k: [String]) -> String { k.isEmpty ? "-" : k.prefix(40).map { Self.logWord($0) }.joined(separator: ",") }
        return "org_type=\(Self.logWord(orgType)) tier=\(Self.logWord(tier)) billing=\(Self.logWord(billing)) max=\(b(hasMax)) pro=\(b(hasPro))"
            + " status=\(Self.logWord(status)) created=\(day) account_keys=\(names(accountKeys)) organization_keys=\(names(organizationKeys))"
    }
}
