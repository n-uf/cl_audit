// Capacity, the money: when each account's plan renews (or ends) and what this month costs.
//
// What the Mac knows: the day the subscription started (subscriptionCreatedAt) and whether it is billed at all (billingType
// "none": no payment) or by an organisation (a team seat). What it doesn't know: the price, that a plan was cancelled, and
// the renewal date itself. So:
// - the renewal is estimated: the same day of the month as the start, at the start's time, the next one after now; a month
//   without that day takes its last day (the 31st renews on the 30th, on the 28th in February), and the next month goes back
//   to the 31st (each month is worked out from the start's day, never from the month before). The start is an instant the
//   billing system wrote, so its day and time are read in UTC (a Gregorian calendar in UTC), not where the Mac is; the dates
//   that come out are instants, shown in local time by whoever draws them;
// - a date the person typed (CapacityPrefs) wins: it is the next renewal, and later months follow its day, read in the user's
//   own calendar (they typed a day where they are); for a cancelled plan it is the day the plan ends;
// - "cancelled" comes from the prefs only (Active is the default; Cancelled makes the date the end date): the prefs keep when
//   it was switched on (`cancelledAt`), and the end that wasn't typed is the first estimated renewal after that moment, so
//   it stays where it is as time passes. The end passed means out of the totals from then on (Exclusion.endPassed);
//   "ended" (Payment.Kind.ended) says besides that the record no longer shows a paid plan;
// - billingType "none" with a plan shown is a fixed-term plan not billed on the account (a gift, a promotion): `.notBilled`.
//   It has no renewal and no default price, and pays only when a price was typed. The record can't say when it ends, so the
//   end is the typed date only (`AccountPrefs.renewal`); once that has passed the account leaves the totals as "Ended
//   <date>", though the record, which lags, may still show the plan. With no plan shown it is simply `.noBilling`;
// - the price is what the person typed; until then it is the plan's list price (`listPrices`: Pro 20, Max 100, Ultra 200), kept
//   as no entry in the prefs so a change of the table moves it. A plan whose size isn't known stays empty until typed. A team
//   seat and an account billed "none" have none.

import Foundation

extension Capacity {
    /// A Gregorian calendar in UTC: where the subscription's own day and time are read.
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return c
    }()

    /// How an account pays.
    struct Payment: Equatable {
        enum Kind: Equatable {
            /// A subscription that renews on `date`.
            case renews
            /// Cancelled: the plan ends on `date` and the account leaves the totals then (once `date` has passed, too: the
            /// line is out of the totals as `Exclusion.endPassed`).
            case ends
            /// Cancelled, its end has passed and the record no longer shows a paid plan: over. No renewal; a payment made this month before its end still counts in spend (the same rule as `.ends`).
            case ended
            /// Billing type "none" and no plan shown by the record: nothing is paid, nothing to count.
            case noBilling
            /// Billing type "none" with a plan shown: a fixed-term plan not billed on the account (a gift, a promotion).
            /// No renewal and no default price; it pays this month only when a price was typed. `date` is the typed end
            /// (`AccountPrefs.renewal`), nil while none is typed: the term is unknown, never estimated. The line counts while
            /// the plan is shown and leaves the totals (`Exclusion.endPassed`) once the typed end has passed, whatever the
            /// record still says (it lags).
            case notBilled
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
        /// The day the payments fall on, for the months after (what `date` and `thisMonth` are worked out from): the start
        /// (read in UTC: `anchorIsStart`) when it is known, else the typed date.
        var anchor: Date?
        var anchorIsStart = false
        var pays: Bool { thisMonth != nil }
        /// The calendar the anchor's day and time are read in.
        func calendar(local: Calendar) -> Calendar { anchorIsStart ? Capacity.utc : local }
    }

    /// One account's payment. `calendar`: the user's own (their month, and the days they typed).
    static func payment(_ plan: PlanFacts?, prefs p: CapacityPrefs.AccountPrefs, now: Date, calendar: Calendar) -> Payment {
        func make(_ kind: Payment.Kind, _ date: Date? = nil, estimated: Bool = false, anchor: Date? = nil, anchorIsStart: Bool = false) -> Payment {
            var pay = Payment(kind: kind, date: date, estimated: estimated, price: p.price, anchor: anchor, anchorIsStart: anchorIsStart)
            if p.price == nil, kind == .renews || kind == .ends || kind == .ended || kind == .unknown, let d = defaultPrice(plan) { pay.price = d; pay.priceIsDefault = true }
            if kind == .renews || kind == .ends || kind == .ended, let anchor, let month = calendar.dateInterval(of: .month, for: now),
               let occ = occurrence(of: anchor, in: month, calendar: pay.calendar(local: calendar)), !anchorIsStart || occ >= anchor {
                // a plan that ends pays this month only for a day before its end (the end day itself is no payment): days are compared, not
                // instants (a typed end is stored at noon of the person's day, a payment falls at the start's time of day, in UTC)
                func dayKey(_ d: Date, _ cal: Calendar) -> Int {
                    let c = cal.dateComponents([.year, .month, .day], from: d)
                    return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
                }
                // (an estimated end comes from the start's own day, read in UTC; a typed one is the person's day)
                let endCalendar = estimated ? Capacity.utc : calendar
                if kind == .renews || date.map({ dayKey(occ, pay.calendar(local: calendar)) < dayKey($0, endCalendar) }) == true { pay.thisMonth = occ }
            }
            return pay
        }
        if plan?.isTeam == true { return make(.organisation) }
        let start = plan?.startedAt
        if plan?.billingType?.trimmingCharacters(in: .whitespaces).lowercased() == "none" {
            guard plan?.isShown == true else { return make(.noBilling) }
            var pay = make(.notBilled, p.renewal)
            // only a typed price puts it in this month's spend (until it has ended)
            if p.price != nil, !(p.renewal.map { $0 <= now } ?? false) {
                pay.thisMonth = start.flatMap { occurrence(of: $0, in: calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 31 * 86400), calendar: utc) } ?? now
            }
            return pay
        }
        if p.cancelled {
            // the end: the typed day, else the first renewal day after the moment it was cancelled (the moment is kept, so the
            // end doesn't move as time goes on); the payments before it fall on the start's day where the start is known
            let end: Date?, estimated: Bool
            if let typed = p.renewal { end = typed; estimated = false }
            else if let s = start { end = nextOccurrence(of: s, after: p.cancelledAt ?? now, includeAnchor: false, calendar: utc); estimated = true }
            else { end = nil; estimated = false }
            guard let end else { return make(.unknown) }
            let over = end <= now && !(plan?.isShown ?? false)
            return make(over ? .ended : .ends, end, estimated: estimated, anchor: start ?? end, anchorIsStart: start != nil)
        }
        if let o = p.renewal, let next = nextOccurrence(of: o, after: now, includeAnchor: true, calendar: calendar) {
            return make(.renews, next, anchor: o)
        }
        if let s = start, let next = nextOccurrence(of: s, after: now, includeAnchor: false, calendar: utc) {
            return make(.renews, next, estimated: true, anchor: s, anchorIsStart: true)
        }
        return make(.unknown)
    }

    /// The one table of list prices: what a personal plan costs a month, in USD, by its weekly multiple of Pro's week (the plan's
    /// size, `PlanFacts.weeklyMultiple`). Source: claude.com/pricing, read in November 2026 (Ultra, formerly "Max 20x", $200;
    /// Max $100; Pro $20). Nothing is stored for a default: a row with no typed price is "the list price", so a change here moves it.
    static let listPrices: [Double: Double] = [10: 200, 5: 100, 1: 20]

    /// The plan's own monthly price (`listPrices`), where its size is known. A team seat has none (its organisation pays), nor has
    /// a plan whose size isn't known (never guessed). (In the credits' currency, as the prefs' prices are.)
    static func defaultPrice(_ plan: PlanFacts?) -> Double? {
        guard let plan, !plan.isTeam, let multiple = plan.weeklyMultiple else { return nil }
        return listPrices[multiple]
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

    /// The occurrence of `anchor`'s day that falls inside `interval` (the user's month: its edges are theirs while the day is
    /// worked out in `calendar`, so the two can be different calendars), or nil.
    static func occurrence(of anchor: Date, in interval: DateInterval, calendar: Calendar) -> Date? {
        for m in -1...1 {
            guard let ref = calendar.date(byAdding: .month, value: m, to: interval.start),
                  let c = occurrence(of: anchor, inMonthOf: ref, calendar: calendar) else { continue }
            if c >= interval.start, c < interval.end { return c }
        }
        return nil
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
        /// The accounts whose credits aren't known for this month: the last reading with credits is from an earlier month, so
        /// it isn't added.
        var creditsUnknown: [String] = []
    }

    /// This month's spend: every account's plan that pays this month (a renewal that came already, or is still to come: the
    /// plan is paid for the month either way; a cancelled plan only for a payment before its end; a team seat or an account
    /// with no billing, never) at its price, plus the credits spent this month by every account that is known (a reading from
    /// an earlier month isn't this month's: the account is named in `creditsUnknown`; an account left out of the capacity
    /// totals still counts its credits, only a profile with no account doesn't). A paying plan with no price told adds
    /// nothing and is named in `unpriced`.
    static func spend(_ lines: [Line], now: Date, calendar: Calendar) -> Spend {
        let month = calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 31 * 86400)
        var plans = 0.0, credits = 0.0
        var paying: [String] = [], unpriced: [String] = [], unknown: [String] = []
        for l in lines {
            if l.payment.pays {
                paying.append(l.key)
                if let p = l.payment.price { plans += p } else { unpriced.append(l.key) }
            }
            // credits are money spent whatever the account's size or reading: every account but one that isn't known at all
            guard l.excluded != .noAccount else { continue }
            credits += l.creditsSpent ?? 0
            if l.creditsUnknown { unknown.append(l.key) }
        }
        return Spend(month: month, plans: plans, credits: credits, paying: paying, unpriced: unpriced, creditsUnknown: unknown)
    }
}
