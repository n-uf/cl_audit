// Capacity: the numbers behind "Capacity across accounts" (docs/design/capacity-widget-sketch.html), as a pure model. No view,
// no file read, no global state: values in, values out, the time and the calendar passed in. (CapacityInputs.swift gathers the
// values from the Mac; CapacityPace.swift, CapacityTimeline.swift and CapacityMoney.swift hold the other halves.)
//
// The unit: a percentage of the compared plan's week (Ultra by default, CapacityPrefs.compared). An account's week counts by
// the size of its plan: size = its usage multiple / the compared plan's multiple (Ultra 20×, Max 5×, Pro 1×), so a full 5×
// account is 25% of an Ultra week, and an account with 8% of its own week left adds 8% × size.
//
// Accounts, not profiles: several profiles can sit on one account (a shared seat: SharedReads.key, the account id with its
// organisation), and an account counts once, by its newest reading. A personal plan and a team seat on one address are two
// accounts. Anything the model can't know is left out of the totals with a reason (`Exclusion`), never guessed.
//
// Foundation and ProfileCore only. Nothing here reads or keeps an address or a token.

import Foundation
import ProfileCore

enum Capacity {
    /// A reading older than this is marked stale (the numbers still count).
    static let staleAfter: TimeInterval = 30 * 60
    /// An account that used less than this much of its week (in percent of its own week) is "full": nothing used this week.
    /// (Not AtLimit's "full", the other end.)
    static let fullBelow = 0.5

    // MARK: the plan: size, team seat, billing

    /// What Claude Code recorded about an account's plan (oauthAccount): its name, kind, usage tiers and billing.
    struct PlanFacts: Equatable {
        var name: String?                   // "Ultra"
        var organizationType: String?       // "claude_max", "claude_team"
        var organizationTier: String?       // "default_claude_max_20x"
        var userTier: String?               // a team seat's own tier ("default_claude_max_5x"): wins over the organisation's
        var seatTier: String?
        var billingType: String?            // "stripe_subscription", "none"
        var startedAt: Date?                // subscriptionCreatedAt

        init(name: String? = nil, organizationType: String? = nil, organizationTier: String? = nil, userTier: String? = nil,
             seatTier: String? = nil, billingType: String? = nil, startedAt: Date? = nil) {
            self.name = name; self.organizationType = organizationType; self.organizationTier = organizationTier
            self.userTier = userTier; self.seatTier = seatTier; self.billingType = billingType; self.startedAt = startedAt
        }

        /// The facts of a folder's record; nil when it holds none of them.
        init?(_ r: ClaudeFiles.Record) {
            self.init(name: r.plan, organizationType: r.organizationType, organizationTier: r.organizationRateLimitTier,
                      userTier: r.userRateLimitTier, seatTier: r.seatTier, billingType: r.billingType,
                      startedAt: r.subscriptionCreatedAt.flatMap(Capacity.parseDate))
            if self == PlanFacts() { return nil }
        }

        /// A team seat: its organisation pays, so it has no renewal of its own.
        var isTeam: Bool { clean(organizationType)?.lowercased() == "claude_team" }

        /// The record still shows a plan: it names one, or carries a usage tier.
        var isShown: Bool { clean(name) != nil || tier != nil }

        /// The tier that sizes it: the seat's own when it has one, else the organisation's.
        var tier: String? { clean(userTier) ?? clean(organizationTier) }

        /// The usage multiple (20, 5, 1), or nil when it isn't known: a tier that ends in `_<n>x` says n; a tier with no
        /// multiple and a Pro plan are 1; no tier (and not Pro), or a tier with no multiple under a plan whose own name
        /// says Max or Ultra, is not known, never guessed.
        var multiple: Double? {
            let named = clean(name)?.lowercased() ?? ""
            if let t = tier?.lowercased() {
                if let n = Capacity.trailingMultiple(t) { return n }
                return named.contains("max") || named.contains("ultra") ? nil : 1
            }
            return named == "pro" ? 1 : nil
        }

        private func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return t
        }
    }

    /// The `<n>` of a tier's last `_<n>x` ("default_claude_max_20x" is 20), or nil.
    static func trailingMultiple(_ tier: String) -> Double? {
        guard let last = tier.split(separator: "_").last, last.hasSuffix("x"), let n = Int(last.dropLast()), n > 0, n <= 1000 else { return nil }
        return Double(n)
    }

    /// A date as the record writes it (ISO 8601, with or without fractions of a second, or a day alone).
    static func parseDate(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        for f in [isoFractions, isoPlain, isoDay] { if let d = f.date(from: t) { return d } }
        // more fractional digits than the formatter takes (".123456Z"): the fraction is dropped
        if let dot = t.firstIndex(of: "."), let end = t[dot...].firstIndex(where: { !$0.isNumber && $0 != "." }) {
            return isoPlain.date(from: String(t[..<dot]) + String(t[end...]))
        }
        return nil
    }
    private static let isoFractions: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    private static let isoDay: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]; return f
    }()

    // MARK: what goes in

    /// One profile as the model takes it: whose account it is, its folder's plan facts, its saved record and its limit history.
    struct ProfileInput {
        var id: String
        /// The profile's name (the account's label is the first one's).
        var name: String
        /// The account the folder is signed in to (Account.signedInSeat), else the one the profile is linked to; nil: none.
        var seat: Seat?
        var plan: PlanFacts?
        /// status/<id>.json as saved (the model applies `current(now:)` itself).
        var status: StatusRecord?
        /// LimitHistory.load(id): the profile's weekly percent readings, oldest first.
        var history: [LimitSnapshot] = []

        init(id: String, name: String, seat: Seat?, plan: PlanFacts? = nil, status: StatusRecord? = nil, history: [LimitSnapshot] = []) {
            self.id = id; self.name = name; self.seat = seat; self.plan = plan; self.status = status; self.history = history
        }
    }

    /// An account as a key: its id and organisation in their normal form (SharedReads.key). A profile with no account is
    /// its own, "profile/<id>". This is the key the prefs use.
    static func key(_ seat: Seat?, profile: String) -> String {
        guard let seat, !seat.account.isEmpty else { return "profile/" + profile }
        return SharedReads.key(seat.account, seat.organization)
    }

    // MARK: what comes out: one line per account

    /// Why an account is left out of the totals.
    enum Exclusion: Equatable {
        /// The profile names no account (not signed in, none linked): it can't be told from another.
        case noAccount
        /// No usage tier (and not a Pro plan) in the record: the plan's size isn't known.
        case unknownSize
        /// Its last numbers were read for another account (a switch before the next read).
        case otherAccountsNumbers
        /// No weekly reading now (none yet, signed out, or the week's reset has passed since the last one).
        case noReading
        /// A cancelled plan whose end has passed and that the record no longer shows (derived, never stored).
        case ended

        var words: String {
            switch self {
            case .noAccount: return "No account known for this profile"
            case .unknownSize: return "Plan size not known (no usage tier in Claude Code's record)"
            case .otherAccountsNumbers: return "Its numbers were read for another account"
            case .noReading: return "No weekly reading yet"
            case .ended: return "Plan ended"
            }
        }
    }

    /// One account: its plan and size, its week now, its payment. Units are percent of the compared plan's week.
    struct Line: Equatable {
        var key: String
        /// The first profile's name (profile order), so it doesn't change with which profile read last.
        var label: String
        /// Every profile on this account.
        var profiles: [String]
        var plan: PlanFacts?
        var multiple: Double?
        /// multiple / the compared plan's multiple; nil: not known.
        var size: Double?
        var excluded: Exclusion?
        /// The newest reading's time, and whether it is older than `Capacity.staleAfter`.
        var readAt: Date?
        var stale = false
        /// Percent of the account's own week used (0…100); nil: no reading.
        var weekUsed: Double?
        var weekResets: Date?
        /// Nothing used this week.
        var isFull = false
        /// The numbers' account couldn't be confirmed (shown as read).
        var unconfirmed = false
        /// Extra credits spent (the reader's `credits.used`), in the credits' currency.
        var creditsSpent: Double?
        var payment: Payment
        /// The account's weekly readings: the profile that read last, its newest account's readings only.
        var history: [LimitSnapshot] = []

        var counted: Bool { excluded == nil }
        /// What a full week of this account is worth, in the unit.
        var capacity: Double? { size.map { $0 * 100 } }
        /// What is left of its week now, in the unit.
        var left: Double? { weekUsed.flatMap { u in size.map { (100 - u) * $0 } } }
    }

    /// Totals over the counted accounts.
    struct Totals: Equatable {
        /// Left now.
        var left: Double
        /// What there'd be when every counted account is full.
        var ceiling: Double
        /// How many counted accounts are full, of how many counted; and how many accounts there are in all.
        var full: Int
        var counted: Int
        var accounts: Int
        var excluded: [Excluded]
        var oldestRead: Date?
        var newestRead: Date?
        var anyStale: Bool
    }

    struct Excluded: Equatable {
        var key: String
        var label: String
        var reason: Exclusion
    }

    // MARK: building the lines

    /// One line per account, in the order its first profile comes. `compared`: the plan that is 100%.
    static func lines(_ inputs: [ProfileInput], prefs: CapacityPrefs = CapacityPrefs(), now: Date = Date(),
                      calendar: Calendar = .current) -> [Line] {
        var order: [String] = []
        var groups: [String: [ProfileInput]] = [:]
        for i in inputs {
            let k = key(i.seat, profile: i.id)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(i)
        }
        return order.map { k in line(k, groups[k] ?? [], prefs: prefs, now: now, calendar: calendar) }
    }

    private struct Reading {
        var input: ProfileInput
        var order: Int
        var status: StatusRecord?        // as it is now
        var valid: Bool                  // it has a weekly number for this account
        var otherAccount: Bool
        var at: Date { status?.updatedAt ?? .distantPast }
    }

    private static func line(_ key: String, _ group: [ProfileInput], prefs: CapacityPrefs, now: Date, calendar: Calendar) -> Line {
        let seat = group.first?.seat
        // each profile's numbers, as they are now; numbers read for another account than the profile's don't count
        var readings: [Reading] = []
        for (n, i) in group.enumerated() {
            let s = i.status?.current(now: now)
            let other = seat.map { st in s?.numbersAccount.map { !AccountID.same($0, st.account) } ?? false } ?? false
            readings.append(Reading(input: i, order: n, status: s, valid: s?.weekly != nil && !other, otherAccount: other && s?.weekly != nil))
        }
        // newest first (ties keep the profile order)
        let byRead = readings.sorted { $0.at != $1.at ? $0.at > $1.at : $0.order < $1.order }
        let primary = byRead.first { $0.valid }

        let plan = primary?.input.plan ?? byRead.compactMap { $0.input.plan }.first
        let multiple = plan?.multiple
        let compared = prefs.compared
        let size = multiple.map { $0 / compared.multiple }
        let accountPrefs = prefs.account(key)
        let payment = Capacity.payment(plan, prefs: accountPrefs, now: now, calendar: calendar)

        var line = Line(key: key, label: group.first?.name ?? "", profiles: group.map(\.id), plan: plan, multiple: multiple, size: size,
                        payment: payment)
        if let p = primary, let s = p.status, let w = s.weekly {
            line.weekUsed = min(max(w, 0), 100)
            line.weekResets = s.weeklyResets
            line.isFull = line.weekUsed.map { $0 < fullBelow } ?? false
            line.readAt = s.updatedAt
            line.stale = s.updatedAt.map { now.timeIntervalSince($0) > staleAfter } ?? true
            line.unconfirmed = s.ownerUnconfirmed == true
        }
        // credits: the newest reading that carries them
        line.creditsSpent = byRead.compactMap { $0.status?.credits?.used }.first(where: { $0.isFinite && $0 >= 0 })
        line.history = accountHistory(group.map(\.history))

        if key.hasPrefix("profile/") { line.excluded = .noAccount }
        else if payment.kind == .ended { line.excluded = .ended }
        else if size == nil { line.excluded = .unknownSize }
        else if primary == nil { line.excluded = readings.contains { $0.otherAccount } ? .otherAccountsNumbers : .noReading }
        return line
    }

    /// The account's weekly readings out of its profiles' histories: the list whose newest reading is newest, and of that
    /// list only the readings of the account it ended on (`who`: another account's readings, after a switch, are not this
    /// one's). Oldest first.
    static func accountHistory(_ lists: [[LimitSnapshot]]) -> [LimitSnapshot] {
        let kept = lists.filter { !$0.isEmpty }
        guard let best = kept.max(by: { ($0.last?.at ?? .distantPast) < ($1.last?.at ?? .distantPast) }) else { return [] }
        let who = best.last?.who
        return best.filter { $0.who == who }.sorted { $0.at < $1.at }
    }

    // MARK: the totals

    static func totals(_ lines: [Line]) -> Totals {
        let counted = lines.filter(\.counted)
        let reads = counted.compactMap(\.readAt)
        return Totals(left: counted.reduce(0) { $0 + ($1.left ?? 0) },
                      ceiling: counted.reduce(0) { $0 + ($1.capacity ?? 0) },
                      full: counted.filter(\.isFull).count, counted: counted.count, accounts: lines.count,
                      excluded: lines.compactMap { l in l.excluded.map { Excluded(key: l.key, label: l.label, reason: $0) } },
                      oldestRead: reads.min(), newestRead: reads.max(), anyStale: counted.contains { $0.stale })
    }
}
