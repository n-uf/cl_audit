// The code cl_audit took back from cl_kit in 26.11.10 (the kit keeps only what both apps share), with its checks, moved from
// cl_kit's Checks/core and Checks/auth (v26.11.9): the account book and the tidy of the profiles' standby lists
// (StandbyTidy.apply), Anthropic's usage replies (UsageParser), the status record shown past the hour, the reader as a state
// machine (events in, actions out: the sign-in read, expired, rejected, busy, a held reading, the account lookup, the folder
// signed in to another account mid-read, the one other-account rule, renewals), the status record with its codec and the
// small picture (StatusFace), finding accounts on this Mac (each source on a throwaway home with sample records; an
// organisation's name and type each from its own first record), the Keychain item read with a fake `security` and its
// runner's timeout with harmless stand-ins, cl_audit's reading rule (the endpoint's percents replace the numbers), the short
// ask's seat text (AccountKey's, as it was), AccountBook.sane against the kit's decoder, and the "Blur addresses"
// setting in a prefs domain (AddressDefaultsStore over a dictionary, from cl_kit's Checks/addressprivacy).
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/reader/home (Checks/run.sh sets and guards it). Fake data
// only: example.com addresses, zero-pattern ids, made-up tokens. Nothing reads the real Keychain, runs claude or opens
// Terminal: the tools every section starts from stop the run if called.
import AddressPrivacy
import AgentUsageDirect
import AppKit
@testable import audit_ui
import ClaudeHooks
import CLUI
import Foundation
import ProfileCore
@testable import ClaudeAuth
@testable import UsageDockChecks

typealias PlanFacts = UsageDockChecks.PlanFacts      // (the app's own, not the one of the same name in AgentUsageDirect)

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/reader/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
func uuid(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", n) }
func spin(_ s: TimeInterval = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
let fm = FileManager.default
func mkdir(_ p: String) { try? fm.createDirectory(atPath: p, withIntermediateDirectories: true) }
func write(_ p: String, _ s: String) { try? Data(s.utf8).write(to: URL(fileURLWithPath: p)) }
func record(_ p: String, email: String?, account: String?, org: String?, orgName: String? = nil, plan: String? = nil) {
    var o: [String: Any] = [:]
    if let email { o["emailAddress"] = email }
    if let account { o["accountUuid"] = account }
    if let org { o["organizationUuid"] = org }
    if let orgName { o["organizationName"] = orgName }
    if let plan { o["planDisplayName"] = plan }
    let j: [String: Any] = email == nil && account == nil ? ["projects": [:]] : ["oauthAccount": o, "projects": [:]]
    try? JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: p))
}
/// The tools every section starts from: a Keychain tool, a runner and a Terminal that stop the run if called, so nothing
/// real is touched unless a section passes its own fake.
var fakes = AuthTools(stored: StoredCredential(KeychainSignInReader(tool: { _ in fatalError("the real Keychain tool was asked") })),
                      run: { _ in fatalError("a real claude run was asked") },
                      openTerminal: { _ in fatalError("Terminal was asked") },
                      mayLaunch: { _, f in f.isReady }, readRecord: { RecordFile.oauthAccount($0) },
                      environment: { [:] }, userName: "ann")
func bobWord() -> SignedInAccount { SignedInAccount(email: "bob@example.com", organizationName: "Example Org", origin: .process) }
/// Every directory under the home folder now (to see that nothing here made one).
func dirs() -> Set<String> {
    var out = Set<String>()
    let e = fm.enumerator(atPath: home)
    while let p = e?.nextObject() as? String {
        var d: ObjCBool = false
        if fm.fileExists(atPath: home + "/" + p, isDirectory: &d), d.boolValue { out.insert(p) }
    }
    return out
}
/// The "Blur addresses" setting's domain as a dictionary.
final class Prefs: AddressPrefs {
    var d: [String: Bool] = [:]
    func addressBool(_ key: String) -> Bool? { d[key] }
    func setAddressBool(_ value: Bool, _ key: String) { d[key] = value }
    func removeAddressKey(_ key: String) { d[key] = nil }
}

// The one check that needs notices between programs. The guard keeps every suite from them but this check, which run.sh
// starts in a process of its own (--notice-only) that does nothing else (Checks/guard/exceptions.sh).
func checkChangeNote() {
    let note = "local.check.reader.addresses.changed.\(UUID().uuidString)"
    let p = Prefs()
    let store = AddressDefaultsStore(key: "showEmails", valueMeansShown: true, legacyKey: "blurEmails", changeNote: note, prefs: p)
    let reader = AddressPrivacy(blur: true)
    p.d["showEmails"] = true
    store.observe(reader)
    let shown = !reader.blur
    p.d["showEmails"] = false
    DistributedNotificationCenter.default().postNotificationName(Notification.Name(note), object: nil, userInfo: nil, deliverImmediately: true)
    let until = Date().addingTimeInterval(4)
    while reader.blur == false, Date() < until { spin(0.05) }
    check(shown && reader.blur, "prefs: the change note reloads it (a distributed notification, as from another process)")
}
if CommandLine.arguments.contains("--notice-only") {
    checkChangeNote()
    print("reader checks, the notice apart: \(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}


// ============ the account book and the tidy standby lists (StandbyTidy.apply) ============
do {
    let now = t0
    func sb(_ n: Int, seat: Bool = true, week: Double? = nil, resets: Date? = nil, used: TimeInterval? = nil) -> StandbyAccount {
        StandbyAccount(email: "s\(n)@example.com", seat: seat ? Seat(account: uuid(10 + n), organization: uuid(60 + n)) : nil,
                       addedAt: now, id: "k\(n)", lastInUse: used.map { now.addingTimeInterval(-$0) }, lastWeek: week, lastWeekResets: resets)
    }
    let full = sb(1, week: 100, resets: now.addingTimeInterval(3600))
    let light = sb(2, week: 10)
    let heavy = sb(3, week: 70)
    let unread = sb(4)
    let addressOnly = sb(5, seat: false)
    let order = AccountBook.offerOrder([full, addressOnly, unread, heavy, light], now: now).map(\.id)
    check(order == ["k2", "k3", "k4", "k1", "k5"], "the offer order: least used, then unread, full last, address-only at the end: \(order)")
    check(AccountBook.best([full, addressOnly, unread, heavy, light], now: now)?.id == "k2", "the best: the least used with a seat and room")
    check(AccountBook.best([addressOnly], now: now) == nil, "an account remembered by its address only is never the one offered")
    check(AccountBook.best([full, addressOnly], now: now) == nil, "full and address-only: nothing to offer")
    let reset = sb(6, week: 100, resets: now.addingTimeInterval(-60))
    check(!reset.knownFull(now: now) && AccountBook.best([full, reset], now: now)?.id == "k6", "a full week that started again isn't full")
    // another pick beside best: the one seen in use most recently (with a seat), whatever its numbers
    let recentFull = sb(8, week: 100, resets: now.addingTimeInterval(3600), used: 60)
    check(AccountBook.mostRecent([light, recentFull, sb(9, seat: false, used: 10), sb(10, used: 600)])?.id == "k8"
          && AccountBook.mostRecent([unread, addressOnly]) == nil, "mostRecent: seen in use most recently, full or not; never address-only")
    check(AccountBook.ago(now.addingTimeInterval(-90), now: now) == "1 min ago" && AccountBook.ago(now.addingTimeInterval(-3 * 86400), now: now) == "3 days ago"
          && AccountBook.ago(.distantPast, now: now).hasSuffix("weeks ago"), "how long ago, never a trap")
    // the tidy list: within one profile, one entry per seat, never the profile's own account in use
    struct P: StandbyHolder { var seat: Seat?; var name: String; var standby: [StandbyAccount]; var accountNote: AccountNote? }
    var dup = light; dup.id = "kd"; dup.seat?.account = uuid(12).uppercased(); dup.lastInUse = now
    let inUseElsewhere = sb(7)
    var ownInUse = sb(11); ownInUse.seat = Seat(account: uuid(1).uppercased(), organization: uuid(51))
    let profiles = [P(seat: Seat(account: uuid(1), organization: uuid(51)), name: "Main", standby: [light, dup, inUseElsewhere, ownInUse],
                      accountNote: nil),
                    P(seat: Seat(account: uuid(17), organization: uuid(67)), name: "Work", standby: [], accountNote: nil)]
    let tidy = StandbyTidy.apply(profiles, now: now)
    check(tidy.changed && tidy.accounts[0].standby.map(\.id) == ["k2", "k7"] && tidy.accounts[0].accountNote?.kind == .tidied
          && tidy.accounts[0].standby[0].lastInUse == now && tidy.accounts[1].accountNote == nil,
          "tidied: one seat twice (any case) is one entry with the newest last use, the profile's own account in use goes")
    check(tidy.accounts[0].standby.contains { $0.id == "k7" },
          "a seat in use in Work stands by in Main: a seat may belong to several profiles, only twice in one is tidied")
    check(!StandbyTidy.apply([P(seat: nil, name: "x", standby: [light, heavy], accountNote: nil)], now: now).changed, "a tidy list stays as it is")
    func merged(_ a: StandbyAccount, _ b: StandbyAccount, own: Seat? = nil, orgs: [String: String] = [:]) -> [StandbyAccount] {
        StandbyTidy.apply([P(seat: own, name: "x", standby: [a, b], accountNote: nil)], recordOrgs: { orgs }, now: now).accounts[0].standby
    }
    func entry(_ id: String, org: String?, used: TimeInterval) -> StandbyAccount {
        StandbyAccount(email: "m@example.com", seat: Seat(account: uuid(40), organization: org, email: "m@example.com"), id: id,
                       lastInUse: now.addingTimeInterval(-used))
    }
    // a personal plan and a Team seat on one account id: two seats, both stay
    let withOrgOld = entry("a", org: uuid(41), used: 600), noOrgNew = entry("b", org: nil, used: 60), emptyOrgNew = entry("c", org: "", used: 60)
    let otherOrg = entry("d", org: uuid(42), used: 60)
    check(merged(withOrgOld, otherOrg).map(\.id) == ["a", "d"], "one account id in two organisations: two seats, both kept")
    check(merged(withOrgOld, otherOrg, own: Seat(account: uuid(40), organization: uuid(42))).map(\.id) == ["a"],
          "the other seat of the account in use stands by; the seat in use itself doesn't")
    // an entry whose organisation isn't known joins the account's one seat here, never swapping the known one for none
    check(merged(withOrgOld, noOrgNew).map(\.seat?.organization) == [uuid(41)] && merged(withOrgOld, emptyOrgNew).map(\.seat?.organization) == [uuid(41)]
          && merged(noOrgNew, withOrgOld).map(\.seat?.organization) == [uuid(41)] && merged(noOrgNew, withOrgOld).first?.lastInUse == noOrgNew.lastInUse,
          "a seat not known joins the one known seat (nil or \"\"), keeping the known organisation and the newest last use")
    let three = StandbyTidy.apply([P(seat: nil, name: "x", standby: [withOrgOld, otherOrg, noOrgNew], accountNote: nil)], now: now).accounts[0].standby
    check(three.map(\.id) == ["a", "d", "b"], "with two seats and no record to say which, a seat not known stays apart")
    let hinted = StandbyTidy.apply([P(seat: nil, name: "x", standby: [withOrgOld, otherOrg, noOrgNew], accountNote: nil)],
                                   recordOrgs: { [uuid(40): uuid(42).uppercased()] }, now: now).accounts[0].standby
    check(hinted.map(\.id) == ["a", "d"] && hinted[1].lastInUse == noOrgNew.lastInUse, "...and joins the seat its record names")
    // the records are read once for the whole run, however many profiles need them (the tidy goes through merge per profile)
    var reads = 0
    let needy = (0..<3).map { P(seat: nil, name: "p\($0)", standby: [withOrgOld, otherOrg, noOrgNew], accountNote: nil) }
    let all = StandbyTidy.apply(needy, recordOrgs: { reads += 1; return [uuid(40): uuid(42)] }, now: now).accounts
    check(reads == 1 && all.allSatisfy { $0.standby.map(\.id) == ["a", "d"] },
          "recordOrgs read once for three profiles that each need it (\(reads) reads), each tidied the same")
    check(merged(noOrgNew, emptyOrgNew).count == 1 && merged(noOrgNew, otherOrg, own: Seat(account: uuid(40))).map(\.id) == ["d"],
          "two not known are one; the account in use with no organisation drops only its id's entries not known either, never a known seat")
    check(merged(otherOrg, noOrgNew, own: Seat(account: uuid(40), organization: "")).map(\.id) == ["d"],
          "...the same with an empty organisation; a known seat of its id (the Team seat) stands by")
    // one not known joining a known one: the known seat's own plan and week stay, only a newer last use is taken
    var known = entry("k", org: uuid(41), used: 600); known.plan = "Team"; known.lastWeek = 40; known.lastWeekResets = now
    var unknownNewer = entry("u", org: nil, used: 60); unknownNewer.plan = "Max"; unknownNewer.lastWeek = 90; unknownNewer.lastWeekResets = nil
    for pair in [(known, unknownNewer), (unknownNewer, known)] {
        let one = merged(pair.0, pair.1)
        check(one.count == 1 && one[0].seat?.organization == uuid(41) && one[0].plan == "Team" && one[0].lastWeek == 40
              && one[0].lastWeekResets == now && one[0].lastInUse == unknownNewer.lastInUse && one[0].id == pair.0.id,
              "a seat not known joining the known one (\(pair.0.id) first): the known plan and week, the newest last use, the first entry's id")
    }
    // merge(into:): entries joining a profile's list, as the tidy keeps it
    let into = StandbyTidy.merge([noOrgNew, otherOrg, withOrgOld, sb(5, seat: false)], into: [withOrgOld],
                                 inUse: Seat(account: uuid(40), organization: uuid(42)))
    check(into.map(\.id) == ["a", "b", "k5"],
          "merge: the list's entries first, each seat once, never the account in use; a seat not known with two seats here stays apart (\(into.map(\.id)))")
    struct Q: StandbyHolder { var seat: Seat?; var name: String; var standby: [StandbyAccount]; var accountNote: AccountNote? }
    check(!StandbyTidy.apply([Q(seat: Seat(account: uuid(40), organization: uuid(42)), name: "x", standby: into, accountNote: nil)], now: now).changed,
          "...so the next tidy changes nothing")
}

// ============ Anthropic's usage replies (UsageParser) ============
do {
    let reply = #"{"five_hour":{"utilization":7,"resets_at":"2099-01-01T00:00:00.000Z"},"seven_day":{"utilization":64,"resets_at":1800000000},"#
        + #""limits":[{"kind":"weekly_scoped","percent":40,"resets_at":"2099-01-02T00:00:00Z","scope":{"model":{"display_name":"Fable"}}},{"kind":"session"}],"#
        + #""spend":{"enabled":true,"used":{"amount_minor":420,"currency":"USD","exponent":2},"limit":{"amount_minor":5000}}}"#
    let u = UsageParser.fromAPI(Data(reply.utf8), now: t0, source: "test source")
    check(u?.fiveHour == 7 && u?.weekly == 64 && u?.weeklyResets == Date(timeIntervalSince1970: 1_800_000_000) && u?.fetchedAt == t0
          && u?.source == "test source" && u?.noFiveHour == false, "the usage reply: both limits, a numeric reset, the caller's source name")
    check(u?.scoped == [ScopedLimit(name: "Fable", percent: 40, resets: UsageParser.date("2099-01-02T00:00:00Z"))], "a model's own weekly limit")
    check(u?.credits?.used == 4.2 && u?.credits?.cap == 50 && u?.credits?.enabled == true, "usage credits (spend)")

    // the Credits bar from sample replies (the probe's shapes, 2026-11-29): off, on with a cap at 64% / 85% / reached, on
    // without a cap, and extra_usage alone
    func credits(_ tail: String) -> Credits? {
        UsageParser.fromAPI(Data((#"{"seven_day":{"utilization":10},"# + tail + "}").utf8), now: t0, source: "t")?.credits
    }
    func money(_ minor: Int) -> String { #"{"amount_minor":\#(minor),"currency":"USD","exponent":2}"# }
    let offReply = credits(#""spend":{"enabled":false,"limit":null,"cap":null,"used":null,"percent":null,"severity":null,"balance":null,"auto_reload":null,"disabled_reason":null,"can_toggle":true},"#
                           + #""extra_usage":{"is_enabled":false,"monthly_limit":null,"used_credits":null,"utilization":null,"currency":null,"decimal_places":null,"spend_limit_reached":false,"disabled_reason":null}"#)
    check(offReply != nil && offReply?.enabled == false && offReply?.bar == nil, "credits off (today's reply): no Credits bar")
    let b64 = credits(#""spend":{"enabled":true,"used":\#(money(640)),"limit":\#(money(1000))}"#)?.bar
    check(b64 == CreditsBar(value: "$6.40 of $10", percent: 64, level: .green, period: "this month"), "on, a cap, 64%: $6.40 of $10, the bar at 64: \(String(describing: b64))")
    let b85 = credits(#""spend":{"enabled":true,"used":\#(money(850)),"limit":\#(money(1000))}"#)?.bar
    check(b85?.value == "$8.50 of $10" && b85?.percent == 85 && b85?.level == .amber, "on, a cap, 85%: amber")
    let b80 = credits(#""spend":{"enabled":true,"used":\#(money(800)),"cap":\#(money(1000))}"#)?.bar
    check(b80?.level == .amber && b80?.value == "$8 of $10", "80% of the cap (the cap under `cap`): amber from there; whole dollars without cents")
    let reached = credits(#""spend":{"enabled":true,"used":\#(money(1000)),"limit":\#(money(1000))},"extra_usage":{"is_enabled":true,"spend_limit_reached":true}"#)
    check(reached?.out == true && reached?.bar?.level == .crimson && reached?.bar?.percent == 100 && reached?.bar?.value == "$10 of $10",
          "on, the cap reached (spend_limit_reached): crimson, the bar full")
    let outLow = credits(#""spend":{"enabled":false,"disabled_reason":"out_of_credits","used":\#(money(300)),"limit":\#(money(1000))}"#)?.bar
    check(outLow?.level == .crimson && outLow?.percent == 30, "out of credits under the cap: still shown, crimson")
    let noCap = credits(#""spend":{"enabled":true,"used":\#(money(640)),"limit":null}"#)?.bar
    check(noCap == CreditsBar(value: "$6.40 this month", percent: nil, level: .green, period: nil), "on, no cap: no bar, \"$6.40 this month\"")
    let bare = credits(#""spend":{"enabled":true}"#)?.bar
    check(bare?.value == "On" && bare?.percent == nil, "on with no amounts at all: \"On\", no number made up")
    // extra_usage alone (no spend): its amounts in units of 10^-decimal_places, only where that is given
    let extra = credits(#""extra_usage":{"is_enabled":true,"monthly_limit":1000,"used_credits":640,"decimal_places":2,"currency":"USD","spend_limit_reached":false}"#)
    check(extra?.used == 6.4 && extra?.cap == 10 && extra?.bar?.value == "$6.40 of $10" && extra?.bar?.level == .green,
          "extra_usage alone: used_credits and monthly_limit by decimal_places")
    let extraNoUnit = credits(#""extra_usage":{"is_enabled":true,"monthly_limit":1000,"used_credits":640}"#)
    check(extraNoUnit?.used == nil && extraNoUnit?.cap == nil && extraNoUnit?.bar?.value == "On", "extra_usage without decimal_places: no amounts taken")
    let extraOdd = credits(#""extra_usage":{"is_enabled":true,"monthly_limit":1000,"used_credits":640,"decimal_places":2.5,"currency":"USD"}"#)
    check(extraOdd?.used == nil && extraOdd?.cap == nil, "extra_usage with a fractional decimal_places: no amounts")
    let extraBool = credits(#""extra_usage":{"is_enabled":true,"monthly_limit":true,"used_credits":-5,"decimal_places":2,"currency":"USD"}"#)
    check(extraBool?.used == nil && extraBool?.cap == nil, "extra_usage's amounts as a boolean or below zero: none")
    let extraNoCode = credits(#""extra_usage":{"is_enabled":true,"monthly_limit":1000,"used_credits":640,"decimal_places":2}"#)
    check(extraNoCode?.used == nil && extraNoCode?.bar?.value == "On", "extra_usage without a currency: no amounts, \"On\" (no $ guessed)")
    let both = credits(#""spend":{"enabled":true,"used":\#(money(200)),"limit":\#(money(500))},"extra_usage":{"is_enabled":true,"monthly_limit":9999,"used_credits":9999,"decimal_places":2,"currency":"USD"}"#)
    check(both?.used == 2 && both?.cap == 5, "spend's money first: extra_usage's amounts only when spend gives none")
    // each amount on its own: spend's cap with no amount spent takes extra_usage's used_credits, in the same currency only
    let half = credits(#""spend":{"enabled":true,"used":null,"limit":\#(money(1000))},"extra_usage":{"is_enabled":true,"used_credits":640,"decimal_places":2,"currency":"USD"}"#)
    check(half?.used == 6.4 && half?.cap == 10 && half?.bar?.value == "$6.40 of $10", "spend.limit, spend.used null, extra_usage.used_credits: $6.40 of $10")
    let halfEuro = credits(#""spend":{"enabled":true,"used":null,"limit":\#(money(1000))},"extra_usage":{"is_enabled":true,"used_credits":640,"decimal_places":2,"currency":"EUR"}"#)
    check(halfEuro?.used == nil && halfEuro?.bar?.value == "Cap $10" && halfEuro?.bar?.percent == nil,
          "the same with extra_usage in another currency: never mixed, the cap alone")
    let emptySpend = credits(#""spend":{},"extra_usage":{"is_enabled":true,"monthly_limit":1000,"used_credits":640,"decimal_places":2,"currency":"USD"}"#)
    check(emptySpend?.enabled == true && emptySpend?.bar?.value == "$6.40 of $10", "spend there but empty: extra_usage's on and amounts")
    let emptyOff = credits(#""spend":{},"extra_usage":{"is_enabled":false}"#)
    check(emptyOff?.bar == nil, "spend empty, extra_usage off: hidden")
    // JPY (no minor digits) and an exponent of 3
    let yen = credits(#""spend":{"enabled":true,"used":{"amount_minor":640,"currency":"JPY","exponent":0},"limit":{"amount_minor":1000,"currency":"JPY","exponent":0}}"#)?.bar
    check(yen?.value == "¥640 of ¥1,000" && yen?.percent == 64, "JPY, exponent 0: ¥640 of ¥1,000: \(yen?.value ?? "")")
    let milli = credits(#""spend":{"enabled":true,"used":{"amount_minor":6400,"currency":"USD","exponent":3},"limit":\#(money(1000))}"#)?.bar
    check(milli?.value == "$6.40 of $10" && milli?.percent == 64, "an exponent of 3: $6.40 of $10")
    var euro = Credits(enabled: true, used: 3.5, cap: 20, currency: "EUR", out: false)
    check(euro.bar?.value == "€3.50 of €20", "another currency: its own sign: \(euro.bar?.value ?? "")")
    euro.enabled = false
    check(euro.bar == nil, "credits turned off: hidden")
    // the edges, from the value alone
    func bar(_ used: Double?, _ cap: Double?, currency: String? = "USD", out: Bool = false) -> CreditsBar? {
        Credits(enabled: true, used: used, cap: cap, currency: currency, out: out).bar
    }
    check(bar(7.99, 10)?.level == .green && bar(8, 10)?.level == .amber, "79.9% green, 80% amber")
    check(bar(9.99, 10)?.level == .amber && bar(10, 10)?.level == .crimson && bar(10, 10)?.percent == 100, "99.9% amber, 100% crimson and full")
    check(bar(12, 10) == CreditsBar(value: "$12 of $10", percent: 100, level: .crimson, period: "this month"), "spent past the cap: crimson, the bar full")
    check(bar(9.996, 10)?.value == "$10 of $10" && bar(9.996, 10)?.level == .crimson,
          "rounded to cents first: $9.996 is $10 of $10, full and crimson (never \"$10.00\" in amber)")
    check(bar(nil, 10) == CreditsBar(value: "Cap $10", percent: nil, level: .green, period: nil), "a cap without the amount spent: \"Cap $10\", no bar, nothing made up")
    check(bar(3, 0) == CreditsBar(value: "Cap $0", percent: nil, level: .crimson, period: nil), "a cap of 0: \"Cap $0\", no bar, no period")
    check(bar(-5, 10)?.value == "Cap $10" && bar(4, -1)?.value == "$4 this month" && bar(-1, -1)?.value == "On" && bar(.nan, .infinity)?.value == "On",
          "a negative or non-finite amount counts as absent")
    check(bar(5, 10, currency: nil)?.value == "On" && bar(5, 10, currency: "dollars")?.value == "On", "no currency code: \"On\", never a guessed $")
    check(bar(nil, nil, out: true) == CreditsBar(value: "Out of credits", percent: nil, level: .crimson, period: nil), "out with no amounts: \"Out of credits\"")
    // the Credits row on the card and the Dock panel (credits sketch round 5): amber from the first cent, spending only with a
    // plan limit full, red past 80% of the cap while spending near it, used up all red
    func row(_ used: Double?, _ cap: Double?, full: Bool, out: Bool = false, enabled: Bool = true) -> CreditsRow? {
        Credits(enabled: enabled, used: used, cap: cap, currency: "USD", out: out).row(limitFull: full)
    }
    check(row(0, 164, full: false) == CreditsRow(state: .nothingSpent, words: "not used this month", amount: "$0", capWords: "of $164", percent: 0, tone: .grey,
                                                  help: "Spent $0 of $164 this month")
          && row(0, 164, full: false)?.wordsTone == .grey && CreditsRow.fill(0, 0) == 0,
          "credits row: $0, grey, \"not used this month\", an empty bar")
    // the exact fill: a partly spent segment fills partly, never rounded up
    let seg = 100.0 / 12
    func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
    check(CreditsRow.fill(0, 0) == 0 && near(CreditsRow.fill(seg / 2, 0), 0.5) && near(CreditsRow.fill(seg / 2, 1), 0)
          && near(CreditsRow.fill(seg, 0), 1) && near(CreditsRow.fill(seg, 1), 0)
          && abs(CreditsRow.fill(seg * 2 - 0.01, 1) - (1 - 0.0012)) < 0.0001 && CreditsRow.fill(seg * 2 - 0.01, 2) == 0,
          "credits row: exact fill: 0, half a segment, one segment, a share just under the 2nd segment's end (its 2nd 99.9% full, the 3rd empty)")
    let sample = row(20.6, 164, full: false)!.percent
    check(CreditsRow.fill(sample, 0) == 1 && abs(CreditsRow.fill(sample, 1) - 0.507) < 0.001 && CreditsRow.fill(sample, 2) == 0
          && (2..<12).allSatisfy { CreditsRow.fill(sample, $0) == 0 } && CreditsRow.fill(150, 11) == 1 && CreditsRow.fill(-5, 0) == 0,
          "credits row: $20.60 of $164 (12.6%) fills 1.5 of 12 segments, the second half full; clamped outside 0–100")
    let cent = row(0.01, 164, full: false)
    check(cent?.state == .spent && cent?.tone == .amber && cent?.amount == "$0.01" && cent?.words == "not in use now" && CreditsRow.fill(cent?.percent, 0) > 0,
          "credits row: amber from the first cent, never green, its first segment a sliver filled: \(String(describing: cent))")
    let earlier = row(20.6, 164, full: false)
    check(earlier?.state == .spent && earlier?.words == "not in use now" && earlier?.wordsTone == .grey && earlier?.lamp == nil
          && earlier?.breathing() == nil && earlier?.panelLine == nil && earlier?.spending == false && earlier?.help == "Spent $20.60 of $164 this month",
          "credits row: spent earlier with no limit full: \"not in use now\" in grey, no lamp, nothing breathing; the help says the month")
    check(row(0, 164, full: false)?.lamp == nil && row(nil, nil, full: false)?.lamp == nil && row(85, 100, full: false)?.lamp == nil
          && row(nil, nil, full: false)?.words == "not in use now" && row(85, 100, full: false)?.words == "not in use now",
          "credits row: no lamp whenever the plan pays (credits on, no limit full): $0 spent, no amount known, past 80% too")
    check(row(6.4, nil, full: false)?.help == "Spent $6.40 this month" && row(nil, 164, full: false)?.help.hasSuffix("this month; what's spent isn't known") == true
          && row(nil, nil, full: false, out: true)?.help == "Out of credits this month"
          && CreditsRowView.help(earlier!).hasPrefix("Spent $20.60 of $164 this month.\n"),
          "credits row: the help always says the month (no cap, no amount, out); the row's help puts it first")
    // the amount's colour follows the share of the cap whatever the state: grey at $0, amber under 80%, red from 80% (in use
    // or not); used up red
    let std = FaceTheme.of(.std), silver = FaceTheme.of(.silver), gone = row(164, 164, full: true, out: true)
    for full in [false, true] {
        let tones = [0, 79.99, 80, 100].map { row($0, 100, full: full)?.tone }
        check(tones == [.grey, .amber, .red, .red],
              "credits row: the amount at $0 / 79.99% / 80% / 100% of the cap \(full ? "in use" : "not in use"): grey, amber, red, red (\(tones))")
    }
    check(row(140, 164, full: false)?.tone == .red && row(140, 164, full: false)?.wordsTone == .grey && row(140, 164, full: false)?.textColor(std) == CreditsRow.color(.red, std)
          && row(6.4, nil, full: false)?.tone == .amber && row(nil, 164, full: false)?.tone == .grey && gone?.tone == .red,
          "credits row: $140 of $164 not in use: the amount red, the words grey; no cap amber; nothing known grey; used up red")
    // not in use: what was spent in slate grey (#8a93a6), solid, no glow, the words grey; in use amber; used up red
    check(earlier?.dimmed == true && earlier?.barTone == .slate && (0..<12).allSatisfy { earlier!.segmentTone($0) == .slate }
          && CreditsRow.color(.slate, std) == .hex(0x8a93a6) && CreditsRow.color(.slate, silver) != CreditsRow.color(.slate, std)
          && CreditsRow.color(earlier!.wordsTone, std) == std.muted
          && row(20.6, 164, full: true)?.barTone == .amber && gone?.barTone == .red && row(0, 164, full: false)?.textColor(std) == std.muted,
          "credits row: not in use the spent part slate grey (a deeper slate on the light faces) and the words grey; in use amber; used up red")
    let paying = row(20.6, 164, full: true)
    check(paying == CreditsRow(state: .spending, words: "in use now", amount: "$20.60", capWords: "of $164", percent: 20.6 / 164 * 100, tone: .amber,
                               help: "Spent $20.60 of $164 this month")
          && paying?.lamp == .amber && paying?.wordsTone == .amber && paying?.breathing()?.index == 1 && paying?.breathing()?.tone == .amber
          && paying?.panelLine?.text == "on credits" && paying?.panelLine?.tone == .amber,
          "credits row: a limit full: \"in use now\" in amber, the amber lamp, the next segment breathing amber, the FULL panel's \"on credits\"")
    // what breathes in use: the partly filled segment itself; exactly on a boundary, the next empty one
    check(paying?.breathing() == CreditsRow.Breath(index: 1, tone: .amber, partial: true)
          && row(25, 300, full: true)?.breathing() == CreditsRow.Breath(index: 1, tone: .amber, partial: false)
          && row(50, 300, full: true)?.breathing() == CreditsRow.Breath(index: 2, tone: .amber, partial: false)
          && row(0, 164, full: true)?.breathing() == CreditsRow.Breath(index: 0, tone: .amber, partial: false)
          && row(85, 100, full: true)?.breathing() == CreditsRow.Breath(index: 10, tone: .red, partial: true)
          && row(20.6, 164, full: false)?.breathing() == nil,
          "credits row: in use the partly filled segment breathes (12.6%: the 2nd; 85%: the 11th, red); on a boundary (1/12, 2/12, $0) the next empty one; not in use nothing")
    check(row(20.6, 164, full: true, enabled: false) == nil && row(5, 10, full: false, enabled: false) == nil, "credits row: credits off: no row")
    // the 80% boundary, only while spending
    let under = row(79.99, 100, full: true), at = row(80, 100, full: true), atNotFull = row(85, 100, full: false)
    check(under?.state == .spending && under?.wordsTone == .amber && at?.state == .nearCap && at?.words == "in use · $20 left" && at?.wordsTone == .red
          && at?.breathing()?.tone == .red,
          "credits row: 79.99% in use (amber words), 80% near the cap (\"in use · $20 left\" in red, the next segment breathing red)")
    check(at.map { r in (0..<12).map { r.segmentTone($0) } } == Array(repeating: CreditsRow.Tone.amber, count: 9) + Array(repeating: .red, count: 3)
          && atNotFull?.state == .spent && atNotFull.map { r in (0..<12).allSatisfy { r.segmentTone($0) == .slate } } == true,
          "credits row: in use near the cap the segments past 80% red; past 80% not in use the bar stays slate grey")
    // used up: the cap reached, or out of credits
    let usedUp = row(164, 164, full: true, out: true)
    check(usedUp?.state == .usedUp && usedUp?.words == "used up this month" && usedUp?.tone == .red && usedUp?.lamp == .red && usedUp?.wordsTone == .red && usedUp?.spending == false
          && usedUp?.breathing() == nil && usedUp?.panelLine?.text == "credits used up" && usedUp?.panelLine?.tone == .red
          && usedUp.map { r in (0..<12).allSatisfy { r.segmentTone($0) == .red } } == true,
          "credits row: used up: all red, a red steady lamp, nothing breathing, the panel's \"credits used up\"")
    check(usedUp?.percent == 100 && row(40, 164, full: true, out: true, enabled: false)?.percent == 100
          && row(40, 164, full: true, out: true, enabled: false)?.amount == "$40" && row(nil, nil, full: true, out: true)?.percent == nil,
          "credits row: used up is all red, the bar full also when out of credits under the cap (the amount still what was spent); no cap, no bar")
    check(CreditsRow.slotSample.spending == false && CreditsRow.slotSample.lamp == nil, "credits row: the slots' hidden sample never breathes")
    check(row(40, 164, full: true, out: true, enabled: false)?.words == "out of credits" && row(9.996, 10, full: true)?.state == .usedUp
          && row(10, 10, full: false)?.state == .usedUp,
          "credits row: out under the cap: \"out of credits\"; rounded to cents first ($9.996 of $10 is used up); the cap reached without a limit full too")
    // no cap, no amount, and the alerts' own rule
    let noCapRow = row(6.4, nil, full: true)
    check(noCapRow?.state == .spending && noCapRow?.percent == nil && noCapRow?.capWords == nil && noCapRow?.amount == "$6.40" && noCapRow?.breathing() == nil,
          "credits row: no cap: the amount alone, no bar, nothing to breathe in")
    check(noCapRow?.tone == .amber && noCapRow?.wordsTone == .amber && noCapRow?.lamp == .amber && noCapRow?.words == "in use now"
          && noCapRow?.panelLine?.text == "on credits" && noCapRow?.barTone == .amber && noCapRow?.help == "Spent $6.40 this month",
          "credits row: no cap while in use: in use in amber (words, amount, lamp, the panel's \"on credits\"), no bar to breathe in")
    // a cap of 0: nothing can be spent, so used up, all red, whatever else
    let zero = row(0, 0, full: true), zeroIdle = row(nil, 0, full: false)
    check(zero?.state == .usedUp && zero?.percent == 100 && zero?.tone == .red && zero?.words == "used up this month" && zero?.amount == "$0"
          && zero?.capWords == "of $0" && zero?.breathing() == nil && zeroIdle?.state == .usedUp && zeroIdle?.lamp == .red,
          "credits row: a cap of $0: used up, all red, nothing breathing, in use or not")
    // old credits: every colour of the row the dimmed old-numbers grey (OldLook), whatever its state
    for r in [row(20.6, 164, full: false), row(20.6, 164, full: true), row(148, 164, full: true), row(164, 164, full: true, out: true)].compactMap({ $0 }) {
        check(r.textColor(std, stale: true) == OldLook.dim(std) && CreditsRow.color(r.wordsTone, std, stale: true) == OldLook.dim(std)
              && CreditsRow.color(r.barTone, std, stale: true) == OldLook.dim(std),
              "credits row: old credits (\(r.state)): the amount, the words and the bar in the old-numbers grey")
    }
    check(row(nil, nil, full: false)?.state == .on && row(nil, nil, full: false)?.amount == "On" && row(nil, 164, full: false)?.amount == "–",
          "credits row: no amount known: \"On\", or \"–\" beside the cap; nothing made up")
    let lately = Credits(enabled: true, used: 5, cap: 10, currency: "USD", out: false, spentAt: t0)
    check(lately.inUse(fiveHour: 10, weekly: 10, now: t0) && lately.row(limitFull: false)?.spending == false,
          "credits row: spent within the hour with no limit full: the alerts' rule still says in use, the row doesn't say spending")
    // old credits: grey (the bar and the value), past the bars' own grey threshold for the read interval
    let grey = bar(6.4, 10)!
    check(grey.color(stale: true) == Painter.grey && grey.color(stale: false) == Painter.green, "old credits: the bar in grey")
    var aged = StatusRecord(state: "ok"); aged.credits = Credits(enabled: true, used: 6.4, cap: 10, currency: "USD", out: false)
    let greyAfter = StatusAges.greyAfter(pollMinutes: 5)
    aged.creditsAt = t0.addingTimeInterval(-greyAfter - 1)
    let oldNow = aged.creditsOld(pollMinutes: 5, now: t0)
    aged.creditsAt = t0.addingTimeInterval(-greyAfter + 60)
    let freshNow = aged.creditsOld(pollMinutes: 5, now: t0)
    aged.creditsAt = nil
    check(oldNow && !freshNow && !aged.creditsOld(pollMinutes: 5, now: t0),
          "credits read past greyAfter are old, within it not, a record without the time not judged")
    var droppedAt = aged; droppedAt.creditsAt = t0; droppedAt.dropNumbers()
    check(droppedAt.credits == nil && droppedAt.creditsAt == nil, "dropping the numbers drops the credits' time too")
    // the status record carries the credits for the Dock panel (decoded tolerantly: an older record has none)
    var rec = StatusRecord(state: "ok"); rec.credits = Credits(enabled: true, used: 6.4, cap: 10, currency: "USD", out: false)
    check(StatusCodec.encode(rec).flatMap(StatusCodec.decode)?.credits?.bar?.value == "$6.40 of $10"
          && StatusCodec.decode(Data(#"{"state":"ok"}"#.utf8)).map { $0.credits == nil } == true,
          "the record's credits round-trip for the Dock panel; an older record has none")
    let ultra = #"{"limits":[{"type":"seven_day","percent":12,"resets_at":"2099-01-01T00:00:00Z","kind":"weekly"}]}"#
    let v = UsageParser.fromAPI(Data(ultra.utf8), source: "test source")
    check(v?.weekly == 12 && v?.fiveHour == nil && v?.noFiveHour == true, "the limits[] variant, a plan with no 5-hour limit (Ultra)")
    check(UsageParser.fromAPI(Data("{}".utf8), source: "t") == nil && UsageParser.fromAPI(Data("nope".utf8), source: "t") == nil, "no limit or not JSON: nothing")
    check(UsageParser.date(1_800_000_000_000) == Date(timeIntervalSince1970: 1_800_000_000) && UsageParser.date("2099-01-01T00:00:00.5Z") != nil,
          "dates: milliseconds, seconds, ISO with a fraction")
    check(UsageParser.percent(["used_percentage": 33]) == 33 && UsageParser.percent([:]) == nil, "the percent under its several names")
    let profile = #"{"account":{"uuid":"x","email_address":"ann@example.com"},"organization":{"name":"o"}}"#
    func who(_ json: String) -> UsageRules.ProfileReply? { UsageParser.profile(Data(json.utf8)) }
    check(who(profile)?.email == "ann@example.com" && who(#"{"a":[{"email":"no-at"}]}"#)?.email == nil,
          "the profile reply's address, wherever it sits")
    check(who(profile)?.accountId == "x" && who(#"{"account":{"uuid":""}}"#)?.accountId == nil && who(#"{"organization":{"uuid":"o"}}"#)?.accountId == nil,
          "the profile reply's account id: account.uuid only (never the organisation's), none when empty")
    check(who(#"{"account":{"uuid":"x"},"organization":{"uuid":"o-1","name":"o"}}"#)?.organizationId == "o-1"
          && who(profile)?.organizationId == nil && who(#"{"organization":{"uuid":""}}"#)?.organizationId == nil
          && who(#"{"account":{"uuid":"a"}}"#)?.organizationId == nil,
          "the profile reply's organisation id: organization.uuid only (never the account's), none when empty or missing")

    // Claude Code's own answer to get_usage (the second channel): its rate_limits are the endpoint's body (made-up numbers)
    func claudeOutput(_ limits: String?, id: String = "u1", subtype: String = "success") -> Data {
        let body = limits.map { #","response":{"session":{},"rate_limits":\#($0)}"# } ?? ""
        return Data(("{\"type\":\"system\",\"subtype\":\"init\"}\nnot json at all\n"
                     + #"{"type":"control_response","response":{"subtype":"\#(subtype)","request_id":"\#(id)"\#(body)}}"# + "\n"
                     + #"{"type":"result"}"# + "\n").utf8)
    }
    let ccFull = claudeOutput(#"{"five_hour":{"utilization":30,"utilization_precise":30.2,"resets_at":"2099-01-01T00:00:00Z"},"seven_day":{"utilization":45,"resets_at":"2099-01-02T00:00:00Z"},"model_scoped":[{"display_name":"Fable","utilization":40,"utilization_precise":40.1,"resets_at":"2099-01-02T00:00:00Z"}],"extra_usage":{"is_enabled":true,"monthly_limit":5000,"used_credits":1250,"decimal_places":2,"currency":"USD"}}"#)
    let ccU = UsageParser.fromClaudeCode(ccFull, id: "u1", now: t0, source: "Claude Code")
    check(ccU?.fiveHour == 30 && ccU?.weekly == 45 && ccU?.fiveHourResets == UsageParser.date("2099-01-01T00:00:00Z")
          && ccU?.source == "Claude Code" && ccU?.fetchedAt == t0 && ccU?.noFiveHour == false,
          "Claude Code's answer: both limits, their resets, the source named, the time of the read")
    check(ccU?.scoped == [ScopedLimit(name: "Fable", percent: 40, resets: UsageParser.date("2099-01-02T00:00:00Z"))],
          "…the model limits from model_scoped")
    check(ccU?.credits == Credits(enabled: true, used: 12.5, cap: 50, currency: "USD", out: false), "…the credits from extra_usage: \(String(describing: ccU?.credits))")
    // an idle five-hour window (no number while limits[] lists a session limit): 0%, no reset; a real number is kept as it is,
    // reset or not; no limits[] at all: no number; limits[] with no session limit (Ultra): no 5-hour limit
    let sessionLimits = #""limits":[{"kind":"session","group":"session","percent":0,"resets_at":null},{"kind":"weekly_all","group":"weekly","percent":12,"resets_at":"2099-01-02T00:00:00Z"}]"#
    let ccIdle = UsageParser.fromClaudeCode(claudeOutput(#"{"five_hour":null,"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"},"# + sessionLimits + "}"),
                                            id: "u1", now: t0, source: "s")
    check(ccIdle?.fiveHour == 0 && ccIdle?.fiveHourResets == nil && ccIdle?.weekly == 12 && ccIdle?.noFiveHour == false && ccIdle?.scoped == [],
          "five_hour null, a session limit listed: an idle window, 0% with no reset")
    let ccNull = UsageParser.fromClaudeCode(claudeOutput(#"{"five_hour":{"utilization":null,"resets_at":null},"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"},"# + sessionLimits + "}"),
                                            id: "u1", now: t0, source: "s")
    check(ccNull?.fiveHour == 0 && ccNull?.fiveHourResets == nil, "a five_hour with no number and no reset: idle, 0%")
    let ccNoReset = UsageParser.fromClaudeCode(claudeOutput(#"{"five_hour":{"utilization":30},"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"},"# + sessionLimits + "}"),
                                               id: "u1", now: t0, source: "s")
    check(ccNoReset?.fiveHour == 30 && ccNoReset?.fiveHourResets == nil, "a real five-hour number with no resets_at: kept, not turned into 0")
    let ccBare = UsageParser.fromClaudeCode(claudeOutput(#"{"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"}}"#), id: "u1", now: t0, source: "s")
    check(ccBare?.fiveHour == nil && ccBare?.weekly == 12 && ccBare?.noFiveHour == false, "no limits[] and no five_hour: the five-hour limit has no number (not 0)")
    let ccEmptyLimits = UsageParser.fromClaudeCode(claudeOutput(#"{"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"},"limits":[]}"#), id: "u1", now: t0, source: "s")
    check(ccEmptyLimits?.fiveHour == nil, "an empty limits[]: no number either")
    let ccUltraNull = UsageParser.fromClaudeCode(claudeOutput(#"{"five_hour":null,"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"},"limits":[{"kind":"weekly_all","group":"weekly","percent":12,"resets_at":"2099-01-02T00:00:00Z"}]}"#),
                                                 id: "u1", now: t0, source: "s")
    check(ccUltraNull?.fiveHour == nil && ccUltraNull?.noFiveHour == true, "five_hour null and no session limit listed (Ultra's real answer): no 5-hour limit")
    let ccUltra = UsageParser.fromClaudeCode(claudeOutput(ultra), id: "u1", now: t0, source: "s")
    check(ccUltra?.weekly == 12 && ccUltra?.fiveHour == nil && ccUltra?.noFiveHour == true, "limits[] with no session limit: no 5-hour limit, as the endpoint's body says")
    let ccLimits = UsageParser.fromClaudeCode(claudeOutput(#"{"five_hour":{"utilization":5,"resets_at":"2099-01-01T00:00:00Z"},"seven_day":{"utilization":6,"resets_at":"2099-01-02T00:00:00Z"},"limits":[{"kind":"weekly_scoped","percent":9,"resets_at":"2099-01-02T00:00:00Z","scope":{"model":{"display_name":"Opus"}}}],"model_scoped":[{"display_name":"Fable","utilization":1}]}"#),
                                              id: "u1", now: t0, source: "s")
    check(ccLimits?.scoped.map(\.name) == ["Opus"], "limits[]'s model limits win over model_scoped")
    // no answer: an error answer, rate_limits null or without numbers, another request's answer, no answer line, junk
    func ccNil(_ d: Data) -> Bool { UsageParser.fromClaudeCode(d, id: "u1", now: t0, source: "s") == nil }
    check(ccNil(claudeOutput(nil, subtype: "error")) && ccNil(claudeOutput("null")) && ccNil(claudeOutput("{}"))
          && ccNil(claudeOutput(#"{"seven_day":{}}"#)) && ccNil(claudeOutput(#"{"seven_day":{"utilization":1}}"#, id: "other"))
          && ccNil(Data()) && ccNil(Data("{\"type\":\"result\"}\n".utf8)) && ccNil(Data("garbage".utf8)),
          "an error answer, rate_limits null or empty, another request's answer, none, junk: no numbers")

    // (how `claude` is run for it is the library's, and what a run gets is looked at in Checks/exchange, 5d)
}

// ============ the status record shown past the hour ============
do {
    let now = t0
    let ahead = now.addingTimeInterval(3600)
    // a status record shown past the hour (dated fulls kept): only its dated full week, nothing else
    var rec = StatusRecord(state: "ok")
    rec.fiveHour = 30; rec.fiveHourResets = ahead; rec.weekly = 100; rec.weeklyResets = now.addingTimeInterval(86400)
    rec.updatedAt = now.addingTimeInterval(-2 * 3600); rec.credits = Credits(enabled: true, used: 1, cap: nil, currency: "USD", out: false)
    let quick = Headline.Ages(freshFor: 5 * 60, hiddenAfter: 3600, datedFullStays: true)   // a caller that keeps dated fulls
    let shownQuick = rec.shown(Headline.of(Headline.Owner(), signedIn: true, readAt: rec.updatedAt, now: now, ages: quick), now: now)
    let shownAudit = rec.shown(Headline.of(Headline.Owner(), signedIn: true, readAt: rec.updatedAt, now: now,
                                           ages: Headline.Ages(freshFor: 360, hiddenAfter: 3600)), now: now)
    check(shownQuick.weekly == 100 && shownQuick.fiveHour == nil && shownQuick.credits == nil && shownAudit.weekly == nil,
          "StatusRecord.shown follows datedFullOnly: only the dated full week past the hour; nothing for a caller without dated fulls")

}

// ============ 9. the reader as a state machine: events in, actions out (no Keychain, no network, no clock) ============
do {
    let mo = Seat(account: uuid(61), organization: uuid(71), email: "mo@example.com")
    let pat = Seat(account: uuid(62), organization: uuid(71), email: "pat@example.com")
    func machine(_ linked: Seat? = mo) -> ReaderMachine {
        ReaderMachine(timing: ReaderMachine.Timing(poll: 300, endpointSource: "endpoint"), linked: linked, firstFetch: t0)
    }
    func use(five: Double? = nil, week: Double? = nil, at: Date, resets: Date? = nil, source: String = "endpoint") -> Usage {
        Usage(fiveHour: five, fiveHourResets: five == nil ? nil : resets ?? at.addingTimeInterval(3600), weekly: week,
              weeklyResets: week == nil ? nil : resets ?? at.addingTimeInterval(86400), fetchedAt: at, source: source)
    }
    func endpoint(_ u: Usage) -> Usage? { u }      // the usage endpoint's answer: its numbers in percent
    func tick(_ m: inout ReaderMachine, _ now: Date, line: Usage? = nil) -> [ReaderMachine.Action] {
        m.handle(.tick(now: now, statusLine: line, folderThere: true))
    }
    func req(_ key: String, _ gen: Int = 0, _ at: Date = t0) -> ReaderMachine.Request { .init(key: key, generation: gen, asked: at) }
    let token = SignInRead.token(key: "k1", expiresAt: t0.addingTimeInterval(8 * 3600), plan: "max")
    func asksClaude(_ actions: [ReaderMachine.Action]) -> Bool {
        actions.contains { if case .askThroughClaude = $0 { return true }; return false }
    }
    /// A direct read's failure, and, when the machine asks Claude Code about it, that ask failing too: the failure as it
    /// applies when the second channel has nothing either.
    func failBoth(_ m: inout ReaderMachine, _ f: ReaderMachine.Failure, asked: Date = t0, now: Date = t0) {
        if asksClaude(m.handle(.usageFailed(f, asked: asked, generation: m.generation, now: now))) {
            _ = m.handle(.usageFailed(.network("Claude Code gave no numbers"), asked: asked, generation: m.generation, now: now))
        }
    }

    // the record keeps the state's description: its words are data
    check("\(FetchState.failed("HTTP 500"))" == #"failed("HTTP 500")"# && "\(FetchState.rateLimited)" == "rateLimited"
          && "\(FetchState.noLogin)" == "noLogin" && "\(FetchState.ok)" == "ok", "FetchState's descriptions are the record's words, unchanged")

    // a first read: the sign-in read (the token stays with the app), then its account looked up and the usage asked
    var m = machine()
    check(tick(&m, t0) == [.readSignIn(generation: 0), .save] && m.inFlight && m.nextFetch == t0.addingTimeInterval(300),
          "the first tick reads the sign-in; the next read in one interval")
    check(m.handle(.signInRead(token, generation: 0, now: t0)) == [.keepSignIn, .lookUp(req("k1")), .fetchUsage(req("k1"))]
          && m.plan == "max" && m.kept == token, "a token: kept (by its key), its account looked up, the usage asked")
    check(tick(&m, t0.addingTimeInterval(10)) == [.save], "while a read is under way, a tick only saves")
    // its answer comes back before its account: held, nothing shown
    check(m.handle(.usageAnswer(endpoint(use(week: 30, at: t0)), key: "k1", asked: t0, generation: 0, now: t0)) == [.save]
          && m.held?.key == "k1" && m.usage == nil && m.state == .ok && m.rewriteDue, "a reading whose account isn't known yet is held, saved as a read")
    var out = m.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: "mo@example.com", now: t0))
    check(m.held == nil && m.usage?.weekly == 30 && m.numbersOwner == "mo@example.com" && out.first.map {
        if case .numbersTaken = $0 { return true }; return false } == true && out.last == .save,
          "its account back: the held reading taken (the app's alerts), then saved")
    // the next read: the token is kept, no Keychain read, no second lookup
    out = tick(&m, t0.addingTimeInterval(301))
    check(out == [.fetchUsage(req("k1", 0, t0.addingTimeInterval(301))), .save], "the next read asks with the kept sign-in, no lookup again: \(out)")
    _ = m.handle(.written)
    check(!m.rewriteDue, "written: no rewrite due")

    // the credits' read time: an endpoint reading that gives them stamps it, a status line carries them on with it kept, an
    // endpoint reading without them drops both
    do {
        var cm = machine()
        _ = tick(&cm, t0); _ = cm.handle(.signInRead(token, generation: 0, now: t0))
        var paid = use(week: 30, at: t0); paid.credits = Credits(enabled: true, used: 6.4, cap: 10, currency: "USD", out: false)
        _ = cm.handle(.usageAnswer(endpoint(paid), key: "k1", asked: t0, generation: 0, now: t0))
        _ = cm.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: "mo@example.com", now: t0))
        check(cm.usage?.credits?.used == 6.4 && cm.creditsAt == t0, "an endpoint reading with credits: their time is the reading's")
        let t1 = t0.addingTimeInterval(60)
        _ = tick(&cm, t1, line: use(week: 35, at: t1, source: "status line"))
        check(cm.usage?.weekly == 35 && cm.usage?.credits?.used == 6.4 && cm.creditsAt == t0,
              "a status line (fresh numbers): the credits carried on with their own, older time")
        let t2 = t0.addingTimeInterval(301)
        _ = tick(&cm, t2)
        _ = cm.handle(.usageAnswer(endpoint(use(week: 36, at: t2)), key: "k1", asked: t2, generation: 0, now: t2))
        check(cm.usage?.weekly == 36 && cm.usage?.credits == nil && cm.creditsAt == nil, "an endpoint reading without credits: none, and no time")
    }

    // no sign-in: noLogin, looked for again in a minute; the folder's record watched (at most every 30 s)
    var none = machine()
    _ = tick(&none, t0)
    check(none.handle(.signInRead(.notFound, generation: 0, now: t0)) == [.keepSignIn, .save] && none.state == .noLogin
          && none.nextFetch == t0.addingTimeInterval(60) && none.watchesSignIn, "no sign-in: noLogin, again in a minute, the record watched")
    check(none.handle(.signInRecordChanged(now: t0.addingTimeInterval(10), floor: 30)) == []
          && none.handle(.signInRecordChanged(now: t0.addingTimeInterval(31), floor: 30)) == [.recordChanged, .tick]
          && none.forceLoginRead && none.needsSignInRead(now: t0.addingTimeInterval(31)), "the record changed: read now, not more often than the floor")
    var denied = machine()
    _ = tick(&denied, t0)
    _ = denied.handle(.signInRead(.denied, generation: 0, now: t0))
    check(denied.state == .denied && denied.nextFetch == t0.addingTimeInterval(300) && !denied.watchesSignIn
          && !denied.needsSignInRead(now: t0.addingTimeInterval(9 * 60)) && denied.needsSignInRead(now: t0.addingTimeInterval(10 * 60)),
          "a refused read: denied, read again only every 10 minutes")

    // an expired sign-in: expired, a renewal considered; the kept one read again only after 10 minutes
    var exp = machine()
    _ = tick(&exp, t0)
    check(exp.handle(.signInRead(.token(key: "k9", expiresAt: t0.addingTimeInterval(-1), plan: nil), generation: 0, now: t0))
          == [.keepSignIn, .save, .considerRenew] && exp.state == .expired && !exp.inFlight, "an expired token: expired, saved, a renewal considered")
    check(tick(&exp, t0.addingTimeInterval(301)) == [.save, .considerRenew, .save] && exp.state == .expired,
          "within 10 minutes: no Keychain read, still expired")
    check(tick(&exp, t0.addingTimeInterval(601))  == [.readSignIn(generation: 0), .save], "10 minutes on: the sign-in read again")
    // Claude Code renews its own sign-in: its status line written after the expired one was read says it works, so the
    // sign-in is read again at once (at most once a minute), not after 10 minutes
    var renewed = machine()
    _ = tick(&renewed, t0)
    _ = renewed.handle(.signInRead(.token(key: "k9", expiresAt: t0.addingTimeInterval(-1), plan: nil), generation: 0, now: t0))
    let early = tick(&renewed, t0.addingTimeInterval(30), line: use(week: 20, at: t0.addingTimeInterval(20), source: "line"))
    check(!early.contains(.readSignIn(generation: 0)) && renewed.state == .expired, "a status line within a minute of the read: not read again yet")
    let later = tick(&renewed, t0.addingTimeInterval(90), line: use(week: 21, at: t0.addingTimeInterval(80), source: "line"))
    check(later.contains(.readSignIn(generation: 0)), "a newer status line a minute on, the sign-in expired: read again now (\(later))")
    _ = renewed.handle(.signInRead(.token(key: "k10", expiresAt: t0.addingTimeInterval(8 * 3600), plan: nil), generation: 0, now: t0.addingTimeInterval(90)))
    check(renewed.handle(.usageAnswer(endpoint(use(week: 22, at: t0.addingTimeInterval(91))), key: "k10", asked: t0.addingTimeInterval(90), generation: 0,
                                      now: t0.addingTimeInterval(91))).contains(.save) && renewed.state == .ok,
          "…the renewed sign-in reads: ok again")
    // a line taken within that minute and no newer one after it: still read again once the minute is up, not at 10 minutes
    var lone = machine()
    _ = tick(&lone, t0)
    _ = lone.handle(.signInRead(.token(key: "k9", expiresAt: t0.addingTimeInterval(-1), plan: nil), generation: 0, now: t0))
    let loneLine = use(week: 20, at: t0.addingTimeInterval(20), source: "line")
    let loneEarly = tick(&lone, t0.addingTimeInterval(30), line: loneLine)
    let loneOn = tick(&lone, t0.addingTimeInterval(61), line: loneLine)
    check(!loneEarly.contains(.readSignIn(generation: 0)) && loneOn.contains(.readSignIn(generation: 0)),
          "a status line within a minute of the read, none newer: read again once the minute is up (\(loneOn))")
    _ = lone.handle(.signInRead(.token(key: "k9", expiresAt: t0.addingTimeInterval(-1), plan: nil), generation: 0, now: t0.addingTimeInterval(61)))
    check(!tick(&lone, t0.addingTimeInterval(200), line: loneLine).contains(.readSignIn(generation: 0)),
          "…read once: still expired with no newer line, not read again before 10 minutes")
    var okLine = machine()
    _ = tick(&okLine, t0); _ = okLine.handle(.signInRead(token, generation: 0, now: t0))
    let okTaken = use(week: 20, at: t0.addingTimeInterval(20), source: "line")
    _ = tick(&okLine, t0.addingTimeInterval(30), line: okTaken)
    _ = okLine.handle(.usageFailed(.signInRejected, asked: t0, generation: 0, now: t0.addingTimeInterval(40)))
    check(okLine.state == .expired && !tick(&okLine, t0.addingTimeInterval(120), line: okTaken).contains(.readSignIn(generation: 0)),
          "a status line taken before the sign-in was rejected: no renewal to read")
    var oldLine = machine()
    _ = tick(&oldLine, t0)
    _ = oldLine.handle(.signInRead(.token(key: "k9", expiresAt: t0.addingTimeInterval(-1), plan: nil), generation: 0, now: t0.addingTimeInterval(100)))
    check(!tick(&oldLine, t0.addingTimeInterval(200), line: use(week: 20, at: t0.addingTimeInterval(50), source: "line")).contains(.readSignIn(generation: 0)),
          "a status line written before the expired sign-in was read: no read again")
    // rejected by the endpoint (401/403): expired too, the same 10 minutes
    var rej = machine()
    _ = tick(&rej, t0); _ = rej.handle(.signInRead(token, generation: 0, now: t0))
    check(rej.handle(.usageFailed(.signInRejected, asked: t0, generation: 0, now: t0)) == [.considerRenew, .save]
          && rej.state == .expired && rej.loginRejected && !rej.needsSignInRead(now: t0.addingTimeInterval(599))
          && rej.needsSignInRead(now: t0.addingTimeInterval(600)), "a rejected sign-in: expired, renewal considered, read again after 10 minutes")

    // busy (429): a backoff from 2 minutes, doubled; the whole wait to the next try at most 10 minutes; a good answer clears it
    var busy = machine()
    _ = tick(&busy, t0); _ = busy.handle(.signInRead(token, generation: 0, now: t0))
    _ = busy.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: t0))
    var backoffs: [TimeInterval] = [], busyWaits: [TimeInterval] = []
    for _ in 0..<6 {
        failBoth(&busy, .rateLimited)
        backoffs.append(busy.backoff); busyWaits.append(busy.nextFetch.timeIntervalSince(t0))
    }
    check(backoffs == [120, 240, 480, 600, 600, 600] && busyWaits == [420, 540, 600, 600, 600, 600] && busy.state == .rateLimited
          && busy.failing, "429: backoff 2, 4, 8, then 10 minutes; with the 5-minute interval the wait stops at 10: \(busyWaits)")
    // the next try asked while still busy is planned with the same cap
    _ = tick(&busy, t0.addingTimeInterval(600))
    check(busy.nextFetch == t0.addingTimeInterval(1200), "a try while busy: the next one 10 minutes on, not 15")
    // a profile's own interval longer than the cap is kept
    var slow = ReaderMachine(timing: ReaderMachine.Timing(poll: 15 * 60, endpointSource: "endpoint"), linked: mo, firstFetch: t0)
    _ = tick(&slow, t0); _ = slow.handle(.signInRead(token, generation: 0, now: t0))
    failBoth(&slow, .rateLimited)
    check(slow.nextFetch == t0.addingTimeInterval(15 * 60), "busy with a 15-minute interval: tried again at the interval, no backoff added")
    _ = busy.handle(.usageAnswer(endpoint(use(week: 10, at: t0)), key: "k1", asked: t0, generation: 0, now: t0))
    check(busy.backoff == 0 && busy.state == .ok && !busy.failing, "a good answer: no backoff, ok")
    for (f, s) in [(ReaderMachine.Failure.http(500), FetchState.failed("HTTP 500")), (.network("offline"), .failed("offline")),
                   (.unexpectedReply, .failed("unexpected reply"))] {
        failBoth(&busy, f)
        check(busy.state == s && busy.failing && busy.usage?.weekly == 10, "\(f): \(s), the numbers kept")
    }

    // the second channel: a direct read that fails asks Claude Code at once, for the same request; its answer is a reading
    // like the endpoint's, its failure lets the direct one's backoff apply, and it never asks again
    func claudeAsk() -> ReaderMachine {
        var x = machine()
        _ = tick(&x, t0); _ = x.handle(.signInRead(token, generation: 0, now: t0))
        _ = x.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: t0))
        return x
    }
    do {
        var fb = claudeAsk()
        let t1 = t0.addingTimeInterval(2)
        check(fb.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1)) == [.askThroughClaude(req("k1", 0, t0))]
              && fb.inFlight && fb.state == .idle && fb.backoff == 0 && fb.fallingBackFrom == .rateLimited,
              "429: Claude Code is asked at once, for the same request; the read is still under way, no backoff yet")
        check(tick(&fb, t0.addingTimeInterval(30)) == [.save], "…and a tick meanwhile starts no second read")
        check(fb.handle(.usageAnswer(use(week: 40, at: t1, source: "Claude Code"), key: "k1", asked: t0, generation: 0, now: t1)).contains(.save)
              && fb.state == .ok && fb.backoff == 0 && !fb.inFlight && fb.fallingBackFrom == nil && fb.usage?.weekly == 40
              && fb.usage?.source == "Claude Code" && fb.numbersOwner == "mo@example.com" && !fb.failing,
              "Claude Code's answer: ok, no backoff, the reading is the account's of the key asked with, its source named")
        // its failure: the direct failure's backoff, as it was, and no second ask
        var fail = claudeAsk()
        _ = fail.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        let end = fail.handle(.usageFailed(.network("Claude Code gave no numbers"), asked: t0, generation: 0, now: t1))
        check(end == [.save] && fail.state == .rateLimited && fail.backoff == 120 && fail.failing && !fail.inFlight
              && fail.nextFetch == t1.addingTimeInterval(420) && fail.fallingBackFrom == nil && !asksClaude(end),
              "its failure too: busy, the 2-minute backoff and the wait as before, no second ask")
        var seq = claudeAsk(), backs: [TimeInterval] = [], waits2: [TimeInterval] = []
        for _ in 0..<6 {
            failBoth(&seq, .rateLimited)
            backs.append(seq.backoff); waits2.append(seq.nextFetch.timeIntervalSince(t0))
        }
        check(backs == [120, 240, 480, 600, 600, 600] && waits2 == [420, 540, 600, 600, 600, 600],
              "the backoff after a failed second try: 2, 4, 8, then 10 minutes, the whole wait at most 10: \(backs) \(waits2)")
        // a failure of the ask that names a rejected sign-in or offline is still only a failure of the ask
        var odd = claudeAsk()
        _ = odd.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        let oddEnd = odd.handle(.usageFailed(.signInRejected, asked: t0, generation: 0, now: t1))
        check(oddEnd == [.save] && odd.state == .rateLimited && !odd.loginRejected && odd.backoff == 120,
              "Claude Code's ask failing as a rejection: the 429 stands, no expiry, no renewal")
        // an answer of Claude Code that holds no numbers: the direct failure stands
        var empty = claudeAsk()
        _ = empty.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        _ = empty.handle(.usageAnswer(nil, key: "k1", asked: t0, generation: 0, now: t1))
        check(empty.state == .rateLimited && empty.backoff == 120 && !empty.inFlight, "no numbers from Claude Code: the 429 stands")
        // which failures ask: busy, another HTTP code, an odd reply, a network error; never offline or a rejected sign-in
        for f in [ReaderMachine.Failure.rateLimited, .http(500), .http(404), .unexpectedReply, .network("The request timed out.")] {
            var x = claudeAsk()
            check(x.handle(.usageFailed(f, asked: t0, generation: 0, now: t1)) == [.askThroughClaude(req("k1", 0, t0))], "\(f): Claude Code is asked")
        }
        var off = claudeAsk()
        check(off.handle(.usageFailed(.network(OldNumbers.offline), asked: t0, generation: 0, now: t1)) == [.save]
              && off.state == .failed(OldNumbers.offline) && !off.inFlight, "offline: Claude Code isn't asked")
        var in401 = claudeAsk()
        check(in401.handle(.usageFailed(.signInRejected, asked: t0, generation: 0, now: t1)) == [.considerRenew, .save]
              && in401.state == .expired && in401.loginRejected, "a rejected sign-in (401/403): Claude Code isn't asked, expired as before")
        // another account or folder meanwhile: the second channel's answer is the old one's, dropped (and read again now)
        var gone = claudeAsk()
        _ = gone.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        _ = gone.handle(.folderLooked(changed: true, seen: pat, now: t1))
        check(gone.handle(.usageAnswer(use(week: 99, at: t1, source: "Claude Code"), key: "k1", asked: t0, generation: 0, now: t1)) == [.tick]
              && gone.usage == nil && !gone.inFlight && gone.fallingBackFrom == nil && gone.generation == 1,
              "a second-channel answer for a generation that moved on: dropped, read again now")
        var goneFail = claudeAsk()
        _ = goneFail.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        _ = goneFail.handle(.folderLooked(changed: true, seen: pat, now: t1))
        check(goneFail.handle(.usageFailed(.network("x"), asked: t0, generation: 0, now: t1)) == [.tick] && goneFail.backoff == 0
              && goneFail.state == .idle, "…and its failure too: no backoff of the old account's")
        var goneDirect = claudeAsk()
        _ = goneDirect.handle(.folderLooked(changed: true, seen: pat, now: t1))
        check(goneDirect.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1)) == [.tick] && !goneDirect.inFlight,
              "a direct failure for a generation that moved on: dropped, Claude Code isn't asked for the old account")
        // asked before the sign-in changed (same generation, an older ask): dropped as ever, no ask
        var older = claudeAsk()
        _ = older.handle(.folderLooked(changed: true, seen: pat, now: t1))
        check(older.handle(.usageFailed(.rateLimited, asked: t0, generation: older.generation, now: t1)) == [] && !older.inFlight,
              "an ask made before the sign-in changed: its failure is dropped, no second channel")
        // a stopped reader asks nobody
        var stopped = claudeAsk()
        _ = stopped.handle(.stop)
        check(stopped.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1)) == [] && !stopped.inFlight, "stopped: nothing asked")
        // credits: Claude Code's answer names them when its extra_usage has them (they replace the old); when it has none, the
        // last ones carry on, as with the status line's numbers: never dropped to nothing
        var cr = claudeAsk()
        var withCredits = use(week: 10, at: t0)
        withCredits.credits = Credits(enabled: true, used: 3, cap: 50, currency: "USD", out: false)
        _ = cr.handle(.usageAnswer(withCredits, key: "k1", asked: t0, generation: 0, now: t0))
        _ = cr.handle(.usageFailed(.rateLimited, asked: t1, generation: 0, now: t1))
        _ = cr.handle(.usageAnswer(use(week: 11, at: t1, source: "Claude Code"), key: "k1", asked: t1, generation: 0, now: t1))
        check(cr.usage?.credits == Credits(enabled: true, used: 3, cap: 50, currency: "USD", out: false) && cr.usage?.weekly == 11
              && cr.creditsAt == t0, "Claude Code's answer with no credits: the last ones carry on, still dated from when they were read")
        var newer = use(week: 12, at: t1.addingTimeInterval(60), source: "Claude Code")
        newer.credits = Credits(enabled: true, used: 4, cap: 50, currency: "USD", out: false)
        _ = cr.handle(.usageFailed(.rateLimited, asked: t1, generation: 0, now: t1))
        _ = cr.handle(.usageAnswer(newer, key: "k1", asked: t1, generation: 0, now: t1.addingTimeInterval(60)))
        check(cr.usage?.credits?.used == 4 && cr.creditsAt == t1.addingTimeInterval(60), "…and its own credits replace them")

        // the machine between the ask and its answer: stopped, refreshed by hand, the profile's folder moved
        var st = claudeAsk()
        _ = st.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        check(st.handle(.stop) == [.planResetRead(nil)] && st.stopped, "(stopped while Claude Code is asked)")
        check(st.handle(.usageAnswer(use(week: 77, at: t1, source: "Claude Code"), key: "k1", asked: t0, generation: 0, now: t1)) == []
              && st.usage == nil && !st.inFlight && st.fallingBackFrom == nil && st.state == .idle,
              "stopped between the ask and its answer: the answer changes and saves nothing")
        var rf2 = claudeAsk()
        _ = rf2.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        _ = rf2.handle(.refreshRequested)
        let during = tick(&rf2, t1.addingTimeInterval(1))
        check(!during.contains { if case .fetchUsage = $0 { return true }; return false } && !during.contains(.readSignIn(generation: 0))
              && !asksClaude(during) && rf2.inFlight && rf2.fallingBackFrom == .rateLimited,
              "Refresh now while Claude Code is asked: no second read starts meanwhile")
        _ = rf2.handle(.usageAnswer(use(week: 41, at: t1, source: "Claude Code"), key: "k1", asked: t0, generation: 0, now: t1.addingTimeInterval(2)))
        check(rf2.state == .ok && rf2.usage?.weekly == 41 && !rf2.inFlight && rf2.fallingBackFrom == nil
              && tick(&rf2, t1.addingTimeInterval(3)).contains(.readSignIn(generation: 0)),
              "…its answer is taken, and the refresh asked for then reads the sign-in again at once")
        var mv = claudeAsk()
        _ = mv.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
        let moved = mv.handle(.relinked(folderMoved: true, now: t1))
        check(moved.contains(.tick) && mv.generation > 0 && mv.usage == nil, "(the profile's folder moved while Claude Code is asked)")
        check(mv.handle(.usageAnswer(use(week: 88, at: t1, source: "Claude Code"), key: "k1", asked: t0, generation: 0, now: t1)) == [.tick]
              && mv.usage == nil && !mv.inFlight && mv.fallingBackFrom == nil && mv.backoff == 0,
              "the folder moved between the ask and its answer: the old folder's answer is dropped, read again now")
        check(mv.handle(.usageFailed(.network("x"), asked: t0, generation: 0, now: t1)) == [.tick] && mv.state == .idle,
              "…and a failure of that ask afterwards changes nothing")

        // no sign-in to ask with, or one that changed while Claude Code was asked: the read fails, nobody is asked
        var gone2 = claudeAsk()
        let goneOut = gone2.handle(.usageFailed(.signInGone, asked: t0, generation: 0, now: t1, key: "k1"))
        check(goneOut == [.save] && !asksClaude(goneOut) && gone2.state == .failed("the sign-in to ask with is gone") && !gone2.inFlight
              && gone2.fallingBackFrom == nil && gone2.backoff == 0, "the sign-in to ask with is gone: failed, Claude Code is not asked")
        // the key a read was asked with comes with its failure when the app says it
        var keyed = claudeAsk()
        check(keyed.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1, key: "k7")) == [.askThroughClaude(req("k7", 0, t0))],
              "a failure that names its key: Claude Code's ask is filed under it")
    }

    // an account lookup outage: 1, 2, 4… minutes, at most 30; a second reading without an account: "account not confirmed"
    var look = machine()
    var waits: [TimeInterval] = []
    for _ in 0..<7 { _ = look.handle(.lookupFailed(now: t0)); waits.append(look.nextLookup.timeIntervalSince(t0)) }
    check(waits == [60, 120, 240, 480, 960, 1800, 1800], "the lookup's retries: \(waits)")
    _ = look.handle(.usageAnswer(endpoint(use(week: 50, at: t0)), key: "k2", asked: t0, generation: 0, now: t0))
    _ = look.handle(.usageAnswer(endpoint(use(week: 60, at: t0)), key: "k2", asked: t0, generation: 0, now: t0))
    check(look.unconfirmed && look.usage?.weekly == 60 && look.numbersOwner == nil && look.held == nil,
          "the second reading still without an account: shown, not confirmed")
    _ = look.handle(.accountFound(email: "mo@example.com", key: "k2", expected: nil, now: t0))
    check(!look.unconfirmed && look.numbersOwner == "mo@example.com", "its account back: confirmed")

    // the folder signed in to another account mid-read: everything of the old one goes, its answer is dropped
    var sw = machine()
    _ = tick(&sw, t0); _ = sw.handle(.signInRead(token, generation: 0, now: t0))
    _ = sw.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: t0))
    _ = sw.handle(.usageAnswer(endpoint(use(week: 70, at: t0)), key: "k1", asked: t0, generation: 0, now: t0))
    _ = tick(&sw, t0.addingTimeInterval(301))                             // a read under way, generation 0
    let t1 = t0.addingTimeInterval(302)
    check(sw.handle(.folderLooked(changed: true, seen: pat, now: t1)) == [.forgetSignIn, .startedOver]
          && sw.usage == nil && sw.kept == nil && sw.state == .idle && sw.generation == 1 && sw.forceLoginRead && sw.plan == nil
          && sw.loginEmail == nil && sw.signInChangedAt == t1 && sw.onOtherAccount, "another account signed in: the old one's numbers, sign-in and plan go")
    check(sw.handle(.usageAnswer(endpoint(use(week: 99, at: t1)), key: "k1", asked: t0.addingTimeInterval(301), generation: 0, now: t1)) == [.tick]
          && sw.usage == nil && !sw.inFlight, "the old account's answer under way: dropped, read again now")
    check(sw.handle(.usageAnswer(endpoint(use(week: 99, at: t1)), key: "k1", asked: t0, generation: 1, now: t1)) == []
          && sw.usage == nil, "an answer asked before the change: the old account's, dropped")
    check(sw.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 1, expected: "pat@example.com", now: t1)) == [],
          "a lookup asked before the change: dropped")
    check(tick(&sw, t1.addingTimeInterval(1), line: use(week: 5, at: t0.addingTimeInterval(200), source: "line")) == [.readSignIn(generation: 1), .save]
          && sw.usage == nil, "the new sign-in read at once; a status line written before the change isn't taken")
    // the Keychain still holds the old sign-in: read again 15, 30… seconds on, at most four times, within 5 minutes
    _ = sw.handle(.signInRead(.token(key: "old", expiresAt: nil, plan: nil), generation: 1, now: t1))
    var retries: [ReaderMachine.Action] = []
    for i in 1...5 {
        retries += sw.handle(.accountFound(email: "MO@example.com", key: "old", expected: "pat@example.com", now: t1.addingTimeInterval(Double(i))))
    }
    check(retries.filter { $0 == .signInNotThereYet }.count == 4 && sw.signInRetries == 4 && sw.forceLoginRead,
          "the sign-in still the old account's: read again, four times at most")
    var same = machine()
    _ = same.handle(.folderLooked(changed: true, seen: mo, now: t0))
    check(same.handle(.accountFound(email: "MO@example.com", key: "k1", expected: "mo@example.com", now: t0)) == [] && same.signInRetries == 0,
          "the sign-in's address the folder's (any case): no read again")
    var late = machine()
    _ = late.handle(.folderLooked(changed: true, seen: pat, now: t0))
    check(late.handle(.accountFound(email: "mo@example.com", key: "k1", expected: "pat@example.com", now: t0.addingTimeInterval(301))) == [],
          "more than 5 minutes after the change: no read again")
    // one login's other seat (personal vs Team: the same address and account id): told by the reply's organisation against
    // the one the folder's record named; one not known on either side is never another seat
    func seatRetry(_ org: String?, seen: Seat) -> [ReaderMachine.Action] {
        var x = machine()
        _ = x.handle(.folderLooked(changed: true, seen: seen, now: t0))
        return x.handle(.accountFound(email: "mo@example.com", key: "k1", expected: "mo@example.com", now: t0, account: mo.account, organization: org))
    }
    let moNoOrg = Seat(account: mo.account, organization: nil, email: mo.email), moEmptyOrg = Seat(account: mo.account, organization: "", email: mo.email)
    check(seatRetry(uuid(72), seen: mo) == [.signInNotThereYet] && seatRetry(uuid(71).uppercased(), seen: mo) == []
          && seatRetry(nil, seen: mo) == [] && seatRetry(uuid(72), seen: moNoOrg) == [] && seatRetry(uuid(72), seen: moEmptyOrg) == [],
          "the folder on the login's other seat, the sign-in's organisation another: read again; the same (any case) or one not known: not")

    // the one "is it another account" rule
    let r = machine(mo)
    check(r.belongs(.seat(nil)) == .unknown && r.belongs(.seat(mo)) == .same && r.belongs(.seat(pat)) == .other
          && machine(nil).belongs(.seat(pat)) == .notLinked, "a seat against the linked one: unknown, same, other, not linked")
    let hexSeat = Seat(account: "00000000-0000-4000-8000-0000000000ab", organization: uuid(71))
    check(r.belongs(.seat(Seat(account: uuid(61), organization: uuid(71), email: "x@example.com"))) == .same
          && machine(hexSeat).belongs(.seat(Seat(account: hexSeat.account.uppercased(), organization: uuid(71)))) == .same
          && machine(hexSeat).belongs(.seat(Seat(account: hexSeat.account, organization: uuid(72)))) == .other
          && r.belongs(.seat(Seat(account: uuid(62), organization: uuid(71), email: mo.email))) == .other,
          "seats by the one owner rule: the ids in any case, another organisation another account, never the address")
    check(r.belongs(.address("MO@example.com"), expected: "mo@example.com") == .same && r.belongs(.address("pat@example.com"), expected: "mo@example.com") == .other
          && r.belongs(.address("pat@example.com")) == .notLinked && r.belongs(.address(nil), expected: "mo@example.com") == .unknown,
          "addresses in any case; none expected: not linked")
    var other = machine(mo)
    _ = other.handle(.folderLooked(changed: false, seen: pat, now: t0))
    check(other.onOtherAccount && !other.mayRenewByItself(autoRenew: true, folderNow: mo, lastAttempt: nil, now: t0),
          "the folder last seen on another account: on another account, never renewed in this profile's name")
    _ = other.handle(.folderLooked(changed: false, seen: mo, now: t0))
    check(!other.onOtherAccount && other.mayRenewByItself(autoRenew: true, folderNow: mo, lastAttempt: nil, now: t0)
          && !other.mayRenewByItself(autoRenew: true, folderNow: pat, lastAttempt: nil, now: t0)
          && !other.mayRenewByItself(autoRenew: true, folderNow: nil, lastAttempt: nil, now: t0)
          && machine(nil).renewsIn(folderNow: nil), "the folder as it is now: renewed only when it's the profile's own (or none is linked)")

    // renewing: at most every 30 minutes, one at a time; its end reads the sign-in again, unless the account changed since
    var rn = machine(mo)
    check(!rn.mayRenewByItself(autoRenew: false, folderNow: mo, lastAttempt: nil, now: t0)
          && !rn.mayRenewByItself(autoRenew: true, folderNow: mo, lastAttempt: t0.addingTimeInterval(-29 * 60), now: t0)
          && rn.mayRenewByItself(autoRenew: true, folderNow: mo, lastAttempt: t0.addingTimeInterval(-30 * 60), now: t0),
          "off, or tried in the last 30 minutes: no renewal")
    check(rn.handle(.renewStarted(note: "renewing")) == [.save] && rn.renewing && rn.renewNote == "renewing"
          && !rn.mayRenewByItself(autoRenew: true, folderNow: mo, lastAttempt: nil, now: t0), "under way: no second one")
    check(rn.handle(.renewEnded(note: "renewed", generation: 0)) == [.tick] && !rn.renewing && rn.renewNote == "renewed"
          && rn.forceLoginRead && rn.nextFetch == .distantPast, "renewed: the sign-in read again now")
    _ = rn.handle(.renewStarted(note: "renewing"))
    _ = rn.handle(.folderLooked(changed: true, seen: pat, now: t0))
    check(rn.handle(.renewEnded(note: "renewed", generation: 0)) == [] && !rn.renewing && rn.renewNote == nil,
          "renewed for an account it no longer reads: its words dropped")
    check(rn.handle(.renewRefused(note: "folder gone")) == [.save] && rn.renewNote == "folder gone", "a renewal refused: its note saved")
    // a renewal failed and Claude Code emptied the sign-in: signed out, the renewal's words gone with it
    var emptied = machine(mo)
    _ = tick(&emptied, t0)
    _ = emptied.handle(.renewStarted(note: "renewing")); _ = emptied.handle(.renewEnded(note: "couldn't renew", generation: 0))
    check(emptied.renewNote == "couldn't renew", "a failed renewal: its note")
    _ = emptied.handle(.signInRead(.notFound, generation: 0, now: t0))
    check(emptied.state == .noLogin && emptied.renewNote == nil, "…then no sign-in left: signed out, the note dropped")

    // linked to another account: read afresh, unless the folder is signed in to it already
    var link = machine(mo)
    _ = link.handle(.folderLooked(changed: false, seen: pat, now: t0))
    _ = link.handle(.profile(linked: pat, poll: 600))
    check(link.handle(.relinked(folderMoved: false, now: t0)) == [.tick] && link.generation == 0 && link.timing.poll == 600,
          "linked to the account the folder is on already: its numbers stay, a tick")
    _ = link.handle(.profile(linked: mo, poll: 600))
    check(link.handle(.relinked(folderMoved: false, now: t0)) == [.forgetSignIn, .startedOver, .lookAfresh, .tick] && link.generation == 1,
          "linked to another account than the folder's: start over, look afresh")
    _ = link.handle(.profile(linked: pat, poll: 600))
    check(link.handle(.relinked(folderMoved: true, now: t0)) == [.forgetSignIn, .startedOver, .lookAfresh, .tick] && link.generation == 3,
          "with another folder: answers under way for the old folder dropped too")
    check(link.handle(.folderMoved(now: t0)) == [.forgetSignIn] && link.generation == 4 && link.kept == nil, "the folder moved: its own sign-in")

    // a full limit: read again 2 s after its reset; past it, read again at once (at most once a minute)
    var full = machine()
    _ = full.handle(.numbers(use(week: 100, at: t0, resets: t0.addingTimeInterval(600)), now: t0))
    check(full.resetReadAt(now: t0) == t0.addingTimeInterval(602) && AtLimit.isFull(full.usage!.weekly) && !Freshness.passed(full.usage!.weeklyResets, now: t0) && Freshness.passed(full.usage!.weeklyResets, now: t0.addingTimeInterval(601)) && full.resetReadAt(now: t0.addingTimeInterval(601)) == nil,
          "full: a read planned 2 s after the reset; once it has passed the numbers are out of date (a full limit, its reset behind us) and none is planned")
    var p2 = machine()
    _ = tick(&p2, t0)                                                     // the first read: lastAsked t0
    _ = p2.handle(.signInRead(token, generation: 0, now: t0))
    _ = p2.handle(.usageAnswer(endpoint(use(week: 100, at: t0, resets: t0.addingTimeInterval(10))), key: nil, asked: t0, generation: 0, now: t0))
    check(!tick(&p2, t0.addingTimeInterval(30)).contains { if case .fetchUsage = $0 { return true }; return false }
          && tick(&p2, t0.addingTimeInterval(61)).contains(.fetchUsage(req("k1", 0, t0.addingTimeInterval(61)))),
          "a full limit past its reset: read again, once a minute at most")

    // the status line file: taken when newer (the model limits and credits kept), no account named
    var line = machine()
    var withScoped = use(week: 20, at: t0); withScoped.scoped = [ScopedLimit(name: "Fable", percent: 10, resets: nil)]
    _ = line.handle(.accountFound(email: "mo@example.com", key: "k1", expected: nil, now: t0, account: "acct-mo"))
    _ = line.handle(.usageAnswer(endpoint(withScoped), key: "k1", asked: t0, generation: 0, now: t0))
    check(line.numbersOwner == "mo@example.com" && line.numbersAccount == "acct-mo",
          "(read with a key whose account is known: its account's, with its id when the reply gave one)")
    _ = tick(&line, t0.addingTimeInterval(5), line: use(five: 3, week: 25, at: t0.addingTimeInterval(4), source: "line"))
    check(line.usage?.weekly == 25 && line.usage?.scoped.first?.percent == 10 && line.numbersOwner == nil && line.numbersAccount == nil,
          "a newer status line: its two limits, the model limit kept, no account (nor its id)")
    var noID = machine()
    _ = noID.handle(.accountFound(email: "mo@example.com", key: "k1", expected: nil, now: t0))
    _ = noID.handle(.usageAnswer(endpoint(withScoped), key: "k1", asked: t0, generation: 0, now: t0))
    var adopted = machine()
    _ = adopted.handle(.adopt(usage: withScoped, loginEmail: "mo@example.com", owner: "mo@example.com", plan: nil, renewNote: nil, ownerAccount: "acct-mo"))
    var adoptedNoOwner = machine()
    _ = adoptedNoOwner.handle(.adopt(usage: withScoped, loginEmail: "mo@example.com", owner: nil, plan: nil, renewNote: nil, ownerAccount: "acct-mo"))
    check(noID.numbersOwner == "mo@example.com" && noID.numbersAccount == nil && adopted.numbersAccount == "acct-mo"
          && adoptedNoOwner.numbersAccount == nil,
          "a reply without an id: the address only, as before; a saved record's id adopted only with its owner")
    // the reply's organisation: kept with the account's id only, adopted with it, gone with a status line
    var withOrg = machine()
    _ = withOrg.handle(.accountFound(email: "mo@example.com", key: "k1", expected: nil, now: t0, account: "acct-mo", organization: "org-team"))
    _ = withOrg.handle(.usageAnswer(endpoint(withScoped), key: "k1", asked: t0, generation: 0, now: t0))
    var orgNoID = machine()
    _ = orgNoID.handle(.accountFound(email: "mo@example.com", key: "k1", expected: nil, now: t0, organization: "org-team"))
    _ = orgNoID.handle(.usageAnswer(endpoint(withScoped), key: "k1", asked: t0, generation: 0, now: t0))
    var orgEmpty = machine()
    _ = orgEmpty.handle(.accountFound(email: "mo@example.com", key: "k1", expected: nil, now: t0, account: "acct-mo", organization: ""))
    _ = orgEmpty.handle(.usageAnswer(endpoint(withScoped), key: "k1", asked: t0, generation: 0, now: t0))
    var orgAdopted = machine(), orgAdoptedNoID = machine()
    _ = orgAdopted.handle(.adopt(usage: withScoped, loginEmail: "mo@example.com", owner: "mo@example.com", plan: nil, renewNote: nil,
                                 ownerAccount: "acct-mo", ownerOrganization: "org-team"))
    _ = orgAdoptedNoID.handle(.adopt(usage: withScoped, loginEmail: "mo@example.com", owner: "mo@example.com", plan: nil, renewNote: nil,
                                     ownerAccount: nil, ownerOrganization: "org-team"))
    check(withOrg.numbersOrganization == "org-team" && withOrg.loginOrganization == "org-team" && orgNoID.numbersOrganization == nil
          && orgEmpty.numbersOrganization == nil && orgAdopted.numbersOrganization == "org-team" && orgAdoptedNoID.numbersOrganization == nil,
          "the reply's organisation: kept with the account's id (never alone, never empty), adopted only with the id")
    _ = tick(&withOrg, t0.addingTimeInterval(5), line: use(week: 26, at: t0.addingTimeInterval(4), source: "line"))
    check(withOrg.numbersOrganization == nil && withOrg.numbersAccount == nil, "a newer status line: no organisation either")
    _ = tick(&line, t0.addingTimeInterval(6), line: use(week: 90, at: t0.addingTimeInterval(1), source: "line"))
    check(line.usage?.weekly == 25, "an older status line: not taken")

    // Refresh now, and a stopped reader
    var rf = machine()
    _ = rf.handle(.refreshRequested)
    check(rf.rewriteDue && rf.forceLoginRead && rf.nextFetch == .distantPast, "Refresh now: read now, the sign-in again, the record rewritten")
    check(rf.handle(.stop) == [.planResetRead(nil)] && tick(&rf, t0) == [] && rf.resetReadAt(now: t0) == nil, "stopped: nothing more")
    check(rf.handle(.renewStarted(note: "renewing")) == [] && rf.handle(.renewRefused(note: "gone")) == [] && !rf.renewing && rf.renewNote == nil,
          "stopped: a renewal's start or refusal changes nothing")

    // a request the app couldn't send (no kept sign-in for its key) is answered as a failure: the read ends, the next comes
    var lost = machine()
    _ = tick(&lost, t0); _ = lost.handle(.signInRead(token, generation: 0, now: t0))
    check(lost.inFlight, "(a read under way)")
    check(lost.handle(.usageFailed(.signInGone, asked: t0, generation: 0, now: t0)) == [.save], "(the usage request not sent: nobody else is asked)")
    check(!lost.inFlight && lost.failing && tick(&lost, t0.addingTimeInterval(300)).contains { if case .fetchUsage = $0 { return true }; return false },
          "the usage request not sent: the read ends as failed, the next one comes on time")
    _ = lost.handle(.lookupAnswer(email: nil, key: "k1", asked: t0, generation: 0, expected: nil, now: t0))
    check(lost.lookupFails == 1 && lost.nextLookup == t0.addingTimeInterval(60), "the lookup not sent: a failed lookup, tried again in a minute")

}

// ============ no plan: the profile reply's plan facts, and the reader's "no plan" state (an account whose plan ended) ============
do {
    // --- the profile reply's plan facts (sample replies: made-up ids, example.com addresses)
    func profile(account: String, organization: String) -> Data {
        Data(#"{"account":{"uuid":"00000000-0000-4000-8000-000000000001","email_address":"ann@example.com","full_name":"Ann Sample",\#(account)},"organization":{"uuid":"00000000-0000-4000-8000-000000000002","name":"Ann's org",\#(organization)}}"#.utf8)
    }
    let maxPlan = PlanFacts.parse(profile(account: #""has_claude_max":true,"has_claude_pro":false"#,
                                          organization: #""organization_type":"claude_max","rate_limit_tier":"default_claude_max_20x","billing_type":"stripe_subscription","subscription_created_at":"2026-11-10T09:30:00Z","subscription_status":"active""#))
    check(maxPlan?.hasMax == true && maxPlan?.hasPro == false && maxPlan?.orgType == "claude_max" && maxPlan?.tier == "default_claude_max_20x"
          && maxPlan?.billing == "stripe_subscription" && maxPlan?.status == "active" && maxPlan?.subscriptionCreatedAt == UsageParser.date("2026-11-10T09:30:00Z")
          && maxPlan?.verdict == .paid, "plan facts: a Max reply is read, and is a plan")
    let ended = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#, organization: #""organization_type":"claude_free","billing_type":"none""#))
    check(ended?.verdict == PlanFacts.Verdict.none && ended?.billing == "none" && ended?.tier == nil, "plan facts: neither Max nor Pro, a free organisation: no plan")
    let proOnly = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":true"#, organization: #""organization_type":"claude_free""#))
    check(proOnly?.verdict == .paid, "plan facts: Pro on the account is a plan whatever the organisation says")
    for type in ["claude_team", "claude_enterprise", "claude_pro", "claude_max", "some_new_paid_type"] {
        let f = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#, organization: #""organization_type":"\#(type)""#))
        check(f?.verdict == .paid, "plan facts: a paid organisation type (\(type)) is a plan even with neither flag")
    }
    let noOrg = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#, organization: #""x":1"#))
    check(noOrg?.verdict == .unclear && noOrg?.orgType == nil, "plan facts: both flags false and no organisation type: not clear (a missing type is never free)")
    // the real shapes (the installed head's log lines, sample ids): the ended account, a Team seat (paid only by its type), Max
    let realEnded = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#,
                                            organization: #""organization_type":"claude_free","rate_limit_tier":"default_claude_ai","billing_type":"none","subscription_status":"canceled""#))
    check(realEnded?.verdict == PlanFacts.Verdict.none && realEnded?.status == "canceled" && realEnded?.tier == "default_claude_ai",
          "plan facts: the ended account's real reply (claude_free, billing none, canceled): no plan")
    let teamSeat = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#,
                                           organization: #""organization_type":"claude_team","rate_limit_tier":"default_claude_max_5x","billing_type":"stripe_subscription","subscription_status":"active""#))
    check(teamSeat?.verdict == .paid, "plan facts: a Team seat (false flags, paid type): a plan")
    let teamNoType = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#,
                                             organization: #""rate_limit_tier":"default_claude_max_5x","billing_type":"stripe_subscription","subscription_status":"active""#))
    check(teamNoType?.verdict == .unclear && teamNoType?.verdict != PlanFacts.Verdict.none,
          "plan facts: a Team reply that has no organisation type: not clear, never no plan")
    let noneType = PlanFacts.parse(profile(account: #""has_claude_max":false,"has_claude_pro":false"#, organization: #""organization_type":"none""#))
    check(noneType?.verdict == PlanFacts.Verdict.none, "plan facts: the type \"none\" is no plan")
    let noFlags = PlanFacts.parse(profile(account: #""x":1"#, organization: #""organization_type":"claude_free""#))
    check(noFlags?.verdict == .unclear && noFlags?.hasMax == nil && noFlags?.hasPro == nil, "plan facts: no flags at all: not clear (never \"no plan\" by itself)")
    let oddTypes = PlanFacts.parse(Data(#"{"account":{"has_claude_max":"yes","has_claude_pro":1},"organization":{"organization_type":7}}"#.utf8))
    check(oddTypes?.hasMax == nil && oddTypes?.hasPro == nil && oddTypes?.orgType == nil && oddTypes?.verdict == .unclear,
          "plan facts: fields of another type are not known, not guessed")
    check(PlanFacts.parse(Data("[1,2]".utf8)) == nil && PlanFacts.parse(Data("junk".utf8)) == nil && PlanFacts.parse(Data()) == nil, "plan facts: a body that isn't an object: none")
    check(PlanFacts.parse(Data("{}".utf8))?.verdict == .unclear, "plan facts: an empty object: not clear")
    // the log line: the plan words and the key names, never a value of anything else
    let line = ended!.logFields
    check(line.hasPrefix("org_type=claude_free tier=- billing=none max=false pro=false status=- created=-")
          && line.contains("account_keys=email_address,full_name,has_claude_max,has_claude_pro,uuid")
          && line.contains("organization_keys=billing_type,name,organization_type,uuid"), "plan facts: the log line's format: \(line)")
    check(!line.contains("ann@example.com") && !line.contains("Ann") && !line.contains("0000-4000") && !line.contains("Sample"),
          "plan facts: the log line has no address, name or id")
    check(maxPlan!.logFields.contains("created=2026-11-10") && PlanFacts.logWord("a b") == "?" && PlanFacts.logWord("x@y.test") == "?"
          && PlanFacts.logWord(String(repeating: "a", count: 41)) == "?" && PlanFacts.logWord(nil) == "-",
          "plan facts: a word with anything but plain characters is logged as ?")
    check(PlanFacts.logWord("default_claude_max_20x") == "default_claude_max_20x" && PlanFacts.logWord("claude_free") == "claude_free"
          && PlanFacts.logWord("Claude_Max") == "?" && PlanFacts.logWord("a-b") == "?" && PlanFacts.logWord("a.b") == "?"
          && PlanFacts.logWord("12345") == "?" && PlanFacts.logWord("") == "?"
          && PlanFacts.logWord("id_0123456789abcdef") == "?" && PlanFacts.logWord("id_0123456") == "id_0123456"
          && PlanFacts.logWord("deadbeef") == "?" && PlanFacts.logWord("default") == "default",
          "plan facts: log words are lower-case letters, digits and _ with a letter, and never 8 or more hex digits in a row")
    // Claude Code's answer with no limits
    func ccAnswer(_ body: String, subtype: String = "success") -> Data {
        Data((#"{"type":"control_response","response":{"subtype":"\#(subtype)","request_id":"u1"\#(body)}}"# + "\n").utf8)
    }
    check(UsageParser.claudeCodeSaidNoLimits(ccAnswer(#","response":{"session":{},"rate_limits":null}"#), id: "u1")
          && UsageParser.claudeCodeSaidNoLimits(ccAnswer(#","response":{"session":{}}"#), id: "u1"),
          "Claude Code said no limits: success with rate_limits null or missing")
    check(!UsageParser.claudeCodeSaidNoLimits(ccAnswer(#","response":{"rate_limits":{"seven_day":{"utilization":3}}}"#), id: "u1")
          && !UsageParser.claudeCodeSaidNoLimits(ccAnswer(#","response":{"rate_limits":{}}"#), id: "u1")
          && !UsageParser.claudeCodeSaidNoLimits(ccAnswer(#","response":{"rate_limits":null}"#, subtype: "error"), id: "u1")
          && !UsageParser.claudeCodeSaidNoLimits(ccAnswer(#","response":{"rate_limits":null}"#), id: "other")
          && !UsageParser.claudeCodeSaidNoLimits(Data(), id: "u1") && !UsageParser.claudeCodeSaidNoLimits(Data("junk".utf8), id: "u1"),
          "…not numbers, empty limits, an error answer, another request's, nothing, junk")

    // --- the machine
    let mo = Seat(account: uuid(61), organization: uuid(71), email: "mo@example.com")
    let pat = Seat(account: uuid(62), organization: uuid(71), email: "pat@example.com")
    func machine() -> ReaderMachine {
        ReaderMachine(timing: ReaderMachine.Timing(poll: 300, endpointSource: "endpoint"), linked: mo, firstFetch: t0)
    }
    func tick(_ m: inout ReaderMachine, _ now: Date) -> [ReaderMachine.Action] { m.handle(.tick(now: now, statusLine: nil, folderThere: true)) }
    func req(_ key: String = "k1", _ gen: Int = 0, _ at: Date = t0) -> ReaderMachine.Request { .init(key: key, generation: gen, asked: at) }
    let token = SignInRead.token(key: "k1", expiresAt: t0.addingTimeInterval(48 * 3600), plan: "max")
    func has(_ a: [ReaderMachine.Action], _ f: (ReaderMachine.Action) -> Bool) -> Bool { a.contains(where: f) }
    func isLookUpPlan(_ a: ReaderMachine.Action) -> Bool { if case .lookUpPlan = a { return true }; return false }
    func isFetch(_ a: ReaderMachine.Action) -> Bool { if case .fetchUsage = a { return true }; return false }
    func isBegan(_ a: ReaderMachine.Action) -> Bool { if case .noPlanBegan = a { return true }; return false }
    /// A machine that read its sign-in, asked the account and the usage, with the account back.
    func reading() -> ReaderMachine {
        var x = machine()
        _ = tick(&x, t0); _ = x.handle(.signInRead(token, generation: 0, now: t0))
        _ = x.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: t0))
        return x
    }
    func facts(_ verdict: PlanFacts.Verdict) -> PlanFacts {
        var f = PlanFacts()
        switch verdict {
        case .paid: f.hasMax = true; f.hasPro = false; f.orgType = "claude_max"
        case .none: f.hasMax = false; f.hasPro = false; f.orgType = "claude_free"
        case .unclear: f.orgType = nil
        }
        return f
    }
    func looked(_ f: PlanFacts?, _ now: Date, key: String = "k1") -> ReaderMachine.Event {
        .planLooked(f, key: key, asked: t0, generation: 0, now: now)
    }
    let t1 = t0.addingTimeInterval(2)
    check("\(FetchState.noPlan)" == "noPlan", "FetchState.noPlan is written as noPlan")

    // the real case: busy, Claude Code answers with no limits, the profile doesn't settle it: no plan
    var real = reading()
    check(real.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1)) == [.askThroughClaude(req())], "(the 429: Claude Code is asked)")
    let afterNo = real.handle(.usageFailed(.noLimits, asked: t0, generation: 0, now: t1))
    check(afterNo.contains(.lookUpPlan(req("k1", 0, t1))) && real.state == .rateLimited && real.noPlanSince == nil && real.claudeNoLimitsKey == "k1",
          "no limits from Claude Code, no plan facts yet: the profile is looked at; still just busy")
    let began = real.handle(looked(facts(.unclear), t1))
    check(real.state == .noPlan && real.noPlanSince == t1 && has(began, isBegan) && began.contains(.planResetRead(nil)) && began.last == .save
          && !real.failing && real.usage == nil, "the profile doesn't settle it, Claude Code said no limits: no plan since then, not an error")
    check(real.nextPlanCheck == t1.addingTimeInterval(3600) && real.nextFetch == real.nextPlanCheck, "…the next look in an hour, no read at the busy pace")

    // a 429 alone never enters it
    var busy = reading()
    _ = busy.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
    let busyEnd = busy.handle(.usageFailed(.network("Claude Code gave no numbers"), asked: t0, generation: 0, now: t1))
    check(busyEnd == [.save] && busy.state == .rateLimited && busy.noPlanSince == nil && busy.backoff == 120, "a 429 and an ask that failed: busy, never no plan")
    var busy2 = reading()
    check(!has(busy2.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1)), isBegan) && busy2.state == .idle, "a 429 alone: not no plan")
    // the profile alone doesn't settle it when it isn't clear; unclear facts with no "no limits" never enter
    var vague = reading()
    _ = vague.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
    _ = vague.handle(.usageFailed(.network("x"), asked: t0, generation: 0, now: t1))
    check(!has(vague.handle(looked(facts(.unclear), t1)), isBegan) && vague.state == .rateLimited, "plan facts that aren't clear, no \"no limits\": not no plan")
    // a paid plan is never overruled by Claude Code's "no limits" (a folder with no sign-in says the same)
    var paid = reading()
    _ = paid.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
    _ = paid.handle(.usageFailed(.noLimits, asked: t0, generation: 0, now: t1))
    check(!has(paid.handle(looked(facts(.paid), t1)), isBegan) && paid.state == .rateLimited && paid.noPlanSince == nil,
          "a plan in the profile reply, Claude Code saying no limits: not no plan")
    // facts that are fresh are judged at once, without a second look
    var fresh = reading()
    _ = fresh.handle(looked(facts(.unclear), t0))
    _ = fresh.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1))
    let freshEnd = fresh.handle(.usageFailed(.noLimits, asked: t0, generation: 0, now: t1))
    check(!has(freshEnd, isLookUpPlan) && has(freshEnd, isBegan) && fresh.state == .noPlan, "recent plan facts and Claude Code's \"no limits\": judged at once")
    // older facts are looked at again
    var older = reading()
    _ = older.handle(looked(facts(.unclear), t0))
    _ = older.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t0.addingTimeInterval(700)))
    check(has(older.handle(.usageFailed(.noLimits, asked: t0, generation: 0, now: t0.addingTimeInterval(700))), isLookUpPlan) && older.state == .rateLimited,
          "plan facts older than ten minutes: the profile is looked at again")

    // the profile alone, with neither Max nor Pro: no plan (also when it comes before the usage answer)
    var alone = reading()
    check(has(alone.handle(looked(facts(.none), t0)), isBegan) && alone.state == .noPlan && alone.noPlanSince == t0, "the profile says neither Max nor Pro: no plan")
    check(alone.handle(.usageFailed(.rateLimited, asked: t0, generation: 0, now: t1)) == [.save]
          && alone.state == .noPlan && alone.noPlanSince == t0 && alone.backoff == 0 && !alone.failing,
          "…the usage read that was under way failing after it changes nothing: Claude Code isn't asked, still no plan, no backoff")
    // numbers that were read outrank a profile reply that raced them
    var raced = reading()
    _ = raced.handle(.usageAnswer(Usage(fiveHour: nil, fiveHourResets: nil, weekly: 30, weeklyResets: t0.addingTimeInterval(86400), fetchedAt: t0, source: "endpoint"),
                                  key: "k1", asked: t0, generation: 0, now: t0))
    check(raced.state == .ok && !has(raced.handle(looked(facts(.none), t0)), isBegan) && raced.state == .ok, "numbers read this moment: a profile reply saying none doesn't take them away")

    // while there is no plan
    var np = reading()
    _ = np.handle(looked(facts(.none), t0))
    check(tick(&np, t0.addingTimeInterval(300)) == [.save] && tick(&np, t0.addingTimeInterval(1800)) == [.save] && tick(&np, t0.addingTimeInterval(3599)) == [.save],
          "no plan: no read at the interval (300 s), none for the first hour")
    let hour = tick(&np, t0.addingTimeInterval(3600))
    check(hour == [.lookUpPlan(req("k1", 0, t0.addingTimeInterval(3600))), .save] && !has(hour, isFetch) && np.inFlight && np.nextPlanCheck == t0.addingTimeInterval(7200),
          "…at the hour only the profile is looked at: \(hour)")
    check(tick(&np, t0.addingTimeInterval(3700)) == [.save], "…and not again while that look is under way")
    check(np.handle(looked(facts(.none), t0.addingTimeInterval(3601))) == [.save] && np.state == .noPlan && np.noPlanSince == t0 && !np.inFlight
          && np.nextPlanCheck == t0.addingTimeInterval(3601 + 3600), "still no plan at the look: the same \"since\", the next look in an hour")
    // a failed look: tried again in five minutes
    let at2 = t0.addingTimeInterval(3601 + 3600)
    _ = tick(&np, at2)
    _ = np.handle(looked(nil, at2.addingTimeInterval(1)))
    check(np.state == .noPlan && np.nextPlanCheck == at2.addingTimeInterval(1 + 300) && !np.inFlight, "a look that failed: no plan stays, tried again in five minutes")
    // Refresh now looks at once
    _ = np.handle(.refreshRequested)
    // (it reads the sign-in again first, as a refresh does; then only the profile is asked, never the usage)
    let refreshTick = tick(&np, at2.addingTimeInterval(10))
    check(np.nextPlanCheck != .distantPast && np.rewriteDue && refreshTick.contains { if case .readSignIn = $0 { return true }; return false } && !has(refreshTick, isFetch),
          "Refresh now: the sign-in is read again at the next tick: \(refreshTick)")
    let refreshAsk = np.handle(.signInRead(token, generation: 0, now: at2.addingTimeInterval(11)))
    check(refreshAsk.contains { isLookUpPlan($0) } && !has(refreshAsk, isFetch), "…then the profile is looked at, not the usage: \(refreshAsk)")
    _ = np.handle(looked(facts(.none), at2.addingTimeInterval(12)))
    // a plan again: normal reads at once
    _ = np.handle(.written)
    let backAt = at2.addingTimeInterval(20)
    let back = np.handle(looked(facts(.paid), backAt))
    check(back.first == .planBack && back.contains(.tick) && np.state == .idle && np.noPlanSince == nil && np.nextFetch == .distantPast && np.rewriteDue,
          "a plan seen again: back to normal at once")
    check(has(tick(&np, backAt), isFetch) || has(tick(&np, backAt), { if case .readSignIn = $0 { return true }; return false }), "…and the next tick reads the usage")
    // the sign-in's account changed: the facts are the old account's
    var other = reading()
    _ = other.handle(looked(facts(.none), t0))
    _ = other.handle(.folderLooked(changed: true, seen: pat, now: t1))
    check(other.state == .idle && other.noPlanSince == nil && other.planFacts == nil && other.nextFetch == .distantPast, "the folder signed in to another account: no plan is forgotten, read afresh")
    // a reply for another sign-in is dropped
    var wrongKey = reading()
    check(wrongKey.handle(looked(facts(.none), t0, key: "k9")) == [] && wrongKey.state == .idle, "plan facts of another sign-in's key: dropped")
    var oldGen = reading()
    check(oldGen.handle(.planLooked(facts(.none), key: "k1", asked: t0, generation: 5, now: t0)) == [] && oldGen.state == .idle, "plan facts of an old generation: dropped")
    // numbers coming back end it
    var nums = reading()
    _ = nums.handle(looked(facts(.none), t0))
    let gotNumbers = nums.handle(.numbers(Usage(fiveHour: 5, fiveHourResets: t0.addingTimeInterval(3600), weekly: 9, weeklyResets: t0.addingTimeInterval(86400), fetchedAt: t0, source: "endpoint"), now: t1))
    check(nums.state == .ok && nums.noPlanSince == nil && gotNumbers.first == .planBack, "numbers read: no plan ends")
    // adopting what was saved
    var ad = machine()
    _ = ad.handle(.adoptNoPlan(since: t0.addingTimeInterval(-86400)))
    check(ad.state == .noPlan && ad.noPlanSince == t0.addingTimeInterval(-86400) && ad.nextPlanCheck == .distantPast && !ad.failing,
          "saved \"no plan\" is adopted at the start, its first day kept, looked at again at once")
    let adTick = tick(&ad, t0)
    check(adTick == [.readSignIn(generation: 0), .save] && !has(adTick, isFetch), "…its first tick reads the sign-in, never the usage")
    // (a reader that started on a saved "no plan" doesn't know the account yet: the account is looked up with the plan, one reply)
    let adAsk = ad.handle(.signInRead(token, generation: 0, now: t0))
    check(adAsk == [.keepSignIn, .lookUp(req("k1", 0, t0))] && !has(adAsk, isFetch), "…then the account and its plan are looked up in one reply, not the usage: \(adAsk)")
    // a lookup that failed in no plan: not stuck "in flight", looked at again in five minutes
    let adFail = ad.handle(.lookupAnswer(email: nil, key: "k1", asked: t0, generation: 0, expected: nil, now: t0.addingTimeInterval(1)))
    check(!ad.inFlight && ad.state == .noPlan && ad.nextPlanCheck == t0.addingTimeInterval(1 + 300) && adFail == [.save],
          "a failed account lookup while there is no plan: not in flight, no plan stays, tried again in five minutes")
    let adAgain = tick(&ad, t0.addingTimeInterval(1 + 300))
    check(has(adAgain, { if case .lookUp = $0 { return true }; return false }) || has(adAgain, isLookUpPlan), "…and it is looked at then: \(adAgain)")
    // once the account is known, only the plan is asked
    var known = machine()
    _ = known.handle(.adoptNoPlan(since: t0)); _ = tick(&known, t0); _ = known.handle(.signInRead(token, generation: 0, now: t0))
    _ = known.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: t0.addingTimeInterval(1)))
    check(!known.inFlight, "an account found while there is no plan ends the look that asked for it")
    _ = known.handle(.planLooked(facts(.none), key: "k1", asked: t0, generation: 0, now: t0.addingTimeInterval(2)))
    _ = known.handle(.refreshRequested)
    _ = tick(&known, t0.addingTimeInterval(10)); let knownAsk = known.handle(.signInRead(token, generation: 0, now: t0.addingTimeInterval(10)))
    check(knownAsk.contains { isLookUpPlan($0) } && !has(knownAsk, { if case .lookUp = $0 { return true }; return false }),
          "a known account in no plan: only the plan is looked at")
    // a lapsed sign-in while there is no plan is an expired one: its own words and renewal, the first day kept
    var lapsed = machine()
    _ = lapsed.handle(.adoptNoPlan(since: t0))
    _ = tick(&lapsed, t0)
    let lapsedOut = lapsed.handle(.signInRead(.token(key: "k1", expiresAt: t0.addingTimeInterval(-60), plan: nil), generation: 0, now: t0))
    check(lapsedOut == [.keepSignIn, .save, .considerRenew] && lapsed.state == .expired && lapsed.noPlanSince == t0 && !lapsed.inFlight,
          "a lapsed sign-in while there is no plan: expired (renewal considered), the first day kept")
    // (once it is renewed, a profile reply that says no plan goes back to "no plan" with the first day)
    var renewed = lapsed
    _ = renewed.handle(.renewEnded(note: "", generation: 0))
    check(renewed.nextPlanCheck == .distantPast, "a renewal that ended: the plan is looked at again at once")
    let backNone = renewed.handle(looked(facts(.none), t0.addingTimeInterval(120)))
    check(renewed.state == .noPlan && renewed.noPlanSince == t0 && has(backNone, isBegan), "…and no plan again, with the first day it had: \(backNone)")
    var paidAfter = lapsed
    _ = paidAfter.handle(looked(facts(.paid), t0.addingTimeInterval(120)))
    check(paidAfter.noPlanSince == nil && paidAfter.state == .expired, "…a plan seen while expired: no first day kept")
    // no sign-in at all while there is no plan: that is the state ("no sign-in"); no plan is over (nothing to look at)
    var gone = machine()
    _ = gone.handle(.adoptNoPlan(since: t0))
    _ = tick(&gone, t0)
    _ = gone.handle(.signInRead(.notFound, generation: 0, now: t0))
    check(gone.state == .noLogin && gone.noPlanSince == nil, "no sign-in any more: the sign-in state shows, no first day kept")
    // the folder moved: no plan is forgotten, and the state goes with it
    var moved = reading()
    _ = moved.handle(looked(facts(.none), t0))
    _ = moved.handle(.folderMoved(now: t1))
    check(moved.state == .idle && moved.noPlanSince == nil && moved.planFacts == nil, "the folder moved: not \"no plan\" any more (no state left without its day)")
    // a status line written before the first day and the last look is the last plan's: not believed; a newer one is Claude Code
    // reading limits, so there is a plan: it ends no plan
    func lineAt(_ at: Date) -> Usage {
        Usage(fiveHour: 3, fiveHourResets: t0.addingTimeInterval(7200), weekly: 4, weeklyResets: t0.addingTimeInterval(86400), fetchedAt: at, source: "status line")
    }
    var viaLine = reading()
    _ = viaLine.handle(looked(facts(.none), t0.addingTimeInterval(100)))
    let oldLine = viaLine.handle(.tick(now: t0.addingTimeInterval(160), statusLine: lineAt(t0.addingTimeInterval(50)), folderThere: true))
    check(viaLine.usage == nil && viaLine.state == .noPlan && !has(oldLine, { if case .numbersTaken = $0 { return true }; return false }),
          "a status line older than the look: no numbers, still no plan")
    let newLine = viaLine.handle(.tick(now: t0.addingTimeInterval(200), statusLine: lineAt(t0.addingTimeInterval(190)), folderThere: true))
    check(viaLine.state == .ok && viaLine.usage?.fiveHour == 3 && viaLine.noPlanSince == nil && newLine.first == .planBack,
          "a status line newer than the first day and the last look: its numbers are taken, no plan ends: \(newLine)")
    // Refresh now, a changed sign-in record and a renewal look at the plan at once (not at the hour)
    for (what, event) in [("Refresh now", ReaderMachine.Event.refreshRequested), ("read now", .readNow),
                          ("a changed sign-in record", .signInRecordChanged(now: t0.addingTimeInterval(7200), floor: 0)),
                          ("a renewal that ended", .renewEnded(note: "", generation: 0))] {
        var w = reading()
        _ = w.handle(looked(facts(.none), t0))
        _ = tick(&w, t0.addingTimeInterval(1800))       // (nothing: the hour isn't up)
        _ = w.handle(event)
        check(w.nextPlanCheck == .distantPast, "no plan: \(what) looks at the plan at once")
    }
    // after a sign-in switch the first lookups can still be the OLD account's (the store holds its sign-in for a moment): the
    // plan facts that come with such a reply are not the folder's, so they judge nothing; the right account's do
    var sw = machine()
    _ = sw.handle(.folderLooked(changed: true, seen: pat, now: t0))
    _ = tick(&sw, t0); _ = sw.handle(.signInRead(token, generation: 1, now: t0))
    let oldAcct = sw.handle(.lookupAnswer(email: "old@example.com", key: "k1", asked: t0, generation: 1, expected: "new@example.com", now: t0.addingTimeInterval(1)))
    check(oldAcct.contains(.signInNotThereYet), "the lookup named the old account after a switch: not there yet")
    let oldFacts = sw.handle(.planLooked(facts(.none), key: "k1", asked: t0, generation: 1, now: t0.addingTimeInterval(1)))
    check(!has(oldFacts, isBegan) && sw.state != .noPlan && sw.planFacts == nil, "…its plan facts are the old account's: dropped, not no plan")
    _ = sw.handle(.lookupAnswer(email: "new@example.com", key: "k1", asked: t0, generation: 1, expected: "new@example.com", now: t0.addingTimeInterval(60)))
    let newFacts = sw.handle(.planLooked(facts(.none), key: "k1", asked: t0, generation: 1, now: t0.addingTimeInterval(60)))
    check(has(newFacts, isBegan) && sw.state == .noPlan, "…then the new account's facts judge it")

    // --- the record
    var rec = StatusRecord(state: "noPlan")
    rec.noPlanSince = t0; rec.weekly = 40; rec.fiveHour = 12; rec.plan = "Max"; rec.noFiveHour = true; rec.updatedAt = t0
    let back2 = StatusCodec.decode(StatusCodec.encode(rec)!)
    check(back2?.noPlanSince == t0 && back2?.state == "noPlan" && back2?.noPlan == true, "the record keeps \"noPlan\" and noPlanSince through its codec")
    let cur = rec.current(now: t0)
    check(cur.weekly == nil && cur.fiveHour == nil && cur.plan == nil && cur.noFiveHour == nil && cur.noPlanSince == t0 && cur.signedIn, "no plan: no numbers and no plan name shown, signed in still")
    check(StatusCodec.decode(Data(#"{"state":"ok"}"#.utf8))?.noPlanSince == nil && StatusCodec.decode(StatusCodec.encode(StatusRecord(state: "ok"))!)?.noPlan == false,
          "a record without the field decodes with it empty")
}

// ============ the second channel through the reader's seam (Claude Code asked when a direct read fails; never a real `claude`) ============
do {
    let ownSeam = UsageReader.claudeUsageSeam
    UsageReader.testPoster = { _, _, _, _, _ in 0 }
    let ownAnnounce = Store.announceStatus
    Store.announceStatus = { _ in }                     // (the record's save would post the real notice)
    let mine = Seat(account: uuid(81), organization: uuid(91), email: "fb@example.com")
    let theirs = Seat(account: uuid(82), organization: uuid(91), email: "someone-else-entirely@example.com")
    func writeSeat(_ dir: String, _ s: Seat, startups: Int = Int.random(in: 1...999)) {
        mkdir(dir)
        let j: [String: Any] = ["numStartups": startups,
                                "oauthAccount": ["accountUuid": s.account, "organizationUuid": s.organization ?? "", "emailAddress": s.email ?? ""]]
        try? JSONSerialization.data(withJSONObject: j).write(to: URL(fileURLWithPath: dir + "/.claude.json"))
    }
    let busy429 = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: nil, headerFields: nil)
    var made = 0
    let fbToken = "fb-made-up-token", fbKey = Account.sha8(fbToken)
    /// A reader on its own folder, signed in to `mine`: the kept sign-in (the token above, as readSignIn keeps it, with the
    /// record's count of who it named then) whose key has its account looked up.
    func fbReader() -> (reader: UsageReader, dir: String) {
        made += 1
        let dir = home + "/.claude-fb-\(made)"
        writeSeat(dir, mine)
        var e = AccountEntry(id: "fb-test-\(made)", name: "Fb", label: "FB", configDir: dir)
        e.seat = mine
        let r = UsageReader(e, defaults: UserDefaults(suiteName: "cl-audit-fb-test-\(getpid())-\(made)")!, startIn: 3600)
        r.keepForChecks(token: fbToken)
        r.profileFound("fb@example.com", key: fbKey)
        return (r, dir)
    }
    var asked: [(path: String, wanted: Bool)] = []
    var claudeRuns = 0
    var saysNoLimits = false              // the run answers, successfully, with no limits (a folder with no plan, or no sign-in)
    /// The seam as the app's own ask is (UsageReader.claudeUsageSeam): `wanted` asked first (`honorWanted`: a no starts nothing, and `done` gets nil),
    /// else the run's answer; `whileQueued` is what happens while the ask waits for its turn, `beforeAnswer` what happens on
    /// the Mac while claude runs.
    func claudeGives(_ answer: @escaping (String) -> Usage?, whileQueued: @escaping () -> Void = {}, beforeAnswer: @escaping () -> Void = {},
                     honorWanted: Bool = false) {
        UsageReader.claudeUsageSeam = { folder, wanted, done in
            whileQueued()
            let w = wanted()
            asked.append((folder.path, w))
            if honorWanted, !w { done(nil, false); return }
            claudeRuns += 1
            beforeAnswer()
            done(answer(folder.path), saysNoLimits)
        }
    }
    func claudeNumbers(_ week: Double) -> Usage {
        Usage(fiveHour: 5, fiveHourResets: Date().addingTimeInterval(3600), weekly: week, weeklyResets: Date().addingTimeInterval(86400),
              fetchedAt: Date(), source: UsageReader.claudeSource)
    }

    // numbers from Claude Code: the reading, named as its source, ok, no backoff
    let a = fbReader()
    claudeGives { _ in claudeNumbers(33) }
    a.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: a.reader.generation, key: fbKey)
    check(asked.count == 1 && asked[0].path == a.dir && asked[0].wanted, "a 429: Claude Code is asked once, on the profile's folder, still wanted")
    check(a.reader.state == .ok && a.reader.usage?.weekly == 33 && a.reader.usage?.source == "Claude Code" && !a.reader.failing
          && a.reader.machine.backoff == 0, "its numbers: the reading, from \"Claude Code\", ok, no backoff")
    check(Store.status("fb-test-1")?.weekly == 33 && Store.status("fb-test-1")?.source == "Claude Code", "…and the saved record says so")
    a.reader.stop()

    // nothing from Claude Code: the 429's backoff
    let b = fbReader()
    asked = []
    claudeGives { _ in nil }
    b.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: b.reader.generation, key: fbKey)
    check(asked.count == 1 && b.reader.state == .rateLimited && b.reader.failing && b.reader.machine.backoff == 120 && b.reader.usage == nil
          && !b.reader.machine.inFlight, "no numbers from Claude Code: busy, the 2-minute backoff, asked no second time")
    b.reader.stop()

    // the folder signed in to another account while Claude Code was asked: its numbers are never filed
    let c = fbReader()
    asked = []
    claudeGives({ _ in claudeNumbers(91) }, beforeAnswer: { writeSeat(c.dir, theirs) })
    c.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: c.reader.generation, key: fbKey)
    check(asked.count == 1 && c.reader.usage == nil && c.reader.state == .rateLimited && c.reader.machine.backoff == 120
          && Store.status("fb-test-3")?.weekly == nil, "the folder's sign-in changed meanwhile: the numbers aren't taken, the 429 stands")

    // the reader removed while it waits: not wanted any more (the run would not start)
    let d = fbReader()
    asked = []
    claudeRuns = 0
    claudeGives({ _ in claudeNumbers(1) }, whileQueued: { d.reader.stop() }, honorWanted: true)
    d.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: d.reader.generation, key: fbKey)
    check(asked.count == 1 && !asked[0].wanted && claudeRuns == 0 && d.reader.usage == nil,
          "a reader that was stopped while the ask waited: not wanted, no run starts")

    // Claude Code's ordinary rewrite of .claude.json while it runs (the same seat, its counters moving): the numbers are taken
    let e1 = fbReader()
    asked = []; claudeRuns = 0
    claudeGives({ _ in claudeNumbers(52) }, beforeAnswer: { writeSeat(e1.dir, mine, startups: 424_242) })
    e1.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: e1.reader.generation, key: fbKey)
    check(asked.count == 1 && asked[0].wanted && claudeRuns == 1 && e1.reader.state == .ok && e1.reader.usage?.weekly == 52
          && e1.reader.usage?.source == "Claude Code", "the record rewritten by Claude Code, the same seat: the numbers are taken")
    e1.reader.stop()

    // the folder switched to another account after the sign-in was kept and before the direct read failed: Claude Code would
    // answer for the new account, so it is not asked (a run that was asked anyway has its answer refused)
    let f1 = fbReader()
    asked = []; claudeRuns = 0
    writeSeat(f1.dir, theirs)
    claudeGives({ _ in claudeNumbers(93) }, honorWanted: true)
    f1.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: f1.reader.generation, key: fbKey)
    check(asked.count == 1 && !asked[0].wanted && claudeRuns == 0 && f1.reader.usage == nil && f1.reader.state == .rateLimited
          && f1.reader.machine.backoff == 120 && Store.status("fb-test-6")?.weekly == nil,
          "switched before the direct read failed: Claude Code is not run, nothing is filed under the old key, the 429 stands")
    let f2 = fbReader()
    asked = []; claudeRuns = 0
    writeSeat(f2.dir, theirs)
    claudeGives({ _ in claudeNumbers(93) })                      // (a run that starts anyway)
    f2.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: f2.reader.generation, key: fbKey)
    check(asked.count == 1 && !asked[0].wanted && claudeRuns == 1 && f2.reader.usage == nil && f2.reader.state == .rateLimited
          && f2.reader.machine.backoff == 120 && Store.status("fb-test-7")?.weekly == nil,
          "…and when it runs anyway, its answer is refused")
    f1.reader.stop(); f2.reader.stop()

    // no plan, end to end through the reader: a 429, Claude Code answering with no limits, the profile reply not settling it
    // (no flags): the record says "noPlan" with its first day, no numbers, nothing busy, and the profile is asked, not the usage
    let ownProfile = UsageReader.profileSeam
    var profileAsks = 0
    UsageReader.profileSeam = { _, done in
        profileAsks += 1
        done(Data(#"{"account":{"uuid":"00000000-0000-4000-8000-000000000081","email_address":"fb@example.com"},"organization":{"organization_type":"claude_free"}}"#.utf8), true)
    }
    let g = fbReader()
    asked = []; claudeRuns = 0
    saysNoLimits = true
    claudeGives { _ in nil }
    g.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: g.reader.generation, key: fbKey)
    spin()
    saysNoLimits = false
    let gRec = Store.status("fb-test-8")
    check(asked.count == 1 && profileAsks == 1 && g.reader.state == .noPlan && !g.reader.failing && g.reader.machine.noPlanSince != nil,
          "a 429, Claude Code with no limits, the profile not settling it: the reader's state is no plan")
    // (the record keeps whole seconds)
    check(gRec?.state == "noPlan" && abs(gRec?.noPlanSince?.timeIntervalSince(g.reader.machine.noPlanSince ?? .distantPast) ?? 99) < 1
          && gRec?.weekly == nil && gRec?.problem == nil,
          "…and the saved record says noPlan, since when, with no numbers and no busy words: \(gRec?.state ?? "nil") \(String(describing: gRec?.noPlanSince)) vs \(String(describing: g.reader.machine.noPlanSince)) \(String(describing: gRec?.problem))")
    // a 429 where Claude Code fails outright (no `claude`): busy, as ever, and no profile look
    let h = fbReader()
    profileAsks = 0
    claudeGives { _ in nil }
    h.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: h.reader.generation, key: fbKey)
    spin()
    check(h.reader.state == .rateLimited && profileAsks == 0 && Store.status("fb-test-9")?.state == "rateLimited", "a 429 and no answer from Claude Code: busy, the profile not asked")
    // a profile reply that names another address than the folder's (right after a switch the store can hold the old sign-in): its
    // plan facts are not this account's, so it is not "no plan"
    UsageReader.profileSeam = { _, done in
        profileAsks += 1
        done(Data(#"{"account":{"uuid":"00000000-0000-4000-8000-000000000082","email_address":"someone-else-entirely@example.com"},"organization":{"organization_type":"claude_free"}}"#.utf8), true)
    }
    let k = fbReader()
    profileAsks = 0
    saysNoLimits = true
    claudeGives { _ in nil }
    k.reader.finish(data: nil, response: busy429, error: nil, asked: Date(), gen: k.reader.generation, key: fbKey)
    spin()
    saysNoLimits = false
    check(profileAsks == 1 && k.reader.state != .noPlan && k.reader.machine.noPlanSince == nil && Store.status("fb-test-10")?.state != "noPlan",
          "another account's profile reply: its plan facts are dropped, not no plan (state \(k.reader.state))")
    // a saved "no plan" is adopted at the start only when the record says whose it was (as saved numbers are)
    UsageReader.profileSeam = { _, done in done(nil, false) }
    for (what, login, adopted) in [("a record that names the account", Optional("fb@example.com"), true), ("a record that names none", nil, false)] {
        var saved = StatusRecord(state: "noPlan"); saved.noPlanSince = Date().addingTimeInterval(-86400); saved.loginEmail = login
        let id = "fb-test-\(made + 1)"
        _ = Store.writeStatus(id, saved)
        let a = fbReader()
        check((a.reader.state == .noPlan) == adopted, "a saved \"no plan\" for \(what): \(adopted ? "adopted" : "not adopted") (state \(a.reader.state))")
        a.reader.stop()
    }
    g.reader.stop(); h.reader.stop(); k.reader.stop()
    UsageReader.profileSeam = ownProfile

    // a 429 that names a time to come back is kept to by the schedule and Refresh now, with no shared records at all
    let ownUsage = UsageReader.usageSeam
    var asks = 0
    let until = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "900"])
    let fine = HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)
    var reply: (Data?, HTTPURLResponse?) = (nil, until)
    UsageReader.usageSeam = { _, done in asks += 1; done(reply.0, reply.1, nil) }
    claudeGives { _ in nil }
    let m = fbReader()
    func again(_ event: ReaderMachine.Event, fresh: Bool = false) {
        m.reader.sendForChecks(event, fresh: fresh)
        m.reader.sendForChecks(.signInRead(.token(key: fbKey, expiresAt: nil, plan: nil), generation: m.reader.generation, now: Date()))
        spin()
    }
    again(.readNow)
    check(asks == 1 && m.reader.state == .rateLimited && !m.reader.machine.inFlight, "a 429 with a Retry-After")
    again(.readNow); again(.refreshRequested, fresh: true)
    check(asks == 1 && !m.reader.machine.inFlight && m.reader.state == .rateLimited, "neither the schedule nor Refresh now asks before it (\(asks))")
    m.reader.save()
    check(Store.status(m.reader.id)?.nextTry.map { abs($0.timeIntervalSinceNow - 900) < 60 } == true, "…and the next try is said by it")
    // another account in the folder: its reads aren't held back by the old one's deadline
    writeSeat(m.dir, theirs)
    m.reader.sendForChecks(.folderLooked(changed: true, seen: theirs, now: Date()))
    m.reader.keepForChecks(token: fbToken)
    reply = (Data(#"{"seven_day":{"utilization":3}}"#.utf8), fine)
    again(.readNow, fresh: true)
    check(asks == 2, "another account signed in: asked at once (\(asks))")
    m.reader.stop()
    UsageReader.usageSeam = ownUsage

    UsageReader.claudeUsageSeam = ownSeam
    UsageReader.testPoster = nil
    Store.announceStatus = ownAnnounce
}

// ============ another program's numbers in the record (StatusRecord.numbersShared, limitTimes) ============
do {
    var s = StatusRecord(state: "noLogin")
    s.fiveHour = 10; s.weekly = 20; s.updatedAt = t0; s.weeklyResets = t0.addingTimeInterval(86400)
    let ages = StatusAges.of(pollMinutes: 5)
    check(s.current(now: t0).weekly == nil && !s.headline(now: t0, ages: ages).numbers(), "the reader's own numbers go with its sign-in")
    s.numbersShared = true; s.limitTimes = ["mfable": t0.addingTimeInterval(-1801), "wk": t0.addingTimeInterval(-60)]
    let kept = StatusCodec.decode(StatusCodec.encode(s)!)!
    let d = ProfileDisplay.of(kept, ages: ages, source: "", now: t0)
    check(kept.numbersShared == true && kept.limitTimes == s.limitTimes && kept.current(now: t0).weekly == 20 && d.usage?.weekly == 20 && d.sign == .signedOut && d.key == .logIn && kept.needsLogin,
          "another program's stay, through the codec, and the sign-in is still said to be gone")
    check(kept.oldLimits(pollMinutes: 5, now: t0) == ["mfable"], "a limit seen longer ago than the grey threshold is old by itself")
    var none = kept; none.dropNumbers()
    check(none.numbersShared == nil && none.limitTimes == nil && StatusCodec.decode(Data(#"{"state":"ok"}"#.utf8))?.limitTimes == nil, "both go with the numbers, and an older record has neither")
    s.state = "noPlan"
    check(s.current(now: t0).weekly == nil, "a plan that ended shows no numbers, whoever measured them")
}

// ============ 10. the status record, its codec, and a profile's small picture (StatusFace) ============
do {
    let ann = "ann@example.com", bob = "bob@example.com"
    func record(state: String = "ok", five: Double? = 12, week: Double? = 40, age: TimeInterval = 60, fiveIn: TimeInterval = 3600,
                weekIn: TimeInterval = 2 * 86400, login: String? = ann, expected: String? = ann, resolved: ResolvedAccount? = nil) -> StatusRecord {
        var s = StatusRecord(state: state); s.loginEmail = login; s.expectedEmail = expected; s.fiveHour = five; s.weekly = week
        s.fiveHourResets = t0.addingTimeInterval(fiveIn); s.weeklyResets = t0.addingTimeInterval(weekIn)
        s.updatedAt = t0.addingTimeInterval(-age); s.numbersOwner = login; s.numbersAccount = uuid(1); s.resolved = resolved
        return s
    }
    let own = ResolvedAccount(account: uuid(1), email: ann, fromApp: true, numbersFor: ann, differs: false, line: nil, lit: true,
                              clash: nil, at: t0, codeAccount: uuid(1), codeName: ann)
    let split = ResolvedAccount(account: uuid(1), email: ann, fromApp: true, numbersFor: bob, differs: true, line: "split", lit: true,
                                clash: nil, at: t0, codeAccount: uuid(2), codeName: bob)

    // the codec: sorted keys, seconds since 1970, empty fields left out; an older record (fewer keys) decodes; unknown keys skipped
    let fresh = record(resolved: own)
    let bytes = StatusCodec.encode(fresh)
    let text = bytes.map { String(decoding: $0, as: UTF8.self) } ?? ""
    check(StatusCodec.decode(bytes ?? Data()) == fresh && !text.contains("credits") && text.contains("\"fiveHour\":12")
          && text.range(of: "\"expectedEmail\".*\"fiveHour\"", options: .regularExpression) != nil,
          "the codec: a round trip, empty fields left out, sorted keys")
    let older = StatusCodec.decode(Data(#"{"state":"ok","weekly":40,"updatedAt":1800000000,"someday":1}"#.utf8))
    check(older?.weekly == 40 && older?.resolved == nil && older?.updatedAt == t0, "an older record decodes; a key it doesn't know is skipped")
    check(StatusCodec.decode(Data("{ not json".utf8)) == nil, "not a record: nil")
    var wild = record(); wild.fiveHour = 1e300; wild.weekly = -5; wild.fiveHourResets = t0.addingTimeInterval(1e300); wild.updatedAt = t0
    let tame = StatusCodec.drawable(wild, now: t0)
    check(tame.fiveHour == nil && tame.weekly == nil && tame.fiveHourResets == nil && tame.weeklyResets != nil && tame.updatedAt == t0
          && StatusCodec.drawable(record(five: 1000), now: t0).fiveHour == 1000,
          "drawable: a percent outside 0–1,000 or a time over 100 years away is left out; 1,000 % kept")

    // the line as a fact: the record keeps `codeUsageLine` and `splitLine`, never the sentence; they round-trip, and a record
    // from before them decodes with them empty
    let wu = "wu@example.com", zed = "zedekiah@example.com"
    var facts = ResolvedAccount(account: uuid(1), email: zed, fromApp: true, numbersFor: wu, differs: true, line: nil, lit: true,
                                clash: nil, at: t0, codeAccount: uuid(2), codeName: wu)
    facts.codeUsageLine = true; facts.splitLine = true
    let factRecord = record(login: wu, expected: wu, resolved: facts)
    let factBack = StatusCodec.decode(StatusCodec.encode(factRecord) ?? Data())
    check(factBack == factRecord && factBack?.resolved?.codeUsageLine == true && factBack?.resolved?.splitLine == true
          && factBack?.resolved?.line == nil, "the new fields round-trip (codeUsageLine, splitLine), the sentence kept nowhere")
    let beforeFacts = StatusCodec.decode(Data(#"{"state":"ok","resolved":{"fromApp":true,"differs":false,"lit":true,"at":1800000000}}"#.utf8))
    check(beforeFacts?.resolved?.codeUsageLine == nil && beforeFacts?.resolved?.splitLine == nil && beforeFacts?.resolved?.lit == true,
          "a record from before the new fields decodes with them empty")

    // an old record carries the sentence "Usage: Claude Code on <address>" in `line`: once read, no address reaches the display
    // value or its note, only the fact is kept
    let ages5 = StatusAges.of(pollMinutes: 5)
    let sentence = ResolvedAccount.usageOnPrefix + wu
    let oldLine = ResolvedAccount(account: uuid(1), email: nil, fromApp: true, numbersFor: nil, differs: false, line: sentence, lit: true,
                                  clash: nil, at: t0, codeAccount: uuid(2), codeName: wu)
    let oldRecord = record(login: zed, expected: zed, resolved: oldLine)
    check(oldRecord.resolved?.line?.contains(wu) == true
          && !String(describing: ProfileDisplay.of(oldRecord, ages: ages5, source: "reader", now: t0)).contains(wu),
          "an old record that never went through the codec (its sentence holds the address): ProfileDisplay.of migrates it too, no address")
    let migrated = StatusCodec.decode(StatusCodec.encode(oldRecord) ?? Data())
    let migratedText = migrated.map { String(describing: ProfileDisplay.of($0, ages: ages5, source: "reader", now: t0)) } ?? wu
    check(migrated?.resolved?.line == nil && migrated?.resolved?.codeUsageLine == true && migrated?.resolved?.codeName == wu
          && !migratedText.contains(wu) && !migratedText.contains(ResolvedAccount.usageOnPrefix)
          && StatusCodec.drawable(oldRecord, now: t0).resolved?.line == nil,
          "an old record's sentence: after decode and drawable, no address in the display value or its note; the fact kept")
    // no name to build the sentence from: the line is dropped and no fact is claimed; any other line stays as it is
    var nameless = oldLine; nameless.codeName = nil
    var other = oldLine; other.line = "Another line"
    check(StatusCodec.drawable(record(resolved: nameless), now: t0).resolved.map { $0.line == nil && $0.codeUsageLine == nil } == true
          && StatusCodec.drawable(record(resolved: other), now: t0).resolved?.line == "Another line"
          && StatusCodec.drawable(record(resolved: other), now: t0).resolved?.codeUsageLine == nil,
          "an old sentence with no account name is dropped (no fact claimed); another line is left alone")
    // the app's builder says the fact in its words (the kit stays wordless)
    let built = ProfileDisplay.of(StatusCodec.drawable(oldRecord, now: t0), ages: ages5, source: "reader", now: t0,
                                  lineText: { $0.codeUsageLine == true ? "built for \($0.codeName ?? "-")" : $0.line })
    check(String(describing: built).contains("built for \(wu)"), "ProfileDisplay.of: the app's builder says the fact as the note")

    // the JSON keys are the shape every reader and writer shares: the exact list, so a renamed or dropped key is seen at once
    func keyList<T: Encodable>(_ v: T) -> [String] {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        return ((try? JSONSerialization.jsonObject(with: enc.encode(v)) as? [String: Any])?.keys.sorted()) ?? []
    }
    var all = StatusRecord(state: "ok")
    all.loginEmail = wu; all.expectedEmail = wu; all.fiveHour = 1; all.weekly = 2; all.updatedAt = t0; all.renewNote = "n"
    all.fiveHourResets = t0; all.weeklyResets = t0; all.plan = "p"; all.source = "s"; all.problem = "q"; all.renewing = false
    all.scoped = [ScopedLimit(name: "m", percent: 1, resets: t0)]; all.credits = Credits(enabled: true, used: 1, cap: 2, currency: "USD", out: false)
    all.noFiveHour = false; all.resolved = facts; all.numbersOwner = wu; all.numbersAccount = uuid(1); all.numbersOrganization = "o"
    all.ownerUnconfirmed = false
    var allResolved = facts
    allResolved.line = "l"; allResolved.clash = "c"; allResolved.recordTooLarge = false; allResolved.readStale = false
    allResolved.switchWaits = false; allResolved.clashID = "i"; allResolved.codeOrganization = "o"
    check(keyList(all) == ["credits", "expectedEmail", "fiveHour", "fiveHourResets", "loginEmail", "noFiveHour", "numbersAccount",
                           "numbersOrganization", "numbersOwner", "ownerUnconfirmed", "plan", "problem", "renewNote", "renewing", "resolved",
                           "scoped", "source", "state", "updatedAt", "weekly", "weeklyResets"],
          "StatusRecord's JSON keys: \(keyList(all))")
    check(keyList(allResolved) == ["account", "at", "clash", "clashID", "codeAccount", "codeName", "codeOrganization", "codeUsageLine",
                                   "differs", "email", "fromApp", "line", "lit", "numbersFor", "readStale", "recordTooLarge", "splitLine",
                                   "switchWaits"],
          "ResolvedAccount's JSON keys: \(keyList(allResolved))")
    check(keyList(ScopedLimit(name: "m", percent: 1, resets: t0)) == ["name", "percent", "resets"],
          "ScopedLimit's JSON keys: \(keyList(ScopedLimit(name: "m", percent: 1, resets: t0)))")
    let fullCredits = Credits(enabled: true, used: 1, cap: 2, currency: "USD", out: false, spentAt: t0)
    check(keyList(fullCredits) == ["cap", "currency", "enabled", "out", "spentAt", "used"], "Credits' JSON keys, every one: \(keyList(fullCredits))")

    // the ages: the read interval (1 minute to a day), 5 minutes at least, plus a minute; grey after three reads, 30 min at least
    check(StatusAges.freshFor(pollMinutes: 5) == 360 && StatusAges.greyAfter(pollMinutes: 5) == 1800
          && StatusAges.freshFor(pollMinutes: 20) == 1260 && StatusAges.greyAfter(pollMinutes: 20) == 3600
          && StatusAges.freshFor(pollMinutes: .max) == TimeInterval(1440 * 60 + 60) && StatusAges.greyAfter(pollMinutes: .min) == 1800,
          "StatusAges: the formula, and an absurd interval clamped (no overflow)")

    // the look: its own defaults for keys it lacks or can't read; unknown keys skipped
    let dec = JSONDecoder()
    let bare = try? dec.decode(ProfileLook.self, from: Data("{}".utf8))
    let some = try? dec.decode(ProfileLook.self, from: Data(#"{"name":"Main","pollMinutes":20,"windowDot":"yes","colour":"red"}"#.utf8))
    check(bare == ProfileLook() && bare?.pollMinutes == 5 && bare?.windowDot == true && some?.name == "Main" && some?.pollMinutes == 20
          && some?.windowDot == true && some?.shownLabel == "MAIN" && ProfileLook(name: "Workplace", label: "").shownLabel == "WORKPL"
          && ProfileLook(name: "Main", label: "M1").shownLabel == "M1",
          "ProfileLook: defaults for missing or unreadable keys, unknown ones skipped; the label from the name when it has none")

    // the picture, from the one display value
    let look = ProfileLook(name: "Main", label: "MAIN")
    func face(_ r: StatusRecord?, window: Bool = false, look l: ProfileLook = look) -> StatusFace {
        StatusFace.of(record: r, look: l, windowOpen: window, source: "reader", now: t0)
    }
    let f = face(fresh)
    check(f.label == "MAIN" && f.fiveHour == 12 && f.weekly == 40 && !f.grey && !f.otherAccount && f.full == nil && !f.windowOpen,
          "fresh, the profile's own: the numbers, not grey, nothing full")
    check(f.fiveHourElapsed.map { abs($0 - 80) < 0.001 } == true && f.weeklyElapsed.map { abs($0 - (5.0 / 7 * 100)) < 0.001 } == true,
          "the elapsed shares: an hour left of five is 80 %, two days left of seven")
    let old = face(record(age: 40 * 60, resolved: own))
    check(old.grey && old.weekly == 40, "40 minutes old: grey, the numbers still drawn")
    let full = face(record(five: 100, fiveIn: 3 * 3600, resolved: own))
    check(full.full?.kind == .fiveHour && full.full?.resets == t0.addingTimeInterval(3 * 3600), "a fresh full 5-hour limit: the full limit, with its reset")
    check(face(record(five: 100, age: 10 * 60, fiveIn: 3 * 3600, resolved: own)).full == nil, "the same read 10 minutes ago: nothing full")
    let splitFace = face(record(login: bob, resolved: split))
    check(splitFace.fiveHour == nil && splitFace.weekly == nil && splitFace.grey, "a split (the numbers another account's): no numbers on the picture")
    // an older build's record with a clash (one profile per account, before shared seats): decoded only, the split still shows
    var clashed = split; clashed.clash = "Home"; clashed.clashID = "home"
    let clashedRecord = record(login: bob, resolved: clashed)
    let clashedShown = ProfileDisplay.of(StatusCodec.decode(StatusCodec.encode(clashedRecord) ?? Data()), ages: StatusAges.of(pollMinutes: 5),
                                         source: "reader", now: t0)
    check(clashedRecord.resolved?.owner(reading: nil, unconfirmed: false).elsewhere == false
          && clashedShown.split != nil && clashedShown.clash == nil && clashedShown.usage == nil
          && StatusCodec.decode(StatusCodec.encode(clashedRecord) ?? Data())?.resolved?.clashID == "home",
          "an older record's clash: decoded, never used: the split still shows (no clash, no numbers)")
    check(face(record(login: bob, resolved: clashed)) == splitFace, "...and the picture is the split's, as without the clash")
    // the split for a caller that names the numbers' own account (splitShowsNumbersOwner): its numbers, level, grey and full
    let named = StatusAges.of(pollMinutes: 5, splitShowsNumbersOwner: true)
    let namedSplit = ProfileDisplay.of(record(login: bob, resolved: split), ages: named, source: "reader", now: t0)
    check(namedSplit.split != nil && namedSplit.none == nil && namedSplit.usage?.fiveHour == 12 && namedSplit.usage?.weekly == 40
          && namedSplit.level(40) == .green && !namedSplit.grey && namedSplit.full == nil,
          "splitShowsNumbersOwner: the split still said, its numbers shown (no 'none'), coloured, not grey")
    let namedFull = ProfileDisplay.of(record(five: 100, fiveIn: 3 * 3600, login: bob, resolved: split), ages: named, source: "reader", now: t0)
    check(namedFull.full?.kind == .fiveHour && namedFull.heldBack?.window == .fiveHour,
          "...a fresh full limit there acts as the numbers' own account's (full, held back)")
    let namedOld = ProfileDisplay.of(record(age: 40 * 60, login: bob, resolved: split), ages: named, source: "reader", now: t0)
    check(namedOld.grey && namedOld.usage?.weekly == 40, "...old numbers there grey, as anywhere")
    check(ProfileDisplay.of(record(login: bob, resolved: clashed), ages: named, source: "reader", now: t0).usage?.weekly == 40,
          "...an older record's clash changes nothing there either")
    check(ProfileDisplay.of(record(login: bob, resolved: split), ages: StatusAges.of(pollMinutes: 5), source: "reader", now: t0).usage == nil,
          "off (the default): the split shows no numbers, as before")
    // with the opt-in and no numbers in the split, the real reason shows (never .split)
    let namedNone = ProfileDisplay.of(record(five: nil, week: nil, login: bob, resolved: split), ages: named, source: "reader", now: t0)
    check(namedNone.usage == nil && namedNone.none == .notRead && namedNone.split != nil,
          "the opt-in on, the split with nothing read: none says not read, not the split")
    let namedHiddenAges = Headline.Ages(freshFor: 360, hiddenAfter: 3600, splitShowsNumbersOwner: true)
    let namedHidden = ProfileDisplay.of(record(age: 2 * 3600, login: bob, resolved: split), ages: namedHiddenAges, source: "reader", now: t0)
    check(namedHidden.usage == nil && namedHidden.none == .hidden, "...and with numbers hidden by age: none says hidden")
    let namedOldFull = ProfileDisplay.of(record(five: 100, age: 20 * 60, fiveIn: 3 * 3600, login: bob, resolved: split), ages: named, source: "reader", now: t0)
    check(namedOldFull.usage?.fiveHour == nil && namedOldFull.usage?.weekly == 40 && namedOldFull.full == nil,
          "...an old full limit left out there, as for the numbers' own account (it can't act)")
    // dated fulls kept (cl_quick's kind of ages) with the opt-in: past hiddenAfter the dated full and what holds it back show
    let namedDated = Headline.Ages(freshFor: 300, hiddenAfter: 3600, datedFullStays: true, splitShowsNumbersOwner: true)
    let namedDatedShown = ProfileDisplay.of(record(five: 100, age: 2 * 3600, fiveIn: 3 * 3600, login: bob, resolved: split), ages: namedDated,
                                            source: "reader", now: t0)
    check(namedDatedShown.usage?.fiveHour == 100 && namedDatedShown.usage?.weekly == nil && namedDatedShown.heldBack?.window == .fiveHour
          && namedDatedShown.full == nil && namedDatedShown.split != nil,
          "the opt-in with dated fulls: past the hour the dated full still shows in the split, holding it back, never acting")
    let shownRec = record(five: 100, age: 2 * 3600, fiveIn: 3 * 3600, login: bob, resolved: split)
    let shownAnswer = shownRec.headline(now: t0, ages: namedDated)
    check(shownRec.shown(shownAnswer, now: t0).fiveHour == 100 && shownRec.shown(shownAnswer, now: t0).weekly == nil
          && record(login: bob, resolved: split).shown(record(login: bob, resolved: split).headline(now: t0, ages: StatusAges.of(pollMinutes: 5)), now: t0).weekly == nil,
          "StatusRecord.shown follows the opt-in (the dated full kept); off, the split drops the numbers")
    // the opt-in never overrides another reading, an unconfirmed owner, or a sign-in gone; split false stays the sign-in's own
    let ownerSplit = Headline.Owner(inUse: AccountIdentity(account: uuid(1), email: ann, organization: nil, source: .verified),
                                    signIn: AccountIdentity(account: uuid(2), email: bob, organization: nil, source: .verified), differs: true)
    let namedAnswer = Headline.of(ownerSplit, signedIn: true, readAt: t0.addingTimeInterval(-60), now: t0, ages: named)
    check(namedAnswer.numbers(split: false) && namedAnswer.numbers() && namedAnswer.plan(),
          "numbers(split: false) as before; with the opt-in numbers() too")
    var otherOwner = ownerSplit; otherOwner.readStale = true
    var unsureOwner = ownerSplit; unsureOwner.unconfirmed = true
    let otherAnswer = Headline.of(otherOwner, signedIn: true, readAt: t0, now: t0, ages: named)
    let unsureAnswer = Headline.of(unsureOwner, signedIn: true, readAt: t0, now: t0, ages: named)
    check(!otherAnswer.numbers() && !otherAnswer.plan() && unsureAnswer.split == nil && !unsureAnswer.acts
          && !Headline.of(ownerSplit, signedIn: false, readAt: t0, now: t0, ages: named).numbers(),
          "another reading, an unconfirmed owner (no split, never acting) and a sign-in gone still win over the opt-in")
    let out = face(record(state: "noLogin", resolved: own))
    check(out.fiveHour == nil && out.weekly == nil && out.grey, "signed out: no numbers, grey")
    check(face(record(login: bob, expected: ann)).otherAccount, "signed in to another account than the folder names: the warning")
    let none = face(nil)
    check(none.fiveHour == nil && none.weekly == nil && none.grey && none.full == nil && none.label == "MAIN", "no record yet: blank and grey")
    check(face(fresh, window: true).windowOpen && !face(fresh, window: true, look: ProfileLook(name: "Main", windowDot: false)).windowOpen
          && !face(fresh, window: false).windowOpen, "the window mark: only while the window runs and the look shows it")
    // the one display value: the record's own rules (an expired sign-in's numbers dropped, a passed reset has no percent)
    let display = ProfileDisplay.of(record(weekIn: -60, resolved: own), ages: look.ages, source: "reader", now: t0)
    check(display.usage?.weekly == nil && display.usage?.fiveHour == 12 && display.usage?.source == "reader",
          "ProfileDisplay.of: a passed reset has no percent; the caller's source words when the record names none")
    check(StatusFace.of(display, look: look, windowOpen: false, now: t0) == face(record(weekIn: -60, resolved: own)),
          "the picture from a display value is the picture from its record")
}

// ============ 4b2. finding accounts on this Mac: each source on a throwaway home with sample records ============
do {
    let h = home + "/finding"
    mkdir(h + "/.claude/backups"); mkdir(h + "/.claude-work/backups"); mkdir(h + "/.claude-switch/accounts/alt")
    mkdir(h + "/.claude-notes")
    let wu = uuid(201), zed = uuid(202), personal = uuid(251), team = uuid(252)
    // the default folder's record is in the home folder; its backups beside it and in ~/.claude/backups
    record(h + "/.claude.json", email: "wu@example.com", account: wu.uppercased(), org: personal, orgName: "Wu Personal", plan: "Max")
    record(h + "/.claude.json.backup.1700000000", email: "wu@example.com", account: wu, org: team, orgName: "Example Team")
    record(h + "/.claude/backups/.claude.json.backup.1", email: "zedekiah@example.com", account: zed, org: uuid(253))
    record(h + "/.claude-work/.claude.json", email: "zedekiah@example.com", account: zed, org: uuid(253), plan: "Pro")
    record(h + "/.claude-switch/accounts/alt/.claude.json", email: "wu@example.com", account: wu, org: team)
    write(h + "/.claude-notes/.claude.json", #"{"oauthAccount":{"accountUuid":"not-an-id","emailAddress":"wu@example.com","accessToken":"never-read"}}"#)
    try? fm.createSymbolicLink(atPath: h + "/.claude-linked", withDestinationPath: h + "/.claude-work")

    let def = AuthFolder(path: "~/.claude", home: h), work = AuthFolder(path: "~/.claude-work", home: h)
    check(AccountSources.folderRecordFiles(def) == [h + "/.claude.json", h + "/.claude/backups/.claude.json.backup.1", h + "/.claude.json.backup.1700000000"]
          && AccountSources.folderRecordFiles(work) == [h + "/.claude-work/.claude.json"],
          "a folder's record and its backups (the default folder's in the home folder too), names only")
    check(AccountSources.claudeFolders(home: h) == ["~/.claude", "~/.claude-linked", "~/.claude-notes", "~/.claude-work"],
          "the Claude Code folders in a home: ~/.claude first, then ~/.claude-*, a link to a folder too; never ~/.claude-switch")
    // a linked default folder (a dotfiles set-up): found, and it is the default folder, its backups read through the link
    let h2 = home + "/finding-linked"
    mkdir(h2 + "/dotfiles/claude/backups"); mkdir(h2 + "/real-work")
    try? fm.createSymbolicLink(atPath: h2 + "/.claude", withDestinationPath: h2 + "/dotfiles/claude")
    try? fm.createSymbolicLink(atPath: h2 + "/.claude-work", withDestinationPath: h2 + "/real-work")
    write(h2 + "/.claude-file", "not a folder")
    record(h2 + "/dotfiles/claude/backups/.claude.json.backup", email: "wu@example.com", account: wu, org: personal)
    let linkedDefault = AuthFolder(path: "~/.claude", home: h2)
    check(AccountSources.claudeFolders(home: h2) == ["~/.claude", "~/.claude-work"] && linkedDefault.isDefault
          && AccountSources.folderRecordFiles(linkedDefault) == [h2 + "/.claude.json", h2 + "/.claude/backups/.claude.json.backup"],
          "a linked ~/.claude and ~/.claude-*: found (never a file); the linked default folder's backups through the link")
    // backups by their exact names
    check(AccountSources.isBackupName(".claude.json.backup") && AccountSources.isBackupName(".claude.json.backup.1700000000123")
          && !AccountSources.isBackupName(".claude.json.backup.") && !AccountSources.isBackupName(".claude.json.backup.old")
          && !AccountSources.isBackupName(".claude.json.backupX") && !AccountSources.isBackupName(".claude.json.backup.1.2")
          && !AccountSources.isBackupName(".claude.json") && !AccountSources.isBackupName(".claude.json.backup.١٢٣"),
          "a backup's name: .claude.json.backup, or that, a dot and ASCII digits; nothing else")
    let homeFiles = AccountSources.homeRecordFiles(home: h)
    check(homeFiles.contains(h + "/.claude.json") && homeFiles.contains(h + "/.claude-work/.claude.json")
          && homeFiles.contains(h + "/.claude-switch/accounts/alt/.claude.json") && homeFiles.contains(h + "/.claude-linked/.claude.json"),
          "every record in the home: each ~/.claude* and the switch folder's accounts")
    let own = AccountSources.records(AccountSources.folderRecordFiles(def))
    check(own.map(\.accountID) == [wu, zed, wu] && own[0].organizationID == personal && own[0].email == "wu@example.com"
          && own[0].plan == "Max" && own[0].organizationName == "Wu Personal" && own[0].source == .record
          && own[1].source == .backup && own[2].organizationID == team,
          "the records' named fields: the id in its normal form, a backup told apart")
    let all = AccountSources.records(homeFiles)
    let notes = all.first { $0.path.hasSuffix(".claude-notes/.claude.json") }
    check(notes?.accountID == "not-an-id" && notes?.email == "wu@example.com" && notes?.seat == nil,
          "a record whose account id isn't UUID-shaped: kept with its address and plan (as cl_audit kept them), naming no seat; no token field exists")
    var odd = FoundAccounts(all.filter { $0.accountID == "not-an-id" })
    odd.add([FoundAccount(accountID: zed, organizationID: uuid(254), organizationType: "claude_max", source: .record, path: "r1")!,
             FoundAccount(accountID: zed, organizationID: uuid(254), organizationName: "Later Name", source: .record, path: "r2")!,
             FoundAccount(accountID: uuid(205), plan: " Max ", source: .record, path: "r3")!])
    check(odd.emails["not-an-id"] == "wu@example.com" && odd.seats == [SeatID(account: zed, organization: uuid(254))]
          && odd.organizationTypes[uuid(254)] == "claude_max" && odd.organizationNames[uuid(254)] == "Later Name"
          && odd.plans[uuid(205)] == " Max " && odd.idsAlone.isEmpty && odd.accounts == ["not-an-id", zed, uuid(205)],
          "an organisation's name and type each from its own first record (a type without a name lets a later name in); a plan as written; a record with no organisation is never an id alone; accounts in the order seen")
    odd.add([FoundAccount(accountID: zed, organizationID: uuid(254), organizationName: "Third Name", organizationType: "team",
                          source: .record, path: "r4")!])
    check(odd.organizationNames[uuid(254)] == "Later Name" && odd.organizationTypes[uuid(254)] == "claude_max",
          "...and once each is known, a later record changes neither")
    let nameFirst = FoundAccounts([FoundAccount(accountID: zed, organizationID: uuid(253), organizationName: "First Name", source: .record, path: "s1")!,
                                   FoundAccount(accountID: zed, organizationID: uuid(253), organizationName: "Other Name", organizationType: "team",
                                                source: .record, path: "s2")!])
    check(nameFirst.organizationNames[uuid(253)] == "First Name" && nameFirst.organizationTypes[uuid(253)] == "team",
          "the other way round: a name without a type lets a later type in, and keeps its name")
    check(FoundAccount(accountID: "", source: .record, path: "x") == nil
          && FoundAccount(accountID: uuid(206).uppercased(), organizationID: "", source: .record, path: "x")?.organizationID == nil,
          "a sighting needs an account id; an empty organisation is none; ids in their normal form")
    var found = FoundAccounts(own)
    found.add(AccountSources.records([work.recordPath]))
    check(found.seats == [SeatID(account: wu, organization: personal), SeatID(account: zed, organization: uuid(253)), SeatID(account: wu, organization: team)]
          && found.organization(of: wu.uppercased()) == personal && found.emails[zed] == "zedekiah@example.com"
          && found.plans[wu] == "Max" && found.plans[zed] == "Pro" && found.organizationNames[team] == "Example Team",
          "put together, first seen first: the record's organisation before a backup's; a later plan fills only what was missing")

    // the desktop app's sessions (an option: cl_audit's)
    let data = h + "/AppData"
    let code = data + "/claude-code-sessions/\(wu)/\(team)", agent = data + "/local-agent-mode-sessions/\(zed.uppercased())/\(uuid(253))"
    mkdir(code); mkdir(agent); mkdir(data + "/claude-code-sessions/not-an-id/\(team)")
    write(code + "/local_\(uuid(301)).json", "{}"); write(code + "/notes.txt", "x")
    write(agent + "/session.json", #"{"emailAddress":"zedekiah@example.com","messages":[]}"#)
    let used = Date(timeIntervalSince1970: 1_800_000_000)
    try? fm.setAttributes([.modificationDate: used], ofItemAtPath: code + "/local_\(uuid(301)).json")
    let sessions = AccountSources.appSessions(dataDir: data)
    check(sessions.count == 2 && sessions[0] == FoundAccount(accountID: wu, organizationID: team, lastUsed: used, source: .appSessions, path: code)
          && sessions[1].accountID == zed && sessions[1].email == "zedekiah@example.com" && sessions[1].source == .appAgentSessions,
          "the desktop app's sessions: UUID-named pairs, the last entry's date; an agent session's address")
    check(AccountSources.isEntryName("local_\(uuid(301)).json") && !AccountSources.isEntryName("notes.txt") && AccountSources.appSessions(dataDir: h + "/none").isEmpty,
          "entries by name; no data folder, no sessions")
    // agent records: bounded (1 MB by default), never through a link, never opened for an address already known
    let agent2 = data + "/local-agent-mode-sessions/\(uuid(207))/\(uuid(257))"
    mkdir(agent2)
    write(agent2 + "/big.json", #"{"emailAddress":"wu@example.com","pad":""# + String(repeating: "x", count: 2 << 20) + "\"}")
    write(h + "/outside.json", #"{"emailAddress":"zedekiah@example.com"}"#)
    try? fm.createSymbolicLink(atPath: agent2 + "/linked.json", withDestinationPath: h + "/outside.json")
    let s2 = AccountSources.appSessions(dataDir: data).first { $0.accountID == uuid(207) }
    check(s2 != nil && s2?.email == nil, "an agent record over 1 MB isn't opened, a linked one is never followed: no address")
    check(AccountSources.appSessions(dataDir: data, knownAccounts: [zed.uppercased()]).first { $0.accountID == zed }?.email == nil
          && AccountSources.appSessions(dataDir: data, records: -1).first { $0.accountID == zed }?.email == nil
          && AccountSources.appSessions(dataDir: data, max: -5).first { $0.accountID == zed }?.email == nil
          && AccountSources.appSessions(dataDir: data, max: 1 << 10).first { $0.accountID == zed }?.email == "zedekiah@example.com",
          "an account whose address is known: its records never opened; a negative count or size opens none; a small one still reads a small record")
    mkdir(h + "/AppDataRootLink")
    try? fm.createSymbolicLink(atPath: h + "/AppDataRootLink/claude-code-sessions", withDestinationPath: data + "/claude-code-sessions")
    check(AccountSources.appSessions(dataDir: h + "/AppDataRootLink").isEmpty,
          "a session root that is a link is never followed")

    // transcripts (an option: cl_audit's; it reads chats)
    mkdir(h + "/.claude-work/projects/p1")
    write(h + "/.claude-work/projects/p1/a.jsonl", #"{"type":"user","accountUuid":"\#(zed.uppercased())"}"# + "\n" + #"{"accountUuid":"\#(wu)"}"#)
    write(h + "/.claude-work/projects/p1/late.jsonl", String(repeating: " ", count: 70_000) + #"{"accountUuid":"\#(uuid(209))"}"#)
    check(mkfifo(h + "/.claude-work/projects/p1/pipe.jsonl", 0o600) == 0, "a FIFO made")
    let t = Date()
    let ids = AccountSources.transcriptAccounts(folder: work)
    check(Set(ids.map(\.accountID)) == [zed, wu] && ids.allSatisfy { $0.organizationID == nil && $0.source == .transcript }
          && Date().timeIntervalSince(t) < 2, "transcripts: ids alone, from each one's first 64 KB only, a FIFO skipped at once")
    found.add(ids)
    check(found.idsAlone.isEmpty && found.accounts == [wu, zed], "an id alone already seen by a seat adds nothing")
    found.add([FoundAccount(accountID: uuid(210), source: .transcript, path: "x")!])
    check(found.idsAlone == [uuid(210)] && found.accounts.last == uuid(210), "a new id alone is kept apart (no organisation known)")
    // the cap and the head with other transcripts present; links never followed out of the folder; negative sizes
    let p2 = h + "/.claude-work/projects/p2"
    mkdir(p2)
    write(p2 + "/newest.jsonl", #"{"accountUuid":"\#(uuid(211))"}"#)
    try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_900_000_000)], ofItemAtPath: p2 + "/newest.jsonl")
    check(AccountSources.transcriptAccounts(folder: work, cap: 1).map(\.accountID) == [uuid(211)],
          "the cap: only the newest transcripts are read")
    check(Set(AccountSources.transcriptAccounts(folder: work, head: 70).map(\.accountID)) == [uuid(211), zed]
          && AccountSources.transcriptAccounts(folder: work, cap: -1).isEmpty && AccountSources.transcriptAccounts(folder: work, head: -1).isEmpty,
          "the head: only the first bytes of each, whatever else is there; a negative cap or head reads nothing")
    mkdir(h + "/elsewhere/p")
    write(h + "/elsewhere/p/x.jsonl", #"{"accountUuid":"\#(uuid(212))"}"#)
    write(h + "/elsewhere/y.jsonl", #"{"accountUuid":"\#(uuid(213))"}"#)
    try? fm.createSymbolicLink(atPath: h + "/.claude-work/projects/linked", withDestinationPath: h + "/elsewhere/p")
    try? fm.createSymbolicLink(atPath: p2 + "/linked.jsonl", withDestinationPath: h + "/elsewhere/y.jsonl")
    let after = Set(AccountSources.transcriptAccounts(folder: work).map(\.accountID))
    check(!after.contains(uuid(212)) && !after.contains(uuid(213)) && after.contains(uuid(211)),
          "a linked project folder or transcript is never followed out of the folder")
    check(RecordFile.head(h + "/.claude-work/projects/p1/late.jsonl", bytes: 10)?.count == 10 && RecordFile.head(h + "/none", bytes: 10) == nil,
          "RecordFile.head: the first bytes whatever the size; nothing for a file that isn't there")
}


// ============ 5. the Keychain item: read with a fake `security` ============
do {
    let folder = AuthFolder(path: "/tmp/sample/.claude-work", home: home)
    var asked: [[String]] = []
    func fake(_ answers: [String: (Int32, String)]) -> KeychainSignIn.Tool {
        return { args in
            asked.append(args)
            let service = args[args.firstIndex(of: "-s")! + 1]
            let key = service + (args.contains("-a") ? "|user" : "|any")
            let a = answers[key] ?? (KeychainSignIn.notFoundStatus, "")
            return (a.0, Data(a.1.utf8))
        }
    }
    let item = folder.keychainItems[0], slash = folder.keychainItems[1]

    asked = []
    if case .notFound = KeychainSignIn.read(folder, user: "ann", tool: fake([:])) {} else { check(false, "no item anywhere: notFound") }
    check(asked == [["find-generic-password", "-s", item, "-w", "-a", "ann"], ["find-generic-password", "-s", item, "-w"],
                    ["find-generic-password", "-s", slash, "-w", "-a", "ann"], ["find-generic-password", "-s", slash, "-w"]],
          "each name, under the user's account then any; read only (find, never add or delete): \(asked)")

    let json = #"{"claudeAiOauth":{"accessToken":"sk-made-up-0000","refreshToken":"made-up-refresh","expiresAt":1800000000000,"subscriptionType":"max"}}"#
    asked = []
    /// The token inside a credential (which has no text of its own).
    func token(_ c: DirectCredential) -> String { c.withAccessToken { $0 } }
    if case let .signedIn(c) = KeychainSignIn.read(folder, user: "ann", tool: fake([slash + "|any": (0, json + "\n")])) {
        check(token(c) == "sk-made-up-0000" && c.expiresAt == Date(timeIntervalSince1970: 1_800_000_000) && c.plan == "max", "the token's named fields")
        check(![c.description, c.debugDescription, "\(c)", String(reflecting: c), String(reflecting: DirectSignIn.signedIn(c))].contains { $0.contains("sk-made-up") }, "…and no way of printing it says the token")
    } else { check(false, "the item under the second name, any account: read") }
    check(asked.count == 4, "it stops at the first item found")

    let hex = Data(json.utf8).map { String(format: "%02x", $0) }.joined()
    if case .signedIn = KeychainSignIn.read(folder, user: "ann", tool: fake([item + "|user": (0, hex)])) {} else { check(false, "hex output is decoded") }

    asked = []
    if case .denied = KeychainSignIn.read(folder, user: "ann", tool: fake([item + "|user": (51, "")])) {} else { check(false, "refused: denied") }
    check(asked.count == 1, "a refused read stops there (no second prompt)")
    if case .denied = KeychainSignIn.read(folder, user: "ann", tool: fake([item + "|user": (-1, "")])) {} else { check(false, "timed out: denied") }
    if case .unreadable = KeychainSignIn.read(folder, user: "ann", tool: fake([item + "|user": (0, "not a sign-in")])) {} else {
        check(false, "an item in an unknown form: unreadable")
    }
    if case .notFound = KeychainSignIn.read(folder, user: "ann", tool: fake([item + "|user": (0, #"{"claudeAiOauth":{}}"#)])) {} else {
        check(false, "an item Claude Code emptied: signed out")
    }
    if case let .signedIn(c) = KeychainSignIn.read(folder, user: "ann", tool: fake([item + "|user": (0, #"{"claudeAiOauth":{}}"#), slash + "|any": (0, json)])) {
        check(token(c) == "sk-made-up-0000", "an emptied item, a sign-in under the second name: that one")
    } else { check(false, "an emptied item doesn't hide the sign-in under the second name") }
    // the app's one CredentialSource, and through the authenticator, which learns that it is signed in and never the token
    let source = KeychainSignInReader(user: "ann", tool: fake([item + "|user": (0, json)]))
    if case let .signedIn(c) = source.credential(for: folder) { check(token(c) == "sk-made-up-0000", "the reader as a credential source") } else { check(false, "the reader as a credential source") }
    var tools = fakes
    tools.stored = StoredCredential(source); tools.userName = "ann"
    if case let .signedIn(m)? = Authenticator(folder, tools: tools).readSignIn() {
        check(m.keyHash8 == Account.sha8("sk-made-up-0000") && !"\(m)".contains("sk-made-up"), "Authenticator.readSignIn uses its tools, and gets the token's short hash alone")
    } else { check(false, "Authenticator.readSignIn uses its tools") }
    // an app that never reads the store (cl_quick) passes no reader: nothing is read, nothing is asked
    tools.stored = nil
    check(Authenticator(folder, tools: tools).readSignIn() == nil && AuthTools.system.stored == nil,
          "no reader: readSignIn is nil, and the plain system tools carry none")
    check(AuthTools.systemWithKeychain.stored is StoredCredential, "systemWithKeychain: the Keychain reader")
}

// ============ 5b. parsing: a sign-in item (DirectSignIn.parse, cl_audit's since cl_kit 26.11.11), usage credits ============
// (moved from cl_kit v26.11.10's Checks/core section 5, as they were)
do {
    let item = #"{"claudeAiOauth":{"accessToken":"sk-test-token","expiresAt":1800000000000,"subscriptionType":"max"}}"#
    func holds(_ c: DirectCredential, _ token: String) -> Bool { c.withAccessToken { $0 == token } }
    if case let .signedIn(c) = DirectSignIn.parse(Data(item.utf8)) {
        check(holds(c, "sk-test-token") && c.expiresAt == Date(timeIntervalSince1970: 1_800_000_000) && c.plan == "max", "a sign-in item: its token, expiry and plan")
    } else { check(false, "a sign-in item is read") }
    let hex = item.utf8.map { String(format: "%02x", $0) }.joined()
    if case .signedIn(let c) = DirectSignIn.parse(Data((hex + "\n").utf8)) { check(holds(c, "sk-test-token"), "hex output (security -w prints hex for non-text)") }
    else { check(false, "hex output is read") }
    for (what, out) in [("empty", ""), ("not JSON", "hello"), ("odd hex", "abc"), ("a list", "[]"),
                        ("a renamed token", #"{"claudeAiOauth":{"token":"made-up"}}"#),
                        ("an access token that isn't text", #"{"claudeAiOauth":{"accessToken":{"made":"up"}}}"#),
                        ("only the refresh token", #"{"claudeAiOauth":{"accessToken":"","refreshToken":"made-up"}}"#),
                        ("a token that couldn't go in a request", #"{"claudeAiOauth":{"accessToken":"made up\nin two lines"}}"#),
                        ("a sign-in that isn't an object", #"{"claudeAiOauth":"made-up"}"#),
                        ("a sign-in under another name", #"{"claudeSignIn":{"accessToken":"made-up"}}"#),
                        ("an empty one beside another name", #"{"claudeAiOauth":{},"claudeSignIn":{"accessToken":"made-up"}}"#),
                        ("null beside another name", #"{"claudeAiOauth":null,"claudeSignIn":{}}"#)] {
        if case .unreadable = DirectSignIn.parse(Data(out.utf8)) { check(true, what) } else { check(false, "\(what): unreadable") }
    }
    // an item Claude Code emptied (Anthropic refused to renew the sign-in): signed out, not "can't be read yet"
    for (what, out) in [("no sign-in at all", "{}"), ("an empty one", #"{"claudeAiOauth":{}}"#), ("null", #"{"claudeAiOauth":null}"#),
                        ("an empty token", #"{"claudeAiOauth":{"accessToken":""}}"#),
                        ("both tokens empty, the plan kept", #"{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"subscriptionType":"max"}}"#),
                        ("no token named, the plan kept", #"{"claudeAiOauth":{"scopes":[],"subscriptionType":"max"}}"#),
                        ("null tokens",#"{"claudeAiOauth":{"accessToken":null,"refreshToken":null}}"#),
                        ("only the connectors' own left", #"{"mcpOAuth":{"made-up":{"accessToken":"made-up"}}}"#)] {
        if case .notFound = DirectSignIn.parse(Data(out.utf8)) { check(true, what) } else { check(false, "emptied, \(what): signed out") }
    }
    check(DirectSignIn.decode(Data("7b7d".utf8)) == Data("{}".utf8), "hex decodes")
    check(UsageParser.fromAPI(Data(#"{"seven_day":{"utilization":1},"spend":{"enabled":true,"used":{"amount_minor":420,"currency":"USD","exponent":2},"limit":{"amount_minor":5000}}}"#.utf8), source: "t")?
            .credits.map { $0.used == 4.2 && $0.cap == 50 && $0.enabled } == true, "usage credits (spend)")
    let keys = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Credits(enabled: true, used: 1, cap: nil, currency: "USD", out: false))) as? [String: Any])?.keys.sorted()
    check(keys == ["currency", "enabled", "out", "used"], "Credits' JSON keys: \(keys ?? [])")
}


// ============ cl_audit's reading rule: the usage endpoint's answer, in percent, replaces the numbers ============
do {
    let mo = Seat(account: uuid(61), organization: uuid(71), email: "mo@example.com")
    var m = ReaderMachine(timing: ReaderMachine.Timing(poll: 300, endpointSource: "endpoint"), linked: mo, firstFetch: t0)
    _ = m.handle(.tick(now: t0, statusLine: nil, folderThere: true))
    _ = m.handle(.signInRead(.token(key: "k1", expiresAt: t0.addingTimeInterval(8 * 3600), plan: "max"), generation: 0, now: t0))
    _ = m.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: "mo@example.com", now: t0))
    // the endpoint gives 0–100: 30 is 30% (never scaled as a 0–1 fraction)
    let both = UsageParser.fromAPI(Data(#"{"five_hour":{"utilization":30,"resets_at":"2099-01-01T00:00:00Z"},"seven_day":{"utilization":45,"resets_at":"2099-01-02T00:00:00Z"}}"#.utf8),
                                   now: t0, source: "endpoint")
    _ = m.handle(.usageAnswer(both, key: "k1", asked: t0, generation: 0, now: t0))
    check(m.usage?.fiveHour == 30 && m.usage?.weekly == 45, "the endpoint's numbers are percents (0–100), taken as they are (\(String(describing: m.usage?.fiveHour)))")
    // an answer replaces the numbers: one naming only the week leaves no 5-hour number behind
    let weekOnly = Usage(weekly: 50, weeklyResets: t0.addingTimeInterval(86400), fetchedAt: t0.addingTimeInterval(60), source: "endpoint")
    _ = m.handle(.usageAnswer(weekOnly, key: "k1", asked: t0.addingTimeInterval(60), generation: 0, now: t0.addingTimeInterval(60)))
    check(m.usage?.weekly == 50 && m.usage?.fiveHour == nil && m.usage?.fetchedAt == t0.addingTimeInterval(60),
          "an answer replaces the numbers: a week-only answer keeps no old 5-hour number, and its read time is the answer's")
    // an empty answer (no numbers) changes nothing
    _ = m.handle(.usageAnswer(nil, key: "k1", asked: t0.addingTimeInterval(120), generation: 0, now: t0.addingTimeInterval(120)))
    check(m.usage?.weekly == 50 && m.usage?.fetchedAt == t0.addingTimeInterval(60), "an empty answer: the numbers stay as they were")
}

// ============ the short ask's seat text (ShortAsk.seatText): cl_kit's AccountKey text, as it was ============
do {
    func acct(id: String? = uuid(81), email: String? = "sam@example.com", org: String? = uuid(91), orgName: String? = nil) -> SignedInAccount {
        SignedInAccount(accountID: id, email: email, organizationID: org, organizationName: orgName, origin: .record)
    }
    check(ShortAsk.seatText(acct()) == ShortAsk.seatText(acct(id: uuid(81).uppercased(), email: "SAM@example.com", org: uuid(91).uppercased())),
          "the same seat in any case: the same text")
    check(ShortAsk.seatText(acct()) == uuid(81) + "|" + uuid(91), "an id and an organisation: \"<id>|<org>\", AccountKey's text")
    check(ShortAsk.seatText(acct()) != ShortAsk.seatText(acct(org: uuid(92))), "another organisation: another text")
    check(ShortAsk.seatText(acct(org: nil)) == uuid(81) && ShortAsk.seatText(acct(org: nil)) != ShortAsk.seatText(acct()),
          "no organisation named: the account alone (no trailing \"|\"), unlike one with an organisation")
    check(ShortAsk.seatText(acct(id: nil, org: nil, orgName: "Acme")) == "email:sam@example.com|name:acme",
          "no ids: the address and the organisation's name stand in")
    check(ShortAsk.seatText(acct(id: nil, org: nil, orgName: "a|b%")) == "email:sam@example.com|name:a%7Cb%25"
          && ShortAsk.seatText(acct(id: nil, org: nil, orgName: "a|b%")) != ShortAsk.seatText(acct(id: nil, org: nil, orgName: "a")),
          "\"|\" and \"%\" in a part are escaped (%7C, %25): a name can't pass for another seat")
    check(ShortAsk.seatText(acct(id: nil, email: nil)) == nil && ShortAsk.seatText(acct(id: nil, email: nil, org: nil)) == nil,
          "naming nobody (no id, no address): nil")
}

// ============ AccountBook.sane: the same range as the kit's StandbyAccount decoder ============
do {
    // dates well away from the edges (the decoder reads with its own clock): before 2000, ordinary, a week ahead, a reset
    // a month ahead, a reset three months ahead
    let now = Date()
    let dates = [Date(timeIntervalSince1970: 900_000_000), now.addingTimeInterval(-3 * 86400), now.addingTimeInterval(7 * 86400),
                 now.addingTimeInterval(30 * 86400), now.addingTimeInterval(90 * 86400)]
    var alike = true
    for d in dates {
        let json = #"{"id":"s1","email":"sam@example.com","addedAt":\#(d.timeIntervalSinceReferenceDate),"lastInUse":\#(d.timeIntervalSinceReferenceDate),"lastWeekResets":\#(d.timeIntervalSinceReferenceDate)}"#
        guard let s = try? JSONDecoder().decode(StandbyAccount.self, from: Data(json.utf8)) else { alike = false; continue }
        if s.addedAt != AccountBook.sane(d, now: now) || s.lastInUse != AccountBook.sane(d, now: now)
            || s.lastWeekResets != AccountBook.sane(d, now: now, ahead: 60 * 86400) { alike = false }
    }
    check(alike, "a crafted date is kept or dropped alike by StandbyAccount's decoder and AccountBook.sane (a day ahead; a reset two months)")
    check(AccountBook.sane(Date(timeIntervalSince1970: 900_000_000), now: now) == nil && AccountBook.sane(now.addingTimeInterval(7 * 86400), now: now) == nil
          && AccountBook.sane(now.addingTimeInterval(30 * 86400), now: now, ahead: 60 * 86400) != nil,
          "…and the range itself: before 2000 dropped, a week ahead dropped, a reset a month ahead kept")
}

// ============ the Keychain runner's timeout (cl_kit's auth §8b), with harmless stand-ins (sleep, true) ============
do {
    let t = Date()
    let slow = KeychainSignIn.run(["5"], timeout: 1, executable: "/bin/sleep")
    check(slow.status == -1 && slow.output.isEmpty && Date().timeIntervalSince(t) < 4, "a Keychain read that runs out of time: stopped, refused (-1)")
    check(KeychainSignIn.run([], timeout: 5, executable: "/usr/bin/true").status == 0, "one that ends: its status")
}

// ============ the "Blur addresses" setting in a prefs domain (cl_kit's addressprivacy prefs block) ============
// a key of the shown sense, an older inverted one, one change note; a dictionary, never a real domain
do {
    let note = "local.check.reader.addresses.changed.\(UUID().uuidString)"
    let p = Prefs()
    let store = AddressDefaultsStore(key: "showEmails", valueMeansShown: true, legacyKey: "blurEmails", changeNote: note, prefs: p)
    check(store.blurAddresses, "prefs: nothing set means the blur is on")
    p.d["blurEmails"] = false
    check(!store.blurAddresses, "prefs: the older inverted key is read when the new one is missing (blurEmails false = shown)")
    p.d["blurEmails"] = true
    check(store.blurAddresses, "prefs: …and blurEmails true = blurred")
    p.d["showEmails"] = true
    check(!store.blurAddresses, "prefs: the key wins over the older one, in its own sense (showEmails true = shown)")
    store.blurAddresses = true
    check(p.d["showEmails"] == false && p.d["blurEmails"] == nil && store.blurAddresses, "prefs: a write goes to the named key in its sense and removes the older one")
    let other = AddressDefaultsStore(key: "blur", prefs: p)
    other.blurAddresses = false
    check(p.d["blur"] == false && !other.blurAddresses, "prefs: a key of the other sense (true = blur) reads and writes the value as it is")
    // a reader in this process takes the value now; that it takes it again when the note arrives is checkChangeNote, run apart
    let reader = AddressPrivacy(blur: true)
    p.d["showEmails"] = true
    store.observe(reader)
    check(!reader.blur, "prefs: observe hands the setting over at once")
}

// ============ Waiting on you: cl_audit's side over cl_kit's Waiting (26.11.12) ============
// the words, who is notified, the watch over a real Board on a throwaway log, the record's lines, turning it on and off in a
// throwaway Claude Code folder in this home (never a real one), the Claude app's sessions. The kit's own suite checks the rest.
do {
    let now = t0.addingTimeInterval(300)
    func line(_ s: String, _ reason: String, ago: TimeInterval, desktop: Bool? = nil) -> WaitingLine {
        WaitingLine(session: s, folder: "my-app", reason: reason, since: now.addingTimeInterval(-ago), desktop: desktop)
    }
    func parsed(_ d: Data?) -> [String: Any] { d.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:] }

    // the words and the count
    let byReason = Dictionary(uniqueKeysWithValues: Waiting.Reason.allCases.map { ($0, line("s", $0.rawValue, ago: 1)) })
    check(byReason.mapValues(\.words) == [.needsPermission: "Needs permission", .question: "Question", .finished: "Finished", .paused: "Paused", .failed: "Stopped"],
          "waiting: each reason's words (a failed turn: Stopped)")
    check(byReason.filter { $0.value.needsYou }.keys.sorted { $0.rawValue < $1.rawValue } == [.needsPermission, .question]
          && Waiting.Reason.allCases.allSatisfy { byReason[$0]!.needsYou == $0.needsYou },
          "waiting: only a permission or a question needs you (as the kit says)")
    check(byReason.filter { $0.value.ended }.count == 3 && !byReason[.question]!.ended, "waiting: finished, paused and failed are a turn that ended")
    let odd = line("s", "someday", ago: 1)
    check(odd.words == "Waiting" && !odd.needsYou && !odd.ended, "waiting: a newer agent's reason: 'Waiting', not counted, never a Finished notification")
    check(line("s", "question", ago: 30).age(now: now) == "now" && line("s", "question", ago: 4 * 60 + 5).age(now: now) == "4 min"
          && line("s", "question", ago: 65 * 60).age(now: now) == "1 h 5 min" && line("s", "question", ago: 120 * 60).age(now: now) == "2 h",
          "waiting: ages: now, 4 min, 1 h 5 min, 2 h")
    check(WaitingOnYou.badge(3) == "3" && WaitingOnYou.badge(10) == "9+", "waiting: the badge says 9+ beyond nine")
    check(WaitingWatch.title("Main", line("s", "needsPermission", ago: 1)) == "Claude Main: needs permission · my-app"
          && WaitingWatch.title("Main", line("s", "failed", ago: 1)) == "Claude Main: stopped · my-app",
          "waiting: the notification's line")
    check(WaitingWatch.id("main", key: line("s", "question", ago: 1).key) == "waiting.main.s.question", "waiting: the id is the profile, the session and the reason")

    // who is notified
    let ask = line("a", "needsPermission", ago: 5), q = line("b", "question", ago: 5), fin = line("c", "finished", ago: 5)
    let failed = line("d", "failed", ago: 5), paused = line("e", "paused", ago: 5), app = line("f", "finished", ago: 5, desktop: true)
    check([ask, q, fin, failed, paused, app].filter(WaitingNotify.needsYou.notifies).map(\.session) == ["a", "b"], "waiting: Needs you: a permission or a question only")
    check([ask, q, fin, failed, paused, app].filter(WaitingNotify.finished.notifies).map(\.session) == ["a", "b", "c", "d", "e"],
          "waiting: Finished too: also a turn that ended (Stopped included), never a Claude app session's")
    check([ask, q, fin].filter(WaitingNotify.off.notifies).isEmpty, "waiting: Off: none")

    // the watch's step: the arrived rows the choice notifies, once; a cleared row's notification taken back
    var w = WaitingWatch()
    var s = w.step([ask, q, fin], arrived: [ask, fin], choice: WaitingChoice())
    check(s.changed && s.post.map(\.session) == ["a"] && s.clear.isEmpty, "waiting: arrived and needing you: notified; a finished one under Needs you: not")
    s = w.step([ask, q, fin], arrived: [ask], choice: WaitingChoice())
    check(!s.changed && s.post.isEmpty, "waiting: told again by the board: never notified twice")
    s = w.step([q, fin], arrived: [], choice: WaitingChoice())
    check(s.changed && s.clear == ["a.needsPermission"] && w.notified.isEmpty, "waiting: its row cleared: the notification taken back")
    s = w.step([q], arrived: [line("z", "question", ago: 1)], choice: WaitingChoice())
    check(s.post.isEmpty, "waiting: an arrived row the board no longer lists: nothing")
    s = w.step([q, ask], arrived: [ask], choice: WaitingChoice())
    let folderW = AuthFolder(path: home + "/.claude-waiting", isDefault: false, home: home)
    s = w.look(log: home + "/none.log", folder: folderW, choice: nil)
    check(s.changed && s.clear == ["a.needsPermission"] && w.lines.isEmpty && w.notified.isEmpty, "waiting: switched off: no rows, its notifications taken back")

    // the watch over a real Board: a log line in the kit's own format becomes a row and, fresh, a notification
    let dir = home + "/.claude-waiting"
    mkdir(dir + "/sessions")
    let logPath = home + "/waiting-check.log"
    let fresh = Waiting.Event(time: now.addingTimeInterval(-20), hook: "Notification", kind: .wait(.needsPermission), session: "s1", pid: 4242, cwd: "/Volumes/Work/code/my-app")
    let stale = Waiting.Event(time: now.addingTimeInterval(-600), hook: "Stop", kind: .wait(.finished), session: "s2", pid: 4343, cwd: "/Volumes/Work/code/api-server")
    write(logPath, stale.line + "\n" + fresh.line + "\n")
    write(dir + "/sessions/4343.json", #"{"pid": 4343, "sessionId": "s2", "entrypoint": "claude-desktop", "status": "idle"}"#)
    var watch = WaitingWatch()
    s = watch.look(log: logPath, folder: folderW, choice: WaitingChoice(notify: .finished),
                   makeBoard: { Waiting.Board(log: $0, folder: $1, now: { now }, alive: { _ in true }) })
    check(watch.lines.map(\.session) == ["s1", "s2"] && watch.lines.map(\.folder) == ["my-app", "api-server"],
          "waiting: the board's rows in the agent's order (the ask before the older finished turn), the folder's last name")
    check(s.post.map(\.session) == ["s1"], "waiting: at launch only the fresh one notifies (the older shows silently)")
    check(watch.lines.last?.desktop == true && watch.lines.first?.desktop == nil,
          "waiting: a session whose status file says entrypoint claude-desktop is a Claude app session (the kit's row); no file: not")
    s = watch.look(log: logPath, folder: folderW, choice: WaitingChoice(notify: .finished), makeBoard: { _, _ in fatalError("a second board") })
    check(!s.changed && s.post.isEmpty, "waiting: the next look: the same board, nothing new")
    // the kit's row to the record's line: only claude-desktop is the Claude app
    for (ep, want) in [("claude-desktop", true as Bool?), ("cli", nil), (nil, nil)] as [(String?, Bool?)] {
        let r = Waiting.Row(session: "x", reason: .finished, since: now, cwd: "/w/app", entrypoint: ep)
        check(WaitingLine(r).desktop == want && WaitingLine(r).folder == "app", "waiting: entrypoint \(ep ?? "none"): desktop \(String(describing: want))")
    }

    // the record: the rows round trip; a line that can't be read is left out and the rest of the record stays
    var rec = StatusRecord(state: "ok"); rec.fiveHour = 34
    rec.waiting = WaitingLines([ask, app])
    let back = StatusCodec.encode(rec).flatMap(StatusCodec.decode)
    check(back?.waitingLines.map(\.session) == ["a", "f"] && back?.waitingLines.last?.desktop == true && back?.waiting?.needsYou == 1,
          "waiting: the record keeps the rows (the count: needs you only)")
    var raw = parsed(StatusCodec.encode(rec))
    var lines = raw["waiting"] as! [[String: Any]]
    lines.append(["session": "broken"]); lines.append(["session": "c", "folder": "x", "reason": "someday", "since": t0.timeIntervalSince1970])
    raw["waiting"] = lines
    let tolerant = StatusCodec.decode(try! JSONSerialization.data(withJSONObject: raw))
    check(tolerant?.fiveHour == 34 && tolerant?.waitingLines.map(\.session) == ["a", "f", "c"], "waiting: a broken line left out, an unknown reason kept, the numbers stay")
    raw["waiting"] = "nonsense"
    let junk = StatusCodec.decode(try! JSONSerialization.data(withJSONObject: raw))
    check(junk?.fiveHour == 34 && junk?.waitingLines.isEmpty == true, "waiting: rows that aren't a list: none, the record stays")
    raw["waiting"] = [["session": "d", "folder": "x", "reason": "question", "since": 1e15]]
    check(StatusCodec.decode(try! JSONSerialization.data(withJSONObject: raw))?.waiting == nil, "waiting: an absurd time: the line left out")
    raw.removeValue(forKey: "waiting")
    check(StatusCodec.decode(try! JSONSerialization.data(withJSONObject: raw))?.waiting == nil, "waiting: a record from before the field: no rows")
    check(StatusCodec.decode(StatusCodec.encode(StatusRecord(state: "ok"))!).flatMap { parsed(StatusCodec.encode($0))["waiting"] } == nil,
          "waiting: none: the field left out of the bytes")

    // turning it on and off in the throwaway folder: the version first, a copy kept, the log made and removed
    let settings = dir + "/settings.json"
    let theirs = "{\n  \"model\": \"opus\",\n  \"hooks\": {\n    \"Stop\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"say done\"}]}]\n  }\n}\n"
    write(settings, theirs)
    let cl = "/Applications/cl_audit.app"
    func failure(_ r: Result<Void, WaitingOnYou.Problem>) -> WaitingOnYou.Problem? { if case .failure(let p) = r { return p }; return nil }
    check(WaitingOnYou.state("wt", folder: folderW, app: cl) == .off, "waiting: a folder without it: off")
    check(failure(WaitingOnYou.turnOn("wt", folder: folderW, app: cl, claudeVersion: nil)) == .claudeTooOld(found: nil)
          && failure(WaitingOnYou.turnOn("wt", folder: folderW, app: cl, claudeVersion: "2.1.100 (Claude Code)")) == .claudeTooOld(found: "2.1.100 (Claude Code)")
          && String(decoding: fm.contents(atPath: settings) ?? Data(), as: UTF8.self) == theirs,
          "waiting: Claude Code's version not known, or too old: refused, nothing written")
    check(WaitingOnYou.Problem.claudeTooOld(found: "2.1.100 (Claude Code)").words.contains("this profile's is 2.1.100."), "waiting: the version said plainly")
    // Details like git diff, cl_audit's own pieces only: the exact text the kit splices in and out under hooks, never a
    // line of the person's file around them (nothing written)
    let piece = SettingsDiff(path: "~/x.json", newFile: false, added: [",\n    {\n      \"hooks\": [\n        {\"type\": \"command\"}\n      ]\n    }"], removed: [])
    check(piece.lines.map(\.text) == ["@@ hooks @@", "+{", "+  \"hooks\": [", "+    {\"type\": \"command\"}", "+  ]", "+}"] && !piece.newFile,
          "waiting: Details' diff: a piece added, its separating comma left out, its indent its own: \(piece.lines.map(\.text))")
    let cut = SettingsDiff(path: "~/x.json", newFile: false, added: [], removed: ["{\"a\": 1},\n    ", ",\n  \"Notification\": []"])
    check(cut.lines.map(\.text) == ["@@ hooks @@", "-{\"a\": 1}", "@@ hooks @@", "-\"Notification\": []"],
          "waiting: Details' diff: pieces taken out, each its own block, their commas left out: \(cut.lines.map(\.text))")
    check(SettingsDiff(path: "~/x.json", newFile: false, added: [], removed: []).isEmpty, "waiting: Details' diff: nothing spliced, no lines")
    if case .diff(let d) = WaitingOnYou.planned("wt", folder: folderW, on: true, app: cl, claudeVersion: "2.1.400 (Claude Code)") {
        let shown = d.lines.map(\.text).joined(separator: "\n")
        check(d.path == tilde(settings) && !d.newFile && d.lines.first?.kind == .hunk && !d.lines.contains { $0.kind == .removed }
              && shown.contains(WaitingOnYou.helper.path) && !shown.contains("say done") && !shown.contains("opus")
              && String(decoding: fm.contents(atPath: settings) ?? Data(), as: UTF8.self) == theirs,
              "waiting: Details on: only the helper's entries added, none of the person's lines (their model, their own Stop hook), the path with ~, nothing written: \(d.lines.map(\.text).prefix(6))")
    } else { check(false, "waiting: Details on: a diff") }
    let newFolder = AuthFolder(path: home + "/.claude-waiting-new", isDefault: false, home: home)
    mkdir(newFolder.path)
    if case .diff(let d) = WaitingOnYou.planned("wt", folder: newFolder, on: true, app: cl, claudeVersion: "2.1.400 (Claude Code)") {
        check(d.newFile && d.lines.first?.kind == .hunk && d.lines.allSatisfy { $0.kind != .removed } && d.lines.contains { $0.text.contains(WaitingOnYou.helper.path) }
              && !fm.fileExists(atPath: newFolder.path + "/settings.json"), "waiting: Details with no settings file yet: the helper's entries added, nothing written")
    } else { check(false, "waiting: Details on a new file: a diff") }
    // a secret beside the change never shows: a one-line file, env or apiKeyHelper as the last key of a laid-out file, a
    // hook of the person's own (on and off)
    func secretFolder(_ name: String, _ text: String) -> AuthFolder {
        let f = AuthFolder(path: home + "/.claude-waiting-" + name, isDefault: false, home: home)
        mkdir(f.path); write(f.path + "/settings.json", text)
        return f
    }
    let secretFiles = [
        ("oneline", "{\"env\":{\"ANTHROPIC_AUTH_TOKEN\":\"sk-secret-1\"},\"model\":\"x\"}\n"),
        ("envlast", "{\n  \"model\": \"x\",\n  \"env\": {\n    \"ANTHROPIC_AUTH_TOKEN\": \"sk-secret-2\"\n  }\n}\n"),
        ("helperlast", "{\n  \"model\": \"x\",\n  \"apiKeyHelper\": \"echo sk-secret-3\"\n}\n"),
        ("ownhook", "{\"hooks\":{\"Stop\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"curl -H 'Authorization: Bearer sk-secret-4' https://example.com\"}]}]}}\n")]
    for (name, text) in secretFiles {
        let f = secretFolder(name, text)
        if case .diff(let d) = WaitingOnYou.planned("ws-" + name, folder: f, on: true, app: cl, claudeVersion: "2.1.400 (Claude Code)") {
            check(!d.lines.contains { $0.text.contains("sk-secret") } && d.lines.contains { $0.text.contains(WaitingOnYou.helper.path) },
                  "waiting: Details on, \(name): the helper's entries shown, the secret beside them never: \(d.lines.count) lines")
        } else { check(false, "waiting: Details on, \(name): a diff") }
    }
    let own = secretFolder("ownhook-off", secretFiles[3].1)
    check(failure(WaitingOnYou.turnOn("ws-own", folder: own, app: cl, claudeVersion: "2.1.400 (Claude Code)", now: t0)) == nil, "waiting: on beside a hook of the person's own")
    if case .diff(let d) = WaitingOnYou.planned("ws-own", folder: own, on: false, claudeVersion: nil) {
        check(!d.lines.contains { $0.text.contains("sk-secret") } && d.lines.contains { $0.kind == .removed && $0.text.contains(WaitingOnYou.helper.path) }
              && !d.lines.contains { $0.kind == .added },
              "waiting: Details off beside a hook of the person's own: the helper's entries removed, the person's hook never shown")
    } else { check(false, "waiting: Details off, own hook: a diff") }
    _ = WaitingOnYou.turnOff("ws-own", folder: own)
    check(WaitingOnYou.planned("wt", folder: folderW, on: true, app: cl, claudeVersion: "2.1.100 (Claude Code)") == .refused(WaitingOnYou.Problem.claudeTooOld(found: "2.1.100 (Claude Code)").words),
          "waiting: Details when the change can't be made: why, in the sheet's words")
    let on = WaitingOnYou.turnOn("wt", folder: folderW, app: cl, claudeVersion: "2.1.400 (Claude Code)", now: t0)
    check(failure(on) == nil && WaitingOnYou.state("wt", folder: folderW, app: cl) == .on, "waiting: on: its entries in the profile's settings")
    check(fm.isExecutableFile(atPath: WaitingOnYou.helper.path) && fm.fileExists(atPath: WaitingOnYou.logURL("wt").path), "waiting: on: the helper written, the log made")
    var isDir: ObjCBool = false
    check(fm.fileExists(atPath: Waiting.pending(WaitingOnYou.logURL("wt").path), isDirectory: &isDir) && isDir.boolValue,
          "waiting: on: the log's pending folder made (the kit's install)")
    check(parsed(fm.contents(atPath: settings))["model"] as? String == "opus"
          && ((parsed(fm.contents(atPath: settings))["hooks"] as? [String: Any])?["Stop"] as? [Any])?.count == 2, "waiting: on: the person's settings and hook stay")
    check(WaitingOnYou.state("wt", folder: folderW, app: "/Applications/Other.app") == .off, "waiting: entries naming another app's bundle aren't these")
    let copies = ((try? fm.contentsOfDirectory(atPath: WaitingOnYou.copies.path)) ?? []).filter { $0.hasPrefix("wt-") }
    check(copies.count == 1 && String(decoding: fm.contents(atPath: WaitingOnYou.copies.appendingPathComponent(copies[0]).path) ?? Data(), as: UTF8.self) == theirs,
          "waiting: a copy of the file as it was kept first")
    if case .diff(let d) = WaitingOnYou.planned("wt", folder: folderW, on: false, claudeVersion: nil) {
        let removed = d.lines.filter { $0.kind == .removed }.map { String($0.text.dropFirst()) }.joined(separator: "\n")
        check(removed.contains(WaitingOnYou.helper.path) && !d.lines.contains { $0.kind == .added } && !d.lines.contains { $0.text.contains("say done") },
              "waiting: Details off: the helper's entries removed, nothing added, the person's hook never shown: \(d.lines.map(\.text).prefix(6))")
    } else { check(false, "waiting: Details off: a diff") }
    if case .diff(let d) = WaitingOnYou.planned("wt", folder: folderW, on: true, app: cl, claudeVersion: "2.1.400 (Claude Code)") {
        check(d.isEmpty, "waiting: Details when it's on already: no change")
    } else { check(false, "waiting: Details when on: a diff") }
    mkdir(Waiting.pending(WaitingOnYou.logURL("wt").path)); write(WaitingOnYou.logURL("wt").path + ".1", "")
    check(failure(WaitingOnYou.turnOff("wt", folder: folderW, now: t0.addingTimeInterval(1))) == nil
          && WaitingOnYou.state("wt", folder: folderW, app: cl) == .off, "waiting: off: its entries gone")
    check(String(decoding: fm.contents(atPath: settings) ?? Data(), as: UTF8.self) == theirs, "waiting: on then off: the file back byte for byte")
    check(!fm.fileExists(atPath: WaitingOnYou.logURL("wt").path) && !fm.fileExists(atPath: WaitingOnYou.logURL("wt").path + ".1")
          && !fm.fileExists(atPath: Waiting.pending(WaitingOnYou.logURL("wt").path)), "waiting: off: the log, its older part and its pending marks removed")
    check(((try? fm.contentsOfDirectory(atPath: WaitingOnYou.copies.path)) ?? []).filter { $0.hasPrefix("wt-") }.count == 2,
          "waiting: on and off each keep their own copy")
    for i in 0..<7 { _ = WaitingOnYou.copy("wt", "on", now: t0.addingTimeInterval(Double(10 + i))); write(WaitingOnYou.copy("wt", "on", now: t0.addingTimeInterval(Double(10 + i))).path, "{}") }
    WaitingOnYou.prune("wt")
    check(((try? fm.contentsOfDirectory(atPath: WaitingOnYou.copies.path)) ?? []).filter { $0.hasPrefix("wt-") }.count == 5, "waiting: the newest 5 copies kept")
    // a profile whose id starts like another's: "work" never prunes or removes "work-2"'s copies
    for i in 0..<7 { write(WaitingOnYou.copy("work", i % 2 == 0 ? "on" : "off", now: t0.addingTimeInterval(Double(100 + i))).path, "{}") }
    for i in 0..<3 { write(WaitingOnYou.copy("work-2", "on", now: t0.addingTimeInterval(Double(50 + i))).path, "{}") }
    WaitingOnYou.prune("work")
    func copiesOf(_ id: String) -> Int { ((try? fm.contentsOfDirectory(atPath: WaitingOnYou.copies.path)) ?? []).filter { WaitingOnYou.copyOf($0)?.id == id }.count }
    check(copiesOf("work") == 5 && copiesOf("work-2") == 3, "waiting: pruning work's copies leaves work-2's alone (work \(copiesOf("work")), work-2 \(copiesOf("work-2")))")
    check(WaitingOnYou.copyOf("work-2-1800000000000-off.json")! == ("work-2", 1_800_000_000_000) && WaitingOnYou.copyOf("work-on.json") == nil
          && WaitingOnYou.copyOf("work-12-other.json") == nil && WaitingOnYou.copyOf("-12-on.json") == nil, "waiting: a copy's name read back (an id with dashes; not a copy: nil)")
    WaitingOnYou.removeCopies("work")
    check(copiesOf("work") == 0 && copiesOf("work-2") == 3, "waiting: a removed profile's copies go, the other's stay")
    // the order: the ones that need you first (the longest waiting first), then the turns that ended, the newest first
    let mixed = [line("f1", "finished", ago: 900), line("q", "question", ago: 30), line("f2", "failed", ago: 60), line("p", "needsPermission", ago: 300)]
    check(WaitingWatch.order(mixed).map(\.session) == ["p", "q", "f2", "f1"], "waiting: needs you first, then the newest turn that ended")
    // kept across a restart: a row notified before isn't notified again
    var restarted = WaitingWatch(notified: [ask.key])
    s = restarted.step([ask, q], arrived: [ask, q], choice: WaitingChoice())
    check(s.post.map(\.session) == ["b"], "waiting: notified before the agent restarted: not again; a new one is")
    write(settings, #"{"disableAllHooks": true}"#)
    check(WaitingOnYou.state("wt", folder: folderW, app: cl) == .blocked
          && failure(WaitingOnYou.turnOn("wt", folder: folderW, app: cl, claudeVersion: "2.1.400")) == .blocked
          && String(decoding: fm.contents(atPath: settings) ?? Data(), as: UTF8.self) == #"{"disableAllHooks": true}"#,
          "waiting: Claude Code's helpers switched off: said so, refused, the file left as it is")
    write(settings, "[1]")
    check(failure(WaitingOnYou.turnOn("wt", folder: folderW, app: cl, claudeVersion: "2.1.400")) == .settings(.notObject), "waiting: a settings file that isn't an object: refused")
    // turning off where the settings can't be changed: nothing removed; turned off anyway (forget) or cleaned up for a
    // removed profile: the log goes, the settings as they are
    write(WaitingOnYou.logURL("wt").path, "x\n"); mkdir(Waiting.pending(WaitingOnYou.logURL("wt").path))
    check(failure(WaitingOnYou.turnOff("wt", folder: folderW)) == .settings(.notObject) && fm.fileExists(atPath: WaitingOnYou.logURL("wt").path)
          && fm.fileExists(atPath: Waiting.pending(WaitingOnYou.logURL("wt").path)), "waiting: off failed: the log and its marks stay, nothing else changed")
    WaitingOnYou.forget("wt")
    check(!fm.fileExists(atPath: WaitingOnYou.logURL("wt").path) && !fm.fileExists(atPath: Waiting.pending(WaitingOnYou.logURL("wt").path))
          && String(decoding: fm.contents(atPath: settings) ?? Data(), as: UTF8.self) == "[1]", "waiting: turned off anyway: the log goes, the settings as they are")
    check(WaitingOnYou.leftWords.contains("still in this profile's Claude Code settings") && !WaitingOnYou.leftWords.lowercased().contains("hook"),
          "waiting: turned off anyway says what's left, in plain words")
    write(WaitingOnYou.logURL("wt").path, "x\n")
    WaitingOnYou.cleanUp("wt", folder: folderW)
    check(!fm.fileExists(atPath: WaitingOnYou.logURL("wt").path), "waiting: a removed profile's clean-up removes the log even when the settings can't be changed")
    // on only while the helper is there to run
    write(settings, "{}")
    _ = WaitingOnYou.turnOn("wt", folder: folderW, app: cl, claudeVersion: "2.1.400")
    try? fm.removeItem(at: WaitingOnYou.helper)
    check(WaitingOnYou.state("wt", folder: folderW, app: cl) == .off, "waiting: the entries there but the helper gone: not on")
    _ = WaitingOnYou.turnOff("wt", folder: folderW)
    let problems: [WaitingOnYou.Problem] = [.blocked, .claudeTooOld(found: nil), .claudeTooOld(found: "2.0.1"), .helper] +
        [ClaudeSettings.Refusal.noFolder, .link, .hardLink, .notOwned, .notRegular, .readOnly, .tooLarge, .unreadable, .notJSON, .notObject,
         .wrongShape(["hooks"]), .unsafeEdit, .changedMeanwhile, .backupFailed, .writeFailed].map { .settings($0) }
    check(problems.allSatisfy { !$0.words.lowercased().contains("hook") && !$0.words.contains("settings.json") && !$0.words.contains("/") },
          "waiting: no refusal says 'hook' or names a file")
    // the profile's choice in the profiles file: read tolerantly, nil when off
    let entry = try? JSONDecoder().decode(AccountEntry.self, from: Data(#"{"id": "w", "waiting": {"notify": "bogus"}}"#.utf8))
    check(entry?.waiting == WaitingChoice(notify: .needsYou, sound: true), "waiting: a choice with an unknown word: the defaults")
    check((try? JSONDecoder().decode(AccountEntry.self, from: Data(#"{"id": "w"}"#.utf8)))?.waiting == nil, "waiting: an older profiles file: off")
}

// ── the card's open list moved by a scroll (WaitingListScroll): a wheel notch a row, the trackpad a row per row height
// (added up), clamped like the keys; at an end, with 3 rows or fewer, or sideways, the scroll goes on to the page ──
do {
    typealias S = WaitingListScroll.Step
    let row = WaitingCardList.rowHeight
    func step(_ top: Int, _ count: Int, dy: CGFloat, dx: CGFloat = 0, precise: Bool = false, carry: CGFloat = 0) -> S? {
        WaitingListScroll.step(top: top, count: count, dx: dx, dy: dy, precise: precise, carry: carry)
    }
    // the wheel: one row a notch, whatever its size
    check(step(0, 5, dy: -1) == S(top: 1, carry: 0) && step(0, 5, dy: -7) == S(top: 1, carry: 0) && step(2, 5, dy: 3) == S(top: 1, carry: 0),
          "waiting scroll: a wheel notch moves one row, down shows the one below, up the one above")
    check(step(0, 5, dy: 1) == nil && step(2, 5, dy: -1) == nil && step(9, 5, dy: -1) == nil,
          "waiting scroll: at the top an up scroll, at the bottom a down one (a top past the end too): the page's")
    check(step(0, 3, dy: -1) == nil && step(0, 2, dy: -5, precise: true) == nil && step(0, 0, dy: -1) == nil,
          "waiting scroll: 3 rows or fewer: every scroll is the page's")
    check(step(1, 5, dy: 0, dx: -4) == nil && step(1, 5, dy: -2, dx: -6, precise: true) == nil && step(1, 5, dy: 0) == nil,
          "waiting scroll: sideways (or no movement): ignored, the page's")
    // the trackpad: added up until a row height, the rest kept
    let a = step(0, 6, dy: -row * 0.4, precise: true)
    let b = a.flatMap { step($0.top, 6, dy: -row * 0.4, precise: true, carry: $0.carry) }
    let c = b.flatMap { step($0.top, 6, dy: -row * 0.4, precise: true, carry: $0.carry) }
    check(a?.top == 0 && b?.top == 0 && c?.top == 1 && c.map { abs($0.carry + row * 0.2) < 0.001 } == true,
          "waiting scroll: a slow swipe still steps: three small moves make a row, the rest carried (\(String(describing: c)))")
    check(step(0, 6, dy: -row * 2.5, precise: true).map { $0.top == 2 && abs($0.carry + row * 0.5) < 0.001 } == true,
          "waiting scroll: a long swipe moves as many rows as its height")
    check(step(1, 6, dy: row * 0.4, precise: true, carry: -row * 0.9) == S(top: 1, carry: row * 0.4),
          "waiting scroll: a turn the other way starts afresh (the carry the other way dropped)")
    check(step(1, 6, dy: -row * 9, precise: true, carry: 0) == S(top: 3, carry: 0) && step(2, 6, dy: row * 5, precise: true) == S(top: 0, carry: 0),
          "waiting scroll: clamped at the ends like the keys, nothing carried there")
    check(step(0, 6, dy: -row * 0.3, precise: true) == S(top: 0, carry: -row * 0.3),
          "waiting scroll: less than a row while it can move: taken (the page stays), the list waits for more")

    // the catcher: clicks go through it; a scroll it doesn't use goes on up to what holds it (the dashboard's scroll)
    MainActor.assumeIsolated {
        final class Page: NSView { var got = 0; override func scrollWheel(with event: NSEvent) { got += 1 } }
        let page = Page(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        let catcher = ScrollWheelCatcher.Catcher(frame: page.bounds)
        page.addSubview(catcher)
        func wheel(_ lines: Int32) -> NSEvent? {
            CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0).flatMap { NSEvent(cgEvent: $0) }
        }
        var asked = 0
        catcher.take = { _ in asked += 1; return true }
        if let e = wheel(-1) { catcher.scrollWheel(with: e) }
        check(asked == 1 && page.got == 0, "waiting scroll: a scroll the list uses stays with it (asked \(asked), page \(page.got))")
        catcher.take = { _ in false }
        if let e = wheel(1) { catcher.scrollWheel(with: e) }
        check(page.got == 1, "waiting scroll: one it doesn't use goes on to the page (\(page.got))")
        check(catcher.hitTest(NSPoint(x: 50, y: 50)) == nil, "waiting scroll: a click goes through to the rows under it")
    }
}

// ── the open list's filter (WaitingFilter): All · Needs you · Finished with their counts, only with Notify when ▸ Finished
// too; the rows each holds in the list's order; the window clamped to what it shows ──
do {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func line(_ folder: String, _ reason: String, ago: TimeInterval) -> WaitingLine {
        WaitingLine(session: "f-\(folder)", folder: folder, reason: reason, since: t0.addingTimeInterval(-ago))
    }
    let mixed = WaitingWatch.order([line("my-app", "needsPermission", ago: 60), line("docs-site", "finished", ago: 1020),
                                    line("api-server", "paused", ago: 1320), line("billing", "finished", ago: 1860),
                                    line("scripts", "question", ago: 2400), line("deploy", "failed", ago: 90)])
    let c = WaitingFilter.counts(mixed)
    check(c[.all] == 6 && c[.needsYou] == 2 && c[.finished] == 4 && c[.needsYou]! + c[.finished]! == c[.all]!,
          "waiting filter: the counts: All 6, Needs you 2, Finished 4, the two adding up to All (\(c))")
    let needs = WaitingFilter.rows(mixed, .needsYou, shown: true), done = WaitingFilter.rows(mixed, .finished, shown: true)
    check(needs.map(\.folder) == mixed.filter(\.needsYou).map(\.folder) && Set(needs.map(\.reason)) == ["needsPermission", "question"]
          && c[.needsYou] == WaitingLines(mixed).needsYou,
          "waiting filter: Needs you: the amber count's own rows (permissions, questions), in the list's order, its count the badge's: \(needs.map(\.folder))")
    check(done.map(\.folder) == ["deploy", "docs-site", "api-server", "billing"] && done.contains { $0.reason == "paused" } && done.contains { $0.reason == "failed" }
          && WaitingFilter.rows(mixed, .all, shown: true) == mixed,
          "waiting filter: Finished: every turn that ended (finished, a paused and a stopped one), newest first; All: every row as it was: \(done.map(\.folder))")
    check(mixed.allSatisfy { l in WaitingFilter.allCases.filter { $0 != .all }.filter { $0.holds(l) }.count == 1 },
          "waiting filter: every row in exactly one of Needs you and Finished, none under All only")
    check(!WaitingFilter.shown(.needsYou) && !WaitingFilter.shown(.off) && !WaitingFilter.shown(nil) && WaitingFilter.shown(.finished),
          "waiting filter: shown with Notify when ▸ Finished too only, never with Needs you (or off)")
    check(WaitingFilter.rows(mixed, .finished, shown: false) == mixed, "waiting filter: not shown: every row, whatever was picked before")
    let noneDone = mixed.filter { !$0.ended }
    check(WaitingFilter.counts(noneDone)[.finished] == 0 && WaitingFilter.shown(.finished) && WaitingFilter.rows(noneDone, .finished, shown: true).isEmpty,
          "waiting filter: a choice with nothing in it still shows, its count 0, no rows")
    // the window over what the filter shows: a top from All (row 3 of 6) past Finished's last full window (row 1 of 4) and
    // Needs you's 2 rows (row 0) comes back
    check(WaitingFilter.first(top: 3, count: c[.all]!) == 3 && WaitingFilter.first(top: 3, count: c[.finished]!) == 1
          && WaitingFilter.first(top: 3, count: c[.needsYou]!) == 0 && WaitingFilter.first(top: -2, count: 6) == 0,
          "waiting filter: the window clamped to the filtered rows (3 of All, 1 of Finished's 4, 0 of Needs you's 2)")
    check(WaitingListScroll.step(top: 0, count: c[.needsYou]!, dx: 0, dy: -1, precise: false, carry: 0) == nil
          && WaitingListScroll.step(top: 0, count: c[.finished]!, dx: 0, dy: -1, precise: false, carry: 0)?.top == 1,
          "waiting filter: the scroll goes by the filtered rows (Needs you's 2 don't move, the page scrolls; Finished's 4 do)")
    check(WaitingFilter.allCases.map { "\($0.title) \(c[$0]!)" } == ["All 6", "Needs you 2", "Finished 4"],
          "waiting filter: its segments' words")
}

// --- Claude Code's output cut inside a character: only that last line is lost (a timeout or the output cap can cut anywhere)
do {
    func answer(_ rateLimits: String) -> Data {
        Data((#"{"type":"control_response","response":{"subtype":"success","request_id":"u1","response":{"session":{},"rate_limits":\#(rateLimits)}}}"# + "\n").utf8)
    }
    let numbers = answer(#"{"seven_day":{"utilization":12,"resets_at":"2099-01-02T00:00:00Z"}}"#)
    let noPlan = answer("null")
    // "é" is C3 A9 and U+1F600 is F0 9F 98 80: the last line holds the first bytes of each, and nothing after
    for (what, bytes) in [("é", [UInt8(0xC3)]), ("an emoji", [UInt8(0xF0), 0x9F, 0x98])] {
        var cut = Data(#"{"type":"result","text":"x"#.utf8); cut.append(contentsOf: bytes)
        check(String(data: cut, encoding: .utf8) == nil, "the cut line is not UTF-8 (inside \(what))")
        let u = UsageParser.fromClaudeCode(numbers + cut, id: "u1", now: t0, source: "Claude Code")
        check(u?.weekly == 12 && u?.source == "Claude Code", "Claude Code's output cut inside \(what): the numbers before the cut line count")
        check(UsageParser.claudeCodeSaidNoLimits(noPlan + cut, id: "u1") && !UsageParser.claudeCodeSaidNoLimits(numbers + cut, id: "u1"),
              "…and the \"no limits\" word before it too (and not without it)")
        // the answer itself cut: that line is lost, and nothing else is made up
        check(UsageParser.fromClaudeCode(Data(numbers.dropLast(8)) + Data([0xC3]), id: "u1", now: t0, source: "s") == nil,
              "…while an answer that is itself the cut line gives nothing")
    }
}

// --- an event the library refuses never leaves a read or a renewal waiting (it refuses a generation that is no number, -1, and
// a time that is not one)
do {
    let mo = Seat(account: uuid(61), organization: uuid(71), email: "mo@example.com")
    let token = SignInRead.token(key: "k1", expiresAt: t0.addingTimeInterval(8 * 3600), plan: "max")
    let broken = Date(timeIntervalSince1970: .nan)
    func machine() -> ReaderMachine {
        ReaderMachine(timing: ReaderMachine.Timing(poll: 300, endpointSource: "endpoint"), linked: mo, firstFetch: t0)
    }
    func reading() -> Usage { Usage(fiveHour: nil, fiveHourResets: nil, weekly: 30, weeklyResets: t0.addingTimeInterval(86400), fetchedAt: t0, source: "endpoint") }
    func reading(_ m: inout ReaderMachine) {
        _ = m.handle(.tick(now: t0, statusLine: nil, folderThere: true))
        _ = m.handle(.signInRead(token, generation: 0, now: t0))
    }

    // a refusal nothing waits for changes nothing and says nothing to do
    var idle = machine()
    let before = idle
    check(idle.refuses(.tick(now: broken, statusLine: nil, folderThere: true)), "the library refuses a tick with no time")
    check(idle.handle(.tick(now: broken, statusLine: nil, folderThere: true)) == [] && idle == before, "a refused tick: no actions, the reader unchanged")

    // a usage answer or failure refused under another generation (-1): the read ends as an old one's does. Nothing of it is taken,
    // the reader ticks at once, and that tick reads again
    let soon = t0.addingTimeInterval(1)
    let again = ReaderMachine.Action.fetchUsage(ReaderMachine.Request(key: "k1", generation: 0, asked: soon))
    for (what, event) in [("usage answer, generation -1", ReaderMachine.Event.usageAnswer(reading(), key: "k1", asked: t0, generation: -1, now: t0)),
                          ("usage failure, generation -1", .usageFailed(.http(500), asked: t0, generation: -1, now: t0))] {
        var m = machine()
        reading(&m)
        check(m.inFlight && m.refuses(event), "a read under way, and the library refuses its \(what)")
        let out = m.handle(event)
        check(out == [.tick] && !m.inFlight && m.usage == nil && !m.failing && m.fallingBackFrom == nil,
              "\(what) refused: the read ends, nothing taken, a tick at once (\(out), \(m.state))")
        let next = m.handle(.tick(now: soon, statusLine: nil, folderThere: true))
        check(next.contains(again) && m.inFlight, "\(what) refused: the next tick reads again (\(next))")
    }

    // refused under the current generation (no time asked, no time now): a failed read. Claude Code is asked, as after any failed
    // direct read; its answer refused too, the read ends, failed, and the next one waits for its time: never at once again
    for (what, event) in [("usage answer, no time asked", ReaderMachine.Event.usageAnswer(reading(), key: "k1", asked: broken, generation: 0, now: t0)),
                          ("usage failure, no time", .usageFailed(.http(500), asked: t0, generation: 0, now: broken))] {
        var m = machine()
        reading(&m)
        check(m.inFlight && m.refuses(event), "a read under way, and the library refuses its \(what)")
        let out = m.handle(event)
        check(out == [.askThroughClaude(ReaderMachine.Request(key: "k1", generation: 0, asked: t0))]
              && m.fallingBackFrom == .unexpectedReply && m.usage == nil,
              "\(what) refused: a failed direct read, so Claude Code is asked (\(out))")
        check(m.refuses(event), "…and the library refuses Claude Code's answer too")
        let ended = m.handle(event)
        check(ended == [.save] && !m.inFlight && m.failing && m.fallingBackFrom == nil,
              "\(what) refused twice: the read ends as failed, no tick at once (\(ended), \(m.state))")
        let at = m.handle(.tick(now: soon, statusLine: nil, folderThere: true))
        check(at == [.save], "\(what) refused: no read again at once (\(at))")
        let onTime = m.handle(.tick(now: t0.addingTimeInterval(300), statusLine: nil, folderThere: true))
        check(onTime.contains(.fetchUsage(ReaderMachine.Request(key: "k1", generation: 0, asked: t0.addingTimeInterval(300)))),
              "…the next read at its time (\(onTime))")
    }

    // a refused sign-in read: as a Keychain read that failed, looked for again after signInRetry; nothing is kept in its name
    var unread = machine()
    _ = unread.handle(.tick(now: t0, statusLine: nil, folderThere: true))
    let signIn = ReaderMachine.Event.signInRead(token, generation: 0, now: broken)
    check(unread.inFlight && unread.refuses(signIn), "the sign-in being read, and the library refuses the read with no time")
    let refusedRead = unread.handle(signIn)
    check(refusedRead == [.save] && !unread.inFlight && unread.kept == .unreadable,
          "the sign-in read refused: an unreadable one, the read over, no sign-in to keep (\(refusedRead), \(unread.state))")
    let early = unread.handle(.tick(now: t0.addingTimeInterval(59), statusLine: nil, folderThere: true))
    let later = unread.handle(.tick(now: t0.addingTimeInterval(60), statusLine: nil, folderThere: true))
    check(!early.contains(.readSignIn(generation: 0)) && later.contains(.readSignIn(generation: 0)),
          "…read again after signInRetry, not before (\(early), \(later))")

    // a lookup's answer refused: a lookup that answered nothing, tried again in a minute
    var looked = machine()
    reading(&looked)
    let answer = ReaderMachine.Event.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: broken)
    check(looked.lookupFails == 0 && looked.refuses(answer), "the library refuses the lookup's answer with no time")
    _ = looked.handle(answer)
    check(looked.lookupFails == 1 && looked.nextLookup == t0.addingTimeInterval(60) && looked.loginEmail == nil,
          "the lookup's answer refused: a lookup that failed, nothing taken from it")
    var unasked = machine()
    reading(&unasked)
    let timeless = ReaderMachine.Event.lookupAnswer(email: "mo@example.com", key: "k1", asked: broken, generation: 0, expected: nil, now: t0)
    check(unasked.refuses(timeless), "the library refuses a lookup's answer with no time asked")
    _ = unasked.handle(timeless)
    check(unasked.lookupFails == 1 && unasked.loginEmail == nil, "…it too is a lookup that failed")
    var otherwise = machine()
    reading(&otherwise)
    let numberless = ReaderMachine.Event.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: -1, expected: nil, now: t0)
    check(otherwise.refuses(numberless), "the library refuses a lookup's answer for generation -1")
    _ = otherwise.handle(numberless)
    check(otherwise.lookupFails == 1 && otherwise.nextLookup == t0.addingTimeInterval(60) && otherwise.loginEmail == nil,
          "…a lookup that failed all the same, nothing taken from it")

    // a profile with no plan, the hourly look under way. `known`: its account was looked up before, so the look is the plan look;
    // else it is the account lookup
    var none = PlanFacts(); none.orgType = "claude_free"; none.hasMax = false; none.hasPro = false
    let atHour = t0.addingTimeInterval(3600)
    func looking(known: Bool) -> (ReaderMachine, [ReaderMachine.Action]) {
        var m = machine()
        reading(&m)
        if known { _ = m.handle(.lookupAnswer(email: "mo@example.com", key: "k1", asked: t0, generation: 0, expected: nil, now: t0)) }
        _ = m.handle(.planLooked(none, key: "k1", asked: t0, generation: 0, now: t0))
        let out = m.handle(.tick(now: atHour, statusLine: nil, folderThere: true))
        return (m, out)
    }
    func isLook(_ a: ReaderMachine.Action) -> Bool {
        switch a {
        case .lookUp, .lookUpPlan: return true
        default: return false
        }
    }

    // the hourly lookup's answer refused: the look is over, tried again in five minutes
    var (nameless, hourly) = looking(known: false)
    let noName = ReaderMachine.Event.lookupAnswer(email: "mo@example.com", key: "k1", asked: atHour, generation: -1, expected: nil, now: atHour)
    check(hourly.contains(.lookUp(ReaderMachine.Request(key: "k1", generation: 0, asked: atHour))) && nameless.state == .noPlan
          && nameless.inFlight && nameless.refuses(noName), "no plan, the account being looked up, and the library refuses the answer for generation -1")
    let dropped = nameless.handle(noName)
    check(dropped == [.save] && !nameless.inFlight && nameless.state == .noPlan && nameless.loginEmail == nil
          && nameless.nextPlanCheck == atHour.addingTimeInterval(300), "the hourly lookup's answer refused: the look is over (\(dropped))")
    let retried = nameless.handle(.tick(now: atHour.addingTimeInterval(300), statusLine: nil, folderThere: true))
    check(retried.contains(where: isLook) && nameless.inFlight, "…looked at again in five minutes (\(retried))")

    // the plan look's answer refused under the current generation (no time asked): a failed look, on its usual retry
    var (failedLook, _) = looking(known: true)
    let untimed = ReaderMachine.Event.planLooked(none, key: "k1", asked: broken, generation: 0, now: atHour)
    check(failedLook.state == .noPlan && failedLook.inFlight && failedLook.refuses(untimed),
          "no plan, the profile being looked at, and the library refuses the answer with no time asked")
    let failedOut = failedLook.handle(untimed)
    check(failedOut == [.save] && !failedLook.inFlight && failedLook.nextPlanCheck == atHour.addingTimeInterval(300),
          "the plan look's answer refused: a failed look, no tick at once (\(failedOut))")
    let atOnce = failedLook.handle(.tick(now: atHour.addingTimeInterval(1), statusLine: nil, folderThere: true))
    let fiveOn = failedLook.handle(.tick(now: atHour.addingTimeInterval(300), statusLine: nil, folderThere: true))
    check(atOnce == [.save] && fiveOn.contains(where: isLook), "…looked at again in five minutes, not before (\(atOnce), \(fiveOn))")

    // refused under another generation (-1): the look ends as an old one's does, not in flight for ever; the next one comes on time
    var (planless, _) = looking(known: true)
    let facts = ReaderMachine.Event.planLooked(none, key: "k1", asked: atHour, generation: -1, now: atHour)
    check(planless.state == .noPlan && planless.inFlight && planless.refuses(facts),
          "no plan, the profile being looked at, and the library refuses the answer for generation -1")
    let ended = planless.handle(facts)
    check(ended == [.tick] && !planless.inFlight && planless.state == .noPlan && planless.planCheckedAt == t0,
          "the plan look's answer refused: the look ends, nothing taken from it (\(ended))")
    let nextLook = planless.handle(.tick(now: atHour.addingTimeInterval(3600), statusLine: nil, folderThere: true))
    check(nextLook.contains { if case .lookUpPlan = $0 { return true }; return false } && planless.inFlight,
          "…and the next look goes out at its time (\(nextLook))")

    // a renewal's end refused: the renewal ends, its result not taken (the note stays, no sign-in read forced)
    var renewed = machine()
    reading(&renewed)
    _ = renewed.handle(.usageAnswer(reading(), key: "k1", asked: t0, generation: 0, now: t0))
    _ = renewed.handle(.renewStarted(note: "renewing"))
    check(renewed.renewing && !renewed.inFlight, "a renewal is under way, no read")
    check(renewed.refuses(.renewEnded(note: "renewed", generation: -1)), "the library refuses a renewal's end for generation -1")
    let over = renewed.handle(.renewEnded(note: "renewed", generation: -1))
    check(over == [] && !renewed.renewing && renewed.renewNote == "renewing" && !renewed.forceLoginRead,
          "the renewal's end refused: it ends, its note and result not taken (\(over), \(renewed.renewNote ?? "nil"))")
    let onTime = renewed.handle(.tick(now: t0.addingTimeInterval(301), statusLine: nil, folderThere: true))
    check(onTime.contains(.fetchUsage(ReaderMachine.Request(key: "k1", generation: 0, asked: t0.addingTimeInterval(301)))),
          "…and the next tick reads again (\(onTime))")
}

// ============ the saved records are their owner's only (Store.writeStatus, status, tightenStatus; SafeFiles) ============
do {
    let ownAnnounce = Store.announceStatus
    Store.announceStatus = { _ in }
    let mask = umask(0o022); defer { umask(mask) }          // the usual one, under which a plain write is 0644
    func mode(_ url: URL) -> Int { var st = stat(); return lstat(url.path, &st) == 0 ? Int(st.st_mode & 0o7777) : -1 }
    func loosen(_ url: URL) { chmod(url.path, 0o644) }
    let id = "mode-test", folder = Store.statusFolder
    let json = folder.appendingPathComponent("\(id).json"), prev = folder.appendingPathComponent("\(id).prev")
    func saved(_ email: String, _ week: Double) -> StatusRecord {
        var s = StatusRecord(state: "ok"); s.weekly = week; s.updatedAt = Date(); s.loginEmail = email; s.numbersOwner = email
        return s
    }
    let bytes = Store.writeStatus(id, saved("ann@example.com", 40))
    check(mode(json) == 0o600 && bytes != nil && (try? Data(contentsOf: json)) == bytes, "a new record: 0600, its bytes as encoded")
    check(((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).allSatisfy { !$0.hasSuffix(".tmp") }, "…and no temp file left beside it")

    // an earlier version's: made 0600 on a load, the bytes and the held answer's stamp as they were
    loosen(json)
    let stamp = Store.stamp(id)
    check(mode(json) == 0o644 && Store.status(id)?.weekly == 40 && mode(json) == 0o600, "a loose record: read, and 0600 after")
    check((try? Data(contentsOf: json)) == bytes && Store.stamp(id) == stamp, "…its bytes and its stamp untouched")

    // a write over a loose one, and the copy kept of another account's numbers
    loosen(json)
    try! Data("{}".utf8).write(to: prev); loosen(prev)
    let next = Store.writeStatus(id, saved("bob@example.com", 7))
    check(mode(json) == 0o600 && mode(prev) == 0o600, "a write over loose files: the record and the kept copy both 0600")
    check((try? Data(contentsOf: json)) == next && (try? Data(contentsOf: prev)) == bytes, "…the new bytes, and the old record's as they were")
    loosen(prev)
    var e = AccountEntry(id: id, name: "Mode", label: "MODE", configDir: "\(home)/mode")
    e.seat = Seat(account: uuid(61), organization: uuid(71), email: "ann@example.com")
    check(Store.lastStatus(of: e)?.weekly == 40 && mode(prev) == 0o600, "a loose copy: read for the last week, and 0600 after")

    // the agent's start: every record and copy, also a profile's nobody reads; nothing else, and nothing through a link
    let other = folder.appendingPathComponent("notes.txt"), outside = URL(fileURLWithPath: "\(home)/mode-outside.json")
    let link = folder.appendingPathComponent("mode-link.json")
    for u in [other, outside] { try! Data("x".utf8).write(to: u); loosen(u) }
    try! fm.createSymbolicLink(at: link, withDestinationURL: outside)
    loosen(json); loosen(prev)
    Store.tightenStatus()
    check(mode(json) == 0o600 && mode(prev) == 0o600, "the agent's start: every record and copy 0600")
    check(mode(other) == 0o644 && mode(outside) == 0o644, "…another file and a link's target left as they are")

    // a write where a link lies replaces the link, never what it points at; one that can't be made leaves what was there
    check(SafeFiles.replace(link.path, with: Data("new".utf8)) && mode(link) == 0o600 && (try? String(contentsOf: outside, encoding: .utf8)) == "x",
          "a write over a link: the link replaced, its target untouched")
    check(!SafeFiles.replace("\(home)/no-such-folder/x.json", with: Data("new".utf8)), "no folder: not written, and said so")
    let was = fm.currentDirectoryPath, bare = folder.appendingPathComponent("mode-bare.json")
    check(fm.changeCurrentDirectoryPath(folder.path) && SafeFiles.replace("mode-bare.json", with: Data("new".utf8)) && mode(bare) == 0o600,
          "a bare name: written in the current folder")
    _ = fm.changeCurrentDirectoryPath(was)
    try? fm.removeItem(at: bare)
    [other, outside, link].forEach { try? fm.removeItem(at: $0) }
    Store.removeStatus(id)
    Store.announceStatus = ownAnnounce
}

// ============ the requests that carry a token (DirectTransport): nothing kept, a capped reply, no redirect elsewhere ============

/// Answers in the network's place, by the request's path. Nothing leaves the process.
final class StandInServer: URLProtocol {
    struct Reply { var headers: [String: String] = [:]; var chunks: [Data] = [] }
    nonisolated(unsafe) static var replies: [String: Reply] = [:]
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "api.example.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let reply = Self.replies[url.path],
              let head = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: reply.headers)
        else { client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist)); return }
        client?.urlProtocol(self, didReceive: head, cacheStoragePolicy: .allowed)
        for c in reply.chunks { client?.urlProtocol(self, didLoad: c) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
do {
    let c = DirectTransport.configuration
    check(c.urlCache == nil, "the transport: no URL cache")
    check(c.httpCookieStorage == nil && !c.httpShouldSetCookies && c.httpCookieAcceptPolicy == .never, "…no cookie store, none sent, none taken")
    check(c.requestCachePolicy == .reloadIgnoringLocalCacheData, "…and never an answer out of a cache")
    for path in ["usage", "profile"] {
        let r = UsageReader.request(path, DirectCredential("made-up-token")!)
        check(r.cachePolicy == .reloadIgnoringLocalCacheData && !r.httpShouldHandleCookies, "the \(path) request itself: no cache, no cookies")
        check(r.url?.absoluteString == "https://api.anthropic.com/api/oauth/\(path)"
              && r.value(forHTTPHeaderField: "Authorization") == "Bearer made-up-token", "…to its endpoint, with its token")
    }

    let asked = URL(string: "https://api.anthropic.com/api/oauth/usage")
    func follows(_ to: String?) -> Bool { DirectTransport.shouldFollowRedirect(from: asked, to: to.flatMap(URL.init(string:))) }
    check(follows("https://api.anthropic.com/v2") && follows("HTTPS://API.Anthropic.com/v2"), "a redirect on the same host is followed")
    check(follows("https://api.anthropic.com:443/v2"), "…also with its own port written out")
    check(!follows("https://api.anthropic.com:8443/v2"), "a redirect to another port is refused")
    for no in ["https://evil.example/api/oauth/usage", "https://sub.api.anthropic.com/v2", "https://anthropic.com/v2",
               "https://api.anthropic.com.evil.example/v2", "https://api.anthropic.com@evil.example/v2", "http://api.anthropic.com/v2", "/v2"] {
        check(!follows(no), "a redirect to \(no) is refused")
    }
    check(!follows(nil) && !DirectTransport.shouldFollowRedirect(from: nil, to: asked)
          && !DirectTransport.shouldFollowRedirect(from: URL(string: "file:///x"), to: URL(string: "https:///x")), "…and one with no host to compare")

    // sending, with the stand-in in the network's place on a copy of the transport's own settings
    let config = c.copy() as! URLSessionConfiguration
    config.protocolClasses = [StandInServer.self]
    final class Answer: @unchecked Sendable { var data: Data?, response: URLResponse?, error: Error?, calls = 0, onMain = false }
    /// Waits as the sign-in's word does: this thread, the main one, blocked on a semaphore.
    func ask(_ path: String, _ reply: StandInServer.Reply, maxBytes: Int = DirectTransport.maxBytes, with config: URLSessionConfiguration) -> Answer? {
        StandInServer.replies[path] = reply
        let a = Answer(), done = DispatchSemaphore(value: 0)
        DirectTransport.send(URLRequest(url: URL(string: "https://api.example.com\(path)")!), maxBytes: maxBytes, configuration: config) { d, r, e in
            a.data = d; a.response = r; a.error = e; a.calls += 1; a.onMain = Thread.isMainThread
            done.signal()
        }
        return done.wait(timeout: .now() + 10) == .success ? a : nil
    }
    func status(_ a: Answer?) -> Int? { (a?.response as? HTTPURLResponse)?.statusCode }
    func tooBig(_ a: Answer?) -> Bool { (a?.error as? URLError)?.code == .dataLengthExceedsMaximum && a?.data == nil && a?.calls == 1 }
    let half = Data(repeating: 0x61, count: 8)
    let fine = ask("/fine", .init(chunks: [Data("{\"a\":".utf8), Data("1}".utf8)]), with: config)
    check(fine?.data == Data("{\"a\":1}".utf8) && status(fine) == 200 && fine?.error == nil && fine?.calls == 1,
          "a reply within the cap: its whole body and its status, once")
    check(fine?.onMain == false, "…given while the main thread waits for it (never by way of the main queue)")
    check(ask("/exact", .init(headers: ["Content-Length": "16"], chunks: [half, half]), maxBytes: 16, with: config)?.data?.count == 16,
          "a reply of exactly the cap: taken")
    check(tooBig(ask("/says", .init(headers: ["Content-Length": "17"], chunks: [half]), maxBytes: 16, with: config)),
          "a reply that says it is bigger: given up at its header, no body")
    check(tooBig(ask("/grows", .init(chunks: [half, half, Data([0x61]), half]), maxBytes: 16, with: config)),
          "one that grows past the cap without saying so: given up, no body")
    let gone = ask("/gone-wrong", .init(headers: [:], chunks: []), with: { let k = config.copy() as! URLSessionConfiguration; k.protocolClasses = [FailingServer.self]; return k }())
    check((gone?.error as? URLError)?.code == .notConnectedToInternet && gone?.data == nil, "a request that fails: its own error, no body")

    // the delegate's own answers: the session has nothing to ask it about here, so it is asked directly
    let session = URLSession(configuration: config), url = URL(string: "https://api.example.com/fine")!
    let task = session.dataTask(with: url), collector = DirectTransport.Collector { _, _, _ in }
    let kept = CachedURLResponse(response: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data: half)
    var cached: [CachedURLResponse?] = []
    collector.urlSession(session, dataTask: task, willCacheResponse: kept) { cached.append($0) }
    check(cached.count == 1 && cached[0] == nil, "asked to cache a reply: no")
    func redirected(to: String) -> [URLRequest?] {
        var out: [URLRequest?] = []
        let moved = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": to])!
        collector.urlSession(session, task: task, willPerformHTTPRedirection: moved, newRequest: URLRequest(url: URL(string: to)!)) { out.append($0) }
        return out
    }
    check(redirected(to: "https://api.example.com/v2").first??.url?.path == "/v2", "sent on to the same host: goes")
    for no in ["https://evil.example/fine", "http://api.example.com/fine"] {
        let r = redirected(to: no)
        check(r.count == 1 && r[0] == nil, "sent on to \(no): stays")
    }
    session.invalidateAndCancel()
    let databases = (fm.enumerator(atPath: home)?.compactMap { $0 as? String } ?? []).filter { ($0 as NSString).lastPathComponent.hasPrefix("Cache.db") }
    check(databases.isEmpty, "no Cache.db anywhere in the home after all that: \(databases)")
}
/// A server that can't be reached.
final class FailingServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

// ============ the cache earlier versions left (DirectTransport.purgeLegacyURLCaches): those files, and nothing through a link ============
do {
    let caches = "\(home)/purge/Caches", outside = "\(home)/purge/outside"
    let app = "local.usage-n-uf", agent = "local.usage-n-uf-agent", database = ["Cache.db", "Cache.db-journal", "Cache.db-wal", "Cache.db-shm"]
    func purge() { DirectTransport.purgeLegacyURLCaches(in: URL(fileURLWithPath: caches)) }
    func there(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 }
    func text(_ p: String) -> String? { try? String(contentsOfFile: p, encoding: .utf8) }
    func fresh() { try? fm.removeItem(atPath: "\(home)/purge"); [caches, outside].forEach(mkdir) }

    fresh()
    for id in [app, agent, "\(app).work", "com.example.other"] {
        mkdir("\(caches)/\(id)/fsCachedData")
        for f in database + ["notes.txt", "fsCachedData/one"] { write("\(caches)/\(id)/\(f)", "x") }
    }
    write("\(caches)/Cache.db", "x")
    purge()
    for id in [app, agent] {
        check(database.allSatisfy { !there("\(caches)/\(id)/\($0)") }, "\(id): the database and its side files are gone")
        check(["notes.txt", "fsCachedData/one"].allSatisfy { text("\(caches)/\(id)/\($0)") == "x" }, "…the other files stay")
    }
    check(["\(app).work", "com.example.other"].allSatisfy { id in database.allSatisfy { text("\(caches)/\(id)/\($0)") == "x" } }
          && text("\(caches)/Cache.db") == "x", "another program's cache, and one beside the folders: untouched")
    purge()
    check(text("\(caches)/\(app)/notes.txt") == "x", "a second time, with nothing to remove: nothing happens")

    // a folder that is a link; files that are links (one to nothing), and one that is a folder
    fresh()
    for f in database { write("\(outside)/\(f)", "x") }
    try! fm.createSymbolicLink(atPath: "\(caches)/\(app)", withDestinationPath: outside)
    mkdir("\(caches)/\(agent)/Cache.db-shm")
    write("\(caches)/\(agent)/Cache.db-shm/inside", "x")
    try! fm.createSymbolicLink(atPath: "\(caches)/\(agent)/Cache.db", withDestinationPath: "\(outside)/Cache.db")
    try! fm.createSymbolicLink(atPath: "\(caches)/\(agent)/Cache.db-wal", withDestinationPath: "\(outside)/nothing")
    purge()
    check(database.allSatisfy { text("\(outside)/\($0)") == "x" }, "through a linked folder or a linked file: nothing outside is removed")
    check(there("\(caches)/\(app)") && there("\(caches)/\(agent)/Cache.db") && there("\(caches)/\(agent)/Cache.db-wal"), "…the links themselves stay")
    check(text("\(caches)/\(agent)/Cache.db-shm/inside") == "x", "…and a folder of that name")

    // no folders, no caches folder, none known
    fresh(); purge()
    try? fm.removeItem(atPath: caches); purge()
    DirectTransport.purgeLegacyURLCaches(in: nil)
    check(!there(caches), "nothing there: nothing made")
    try? fm.removeItem(atPath: "\(home)/purge")
}

print("reader checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
