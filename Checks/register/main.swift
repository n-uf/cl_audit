// The subscription register (Sources/SubscriptionRegister.swift, wired in CapacityBilling.swift): the billing settings taken over with
// nothing lost and nothing made up, edits as dated revisions that reach the old form, an older app's edits taken in once, conflicts kept
// for review, and what the library's resolver makes of it.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/register/home (Checks/run.sh sets and guards it). Made-up accounts only,
// in a preference domain of this run's own.
import AgentUsageDirect
import AgentUsageExchange
import AppKit
import audit_ui
import Foundation
import ProfileCore
@testable import UsageDockChecks

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/register/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
func off<T>(_ work: @escaping () -> T) -> T {
    var out: T?
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { out = work(); done.signal() }
    done.wait()
    return out!
}
// (the app's own, not the one of the same name in AgentUsageDirect)
typealias Register = UsageDockChecks.SubscriptionRegister
typealias Legacy = Register.Legacy
var berlin = Calendar(identifier: .gregorian); berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
func D(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date { berlin.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))! }
func secs(_ d: Date) -> String { String(Int(d.timeIntervalSince1970)) }
let now = D(2026, 12, 23, 10)
func acct(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d/00000000-0000-4000-9000-%012d", n, n) }
let paid = Capacity.PlanFacts(name: "Ultra", organizationType: "claude_max", organizationTier: "default_claude_max_20x", billingType: "stripe_subscription", startedAt: D(2026, 3, 14))
let gift = Capacity.PlanFacts(name: "Max", organizationType: "claude_max", organizationTier: "default_claude_max_5x", billingType: "none", startedAt: D(2026, 11, 10))

// the accounts, as an older app wrote them: numbers in every spelling
let zero = acct(1), odd = acct(2), quiet = acct(3), ending = acct(4), endless = acct(5), present = acct(6), stranger = acct(7), broken = acct(8), torn = acct(9), far = acct(10), dear = acct(11)
let stored = """
{"version":2,"compared":"ultra","placement":"top","launcherBlock":true,"menuBar":"always","menuBarBelow":30,"accounts":{
 "\(zero)":{"price":0,"cancelled":false,"excluded":false},
 "\(odd)":{"price":19.989999999999998,"cancelled":false,"excluded":false,"renewal":\(secs(D(2027, 1, 14)))},
 "\(quiet)":{"cancelled":false,"excluded":true},
 "\(ending)":{"price":100.50,"cancelled":true,"cancelledAt":\(secs(D(2026, 12, 23, 9))).25,"renewal":\(secs(D(2027, 1, 1))),"excluded":false},
 "\(endless)":{"cancelled":true,"cancelledAt":\(secs(D(2026, 12, 20, 9))),"excluded":false},
 "\(present)":{"cancelled":false,"excluded":false,"renewal":\(secs(D(2027, 1, 15)))},
 "\(stranger)":{"cancelled":false,"excluded":false,"renewal":\(secs(D(2027, 2, 1)))},
 "\(broken)":{"price":"twenty","cancelled":false,"excluded":true},
 "\(torn)":{"price":20,"cancelled":false,"cancelledAt":\(secs(D(2026, 12, 3, 9))),"excluded":false},
 "\(far)":{"cancelled":false,"excluded":false,"renewal":\(secs(D(2027, 1, 14, 3)))},
 "\(dear)":{"price":2e2,"cancelled":false,"excluded":false},
 "profile/lab":{"price":20,"cancelled":false,"excluded":false}
}}
"""
let bytes = Data(stored.utf8)
let plans: [String: Capacity.PlanFacts] = [zero: paid, odd: paid, quiet: paid, ending: paid, endless: paid, present: gift, broken: paid, torn: paid, far: paid, dear: paid]
/// The prefs the app itself reads from those bytes.
func prefs(_ data: Data) -> CapacityPrefs { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return try! d.decode(CapacityPrefs.self, from: data) }
func resolve(_ p: Register.Purchase, _ purpose: String, at t: Date = now) -> [String: Any] {
    guard let input = RegisterInput.Purpose(rawValue: purpose).flatMap({ p.register(asOf: t, purpose: $0) }) else { return ["failed": "no register"] }
    // (the answer whole, as the library writes it: a member no type of the app's names would show too)
    return off {
        do {
            let said = try UsageRules.eval("subscription.resolve", input, as: JSONValue.self)
            _ = try UsageRules.resolve(input)                  // (…and as the app takes it)
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(said)) as? [String: Any] ?? ["failed": "no object"]
        } catch { print("resolve: \(error)"); return ["failed": "\(error)"] }
    }
}
func instant(_ d: Date) -> String { UTCInstant(d)!.text }
func missing(_ r: [String: Any]) -> [String] { r["missingFields"] as? [String] ?? ["?"] }

// MARK: 1. what is taken over
do {
    let all = Legacy.all(in: bytes)
    check(all.count == 12 && all[zero]?.price == "0" && all[odd]?.price == "19.989999999999998" && all[ending]?.price == "100.50" && all[ending]?.cancelledAt?.hasSuffix(".25") == true
          && all[quiet]?.price == nil && all[broken]?.unreadable == ["price": "twenty"], "the old values as they are written, digit for digit; none where there is none")
    check(all.allSatisfy { key, l in key == torn || SubscriptionRegister.changed(l, Legacy(prefs(bytes).account(key), keeping: l)).isEmpty }, "…and by value what the app itself reads")

    var r = Register()
    let done = r.sync(all, plans: plans, now: now, calendar: berlin)
    check(done.count == 12 && done.allSatisfy { $0.change == .imported } && r.revision == 1 && r.registerVersion == 1, "every account becomes a purchase")
    check(r.purchases.values.flatMap(\.facts).allSatisfy { $0.origin == .legacy && $0.revision == 1 }, "every statement from it is an old setting's, none called confirmed")
    func fact(_ k: String, _ f: Register.Field) -> Register.Value? { r.purchases[k]?.current(f)?.value }
    check(fact(zero, .price) == .members(["amount": "0", "interval": "month"]) && fact(quiet, .price) == nil, "a price of 0 is a price; no price is no statement")
    check(fact(odd, .price) == .members(["amount": "19.989999999999998", "interval": "month"]) && fact(dear, .price) == .members(["amount": "200", "interval": "month"]) && r.purchases[dear]?.legacy.price == "2e2",
          "an amount keeps its digits; an exponent is written out for the register and kept as it was beside it")
    check([zero, odd, quiet, dear].allSatisfy { fact($0, .renewal) == nil }, "billing that was never switched off says nothing about renewing")
    check(fact(odd, .nextRenewal) == .text("2027-01-14") && r.purchases[odd]?.current(.nextRenewal)?.zone == "Europe/Berlin", "a typed day stays a day, in its zone")
    check(fact(ending, .renewal) == .text("will_not_renew") && fact(ending, .cancellationRequested) == .text(instant(D(2026, 12, 23, 9).addingTimeInterval(0.25)))
          && fact(ending, .effectiveEnd) == .members(["endsOn": "2027-01-01"]), "a cancellation: that it was, the moment it was, and the day it ends")
    check(fact(endless, .renewal) == .text("will_not_renew") && fact(endless, .effectiveEnd) == nil, "cancelled with no end typed: no end made up")
    check(fact(present, .renewal) == .text("fixed_term") && fact(present, .effectiveEnd) == .members(["endsOn": "2027-01-15"]) && fact(present, .nextRenewal) == nil, "a gift's date is its end, not a renewal")
    check(r.purchases[quiet]?.countsInCapacity == false && r.purchases[quiet]?.facts.isEmpty == true && r.purchases[broken]?.countsInCapacity == false && r.purchases[zero]?.countsInCapacity == true,
          "the capacity switch is a policy beside the facts, never one of them")

    func codes(_ k: String) -> [Register.Review.Code] { r.purchases[k]?.review.map(\.code) ?? [] }
    check(codes(stranger) == [.dateMeaning] && r.purchases[stranger]?.state == "needs_review" && r.purchases[stranger]?.facts.isEmpty == true && r.purchases[stranger]?.legacy.renewal == secs(D(2027, 2, 1)),
          "a date of a plan nothing is known of is for review, with the date kept and no fact made of it")
    check(codes(broken) == [.unreadable] && r.purchases[broken]?.review.first?.found == "twenty", "a value that isn't a number: for review, as written")
    check(codes(torn) == [.cancellation] && fact(torn, .renewal) == nil && r.purchases[torn]?.legacy.cancelledAt != nil, "billed, with a time of cancelling: for review, neither believed")
    check(codes(far) == [.dateZone] && fact(far, .nextRenewal) == .text(instant(D(2027, 1, 14, 3))), "a day typed in another zone: the instant, and a look at it")
    check(codes("profile/lab") == [.account], "a profile with no account: not known whose plan it is")
    check([zero, odd, quiet, ending, endless, present, dear].allSatisfy { r.purchases[$0]?.state == "ok" }, "the others are clear")

    // back to the old form, for every one of them
    check(all.keys.allSatisfy { k in r.purchases[k].map { $0.legacy.prefs == prefs(bytes).account(k) || k == torn } == true }, "the old form comes back out as it went in")

    // again, and again
    let once = r
    check(r.sync(all, plans: plans, now: now.addingTimeInterval(9999), calendar: berlin).isEmpty && r == once, "the same settings again: nothing changes")
    check(r.sync(all, plans: [:], now: now, calendar: berlin).isEmpty && r == once,
          "…nor when the plans can't be read at the moment")
    let later = r.sync(all, plans: plans.merging([stranger: paid]) { a, _ in a }, now: now, calendar: berlin)
    check(later.map(\.change) == [.classified] && fact(stranger, .nextRenewal) == .text("2027-02-01") && codes(stranger).isEmpty && r.purchases[stranger]?.current(.nextRenewal)?.origin == .legacy,
          "once the plan is known the date says what it is, and the review is over")

    // what it comes to
    let e = resolve(r.purchases[ending]!, "coverage")
    check(e["projectedCoverage"] as? String == "covered" && e["renewal"] as? String == "will_not_renew" && e["coveredUntilExclusive"] as? String == instant(D(2027, 1, 1, 0)) && missing(e).isEmpty,
          "cancelled today: covered until the day it ends, in its own zone (\(e))")
    check(resolve(r.purchases[ending]!, "coverage", at: D(2027, 1, 1, 0))["projectedCoverage"] as? String == "ended", "…and not after it")
    check(resolve(r.purchases[odd]!, "reminder")["renewal"] as? String == "unknown", "a plan that was never touched: whether it renews isn't known")
    let z = missing(resolve(r.purchases[zero]!, "cost_projection")), q = missing(resolve(r.purchases[quiet]!, "cost_projection"))
    check(!z.contains("price_unknown") && z.contains("currency_unknown") && q.contains("price_unknown"), "a price of 0 is known and its currency isn't; a missing price is missing (\(z), \(q))")
    check(r.purchases.values.allSatisfy { p in resolve(p, "cost_projection")["failed"] == nil && (resolve(p, "coverage")["actions"] as? [Any])?.isEmpty == true }, "the library takes every one, and asks for no action")
}

// MARK: 1b. the Mac taken to another time zone
var tokyo = Calendar(identifier: .gregorian); tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
do {
    let all = Legacy.all(in: bytes)
    var r = Register()
    _ = r.sync(all, plans: plans, now: now, calendar: berlin)
    let home = r
    check(r.sync(all, plans: plans, now: now.addingTimeInterval(86400), calendar: tokyo).isEmpty && r == home, "the same settings looked at in Tokyo: not a day, a zone, a fact or a review changes")
    check(r.sync(all, plans: plans, now: now.addingTimeInterval(2 * 86400), calendar: berlin).isEmpty && r == home, "…nor back home")
    // what is told there for the first time is still read where the date was typed
    let known = r.sync(all, plans: plans.merging([stranger: paid]) { a, _ in a }, now: now, calendar: tokyo)
    let s = r.purchases[stranger]!
    check(known.map(\.change) == [.classified] && s.current(.nextRenewal)?.value == .text("2027-02-01") && s.current(.nextRenewal)?.zone == "Europe/Berlin" && s.review.isEmpty, "a plan first known there: the date is the day it was typed as, at home (\(s.review))")
    var q = Register()
    _ = q.sync([ending: all[ending]!], plans: [:], now: now, calendar: berlin)
    _ = q.sync([ending: all[ending]!], plans: [ending: paid], now: now, calendar: tokyo)
    check(q.purchases[ending]?.facts.filter { $0.field == .effectiveEnd }.count == 1 && q.purchases[ending]?.current(.effectiveEnd)?.value == .members(["endsOn": "2027-01-01"]) && q.purchases[ending]?.review.isEmpty == true,
          "…a cancelled plan's end too")
    // an edit of something else made there leaves the date alone, also in a register from before its zone was kept
    for kept in [true, false] {
        var t = home
        if !kept { t.purchases[odd]?.dateZone = nil }
        var a = all[odd]!.prefs; a.price = 21
        let added = t.edit(odd, to: a, touched: ["price"], plan: paid, now: now, calendar: tokyo)
        check(added.map(\.field) == [.price] && t.purchases[odd]?.current(.nextRenewal) == home.purchases[odd]?.current(.nextRenewal) && t.purchases[odd]?.review.isEmpty == true, "a price typed in Tokyo moves no day (\(added.map(\.field)))")
        // a date typed there is a day there
        a.renewal = tokyo.date(from: DateComponents(year: 2027, month: 1, day: 16, hour: 12))
        _ = t.edit(odd, to: a, touched: ["renewal"], plan: paid, now: now, calendar: tokyo)
        check(t.purchases[odd]?.current(.nextRenewal)?.value == .text("2027-01-16") && t.purchases[odd]?.current(.nextRenewal)?.zone == "Asia/Tokyo", "…and a day typed in Tokyo is a day in Tokyo")
    }
}

// MARK: 2. raw JSON
do {
    check(RawJSON.parse(Data(#"{"a":[1.10,-2E+3,"x\"}",true,null,{"b":{}}]}"#.utf8)) == .object(["a": .array([.number("1.10"), .number("-2E+3"), .string("x\"}"), .bool(true), .null, .object(["b": .object([:])])])]), "numbers as written, strings unescaped")
    check(RawJSON.parse(Data("{".utf8)) == nil && RawJSON.parse(Data()) == nil && Legacy.all(in: Data("[]".utf8)).isEmpty, "what isn't the prefs' JSON gives nothing")
    check(Register.plain("0") == "0" && Register.plain("1e-3") == "0.001" && Register.plain("007") == "7" && Register.plain("-1") == nil && Register.plain("x") == nil && Register.plain("1e300") == nil, "amounts the register can take, and none it can't")
}

// MARK: 3. wired: the files, the edits and the old form
let suite = "cl-audit-register-\(getpid())"
let defaults = UserDefaults(suiteName: suite)!
func input(_ n: Int, _ name: String, _ plan: Capacity.PlanFacts?) -> Capacity.ProfileInput {
    let ids = acct(n).split(separator: "/").map(String.init)
    return Capacity.ProfileInput(id: "p\(n)", name: name, seat: Seat(account: ids[0], organization: ids[1]), plan: plan)
}
let inputs = [input(1, "Zero", paid), input(2, "Odd", paid), input(4, "Ending", paid), input(9, "Torn", paid)]
func mode(_ u: URL) -> Int { ((try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int) ?? -1 }
func lines(_ s: SubscriptionRegisterStore) -> [[String: Any]] {
    ((try? String(contentsOf: s.journal, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
}
func fresh(_ name: String, _ data: Data? = bytes) -> SubscriptionRegisterStore {
    let f = URL(fileURLWithPath: home + "/billing-" + name)
    try? fm.removeItem(at: f)
    if let data { defaults.set(data, forKey: CapacityPrefsStore.key) } else { defaults.removeObject(forKey: CapacityPrefsStore.key) }
    return SubscriptionRegisterStore(folder: f)
}
@MainActor func billing(_ s: SubscriptionRegisterStore, _ t: Date = now) -> CapacityBilling {
    CapacityBilling(defaults: defaults, calendar: berlin, clock: { t }, gather: { inputs }, register: s)
}
func book(_ s: SubscriptionRegisterStore) -> Register? { if case .register(let r) = s.load() { return r }; return nil }
MainActor.assumeIsolated {
    let s = fresh("a"), b = billing(s)
    b.refresh(force: true)
    check((try? Data(contentsOf: s.folder.appendingPathComponent("before-v1.json"))) == bytes, "the bytes as they were are kept first")
    check(mode(s.folder) == 0o700 && mode(s.file) == 0o600 && mode(s.journal) == 0o600 && mode(s.folder.appendingPathComponent("before-v1.json")) == 0o600, "its folder 0700, its files 0600")
    check(defaults.data(forKey: CapacityPrefsStore.key) == bytes, "the settings themselves aren't touched by taking them over")
    check(book(s)?.purchases.count == 12 && lines(s).filter { $0["change"] as? String == "imported" }.count == 12, "the register and a line in the journal for each")
    let file = try! Data(contentsOf: s.file), journal = try! Data(contentsOf: s.journal)
    b.refresh(force: true); billing(s).refresh(force: true)
    check((try! Data(contentsOf: s.file)) == file && (try! Data(contentsOf: s.journal)) == journal, "looked at again, also by a new start: not a byte changes")

    // the row says what needs a look
    @MainActor func row(_ x: CapacityBilling, _ k: String) -> BillingAccount? { x.source.accounts.first { $0.key == k } }
    check(row(b, torn)?.review?.contains("cancellation was recorded on 3 Dec 2026") == true && row(b, zero)?.review == nil && row(b, zero)?.price == 0 && row(b, zero)?.priceIsDefault == false, "one line in the account's own row (\(row(b, torn)?.review ?? "-"))")

    // an edit: a revision of the person's own, and the old form
    b.apply(odd, .price(25))
    var p = book(s)!.purchases[odd]!
    check(p.current(.price) == Register.Fact(field: .price, value: .members(["amount": "25", "interval": "month"]), origin: .operator, recordedAt: instant(now), revision: 1, zone: nil), "a price typed here is the person's word")
    check(p.last(.price, .legacy)?.value == .members(["amount": "19.989999999999998", "interval": "month"]) && p.pending == nil && p.legacy.price == "25", "the old one is still there, and the old form has the new one")
    check(CapacityPrefsStore.load(defaults).account(odd).price == 25 && CapacityPrefsStore.load(defaults).account(odd).renewal == D(2027, 1, 14) && p.current(.nextRenewal)?.origin == .legacy, "…where an older app reads it; the date beside it keeps its origin")
    check(resolve(p, "cost_projection")["priceOrigin"] as? String == "operator", "the resolver takes the person's word")
    b.apply(odd, .price(0))
    check(book(s)!.purchases[odd]!.current(.price)?.revision == 2 && CapacityPrefsStore.load(defaults).account(odd).price == 0, "0 typed: a price, revision 2")
    b.apply(odd, .price(nil))
    p = book(s)!.purchases[odd]!
    check(p.current(.price) == nil && missing(resolve(p, "cost_projection")).contains("price_unknown") && CapacityPrefsStore.load(defaults).account(odd).price == nil, "cleared: taken back, and the old setting doesn't come through again behind it")
    check(p.facts.filter { $0.field == .price }.count == 5, "…with every statement still in its history")

    // cancelled, and on again
    b.apply(zero, .cancelled(true)); b.apply(zero, .date(D(2027, 3, 1)))
    p = book(s)!.purchases[zero]!
    check(p.current(.renewal)?.value == .text("will_not_renew") && p.current(.cancellationRequested)?.value == .text(instant(now)) && p.current(.effectiveEnd)?.value == .members(["endsOn": "2027-03-01"]), "switched off with an end: recorded with its moment")
    check(resolve(p, "coverage")["projectedCoverage"] as? String == "covered" && row(b, zero)?.kind == .ends, "…and covered until then")
    b.apply(zero, .cancelled(false))
    p = book(s)!.purchases[zero]!
    check(p.current(.renewal) == nil && p.current(.cancellationRequested) == nil && p.current(.effectiveEnd) == nil && p.current(.nextRenewal)?.value == .text("2027-03-01"), "switched on again: the cancellation is taken back, not turned into a promise to renew")
    b.apply(zero, .counted(false))
    p = book(s)!.purchases[zero]!
    check(!p.countsInCapacity && CapacityPrefsStore.load(defaults).account(zero).excluded && p.current(.price)?.value == .members(["amount": "0", "interval": "month"]), "left out of Capacity: a policy; the price and the plan as they were")
    let journalNow = lines(s)
    check(journalNow.contains { $0["change"] as? String == "edit" } && journalNow.contains { $0["change"] as? String == "projected" } && !journalNow.contains { "\($0)".contains(acct(1).prefix(36)) }, "each change is in the journal, under no account's id")

    // an older app's edit, taken in once
    let stale = billing(s)
    var q = CapacityPrefsStore.load(defaults)
    q.update(ending) { $0.price = 42 }
    CapacityPrefsStore.save(q, to: defaults)
    stale.refresh(force: true)
    p = book(s)!.purchases[ending]!
    check(p.current(.price)?.value == .members(["amount": "42", "interval": "month"]) && p.state == "ok" && lines(s).filter { $0["change"] as? String == "outside" }.count == 1, "an edit made by an older app is taken in")
    let settled = try! Data(contentsOf: s.file)
    stale.refresh(force: true); billing(s).refresh(force: true)
    check((try! Data(contentsOf: s.file)) == settled, "…once")
    check(CapacityPrefsStore.load(defaults).account(ending).price == 42, "…and never written over by an older copy")
}

// MARK: 4. stopped half way, both sides changed, files that aren't ours to write
MainActor.assumeIsolated {
    // the register had the edit, the old form not yet
    let s = fresh("b")
    billing(s).refresh(force: true)
    var r = book(s)!
    _ = r.edit(odd, to: { var a = CapacityPrefsStore.load(defaults).account(odd); a.price = 30; return a }(), touched: ["price"], plan: paid, now: now, calendar: berlin)
    check(r.purchases[odd]?.pending?.price == "30" && s.save(r), "an edit written, and the program gone before the old form had it")
    let b = billing(s)
    b.refresh(force: true)
    check(CapacityPrefsStore.load(defaults).account(odd).price == 30 && book(s)?.purchases[odd]?.pending == nil && book(s)?.purchases[odd]?.legacy.price == "30", "the next start finishes it")

    // …and meanwhile an older app changed the same price, and a date of its own
    r = book(s)!
    _ = r.edit(odd, to: { var a = CapacityPrefsStore.load(defaults).account(odd); a.price = 31; return a }(), touched: ["price"], plan: paid, now: now, calendar: berlin)
    check(s.save(r), "another one")
    var q = CapacityPrefsStore.load(defaults)
    q.update(odd) { $0.price = 99; $0.renewal = D(2027, 1, 20) }
    CapacityPrefsStore.save(q, to: defaults)
    let c = billing(s)
    c.refresh(force: true)
    var p = book(s)!.purchases[odd]!
    check(p.state == "needs_review" && p.review == [.init(code: .conflict, field: "price", kept: "31", found: "99")], "both changed the price: for review, with both values (\(p.review))")
    check(p.current(.nextRenewal)?.value == .text("2027-01-20") && CapacityPrefsStore.load(defaults).account(odd).price == 31 && CapacityPrefsStore.load(defaults).account(odd).renewal == D(2027, 1, 20), "what only one of them changed is taken")
    check(c.source.accounts.first { $0.key == odd }?.review?.contains("two places") == true, "the row says so")
    c.apply(odd, .price(31))
    p = book(s)!.purchases[odd]!
    check(p.state == "ok" && c.source.accounts.first { $0.key == odd }?.review == nil, "typed again, the same value too: settled")

    // a newer version's register, and a folder that can't be written
    let n = fresh("c")
    try! fm.createDirectory(at: n.folder, withIntermediateDirectories: true)
    let newer = Data(#"{"registerVersion":2,"purchases":{}}"#.utf8)
    try! newer.write(to: n.file)
    let d = billing(n)
    d.refresh(force: true); d.apply(odd, .price(7))
    check((try! Data(contentsOf: n.file)) == newer && (try! fm.contentsOfDirectory(atPath: n.folder.path)) == ["register.json"], "a newer version's register is left exactly as it is")
    check(CapacityPrefsStore.load(defaults).account(odd).price == 7 && d.source.accounts.first { $0.key == odd }?.price == 7, "…and billing works as it always did")
    let w = fresh("d")
    try! Data("a file".utf8).write(to: w.folder)
    let e = billing(w)
    e.refresh(force: true); e.apply(odd, .price(8))
    check(CapacityPrefsStore.load(defaults).account(odd).price == 8 && e.registerForChecks == nil, "no copy of the old bytes can be kept: nothing is taken over, and the edit still counts")
    try! fm.removeItem(at: w.folder)
    e.refresh(force: true)
    check(book(w)?.purchases[odd]?.current(.price)?.value == .members(["amount": "8", "interval": "month"]) && (try? Data(contentsOf: w.folder.appendingPathComponent("before-v1.json"))) == defaults.data(forKey: CapacityPrefsStore.key),
          "…and once it can, it is")

    // an edit beside a value the app can't read: the old form drops that value as it is saved, and the edit is settled all the same
    let u = fresh("f")
    let f = billing(u)
    f.refresh(force: true); f.apply(broken, .counted(true))
    p = book(u)!.purchases[broken]!
    check(p.pending == nil && p.countsInCapacity && !p.legacy.excluded && CapacityPrefsStore.load(defaults).account(broken).excluded == false, "the account with a broken price counted again: in the old form, nothing left waiting")
    check(p.review.map(\.code) == [.unreadable] && p.review.first?.found == "twenty", "…and the broken price is still for a look, as it was written")
    let still = try! Data(contentsOf: u.file)
    f.refresh(force: true); billing(u).refresh(force: true)
    check((try! Data(contentsOf: u.file)) == still && !lines(u).contains { $0["change"] as? String == "outside" } && lines(u).filter { $0["change"] as? String == "projected" }.count == 1,
          "…looked at again: nothing is taken for an edit made elsewhere")
    f.apply(broken, .price(20))
    p = book(u)!.purchases[broken]!
    check(p.pending == nil && p.state == "ok" && p.legacy.unreadable == nil && p.current(.price)?.value == .members(["amount": "20", "interval": "month"]), "a price typed for it: read, and over")

    // the Mac in another time zone: not a byte changes
    let v = fresh("g")
    billing(v).refresh(force: true)
    let berlinFile = try! Data(contentsOf: v.file), berlinJournal = try! Data(contentsOf: v.journal)
    CapacityBilling(defaults: defaults, calendar: tokyo, clock: { now }, gather: { inputs }, register: v).refresh(force: true)
    check((try! Data(contentsOf: v.file)) == berlinFile && (try! Data(contentsOf: v.journal)) == berlinJournal, "the register opened in Tokyo: not a byte changes")

    // the journal, put away by month: a register used from October to January, with every line there at the end, in order
    let j = fresh("journal")
    func said(_ d: Data) -> [[String: Any]] { d.split(separator: 0x0A).compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    var written = Data()
    /// The journal's lines since the last look, as they were written.
    func take() { written += (try? Data(contentsOf: j.journal)) ?? Data() }
    billing(j, D(2026, 10, 5)).refresh(force: true); billing(j, D(2026, 10, 20)).apply(odd, .price(11)); billing(j, D(2026, 11, 3)).apply(odd, .price(12))
    take()
    check(try! j.history() == written && !fm.fileExists(atPath: j.folder.path + "/archive"), "no month put away yet: the history is the journal, and nothing is made for it")
    check(j.rotate(now: D(2026, 12, 1)) == .settling && j.rotate(now: D(2026, 12, 1, 12, 5)) == .done && !fm.fileExists(atPath: j.journal.path), "in December, October and November are put away, and the closed journal goes once nobody can write to it")
    let packed = j.folder.appendingPathComponent("archive")
    check((try! j.rotation.months()) == ["2026-10", "2026-11"] && ["2026-10", "2026-11"].allSatisfy { mode(packed.appendingPathComponent("\($0).jsonl.lzfse")) == 0o600 } && mode(packed) == 0o700, "…each month an archive of its own, the owner's only")
    check(try! j.history() == written, "every line is read back from the archives, byte for byte")
    let before = book(j)!
    billing(j, D(2026, 12, 2)).apply(odd, .price(13))
    let late = try! Data(contentsOf: j.journal); written += late
    check(!late.isEmpty && mode(j.journal) == 0o600 && (try! j.history()) == written && book(j)!.revision > before.revision, "an edit after that begins a new journal, and the history goes on through both")
    let prices = said(try! j.history()).flatMap { ($0["facts"] as? [[String: Any]]) ?? [] }.filter { $0["field"] as? String == "price" && $0["origin"] as? String == "operator" }.compactMap { ($0["value"] as? [String: Any])?["amount"] as? String }
    check(prices == ["11", "12", "13"], "…October's price to December's, in order (\(prices))")
    check(j.rotate(now: D(2026, 12, 3)) == .notDue && (try! Data(contentsOf: j.journal)) == late, "nothing due: not a byte changes")
    // it stays bounded whoever writes it
    let id = Register.purchaseID(odd), many = Register.Fact(field: .price, value: .text(String(repeating: "7", count: 60_000)), origin: .operator, recordedAt: instant(now), revision: 1, zone: nil)
    for i in 0..<90 { j.note("edit", revision: 1000 + i, purchase: id, facts: [many], at: D(2026, 12, 4)) }
    let left = ((try? fm.attributesOfItem(atPath: j.journal.path))?[.size] as? Int) ?? 0, all = said(try! j.history())
    check(left < 4 << 20 && all.filter { ($0["revision"] as? Int ?? 0) >= 1000 }.compactMap { $0["revision"] as? Int } == Array(1000..<1090) && (try! j.history()).starts(with: written),
          "5 MB more in one month: the journal is closed as it passes 4 MB (\(left >> 10) KB left), no line lost")
    // an archive that can't be read is an error, never a shorter history; a newer version's register is left alone
    try! Data("junk".utf8).write(to: packed.appendingPathComponent("2026-10.jsonl.lzfse"))
    check((try? j.history()) == nil, "a damaged month: no history, rather than one with a gap")
    let k = fresh("newer"); k.note("edit", revision: 1, purchase: id, facts: [], at: D(2026, 10, 5))
    try! Data(#"{"registerVersion":9}"#.utf8).write(to: k.file)
    check(k.rotate(now: D(2026, 12, 1)) == nil && fm.fileExists(atPath: k.journal.path) && !fm.fileExists(atPath: k.folder.path + "/archive"), "beside a newer version's register nothing is put away")

    // nothing said about any account: no files at all
    let none = fresh("e", nil)
    billing(none).refresh(force: true)
    check(!fm.fileExists(atPath: none.file.path), "no billing settings: no register")
    check(off { CapacityBilling.disputed(book(s)!, payments: [:], now: now) }.isEmpty, "the resolver finds nothing in dispute in it")
}
defaults.removePersistentDomain(forName: suite)

print(failed == 0 ? "register: \(passed) checks passed" : "register: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
