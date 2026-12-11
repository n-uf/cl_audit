// Capacity, the money: when each account's plan renews (or ends) and what this month costs.
//
// What the Mac knows: the day the subscription started (subscriptionCreatedAt) and whether it is billed at all (billingType
// "none": no payment) or by an organisation (a team seat). What it doesn't know: the price, that a plan was cancelled, and
// the renewal date itself. So:
// - the renewal is estimated: the same day of the month as the start, at the start's time, the next one after now; a month
//   without that day takes its last day (the 31st renews on the 30th, on the 28th in February), and the next month goes back
//   to the 31st (each month is worked out from the start's day, never from the month before);
// - a date the person typed (CapacityPrefs) wins: it is the next renewal, and later months follow its day; for a cancelled
//   plan it is the day the plan ends;
// - "cancelled" comes from the prefs only (Active is the default; Cancelled makes the date the end date). "Ended" is derived,
//   never stored: a cancelled plan whose end has passed and that the record no longer shows;
// - the price is what the person typed; until then it is filled in from the plan where the plan has one list price (Pro 1x:
//   20, Max 5x: 100; Ultra 20x has none: it stays empty until typed). A team seat and an account billed "none" have none.
// The day and the time are read in `calendar` (the user's own by default; the checks pass a fixed one).

import Foundation

extension Capacity {
    /// How an account pays.
    struct Payment: Equatable {
        enum Kind: Equatable {
            /// A subscription that renews on `date`.
            case renews
            /// Cancelled: the plan ends on `date` and the account leaves the totals then.
            case ends
            /// Cancelled, its end has passed and the record no longer shows the plan: over. Left out of billing and spend.
            case ended
            /// Billing type "none": nothing is paid.
            case noBilling
            /// A team seat: its organisation pays; no renewal of its own.
            case organisation
            /// Nothing to go by: no start date, no typed date.
            case unknown
        }
        var kind: Kind
        /// The next renewal, or the end.
        var date: Date?
        /// The date comes from the subscription's start, not from the person.
        var estimated = false
        /// What it costs a month: the typed price, else the plan's own (`priceIsDefault`), else nil (not told).
        var price: Double?
        var priceIsDefault = false
        /// This month's payment day (paid already, or due), when the plan pays this month: it is what `spend` adds up.
        var thisMonth: Date?
        /// The day the payments fall on, for the months after (what `date` and `thisMonth` are worked out from).
        var anchor: Date?
        var pays: Bool { thisMonth != nil }
    }

    /// One account's payment.
    static func payment(_ plan: PlanFacts?, prefs p: CapacityPrefs.AccountPrefs, now: Date, calendar: Calendar) -> Payment {
        func make(_ kind: Payment.Kind, _ date: Date? = nil, estimated: Bool = false, anchor: Date? = nil, requireAfterAnchor: Bool = false) -> Payment {
            var pay = Payment(kind: kind, date: date, estimated: estimated, price: p.price, anchor: anchor)
            if p.price == nil, kind == .renews || kind == .ends || kind == .unknown, let d = defaultPrice(plan) { pay.price = d; pay.priceIsDefault = true }
            if kind == .renews || kind == .ends, let anchor, let occ = occurrence(of: anchor, inMonthOf: now, calendar: calendar),
               !requireAfterAnchor || occ >= anchor {
                // a plan that ends pays this month only for a day before its end (the end day itself is no payment)
                if kind == .renews || date.map({ occ < $0 }) == true { pay.thisMonth = occ }
            }
            return pay
        }
        if plan?.isTeam == true { return make(.organisation) }
        if plan?.billingType?.trimmingCharacters(in: .whitespaces).lowercased() == "none" { return make(.noBilling) }
        let start = plan?.startedAt
        if p.cancelled {
            if let end = p.renewal {
                // the end has passed and the record shows no plan any more: ended (a plan still shown after its day isn't over)
                return make(end <= now && !(plan?.isShown ?? false) ? .ended : .ends, end, anchor: end)
            }
            if let s = start, let end = nextOccurrence(of: s, after: now, includeAnchor: false, calendar: calendar) {
                return make(.ends, end, estimated: true, anchor: s, requireAfterAnchor: true)
            }
            return make(.unknown)
        }
        if let o = p.renewal, let next = nextOccurrence(of: o, after: now, includeAnchor: true, calendar: calendar) {
            return make(.renews, next, anchor: o)
        }
        if let s = start, let next = nextOccurrence(of: s, after: now, includeAnchor: false, calendar: calendar) {
            return make(.renews, next, estimated: true, anchor: s, requireAfterAnchor: true)
        }
        return make(.unknown)
    }

    /// The plan's own monthly price where it has one list price: Pro (1x) 20, Max (5x) 100. Ultra (20x) has none, nor has a
    /// plan whose size isn't known. (In the credits' currency, as the prefs' prices are.)
    static func defaultPrice(_ plan: PlanFacts?) -> Double? {
        guard let plan, !plan.isTeam else { return nil }
        switch plan.multiple {
        case 1?: return 20
        case 5?: return 100
        default: return nil
        }
    }

    /// The day of `anchor`'s month-day and time of day in the month that contains `ref`, the month's last day when it has
    /// no such day.
    static func occurrence(of anchor: Date, inMonthOf ref: Date, calendar: Calendar) -> Date? {
        let a = calendar.dateComponents([.day, .hour, .minute, .second, .nanosecond], from: anchor)
        guard let day = a.day, let last = calendar.range(of: .day, in: .month, for: ref)?.upperBound else { return nil }
        var c = calendar.dateComponents([.era, .year, .month], from: ref)
        c.day = min(day, last - 1); c.hour = a.hour; c.minute = a.minute; c.second = a.second; c.nanosecond = a.nanosecond
        return calendar.date(from: c)
    }

    /// The first monthly occurrence of `anchor` after `now`, and after the anchor itself (or at it, `includeAnchor`: a typed
    /// renewal date is itself a renewal). Each month is its own month of the anchor's day.
    static func nextOccurrence(of anchor: Date, after now: Date, includeAnchor: Bool, calendar: Calendar) -> Date? {
        let base = max(now, anchor)
        for m in -1...3 {
            guard let ref = calendar.date(byAdding: .month, value: m, to: base), let c = occurrence(of: anchor, inMonthOf: ref, calendar: calendar) else { continue }
            if c > now, includeAnchor ? c >= anchor : c > anchor { return c }
        }
        return nil
    }

    /// Every occurrence of `anchor` in `(from, to]`, a day each month.
    static func occurrences(of anchor: Date, in range: ClosedRange<Date>, calendar: Calendar, includeAnchor: Bool) -> [Date] {
        var out: [Date] = []
        var from = range.lowerBound
        while let n = nextOccurrence(of: anchor, after: from, includeAnchor: includeAnchor, calendar: calendar), n <= range.upperBound, out.count < 36 {
            out.append(n); from = n
        }
        return out
    }

    // MARK: this month

    /// What this month costs: the plans paying this month, and the extra credits spent.
    struct Spend: Equatable {
        /// The calendar month it is for.
        var month: DateInterval
        var plans: Double
        var credits: Double
        var total: Double { plans + credits }
        /// The accounts whose plan pays this month (by key), and those among them with no price told.
        var paying: [String]
        var unpriced: [String]
    }

    /// This month's spend: every account's plan that pays this month (a renewal that came already, or is still to come: the
    /// plan is paid for the month either way; a cancelled plan only for a payment before its end; a team seat or an account
    /// with no billing, never) at its price, plus the credits spent. A paying plan with no price told adds nothing and is
    /// named in `unpriced`.
    static func spend(_ lines: [Line], now: Date, calendar: Calendar) -> Spend {
        let month = calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 31 * 86400)
        var plans = 0.0, credits = 0.0
        var paying: [String] = [], unpriced: [String] = []
        for l in lines {
            if l.payment.pays {
                paying.append(l.key)
                if let p = l.payment.price { plans += p } else { unpriced.append(l.key) }
            }
            credits += l.creditsSpent ?? 0
        }
        return Spend(month: month, plans: plans, credits: credits, paying: paying, unpriced: unpriced)
    }
}
