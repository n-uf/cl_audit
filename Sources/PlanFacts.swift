// PlanFacts: what Anthropic's profile reply says about the account's plan (the same reply the reader already asks for the
// account's address, id and organisation), and what that means: a plan, no plan, or not clear. The rules are the agent-usage
// library's (Sources/UsageReplies.swift: `parse`, `verdict`); this file keeps the facts as data and their words for the log.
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

struct PlanFacts: Equatable, Sendable {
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

    // (the verdict and the reading of a profile reply are the library's: Sources/UsageReplies.swift)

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
