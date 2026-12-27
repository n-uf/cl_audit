// CapacityBillingRows: the one rule of which accounts Settings' Billing lists and what each row says, from the model and what the person
// typed. The Billing card (CapacityBilling.swift) shows the rows; the Dashboard's capacity card (CapacityCard.swift) asks which of them
// have fields to edit.

import audit_ui
import Foundation

enum CapacityBillingRows {
    /// One row per paid account, and per plan that is not billed on its account (a gift, a promotion, with a plan shown). An
    /// account billed "none" with no plan shown isn't listed, nor one that shows no plan and has nothing to say. An account whose
    /// end has passed (`Exclusion.endPassed`), or whose record shows no paid plan any more, is an Ended row, dimmed: one line when
    /// the end was worked out or read from the record, its fields when the person typed it (so it can be undone). A price field is
    /// there only while the plan pays this month (`paysThisMonth`), which is what puts it in the total.
    /// `review`: a line for an account whose recorded facts need a look (CapacityBilling.reviewWords).
    static func rows(_ m: Capacity.Model, prefs: CapacityPrefs, review: [String: String] = [:]) -> [BillingAccount] {
        m.lines.compactMap { l in
            let pay = l.payment
            var kind: BillingKind
            var date = pay.date
            switch pay.kind {
            case .noBilling: return nil
            case .organisation: kind = .organisation
            case .renews: kind = .renews
            case .ends: kind = .ends
            case .notBilled: kind = .notBilled
            case .ended: kind = .ended
            case .unknown:
                // no start date and none typed: a plan the record shows is listed (its date waits to be typed); no plan is no row
                guard l.plan?.isShown == true else { return nil }
                kind = .unknown
            }
            if case .endPassed(let end)? = l.excluded { kind = .ended; date = end }
            // plan words: its name, and "size unknown" when the usage tier doesn't say (never a guess)
            var words: [String] = []
            if kind == .organisation { words = ["Team"] }
            else {
                if let n = l.plan?.name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { words.append(n) }
                if l.plan != nil, l.weeklyMultiple == nil, kind != .ended { words.append("size unknown") }
            }
            return BillingAccount(key: l.key, name: l.label, plan: words.joined(separator: " · "), kind: kind, date: date,
                                  estimated: kind == .ended ? false : pay.estimated, price: pay.price, priceIsDefault: pay.priceIsDefault,
                                  cancelled: prefs.account(l.key).cancelled, profiles: l.profiles, since: l.plan?.startedAt,
                                  typed: prefs.account(l.key).renewal != nil, paysThisMonth: pay.pays, counted: !prefs.account(l.key).excluded,
                                  review: review[l.key])
        }
    }
}
