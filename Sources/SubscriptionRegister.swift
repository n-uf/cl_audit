// SubscriptionRegister: what is known about each account's plan as a purchase (its price, whether and when it ends or renews), as dated
// statements with where each came from, instead of one value that is written over. The form is the library's subscription register,
// version 1 (contract/v2/subscription.schema.json), and `subscription.resolve` says what the statements come to (cl_kit's UsageRules).
//
// Private to this Mac: files in cl_audit's own data folder (billing/, 0700; files 0600), never in the readings shared with other
// programs. Nothing here acts on a subscription.
//
// What Settings ▸ Billing keeps (CapacityPrefs, per account) is taken over once and stays what the app calculates with:
// - The bytes as they were are kept first (before-v1.json), so nothing taken over can be lost.
// - Every fact from them has the origin `legacy`: an explicit answer replaces it, and it is never called confirmed. An explicit price of
//   0 is a price; no price is no statement. A number is kept as it was written, not as a Double prints it. Switching "billing" off is a
//   recorded cancellation; that it is on says nothing about renewing. `excluded` (the capacity switch) is this Mac's own policy, beside
//   the facts and never one of them.
// - What can't be told (whether a date is a renewal or an end, a broken value, two that contradict) is no fact: it is `needs_review`,
//   with the old value kept.
// - An edit writes a new revision here first (`pending`), then the old form (the projection), then notes that it is there; a crash in
//   between is finished at the next look. An edit made meanwhile by an older version of the app is taken in once; when both changed the
//   same thing, the one made here stands, the other value is kept beside it, and it is for review.
// - Each change is a line in journal.jsonl; past months are put away compressed (archive/), and `history` reads all of it. An older app
//   reads its own preferences as before and never sees any of this.

import AgentUsageDirect
import AgentUsageExchange
import CryptoKit
import Foundation
import ProfileCore

typealias RegisterInput = SubscriptionRegister.Input

struct SubscriptionRegister: Codable, Equatable {
    /// The library's own form of a register (cl_kit's), beside this app's, which keeps more: its input and nothing else.
    typealias Input = AgentUsageDirect.SubscriptionRegister

    static let version = 1

    var registerVersion = SubscriptionRegister.version
    /// Goes up with every change.
    var revision = 0
    /// By the account's key (Capacity.key).
    var purchases: [String: Purchase] = [:]

    /// A statement's value: a word or a moment, the members of a price or an end, or none (taken back).
    enum Value: Codable, Equatable {
        case text(String)
        case members([String: String])
        case none

        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if c.decodeNil() { self = .none } else if let s = try? c.decode(String.self) { self = .text(s) } else { self = .members(try c.decode([String: String].self)) }
        }
        func encode(to e: Encoder) throws {
            var c = e.singleValueContainer()
            switch self {
            case .text(let s): try c.encode(s)
            case .members(let m): try c.encode(m)
            case .none: try c.encodeNil()
            }
        }
        /// The library's form; nil for members it has no such statement of.
        var input: SubscriptionValue? {
            switch self {
            case .text(let s): return .text(s)
            case .none: return .takenBack
            case .members(let m):
                if let day = m["endsOn"] { return .end(.endsOn(day)) }
                if let at = m["endsAt"] { return UTCInstant(at).map { .end(.endsAt($0)) } }
                return m["amount"].flatMap { ExactDecimal($0) }.map { .price(.amount($0, currency: m["currency"], interval: m["interval"])) }
            }
        }
    }

    enum Field: String, Codable, CaseIterable {
        case price, renewal, cancellationRequested = "cancellation_requested", effectiveEnd = "effective_end", nextRenewal = "next_renewal"
    }

    /// provider and receipt are for sources there are none of yet.
    enum Origin: String, Codable { case `operator`, legacy, estimate }

    struct Fact: Codable, Equatable {
        var field: Field
        var value: Value
        var origin: Origin
        var recordedAt: String
        /// Per field and origin, from 1.
        var revision: Int
        /// Where a date without a time was meant.
        var zone: String?

        /// The library's form; nil for a statement it can't be given (a time or an amount that isn't one).
        func input(_ purchase: String) -> SubscriptionFact? {
            guard let value = value.input, let at = UTCInstant(recordedAt), let field = SubscriptionFact.Field(rawValue: field.rawValue),
                  let origin = SubscriptionOrigin(rawValue: origin.rawValue) else { return nil }
            return SubscriptionFact(subscriptionId: purchase, field: field, value: value, origin: origin, zone: zone, recordedAt: at, revision: revision)
        }
    }

    /// The old form of one account, its numbers as they were written.
    struct Legacy: Codable, Equatable {
        var price: String?
        var cancelled = false
        var cancelledAt: String?
        var renewal: String?
        var excluded = false
        /// Members that hold something the app can't read, as written.
        var unreadable: [String: String]?

        /// What the app calculates with.
        var prefs: CapacityPrefs.AccountPrefs {
            func date(_ t: String?) -> Date? { t.flatMap(Double.init).map { Date(timeIntervalSince1970: $0) } }
            return .init(price: price.flatMap(Double.init), cancelled: cancelled, renewal: date(renewal), cancelledAt: date(cancelledAt), excluded: excluded)
        }

        init() {}
        /// `p`, each number that is still the same kept as `old` wrote it.
        init(_ p: CapacityPrefs.AccountPrefs, keeping old: Legacy) {
            func text(_ x: Double?, _ was: String?) -> String? {
                x.map { x in
                    if let was, Double(was) == x { return was }
                    let t = exactAmount(x)?.text ?? "\(x)"
                    return t.hasSuffix(".0") ? String(t.dropLast(2)) : t
                }
            }
            price = text(p.price, old.price); cancelled = p.cancelled; excluded = p.excluded
            cancelledAt = text(p.cancelledAt?.timeIntervalSince1970, old.cancelledAt)
            renewal = text(p.renewal?.timeIntervalSince1970, old.renewal)
        }
    }

    /// Why a purchase needs a person's look.
    struct Review: Codable, Equatable {
        enum Code: String, Codable {
            /// A date is there, and nothing says whether the plan renews or ends on it.
            case dateMeaning = "renewal_meaning"
            /// The date isn't a whole day in this Mac's zone (typed in another one).
            case dateZone = "date_zone"
            /// Not cancelled, and a time of cancelling.
            case cancellation = "cancellation_conflict"
            /// A member holds something that isn't its kind of value.
            case unreadable
            /// The account isn't known by both its ids.
            case account = "account_unverified"
            /// Changed here and in the old form at once; both values are kept.
            case conflict
        }
        var code: Code
        var field: String?
        /// For a conflict: the value in the register, and the one found in the old form.
        var kept: String?, found: String?
    }

    /// What the one typed date of a plan that isn't cancelled means, by what kind of plan it is.
    enum DateMeaning: String, Codable { case renews, ends }

    struct Purchase: Codable, Equatable {
        var id: String
        var vendor = "anthropic", product = "claude"
        var facts: [Fact] = []
        /// This Mac's own choice, never a commercial fact.
        var countsInCapacity = true
        /// The old form as last taken in or written.
        var legacy = Legacy()
        /// Edited here and not in the old form yet.
        var pending: Legacy?
        var dateMeaning: DateMeaning?
        /// Where this Mac was when the old form's date was first read: a day typed there stays that day wherever the Mac is taken.
        var dateZone: String?
        var review: [Review] = []
        var state: String { review.isEmpty ? "ok" : "needs_review" }

        /// The statement in force for a field: an explicit one before an old setting; nil: none, or taken back.
        func current(_ f: Field) -> Fact? {
            for origin in [Origin.operator, .legacy] {
                if let last = last(f, origin), last.value != .none { return last }
            }
            return nil
        }
        func last(_ f: Field, _ origin: Origin) -> Fact? { facts.filter { $0.field == f && $0.origin == origin }.max { $0.revision < $1.revision } }

        /// The library's input. `estimates`: dates the app worked out, never kept. nil when any statement can't be put in it: what is left
        /// would not be what is recorded.
        func register(asOf: Date, purpose: Input.Purpose, estimates: [Fact] = []) -> Input? {
            let all = facts + estimates, said = all.compactMap { $0.input(id) }
            guard said.count == all.count, let at = UTCInstant(asOf), let product = Product(rawValue: product) else { return nil }
            return Input(subscription: .init(id: id, vendor: vendor, product: product), facts: said, asOf: at, purpose: purpose)
        }

        private enum Keys: String, CodingKey { case id, vendor, product, facts, countsInCapacity, legacy, pending, dateMeaning, dateZone, review, state }
        init(id: String) { self.id = id }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id); vendor = try c.decode(String.self, forKey: .vendor); product = try c.decode(String.self, forKey: .product)
            facts = try c.decode([Fact].self, forKey: .facts); countsInCapacity = try c.decode(Bool.self, forKey: .countsInCapacity)
            legacy = try c.decode(Legacy.self, forKey: .legacy); pending = try c.decodeIfPresent(Legacy.self, forKey: .pending)
            dateMeaning = try c.decodeIfPresent(DateMeaning.self, forKey: .dateMeaning); review = try c.decode([Review].self, forKey: .review)
            dateZone = try c.decodeIfPresent(String.self, forKey: .dateZone)
        }
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: Keys.self)
            try c.encode(id, forKey: .id); try c.encode(vendor, forKey: .vendor); try c.encode(product, forKey: .product)
            try c.encode(facts, forKey: .facts); try c.encode(countsInCapacity, forKey: .countsInCapacity); try c.encode(legacy, forKey: .legacy)
            try c.encodeIfPresent(pending, forKey: .pending); try c.encodeIfPresent(dateMeaning, forKey: .dateMeaning)
            try c.encodeIfPresent(dateZone, forKey: .dateZone)
            try c.encode(review, forKey: .review); try c.encode(state, forKey: .state)       // (said for whoever reads the file; worked out, never read back)
        }
    }

    /// A purchase's id: the same for the same account each time, and no id of the account's in it.
    static func purchaseID(_ key: String) -> String {
        "purchase-" + SHA256.hash(data: Data(("subscription:v1\0" + key).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: what the old form says, as facts

    /// The statements an account's old form makes, and what in it makes none. `meaning`: what its date is; nil: not known.
    static func read(_ l: Legacy, key: String, meaning: DateMeaning?, gift: Bool, calendar: Calendar) -> (facts: [Field: (value: Value, zone: String?)], review: [Review]) {
        var facts: [Field: (value: Value, zone: String?)] = [:], review: [Review] = []
        let zone = calendar.timeZone.identifier
        // (an account's key is its id and its organisation's; a profile with no account, or one with no organisation, can't be told apart
        // from another for certain)
        let ids = key.split(separator: "/", omittingEmptySubsequences: false)
        if ids.count != 2 || ids[0].isEmpty || ids[1].isEmpty || ids[0] == "profile" { review.append(Review(code: .account)) }
        for (field, raw) in (l.unreadable ?? [:]).sorted(by: { $0.key < $1.key }) { review.append(Review(code: .unreadable, field: field, found: raw)) }
        // (what the app has always taken it for: a month's price. No currency was ever asked for, so none is said)
        if let p = l.price, let amount = plain(p) { facts[.price] = (.members(["amount": amount, "interval": "month"]), nil) }
        if l.cancelled {
            facts[.renewal] = (.text("will_not_renew"), nil)
            if let at = l.cancelledAt.flatMap(Double.init).flatMap({ UTCInstant(Date(timeIntervalSince1970: $0))?.text }) { facts[.cancellationRequested] = (.text(at), nil) }
        } else if l.cancelledAt != nil { review.append(Review(code: .cancellation, field: "cancelledAt", found: l.cancelledAt)) }
        if let raw = l.renewal, let seconds = Double(raw) {
            let (day, instant) = moment(Date(timeIntervalSince1970: seconds), calendar)
            if day == nil { review.append(Review(code: .dateZone, field: "renewal", found: raw)) }
            switch l.cancelled ? .ends : meaning {
            case .ends:
                if !l.cancelled, gift { facts[.renewal] = (.text("fixed_term"), nil) }
                if let day { facts[.effectiveEnd] = (.members(["endsOn": day]), zone) } else if let instant { facts[.effectiveEnd] = (.members(["endsAt": instant]), nil) }
            case .renews:
                if let day { facts[.nextRenewal] = (.text(day), zone) } else if let instant { facts[.nextRenewal] = (.text(instant), nil) }
            case nil: review.append(Review(code: .dateMeaning, field: "renewal", found: raw))
            }
        }
        return (facts, review)
    }

    /// A typed day is kept at noon of the person's day (BillingText.parseDay): that is a date without a time. Anything else is the
    /// instant it says, no more.
    private static func moment(_ d: Date, _ calendar: Calendar) -> (day: String?, instant: String?) {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: d)
        guard c.hour == 12, c.minute == 0, c.second == 0, c.nanosecond == 0, let y = c.year, let m = c.month, let day = c.day, (0...9999).contains(y) else {
            return (nil, UTCInstant(d)?.text)
        }
        return (String(format: "%04d-%02d-%02d", y, m, day), nil)
    }

    /// A number as the contract writes one: as it was written, an exponent written out; nil for one it can't take.
    static func plain(_ text: String) -> String? {
        let fits = { (t: String) in t.utf8.count <= 48 && t.range(of: #"^(0|[1-9][0-9]*)(\.[0-9]{1,30})?$"#, options: .regularExpression) != nil }
        if fits(text) { return text }
        guard let d = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), d.isFinite, d >= 0 else { return nil }
        let t = "\(d)"
        return fits(t) ? t : nil
    }

    // MARK: changes

    /// What an account's plan says about its date: a plan billed on the account renews, one that isn't (a gift) ends; nil: no plan known,
    /// or a team seat, whose organisation pays.
    static func meaning(_ plan: Capacity.PlanFacts?) -> (meaning: DateMeaning?, gift: Bool) {
        guard let plan, !plan.isTeam else { return (nil, false) }
        let none = plan.billingType?.trimmingCharacters(in: .whitespaces).lowercased() == "none"
        return none ? (plan.isShown ? .ends : nil, true) : (.renews, false)
    }

    /// Makes the statements in force those of `new`, adding only what differs. `origin`: whose word the new ones are. Returns the facts added.
    private mutating func take(_ new: Legacy, key: String, origin: Origin, plan: Capacity.PlanFacts?, now: Date, calendar: Calendar) -> [Fact] {
        var p = purchases[key] ?? Purchase(id: Self.purchaseID(key))
        let said = Self.meaning(plan)
        // (a plan that isn't known now, its profile removed say, takes nothing back that was told once)
        if let meaning = said.meaning { p.dateMeaning = meaning }
        // (a date that is still the one read before is read where it was then: the Mac taken to another zone, an edit of something else
        // made there, move no day)
        var calendar = calendar
        if new.renewal == nil { p.dateZone = nil }
        else {
            let same = !Self.differ((p.pending ?? p.legacy).renewal, new.renewal)
            let zone = same ? p.dateZone ?? (p.current(.effectiveEnd) ?? p.current(.nextRenewal))?.zone : nil
            if let there = zone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = there }
            p.dateZone = calendar.timeZone.identifier
        }
        let want = Self.read(new, key: key, meaning: p.dateMeaning, gift: said.gift || p.current(.renewal)?.value == .text("fixed_term"), calendar: calendar)
        let at = UTCInstant(now)?.text ?? ""
        var added: [Fact] = []
        func add(_ f: Field, _ v: Value, _ o: Origin, _ zone: String?) {
            let fact = Fact(field: f, value: v, origin: o, recordedAt: at, revision: (p.last(f, o)?.revision ?? 0) + 1, zone: zone)
            p.facts.append(fact); added.append(fact)
        }
        for f in Field.allCases {
            let have = p.current(f)
            if let w = want.facts[f] {
                // (the same day said in another zone is the day it was: the first statement stands)
                if have?.value != w.value { add(f, w.value, origin, w.zone) }
            } else if have != nil {
                // taken back in every origin's name: an old setting must not come through again behind it
                for o in [Origin.operator, .legacy] where (p.last(f, o)?.value ?? .none) != .none { add(f, .none, o, nil) }
            }
        }
        p.countsInCapacity = !new.excluded
        p.review = want.review + p.review.filter { $0.code == .conflict }
        purchases[key] = p
        return added
    }

    /// An edit made here of the old form's members `touched`: the new statements, and the old form still to be written (`pending`).
    mutating func edit(_ key: String, to prefs: CapacityPrefs.AccountPrefs, touched: [String], plan: Capacity.PlanFacts?, now: Date, calendar: Calendar) -> [Fact] {
        let old = purchases[key]?.pending ?? purchases[key]?.legacy ?? Legacy()
        var new = Legacy(prefs, keeping: old)
        new.unreadable = old.unreadable.map { $0.filter { !touched.contains($0.key) } }.flatMap { $0.isEmpty ? nil : $0 }
        // (the person has said it anew, the same value or another: a member that was in conflict isn't any more)
        purchases[key]?.review.removeAll { $0.code == .conflict && touched.contains($0.field ?? "") }
        let added = take(new, key: key, origin: .operator, plan: plan, now: now, calendar: calendar)
        purchases[key]?.pending = new
        revision += 1
        return added
    }

    /// The old form of `key` now says what was pending.
    mutating func projected(_ key: String) {
        guard let p = purchases[key]?.pending else { return }
        purchases[key]?.legacy = p; purchases[key]?.pending = nil
        revision += 1
    }

    enum Change: Equatable { case imported, outside, classified, conflict }

    /// Takes in the old form as it is stored now. Nothing new: nothing changes, however often it is asked. Returns what was done per account.
    mutating func sync(_ stored: [String: Legacy], plans: [String: Capacity.PlanFacts], now: Date, calendar: Calendar) -> [(key: String, change: Change, facts: [Fact])] {
        var done: [(key: String, change: Change, facts: [Fact])] = []
        for key in Set(stored.keys).union(purchases.keys).sorted() {
            let found = stored[key] ?? Legacy(), plan = plans[key]
            guard let p = purchases[key] else {
                let facts = take(found, key: key, origin: .legacy, plan: plan, now: now, calendar: calendar)
                purchases[key]?.legacy = found
                done.append((key, .imported, facts))
                continue
            }
            let moved = Self.changed(p.legacy, found)
            if moved.isEmpty {
                // (as it was: only a plan known now can say what its date means, once. What was read is never read again: the Mac may be
                // in another zone by now)
                guard p.dateMeaning == nil, Self.meaning(plan).meaning != nil else { continue }
                let origin: Origin = [Field.renewal, .effectiveEnd, .nextRenewal].contains { p.current($0)?.origin == .operator } ? .operator : .legacy
                let before = p
                let facts = take(p.pending ?? p.legacy, key: key, origin: origin, plan: plan, now: now, calendar: calendar)
                if purchases[key] != before { done.append((key, .classified, facts)) }
            } else if let pending = p.pending {
                // edited here and in the old form at once: what only one side changed is taken, what both did is for review
                let here = Set(Self.changed(p.legacy, pending)), clash = moved.filter { here.contains($0) && Self.changed(pending, found).contains($0) }
                var both = pending
                for f in moved where !here.contains(f) { both.copy(f, from: found) }
                let facts = take(both, key: key, origin: .operator, plan: plan, now: now, calendar: calendar)
                for f in clash {
                    purchases[key]?.review.removeAll { $0.code == .conflict && $0.field == f }
                    purchases[key]?.review.append(Review(code: .conflict, field: f, kept: pending.text(f), found: found.text(f)))
                }
                purchases[key]?.pending = both; purchases[key]?.legacy = found
                done.append((key, clash.isEmpty ? .outside : .conflict, facts))
            } else {
                // changed since it was last written here: someone's edit, in an older version of the app or by hand
                let facts = take(found, key: key, origin: .operator, plan: plan, now: now, calendar: calendar)
                purchases[key]?.legacy = found
                done.append((key, .outside, facts))
            }
        }
        if !done.isEmpty { revision += 1 }
        return done
    }

    /// Two numbers as written, by value (20 and 20.0 are one price).
    private static func differ(_ x: String?, _ y: String?) -> Bool { x != y && !(x != nil && y != nil && Double(x!) == Double(y!)) }

    /// The old form's members two of them differ in, by value.
    static func changed(_ a: Legacy, _ b: Legacy) -> [String] {
        [("price", differ(a.price, b.price)), ("cancelled", a.cancelled != b.cancelled), ("cancelledAt", differ(a.cancelledAt, b.cancelledAt)),
                ("renewal", differ(a.renewal, b.renewal)), ("excluded", a.excluded != b.excluded),
                // (one that is gone is no edit: the app drops what it can't read whenever it saves, for any account)
                ("unreadable", b.unreadable != nil && a.unreadable != b.unreadable)]
            .filter(\.1).map(\.0)
    }

    // MARK: the resolver's own estimates

    /// A date the app worked out from the plan's start, as an estimate for the resolver: used only where nothing else is said.
    static func estimate(_ pay: Capacity.Payment, now: Date) -> [Fact] {
        guard pay.estimated, let at = pay.date.flatMap({ UTCInstant($0) })?.text, let said = UTCInstant(now)?.text else { return [] }
        switch pay.kind {
        case .renews: return [Fact(field: .nextRenewal, value: .text(at), origin: .estimate, recordedAt: said, revision: 1)]
        case .ends, .ended: return [Fact(field: .effectiveEnd, value: .members(["endsAt": at]), origin: .estimate, recordedAt: said, revision: 1)]
        default: return []
        }
    }
}

extension SubscriptionRegister.Legacy {
    mutating func copy(_ field: String, from o: Self) {
        switch field {
        case "price": price = o.price
        case "cancelled": cancelled = o.cancelled
        case "cancelledAt": cancelledAt = o.cancelledAt
        case "renewal": renewal = o.renewal
        case "excluded": excluded = o.excluded
        default: unreadable = o.unreadable
        }
    }

    func text(_ field: String) -> String? {
        switch field {
        case "price": return price
        case "cancelled": return "\(cancelled)"
        case "cancelledAt": return cancelledAt
        case "renewal": return renewal
        case "excluded": return "\(excluded)"
        default: return nil
        }
    }

    /// Every account in the bytes CapacityPrefsStore keeps, each number as it is written there. An account that says nothing is there too.
    static func all(in data: Data) -> [String: Self] {
        guard case .object(let top)? = RawJSON.parse(data), case .object(let accounts)? = top["accounts"] else { return [:] }
        return accounts.compactMapValues { v in
            guard case .object(let o) = v else { return nil }           // (not an account: the app drops it too)
            var l = Self(), bad: [String: String] = [:]
            func number(_ k: String, _ ok: (Double) -> Bool = { _ in true }) -> String? {
                switch o[k] {
                case nil, .null?: return nil
                case .number(let t)?: if let x = Double(t), x.isFinite, ok(x) { return t }; bad[k] = t; return nil
                case let other?: bad[k] = other.text; return nil
                }
            }
            func flag(_ k: String) -> Bool {
                switch o[k] {
                case nil, .null?: return false
                case .bool(let b)?: return b
                case let other?: bad[k] = other.text; return false
                }
            }
            l.price = number("price") { $0 >= 0 }
            l.cancelled = flag("cancelled"); l.excluded = flag("excluded")
            l.cancelledAt = number("cancelledAt"); l.renewal = number("renewal")
            if !bad.isEmpty { l.unreadable = bad }
            return l
        }
    }
}

/// JSON with its numbers as they are written (JSONSerialization makes them Doubles, and 19.99 is not one).
indirect enum RawJSON: Equatable {
    case object([String: RawJSON]), array([RawJSON]), string(String), number(String), bool(Bool), null

    var text: String {
        switch self {
        case .object: return "{…}"
        case .array: return "[…]"
        case .string(let s): return String(s.prefix(64))
        case .number(let n): return n
        case .bool(let b): return "\(b)"
        case .null: return "null"
        }
    }

    static func parse(_ data: Data) -> RawJSON? {
        // (what isn't JSON is refused by the system's own reader first; what is left to do here is only to find the pieces)
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        let b = [UInt8](data)
        var i = 0
        func skip() { while i < b.count, [0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 } }
        func string() -> String? {
            let from = i
            i += 1
            while i < b.count, b[i] != 0x22 { i += b[i] == 0x5C ? 2 : 1 }
            i += 1
            guard i <= b.count else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(b[from..<i]), options: .fragmentsAllowed)) as? String
        }
        func value(_ depth: Int) -> RawJSON? {
            skip()
            guard depth < 64, i < b.count else { return nil }
            switch b[i] {
            case 0x7B:
                var o: [String: RawJSON] = [:]
                i += 1; skip()
                while i < b.count, b[i] != 0x7D {
                    guard let k = string() else { return nil }
                    skip(); i += 1                                      // ":"
                    guard let v = value(depth + 1) else { return nil }
                    o[k] = v
                    skip()
                    if i < b.count, b[i] == 0x2C { i += 1; skip() }
                }
                i += 1
                return .object(o)
            case 0x5B:
                var a: [RawJSON] = []
                i += 1; skip()
                while i < b.count, b[i] != 0x5D {
                    guard let v = value(depth + 1) else { return nil }
                    a.append(v)
                    skip()
                    if i < b.count, b[i] == 0x2C { i += 1; skip() }
                }
                i += 1
                return .array(a)
            case 0x22: return string().map(RawJSON.string)
            case 0x74: i += 4; return .bool(true)
            case 0x66: i += 5; return .bool(false)
            case 0x6E: i += 4; return .null
            default:
                let from = i
                while i < b.count, ![0x2C, 0x7D, 0x5D, 0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 }
                return from == i ? nil : .number(String(decoding: b[from..<i], as: UTF8.self))
            }
        }
        return value(0)
    }
}

/// The register's files: billing/ in cl_audit's data folder.
final class SubscriptionRegisterStore: Sendable {
    enum Loaded: Equatable {
        case none
        case register(SubscriptionRegister)
        /// Written by a newer version of the app, or not readable: left exactly as it is, and nothing is written.
        case leaveAlone
    }

    let folder: URL
    var file: URL { folder.appendingPathComponent("register.json") }
    var journal: URL { folder.appendingPathComponent("journal.jsonl") }

    init(folder: URL) { self.folder = folder }

    func load() -> Loaded {
        guard let data = try? Data(contentsOf: file) else { return FileManager.default.fileExists(atPath: file.path) ? .leaveAlone : .none }
        guard let r = try? JSONDecoder().decode(SubscriptionRegister.self, from: data), r.registerVersion == SubscriptionRegister.version else { return .leaveAlone }
        return .register(r)
    }

    /// The old form's bytes as they are before anything is taken from them; never written over (a second one gets a name of its own).
    func keepBefore(_ data: Data) -> Bool {
        for n in 1...20 {
            let url = folder.appendingPathComponent(n == 1 ? "before-v1.json" : "before-v1-\(n).json")
            if let there = try? Data(contentsOf: url) { if there == data { return true }; continue }
            return write(data, to: url)
        }
        return false
    }

    func save(_ r: SubscriptionRegister) -> Bool {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return (try? e.encode(r)).map { write($0, to: file) } ?? false
    }

    /// One line per change: its revision, what kind, whose purchase and the statements added.
    func note(_ kind: String, revision: Int, purchase: String, facts: [SubscriptionRegister.Fact], at: Date) {
        /// (a statement with the purchase it is of, as it is kept: also one the library couldn't be given)
        struct Said: Encodable {
            var fact: SubscriptionRegister.Fact, purchase: String
            private enum Key: String, CodingKey { case subscriptionId }
            func encode(to encoder: Encoder) throws {
                try fact.encode(to: encoder)
                var c = encoder.container(keyedBy: Key.self)
                try c.encode(purchase, forKey: .subscriptionId)
            }
        }
        struct Line: Encodable { var revision: Int, at: String, change: String, purchase: String, facts: [Said] }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard ready(), let line = try? e.encode(Line(revision: revision, at: UTCInstant(at)?.text ?? "", change: kind, purchase: purchase,
                                                     facts: facts.map { Said(fact: $0, purchase: purchase) })) else { return }
        let fd = Darwin.open(journal.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        _ = CreateOnly.writeAll(fd, line + Data([0x0A]))
        var st = stat()
        let large = fstat(fd, &st) == 0 && Int64(st.st_size) > rotation.limit
        Darwin.close(fd)
        // (a journal that grew past its size before the next look puts it away: here, so it stays bounded whoever writes it)
        if large { rotate(now: at) }
    }

    // MARK: the journal, put away by month (JournalRotation.swift)

    var rotation: JournalRotation { JournalRotation(folder: folder) }

    /// Every line ever written to the journal, in order: the archives of the months gone by, what was closed last, and the journal. An
    /// archive that can't be read is an error, never a gap.
    func history() throws -> Data { try rotation.history() }

    /// Puts away what is due: lines of earlier months, or a journal past its size. What it couldn't do stays where it is for the next time
    /// (nil); `.settling`: ask again in a minute, when nobody can still be writing to the closed journal.
    /// Beside a register that is a newer version's nothing is touched.
    @discardableResult
    func rotate(now: Date = Date()) -> JournalRotation.Outcome? { load() == .leaveAlone ? nil : try? rotation.rotate(now: now) }

    private func ready() -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var st = stat()
        return lstat(folder.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR && chmod(folder.path, 0o700) == 0
    }

    /// Whole or not at all: an owner-only file beside it, flushed, then in its place.
    private func write(_ data: Data, to url: URL) -> Bool {
        guard ready() else { return false }
        let temp = folder.appendingPathComponent(".\(UUID().uuidString).tmp").path
        let fd = Darwin.open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let whole = CreateOnly.writeAll(fd, data) && fsync(fd) == 0
        Darwin.close(fd)
        guard whole, rename(temp, url.path) == 0 else { unlink(temp); return false }
        return true
    }
}
