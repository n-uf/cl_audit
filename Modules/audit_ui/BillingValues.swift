// audit_ui · Billing, the values and the words (docs/design/capacity-widget-sketch.html, "Billing"): what the three places that edit
// an account's renewal date, price, billing switch (Active | Cancelled) and capacity switch (Settings ▸ General ▸ Billing, the account's own page in Settings ▸
// Accounts, and the Dashboard's in-place panel) all read and write.
//
// The app owns the truth (CapacityPrefs, kept in the app's preferences). It hands the module one `BillingSource` holding the rows as
// values, and an `edit` closure; every view here observes that one source, so an edit in one place shows in the others at once.
// Nothing here reads a file or a preference.
import Foundation
import SwiftUI

/// What kind of row an account is.
public enum BillingKind: Equatable {
    /// A subscription that renews on `date`.
    case renews
    /// Cancelled: the plan ends on `date`.
    case ends
    /// Over: dimmed. An end the person typed keeps its fields (so it can be undone); one worked out or read from the record is
    /// one line, no fields (`BillingAccount.typed`).
    case ended
    /// A team seat: its organisation pays; nothing of yours to set.
    case organisation
    /// A paid plan whose renewal day isn't known yet (no start date, none typed): the date is waiting to be typed.
    case unknown
    /// Not billed on its account (a gift, a promotion): no renewal, no choice; only an end you can type (and a price, once the plan
    /// pays this month).
    case notBilled
}

/// One change the person makes to an account's billing.
public enum BillingEdit: Equatable {
    /// The renewal date (for a cancelled account: the end date); nil takes the estimate back.
    case date(Date?)
    /// The monthly price; nil takes the plan's own back (where it has one), or leaves it empty.
    case price(Double?)
    /// Whether the account counts in Capacity (the totals, the timeline, the widget, the menu bar item, the launcher block). Money is
    /// not touched: the plan stays in the month's total.
    case counted(Bool)
    case cancelled(Bool)
}

/// One account as a Billing row.
public struct BillingAccount: Equatable, Identifiable {
    /// Opaque to the module: what the app calls the account.
    public var key: String
    /// The first profile's name on the account.
    public var name: String
    /// "Ultra", "Max", "Pro", "Team"; empty when the plan isn't known (an ended one).
    public var plan: String
    public var kind: BillingKind
    /// The next renewal, or the end.
    public var date: Date?
    /// When the plan started (a plan not billed says it: "since 10 Nov").
    public var since: Date?
    /// The date comes from the subscription's start, not from the person.
    public var estimated: Bool
    public var price: Double?
    /// The price is the plan's own, not typed.
    public var priceIsDefault: Bool
    public var cancelled: Bool
    /// Every profile on the account (opaque ids): a profile's own page finds its account by them.
    public var profiles: [String]
    /// The date is one the person typed (not worked out, not from the record).
    public var typed: Bool
    /// The plan pays this month: it is in the month's total, so it has a price to tell.
    public var paysThisMonth: Bool
    /// The account counts in Capacity (the capacity switch is lit). On unless the person switched it off.
    public var counted: Bool
    /// Something recorded about the plan needs the person's look: one sentence, under the row's fields; nil: nothing does.
    public var review: String?
    public var id: String { key }

    public init(key: String, name: String, plan: String, kind: BillingKind, date: Date? = nil, estimated: Bool = false, price: Double? = nil,
                priceIsDefault: Bool = false, cancelled: Bool = false, profiles: [String] = [], since: Date? = nil, typed: Bool = false,
                paysThisMonth: Bool = false, counted: Bool = true, review: String? = nil) {
        self.review = review
        self.key = key; self.name = name; self.plan = plan; self.kind = kind; self.date = date; self.since = since; self.estimated = estimated
        self.price = price; self.priceIsDefault = priceIsDefault; self.cancelled = cancelled; self.profiles = profiles
        self.typed = typed; self.paysThisMonth = paysThisMonth; self.counted = counted
    }

    /// The row has fields to edit: the date, the price and the choice, or part of them. A team seat has none; an ended plan only when
    /// its end was typed (so it can be undone).
    public var hasFields: Bool {
        switch kind {
        case .renews, .ends, .unknown, .notBilled: return true
        case .ended: return typed
        case .organisation: return false
        }
    }
    /// A price field: on a plan that renews or ends; on an ended or not-billed one only while it pays this month (then it is in the
    /// total, and its price must be tellable).
    public var showsPrice: Bool {
        switch kind {
        case .renews, .ends, .unknown: return true
        case .ended, .notBilled: return paysThisMonth
        case .organisation: return false
        }
    }
    /// The billing switch (lit: Active, off: Cancelled): on a plan that renews or ends. Never on one that isn't billed (there is nothing
    /// to cancel), nor on one that has ended (the row says "Ended" and a switch would only sit there dimmed).
    public var showsChoice: Bool {
        switch kind {
        case .renews, .ends, .unknown: return true
        case .ended, .notBilled, .organisation: return false
        }
    }
    /// The capacity switch: on every plan that is an account in Capacity, a team seat and a plan not billed here too; not on an ended
    /// plan (it has left the totals whatever is chosen).
    public var showsCapacity: Bool { kind != .ended }
    /// Whether the row has its switches column at all: the view draws it by this and nothing else.
    public var showsSwitches: Bool { showsChoice || showsCapacity }
}

/// What the Billing fields of one account draw, part by part: the view draws exactly these (BillingFieldsBody takes its `if`s from
/// here), so a check of this is a check of the view's own condition.
struct BillingParts: Equatable {
    /// the date field (with its verb and "est.")
    var date: Bool
    /// the price field; with a date and no price, its column is left empty
    var price: Bool
    /// a team seat's one line, in the room of the date and the price
    var seatLine: Bool
    /// the switches' columns, and which of the two has its switch (the other is left empty)
    var switches: Bool
    var billing: Bool
    var capacity: Bool
    /// nothing to edit and nothing to switch: one line of words
    var plainOnly: Bool

    init(_ a: BillingAccount) {
        date = a.hasFields
        price = a.hasFields && a.showsPrice
        seatLine = !a.hasFields && a.showsSwitches
        switches = a.showsSwitches
        billing = a.showsChoice
        capacity = a.showsCapacity
        plainOnly = !a.hasFields && !a.showsSwitches
    }
}

/// The month's line under the list: "December $540 plans + $12 extra credits".
public struct BillingTotal: Equatable {
    /// Any moment of the month it is for.
    public var month: Date
    public var plans: Double
    public var credits: Double
    /// Paying accounts with no price told: left out of `plans`, named under the total.
    public var unpriced: [String]
    /// Accounts whose extra credits aren't known this month (their last reading with credits is older): never counted as $0.
    public var creditsUnknown: [String]
    /// Accounts with a price whose renewal day isn't known yet (no start date, none typed): not in the total until it is.
    public var noRenewalDay: [String]

    public init(month: Date, plans: Double, credits: Double, unpriced: [String] = [], creditsUnknown: [String] = [], noRenewalDay: [String] = []) {
        self.month = month; self.plans = plans; self.credits = credits; self.unpriced = unpriced; self.creditsUnknown = creditsUnknown
        self.noRenewalDay = noRenewalDay
    }
}

/// The one place every billing view reads and writes. The app sets the rows (`set`, on its own triggers) and says what an edit does
/// (`edit`); a view observes it. Setting rows equal to the ones held publishes nothing.
public final class BillingSource: ObservableObject {
    @Published public private(set) var accounts: [BillingAccount] = []
    @Published public private(set) var total: BillingTotal?
    /// What an edit does: the app writes it, then sets the rows again.
    public let edit: (String, BillingEdit) -> Void

    public init(edit: @escaping (String, BillingEdit) -> Void) { self.edit = edit }

    public func set(accounts: [BillingAccount], total: BillingTotal?) {
        if accounts != self.accounts { self.accounts = accounts }
        if total != self.total { self.total = total }
    }

    public func account(_ key: String) -> BillingAccount? { accounts.first { $0.key == key } }

    /// The account a profile is on.
    public func account(profile id: String) -> BillingAccount? { accounts.first { $0.profiles.contains(id) } }
}

private struct BillingSourceKey: EnvironmentKey { static let defaultValue: BillingSource? = nil }

extension EnvironmentValues {
    /// The source `BillingFields` reads. A view tree that draws them sets it once, near its root (`.billing(_:)`); with none set
    /// they draw nothing.
    public var billingSource: BillingSource? {
        get { self[BillingSourceKey.self] }
        set { self[BillingSourceKey.self] = newValue }
    }
}

extension View {
    /// The billing source for every `BillingFields` below.
    public func billing(_ source: BillingSource) -> some View { environment(\.billingSource, source) }
}

/// What a field's text says once it is read.
public enum BillingTyped<Value: Equatable>: Equatable {
    case set(Value)
    /// Emptied: the estimate (or the plan's own price) comes back.
    case clear
    case invalid
}

/// The words of Billing, in one place so the checks can read them.
enum BillingText {
    /// What a date field says when it can't read the text. It stays under the field after the field loses the focus, so it must end before
    /// the price field's hint (which starts at the price field, in a wide row): about 98 of the 117 pt between the two fields.
    static let dateProblem = "Try 22 Dec or 22.12"

    /// "$200", "$12.50": whole amounts have no cents.
    static func money(_ v: Double) -> String { "$" + amount(v) }

    /// The number in a price field ("200", "12.50"): the "$" is printed before the field.
    static func amount(_ v: Double) -> String {
        let cents = (v * 100).rounded() / 100
        return cents == cents.rounded() ? String(Int(cents)) : String(format: "%.2f", cents)
    }

    /// A price as typed: "200", "$200", "12.5", "12,50", "1,200". Empty clears. Never below 0 or above 100,000.
    static func parseMoney(_ s: String) -> BillingTyped<Double> {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("$") { t.removeFirst() }
        t = t.filter { !$0.isWhitespace }
        if t.isEmpty { return .clear }
        let commas = t.filter { $0 == "," }.count
        if commas == 1, !t.contains("."), let last = t.split(separator: ",", omittingEmptySubsequences: false).last, last.count <= 2, !last.isEmpty {
            t = t.replacingOccurrences(of: ",", with: ".")          // 12,50: a decimal comma
        } else {
            t = t.replacingOccurrences(of: ",", with: "")           // 1,200: a thousands comma
        }
        guard t.allSatisfy({ $0.isNumber || $0 == "." }), t.filter({ $0 == "." }).count <= 1, let v = Double(t), v.isFinite, v >= 0, v <= 100_000 else { return .invalid }
        return .set(v)
    }

    // MARK: dates

    /// A day as the row says it: "22 Dec" (the Mac's own order), with the year when it is another year and not near.
    static func day(_ d: Date, now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        let far = calendar.component(.year, from: d) != calendar.component(.year, from: now) && abs(d.timeIntervalSince(now)) > 120 * 86400
        return OverviewFormat.formatter(far ? "dMMMy" : "dMMM", calendar: calendar, locale: locale).string(from: d)
    }

    /// A day typed: "22 Dec", "Dec 22", "22 December 2026", "2026-12-22", "22.12", "22/12/2026". With no year it is the first such
    /// day on or after 31 days before `now`. The day is taken at noon. Empty clears. A day that isn't one ("30 Feb") is invalid.
    static func parseDay(_ s: String, now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> BillingTyped<Date> {
        let text = s.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .clear }
        let tokens = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard (2...3).contains(tokens.count) else { return .invalid }
        var day: Int?, month: Int?, year: Int?
        var numbers: [String] = []
        for t in tokens {
            if t.allSatisfy(\.isNumber) { numbers.append(t) }
            else if let m = monthNumber(t, locale: locale), month == nil { month = m }
            else { return .invalid }
        }
        func yearOf(_ t: String) -> Int? {
            guard let n = Int(t) else { return nil }
            if t.count == 4 { return n }
            return t.count == 2 ? 2000 + n : nil
        }
        if month != nil {
            // a month named: the other numbers are the day and, maybe, the year (a 4-digit one is the year)
            guard numbers.count == tokens.count - 1 else { return .invalid }
            for t in numbers {
                if t.count == 4 || (day != nil && t.count == 2) { guard year == nil, let y = yearOf(t) else { return .invalid }; year = y }
                else { guard day == nil, let n = Int(t), t.count <= 2 else { return .invalid }; day = n }
            }
        } else {
            // all numbers: 2026-12-22, 22/12/2026, 22.12, 12/22 (the Mac's order decides what is ambiguous)
            guard numbers.count == tokens.count, let a = Int(numbers[0]), let b = Int(numbers[1]) else { return .invalid }
            if numbers[0].count == 4 {
                guard numbers.count == 3, let c = Int(numbers[2]) else { return .invalid }
                year = a; month = b; day = c
            } else {
                let monthFirst = monthComesFirst(locale: locale)
                if a > 12 { day = a; month = b }
                else if b > 12 { month = a; day = b }
                else if monthFirst { month = a; day = b }
                else { day = a; month = b }
                if numbers.count == 3 { guard let y = yearOf(numbers[2]) else { return .invalid }; year = y }
            }
        }
        guard let day, let month, (1...12).contains(month), (1...31).contains(day) else { return .invalid }
        func make(_ y: Int) -> Date? {
            var c = DateComponents(); c.year = y; c.month = month; c.day = day; c.hour = 12
            guard let d = calendar.date(from: c) else { return nil }
            let back = calendar.dateComponents([.year, .month, .day], from: d)
            return back.year == y && back.month == month && back.day == day ? d : nil        // 30 Feb rolls over: not a day
        }
        if let year {
            guard (2000...2100).contains(year), let d = make(year) else { return .invalid }
            return .set(d)
        }
        // no year: the first such day on or after a month ago (a renewal or an end a little while back is still typed as that day;
        // "30 Jun" typed in December is next June, not the one just gone)
        let y0 = calendar.component(.year, from: now)
        let from = now.addingTimeInterval(-31 * 86400)
        guard let first = [y0 - 1, y0, y0 + 1].compactMap(make).first(where: { $0 >= from }) else { return .invalid }
        return .set(first)
    }

    /// The month a word names ("dec", "Dec", "december"; in English or the Mac's own language), at least three letters.
    static func monthNumber(_ word: String, locale: Locale) -> Int? {
        let w = word.lowercased()
        guard w.count >= 3 else { return nil }
        var names: [[String]] = []
        names.append(["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"])
        var cal = Calendar(identifier: .gregorian); cal.locale = locale
        names.append(cal.monthSymbols.map { $0.lowercased() })
        names.append(cal.shortMonthSymbols.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) })
        for list in names {
            for (i, n) in list.enumerated() where n.hasPrefix(w) || (w.count >= 3 && w.hasPrefix(n) && n.count >= 3) { return i + 1 }
        }
        return nil
    }

    /// The Mac's order for a numeric date: month first (en_US), or day first.
    static func monthComesFirst(locale: Locale) -> Bool {
        let f = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "dd/MM/y"
        guard let m = f.firstIndex(of: "M"), let d = f.firstIndex(of: "d") else { return false }
        return m < d
    }

    // MARK: the rows

    /// The words beside the two switches of a row (the same in both states: the lamp says which).
    static let billingSwitch = "billing"
    static let capacitySwitch = "capacity"

    /// "Renews" / "Ends" / "Ended" before the date field. A cancelled plan never renews: it ends.
    static func verb(_ a: BillingAccount) -> String {
        switch a.kind {
        case .ended: return "Ended"
        case .ends, .notBilled: return "Ends"
        case .renews, .unknown, .organisation: return a.cancelled ? "Ends" : "Renews"
        }
    }

    /// What comes before a row's fields when the kind says something of its own: "Not billed here · since 10 Nov".
    static func lead(_ a: BillingAccount, now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String? {
        guard a.kind == .notBilled else { return nil }
        return "Not billed here" + (a.since.map { " · since " + day($0, now: now, calendar: calendar, locale: locale) } ?? "")
    }

    /// A row's one line when it has no fields.
    static func plainLine(_ a: BillingAccount, now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String? {
        switch a.kind {
        case .organisation: return "paid by the organisation"
        case .ended:
            guard !a.typed else { return nil }          // a typed end has its fields
            return a.date.map { "Ended " + day($0, now: now, calendar: calendar, locale: locale) } ?? "Ended"
        default: return nil
        }
    }

    /// The month and what it costs: ("December", "$540 plans + $12 extra credits").
    static func total(_ t: BillingTotal, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> (String, String) {
        (OverviewFormat.formatter("LLLL", calendar: calendar, locale: locale).string(from: t.month),
         // nothing known of the credits: "credits unknown", not $0 (some known: their sum, and the note names the rest)
         "\(money(t.plans)) plans + " + (t.creditsUnknown.isEmpty || t.credits > 0 ? "\(money(t.credits)) extra credits" : "credits unknown"))
    }

    /// Under the total, when some account's credits aren't known this month: "Credits unknown this month: Work."
    static func creditsUnknown(_ names: [String]) -> String? {
        names.isEmpty ? nil : "Credits unknown this month: " + names.joined(separator: ", ") + "."
    }

    /// Under the total, when a priced plan has no renewal day yet: "Not in the total, no renewal day yet: Bare."
    static func noRenewalDay(_ names: [String]) -> String? {
        names.isEmpty ? nil : noRenewalDayLead + names.joined(separator: ", ") + "."
    }
    /// The words before the names (the capacity card says them too, with its names as names).
    static let noRenewalDayLead = "Not in the total, no renewal day yet: "

    /// What a row's price field holds as text: the typed price only (a list price is the hint, not text).
    static func priceText(_ a: BillingAccount) -> String {
        a.priceIsDefault ? "" : a.price.map(amount) ?? ""
    }
    /// The price field's hint: the plan's list price, muted, where there is one; else "price".
    static func pricePlaceholder(_ a: BillingAccount) -> String {
        a.priceIsDefault ? a.price.map(amount) ?? "price" : "price"
    }
    /// The small word beside a list price in its field (as "est." is beside an estimated date).
    static let listMark = "list"
    static let listPriceHelp = "List price (estimate): what this plan costs a month on claude.com/pricing, counted until you type your own. Clear the field to go back to it."

    /// Under the total, when a paying plan has no price told: "Not in the total, no price yet: Work, Main."
    static func unpriced(_ names: [String]) -> String? {
        names.isEmpty ? nil : "Not in the total, no price yet: " + names.joined(separator: ", ") + "."
    }
}
