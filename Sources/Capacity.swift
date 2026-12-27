// Capacity: the numbers behind "Capacity across accounts" (docs/design/capacity-widget-sketch.html), as a pure model. No view,
// no file read, no global state: values in, values out, the time and the calendar passed in. (CapacityInputs.swift gathers the
// values from the Mac; CapacityPace.swift, CapacityTimeline.swift and CapacityMoney.swift hold the other halves.)
//
// The unit: a percentage of the compared plan's week (Ultra by default, CapacityPrefs.compared). An account's week counts by
// the size of its plan: size = its weekly multiple / the compared plan's weekly multiple (Ultra 10×, Max 5×, Pro 1× of
// Pro's week), so a full Max account is 50% of an Ultra week, and an account with 8% of its own week left adds 8% × size.
// (The weekly multiple is not the number in the usage tier's name: see `weeklyMultiple(tierNumber:)`.)
//
// Accounts, not profiles: several profiles can sit on one account (a shared seat: SharedReads.key, the account id with its
// organisation), and an account counts once, by its newest reading. A personal plan and a team seat on one address are two
// accounts. Anything the model can't know is left out of the totals with a reason (`Exclusion`), never guessed.
//
// Foundation and ProfileCore only. Nothing here reads or keeps an address or a token.

import Foundation
import ProfileCore

enum Capacity {
    /// The person's choices (CapacityOptions.swift): the plan whose full week is 100%, where the card stands, when the menu bar item shows.
    typealias ComparedPlan = CapacityComparedPlan
    typealias Placement = CapacityPlacement
    typealias MenuBarItem = CapacityMenuBarItem

    /// "Ultra = 100% · Max = 50% · Pro = 10%": what each plan's full week is worth, against the compared plan.
    static func planSizesLine(compared: ComparedPlan) -> String {
        func percent(_ p: ComparedPlan) -> String { "\(Int((p.weeklyMultiple / compared.weeklyMultiple * 100).rounded()))%" }
        return "Ultra = \(percent(.ultra)) · Max = \(percent(.max)) · Pro = \(percent(.pro))"
    }

    /// A reading older than this is marked stale (the numbers still count).
    static let staleAfter: TimeInterval = 30 * 60
    /// An account that used less than this much of its week (in percent of its own week) is "full": nothing used this week.
    /// (Not AtLimit's "full", the other end.)
    static let fullBelow = 0.5

    // MARK: the plan: size, team seat, billing

    /// What Claude Code recorded about an account's plan (oauthAccount): its name, kind, usage tiers and billing.
    struct PlanFacts: Equatable, Sendable {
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
                      startedAt: r.subscriptionCreatedAt.flatMap { Capacity.parseDate($0) })
            if self == PlanFacts() { return nil }
        }

        private var type: String { clean(organizationType)?.lowercased() ?? "" }

        /// Paid by an organisation, so no renewal of its own: any organisation type that isn't personal (a team or an
        /// enterprise one: the same rule as Accounts' "Personal").
        var isTeam: Bool { type.contains("team") || type.contains("enterprise") }

        /// The record still shows a paid plan: a usage tier (the seat's or the organisation's) ends in `_<n>x`, even one whose
        /// `<n>` we can't size ("size unknown" is not "no plan"), or the plan is Pro, or the organisation's type is a paid
        /// one (Max, Pro, team, enterprise). A free-type record, or one with a name only, shows none.
        var isShown: Bool {
            [clean(userTier), clean(organizationTier)].contains { $0.flatMap { Capacity.tierNumber($0.lowercased()) } != nil }
                || weeklyMultiple != nil || ["max", "pro", "team", "enterprise"].contains { type.contains($0) }
        }

        /// The tier that sizes it: the seat's own when it has one, else the organisation's.
        var tier: String? { clean(userTier) ?? clean(organizationTier) }

        /// The weekly multiple of Pro's week (Ultra 10, Max 5, Pro 1), or nil when it isn't known, never guessed. The seat's
        /// own tier, when it has one, decides alone: its `_<n>x` through the mapping, and nothing else (it never falls through
        /// to the organisation's tier, which may be another plan's: a seat tier "default_raven" under an organisation's
        /// `_20x` is not known). With no own tier the organisation's decides the same way (a tier with no `_<n>x`, such as
        /// "default_raven", says nothing; a number we don't know is not known). Last, a Pro plan (by its name or its
        /// organisation type) is 1; anything else is not known.
        var weeklyMultiple: Double? {
            if let t = clean(userTier) ?? clean(organizationTier), let n = Capacity.tierNumber(t.lowercased()) {
                return Capacity.weeklyMultiple(tierNumber: n)
            }
            return clean(name)?.lowercased() == "pro" || type == "claude_pro" ? 1 : nil
        }

        private func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return t
        }
    }

    /// The `<n>` of a tier's last `_<n>x` ("default_claude_max_20x" is 20), or nil. This is the tier's NAME, not a size: Claude
    /// Code's record still calls Ultra `default_claude_max_20x`, the name it had as "Max 20x".
    static func tierNumber(_ tier: String) -> Int? {
        guard let last = tier.split(separator: "_").last, last.hasSuffix("x"), let n = Int(last.dropLast()), n > 0, n <= 1000 else { return nil }
        return n
    }

    /// What a tier's number means in weekly usage, as a multiple of Pro's week (claude.com/pricing and support.claude.com
    /// "What is the Ultra plan" / "What is the Max plan", read 2026-12-11): "The Max 20x plan is now called the Ultra plan" and
    /// gives 10× Pro's usage every week (so `_20x` is 10, not 20); Max gives 5× (`_5x`). Those pages cover the personal Max and
    /// Ultra plans only: a team seat's `_5x` is taken as 5× Pro by assumption. Any other number is not known: nil, never guessed.
    static func weeklyMultiple(tierNumber n: Int) -> Double? {
        switch n {
        case 20: return 10
        case 5: return 5
        default: return nil
        }
    }

    /// A date as the record writes it (ISO 8601, with or without fractions of a second), or a day alone, which is that day in
    /// `calendar` (the user's own by default: midnight of the day where they are, not in UTC).
    static func parseDate(_ s: String, calendar: Calendar = .current) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        for f in [isoFractions, isoPlain] { if let d = f.date(from: t) { return d } }
        let parts = t.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
           let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) {
            // (a day that isn't one, such as the 45th, isn't rolled into the next month)
            guard let date = calendar.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
            let back = calendar.dateComponents([.year, .month, .day], from: date)
            return back.year == y && back.month == m && back.day == d ? date : nil
        }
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
        /// The profile is enabled. A disabled one is in no total, pace, timeline or spend (`model`); Settings ▸ Billing still lists
        /// what is recorded of its account, and counts it in the month's total there (CapacityBilling).
        var enabled = true

        init(id: String, name: String, seat: Seat?, plan: PlanFacts? = nil, status: StatusRecord? = nil, history: [LimitSnapshot] = [], enabled: Bool = true) {
            self.id = id; self.name = name; self.seat = seat; self.plan = plan; self.status = status; self.history = history; self.enabled = enabled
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
        /// A cancelled plan whose end (typed, or estimated from when it was cancelled) has passed: out of the totals from that
        /// moment, whatever the record still shows. (`Payment.Kind.ended` says, besides, that the record no longer shows
        /// the plan: the label.)
        case endPassed(Date)
        /// The person switched "capacity" off for this account in Settings ▸ Billing. It wins over every reason that might pass
        /// (size not known, no reading, another account's numbers), since it was chosen; not over the two facts that hold whatever
        /// is chosen: no account to key it by, and a plan that has ended (Billing shows no switch for either).
        case byYou

        var words: String {
            switch self {
            case .byYou: return "Not counted: capacity switched off in Billing"
            case .noAccount: return "No account known for this profile"
            case .unknownSize: return "Plan size not known (no usage tier in Claude Code's record)"
            case .otherAccountsNumbers: return "Its numbers were read for another account"
            case .noReading: return "No weekly reading yet"
            case .endPassed(let d): return "Ended " + d.formatted(date: .abbreviated, time: .omitted)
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
        /// Their names, in the same order (the first is `label`).
        var profileNames: [String] = []
        var plan: PlanFacts?
        var weeklyMultiple: Double?
        /// weeklyMultiple / the compared plan's weekly multiple; nil: not known.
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
        /// Why there is no reading, where the records say: the account's sign-in is expired or none (its numbers are dropped), or
        /// the reader found no Claude plan on it. Only without a reading; the screens say it plainly, never as a wrong number.
        /// (Both only when every profile on the account says so: one that is signed out beside one that isn't says neither.)
        var signedOut = false
        var noPlan = false
        /// Its week has reset since the last reading, and the next read hasn't come: the numbers were dropped, and it is not that
        /// nothing was used. Only without a reading.
        var weekReset = false
        /// Extra credits spent this month (the reader's `credits.used`), in the credits' currency; only from a reading made
        /// this calendar month. nil with `creditsUnknown`: the last reading with credits is older.
        var creditsSpent: Double?
        var creditsUnknown = false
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
        // a seat that records no organisation joins the account that has the same id with one, when there is just one
        var withOrg: [String: Set<String>] = [:]
        for i in inputs {
            if let s = i.seat, !s.account.isEmpty, !(s.organization ?? "").isEmpty { withOrg[AccountID.normal(s.account), default: []].insert(key(s, profile: i.id)) }
        }
        for i in inputs {
            var k = key(i.seat, profile: i.id)
            if let s = i.seat, !s.account.isEmpty, (s.organization ?? "").isEmpty, let only = withOrg[AccountID.normal(s.account)], only.count == 1 { k = only.first! }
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
        let seat = group.first(where: { !($0.seat?.organization ?? "").isEmpty })?.seat ?? group.first?.seat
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
        let weeklyMultiple = plan?.weeklyMultiple
        let compared = prefs.compared
        let size = weeklyMultiple.map { $0 / compared.weeklyMultiple }
        let accountPrefs = prefs.account(key)
        // why there is no reading, where the records say (and only when every profile on the account says it)
        let rawStatuses = group.compactMap(\.status)
        let allNoPlan = primary == nil && rawStatuses.count == group.count && rawStatuses.allSatisfy(\.noPlan)
        var payment = Capacity.payment(plan, prefs: accountPrefs, now: now, calendar: calendar)
        if allNoPlan, plan?.isShown == true {
            // the reader found no plan on the account, though the record still shows the old one: it has ended, so it renews nothing and
            // shows no date (an account that never had a plan is none of this: no plan shown, nothing to end). A cancelled plan whose end
            // already passed keeps that end (`.endPassed` says "Ended 2 Dec"). A payment is made only on a day before the plan was lost
            // (`noPlanSince`, the first day the reader saw none; else now): the days after it never come back, not this month's nor later ones.
            let keepsEnd = [.ends, .ended, .notBilled].contains(payment.kind) && (payment.date.map { $0 <= now } ?? false)
            if !keepsEnd {
                let since = rawStatuses.compactMap(\.noPlanSince).min() ?? now
                payment.kind = .ended; payment.date = nil; payment.estimated = false
                if let t = payment.thisMonth, t > since { payment.thisMonth = nil }
            }
        }

        var line = Line(key: key, label: group.first?.name ?? "", profiles: group.map(\.id), plan: plan, weeklyMultiple: weeklyMultiple, size: size,
                        payment: payment)
        line.profileNames = group.map(\.name)
        if let p = primary, let s = p.status, let w = s.weekly {
            line.weekUsed = min(max(w, 0), 100)
            line.weekResets = s.weeklyResets
            line.isFull = line.weekUsed.map { $0 < fullBelow } ?? false
            line.readAt = s.updatedAt
            line.stale = s.updatedAt.map { now.timeIntervalSince($0) > staleAfter } ?? true
            line.unconfirmed = s.ownerUnconfirmed == true
        }
        if primary == nil {
            line.signedOut = rawStatuses.count == group.count && rawStatuses.allSatisfy { !$0.signedIn }
            line.noPlan = allNoPlan
        }
        // credits: the newest reading made this month that carries them; ones from an earlier month are not this month's
        let month = calendar.dateInterval(of: .month, for: now)
        for r in byRead {
            guard let s = r.status, let used = s.credits?.used, used.isFinite, used >= 0 else { continue }
            if let at = s.creditsAt ?? s.updatedAt, month?.contains(at) ?? false { line.creditsSpent = used; line.creditsUnknown = false; break }
            line.creditsUnknown = true
        }
        line.history = accountHistory(group.map(\.history), account: seat?.account)
        // The week has reset and the next read isn't in. The record the app hands over (Store.status: `current()`) has already dropped a
        // week whose reset passed, so the record can't say it: the newest weekly reading in the history does, by a reset that has passed.
        if primary == nil, !line.signedOut, !line.noPlan, let last = line.history.last(where: { $0.week != nil }), Freshness.passed(last.weekResets, now: now) {
            line.weekReset = true
        }

        if key.hasPrefix("profile/") { line.excluded = .noAccount }
        else if [.ends, .ended, .notBilled].contains(payment.kind), let end = payment.date, end <= now { line.excluded = .endPassed(end) }
        else if accountPrefs.excluded { line.excluded = .byYou }
        else if size == nil { line.excluded = .unknownSize }
        else if primary == nil { line.excluded = readings.contains { $0.otherAccount } ? .otherAccountsNumbers : .noReading }
        return line
    }

    /// The account's weekly readings out of its profiles' histories: the list whose newest reading is newest, and of that
    /// list only the readings of the account it ended on (`who`: another account's readings, after a switch, are not this
    /// one's). With `account` (its id), a list whose newest reading names that account (`who` is `Account.sha8` of its id, in
    /// either case) is preferred to any other. Oldest first.
    static func accountHistory(_ lists: [[LimitSnapshot]], account: String? = nil) -> [LimitSnapshot] {
        var kept = lists.filter { !$0.isEmpty }
        if let account, !account.isEmpty {
            let mine: Set<String> = [Account.sha8(account), Account.sha8(account.lowercased())]
            let named = kept.filter { $0.last?.who.map(mine.contains) ?? false }
            if !named.isEmpty { kept = named }
        }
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
