// "Capacity across accounts", the numbers (Sources/Capacity*.swift) on made-up profiles: a plan's size from its usage tier (20x, 5x, a
// team seat's own tier, an unknown one), one account counted once however many profiles share it, the totals and the full count,
// the pace (none from too little history), the timeline (a full account's reset brings back 0, a cancelled plan's end, several weekly
// resets in a long window, short or covered), the renewal estimate (the 31st into a 30-day month, a typed date, no billing, a team
// seat), this month's spend, the prefs' bytes, and the record's new fields read from a real file in the throwaway home.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/capacity/home (Checks/run.sh sets and guards it). Fake data only:
// sample names (Work, Main, Lab, Side, Test), example.com addresses and made-up ids. Nothing here reads the Mac's own records.
import AppKit
import Combine
import Foundation
import ProfileCore
import audit_ui
@testable import UsageDockChecks

setbuf(stdout, nil)
Store.announce = {}; Store.announceStatus = { _ in }
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/capacity/home") else { print("refusing: HOME is \(home)"); exit(2) }
guard AppPlaces.folder.path.hasPrefix(home) else { print("refusing: the agent's folder is outside the throwaway home"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
func near(_ a: Double?, _ b: Double, _ eps: Double = 1e-6) -> Bool { a.map { abs($0 - b) <= eps } ?? false }
let fm = FileManager.default

// MARK: fixtures

var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
func D(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
    utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi, second: s))!
}
/// Fri 11 Dec 2026, 03:00 (UTC), the sketch's today.
let now = D(2026, 12, 11, 3, 0)
func H(_ h: Double) -> Date { now.addingTimeInterval(h * 3600) }

func id(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }
let work = id(1), main = id(2), lab = id(3), side = id(4), test = id(5), odd = id(6)

func plan(_ name: String?, tier: String?, type: String = "claude_max", billing: String? = "stripe_subscription", start: Date? = nil,
          user: String? = nil) -> Capacity.PlanFacts {
    Capacity.PlanFacts(name: name, organizationType: type, organizationTier: tier, userTier: user, seatTier: nil, billingType: billing, startedAt: start)
}
func status(_ weekly: Double?, resets: Date?, read: Date, credits: Double? = nil, account: String? = nil, state: String = "ok") -> StatusRecord {
    var s = StatusRecord(state: state)
    s.weekly = weekly; s.weeklyResets = resets; s.updatedAt = read
    if let credits { s.credits = Credits(enabled: true, used: credits, cap: nil, currency: "USD", out: false) }
    s.numbersAccount = account
    return s
}
func snap(_ h: Double, _ week: Double, resets: Date, who: String? = "w") -> LimitSnapshot {
    LimitSnapshot(at: H(h), five: nil, fiveResets: nil, week: week, weekResets: resets, who: who)
}
func prof(_ pid: String, _ name: String, account: String?, org: String? = nil, plan: Capacity.PlanFacts?, status: StatusRecord?,
          history: [LimitSnapshot] = []) -> Capacity.ProfileInput {
    // (a status goes in as the app hands it over: Store.status returns record.current(), which has dropped a week whose reset has passed,
    // numbers of an expired sign-in and the plan of an account with none. A raw record the app never gives would test a path it never takes.)
    Capacity.ProfileInput(id: pid, name: name, seat: account.map { Seat(account: $0, organization: org) }, plan: plan, status: status?.current(now: now),
                          history: history)
}
func key(_ account: String, _ org: String? = nil) -> String { Capacity.key(Seat(account: account, organization: org), profile: "x") }

let ultra = "default_claude_max_20x", max5 = "default_claude_max_5x"
let read = now.addingTimeInterval(-120)
let workReset = H(30), mainReset = D(2026, 12, 14, 14), labReset = D(2026, 12, 11, 18), testReset = D(2026, 12, 13, 11)
let sideEnd = D(2026, 12, 18)

/// The sketch's five accounts: Work and Main (Ultra), Lab and Side (Max 5x), Test (Pro); Side cancelled, ending on the 18th.
/// History for Work and Main only (Lab, Side and Test have none).
func sketch(history: Bool = true, workSpan: Double = 130) -> [Capacity.ProfileInput] {
    let wh = history ? [snap(-workSpan, 0, resets: workReset), snap(-workSpan * 0.77, 30, resets: workReset), snap(-workSpan * 0.46, 70, resets: workReset),
                        snap(0, 92, resets: workReset)] : []
    let mh = history ? [snap(-84, 0, resets: mainReset, who: "m"), snap(-40, 10, resets: mainReset, who: "m"), snap(0, 30, resets: mainReset, who: "m")] : []
    return [
        prof("p-work", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)),
             status: status(92, resets: workReset, read: read, credits: 12), history: wh),
        prof("p-main", "Main", account: main, plan: plan("Ultra", tier: ultra, start: D(2026, 6, 3, 10)),
             status: status(30, resets: mainReset, read: read), history: mh),
        prof("p-lab", "Lab", account: lab, plan: plan("Max", tier: max5, start: D(2026, 8, 21, 9)), status: status(0, resets: labReset, read: read)),
        prof("p-side", "Side", account: side, plan: plan("Max", tier: max5, start: D(2026, 7, 18, 9)), status: status(0, resets: nil, read: read)),
        prof("p-test", "Test", account: test, plan: plan("Pro", tier: "default_claude_ai", start: D(2026, 9, 15, 8)),
             status: status(0, resets: testReset, read: read)),
    ]
}
func sketchPrefs() -> CapacityPrefs {
    var p = CapacityPrefs()
    p.update(key(work)) { $0.price = 200 }
    p.update(key(main)) { $0.price = 200 }
    p.update(key(lab)) { $0.price = 100 }
    p.update(key(side)) { $0.price = 100; $0.cancelled = true; $0.renewal = sideEnd }
    p.update(key(test)) { $0.price = 20 }
    return p
}

// MARK: 1. the plan's size from its tier

do {
    func mult(_ name: String?, _ org: String?, user: String? = nil, type: String = "claude_max") -> Double? {
        plan(name, tier: org, type: type, user: user).weeklyMultiple
    }
    // the tier's number is its name, not the weekly multiple: "_20x" is Ultra, 10x Pro's week (claude.com/pricing, 2026-12-11)
    check(mult("Ultra", "default_claude_max_20x") == 10, "a 20x tier (Ultra) is 10 weeks of Pro, not 20")
    check(mult("Max", "default_claude_max_5x") == 5, "a 5x tier (Max) is 5")
    check(mult("Max", "default_claude_max_7x") == nil && mult("Max", "default_claude_max_10x") == nil && mult("Pro", "default_claude_max_1x") == nil
          && mult("Pro", "default_claude_max_7x") == nil, "any other _<n>x is not known: nil, never guessed (not even under a Pro name)")
    check(mult("Max", "default_claude_max_20x", user: "default_claude_max_7x", type: "claude_team") == nil,
          "a seat's own tier that isn't known is not known, whatever its organisation's tier says")
    check(mult("Max", "default_claude_max_20x", user: "default_raven", type: "claude_team") == nil
          && mult("Max", "default_claude_max_5x", user: "default_raven", type: "claude_team") == nil,
          "a seat's own tier with no _<n>x decides alone: not known, never the organisation's _20x or _5x")
    check(mult("Pro", "default_claude_max_20x", user: "default_raven", type: "individual") == 1, "...the Pro name is still the last fallback")
    check(plan("Max", tier: "default_claude_max_7x", type: "").isShown && plan("Max", tier: nil, type: "", user: "default_claude_max_7x").isShown
          && !plan("Max", tier: "default_raven", type: "").isShown,
          "a tier with an unknown _<n>x still shows a plan (size unknown is not no plan); one with no _<n>x and no paid type does not")
    check(mult("Max", "default_claude_max_20x", user: "default_claude_max_5x", type: "claude_team") == 5, "a team seat's own tier wins over its organisation's")
    check(mult("Max", "default_claude_max_5x", user: "  ", type: "claude_team") == 5, "a blank own tier is none: the organisation's is taken")
    check(mult("Team", nil, user: "default_claude_max_20x", type: "claude_team") == 10, "a seat's own tier alone sizes it")
    check(mult("Pro", nil, type: "individual") == 1, "a Pro plan with no tier is 1")
    check(mult("Pro", "default_claude_ai", type: "individual") == 1, "a tier with no multiple is 1")
    check(mult("pro", "default_claude_pro") == 1, "a Pro plan's own tier (no multiple) is 1")
    check(mult("Ultra", nil) == nil, "no tier under a plan that isn't Pro: not known, never guessed")
    check(mult(nil, nil) == nil, "no tier, no name: not known")
    check(mult("Max", "default_claude_max") == nil, "a tier with no multiple under a Max plan: not known")
    check(Capacity.tierNumber("default_claude_max_20x") == 20 && Capacity.tierNumber("x") == nil
          && Capacity.tierNumber("default_0x") == nil && Capacity.tierNumber("default_20") == nil && Capacity.tierNumber("") == nil,
          "the tier's number is the last _<n>x, n above 0")
    check(Capacity.weeklyMultiple(tierNumber: 20) == 10 && Capacity.weeklyMultiple(tierNumber: 5) == 5 && Capacity.weeklyMultiple(tierNumber: 1) == nil
          && Capacity.weeklyMultiple(tierNumber: 7) == nil && Capacity.weeklyMultiple(tierNumber: 10) == nil,
          "a tier's number gives its weekly multiple: 20 is 10, 5 is 5, any other is not known")
    check(plan("Team", tier: nil, type: "claude_team").isTeam && !plan("Max", tier: ultra).isTeam, "a team seat is organisationType claude_team")
    check(plan("Ent", tier: nil, type: "claude_enterprise").isTeam && plan("Ent", tier: nil, type: "Team").isTeam
          && ![plan("Pro", tier: nil, type: "claude_pro"), plan("Max", tier: nil, type: "individual"), plan(nil, tier: nil, type: "")].contains { $0.isTeam },
          "any organisation type that isn't personal (team, enterprise) is paid by the organisation; a personal or missing type is not")
    // an unknown tier is never sized as Pro: a team seat whose organisation's tier is only "default_raven" has no size
    check(plan("Team", tier: "default_raven", type: "claude_team").weeklyMultiple == nil && plan("Team", tier: "default_raven", type: "claude_team").tier != nil
          && plan("Team", tier: "default_raven", type: "claude_team", user: "default_claude_max_5x").weeklyMultiple == 5,
          "a team seat with only default_raven has no size; its own default_claude_max_5x sizes it")
    check(plan(nil, tier: "default_raven", type: "claude_pro").weeklyMultiple == 1 && plan("Pro", tier: nil, type: "individual").weeklyMultiple == 1
          && plan("Claude Pro", tier: "default_raven", type: "claude_max").weeklyMultiple == nil && plan(nil, tier: "default_raven", type: "claude_max").weeklyMultiple == nil,
          "Pro is its name or its organisation type; any other tier with no multiple is not known")
    check(plan("Free", tier: nil, type: "free").weeklyMultiple == nil && !plan("Free", tier: nil, type: "free").isShown && !plan("Free", tier: "default_raven", type: "free").isShown
          && plan("Max", tier: max5, type: "free").isShown && plan("Team", tier: "default_raven", type: "claude_team").isShown && plan(nil, tier: nil, type: "claude_pro").isShown,
          "a free-type record shows no plan; a known size, a team or a paid type does")

    // size against the compared plan
    let five = plan("Max", tier: max5)
    var q = CapacityPrefs()
    func size(_ c: Capacity.ComparedPlan) -> Double? {
        q.compared = c
        return Capacity.lines([prof("a", "A", account: work, plan: five, status: status(50, resets: H(10), read: read))], prefs: q, now: now, calendar: utc).first?.size
    }
    check(size(.ultra) == 0.5 && size(.max) == 1 && size(.pro) == 5, "size = weekly multiple / the compared plan's: Max (5x) is 0.5 of Ultra, 1 of Max, 5 of Pro")
    // each plan against Ultra: a 20x tier is a whole Ultra week, Max half, Pro a tenth; an unknown _7x has no size
    func sizeOf(_ p: Capacity.PlanFacts) -> Double? {
        q.compared = .ultra
        return Capacity.lines([prof("a", "A", account: work, plan: p, status: status(50, resets: H(10), read: read))], prefs: q, now: now, calendar: utc).first?.size
    }
    check(sizeOf(plan("Ultra", tier: ultra)) == 1.0 && sizeOf(plan("Max", tier: max5)) == 0.5 && sizeOf(plan("Pro", tier: nil, type: "individual")) == 0.1
          && sizeOf(plan("Max", tier: "default_claude_max_7x")) == nil, "against Ultra: a 20x tier gives 1.0, 5x 0.5, Pro 0.1, an unknown _7x nil")
    q.compared = .max
    check(Capacity.lines([prof("a", "A", account: work, plan: plan("Ultra", tier: ultra), status: status(50, resets: H(10), read: read))], prefs: q, now: now, calendar: utc).first?.size == 2.0,
          "against Max: an Ultra week is 2.0")

    // the new record fields, read from a real file (never the account's address or token for this)
    let cfg = home + "/cfg-plan"
    try? fm.createDirectory(atPath: cfg, withIntermediateDirectories: true)
    let json = """
    {"oauthAccount":{"accountUuid":"\(work)","organizationUuid":"\(id(90))","emailAddress":"work@example.com","organizationType":"claude_max",
    "planDisplayName":"Ultra","organizationRateLimitTier":"default_claude_max_20x","userRateLimitTier":"default_claude_max_5x","seatTier":"standard",
    "billingType":"stripe_subscription","subscriptionCreatedAt":"2026-11-22T12:00:00.123456Z","accessToken":"never-read"},"projects":{}}
    """
    try? json.write(toFile: cfg + "/.claude.json", atomically: true, encoding: .utf8)
    let rec = ClaudeFiles.record(at: cfg + "/.claude.json")
    check(rec?.organizationRateLimitTier == "default_claude_max_20x" && rec?.userRateLimitTier == "default_claude_max_5x" && rec?.seatTier == "standard"
          && rec?.billingType == "stripe_subscription" && rec?.subscriptionCreatedAt == "2026-11-22T12:00:00.123456Z",
          "the record carries the usage tiers, the seat tier, the billing type and the start date")
    let facts = rec.flatMap { Capacity.PlanFacts($0) }
    check(facts?.name == "Ultra" && facts?.weeklyMultiple == 5 && facts?.billingType == "stripe_subscription"
          && abs(facts?.startedAt?.timeIntervalSince(D(2026, 11, 22, 12)) ?? 99) < 1, "plan facts from the record: name, the seat's tier first, the start date with its fractions")
    check(ClaudeFiles.oauthBlock(at: cfg + "/.claude.json")?["billingType"] == nil && ClaudeFiles.oauthBlock(at: cfg + "/.claude.json")?["planDisplayName"] as? String == "Ultra",
          "the kit's parse (oauthBlock) is unchanged")
    check(Capacity.PlanFacts(ClaudeFiles.Record(["emailAddress": "x@example.com", "accessToken": "t"])) == nil, "a record with no plan fields has no plan facts")
    check(Capacity.parseDate("2026-11-22T12:00:00Z") == D(2026, 11, 22, 12) && Capacity.parseDate("2026-11-22", calendar: utc) == D(2026, 11, 22)
          && Capacity.parseDate("soon") == nil && Capacity.parseDate("2026-13-45", calendar: utc) == nil, "start dates: with or without fractions, a day alone, junk is none")
    // a day alone is that day where the user is: midnight of the 22nd west of UTC is 08:00 UTC, east of it the 21st at 15:00
    var la = Calendar(identifier: .gregorian); la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    var tk = Calendar(identifier: .gregorian); tk.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    check(Capacity.parseDate("2026-11-22", calendar: la) == D(2026, 11, 22, 8) && Capacity.parseDate("2026-11-22", calendar: tk) == D(2026, 11, 21, 15)
          && Capacity.parseDate("2026-11-22T12:00:00Z", calendar: la) == D(2026, 11, 22, 12), "a day-only date parses in the local calendar west and east of UTC; a full time is an instant")
}

// MARK: 2. accounts, not profiles

do {
    let shared = plan("Ultra", tier: ultra)
    let a = prof("p1", "Work", account: work, org: id(90), plan: shared, status: status(40, resets: H(30), read: now.addingTimeInterval(-600)))
    let b = prof("p2", "Work (copy)", account: work.uppercased(), org: id(90).uppercased(), plan: shared, status: status(55, resets: H(30), read: now.addingTimeInterval(-60)))
    let other = prof("p3", "Main", account: main, plan: shared, status: status(10, resets: H(30), read: read))
    var ls = Capacity.lines([a, b, other], now: now, calendar: utc)
    check(ls.count == 2 && ls[0].profiles == ["p1", "p2"] && ls[0].label == "Work", "two profiles on one account (ids in any case) are one line, named for the first profile")
    check(ls[0].weekUsed == 55 && ls[0].readAt == now.addingTimeInterval(-60), "the newest reading of the account's profiles is the one used")
    check(near(Capacity.totals(ls).left, 45 + 90) && Capacity.totals(ls).accounts == 2, "the account counts once in the totals: 45 + 90, not 45 + 45 + 90")
    // the same account id in two organisations is two accounts; a seat that records no organisation joins the one group
    // with its account id, but when two organisations have it, it stays alone (never guessed)
    let inA = prof("p1", "A", account: work, org: id(91), plan: shared, status: status(10, resets: H(5), read: now.addingTimeInterval(-300)))
    let inB = prof("p2", "B", account: work, org: id(92), plan: shared, status: status(20, resets: H(5), read: read))
    let noOrg = prof("p3", "None", account: work, plan: shared, status: status(30, resets: H(5), read: now.addingTimeInterval(-60)))
    ls = Capacity.lines([inA, inB], now: now, calendar: utc)
    check(ls.count == 2 && ls[0].key != ls[1].key, "the same account id in another organisation is another account")
    ls = Capacity.lines([inA, noOrg], now: now, calendar: utc)
    check(ls.count == 1 && ls[0].profiles == ["p1", "p3"] && ls[0].key == key(work, id(91)) && ls[0].weekUsed == 30,
          "a seat with no organisation joins the only group with its account id (one account, not two)")
    ls = Capacity.lines([noOrg, inA], now: now, calendar: utc)
    check(ls.count == 1 && ls[0].profiles == ["p3", "p1"] && ls[0].key == key(work, id(91)), "...whichever profile comes first")
    ls = Capacity.lines([inA, inB, noOrg], now: now, calendar: utc)
    check(ls.count == 3 && Set(ls.map(\.key)).count == 3, "with two organisations holding the account id, the seat with none stays its own account")
    ls = Capacity.lines([noOrg, prof("p4", "Other", account: main, org: id(91), plan: shared, status: status(5, resets: H(5), read: read))], now: now, calendar: utc)
    check(ls.count == 2, "...and one with no group of its account id is alone")
    // a profile with no account is never merged with another and is left out, with its reason
    ls = Capacity.lines([prof("p1", "Nobody", account: nil, plan: shared, status: status(10, resets: H(5), read: read)),
                         prof("p2", "Also nobody", account: nil, plan: shared, status: status(10, resets: H(5), read: read))], now: now, calendar: utc)
    check(ls.count == 2 && ls.allSatisfy { $0.excluded == .noAccount }, "profiles with no account: each its own, left out as no account")
    // numbers read for another account are not this account's; with no other reading it has none
    ls = Capacity.lines([prof("p1", "Work", account: work, plan: shared, status: status(40, resets: H(30), read: read, account: main))], now: now, calendar: utc)
    check(ls[0].excluded == Capacity.Exclusion.otherAccountsNumbers && ls[0].weekUsed == nil, "a reading for another account is dropped, and said so")
    ls = Capacity.lines([prof("p1", "Work", account: work, plan: shared, status: status(40, resets: H(30), read: read, account: main)),
                         prof("p2", "Work 2", account: work, plan: shared, status: status(25, resets: H(30), read: now.addingTimeInterval(-3600), account: work))],
                        now: now, calendar: utc)
    check(ls[0].excluded == nil && ls[0].weekUsed == 25, "the account's own older reading is used when the newer one is another's")
    // no reading, a passed reset, a signed-out profile
    ls = Capacity.lines([prof("a", "A", account: work, plan: shared, status: nil),
                         prof("b", "B", account: main, plan: shared, status: status(40, resets: H(-1), read: now.addingTimeInterval(-7200))),
                         prof("c", "C", account: lab, plan: shared, status: status(40, resets: H(5), read: read, state: "noLogin"))], now: now, calendar: utc)
    check(ls.allSatisfy { $0.excluded == .noReading }, "no record, a week whose reset has passed, a signed-out sign-in: no reading, left out")
    check(!ls[0].signedOut && !ls[1].signedOut && ls[2].signedOut && !ls[2].noPlan, "only the signed-out sign-in says signed out (no record and an old week are just no reading)")
    // a plan that ended on the account (the reader's state noPlan) and an expired sign-in are told apart from a plain missing reading
    ls = Capacity.lines([prof("a", "A", account: work, plan: shared, status: status(nil, resets: nil, read: read, state: "noPlan")),
                         prof("b", "B", account: main, plan: shared, status: status(40, resets: H(5), read: read, state: "expired")),
                         prof("c", "C", account: lab, plan: shared, status: status(40, resets: H(5), read: read))], now: now, calendar: utc)
    check(ls[0].noPlan && !ls[0].signedOut && ls[1].signedOut && !ls[1].noPlan && !ls[2].signedOut && !ls[2].noPlan,
          "no plan on the account and an expired sign-in are flagged; an account with a reading is neither")
    // a profile on a shared account whose sign-in is out does not make the account signed out while another one has a reading
    ls = Capacity.lines([prof("a", "A", account: work, plan: shared, status: status(40, resets: H(5), read: read, state: "noLogin")),
                         prof("b", "B", account: work, plan: shared, status: status(30, resets: H(5), read: read))], now: now, calendar: utc)
    check(ls.count == 1 && ls[0].weekUsed == 30 && !ls[0].signedOut, "one profile signed out, another still reading the same account: the account has its reading")
    // staleness is marked, never dropped
    ls = Capacity.lines([prof("a", "A", account: work, plan: shared, status: status(40, resets: H(5), read: now.addingTimeInterval(-40 * 60))),
                         prof("b", "B", account: main, plan: shared, status: status(40, resets: H(5), read: now.addingTimeInterval(-60)))], now: now, calendar: utc)
    check(ls[0].stale && !ls[1].stale && Capacity.totals(ls).anyStale && Capacity.totals(ls).counted == 2, "a reading 40 minutes old is stale and still counts")
    check(Capacity.totals(ls).oldestRead == now.addingTimeInterval(-40 * 60) && Capacity.totals(ls).newestRead == now.addingTimeInterval(-60), "oldest and newest reading")
    // prefs are keyed by the account: both profiles of a shared account get its price
    var p = CapacityPrefs(); p.update(key(work, id(90))) { $0.price = 123 }
    ls = Capacity.lines([a, b], prefs: p, now: now, calendar: utc)
    check(ls.count == 1 && ls[0].payment.price == 123, "the price is the account's, whichever profile asks")
}

// MARK: 3. now and the totals

do {
    let m = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    check(m.lines.map(\.label) == ["Work", "Main", "Lab", "Side", "Test"], "one line per account, in profile order")
    check(m.lines.map { $0.size } == [1, 1, 0.5, 0.5, 0.1], "sizes against Ultra: 1, 1, 0.5, 0.5, 0.1")
    check(zip(m.lines.map { $0.left }, [8.0, 70, 50, 50, 10]).allSatisfy { near($0, $1) }, "week left x size: 8, 70, 50, 50, 10 (percent of an Ultra week)")
    check(near(m.totals.left, 188) && near(m.totals.ceiling, 310), "188% left of 310% when all are full (the sketch's numbers)")
    check(m.totals.full == 3 && m.totals.counted == 5 && m.totals.accounts == 5 && m.totals.excluded.isEmpty, "3 of 5 full")
    check(m.lines.map(\.isFull) == [false, false, true, true, true], "full means nothing used this week")
    check(m.lines[0].weekResets == workReset && m.lines[3].weekResets == nil && m.lines[0].readAt == read && !m.lines[0].stale, "reset time and reading time per account")
    // a tiny use rounds to full (under half a percent)
    check(Capacity.lines([prof("a", "A", account: work, plan: plan("Max", tier: max5), status: status(0.4, resets: H(5), read: read)),
                          prof("b", "B", account: main, plan: plan("Max", tier: max5), status: status(0.6, resets: H(5), read: read))],
                         now: now, calendar: utc).map(\.isFull) == [true, false], "0.4% used is full, 0.6% is not")
    // a week over 100% counts as nothing left, never negative
    check(Capacity.lines([prof("a", "A", account: work, plan: plan("Max", tier: max5), status: status(130, resets: H(5), read: read))],
                         now: now, calendar: utc)[0].left == 0, "over 100% used: nothing left, not less")
    // the compared plan
    var pr = sketchPrefs(); pr.compared = .max
    let mm = Capacity.model(sketch(), prefs: pr, now: now, calendar: utc)
    check(near(mm.totals.left, 8 * 2 + 70 * 2 + 100 + 100 + 20) && near(mm.totals.ceiling, 200 + 200 + 100 + 100 + 20), "against a Max (5x) week: Ultra counts 2, Pro 0.2")
    // an unknown tier is left out of the totals, with its reason, never guessed
    var withOdd = sketch()
    withOdd.append(prof("p-odd", "Odd", account: odd, plan: plan("Ultra", tier: nil), status: status(10, resets: H(40), read: read)))
    let wo = Capacity.model(withOdd, prefs: sketchPrefs(), now: now, calendar: utc)
    check(near(wo.totals.left, 188) && wo.totals.counted == 5 && wo.totals.accounts == 6 && wo.totals.full == 3, "an account of unknown size is not in the totals")
    check(wo.totals.excluded == [Capacity.Excluded(key: key(odd), label: "Odd", reason: .unknownSize)] && wo.lines[5].size == nil && wo.lines[5].left == nil,
          "...and is named with the reason, with no size")
    check(!wo.timeline.events.contains { $0.account == key(odd) }, "...and has no events on the timeline")
    check(!Capacity.Exclusion.unknownSize.words.isEmpty && !Capacity.Exclusion.noReading.words.isEmpty, "every reason has words")
    // empty
    let none = Capacity.model([], now: now, calendar: utc)
    check(none.totals.left == 0 && none.totals.counted == 0 && none.pace == nil && none.timeline.events.isEmpty && none.timeline.future.count == 2, "no profiles: zeros, no pace, a flat line")
}

// MARK: 4. pace

do {
    let m = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    let wRate = 92 / (130.0 / 24), mRate = 30 / 3.5
    check(near(m.pace?.perDay, wRate + mRate) && near(m.pace?.perWeek, (wRate + mRate) * 7), "pace: what rose over the readings' span, a day's worth, in the unit")
    check(m.pace?.accounts == 2 && m.pace?.of == 5 && near(m.pace?.span, 130 * 3600), "made of the two accounts with history, of five counted")
    check(near(m.pace?.byAccount[key(work)], wRate) && near(m.pace?.byAccount[key(main)], mRate), "each account's own part")
    // sized: a Max account's rise counts a half
    var h = [snap(-100, 0, resets: H(50)), snap(-50, 20, resets: H(50)), snap(0, 40, resets: H(50))]
    var ls = Capacity.lines([prof("a", "A", account: lab, plan: plan("Max", tier: max5), status: status(40, resets: H(50), read: read), history: h)], now: now, calendar: utc)
    check(near(Capacity.pace(ls, now: now)?.perDay, 40 * 0.5 / (100.0 / 24)), "a Max (5x) account's use counts 0.5 of an Ultra's")
    // too little history: under three days, under two readings, an old newest reading, none
    h = [snap(-40, 0, resets: H(50)), snap(-20, 10, resets: H(50)), snap(0, 20, resets: H(50))]
    ls = Capacity.lines([prof("a", "A", account: lab, plan: plan("Max", tier: max5), status: status(20, resets: H(50), read: read), history: h)], now: now, calendar: utc)
    check(Capacity.pace(ls, now: now) == nil, "40 hours of history is too short: no pace, not a small one")
    check(Capacity.weekUse([snap(0, 5, resets: H(50))], now: now) == nil && Capacity.weekUse([], now: now) == nil, "one reading or none: no pace")
    check(Capacity.weekUse([snap(-130, 0, resets: H(50)), snap(-30, 20, resets: H(50))], now: now) == nil, "a newest reading over a day old says nothing of use now")
    check(Capacity.model(sketch(workSpan: 50), prefs: sketchPrefs(), now: now, calendar: utc).pace?.accounts == 1, "an account with too little history is left out of the pace, not counted as 0")
    check(Capacity.model(sketch(history: false), prefs: sketchPrefs(), now: now, calendar: utc).pace == nil, "no history at all: no pace")
    // readings of the last 7 days only
    check(Capacity.weekUse([snap(-300, 0, resets: H(-100)), snap(-200, 50, resets: H(-100)), snap(-130, 0, resets: H(50)), snap(-10, 30, resets: H(50))], now: now)?.points == 30,
          "readings older than 7 days are not looked at")
    // a new week starts from 0; a fall inside one week is no use
    let across = Capacity.weekUse([snap(-120, 80, resets: H(-60)), snap(-70, 90, resets: H(-60)), snap(-50, 10, resets: H(108)), snap(0, 25, resets: H(108))], now: now)
    check(across?.points == 10 + 10 + 15, "a reading in a new week counts in full from 0, then its rise: 10 + 10 + 15")
    let wobble = Capacity.weekUse([snap(-120, 50, resets: H(50)), snap(-60, 40, resets: H(50)), snap(0, 45, resets: H(50))], now: now)
    check(wobble?.points == 5, "a fall inside one week counts nothing, the rise after it counts: 5")
    // a profile that switched account: only the newest account's readings
    let mixed = Capacity.accountHistory([[snap(-100, 90, resets: H(50), who: "old"), snap(-50, 5, resets: H(50), who: "w"), snap(0, 9, resets: H(50), who: "w")]])
    check(mixed.count == 2 && mixed.allSatisfy { $0.who == "w" }, "another account's older readings in the profile's history are left out")
    // two profiles on one account: the history whose newest reading is newest
    let two = Capacity.accountHistory([[snap(-100, 1, resets: H(50)), snap(-10, 5, resets: H(50))], [snap(-100, 1, resets: H(50)), snap(-1, 6, resets: H(50))]])
    check(two.last?.week == 6, "of two profiles' histories, the newer one is the account's")
    // ...but a history that names the account (who = Account.sha8 of its id) is preferred to a newer one of another account
    let mine = [snap(-100, 1, resets: H(50), who: Account.sha8(work)), snap(-20, 7, resets: H(50), who: Account.sha8(work))]
    let theirs = [snap(-100, 1, resets: H(50), who: Account.sha8(main)), snap(-1, 9, resets: H(50), who: Account.sha8(main))]
    check(Capacity.accountHistory([mine, theirs], account: work).last?.week == 7 && Capacity.accountHistory([mine, theirs], account: work.uppercased()).last?.week == 7
          && Capacity.accountHistory([mine, theirs], account: id(77)).last?.week == 9 && Capacity.accountHistory([mine, theirs]).last?.week == 9,
          "the history whose who names the account is the account's, in either case of its id; none naming it: the newest")
    let viaLines = Capacity.lines([prof("a", "A", account: work, plan: plan("Ultra", tier: ultra), status: status(40, resets: H(50), read: read), history: mine),
                                   prof("b", "B", account: work, plan: plan("Ultra", tier: ultra), status: status(40, resets: H(50), read: read), history: theirs)],
                                  now: now, calendar: utc)
    check(viaLines.count == 1 && viaLines[0].history.last?.week == 7, "an account's profile holding another account's newer history doesn't give it its readings")
}

// MARK: 5. the timeline

do {
    let m = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    let t = m.timeline, P = m.pace!.perDay
    check(t.from == now && t.to == H(168), "seven days from now")
    check(t.events.map(\.label) == ["Lab", "Work", "Test", "Main", "Test", "Side"] && t.events.map(\.kind) == [.reset, .reset, .reset, .reset, .renewal, .end],
          "events by time: resets, a renewal, an end: \(t.events.map(\.label))")
    check(t.events.map(\.at) == [labReset, workReset, testReset, mainReset, D(2026, 12, 15, 8), sideEnd], "at their own times")
    // a full account's reset brings back 0 and is listed; a Pro account too
    check(t.events[0].isFull && t.events[0].change == 0 && t.events[2].isFull && t.events[2].change == 0, "Lab's and Test's resets (full accounts) bring back 0, and are listed as such")
    // Work: 92 used + what's expected before the reset, never over a full week
    check(near(t.events[1].change, 100) && !t.events[1].isFull, "Work's reset brings back its used 92 + expected use, capped at its week (100)")
    // Main: 30 used so far + its own share of the pace, and all of the pace from when Work (8 left) runs out until Work's reset
    let wRate = 92 / (130.0 / 24), mRate = 30 / 3.5
    let workOut = 8 / wRate, mainLeftAtReset = 70 - mRate * workOut - P * (1.25 - workOut) - mRate * (83.0 / 24 - 1.25)
    check(near(t.events[3].change, 100 - mainLeftAtReset), "Main's reset brings back what it has used by then, with Work's share spilled onto it while Work is out: \(t.events[3].change)")
    // an end takes what the account has left then
    check(near(t.events[5].change, -50) && t.events[5].price == 100, "Side ends: -50 (a full Max week), leaving the totals")
    check(t.events[4].change == 0 && t.events[4].price == 20, "Test's renewal on the 15th, $20, with no effect on what's left")
    // the line
    let atWorkBefore = 188 - P * 1.25
    let atMainBefore = atWorkBefore + 100 - P * (83.0 - 30) / 24
    let atEndBefore = atMainBefore + t.events[3].change - P * (165.0 - 83) / 24
    check(t.future.count == 8 && t.future[0] == Capacity.Point(at: now, value: 188), "the line starts at what's left now: 188")
    check(t.future[1].at == workReset && near(t.future[1].value, atWorkBefore) && t.future[2].at == workReset && near(t.future[2].value, atWorkBefore + 100),
          "falls with the pace to Work's reset, then jumps up by what comes back")
    check(t.future[3].at == mainReset && near(t.future[3].value, atMainBefore) && near(t.future[4].value, atMainBefore + t.events[3].change), "and again at Main's")
    check(t.future[5].at == sideEnd && near(t.future[5].value, atEndBefore) && near(t.future[6].value, atEndBefore - 50), "steps down by 50 where Side ends")
    check(t.future[7].at == t.to && near(t.future[7].value, atEndBefore - 50 - P * 3.0 / 24), "and goes on falling to the end of the window")
    check(t.ceiling == [Capacity.Point(at: now, value: 310), Capacity.Point(at: sideEnd, value: 310), Capacity.Point(at: sideEnd, value: 260), Capacity.Point(at: t.to, value: 260)],
          "the top line (all full) is 310, steps to 260 where Side ends")
    check(t.future.allSatisfy { $0.value >= 0 && $0.value <= 310 }, "never below 0 or above everything")
    check(t.cover == .covered && t.runsOutAt == nil && t.nextBack?.label == "Work", "at this pace it's covered to every reset; the next that brings capacity back is Work's")

    // the same without a pace: flat between events, what comes back is only what's been used, "unknown" not "covered"
    let np = Capacity.model(sketch(history: false), prefs: sketchPrefs(), now: now, calendar: utc)
    check(np.pace == nil && np.timeline.cover == .unknown && np.timeline.runsOutAt == nil, "no pace: cover is unknown")
    check(near(np.timeline.events[1].change, 92) && near(np.timeline.events[3].change, 30), "...and a reset brings back only what's used so far: 92, 30")
    check(near(np.timeline.future[1].value, 188) && near(np.timeline.future[2].value, 280) && np.timeline.future.allSatisfy { $0.value <= 310 }, "...the line is flat to the first reset (188), then +92")
    // short: little left, a reset far off, a pace that eats it first
    let hist = [snap(-84, 0, resets: H(83)), snap(-40, 40, resets: H(83)), snap(0, 82, resets: H(83))]
    let one = [prof("a", "Main", account: main, plan: plan("Ultra", tier: ultra), status: status(82, resets: H(83), read: read), history: hist)]
    let short = Capacity.model(one, now: now, calendar: utc)
    let rate = 82 / 3.5, hit = now.addingTimeInterval(18 / rate * 86400)
    var shortFrom: Date? = nil
    if case .short(let f) = short.timeline.cover { shortFrom = f }
    check(near(short.pace?.perDay, rate) && abs(shortFrom?.timeIntervalSince(hit) ?? 99) < 0.01 && abs(short.timeline.runsOutAt?.timeIntervalSince(hit) ?? 99) < 0.01,
          "18% left at 23 points a day, the next reset in 3.5 days: short from the hour it reaches 0")
    check(short.timeline.future.contains { $0.value == 0 && abs($0.at.timeIntervalSince(hit)) < 0.01 } && short.timeline.future.contains(Capacity.Point(at: H(83), value: 0)),
          "the line touches 0 at that time and stays there until the reset")
    check(near(short.timeline.events[0].change, 100), "...and the reset still brings back the full week (everything used)")
    // a reset that comes first doesn't cover the rest of the window: short whenever the line reaches 0 in it
    let soon = [prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(92, resets: H(5), read: read),
                     history: [snap(-100, 0, resets: H(5)), snap(-50, 40, resets: H(5)), snap(0, 92, resets: H(5))])]
    let cov = Capacity.model(soon, now: now, calendar: utc)
    var covFrom: Date? = nil
    if case .short(let f) = cov.timeline.cover { covFrom = f }
    check(cov.timeline.runsOutAt != nil && cov.timeline.runsOutAt! > H(5) && covFrom == cov.timeline.runsOutAt && cov.timeline.nextBack?.at == H(5),
          "a reset before it runs out still leaves it short, from when the line reaches 0 later in the window (not covered)")
    // fix 4: the split adds up. Work has 8 left and takes all of a 20-a-day pace; Lab (a full Max, 50) resets on day 3. When Work is
    // out, its share goes to Lab, so Lab's reset brings back the 50 it really used, and the line goes up there (Work 8 + Lab 50 = 58,
    // used up at 20 a day on day 2.9, before Lab's reset)
    let spillWork = [snap(-96, 12, resets: H(100)), snap(0, 92, resets: H(100))]
    let spillIn = [prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(92, resets: H(100), read: read), history: spillWork),
                   prof("b", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(0, resets: H(72), read: read))]
    let sp = Capacity.model(spillIn, now: now, calendar: utc).timeline
    let labBack = sp.events.first { $0.label == "Lab" && $0.kind == .reset }
    check(near(Capacity.model(spillIn, now: now, calendar: utc).pace?.perDay, 20) && near(labBack?.change, 50) && labBack?.isFull == true,
          "Work 8 left, Lab full at 50 resetting on day 3, 20 a day all on Work: Lab's reset brings back its 50")
    check(sp.future.first?.value == 58 && sp.future.contains { abs($0.at.timeIntervalSince(H(72))) < 0.01 && abs($0.value) < 1e-6 }
          && sp.future.contains { abs($0.at.timeIntervalSince(H(72))) < 0.01 && abs($0.value - 50) < 1e-6 },
          "...and the line, which reached 0 before that, goes up by 50 there")
    check(abs((sp.runsOutAt?.timeIntervalSince(now) ?? 0) - 58.0 / 20 * 86400) < 0.01, "...the line reaches 0 when both are used up: 58 at 20 a day")
    check(sp.future.allSatisfy { $0.value >= -1e-9 && $0.value <= 150 + 1e-9 }, "...never below 0 or above the ceiling")
    // the projection can't stall: a balance the draw empties inside the time's resolution (1e-6 left, a million a day) is 0 at
    // once, instead of leaving the clock where it is; the others go on to the end of the window
    let stallIn = [prof("a", "Tiny", account: work, plan: plan("Ultra", tier: ultra), status: status(100 - 1e-6, resets: H(100), read: read)),
                   prof("b", "Half", account: lab, plan: plan("Max", tier: max5), status: status(50, resets: H(120), read: read))]
    let stallLines = Capacity.lines(stallIn, now: now, calendar: utc)
    let stallPace = Capacity.Pace(perWeek: 7e6, byAccount: [key(work): 1e6], accounts: 1, of: 2, span: 4 * 86400)
    let stall = Capacity.timeline(stallLines, pace: stallPace, now: now, calendar: utc)
    check(stall.future.last?.at == stall.to && stall.future.count < 30 && stall.future.allSatisfy { $0.value.isFinite && $0.value >= 0 }
          && abs((stall.runsOutAt?.timeIntervalSince(now) ?? 1e9)) < 5 && stall.cover == .short(from: stall.runsOutAt ?? now),
          "a tiny balance and a high draw: the line runs out in seconds and goes on to the end of the window, with no stall")
    // fix 13: events at one time and of one kind with one label are ordered by the account's key, whatever order the profiles come in
    func tie(_ ps: [Capacity.ProfileInput]) -> [String] {
        Capacity.model(ps, now: now, calendar: utc).timeline.events.filter { $0.kind == .reset }.map(\.account)
    }
    let t1 = prof("a", "Same", account: work, plan: plan("Ultra", tier: ultra), status: status(50, resets: H(30), read: read))
    let t2 = prof("b", "Same", account: main, plan: plan("Ultra", tier: ultra), status: status(50, resets: H(30), read: read))
    check(tie([t1, t2]) == [key(work), key(main)] && tie([t2, t1]) == [key(work), key(main)], "events of the same time, kind and label: ordered by the account key")
    // several weekly resets in a long window, a full account's every one listed as 0
    let long = Capacity.model(soon + [prof("b", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(0, resets: H(20), read: read))], now: now, days: 21, calendar: utc)
    let wr = long.timeline.events.filter { $0.label == "Work" && $0.kind == .reset }, lr = long.timeline.events.filter { $0.label == "Lab" && $0.kind == .reset }
    check(wr.map(\.at) == [H(5), H(5 + 168), H(5 + 336)] && lr.map(\.at) == [H(20), H(20 + 168), H(20 + 336)], "21 days: three weekly resets of each account")
    check(lr[0].change == 0 && lr[0].isFull && near(wr[1].change, min(100, long.pace!.byAccount[key(work)]! * 7 * 1)),
          "...a full account's reset brings back 0 while nothing is used on it; a later reset of Work brings back a week of expected use, capped")
    check(near(lr[1].change, 50) && near(lr[2].change, 50), "...Lab's later resets bring back what the spill used (Work's out by then): its whole 50")
    // a cancelled account's end ahead of its reset: the reset isn't listed after it; an ended plan is out already
    var ended = sketchPrefs(); ended.update(key(work)) { $0.cancelled = true; $0.renewal = H(10) }
    let em = Capacity.model(sketch(), prefs: ended, now: now, calendar: utc)
    check(!em.timeline.events.contains { $0.label == "Work" && $0.kind == .reset } && em.timeline.events.contains { $0.label == "Work" && $0.kind == .end },
          "Work cancelled and ending before its reset: its end is listed, its reset is not")
    let workLeft = max(0, 8 - em.pace!.byAccount[key(work)]! * 10 / 24)
    check(near(em.timeline.events.first { $0.label == "Work" && $0.kind == .end }!.change, -workLeft), "...taking what it has left by then")
    var past = sketchPrefs(); past.update(key(work)) { $0.cancelled = true; $0.renewal = H(-5) }
    let pm = Capacity.model(sketch(), prefs: past, now: now, calendar: utc)
    check(pm.lines[0].excluded == Capacity.Exclusion.endPassed(H(-5)) && pm.lines[0].payment.kind == .ends && near(pm.totals.left, 180) && pm.totals.counted == 4
          && pm.totals.excluded.map(\.reason) == [.endPassed(H(-5))],
          "cancelled and its end has passed, whatever the record still shows: out of the totals at once (end passed), with its reason")
    check(!pm.timeline.events.contains { $0.label == "Work" }, "...and it has no events on the timeline, resets included")
    check(pm.lines[0].excluded?.words.hasPrefix("Ended ") == true && pm.lines[0].weekUsed == 92, "...the label says Ended <date>; its reading is kept")
    check(!pm.spend.paying.contains(key(work)) && pm.spend.paying.contains(key(main)), "...and it pays nothing this month (no phantom payment)")
    var gone = sketch(); gone[0].plan = nil
    let gm = Capacity.model(gone, prefs: past, now: now, calendar: utc)
    check(gm.lines[0].excluded == Capacity.Exclusion.endPassed(H(-5)) && gm.lines[0].payment.kind == .ended && near(gm.totals.left, 180) && gm.totals.counted == 4,
          "cancelled, its day passed and the record no longer shows the plan: ended (derived), out of the totals")
    check(!gm.spend.paying.contains(key(work)), "...and out of this month's spend")
    // fix 1: a cancelled account with no typed end ends on the first renewal day after it was cancelled, and stays there
    var cprefs = sketchPrefs(); cprefs.setCancelled(true, key: key(work), now: D(2026, 12, 1))
    cprefs.update(key(work)) { $0.renewal = nil }
    let c1 = Capacity.model(sketch(), prefs: cprefs, now: now, calendar: utc)
    check(cprefs.account(key(work)).cancelledAt == D(2026, 12, 1) && cprefs.account(key(work)).cancelled, "setCancelled(true) records when it was cancelled")
    check(c1.lines[0].payment.kind == .ends && c1.lines[0].payment.date == D(2026, 12, 22, 12) && c1.lines[0].payment.estimated && c1.lines[0].excluded == nil,
          "cancelled on 1 Dec with the plan renewing on the 22nd: it ends on 22 Dec 12:00, the next renewal after the cancellation (estimated)")
    for later in [D(2026, 12, 21), D(2026, 12, 22, 11)] {
        check(Capacity.model(sketch(), prefs: cprefs, now: later, calendar: utc).lines[0].payment.date == D(2026, 12, 22, 12), "its end doesn't move as time passes (\(later))")
    }
    let after = Capacity.model(sketch(), prefs: cprefs, now: D(2026, 12, 23), calendar: utc)
    check(after.lines[0].payment.date == D(2026, 12, 22, 12) && after.lines[0].payment.kind == .ends && after.lines[0].excluded == Capacity.Exclusion.endPassed(D(2026, 12, 22, 12)),
          "once now is past the estimated end it is out of the totals (end passed), not pushed to January")
    check(!after.spend.paying.contains(key(work)) && !after.timeline.events.contains { $0.label == "Work" },
          "...with no payment this month and no events (no phantom last payment)")
    // the past: from history, ends at now
    check(m.timeline.past.last == Capacity.Point(at: now, value: 188) && !m.timeline.pastComplete, "the past ends at now with what's left; it isn't complete while some accounts have no readings")
    check(m.timeline.past.first.map { $0.at >= H(-48) && $0.at < H(-47) } == true && m.timeline.past.count > 90, "the past is the last two days, every half hour")
    let lateOne = Capacity.model([prof("a", "A", account: work, plan: plan("Ultra", tier: ultra), status: status(10, resets: H(50), read: read),
                                        history: [snap(-0.5, 5, resets: H(50)), snap(0, 10, resets: H(50))])], now: now, calendar: utc).timeline
    check(lateOne.past.isEmpty, "readings under an hour long: no past")
    // fix 12: a profile added just now doesn't erase the past of the others; it is held at its first reading
    let late = Capacity.model(sketch(workSpan: 0.5), prefs: sketchPrefs(), now: now, calendar: utc).timeline
    check(late.past.count > 90 && near(late.past.first?.at.timeIntervalSince(H(-48)), 0) && !late.pastComplete && near(late.past.first?.value, 100 + 100 + 110),
          "a late starter (Work, readings from half an hour ago) is held at its first reading, the past stays, and it isn't complete")
    check(near(late.past.last?.value, 188), "...and the past still ends at what's left now")
    check(near(m.timeline.past.first?.value, 30 + 100 + 110), "two days ago: Work at its reading by then (70% used: 30 left), Main (0 used: 100), the three with no readings held at 110")
}

// MARK: 6. renewals

do {
    let none = CapacityPrefs.AccountPrefs()
    func pay(_ pl: Capacity.PlanFacts?, _ p: CapacityPrefs.AccountPrefs = none, at n: Date) -> Capacity.Payment { Capacity.payment(pl, prefs: p, now: n, calendar: utc) }
    let start31 = D(2026, 1, 31, 10, 30)
    let s31 = plan("Max", tier: max5, start: start31)
    check(pay(s31, at: D(2026, 2, 10)).date == D(2026, 2, 28, 10, 30) && pay(s31, at: D(2026, 2, 10)).estimated && pay(s31, at: D(2026, 2, 10)).kind == .renews,
          "started on the 31st: February renews on the 28th, at the start's time, estimated")
    check(pay(s31, at: D(2026, 3, 1)).date == D(2026, 3, 31, 10, 30), "...and March goes back to the 31st (each month from the start's day)")
    check(pay(plan("Max", tier: max5, start: D(2026, 10, 31, 8)), at: D(2026, 11, 5)).date == D(2026, 11, 30, 8), "the 31st into a 30-day month: the 30th")
    check(pay(plan("Max", tier: max5, start: D(2024, 1, 31, 8)), at: D(2028, 2, 10)).date == D(2028, 2, 29, 8), "...a leap February: the 29th")
    check(pay(s31, at: D(2026, 2, 28, 10, 30)).date == D(2026, 3, 31, 10, 30), "on the renewal's own moment, the next one is the month after")
    check(pay(plan("Max", tier: max5, start: D(2026, 12, 15, 9)), at: D(2026, 12, 20)).date == D(2027, 1, 15, 9), "past this month's day: next month's, over the year's end")
    check(pay(plan("Max", tier: max5, start: D(2026, 12, 5, 9)), at: D(2026, 12, 11)).date == D(2027, 1, 5, 9), "started this month: the first renewal is next month's")
    check(pay(plan("Max", tier: max5, start: D(2026, 12, 5, 9)), at: D(2026, 12, 11)).thisMonth == D(2026, 12, 5, 9), "...and the start itself is this month's payment")
    // a typed date wins
    let typed = CapacityPrefs.AccountPrefs(price: 200, cancelled: false, renewal: D(2026, 12, 22, 12))
    let ty = pay(s31, typed, at: now)
    check(ty.date == D(2026, 12, 22, 12) && !ty.estimated && ty.kind == .renews && ty.price == 200, "a typed renewal date wins over the estimate")
    check(pay(s31, CapacityPrefs.AccountPrefs(renewal: D(2026, 12, 3, 9)), at: now).date == D(2027, 1, 3, 9), "a typed date that has passed goes on from its day: the next month's")
    check(pay(nil, typed, at: now).date == D(2026, 12, 22, 12), "a typed date needs no start date")
    // no billing, a team seat, nothing to go by
    let nb = pay(plan("Max", tier: max5, billing: "none", start: start31), CapacityPrefs.AccountPrefs(price: 50), at: now)
    check(nb.kind == .notBilled && nb.date == nil && !nb.estimated && nb.pays && nb.price == 50 && !nb.priceIsDefault && nb.anchor == nil,
          "billing type none with a plan shown, a start date and a typed price: not billed, no renewal and no end estimated; the price puts it in spend")
    let nb0 = pay(plan("Max", tier: max5, billing: "none", start: start31), at: now)
    check(nb0.kind == .notBilled && nb0.date == nil && !nb0.pays && nb0.price == nil && !nb0.priceIsDefault && nb0.thisMonth == nil,
          "...with no typed price: no default price, nothing paid, no renewal")
    check(pay(plan("Max", tier: max5, billing: "none", start: start31), CapacityPrefs.AccountPrefs(renewal: D(2026, 12, 20)), at: now).date == D(2026, 12, 20)
          && pay(plan("Max", tier: max5, billing: "none", start: start31), CapacityPrefs.AccountPrefs(price: 50, renewal: D(2026, 12, 1)), at: now).pays == false,
          "...its end is the typed date only; once that has passed it pays nothing, whatever the price")
    check(pay(plan("Free", tier: nil, type: "free", billing: "none", start: start31), CapacityPrefs.AccountPrefs(price: 50), at: now).kind == .noBilling,
          "billing type none with no plan shown: no billing, nothing")
    check(pay(plan("Ent", tier: max5, type: "claude_enterprise", start: start31), typed, at: now).kind == .organisation
          && pay(plan("Team", tier: "default_raven", type: "claude_team", start: start31), typed, at: now).kind == .organisation,
          "any organisation type that isn't personal is paid by the organisation (enterprise, a team seat of unknown size)")
    let team = pay(plan("Team", tier: max5, type: "claude_team", start: start31), typed, at: now)
    check(team.kind == .organisation && team.date == nil && !team.pays, "a team seat: its organisation pays, no renewal of its own, even with a typed date")
    check(pay(plan("Max", tier: max5), at: now).kind == .unknown && pay(nil, at: now).kind == .unknown, "no start date and no typed one: unknown, no guess")
    // cancelled: the date is the end
    let canc = pay(plan("Max", tier: max5, start: D(2026, 7, 18, 9)), CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 12, 18)), at: now)
    check(canc.kind == .ends && canc.date == D(2026, 12, 18) && !canc.estimated && !canc.pays, "cancelled with a typed day: it ends that day, and the end day isn't a payment")
    let cest = pay(plan("Max", tier: max5, start: D(2026, 7, 3, 9)), CapacityPrefs.AccountPrefs(cancelled: true), at: now)
    check(cest.kind == .ends && cest.date == D(2027, 1, 3, 9) && cest.estimated && cest.thisMonth == D(2026, 12, 3, 9), "cancelled with none typed: ends at the next estimated renewal; this month's earlier payment was made")
    check(pay(plan("Max", tier: max5), CapacityPrefs.AccountPrefs(cancelled: true), at: now).kind == .unknown, "cancelled with no date to go by: unknown")
    // fix 10: with a typed end, this month's earlier payment (on the start's day) is still counted
    let ct = pay(plan("Max", tier: max5, start: D(2026, 7, 3, 9)), CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 12, 18)), at: now)
    check(ct.kind == .ends && ct.date == D(2026, 12, 18) && !ct.estimated && ct.thisMonth == D(2026, 12, 3, 9) && ct.pays,
          "cancelled, ending the 18th, started on the 3rd: the payment on 3 Dec was made, and counts")
    check(pay(nil, CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 12, 18)), at: now).thisMonth == nil, "...with no start known there is no payment to count")
    // the end day is no payment, whatever the hour: days are compared (a typed end is noon of the person's day, a payment is at the start's
    // time of day in UTC), in every time zone
    for (zone, name) in [("UTC", "UTC"), ("Pacific/Honolulu", "ten hours behind UTC"), ("Pacific/Kiritimati", "fourteen hours ahead of UTC"), ("America/Los_Angeles", "eight behind")] {
        var local = Calendar(identifier: .gregorian); local.timeZone = TimeZone(identifier: zone)!
        let noonOf: (Int) -> Date = { day in local.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))! }
        func paying(_ startDay: Int, hour: Int, endDay: Int) -> Capacity.Payment {
            Capacity.payment(plan("Max", tier: max5, start: D(2026, 7, startDay, hour)), prefs: CapacityPrefs.AccountPrefs(cancelled: true, renewal: noonOf(endDay)), now: now, calendar: local)
        }
        let onEnd = paying(18, hour: 8, endDay: 18)
        check(onEnd.kind == .ends && onEnd.thisMonth == nil && !onEnd.pays, "cancelled, started on the 18th at 08:00 UTC, typed end 18 Dec (\(name)): December's payment on the end day is none")
        let late = paying(18, hour: 23, endDay: 18)
        check(late.thisMonth == nil, "...the same at 23:00 UTC (\(name))")
        let early = paying(18, hour: 0, endDay: 18)
        check(early.thisMonth == nil, "...and at 00:00 UTC (\(name))")
        let next = paying(18, hour: 8, endDay: 19)
        check(next.thisMonth == D(2026, 12, 18, 8) && next.pays, "an end the day after the renewal day still counts that payment (\(name))")
        let before = paying(18, hour: 8, endDay: 17)
        check(before.thisMonth == nil, "an end the day before the renewal day: no payment (\(name))")
    }
    // fix 1: the end is where the cancellation puts it, and stays
    let cs = plan("Max", tier: max5, start: D(2026, 7, 3, 9))
    let ca = CapacityPrefs.AccountPrefs(cancelled: true, cancelledAt: D(2026, 9, 10))
    check(pay(cs, ca, at: now).date == D(2026, 10, 3, 9) && pay(cs, ca, at: now).kind == .ends && pay(cs, ca, at: now).estimated && !pay(cs, ca, at: now).pays,
          "cancelled on 10 Sep, renewing on the 3rd: it ends on 3 Oct, still, in December (the plan is still shown); no payment this month")
    check(pay(cs, ca, at: D(2026, 9, 20)).date == D(2026, 10, 3, 9) && pay(cs, ca, at: D(2026, 10, 3, 8)).date == D(2026, 10, 3, 9), "...and the same date on every run before it")
    check(pay(nil, CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 10, 1)), at: now).kind == .ended, "a typed end that passed, no plan shown any more: ended")
    // fix 2: a cancelled plan that ended into a free organisation is ended, though the record still has a name
    let freeNow = plan("Free", tier: "default_raven", type: "free", start: D(2026, 7, 3, 9))
    check(pay(freeNow, CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 10, 1)), at: now).kind == .ended
          && pay(plan("Max", tier: max5, start: D(2026, 7, 3, 9)), CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 10, 1)), at: now).kind == .ends,
          "cancelled, its day passed, the record now shows a free organisation: ended; one that still shows a Max: still ends")
    // an ended plan pays this month's earlier payment too (the same rule as ends): started on the 3rd, ended on the 8th of Dec
    let endedEarly = pay(freeNow, CapacityPrefs.AccountPrefs(price: 100, cancelled: true, renewal: D(2026, 12, 8)), at: now)
    check(endedEarly.kind == .ended && endedEarly.thisMonth == D(2026, 12, 3, 9) && endedEarly.pays && endedEarly.price == 100,
          "ended on the 8th, paid on the 3rd: that payment counts in this month's spend")
    check(pay(freeNow, CapacityPrefs.AccountPrefs(price: 100, cancelled: true, renewal: D(2026, 12, 2)), at: now).thisMonth == nil,
          "...and one that ended before its payment day pays nothing this month")
    // setCancelled: every editor sets cancelledAt the same way
    var sc = CapacityPrefs()
    sc.setCancelled(true, key: "a/", now: D(2026, 12, 1))
    check(sc.account("a/").cancelled && sc.account("a/").cancelledAt == D(2026, 12, 1) && sc.account("a/").state == .cancelled, "setCancelled(true) sets the state and when")
    sc.setCancelled(true, key: "a/", now: D(2026, 12, 9))
    check(sc.account("a/").cancelledAt == D(2026, 12, 1), "...switching it on again keeps the first moment")
    sc.update("a/") { $0.renewal = D(2026, 12, 20); $0.price = 50 }
    sc.setCancelled(false, key: "a/", now: D(2026, 12, 10))
    check(!sc.account("a/").cancelled && sc.account("a/").cancelledAt == nil && sc.account("a/").renewal == D(2026, 12, 20) && sc.account("a/").price == 50,
          "...switching it off clears the state and the moment; a typed renewal stays (it is the next renewal), and so does the price")
    sc.setCancelled(true, key: "a/", now: D(2026, 12, 12))
    check(sc.account("a/").cancelledAt == D(2026, 12, 12), "...and on again starts from the new moment")
    sc.setCancelled(false, key: "b/", now: now)
    check(sc.accounts["b/"] == nil, "switching off an account never touched leaves no entry")
    // the year's day list
    let ds = Capacity.occurrences(of: start31, in: D(2026, 2, 1)...D(2026, 6, 30, 23), calendar: utc, includeAnchor: false)
    check(ds == [D(2026, 2, 28, 10, 30), D(2026, 3, 31, 10, 30), D(2026, 4, 30, 10, 30), D(2026, 5, 31, 10, 30), D(2026, 6, 30, 10, 30)], "occurrences month by month, each from the 31st")
    // fix 9: the subscription's day and time are read in UTC, whatever the user's calendar; the date is an instant
    var tokyo = Calendar(identifier: .gregorian); tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    var ny = Calendar(identifier: .gregorian); ny.timeZone = TimeZone(identifier: "America/New_York")!
    let s30 = plan("Max", tier: max5, start: D(2026, 1, 30, 23, 30))
    check(Capacity.payment(s30, prefs: none, now: D(2026, 2, 10), calendar: tokyo).date == D(2026, 2, 28, 23, 30)
          && Capacity.payment(s30, prefs: none, now: D(2026, 2, 10), calendar: utc).date == D(2026, 2, 28, 23, 30),
          "started on the 30th at 23:30 UTC: February renews on the 28th at 23:30 UTC, in Tokyo's calendar too (not the 28th there, which is 27 Feb in UTC)")
    let dst = plan("Max", tier: max5, start: D(2026, 1, 15, 12))
    check(Capacity.payment(dst, prefs: none, now: D(2026, 3, 20), calendar: ny).date == D(2026, 4, 15, 12)
          && Capacity.payment(dst, prefs: none, now: D(2026, 2, 20), calendar: ny).date == D(2026, 3, 15, 12),
          "across New York's DST change the renewal stays at 12:00 UTC (it does not slide an hour)")
    check(Capacity.occurrences(of: dst.startedAt!, in: D(2026, 2, 1)...D(2026, 5, 1), calendar: Capacity.utc, includeAnchor: false)
          == [D(2026, 2, 15, 12), D(2026, 3, 15, 12), D(2026, 4, 15, 12)], "occurrences month by month over the DST change keep the hour in UTC")
    // the month it is paid in is the user's: a payment at 23:30 UTC on the 28th is in March for Tokyo (the 1st, 08:30 there)
    let late28 = plan("Max", tier: max5, start: D(2026, 1, 28, 23, 30))
    check(Capacity.payment(late28, prefs: none, now: D(2026, 2, 28, 10), calendar: tokyo).thisMonth == nil
          && Capacity.payment(late28, prefs: none, now: D(2026, 2, 28, 10), calendar: utc).thisMonth == D(2026, 2, 28, 23, 30),
          "this month's payment is the one inside the user's month: the 28 Feb 23:30 UTC payment is March for Tokyo, February for UTC")
}

// MARK: 7. this month's spend

do {
    let m = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    check(m.lines.map { $0.payment.kind } == [.renews, .renews, .renews, .ends, .renews], "Side ends; the others renew")
    check(m.lines.map { $0.payment.date } == [D(2026, 12, 22, 12), D(2027, 1, 3, 10), D(2026, 12, 21, 9), D(2026, 12, 18), D(2026, 12, 15, 8)], "renewal dates from each start: 22 Dec, 3 Jan, 21 Dec, the 18th, 15 Dec")
    check(near(m.spend.plans, 520) && near(m.spend.credits, 12) && near(m.spend.total, 532), "December: Work 200 + Main 200 (paid on the 3rd) + Lab 100 + Test 20, no payment for Side, + $12 credits")
    check(m.spend.paying == [key(work), key(main), key(lab), key(test)] && m.spend.unpriced.isEmpty && m.spend.month.start == D(2026, 12, 1), "who pays this month, in December")
    // a plan whose size isn't known has no list price: untold, it adds nothing and is named
    let sevenIns = sketch() + [prof("p-seven", "Seven", account: id(13), plan: plan("Max", tier: "default_claude_max_7x", start: D(2026, 11, 22, 12)), status: status(10, resets: H(40), read: read))]
    let nm = Capacity.model(sevenIns, prefs: sketchPrefs(), now: now, calendar: utc)
    check(near(nm.spend.plans, 520) && nm.spend.unpriced == [key(id(13))] && nm.lines[5].payment.price == nil && !nm.lines[5].payment.priceIsDefault,
          "a plan of a size nobody knows has no list price: untold, it adds nothing and is named")
    // the plan's list price until one is typed: Ultra 200, Max (5x) 100, Pro 20; a typed one wins
    var dp = sketchPrefs()
    for k in [key(lab), key(test)] { dp.update(k) { $0.price = nil } }
    let dm = Capacity.model(sketch(), prefs: dp, now: now, calendar: utc)
    check(dm.lines[2].payment.price == 100 && dm.lines[2].payment.priceIsDefault && dm.lines[4].payment.price == 20 && dm.lines[4].payment.priceIsDefault
          && dm.lines[0].payment.price == 200 && !dm.lines[0].payment.priceIsDefault && near(dm.spend.plans, 520) && dm.spend.unpriced.isEmpty,
          "Max 5x and Pro are priced from the plan (100, 20), flagged as the plan's own; a typed price is not")
    var allDefault = CapacityPrefs()
    allDefault.update(key(side)) { $0.cancelled = true; $0.renewal = sideEnd }
    let am = Capacity.model(sketch(), prefs: allDefault, now: now, calendar: utc)
    check(am.lines.map { $0.payment.price } == [200, 200, 100, 100, 20] && am.lines.allSatisfy { $0.payment.priceIsDefault }
          && near(am.spend.plans, 520) && am.spend.unpriced.isEmpty,
          "nothing typed: Ultra 200, Max 100, Pro 20, every price the list price, and December is $520 all the same")
    dp.update(key(lab)) { $0.price = 90 }
    check(Capacity.model(sketch(), prefs: dp, now: now, calendar: utc).lines[2].payment.price == 90, "a typed price overrides the plan's")
    // a typed $0 is a real price (a gift month, a free plan): it adds nothing, is not the list price, and is not "unpriced"
    var zero = sketchPrefs(); zero.update(key(work)) { $0.price = 0 }
    let zm = Capacity.model(sketch(), prefs: zero, now: now, calendar: utc)
    check(zm.lines[0].payment.price == 0 && !zm.lines[0].payment.priceIsDefault && near(zm.spend.plans, 320) && zm.spend.unpriced.isEmpty
          && !zero.account(key(work)).isEmpty, "a typed $0 overrides the list price: Work adds $0 (December $320), and it is not named as unpriced")
    check(Capacity.defaultPrice(plan("Team", tier: max5, type: "claude_team")) == nil && Capacity.defaultPrice(nil) == nil
          && Capacity.defaultPrice(plan("Max", tier: nil)) == nil
          && Capacity.payment(plan("Max", tier: max5, billing: "none"), prefs: .init(), now: now, calendar: utc).price == nil,
          "no default for a team seat, an unknown plan, or an account billed none")
    // the list price follows the plan, unchanged by the move from tier number to weekly multiple
    check(Capacity.defaultPrice(plan("Max", tier: max5)) == 100 && Capacity.defaultPrice(plan("Pro", tier: nil, type: "individual")) == 20
          && Capacity.defaultPrice(plan("Ultra", tier: ultra)) == 200 && Capacity.defaultPrice(plan("Max", tier: "default_claude_max_7x")) == nil
          && Capacity.listPrices == [10: 200, 5: 100, 1: 20],
          "list price per plan: Ultra 200, Max 100, Pro 20, an unknown _7x none; one table")
    let st = CapacityPrefs.AccountPrefs()
    check(st.state == .active, "billing state: Active by default")
    var stp = CapacityPrefs()
    stp.setCancelled(true, key: "a/", now: now)
    check(stp.account("a/").cancelled && stp.account("a/").state == .cancelled && !stp.account("a/").isEmpty, "...setCancelled(true) makes it Cancelled (state is read-only)")
    // team seat and no billing pay nothing; credits of a shared account count once
    let sharedCredits = [prof("p1", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(10, resets: H(30), read: read, credits: 12)),
                         prof("p2", "Work 2", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(10, resets: H(30), read: now.addingTimeInterval(-60), credits: 15)),
                         prof("p3", "Team", account: main, org: id(91), plan: plan("Team", tier: max5, type: "claude_team", start: D(2026, 5, 4)), status: status(10, resets: H(30), read: read)),
                         prof("p4", "Free", account: lab, plan: plan("Max", tier: max5, billing: "none", start: D(2026, 5, 4)), status: status(10, resets: H(30), read: read))]
    var sp = CapacityPrefs()
    for k in [key(work), key(main, id(91))] { sp.update(k) { $0.price = 100 } }
    let sm = Capacity.model(sharedCredits, prefs: sp, now: now, calendar: utc)
    check(near(sm.spend.plans, 100) && near(sm.spend.credits, 15) && sm.spend.paying == [key(work)], "a team seat and an account billed none (no price typed) add no plan; a shared account's credits (its newest reading's) count once")
    // a plan that isn't billed on the account (billing none, a plan shown): counts while shown, no spend, no renewal; its typed end
    // is an end event, and once that has passed it leaves the totals as "Ended <date>" (the record lags and still shows the plan)
    func gift(_ p: CapacityPrefs.AccountPrefs?) -> Capacity.Model {
        var gp = CapacityPrefs()
        if let p { gp.update(key(odd)) { $0 = p } }
        return Capacity.model([prof("g", "Gift", account: odd, plan: plan("Ultra", tier: ultra, billing: "none", start: D(2026, 11, 10)),
                                    status: status(30, resets: H(40), read: read))], prefs: gp, now: now, calendar: utc)
    }
    let g0 = gift(nil)
    check(g0.lines[0].payment.kind == .notBilled && g0.lines[0].excluded == nil && g0.totals.counted == 1 && near(g0.totals.left, 70)
          && g0.spend.paying.isEmpty && near(g0.spend.plans, 0) && g0.spend.unpriced.isEmpty && !g0.timeline.events.contains { $0.kind == .renewal || $0.kind == .end },
          "billing none with a start date and no typed end: counted, no spend, no renewal, no end event")
    let g1 = gift(.init(renewal: H(50)))
    check(g1.lines[0].excluded == nil && g1.lines[0].payment.date == H(50) && !g1.lines[0].payment.estimated
          && g1.timeline.events.contains { $0.kind == .end && $0.label == "Gift" && $0.at == H(50) && near($0.change, -100) },
          "a typed end in the future: counted, and an end event on the timeline")
    let g2 = gift(.init(price: 50, renewal: H(-5)))
    check(g2.lines[0].excluded == Capacity.Exclusion.endPassed(H(-5)) && g2.totals.counted == 0 && near(g2.totals.left, 0) && g2.spend.paying.isEmpty
          && g2.timeline.events.isEmpty && g2.lines[0].excluded?.words.hasPrefix("Ended ") == true,
          "a typed end that has passed: out of the totals as Ended <date>, though the record still shows the plan; no spend")
    let g3 = gift(.init(price: 50))
    check(g3.lines[0].excluded == nil && g3.spend.paying == [key(odd)] && near(g3.spend.plans, 50) && g3.lines[0].payment.date == nil
          && !g3.timeline.events.contains { $0.kind == .renewal },
          "a typed price: in this month's spend, still no renewal")
    // fix 8: credits count for this month only; a reading from an earlier month is unknown, not this month's, and an account
    // that is left out of the totals adds none
    let oldCredits = [prof("p1", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)),
                           status: status(10, resets: H(30), read: D(2026, 11, 28), credits: 40)),
                      prof("p2", "Main", account: main, plan: plan("Ultra", tier: ultra, start: D(2026, 6, 3, 10)),
                           status: status(10, resets: H(30), read: read, credits: 7)),
                      prof("p3", "Odd", account: odd, plan: plan("Ultra", tier: nil, start: D(2026, 5, 9)), status: status(10, resets: H(30), read: read, credits: 90))]
    let om = Capacity.model(oldCredits, now: now, calendar: utc)
    check(om.lines[0].creditsSpent == nil && om.lines[0].creditsUnknown && om.lines[1].creditsSpent == 7 && !om.lines[1].creditsUnknown
          && near(om.spend.credits, 7 + 90) && om.spend.creditsUnknown == [key(work)],
          "credits from last month are not this month's: the account is named as unknown for credits and adds nothing")
    check(om.lines[2].excluded == Capacity.Exclusion.unknownSize && near(om.spend.credits, 7 + 90),
          "an account left out of the totals (size not known) still counts its credits: they are money spent")
    let noAcct = Capacity.model(oldCredits + [prof("p4", "Nobody", account: nil, plan: plan("Ultra", tier: ultra), status: status(10, resets: H(30), read: read, credits: 33))],
                                now: now, calendar: utc)
    check(noAcct.lines[3].excluded == Capacity.Exclusion.noAccount && near(noAcct.spend.credits, 7 + 90), "...a profile with no account adds none")
    // an older reading doesn't hide the newer one of the account's other profile; the month's own reading wins
    let two2 = [prof("p1", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(10, resets: H(30), read: D(2026, 11, 28), credits: 40)),
                prof("p2", "Work 2", account: work, plan: plan("Ultra", tier: ultra), status: status(12, resets: H(30), read: now.addingTimeInterval(-60), credits: 15))]
    let tm = Capacity.model(two2, now: now, calendar: utc)
    check(tm.lines.count == 1 && tm.lines[0].creditsSpent == 15 && !tm.lines[0].creditsUnknown && near(tm.spend.credits, 15), "...the credits of this month's reading of the account are used")
    // a cancelled plan with an earlier payment this month: that payment counts
    var cp = CapacityPrefs(); cp.update(key(work)) { $0.price = 200; $0.cancelled = true }
    let cm = Capacity.model([prof("p1", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 7, 3, 9)), status: status(10, resets: H(30), read: read))], prefs: cp, now: now, calendar: utc)
    check(near(cm.spend.plans, 200) && cm.lines[0].payment.date == D(2027, 1, 3, 9), "cancelled and ending 3 Jan: December's payment on the 3rd was made, and counts")
    // left-out accounts still pay
    var wo = sketch()
    wo.append(prof("p-odd", "Odd", account: odd, plan: plan("Ultra", tier: nil, start: D(2026, 5, 9)), status: nil))
    var op = sketchPrefs(); op.update(key(odd)) { $0.price = 30 }
    check(near(Capacity.model(wo, prefs: op, now: now, calendar: utc).spend.plans, 550), "an account left out of the capacity totals still pays its plan")
}

// MARK: 8. the prefs

do {
    let d = CapacityPrefs()
    check(d.version == CapacityPrefs.currentVersion && d.compared == .ultra && d.placement == .top && d.launcherBlock && d.accounts.isEmpty,
          "defaults: Ultra, placement top, the launcher block on, nothing said about accounts")
    check(Capacity.Placement.allCases.map(\.rawValue) == ["top", "firstCard", "aboveHistory", "topStrip", "off"], "the five placements")
    var p = sketchPrefs()
    p.compared = .max; p.placement = .aboveHistory; p.launcherBlock = false
    p.update(key(side)) { $0.cancelledAt = D(2026, 12, 1) }
    let key0 = "capacityPrefs"
    // fix 7: the store reads and writes the process's own defaults. A suite lands in the real ~/Library/Preferences whatever the
    // home is, so the checks never touch the app's real domain (Installer.managerID): the rule is proved on a pure function, and
    // the store's domain is pointed at a suite of this run's own (Checks/run.sh's clean_prefs removes it once the pid is dead)
    guard Bundle.main.bundleIdentifier != CapacityPrefsStore.appID else { print("refusing: this run is the app itself"); exit(2) }
    check(CapacityPrefsStore.source(bundleID: "x.app", appID: "x.app", domain: "x.domain") == .standard
          && CapacityPrefsStore.source(bundleID: "x.agent", appID: "x.app", domain: "x.domain") == .suite("x.domain")
          && CapacityPrefsStore.source(bundleID: nil, appID: "x.app", domain: "x.domain") == .suite("x.domain")
          && CapacityPrefsStore.source(bundleID: CapacityPrefsStore.appID, appID: CapacityPrefsStore.appID, domain: CapacityPrefsStore.domain) == .standard
          && CapacityPrefsStore.source(bundleID: nil, appID: CapacityPrefsStore.appID, domain: CapacityPrefsStore.domain) == .suite(Installer.managerID),
          "the app reads its own defaults; any other process (the agent, a helper, a check) the app's domain")
    let suite = "cl-audit-capacity-test-\(getpid())"
    CapacityPrefsStore.domain = suite
    let ud = UserDefaults(suiteName: suite)!
    ud.removePersistentDomain(forName: suite)
    check(CapacityPrefsStore.load(ud) == CapacityPrefs() && CapacityPrefsStore.load() == CapacityPrefs(), "nothing kept: the defaults")
    CapacityPrefsStore.save(p, to: ud)
    check(CapacityPrefsStore.load(ud) == p && CapacityPrefsStore.load(ud).account(key(side)).renewal == sideEnd && CapacityPrefsStore.load(ud).account(key(side)).cancelled,
          "saved and read back whole: compared plan, placement, the launcher switch, each account's price, cancelled and date")
    check(UserDefaults.standard.data(forKey: key0) == nil, "...in the defaults it was given, nowhere else")
    ud.removeObject(forKey: key0)
    CapacityPrefsStore.save(p)
    check(ud.data(forKey: key0) != nil && CapacityPrefsStore.load() == p && CapacityPrefsStore.defaults.data(forKey: key0) != nil && UserDefaults.standard.data(forKey: key0) == nil,
          "a process that isn't the app reads and writes the store's domain (here the check's own suite), not its own")
    ud.removeObject(forKey: key0)
    // an entry that says nothing isn't kept
    var e = CapacityPrefs(); e.update("a/") { $0.price = 5 }; e.update("a/") { $0.price = nil }
    check(e.accounts.isEmpty, "an account with nothing said is dropped")
    // versions: an older value (fewer fields), a newer one (more), unknown names, junk
    let older = Data(#"{"version":1,"compared":"max"}"#.utf8)
    ud.set(older, forKey: key0)
    check(CapacityPrefsStore.load(ud).compared == .max && CapacityPrefsStore.load(ud).placement == .top && CapacityPrefsStore.load(ud).launcherBlock, "a value with fewer fields reads with the rest at their defaults")
    let newer = Data(#"{"version":9,"compared":"ultra","placement":"floating","somethingNew":{"a":1},"launcherBlock":false,"accounts":{"a/":{"price":40,"cancelled":true,"renewal":1800000000,"tier":"x"},"b/":{"price":-3,"renewal":"soon"}}}"#.utf8)
    ud.set(newer, forKey: key0)
    let n = CapacityPrefsStore.load(ud)
    check(n.placement == .top && !n.launcherBlock && n.account("a/").price == 40 && n.account("a/").cancelled && n.account("a/").renewal == Date(timeIntervalSince1970: 1_800_000_000),
          "a newer value keeps what this build knows; a placement it has no name for is the default")
    check(n.account("b/").price == nil && n.account("b/").renewal == nil, "a negative price and a date that isn't one are none")
    // a load never writes (the agent reads these too): a cancelled account with no cancelledAt stays as it is
    check(n.account("a/").cancelled && n.account("a/").cancelledAt == nil && ud.data(forKey: key0) == newer, "loading changes nothing in the store, a missing cancelledAt included")
    CapacityPrefsStore.save(n, to: ud)
    check(CapacityPrefsStore.load(ud).version == CapacityPrefs.currentVersion, "saved in this build's version")
    ud.set(Data("{not json".utf8), forKey: key0)
    check(CapacityPrefsStore.load(ud) == CapacityPrefs(), "junk is the defaults")
    // fix 6: one malformed account entry doesn't wipe the others
    ud.set(Data(#"{"version":1,"compared":"max","accounts":{"a/":{"price":40,"cancelled":true,"cancelledAt":1790000000},"b/":5,"c/":"x","d/":null,"e/":[1],"f/":{"price":"cheap","renewal":1800000000}}}"#.utf8), forKey: key0)
    let mal = CapacityPrefsStore.load(ud)
    check(mal.compared == .max && mal.account("a/").price == 40 && mal.account("a/").cancelledAt == Date(timeIntervalSince1970: 1_790_000_000)
          && mal.accounts.keys.contains("a/") && !mal.accounts.keys.contains("b/") && !mal.accounts.keys.contains("c/") && !mal.accounts.keys.contains("d/")
          && !mal.accounts.keys.contains("e/") && mal.account("f/").price == nil && mal.account("f/").renewal == Date(timeIntervalSince1970: 1_800_000_000),
          "an entry that isn't an object is dropped, the others stay (a bad field in an object is that field's default)")
    ud.set(Data(#"{"version":1,"compared":"pro","accounts":5}"#.utf8), forKey: key0)
    check(CapacityPrefsStore.load(ud).compared == .pro && CapacityPrefsStore.load(ud).accounts.isEmpty, "accounts that isn't an object: none, the rest kept")
    ud.removePersistentDomain(forName: suite)
    CapacityPrefsStore.domain = Installer.managerID
    check(Capacity.ComparedPlan.allCases.map(\.weeklyMultiple) == [10, 5, 1] && Capacity.ComparedPlan.ultra.title == "Ultra", "compared plans: Ultra 10, Max 5, Pro 1")

    // the display choices (Settings ▸ General ▸ Capacity): the menu bar item and its level, version 2
    check(CapacityPrefs.currentVersion == 2 && d.menuBar == .always && d.menuBarBelow == 30, "defaults: the menu bar item always, lit below 30%")
    check(Capacity.MenuBarItem.allCases.map(\.rawValue) == ["always", "whenLow", "off"], "three menu bar choices")
    check(Capacity.MenuBarItem.allCases.map(\.title) == ["Always", "Only when little is left", "Off"], "the menu bar choices in plain words")
    check(Capacity.Placement.allCases.map(\.title) == ["Top of the Dashboard", "First card", "Above usage history", "Top panel", "Off"], "the placements in plain words")
    var mb = CapacityPrefs(); mb.menuBar = .whenLow; mb.menuBarBelow = 45; mb.placement = .topStrip; mb.launcherBlock = false
    // (in the suite of this check alone, never the app's own domain)
    CapacityPrefsStore.save(mb, to: ud)
    check(CapacityPrefsStore.load(ud) == mb && CapacityPrefsStore.load(ud).menuBar == .whenLow && CapacityPrefsStore.load(ud).menuBarBelow == 45,
          "the menu bar choice and its level are saved and read back")
    ud.set(Data(#"{"version":1,"compared":"max","placement":"off"}"#.utf8), forKey: key0)
    let v1 = CapacityPrefsStore.load(ud)
    check(v1.compared == .max && v1.placement == .off && v1.menuBar == .always && v1.menuBarBelow == 30, "a version 1 value reads with the menu bar fields at their defaults")
    for bad in ["0", "-5", "1000", "\"30\"", "null", "2.5"] {
        ud.set(Data(#"{"version":2,"menuBar":"whenLow","menuBarBelow":\#(bad)}"#.utf8), forKey: key0)
        let b = CapacityPrefsStore.load(ud)
        check(b.menuBar == .whenLow && b.menuBarBelow == 30, "a menu bar level of \(bad) is the default, the rest is kept")
    }
    ud.set(Data(#"{"version":2,"menuBar":"sometimes","menuBarBelow":999}"#.utf8), forKey: key0)
    check(CapacityPrefsStore.load(ud).menuBar == .always && CapacityPrefsStore.load(ud).menuBarBelow == 999, "a menu bar choice this build has no name for is the default; 999 is a level")
    ud.removePersistentDomain(forName: suite)
    // the plan sizes line follows the compared plan
    check(Capacity.planSizesLine(compared: .ultra) == "Ultra = 100% · Max = 50% · Pro = 10%", "plan sizes against Ultra, as the sketch says them")
    check(Capacity.planSizesLine(compared: .max) == "Ultra = 200% · Max = 100% · Pro = 20%", "plan sizes against Max")
    check(Capacity.planSizesLine(compared: .pro) == "Ultra = 1000% · Max = 500% · Pro = 100%", "plan sizes against Pro")
}

// MARK: 9. from the Mac's own records, in the throwaway home

do {
    let rn = Date()
    let cfg = home + "/cfg-glue"
    try? fm.createDirectory(atPath: cfg, withIntermediateDirectories: true)
    let json = """
    {"oauthAccount":{"accountUuid":"\(work)","organizationUuid":"\(id(90))","emailAddress":"glue@example.com","organizationType":"claude_max",
    "planDisplayName":"Ultra","organizationRateLimitTier":"default_claude_max_20x","billingType":"stripe_subscription",
    "subscriptionCreatedAt":"2026-11-22T12:00:00Z","accessToken":"never-read"}}
    """
    try? json.write(toFile: cfg + "/.claude.json", atomically: true, encoding: .utf8)
    let e1 = AccountEntry(id: "zz-cap1", name: "Glue", label: "GL", configDir: cfg)
    let e2 = AccountEntry(id: "zz-cap2", name: "Glue two", label: "G2", configDir: home + "/cfg-glue-missing")
    var s1 = StatusRecord(state: "ok"); s1.weekly = 25; s1.weeklyResets = rn.addingTimeInterval(86400); s1.updatedAt = rn.addingTimeInterval(-30)
    _ = Store.writeStatus("zz-cap1", s1)
    let hist = (0..<4).map { LimitSnapshot(at: rn.addingTimeInterval(Double($0 - 4) * 86400 * 1.2), five: nil, fiveResets: nil, week: Double($0) * 8, weekResets: rn.addingTimeInterval(86400), who: "w") }
    LimitHistory.save(hist, for: "zz-cap1")
    LimitHistory.flush()
    var linked = e2; linked.seat = Seat(account: work, organization: id(90))
    let ins = Capacity.inputs([e1, linked])
    check(ins.count == 2 && ins[0].seat?.account == work && ins[0].plan?.weeklyMultiple == 10 && ins[0].plan?.startedAt == D(2026, 11, 22, 12), "the folder's record gives the account and plan")
    check(ins[0].status?.weekly == 25 && ins[0].history.count == 4, "the saved status record and the limit history are the profile's own")
    check(ins[1].seat?.account == work && ins[1].plan == nil && ins[1].status == nil, "a folder with no record: the linked account, no plan facts")
    let model = Capacity.model(ins, now: rn, calendar: utc)
    check(model.lines.count == 1 && model.lines[0].profiles == ["zz-cap1", "zz-cap2"] && near(model.totals.left, 75), "two profiles of one linked account: one line, from the one that was read")
    check(model.lines[0].plan?.weeklyMultiple == 10, "...and the plan of the one whose record has it")
    LimitHistory.forget("zz-cap1")
    try? fm.removeItem(at: Store.statusFolder.appendingPathComponent("zz-cap1.json"))
}

// MARK: 10. Billing and the Capacity card: the rows, and one store behind every place that edits it (Sources/CapacityBilling.swift)

MainActor.assumeIsolated {
    let key0 = "capacityPrefs"
    // what the app's own domain holds now (the operator's real prefs may be there): read, never written; compared at the end
    let realBefore = UserDefaults(suiteName: Installer.managerID)?.data(forKey: key0)
    // a suite of this check's own (per process): never the app's domain, never the check binary's standard one
    let bsuite = "cl-audit-capacity-test-\(getpid())"
    CapacityPrefsStore.domain = bsuite
    let bud = CapacityPrefsStore.defaults   // this process isn't the app: the domain just set
    bud.removePersistentDomain(forName: bsuite)
    var ins = sketch()
    let orgID = id(7), freeID = id(8), bareID = id(9)
    ins.append(prof("p-org", "Org", account: orgID, plan: plan("Team", tier: max5, type: "claude_team", start: D(2026, 5, 2, 9)), status: status(10, resets: H(40), read: read)))
    ins.append(prof("p-free", "Free", account: freeID, plan: plan("Pro", tier: "default_claude_ai", billing: "none", start: D(2026, 5, 2, 9)), status: status(10, resets: H(40), read: read)))
    ins.append(prof("p-bare", "Bare", account: bareID, plan: plan("Pro", tier: "default_claude_ai", start: nil), status: status(10, resets: H(40), read: read)))
    ins.append(prof("p-none", "None", account: nil, plan: nil, status: nil))
    ins.append(prof("p-odd", "Odd", account: id(11), plan: plan("Max", tier: nil, start: D(2026, 5, 9, 9)), status: status(10, resets: H(40), read: read)))
    ins.append(prof("p-plain", "Plain", account: id(12), plan: plan(nil, tier: nil, type: "individual", billing: "none"), status: status(10, resets: H(40), read: read)))
    let bill = CapacityBilling(defaults: bud, calendar: utc, clock: { now }, gather: { ins })
    check(bill.source.accounts.isEmpty && bill.source.total == nil, "before the first reading there are no rows")
    bill.refresh(force: true)
    let rows = bill.source.accounts
    check(rows.map(\.name) == ["Work", "Main", "Lab", "Side", "Test", "Org", "Free", "Bare", "Odd"],
          "one row per paid account in profile order, and a plan not billed with its plan shown; billing none with no plan shown and no plan at all aren't listed (\(rows.map(\.name)))")
    let freeRow = bill.source.account(key(freeID))
    check(freeRow?.kind == .notBilled && freeRow?.since == D(2026, 5, 2, 9) && freeRow?.date == nil && freeRow?.price == nil && freeRow?.estimated == false,
          "a plan not billed here: since its start, no end, no price")
    check(bill.source.account(key(id(11)))?.plan == "Max · size unknown" && bill.source.account(key(work))?.plan == "Ultra", "an unknown plan size is said, never guessed")
    // a plan whose tier is an unknown _7x (and no organisation type at all) is listed as "size unknown", not dropped
    let ins7 = [prof("p-seven", "Seven", account: id(13), plan: plan("Max", tier: "default_claude_max_7x", type: ""), status: status(10, resets: H(40), read: read))]
    let bill7 = CapacityBilling(defaults: bud, calendar: utc, clock: { now }, gather: { ins7 })
    bill7.refresh(force: true)
    check(bill7.source.account(key(id(13)))?.plan == "Max · size unknown", "an unknown _7x tier with an empty type is listed, as size unknown")
    let work1 = bill.source.account(key(work))
    check(work1?.kind == .renews && work1?.estimated == true && work1?.date == D(2026, 12, 22, 12) && work1?.price == 200 && work1?.priceIsDefault == true && work1?.plan == "Ultra" && work1?.cancelled == false,
          "Work: renews 22 Dec, estimated, Ultra's list price (200) until one is typed")
    check(bill.source.account(key(lab))?.price == 100 && bill.source.account(key(lab))?.priceIsDefault == true && bill.source.account(key(test))?.price == 20,
          "Max and Pro prices are the plan's list price too")
    check(bill.source.account(key(id(11)))?.price == nil && bill.source.account(key(id(11)))?.priceIsDefault == false, "a plan of an unknown size has no list price: its field stays empty")
    check(bill.source.account(key(orgID))?.kind == .organisation && bill.source.account(key(orgID))?.plan == "Team", "a team seat: paid by the organisation, no fields")
    check(bill.source.account(key(bareID))?.kind == .unknown && bill.source.account(key(bareID))?.date == nil, "a paid plan with no start date: a row whose date waits to be typed")
    check(bill.source.account(profile: "p-work")?.key == key(work), "a profile finds its account")
    check(bill.source.total.map { $0.credits == 12 && $0.unpriced == ["Odd"] && near($0.plans, 620) && $0.creditsUnknown.isEmpty && $0.noRenewalDay == ["Bare"] && utc.component(.month, from: $0.month) == 12 } == true,
          "the total: December's credits and every plan at its list price (Work 200, Main 200, Lab 100, Side 100, Test 20); only Odd, of a size nobody knows, has no price")

    // one store, three places: two views of the same source see the same edit at once
    var seenBySecond: [BillingAccount?] = []
    let second = bill.source.objectWillChange.sink { _ in seenBySecond.append(nil) }
    bill.source.edit(key(work), .price(200))
    check(CapacityPrefsStore.load(bud).account(key(work)).price == 200, "an edit is written to the prefs at once")
    check(bill.source.account(key(work))?.price == 200 && bill.source.account(key(work))?.priceIsDefault == false && !seenBySecond.isEmpty, "...and shows in every place at once")
    check(bill.source.total.map { $0.unpriced == ["Odd"] && near($0.plans, 620) } == true, "...and the total is the same: a typed price equal to the list price changes nothing (Odd has no price)")
    bill.source.edit(key(work), .price(250))
    check(bill.source.total.map { near($0.plans, 670) } == true && bill.source.account(key(work))?.priceIsDefault == false, "a typed price other than the list price moves the total")
    bill.source.edit(key(work), .price(200))
    bill.source.edit(key(work), .cancelled(true))
    check(bill.source.account(key(work))?.kind == .ends && bill.source.account(key(work))?.cancelled == true && bill.source.account(key(work))?.date == D(2026, 12, 22, 12),
          "Cancelled: the row reads Ends, on the estimated day")
    bill.source.edit(key(work), .date(D(2026, 12, 30, 12)))
    check(bill.source.account(key(work))?.date == D(2026, 12, 30, 12) && bill.source.account(key(work))?.estimated == false, "a typed date is the person's, no longer estimated")
    check(CapacityPrefsStore.load(bud).account(key(work)).cancelledAt == now, "Cancelled records when it was cancelled (setCancelled)")
    bill.source.edit(key(work), .cancelled(false))
    check(bill.source.account(key(work))?.kind == .renews && bill.source.account(key(work))?.date == D(2026, 12, 30, 12) && bill.source.account(key(work))?.estimated == false
          && bill.source.account(key(work))?.price == 200 && bill.source.account(key(work))?.cancelled == false
          && CapacityPrefsStore.load(bud).account(key(work)).cancelledAt == nil && CapacityPrefsStore.load(bud).account(key(work)).renewal == D(2026, 12, 30, 12),
          "Active again: the typed day stays (now the next renewal), the price stays, the moment of cancelling is gone")
    bill.source.edit(key(work), .date(nil)); bill.source.edit(key(work), .price(nil))
    check(bill.source.account(key(work))?.estimated == true && bill.source.account(key(work))?.price == 200 && bill.source.account(key(work))?.priceIsDefault == true
          && CapacityPrefsStore.load(bud).accounts[key(work)] == nil,
          "an emptied date and price take the estimate and the list price back, and nothing stays in the prefs (a default is stored as nothing)")
    // a plan not billed here: only its end can be typed; once it has passed the row reads Ended and the choice goes
    bill.source.edit(key(freeID), .date(D(2026, 12, 20, 12)))
    check(bill.source.account(key(freeID))?.kind == .notBilled && bill.source.account(key(freeID))?.date == D(2026, 12, 20, 12), "a typed end on a plan not billed")
    bill.source.edit(key(freeID), .date(D(2026, 12, 2, 12)))
    check(bill.source.account(key(freeID))?.kind == .ended && bill.source.account(key(freeID))?.date == D(2026, 12, 2, 12), "an end that has passed: Ended on that day")
    check(bill.source.account(key(freeID))?.typed == true && bill.source.account(key(freeID))?.hasFields == true && bill.source.account(key(freeID))?.showsChoice == false
          && bill.source.account(key(freeID))?.showsPrice == false, "...its typed end keeps the date field (so it can be cleared), with no choice and no price")
    bill.source.edit(key(freeID), .date(nil))
    check(bill.source.account(key(freeID))?.kind == .notBilled && CapacityPrefsStore.load(bud).accounts[key(freeID)] == nil, "the end emptied: the plan runs on, nothing kept")
    // a cancelled plan whose end has passed is Ended too (and leaves the totals)
    bill.source.edit(key(test), .cancelled(true)); bill.source.edit(key(test), .date(D(2026, 12, 5, 12)))
    check(bill.source.account(key(test))?.kind == .ended && bill.source.account(key(test))?.date == D(2026, 12, 5, 12) && bill.source.account(key(test))?.estimated == false, "Cancelled with an end in the past: Ended")
    let testEnded = bill.source.account(key(test))
    check(testEnded?.typed == true && testEnded?.hasFields == true && testEnded?.showsChoice == false && testEnded?.showsCapacity == false
          && testEnded?.showsSwitches == false && testEnded?.showsPrice == false && testEnded?.paysThisMonth == false,
          "an Ended row whose end was typed keeps its date field (to clear or change the end), and no switch: it says Ended; it pays nothing more this month, so no price field")
    bill.source.edit(key(test), .date(nil))
    check(bill.source.account(key(test))?.typed == false && bill.source.account(key(test))?.cancelled == true, "a typed past end can be cleared (the cancellation stays)")
    bill.source.edit(key(test), .date(D(2026, 12, 5, 12)))
    // an Ended row that still pays this month (its payment day came before its end) has a price field, and is in the total
    bill.source.edit(key(main), .date(D(2026, 12, 8, 12))); bill.source.edit(key(main), .cancelled(true))
    let mainEnded = bill.source.account(key(main))
    check(mainEnded?.kind == .ended && mainEnded?.paysThisMonth == true && mainEnded?.showsPrice == true && mainEnded?.price == 200 && mainEnded?.priceIsDefault == true
          && bill.source.total?.unpriced.contains("Main") == false,
          "an Ended plan that pays this month has a price field with its list price in it, and is in the total")
    bill.source.edit(key(main), .cancelled(false)); bill.source.edit(key(main), .date(nil))
    // …and one of an unknown size, which has no list price, is named in the total until a price is typed
    let oddKey = key(id(11))
    bill.source.edit(oddKey, .date(D(2026, 12, 10, 12))); bill.source.edit(oddKey, .cancelled(true))
    let oddEnded = bill.source.account(oddKey)
    check(oddEnded?.kind == .ended && oddEnded?.paysThisMonth == true && oddEnded?.showsPrice == true && oddEnded?.price == nil && bill.source.total?.unpriced.contains("Odd") == true,
          "an Ended plan that pays this month and has no list price has an empty price field, and the total names it: the rows and the total agree")
    bill.source.edit(oddKey, .price(50))
    check(bill.source.total.map { !$0.unpriced.contains("Odd") } == true && bill.source.account(oddKey)?.price == 50, "its price typed, it is no longer unpriced")
    bill.source.edit(oddKey, .cancelled(false)); bill.source.edit(oddKey, .date(nil)); bill.source.edit(oddKey, .price(nil))
    bill.source.edit(key(test), .cancelled(false))
    check(bill.source.account(key(test))?.cancelled == false && bill.source.account(key(test))?.kind != .ends && CapacityPrefsStore.load(bud).account(key(test)).renewal == D(2026, 12, 5, 12),
          "Active again: no longer cancelled, and the typed day stays")

    // the capacity switch (Billing's second switch): per account, written and read back, and an account switched off leaves every total
    let before = Capacity.model(ins, prefs: CapacityPrefs(), now: now, calendar: utc)
    check(bill.source.account(key(work))?.counted == true && bill.source.account(key(orgID))?.counted == true
          && bill.source.accounts.allSatisfy(\.counted) && before.lines.allSatisfy { $0.excluded != .byYou }, "every account counts in Capacity by default")
    bill.source.edit(key(work), .counted(false))
    check(CapacityPrefsStore.load(bud).account(key(work)).excluded && bill.source.account(key(work))?.counted == false,
          "the capacity switch off is written to the prefs at once, and the row reads it back")
    check(bill.source.account(key(work))?.cancelled == false && bill.source.account(key(work))?.kind == .renews && CapacityPrefsStore.load(bud).account(key(work)).cancelledAt == nil,
          "...and it is no cancellation: the billing switch is its own")
    var offPrefs = CapacityPrefs(); offPrefs.update(key(work)) { $0.excluded = true }
    let after = Capacity.model(ins, prefs: offPrefs, now: now, calendar: utc)
    let lineOff = after.lines.first { $0.key == key(work) }
    check(lineOff?.excluded == .byYou && lineOff?.counted == false && Capacity.Exclusion.byYou.words == "Not counted: capacity switched off in Billing",
          "an account switched off is left out, with its own reason in its own words")
    check(after.totals.counted == before.totals.counted - 1 && after.totals.accounts == before.totals.accounts
          && near(after.totals.ceiling, before.totals.ceiling - (before.lines.first { $0.key == key(work) }?.capacity ?? 0))
          && near(after.totals.left, before.totals.left - (before.lines.first { $0.key == key(work) }?.left ?? 0)),
          "...it leaves the total and the ceiling (\"when all are full\") by what its week held")
    check(after.totals.excluded.contains { $0.key == key(work) && $0.reason == .byYou }, "...and is named among the accounts not counted")
    check(!after.counted.contains { $0.key == key(work) } && before.counted.contains { $0.key == key(work) }, "...it is not among the counted accounts")
    check(after.spend.plans == before.spend.plans && after.spend.credits == before.spend.credits && after.spend.paying == before.spend.paying,
          "money is money: the month's spend does not change with the capacity switch")
    check(CapacityBilling.total(after, rows: CapacityBilling.rows(after, prefs: offPrefs))?.plans == CapacityBilling.total(before, rows: CapacityBilling.rows(before, prefs: CapacityPrefs()))?.plans,
          "...and Billing's month total is the same with it off")
    func saidRuns(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    let cardOff = CapacityCardBuilder.value(after, prefs: offPrefs, calendar: utc)
    let rowOff = cardOff.rows.first { $0.key == key(work) }
    check(rowOff.map { saidRuns($0.line) == "Not counted: capacity switched off in Billing" && $0.line.allSatisfy { $0.kind == .muted } && $0.dim && $0.adds == "–" } == true,
          "the Capacity card's row says it, muted, and adds nothing (\(rowOff.map { saidRuns($0.line) } ?? "-"))")
    // (first: before the switch the account had a part in both, or the next check would pass on nothing)
    check(before.pace?.byAccount[key(work)] != nil && before.timeline.events.contains { $0.account == key(work) && $0.kind != .renewal },
          "before it was switched off, Work had a part in the pace and events of its own on the timeline")
    check(after.pace != nil && after.pace?.byAccount[key(work)] == nil && !after.timeline.events.contains { $0.account == key(work) && $0.kind != .renewal },
          "...and with it off the pace and the timeline's resets and ends take no part of it")
    // it wins over the reasons that might pass (no reading, size not known), not over a plan that has ended or no account at all
    var offAll = CapacityPrefs()
    for l in before.lines { offAll.update(l.key) { $0.excluded = true } }
    let mAll = Capacity.model(ins, prefs: offAll, now: now, calendar: utc)
    check(mAll.lines.first { $0.key == key(id(11)) }?.excluded == .byYou && mAll.lines.first { $0.key == key(bareID) }?.excluded == .byYou
          && mAll.lines.first { $0.profiles == ["p-none"] }?.excluded == .noAccount, "switched off beats size not known; a profile with no account is still no account")
    var offEnded = CapacityPrefs(); offEnded.update(key(test)) { $0.excluded = true; $0.cancelled = true; $0.renewal = D(2026, 12, 5, 12) }
    check(Capacity.model(ins, prefs: offEnded, now: now, calendar: utc).lines.first { $0.key == key(test) }?.excluded == .endPassed(D(2026, 12, 5, 12))
          && CapacityBilling.rows(Capacity.model(ins, prefs: offEnded, now: now, calendar: utc), prefs: offEnded).first { $0.key == key(test) }?.kind == .ended,
          "a plan that has ended stays Ended, switched off or not (Billing shows no capacity switch for it)")
    let allOff = mAll.lines.filter { $0.excluded == .byYou }
    check(!allOff.isEmpty && CapacityCardBuilder.empty(allOff).message.title == "Every account is switched off" && CapacityCardBuilder.empty(allOff).short == "All switched off",
          "every account switched off: the card says so, in the panel's short words too")
    // back on: nothing stays in the prefs
    bill.source.edit(key(work), .counted(true))
    check(!CapacityPrefsStore.load(bud).account(key(work)).excluded && CapacityPrefsStore.load(bud).accounts[key(work)] == nil && bill.source.account(key(work))?.counted == true,
          "the capacity switch back on: the account counts again and nothing is kept for it")
    // the prefs: tolerant reading, and part of "says nothing"
    check(!CapacityPrefs.AccountPrefs().excluded && CapacityPrefs.AccountPrefs().isEmpty && !CapacityPrefs.AccountPrefs(excluded: true).isEmpty,
          "excluded is off by default, and an entry holding only it is kept")
    let oldBytes = Data(#"{"version":2,"accounts":{"a/":{"price":50,"cancelled":false}}}"#.utf8)
    let oldPrefs = try? JSONDecoder().decode(CapacityPrefs.self, from: oldBytes)
    check(oldPrefs?.account("a/").price == 50 && oldPrefs?.account("a/").excluded == false, "prefs from before the switch decode with it off")
    let oddBytes = Data(#"{"version":2,"accounts":{"a/":{"excluded":"yes","price":5},"b/":{"excluded":true}}}"#.utf8)
    let oddPrefs = try? JSONDecoder().decode(CapacityPrefs.self, from: oddBytes)
    check(oddPrefs?.account("a/").excluded == false && oddPrefs?.account("a/").price == 5 && oddPrefs?.account("b/").excluded == true,
          "a garbled value reads as off; the others stay")
    // billing on/off still maps to cancelled (inverted by the view, not here): the edit is the same
    bill.source.edit(key(main), .cancelled(true))
    check(bill.source.account(key(main))?.cancelled == true && bill.source.account(key(main))?.counted == true, "Cancelled alone leaves the capacity switch lit")
    bill.source.edit(key(main), .cancelled(false))
    // credits that aren't known this month are said, never $0
    var cm = Capacity.model(ins, prefs: CapacityPrefs(), now: now, calendar: utc)
    cm.spend.creditsUnknown = [key(main)]
    check(CapacityBilling.total(cm, rows: bill.source.accounts)?.creditsUnknown == ["Main"], "the accounts whose credits are unknown are named by their profile's name")
    // a change made elsewhere (the prefs written by another place) is taken in
    var other = CapacityPrefsStore.load(bud)
    other.update(key(main)) { $0.price = 150 }
    CapacityPrefsStore.save(other, to: bud)
    bill.reloadPrefs()
    check(bill.source.account(key(main))?.price == 150, "a change in the stored prefs shows in the rows")
    var pubs = 0
    let third = bill.source.objectWillChange.sink { _ in pubs += 1 }
    bill.reloadPrefs()
    check(pubs == 0, "reading the same prefs again publishes nothing")
    third.cancel(); second.cancel()
    // another process wrote the prefs since this one read them: an edit changes what is stored, never an older copy
    var elsewhere = CapacityPrefsStore.load(bud)
    elsewhere.update(key(main)) { $0.price = 175 }
    CapacityPrefsStore.save(elsewhere, to: bud)
    bill.source.edit(key(lab), .price(110))
    check(CapacityPrefsStore.load(bud).account(key(main)).price == 175 && CapacityPrefsStore.load(bud).account(key(lab)).price == 110 && bill.source.account(key(main))?.price == 175,
          "an edit made on an older copy keeps what another process stored meanwhile")
    elsewhere.update(key(main)) { $0.price = 180 }
    CapacityPrefsStore.save(elsewhere, to: bud)
    var choose = bill.choices.value; choose.launcher = !choose.launcher
    bill.setChoices(choose)
    check(CapacityPrefsStore.load(bud).account(key(main)).price == 180, "...and so does a change in the Capacity card")
    elsewhere.update(key(main)) { $0.price = 190 }
    CapacityPrefsStore.save(elsewhere, to: bud)
    bill.refresh(force: true)
    check(bill.source.account(key(main))?.price == 190, "a refresh reads the prefs again too (the change notice reaches only this process's own changes)")
    choose.launcher = true
    bill.setChoices(choose)
    bill.source.edit(key(lab), .price(nil)); bill.source.edit(key(main), .price(nil))

    // the files are read only while a place showing billing is on screen
    var reads = 0
    let lazy = CapacityBilling(defaults: bud, calendar: utc, clock: { now }, gather: { reads += 1; return ins })
    lazy.profilesChanged(force: true); lazy.profilesChanged(force: false)
    check(reads == 0 && lazy.source.accounts.isEmpty, "a notice while no place shows billing reads nothing")
    lazy.shown()
    check(reads == 1 && !lazy.source.accounts.isEmpty, "the next place to show it reads, once (the readings were marked stale)")
    lazy.profilesChanged(force: true)
    check(reads == 2, "a notice while one is shown reads again")
    lazy.shown(); lazy.hidden()
    check(reads == 2, "a second place showing it, and one going, read nothing while the reading is fresh")
    lazy.hidden()
    lazy.profilesChanged(force: true)
    check(reads == 2, "with every place gone, a notice reads nothing")
    lazy.shown()
    check(reads == 3, "...the next one shown takes the stale reading")
    lazy.hidden()

    // the Capacity card's choices
    check(bill.choices.value == CapacityChoices(compared: "ultra", placement: "top", menuBar: "always", menuBarBelow: 30, launcher: true,
                                                planSizes: "Ultra = 100% · Max = 50% · Pro = 10%"), "the card starts on the defaults")
    var c = bill.choices.value
    c.compared = "max"; c.placement = "topStrip"; c.menuBar = "whenLow"; c.menuBarBelow = 45; c.launcher = false
    bill.setChoices(c)
    let stored = CapacityPrefsStore.load(bud)
    check(stored.compared == .max && stored.placement == .topStrip && stored.menuBar == .whenLow && stored.menuBarBelow == 45 && !stored.launcherBlock,
          "each choice is stored")
    check(bill.choices.value.planSizes == "Ultra = 200% · Max = 100% · Pro = 20%" && bill.choices.value.compared == "max", "the card follows: the plan sizes line too")
    check(bill.source.account(key(lab))?.price == 100, "Comparing with another plan changes no price")
    c.compared = "huge"; c.placement = "nowhere"; c.menuBar = "sometimes"; c.menuBarBelow = 0
    bill.setChoices(c)
    let kept = CapacityPrefsStore.load(bud)
    check(kept.compared == .max && kept.placement == .topStrip && kept.menuBar == .whenLow && kept.menuBarBelow == 45, "a choice the app has no name for, or a level out of range, changes nothing")
    let opts = CapacityBilling.options
    check(opts.compare.map(\.title) == ["Ultra", "Max", "Pro"] && opts.placement.map(\.title) == ["Top of the Dashboard", "First card", "Above usage history", "Top panel", "Off"]
          && opts.menuBar.map(\.title) == ["Always", "Only when little is left", "Off"] && opts.menuBarOff == "off", "the card's pop-ups list the words of the sketch")
    bud.removePersistentDomain(forName: bsuite)
    CapacityPrefsStore.domain = Installer.managerID
    check(UserDefaults(suiteName: Installer.managerID)?.data(forKey: key0) == realBefore, "nothing of these checks reached the app's own domain (its value is as it was before)")
}

// MARK: 11. the Dashboard's capacity card: the model's numbers as the module's values (Sources/CapacityCard.swift)

do {
    let gb = Locale(identifier: "en_GB")
    let ann = "ann@example.com"
    func card(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = sketchPrefs(), hides: @escaping (String) -> Bool = { _ in false },
              compared: Capacity.ComparedPlan = .ultra) -> CapacityCardValue {
        var p = p; p.compared = compared
        return CapacityCardBuilder.value(Capacity.model(ins, prefs: p, now: now, calendar: utc), calendar: utc, locale: gb, hides: hides)
    }
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    func row(_ v: CapacityCardValue, _ name: String) -> CapacityRow? { v.rows.first { $0.name == name } }
    /// Every string the value holds that a screen reader or a label may say: none may hold a hidden address.
    func spokenParts(_ v: CapacityCardValue) -> [String] {
        [v.spoken, v.note, v.caption, v.rowsHint, v.panel.spoken, v.panel.message, v.panel.next ?? "", v.panel.second ?? "", v.chart?.summary ?? "",
         v.message?.title ?? "", v.message?.detail ?? ""] + v.totalWords
    }

    // the sketch's five accounts: the number, the words, the rows, the timeline, what you use, the panel
    let m = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    let v = card(sketch())
    check(v.phase == .ready && v.total == "188%" && v.totalWords == ["of an Ultra week left · 3 of 5 full", "of 310% when all are full"],
          "the sketch's number and its words: 188% of an Ultra week left, 3 of 5 full, of 310% when all are full (\(v.total ?? "-"), \(v.totalWords))")
    check(v.note == "5 accounts · read 2 min ago" && v.rowsHint == "what each adds, against Ultra", "the card's note and the list's hint (\(v.note))")
    check(v.rows.map(\.name) == ["Work", "Main", "Lab", "Side", "Test"] && v.rows.map(\.adds) == ["8%", "70%", "50%", "50%", "10%"]
          && v.rows.map(\.plan) == ["Ultra", "Ultra", "Max", "Max", "Pro"], "one row per account, in profile order, with the plan and what it adds against Ultra")
    check(near(row(v, "Work")?.level, 0.08) && near(row(v, "Main")?.level, 0.7) && near(row(v, "Lab")?.level, 1) && near(row(v, "Test")?.level, 1),
          "a bar is the account's own week left (Lab full is a whole bar, though it adds 50%)")
    check(said(row(v, "Work")!.line) == "Resets Sat 09:00" && said(row(v, "Lab")!.line) == "Full · resets Fri 18:00" && said(row(v, "Side")!.line) == "Full"
          && said(row(v, "Test")!.line) == "Full · resets Sun 11:00", "each row says its reset, a full account says Full first, one with no reset time just Full (\(row(v, "Lab")!.line.map(\.text)))")
    check(said(row(v, "Work")!.money) == "Renews 22 Dec est. · $200" && said(row(v, "Test")!.money) == "Renews 15 Dec est. · $20"
          && row(v, "Side")!.tag == "cancelled" && said(row(v, "Side")!.money) == "ends 18 Dec" && row(v, "Work")!.tag == nil,
          "the payment: an estimated renewal says est., a cancelled plan is tagged and says when it ends (\(row(v, "Work")!.money.map(\.text)))")
    check(v.rows.allSatisfy { !$0.dim && $0.id == m.lines[v.rows.firstIndex(of: $0)!].key }, "every row is its account's key and none is dimmed")
    guard let ch = v.chart else { fatalError("the timeline") }
    // (the sketch has readings for Work and Main only: the three others would be held at their value now, so no solid line is drawn, 10c)
    check(!m.timeline.pastComplete && ch.past.isEmpty && ch.now == now && ch.to == m.timeline.to && ch.from == now && ch.future.count == m.timeline.future.count
          && ch.unitLabel == "100% · 1 Ultra" && ch.ceilingLabel == "310% all full", "the timeline: the model's points, no past that isn't whole, 100% · 1 Ultra, 310% all full")
    check(ch.ticks.filter { $0.kind == .back }.map(\.name).sorted() == ["Main", "Work"] && ch.ticks.filter { $0.kind == .full }.map(\.name).sorted() == ["Lab", "Test"]
          && ch.ticks.filter { $0.kind == .end }.map(\.name) == ["Side"] && ch.ticks.first { $0.kind == .end }!.amount.hasPrefix("ends −")
          && ch.ticks.filter { $0.kind == .back }.allSatisfy { $0.amount.hasPrefix("+") } && ch.ticks.filter { $0.kind == .full }.allSatisfy { $0.amount == "full" },
          "the resets: Work and Main bring capacity back, Lab and Test are full (nothing comes back), Side's end takes its half with it (\(ch.ticks.map { $0.name + " " + $0.amount }))")
    check(ch.renewals.map(\.name).contains("Test") && ch.renewals.first { $0.name == "Test" }?.text == "$20" && !ch.days.isEmpty && ch.days.allSatisfy { $0.at > ch.from && $0.at < ch.to },
          "the payments and the days' starts are on the axis")
    check(ch.renewals.first { $0.name == "Test" }?.amount == 20 && ch.nextPay == nil && ch.hasPayRow,
          "a payment inside the window carries its amount (to be added with the day's others), and there is no pointer then")
    // no payment inside the window: the next one beyond it is the row's pointer (Work, Dec 22; Main's Jan 3 is later and not said)
    // (nothing typed: Work's $200 in the pointer is its list price)
    let far = card(Array(sketch().prefix(2)), CapacityPrefs())
    check(far.chart?.renewals.isEmpty == true && far.chart?.nextPay?.day == "22 Dec" && far.chart?.nextPay?.at == D(2026, 12, 22, 12)
          && far.chart?.nextPay?.payments.map(\.name) == ["Work"] && far.chart?.nextPay?.payments.first?.amount == 200 && far.chart?.hasPayRow == true,
          "no payment inside the 7 days: the chart points to the next one only (\(far.chart?.nextPay.map { $0.day + " " + $0.payments.compactMap(\.name).joined(separator: ",") } ?? "-"))")
    // two accounts renewing the same day: one pointer, both payments
    let both = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(50, resets: H(30), read: read)),
                     prof("p-b", "Main", account: main, plan: plan("Ultra", tier: ultra, start: D(2026, 10, 22, 12)), status: status(50, resets: H(30), read: read))])
    check(both.chart?.nextPay?.payments.map(\.name) == ["Work", "Main"] && both.chart?.nextPay?.payments.compactMap(\.amount) == [200, 200],
          "two accounts renewing on the same day are one pointer with both payments")
    // an address as a payment's name keeps its word that it is one, also in the pointer
    let farAddr = card([prof("p-a", ann, account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(50, resets: H(30), read: read))],
                       hides: { $0.contains("@") })
    check(farAddr.chart?.nextPay?.payments.first?.nameHides == true, "the pointer's name holds the app's word that it is an address")
    // an account whose plan is cancelled is not a renewal to point at
    var cancelledFar = CapacityPrefs(); cancelledFar.update(key(work)) { $0.cancelled = true; $0.renewal = D(2026, 12, 22, 12) }
    check(card(Array(sketch().prefix(1)), cancelledFar).chart?.nextPay == nil, "a cancelled plan is not pointed at as a renewal")
    // Work cancelled (ends the 22nd), Main renewing on 3 Jan, Lab renewing on 21 Dec with its Capacity switch off, a team seat whose day would be the
    // 19th: the pointer names Lab (paid all the same), never the cancelled Work nor the seat its organisation pays
    var billed = CapacityPrefs()
    billed.update(key(work)) { $0.cancelled = true; $0.renewal = D(2026, 12, 22, 12) }
    billed.update(key(lab)) { $0.excluded = true }
    let seatID = id(14)
    let pointed = card([sketch()[0], sketch()[1], sketch()[2],
                        prof("p-seat", "Team", account: seatID, org: id(91), plan: plan("Team", tier: max5, type: "claude_team", start: D(2026, 11, 19, 12)), status: status(10, resets: H(30), read: read))], billed)
    check(pointed.chart?.renewals.isEmpty == true && pointed.chart?.nextPay?.payments.map(\.name) == ["Lab"] && pointed.chart?.nextPay?.day == "21 Dec"
          && pointed.chart?.nextPay?.payments.contains { $0.name == "Team" || $0.name == "Work" } == false,
          "the pointer names the next billed account: Lab (switched off in Capacity, still paid), not the cancelled Work, not a team seat (\(pointed.chart?.nextPay?.payments.compactMap(\.name) ?? []))")
    check(said(v.needs).hasPrefix("You use ") && said(v.needs).contains(" a week") && said(v.needs).contains("December")
          && said(v.needs).contains(CapacityWords.money(m.spend.plans) + " plans") && said(v.needs).contains(CapacityWords.money(m.spend.credits) + " credits")
          && (m.timeline.cover != .covered || said(v.needs).contains("covered to every reset")), "what you use, whether it covers it, and the month (\(said(v.needs)))")
    check(v.notes.isEmpty, "nothing is old, left out or unpriced: no notes (\(v.notes.map(said)))")
    check(v.panel.total == "188%" && v.panel.second == "3 of 5 full" && v.panel.next?.hasSuffix(" Sat 09:00") == true && v.panel.next?.hasPrefix("+") == true && !v.panel.caution,
          "the top panel: the total, the next reset that brings capacity back, how many are full (\(v.panel.next ?? "-"))")
    check(v.panel.spoken.hasPrefix("Capacity: 188% of an Ultra week left, 3 of 5 full. Next to bring capacity back: +"), "the panel's spoken line (\(v.panel.spoken))")
    check(v.spoken.hasPrefix("188% of an Ultra week left, ") && v.spoken.components(separatedBy: "week left").count == 2 && !v.spoken.contains(" · "),
          "the card's spoken line says the total once and 'of an Ultra week left' once (\(v.spoken))")
    // the unit follows the compared plan
    let vMax = card(sketch(), compared: .max)
    check(vMax.total == "376%" && vMax.totalWords[0].hasPrefix("of a Max week left") && vMax.chart?.unitLabel == "100% · 1 Max" && vMax.rowsHint == "what each adds, against Max"
          && vMax.caption.contains("Ultra = 200% · Max = 100% · Pro = 20%"), "compared with Max: 376% of a Max week, the unit and the list's words follow (\(vMax.total ?? "-"))")
    // the words
    check(CapacityWords.percent(0) == "0%" && CapacityWords.percent(0.3) == "<1%" && CapacityWords.percent(0.5) == "1%" && CapacityWords.percent(187.6) == "188%"
          && CapacityWords.change(95.4) == "+95%" && CapacityWords.change(-50) == "−50%" && CapacityWords.change(0) == "±0%" && CapacityWords.change(0.2) == "+<1%"
          && CapacityWords.percent(.nan) == "–" && CapacityWords.week(of: "Ultra") == "an Ultra week" && CapacityWords.week(of: "Max") == "a Max week",
          "percent never says 0% for what is there, a change has its sign, an Ultra week is an Ultra week")
    check(CapacityWords.ago(now.addingTimeInterval(-30), now: now) == "just now" && CapacityWords.ago(now.addingTimeInterval(-120), now: now) == "2 min ago"
          && CapacityWords.ago(now.addingTimeInterval(-3 * 3600), now: now) == "3 h ago" && CapacityWords.ago(now.addingTimeInterval(-3 * 86400), now: now) == "3 days ago"
          && CapacityWords.ago(now.addingTimeInterval(500), now: now) == "just now", "how long ago, never in the future")

    // edge: no profiles at all, nothing is drawn
    check(card([]).phase == .nothing && !card([]).isShown, "no profiles: nothing to show")
    // edge: no account with a plan
    // (after the review: a profile with a live reading but no plan facts is not "no plan": its size isn't known, 5c below. Here nothing
    // at all says there is a plan: no facts, no reading.)
    let noPlans = card([prof("p-a", "Work", account: work, plan: nil, status: nil),
                        prof("p-b", "Main", account: nil, plan: nil, status: nil)])
    check(noPlans.phase == .ready && noPlans.total == nil && noPlans.chart == nil && noPlans.message?.title == "No account with a plan" && noPlans.panel.total == nil
          && noPlans.panel.message == "No account with a plan" && noPlans.rows.count == 2 && noPlans.rows.allSatisfy { $0.dim && $0.adds == "–" && $0.level == nil }
          && said(noPlans.rows[0].line) == "No plan seen on this account yet" && said(noPlans.rows[1].line) == "No account known for this profile",
          "no account with a plan: said in words, no number, no timeline; the profiles are listed, dimmed, each saying why (no plan seen; no account)")
    // edge: one account only
    let one = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(60, resets: H(30), read: read))])
    check(one.total == "40%" && one.totalWords == ["of an Ultra week left · 1 account", "of 100% when it is full"] && one.panel.second == nil && one.rows.count == 1 && one.chart != nil,
          "one account only: its own number, '1 account', no 'x of y full' (\(one.totalWords))")
    // edge: all full
    let allFull = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(0, resets: H(30), read: read)),
                        prof("p-b", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(0, resets: H(40), read: read)),
                        prof("p-c", "Test", account: test, plan: plan("Pro", tier: "default_claude_ai", type: "individual"), status: status(0, resets: H(50), read: read))])
    check(allFull.total == "160%" && allFull.totalWords == ["of an Ultra week left · all 3 full", "nothing used yet this week"] && allFull.panel.second == "3 of 3 full",
          "all full: the total is what there is, 'all 3 full', nothing used yet (\(allFull.totalWords))")
    // edge: no reading yet; then every account signed out
    let noRead = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: nil), prof("p-b", "Lab", account: lab, plan: plan("Max", tier: max5), status: nil)])
    check(noRead.total == nil && noRead.message?.title == "No weekly reading yet" && noRead.panel.message == "No reading yet" && noRead.chart == nil
          && said(noRead.rows[0].line) == "No weekly reading yet" && noRead.rows.allSatisfy(\.dim), "no reading yet: said, never a number")
    let outAll = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(10, resets: H(30), read: read, state: "noLogin")),
                       prof("p-b", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(10, resets: H(30), read: read, state: "expired"))])
    check(outAll.message?.title == "Every account is signed out" && outAll.panel.message == "Signed out" && said(outAll.rows[1].line) == "Signed out",
          "every account signed out is said so")
    // edge: stale readings count and are marked
    let old = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(40, resets: H(30), read: now.addingTimeInterval(-3 * 3600))),
                    prof("p-b", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(0, resets: H(30), read: read))])
    check(old.total == "110%" && old.panel.caution && old.panel.second == "read 3 h ago" && old.note == "2 accounts · oldest read 3 h ago"
          // (Lab's Max plan has a list price and no start day here: Billing's "no renewal day yet" note follows, 10a)
          && old.notes.count == 2 && said(old.notes[0]) == "Some numbers are old: the oldest was read 3 h ago. They still count." && old.notes[0][0].kind == .caution
          && said(old.notes[1]) == "Not in the total, no renewal day yet: Work, Lab."
          && said(row(old, "Work")!.line).hasSuffix(" · read 3 h ago") && row(old, "Work")!.line.last?.kind == .caution && !said(row(old, "Lab")!.line).contains("read"),
          "old numbers still count, and the card, the panel and the row say how old (\(old.note), \(old.panel.second ?? "-"), \(old.notes.map(said)), \(row(old, "Work")!.line.map(\.text)), \(row(old, "Lab")!.line.map(\.text)))")
    // edge: an account signed out among others, and one with no plan
    let mix = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(40, resets: H(30), read: read)),
                    prof("p-b", "Main", account: main, plan: plan("Ultra", tier: ultra), status: status(10, resets: H(30), read: read, state: "noLogin")),
                    prof("p-c", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(nil, resets: nil, read: read, state: "noPlan"))])
    check(mix.total == "60%" && said(row(mix, "Main")!.line) == "Signed out" && row(mix, "Main")!.line[0].kind == .caution && row(mix, "Main")!.dim && row(mix, "Main")!.adds == "–"
          && said(row(mix, "Lab")!.line) == "No plan on this account" && said(mix.notes[0]) == "2 of 3 accounts aren't counted: the list says why." && mix.totalWords[0] == "of an Ultra week left · 1 account · 2 not counted",
          "an account signed out, one with no plan: out of the total, each says why, and the card says how many aren't counted (\(mix.notes.map(said)))")
    // edge: a plan that ended
    var endedPrefs = sketchPrefs(); endedPrefs.update(key(side)) { $0.renewal = D(2026, 12, 2) }
    let ended = card(sketch(), endedPrefs)
    check(ended.total == "138%" && row(ended, "Side")!.tag == "ended" && said(row(ended, "Side")!.line) == "Ended 2 Dec" && row(ended, "Side")!.dim && row(ended, "Side")!.money.isEmpty
          && ended.totalWords[0] == "of an Ultra week left · 2 of 4 full · 1 not counted" && ended.chart!.ticks.allSatisfy { $0.kind != .end },
          "a plan that ended is out of the total, tagged and dimmed, with its end said once (\(ended.total ?? "-"), \(row(ended, "Side")!.line.map(\.text)))")
    let allEnded = card([prof("p-a", "Side", account: side, plan: plan("Max", tier: max5, start: D(2026, 7, 18, 9)), status: status(0, resets: H(30), read: read))],
                        { var p = CapacityPrefs(); p.update(key(side)) { $0.cancelled = true; $0.renewal = D(2026, 12, 2) }; return p }())
    check(allEnded.total == nil && allEnded.message?.title == "Every plan has ended" && allEnded.panel.message == "Plans ended", "every plan ended: said, no number")
    // edge: a plan whose size isn't known
    let odd7 = card([prof("p-a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(40, resets: H(30), read: read)),
                     prof("p-b", "Odd", account: odd, plan: plan("Max", tier: "default_claude_max_7x"), status: status(10, resets: H(30), read: read))])
    check(odd7.total == "60%" && said(row(odd7, "Odd")!.line) == "Plan size not known" && row(odd7, "Odd")!.dim && row(odd7, "Odd")!.plan == "Max",
          "a plan of no known size is left out and says so, with its plan's name")
    let onlyOdd = card([prof("p-b", "Odd", account: odd, plan: plan("Max", tier: "default_claude_max_7x"), status: status(10, resets: H(30), read: read))])
    check(onlyOdd.total == nil && onlyOdd.message?.title == "No plan size known" && onlyOdd.panel.message == "Plan size unknown", "no plan of a known size: said, no number")
    // edge: pace not known yet (no history), and known from part of the accounts
    let noPace = card(sketch(history: false))
    check(noPace.total == "188%" && said(noPace.needs).hasPrefix("Pace not known yet: it needs about 3 days of readings") && noPace.needs[0].kind == .muted
          && !said(noPace.needs).contains("covered") && !said(noPace.needs).contains("You use") && noPace.chart != nil, "pace not known yet: said, not a pace of 0 (\(said(noPace.needs)))")
    // edge: a hidden address as a name: the word of the app (`hides`) travels with it, and no spoken part holds it
    let addr = card([prof("p-a", ann, account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(40, resets: H(30), read: read)),
                     prof("p-b", "Lab", account: lab, plan: plan("Max", tier: max5, start: D(2026, 8, 21, 9)), status: status(0, resets: H(30), read: read))],
                    sketchPrefs(), hides: { $0.contains("@") })
    check(row(addr, ann)?.nameHides == true && row(addr, "Lab")?.nameHides == false && addr.chart!.ticks.allSatisfy { $0.nameHides == ($0.name == ann) }
          && addr.chart!.renewals.allSatisfy { $0.nameHides == ($0.name == ann) }, "a name the app calls an address says so in rows, on the timeline and on the payments' labels")
    check(!(spokenParts(addr) + [addr.chart!.summary]).contains { $0.contains(ann) && !$0.isEmpty }, "no spoken part of the card holds the address")
    let addrUnpriced = card([prof("p-w", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(40, resets: H(30), read: read)),
                             prof("p-a", ann, account: id(13), plan: plan("Max", tier: "default_claude_max_7x", start: D(2026, 11, 22, 12)), status: status(40, resets: H(30), read: read))],
                            CapacityPrefs(), hides: { $0.contains("@") })
    check(addrUnpriced.notes.contains { $0.contains { $0.kind == .name(hides: true) && $0.text == ann } }, "a note that names an account holds it as a name run (never as plain text): \(addrUnpriced.notes.map(said))")
    check(AddressSettings.hides("Ann@Example.com") && AddressSettings.hides("account 1a2b3c4d") && !AddressSettings.hides("Work"), "the app's own rule says what is an address")
    // the value is a pure function of the model and the calendar: the same twice, and it takes no file
    check(card(sketch()) == card(sketch()), "the same model gives the same value")
}

// MARK: 12. after the review: what the card says is true

do {
    let gb = Locale(identifier: "en_GB")
    func card(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = CapacityPrefs()) -> CapacityCardValue {
        CapacityCardBuilder.value(Capacity.model(ins, prefs: p, now: now, calendar: utc), calendar: utc, locale: gb, hides: { _ in false })
    }
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    let u = plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), mx = plan("Max", tier: max5, start: D(2026, 8, 21, 9))

    // 3. an account just after its reset, used by a pace: capacity comes back, so it is a tick that brings it back, however full it is now
    let r0 = H(-2), r1 = H(166)
    let justReset = prof("p-a", "Work", account: work, plan: u, status: status(0, resets: r1, read: read),
                         history: [snap(-160, 0, resets: r0), snap(-100, 30, resets: r0), snap(-10, 70, resets: r0), snap(-1, 0, resets: r1), snap(-0.03, 0, resets: r1)])
    let mJust = Capacity.model([justReset], now: now, calendar: utc)
    let vJust = card([justReset])
    let backs = vJust.chart?.ticks.filter { $0.kind == .back } ?? []
    check(mJust.timeline.nextBack != nil && mJust.lines[0].isFull && backs.count == 1 && vJust.chart?.ticks.contains { $0.kind == .full } == false,
          "a full account whose reset still brings capacity back (its pace) is a tick that brings it back, not a grey 'full' one (\(vJust.chart?.ticks.map { $0.amount } ?? []))")
    check(backs.first.map { vJust.panel.next?.hasPrefix($0.amount) == true } == true && vJust.chart?.summary.contains("1 reset brings capacity back") == true,
          "the panel, the tick and the picture's words agree on it: +x% and '1 reset brings capacity back' (\(vJust.panel.next ?? "-"), \(vJust.chart?.summary ?? "-"))")
    let vSketch = card(sketch(), sketchPrefs())
    check(vSketch.chart?.summary.contains("2 resets bring capacity back") == true && vSketch.chart?.ticks.filter { $0.kind == .full }.map(\.amount) == ["full", "full"],
          "a reset of a full account that brings nothing back (change 0) stays 'full'; two resets bring: 'resets bring' (\(vSketch.chart?.summary ?? "-"))")

    // 5a. every account without a plan by the reader, the record lagging: no account with a plan; a mix of causes says it has nothing to add up
    let allNoPlan = card([prof("a", "Work", account: work, plan: mx, status: status(nil, resets: nil, read: read, state: "noPlan"))])
    check(allNoPlan.message?.title == "No account with a plan" && allNoPlan.panel.message == "No account with a plan" && !(allNoPlan.message?.detail.contains("next read") ?? true)
          && said(allNoPlan.rows[0].line) == "No plan on this account",
          "every account without a plan (the record lagging) says so, never 'No weekly reading yet … the next read brings it' (\(allNoPlan.message?.title ?? "-"))")
    let mixed = card([prof("a", "Work", account: work, plan: mx, status: status(nil, resets: nil, read: read, state: "noPlan")),
                      prof("b", "Lab", account: lab, plan: mx, status: status(nil, resets: nil, read: read, state: "noLogin"))])
    check(mixed.message?.title == "Nothing to add up yet" && mixed.panel.message == "Nothing to add up", "no plan on one, signed out on the other: nothing to add up yet (\(mixed.message?.title ?? "-"))")

    // 5b. an account whose plan is gone: no renewal, no price, no renewal tick; a payment day already passed this month still counts, one to come doesn't
    var passedKey = ""
    // (the reader writes the day it first saw no plan, noPlanSince: payments after that day are not made)
    let lostOn = D(2026, 12, 8, 12)
    func gone(_ name: String, _ n: Int, startDay: Int, since: Date? = lostOn) -> Capacity.ProfileInput {
        var s = status(nil, resets: nil, read: read, state: "noPlan"); s.noPlanSince = since
        return prof("p-\(name)", name, account: id(n), plan: plan("Pro", tier: "default_claude_ai", type: "individual", start: D(2026, 10, startDay, 8)), status: s)
    }
    let paid = gone("Past", 40, startDay: 5), due = gone("Due", 41, startDay: 15), early = gone("Early", 42, startDay: 10)
    let good = prof("p-ok", "Work", account: work, plan: u, status: status(60, resets: H(30), read: read))
    let mGone = Capacity.model([good, paid, due], now: now, calendar: utc)
    let vGone = card([good, paid, due])
    let rPast = vGone.rows.first { $0.name == "Past" }!, rDue = vGone.rows.first { $0.name == "Due" }!
    check(rPast.money.isEmpty && rDue.money.isEmpty && said(rPast.line) == "No plan on this account",
          "an account whose plan is gone shows no renewal and no price (\(rPast.money.map(\.text)), \(rPast.tag ?? "-"))")
    check(vGone.chart?.renewals.contains { $0.name == "Past" || $0.name == "Due" } == false, "...and has no renewal tick on the chart")
    let rowsGone = CapacityBilling.rows(mGone, prefs: CapacityPrefs())
    let totalGone = CapacityBilling.total(mGone, rows: rowsGone)
    passedKey = mGone.lines.first { $0.label == "Past" }!.key
    let dueKey = mGone.lines.first { $0.label == "Due" }!.key
    // (Work's Ultra, with no price typed, is its list price, $200, in every total below)
    check(mGone.spend.plans == 220 && mGone.spend.paying.contains(passedKey) && !mGone.spend.paying.contains(dueKey) && totalGone?.plans == 220,
          "this month's total counts the payment whose day already passed (Dec 5, $20), not the one to come (Dec 15): the model and Settings ▸ Billing say the same (\(mGone.spend.plans), \(totalGone?.plans ?? -1))")
    check(rowsGone.first { $0.name == "Past" }?.paysThisMonth == true && rowsGone.first { $0.name == "Due" }?.paysThisMonth == false
          && said(vGone.needs).contains("$220 plans"), "Billing's rows and the card's money line follow the model (\(said(vGone.needs)))")
    // (second review, 2) the payment of a day after the plan was lost is not made, even when that day has passed since: and it doesn't come back
    // when the day passes, nor in the months after
    let nowEarly = now, nowJan = D(2027, 1, 11, 3)
    for (when, label) in [(nowEarly, "Dec 11"), (nowJan, "Jan 11")] {
        let m = Capacity.model([good, paid, early], now: when, calendar: utc)
        let rows = CapacityBilling.rows(m, prefs: CapacityPrefs())
        let total = CapacityBilling.total(m, rows: rows)
        let v = CapacityCardBuilder.value(m, calendar: utc, locale: gb, hides: { _ in false })
        let want: Double = when == nowEarly ? 220 : 200       // (Work's $200 list price, and Dec 5's $20 in December only)
        check(m.spend.plans == want && total?.plans == want && (want > 0) == said(v.needs).contains("plans")
              && rows.first { $0.name == "Early" }?.paysThisMonth == false,
              "second review 2, \(label): a plan lost on Dec 8 pays Dec 5 ($20, once) and never the 10th, nor any day of the months after (\(m.spend.plans), \(total?.plans ?? -1), \(said(v.needs)))")
    }

    // 5c. a live reading with no plan facts: the plan's size isn't known; never 'no account with a plan, sign one in'
    let live = card([prof("a", "Work", account: work, plan: nil, status: status(40, resets: H(30), read: read))])
    check(said(live.rows[0].line) == "Plan size not known" && live.message?.title == "No plan size known" && !(live.message?.detail.contains("Sign one in") ?? false),
          "a reading with no plan facts says the size isn't known, never 'No plan on this account' (\(said(live.rows[0].line)), \(live.message?.title ?? "-"))")

    // 5d. the week reset and the next read hasn't come: said on the row and in the header line, never "nothing used yet this week"
    // (the record as the app hands it over has no weekly number any more: the reset passed; what says "the week reset" is the history's
    // newest weekly reading, whose reset has passed)
    let resetHist = [snap(-100, 10, resets: H(-0.01)), snap(-5, 92, resets: H(-0.01))]
    let waiting = card([prof("a", "Work", account: work, plan: u, status: status(92, resets: H(-0.01), read: H(-0.05)), history: resetHist),
                        prof("b", "Lab", account: lab, plan: mx, status: status(0, resets: H(30), read: read))])
    check(said(waiting.rows[0].line) == "Week has reset · waiting for the next read" && waiting.totalWords.last?.contains("nothing used yet this week") == false
          && waiting.totalWords[0].hasSuffix("1 not counted"),
          "the week has reset, the next read isn't in: the row says so and the header line says one isn't counted (\(said(waiting.rows[0].line)), \(waiting.totalWords))")

    // 5e. nothing left now is said as it is, not as "runs out" at this minute
    let used = card([prof("a", "Work", account: work, plan: u, status: status(100, resets: H(30), read: read),
                          history: [snap(-130, 0, resets: H(30)), snap(-60, 60, resets: H(30)), snap(-0.03, 100, resets: H(30))])])
    check(used.total == "0%" && said(used.needs).contains("nothing left now") && !said(used.needs).contains("runs out"),
          "0% left says 'nothing left now', never 'runs out' at the current minute (\(said(used.needs)))")

    // 5f. a shared account: signed out only when every profile of it says so
    let shared1 = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read, state: "expired")),
                        prof("b", "Play", account: work, plan: u, status: status(92, resets: H(-0.01), read: H(-0.05)), history: resetHist)])
    check(said(shared1.rows[0].line) == "Week has reset · waiting for the next read", "a shared account with one profile signed out and one waiting for its read is waiting, not signed out (\(said(shared1.rows[0].line)))")
    let shared2 = card([prof("a", "Work", account: work, plan: u, status: status(nil, resets: nil, read: read, state: "expired")),
                        prof("b", "Play", account: work, plan: u, status: status(nil, resets: nil, read: read, state: "noLogin"))])
    let shared3 = card([prof("a", "Work", account: work, plan: u, status: status(nil, resets: nil, read: read, state: "expired")),
                        prof("b", "Play", account: work, plan: u, status: nil)])
    check(said(shared2.rows[0].line) == "Signed out" && said(shared3.rows[0].line) == "No weekly reading yet",
          "every profile of the account signed out: signed out; one of them with no record at all: not said (\(said(shared2.rows[0].line)), \(said(shared3.rows[0].line)))")

    // 10. what is missing is said: a priced plan with no renewal day (Billing's words), a shared account's profiles, a past that isn't whole
    let bare = prof("p-t", "Test", account: test, plan: plan("Pro", tier: "default_claude_ai", type: "individual"), status: status(10, resets: H(30), read: read))
    let vBare = card([good, bare])
    let mBare = Capacity.model([good, bare], now: now, calendar: utc)
    let billBare = CapacityBilling.total(mBare, rows: CapacityBilling.rows(mBare, prefs: CapacityPrefs()))
    check(billBare?.noRenewalDay == ["Test"] && vBare.notes.map(said).contains("Not in the total, no renewal day yet: Test."),
          "a priced plan with no renewal day: the card says it in Billing's words (\(vBare.notes.map(said)))")
    let two = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read)),
                    prof("b", "Side", account: work, plan: u, status: status(40, resets: H(5), read: read))])
    check(two.rows.count == 1 && two.rows[0].name == "Work" && two.rows[0].others == [CapacityRow.Who(name: "Side", hides: false)],
          "a shared account's row names all its profiles (\(two.rows[0].name), \(two.rows[0].others.map(\.name)))")
    let hist = [snap(-60, 20, resets: H(5)), snap(-30, 40, resets: H(5)), snap(-5, 60, resets: H(5))]
    let whole = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read), history: hist)])
    check(whole.chart?.past.count ?? 0 > 1 && whole.chart?.summary.hasPrefix("Capacity over the last two days and the next 7 days:") == true,
          "readings for the whole past: the solid line is drawn (\(whole.chart?.summary ?? "-"))")
    let held = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read), history: hist),
                     prof("b", "Lab", account: lab, plan: mx, status: status(10, resets: H(9), read: read))])
    check(held.chart?.past.isEmpty == true && held.chart?.summary.hasPrefix("Capacity over the next 7 days:") == true,
          "an account with no readings holds the line flat, so no solid line is drawn, and the words say no past (\(held.chart?.summary ?? "-"))")
    let late = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read), history: hist),
                     prof("b", "Lab", account: lab, plan: mx, status: status(10, resets: H(9), read: read), history: [snap(-20, 80, resets: H(9), who: "l"), snap(-5, 90, resets: H(9), who: "l")])])
    check((late.chart?.past.first.map { $0.at >= H(-20) } ?? false) && (late.chart?.past.count ?? 0) > 1,
          "an account whose readings start late: the solid line starts where they are whole (\(late.chart?.past.first?.at.timeIntervalSince(now) ?? 0) s)")
}

// MARK: 13. second review

do {
    let gb = Locale(identifier: "en_GB")
    func card(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = CapacityPrefs()) -> CapacityCardValue {
        CapacityCardBuilder.value(Capacity.model(ins, prefs: p, now: now, calendar: utc), calendar: utc, locale: gb, hides: { _ in false })
    }
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    let u = plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), mx = plan("Max", tier: max5, start: D(2026, 7, 18, 9))

    // 1. "week has reset" comes from the history: the record the app hands over has no weekly number once the reset passed
    let past = [snap(-100, 10, resets: H(-3)), snap(-5, 92, resets: H(-3))]
    let appRecord = status(92, resets: H(-3), read: H(-6)).current(now: now)
    check(appRecord.weekly == nil && appRecord.weeklyResets == nil, "(the record as the app hands it over has dropped the passed week)")
    let waits = Capacity.model([prof("a", "Work", account: work, plan: u, status: appRecord, history: past)], now: now, calendar: utc).lines[0]
    check(waits.weekReset && !waits.signedOut && !waits.noPlan && waits.excluded == .noReading, "the week has reset under a record with no weekly number: waiting for the next read")
    let notYet = Capacity.model([prof("a", "Work", account: work, plan: u, status: nil, history: [snap(-100, 10, resets: H(40)), snap(-5, 92, resets: H(40))])],
                                now: now, calendar: utc).lines[0]
    let outToo = Capacity.model([prof("a", "Work", account: work, plan: u, status: status(nil, resets: nil, read: read, state: "expired"), history: past)],
                                now: now, calendar: utc).lines[0]
    check(!notYet.weekReset && !outToo.weekReset && outToo.signedOut, "...not while the week is still on, and not for a signed-out account")

    // 3. a plan that never was has no ended tag and no Billing row; a cancelled one whose end passed keeps its end
    let never = prof("p-n", "Test", account: test, plan: nil, status: status(nil, resets: nil, read: read, state: "noPlan"))
    let mNever = Capacity.model([never], now: now, calendar: utc)
    let vNever = CapacityCardBuilder.value(mNever, calendar: utc, locale: gb, hides: { _ in false })
    check(vNever.rows[0].tag == nil && CapacityBilling.rows(mNever, prefs: CapacityPrefs()).isEmpty,
          "an account that never had a plan has no ENDED tag on the card and no row in Settings ▸ Billing (\(vNever.rows[0].tag ?? "-"))")
    var cancelledPrefs = CapacityPrefs(); cancelledPrefs.update(key(side)) { $0.cancelled = true; $0.renewal = D(2026, 12, 2) }
    let lost = prof("p-s", "Side", account: side, plan: plan("Max", tier: max5, start: D(2026, 7, 18, 9)), status: status(nil, resets: nil, read: read, state: "noPlan"))
    let mLost = Capacity.model([lost], prefs: cancelledPrefs, now: now, calendar: utc)
    let vLost = CapacityCardBuilder.value(mLost, calendar: utc, locale: gb, hides: { _ in false })
    let billLost = CapacityBilling.rows(mLost, prefs: cancelledPrefs).first
    check(said(vLost.rows[0].line) == "Ended 2 Dec" && vLost.rows[0].tag == "ended" && billLost?.kind == .ended && billLost?.date == D(2026, 12, 2),
          "a plan cancelled with its end passed, then seen with no plan, keeps its end on the card and in Billing (\(said(vLost.rows[0].line)), \(String(describing: billLost?.date)))")

    // A. the chart's words don't say the total or the cover again (they are said once, by the card)
    let vs = card(sketch(), sketchPrefs())
    check(vs.chart.map { !$0.summary.contains(vs.total ?? "?") && !$0.summary.contains("covered") && !$0.summary.contains("at your pace") && $0.summary.contains("310%") } == true,
          "the chart's spoken summary leaves out the total and the cover (\(vs.chart?.summary ?? "-"))")

    // G. the true reason for no pace; "the last N hours" for a short past; the solid line starts at a weekly number
    let oldHist = [snap(-150, 0, resets: H(30)), snap(-100, 30, resets: H(30)), snap(-30, 40, resets: H(30))]
    let stalePace = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(30), read: read), history: oldHist)])
    let shortPace = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(30), read: read), history: [snap(-10, 5, resets: H(30)), snap(-3, 8, resets: H(30))])])
    check(said(stalePace.needs).contains("more than a day old") && !said(stalePace.needs).contains("3 days") && said(shortPace.needs).contains("about 3 days of readings"),
          "no pace for old readings says that, not '3 days' (\(said(stalePace.needs)) / \(said(shortPace.needs)))")
    check(shortPace.chart?.summary.hasPrefix("Capacity over the last 10 hours and the next 7 days:") == true,
          "a past of ten hours is not 'the last two days' (\(shortPace.chart?.summary ?? "-"))")
    let noWeek = LimitSnapshot(at: H(-40), five: 10, fiveResets: nil, week: nil, weekResets: nil, who: "l")
    let seamless = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read),
                              history: [snap(-60, 20, resets: H(5)), snap(-30, 40, resets: H(5)), snap(-5, 60, resets: H(5))]),
                         prof("b", "Lab", account: lab, plan: mx, status: status(10, resets: H(9), read: read), history: [noWeek.self, snap(-20, 80, resets: H(9), who: "l")])])
    let weeklyless = card([prof("a", "Work", account: work, plan: u, status: status(40, resets: H(5), read: read),
                                history: [snap(-60, 20, resets: H(5)), snap(-30, 40, resets: H(5)), snap(-5, 60, resets: H(5))]),
                           prof("b", "Lab", account: lab, plan: mx, status: status(10, resets: H(9), read: read), history: [noWeek])])
    check(weeklyless.chart?.past.isEmpty == true && (seamless.chart?.past.first.map { $0.at >= H(-20) } ?? false),
          "an account whose history has no weekly number holds the line flat: no solid line; one that has starts the line at its first weekly number")
}

// MARK: 13b. in place: a row carries its account's key and whether its payment opens the billing fields

do {
    let gb = Locale(identifier: "en_GB")
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    func card(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = CapacityPrefs(), hides: @escaping (String) -> Bool = { _ in false }) -> (v: CapacityCardValue, m: Capacity.Model) {
        let m = Capacity.model(ins, prefs: p, now: now, calendar: utc)
        return (CapacityCardBuilder.value(m, prefs: p, calendar: utc, locale: gb, hides: hides), m)
    }
    func row(_ v: CapacityCardValue, _ name: String) -> CapacityRow { v.rows.first { $0.name == name }! }

    // the sketch: a renewing plan and a cancelled one are editable, each row's key is its account's (the one Billing's row has)
    let (v, m) = card(sketch(), sketchPrefs())
    let billing = CapacityBilling.rows(m, prefs: sketchPrefs())
    check(v.rows.allSatisfy(\.editable) && v.rows.count == 5, "the sketch's five accounts, renewing or cancelled, each have fields to edit (\(v.rows.map(\.editable)))")
    check(v.rows.map(\.key) == m.lines.map(\.key) && v.rows.map(\.key) == billing.map(\.key) && Set(v.rows.map(\.key)).count == 5 && v.rows.allSatisfy { $0.key == $0.id },
          "a row carries its account's key: the model's line, Billing's row (the same keys, in the same order, one each)")
    check(row(v, "Side").editable && row(v, "Side").tag == "cancelled" && said(row(v, "Side").money) == "ends 18 Dec" && row(v, "Work").tag == nil,
          "a cancelled plan is editable: its payment text is the end and its tag")

    // an account that has none: a team seat, no billing on its account, an ended plan with nothing typed, a plan gone, no account at all
    let team = prof("p-org", "Org", account: id(11), org: id(111), plan: plan("Team", tier: nil, type: "claude_team", start: D(2026, 9, 3, 9)), status: status(40, resets: H(30), read: read))
    let free = prof("p-free", "Free", account: id(12), plan: plan("Free", tier: nil, type: "free", billing: "none", start: D(2026, 5, 4)), status: status(10, resets: H(30), read: read))
    let lost = prof("p-gone", "Gone", account: id(13), plan: plan("Pro", tier: "default_claude_ai", type: "individual", start: D(2026, 10, 5, 8)),
                    status: { var s = status(nil, resets: nil, read: read, state: "noPlan"); s.noPlanSince = D(2026, 12, 8, 12); return s }())
    let nobody = prof("p-none", "Nobody", account: nil, plan: nil, status: nil)
    let (vn, mn) = card([sketch()[0], team, free, lost, nobody], sketchPrefs())
    let bn = CapacityBilling.rows(mn, prefs: sketchPrefs())
    check(row(vn, "Work").editable && !row(vn, "Org").editable && !row(vn, "Free").editable && !row(vn, "Gone").editable && !row(vn, "Nobody").editable,
          "editable: a renewing plan; not a team seat, a plan not billed at all, a plan gone, a profile with no account (\(vn.rows.map { $0.name + ":" + String($0.editable) }))")
    check(said(row(vn, "Org").money) == "Paid by your organisation" && bn.first { $0.name == "Org" }?.kind == .organisation && bn.first { $0.name == "Org" }?.hasFields == false,
          "a team seat says it is paid by the organisation, and has no fields in Billing either")
    check(vn.rows.allSatisfy { r in r.editable == (bn.first { $0.key == r.key }?.hasFields ?? false) },
          "a row is editable exactly where Billing's row of the same key has fields (BillingAccount.hasFields), none where Billing has no row")

    // an ended plan: no fields until the end is typed (then it can be undone), as in Billing
    var typedEnd = sketchPrefs(); typedEnd.update(key(side)) { $0.renewal = D(2026, 12, 2) }
    let (ve, me) = card(sketch(), typedEnd)
    let be = CapacityBilling.rows(me, prefs: typedEnd)
    check(row(ve, "Side").tag == "ended" && row(ve, "Side").editable && be.first { $0.name == "Side" }?.kind == .ended && be.first { $0.name == "Side" }?.hasFields == true,
          "an ended plan whose end was typed keeps its fields: its row is editable, though the payment is only the tag")
    let (vd, _) = card(sketch())
    check(vd.rows.allSatisfy(\.editable), "with nothing typed a renewing plan is editable (its date is the estimate)")

    // a paid plan whose renewal day isn't known yet: editable, and its payment says so (the click needs a text to land on)
    let bare = prof("p-bare", "Bare", account: id(14), plan: plan("Pro", tier: "default_claude_ai", type: "individual"), status: status(5, resets: H(30), read: read))
    let (vb, mb) = card([bare])
    check(row(vb, "Bare").editable && said(row(vb, "Bare").money) == "No renewal day yet" && row(vb, "Bare").money[0].kind == .muted
          && CapacityBilling.rows(mb, prefs: CapacityPrefs()).first?.kind == .unknown, "a plan with no renewal day yet is editable and its payment says there is none yet")
    // not billed on its account: an end may be typed
    let gift = prof("p-gift", "Gift", account: id(15), plan: plan("Ultra", tier: ultra, billing: "none", start: D(2026, 11, 10)), status: status(5, resets: H(30), read: read))
    let (vg, mg) = card([gift], { var p = CapacityPrefs(); p.update(key(id(15))) { $0.renewal = D(2026, 12, 20) }; return p }())
    check(row(vg, "Gift").editable && said(row(vg, "Gift").money).hasPrefix("Not billed here") && CapacityBilling.rows(mg, prefs: CapacityPrefs()).first?.kind == .notBilled,
          "a plan not billed on its account is editable (its end) (\(said(row(vg, "Gift").money)))")

    // a hidden address as a name: the row says so, and nothing the card says holds the address (the panel draws the name from the row's)
    let ann = "ann@example.com"
    let (va, _) = card([prof("p-ann", ann, account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(40, resets: H(30), read: read))], sketchPrefs(),
                       hides: { $0.contains("@") })
    check(va.rows[0].nameHides && va.rows[0].editable && va.rows[0].key == key(work), "an address as the name keeps its word that it is one, on an editable row")
}

// MARK: 14. the launcher's capacity block: the model's numbers as the block's value (Sources/CapacityLauncher.swift)

do {
    let gb = Locale(identifier: "en_GB")
    let ann = "ann@example.com"
    func block(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = sketchPrefs(), hides: @escaping (String) -> Bool = { _ in false },
               compared: Capacity.ComparedPlan = .ultra, at: Date? = nil) -> (block: CapacityLauncherValue, card: CapacityCardValue) {
        var p = p; p.compared = compared
        let m = Capacity.model(ins, prefs: p, now: at ?? now, calendar: utc)
        let card = CapacityCardBuilder.value(m, prefs: p, calendar: utc, locale: gb, hides: hides)
        return (CapacityLauncherBuilder.value(m, card: card, calendar: utc, locale: gb, hides: hides), card)
    }
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    /// Every string the value holds that VoiceOver or a label may say: none may hold a hidden address.
    func spokenParts(_ v: CapacityLauncherValue) -> [String] { [v.spoken, v.message] }

    // the sketch's five accounts: "188% of an Ultra week · 3 of 5 full", what you use, the month and the next renewal (Test, Tue 15)
    let (b, c) = block(sketch())
    check(b.phase == .ready && b.total == "188%" && said(b.words) == "of an Ultra week · 3 of 5 full" && !b.caution,
          "launcher block: the sketch's total and words: 188% of an Ultra week · 3 of 5 full (\(b.total ?? "-"), \(said(b.words)))")
    check(said(b.use).hasPrefix("You use ") && said(b.use).hasSuffix(" a week · covered") && b.use.contains { $0.kind == .good && $0.text == "covered" }
          && said(c.needs).hasPrefix(said(Array(b.use.prefix(3)))), "launcher block: what you use a week, and that it is covered: the card's own numbers (\(said(b.use)))")
    let m5 = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    check(said(b.month) == "Dec \(CapacityWords.money(m5.spend.total)) · Test renews 15 Dec est." && b.month.first?.kind == .strong
          && b.month.contains { $0.text == "Test" && $0.kind == .name(hides: false) } && b.month.last?.text == " est." && b.month.last?.kind == .muted,
          "launcher block: the month's total (plans and credits) and the next renewal, an estimated one saying so (\(said(b.month)))")
    check(c.chart != nil && b.chart != nil && b.chart?.renewals.isEmpty == true && c.chart?.renewals.isEmpty == false
          && b.chart?.past == c.chart?.past && b.chart?.future == c.chart?.future && b.chart?.ceiling == c.chart?.ceiling && b.chart?.ticks == c.chart?.ticks
          && b.chart?.unitLabel == "100% · 1 Ultra", "launcher block: the card's timeline with its row of payments left out (the line says the next one)")
    check(b.spoken == "Capacity: 188% of an Ultra week left, 3 of 5 full. You use \(CapacityWords.percent(m5.pace!.perWeek)) a week, covered. December \(CapacityWords.money(m5.spend.total)). Next renewal 15 Dec, estimated.",
          "launcher block: what VoiceOver says, an estimated renewal said so (\(b.spoken))")
    check(CapacityLauncherBuilder.nextRenewal(m5)?.label == "Test" && CapacityLauncherBuilder.nextRenewal(m5)?.date == D(2026, 12, 15, 8)
          && CapacityLauncherBuilder.nextRenewal(m5)?.estimated == true, "launcher block: the next renewal is the earliest of the accounts that renew, not the cancelled one")

    // not read yet, no profile
    check(CapacityLauncherBuilder.value(Capacity.model([], now: now, calendar: utc), card: CapacityCardValue(), calendar: utc, locale: gb).phase == .loading
          && CapacityLauncherBuilder.value(Capacity.model([], now: now, calendar: utc), card: CapacityCardValue(phase: .nothing), calendar: utc, locale: gb).phase == .nothing,
          "launcher block: not read yet it says so; with no profile there is none")

    // one account: no count of full accounts; full: said; nothing counted: the card's short words
    let one = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(60, resets: H(30), read: read))], CapacityPrefs())
    check(one.block.total == "40%" && said(one.block.words) == "of an Ultra week" && said(one.block.month).hasPrefix("Dec $200 · Work renews ") && !said(one.block.month).contains("not priced"),
          "launcher block: one account says no count of full ones; with no price typed its list price is in the month's total (\(said(one.block.words)) | \(said(one.block.month)))")
    check(one.block.spoken.contains("December $200") && !one.block.spoken.contains("not priced"), "launcher block: the list price is spoken as the total (\(one.block.spoken))")
    // a priced and an unpriced account (a size nobody knows has no list price): the month's total, then what isn't in it
    let mixed = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(60, resets: H(30), read: read)),
                       prof("b", "Seven", account: id(13), plan: plan("Max", tier: "default_claude_max_7x", start: D(2026, 11, 25, 12)), status: status(60, resets: H(30), read: read))],
                      { var p = CapacityPrefs(); p.update(key(work)) { $0.price = 200 }; return p }())
    check(said(mixed.block.month).hasPrefix("Dec ") && said(mixed.block.month).contains(" · 1 not priced · ") && mixed.block.spoken.contains(", 1 not priced. Next renewal "),
          "launcher block: a total with one account unpriced says '1 not priced' after it (\(said(mixed.block.month)))")
    let oneFull = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(0, resets: H(30), read: read))], CapacityPrefs())
    check(said(oneFull.block.words) == "of an Ultra week · full" && oneFull.block.spoken.hasPrefix("Capacity: 100% of an Ultra week left, full."), "launcher block: the one account that is full says so (\(said(oneFull.block.words)))")
    let noPlans = block([prof("a", "Work", account: work, plan: nil, status: status(10, resets: H(30), read: read)), prof("b", "Main", account: main, plan: nil, status: nil)], CapacityPrefs())
    check(noPlans.block.total == nil && !noPlans.block.message.isEmpty && noPlans.block.chart == nil && noPlans.block.use.isEmpty && noPlans.block.month.isEmpty
          && noPlans.block.message == noPlans.card.panel.message && noPlans.block.spoken == noPlans.card.panel.spoken,
          "launcher block: with nothing to add up it says the top panel's words, no number and no timeline (\(noPlans.block.message))")
    let signedOut = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(nil, resets: nil, read: read, state: "expired"))], CapacityPrefs())
    check(signedOut.block.total == nil && signedOut.block.message == signedOut.card.panel.message && !signedOut.block.message.isEmpty, "launcher block: signed out says its short words (\(signedOut.block.message))")
    let unread = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: nil), prof("b", "Lab", account: lab, plan: plan("Max", tier: max5), status: nil)], CapacityPrefs())
    check(unread.block.total == nil && unread.block.message == "No reading yet", "launcher block: no reading yet says so (\(unread.block.message))")

    // old numbers: the total in the caution colour and how old; an account not counted is said; no pace is not a number
    let old = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(40, resets: H(30), read: H(-3))),
                     prof("b", "Lab", account: lab, plan: plan("Max", tier: max5, start: D(2026, 8, 21, 9)), status: status(0, resets: H(30), read: read)),
                     prof("c", "Test", account: test, plan: plan("Max", tier: "default_claude_max_7x"), status: status(10, resets: H(30), read: read))], CapacityPrefs())
    check(old.block.caution && old.block.words.last?.kind == .caution && said(old.block.words).hasSuffix(" · 1 not counted · read 3 h ago")
          && said(old.block.words).hasPrefix("of an Ultra week · 1 of 2 full") && old.block.spoken.contains(", read 3 h ago."),
          "launcher block: old numbers say how old, in the caution colour, and an account not counted is said (\(said(old.block.words)))")
    check(said(old.block.use) == "Pace not known yet" && old.block.use[0].kind == .muted, "launcher block: no history, no pace: said, never a number (\(said(old.block.use)))")
    let used = block([prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(100, resets: H(30), read: read),
                           history: [snap(-130, 0, resets: H(30)), snap(-60, 60, resets: H(30)), snap(-1, 100, resets: H(30))])], CapacityPrefs())
    check(used.block.total == "0%" && said(used.block.use).hasSuffix("nothing left now") && used.block.use.last?.kind == .caution, "launcher block: nothing left now is said as it is (\(said(used.block.use)))")

    // hidden emails: an address names the account that renews next; every spoken part is clean, and the name is a run the view says as "hidden address"
    var hp = sketchPrefs(); hp.compared = .ultra
    var ins = sketch()
    ins[4] = prof("p-test", ann, account: test, plan: plan("Pro", tier: "default_claude_ai", start: D(2026, 9, 15, 8)), status: status(0, resets: testReset, read: read))
    let hid = block(ins, hp, hides: { $0.contains("@") })
    check(hid.block.month.contains { $0.text == ann && $0.kind == .name(hides: true) }, "launcher block: the account that renews next is a name that hides (\(hid.block.month))")
    check(spokenParts(hid.block).allSatisfy { !$0.contains("example") && !$0.contains("@") && !$0.contains(ann) }
          && CapacityLauncherValue(phase: .ready, total: "1%", month: hid.block.month, spoken: hid.block.spoken).month.map(\.text).joined().contains(ann),
          "launcher block: nothing spoken holds the address (it is in the runs the view draws as hidden address)")

    // another compared plan changes the unit the words say
    let max = block(sketch(), compared: .max)
    check(max.block.total != nil && max.block.total == max.card.total && max.block.total != b.total, "launcher block: the total is the card's, whatever plan is compared (\(max.block.total ?? "-"))")
    check(said(max.block.words).hasPrefix("of a Max week"), "launcher block: and the words follow the compared plan (\(said(max.block.words)))")
}

// MARK: 15. the Capacity widget's file (the agent writes it, the widget draws from it)

do {
    let gb = Locale(identifier: "en_GB")
    let prefs = sketchPrefs()
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    func file(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = sketchPrefs(), blur: Bool = true) -> CapacityWidgetFile {
        CapacityWidgetBuilder.file(CapacityWidgetBuilder.models(ins, prefs: p, now: now, calendar: utc), prefs: p, blur: blur, calendar: utc, locale: gb, written: now)
    }
    func card(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = sketchPrefs()) -> CapacityCardValue {
        CapacityCardBuilder.value(Capacity.model(ins, prefs: p, now: now, calendar: utc), prefs: p, calendar: utc, locale: gb, hides: { _ in false })
    }
    func text(_ f: CapacityWidgetFile) -> String { String(decoding: f.encoded() ?? Data(), as: UTF8.self) }

    // the sketch: the numbers are the card's (one arithmetic), word for word
    let f = file(sketch()), first = f.frames[0], c = card(sketch())
    check(f.version == 1 && f.written == now && first.at == now && first.kind == .ready && f.frames.count >= 6 && f.frames.count <= CapacityWidgetBuilder.maxFrames,
          "the sketch's file: version 1, written now, a frame at now and the moments after (\(f.frames.count) frames)")
    check(CapacityWords.percent(first.total) == c.total && first.counted == 5 && first.accounts == 5 && first.full == 3 && first.unit == "Ultra",
          "the widget's total, count and full count are the card's (\(first.total) \(first.full) of \(first.counted))")
    check(first.totalWords[0] + " · " + first.fullWords == c.totalWords[0] && first.totalWords[1] == c.totalWords[1],
          "the words under the number are the card's: \(first.totalWords) \(first.fullWords) / \(c.totalWords)")
    check(said(first.needs(now: now, calendar: utc, locale: gb)) == said(c.needs).components(separatedBy: " · December").first,
          "the pace and the cover are the card's words: \(said(first.needs(now: now, calendar: utc, locale: gb))) / \(said(c.needs))")
    check(first.note(now: now) == c.note, "the note is the card's: \(first.note(now: now)) / \(c.note)")
    check(first.chart?.ticks == c.chart?.ticks && first.chart?.unitLabel == c.chart?.unitLabel && first.chart?.ceilingLabel == c.chart?.ceilingLabel
          && first.chart?.summary == c.chart?.summary && first.chart?.renewals == c.chart?.renewals,
          "the timeline's ticks, labels and summary are the card's")
    check(first.chart.map { ch in ch.future.count == c.chart?.future.count && zip(ch.future, c.chart?.future ?? []).allSatisfy { abs($0.value - $1.value) < 0.06 && $0.at == $1.at } } == true,
          "the line ahead is the card's, to a tenth")
    // the line behind is thinned: a straight run is its two ends, a bend stays
    var straight: [CapacityPoint] = [], bent: [CapacityPoint] = []
    for k in 0...60 {
        let k = Double(k), t = now.addingTimeInterval(k * 3600)
        straight.append(CapacityPoint(at: t, value: k * 2))
        bent.append(CapacityPoint(at: t, value: k <= 48 ? k * 2 : 96 + (k - 48) * 2 + (k - 48) * (k - 48)))
    }
    let end = now.addingTimeInterval(60 * 3600)
    let flat = CapacityWidgetBuilder.simplified(Array(straight[0...48]), from: now, to: end, yMax: 310)
    let thin = CapacityWidgetBuilder.simplified(bent, from: now, to: end, yMax: 310)
    check(flat.count == 2, "a straight run keeps its two ends")
    check(thin.count > 2 && thin.first == bent.first && thin.last == bent.last, "a bend keeps its points (\(thin.count) of \(bent.count))")
    check(first.coming(now: now).count == 3 && first.coming(now: now).first?.name == "Work", "the next three changes are there, Work's reset first (\(first.coming(now: now).map(\.name)))")
    check(first.coming(now: now).allSatisfy { $0.at > now } && first.coming(now: now).map(\.at) == first.coming(now: now).map(\.at).sorted(), "the changes come in order, all ahead")
    check(said(c.needs).hasSuffix("December $520 plans + $12 credits") && first.spendWords(calendar: utc, locale: gb) == "Dec: $520 + $12 credits" && first.spend?.total == 532,
          "the month is the card's: \(first.spendWords(calendar: utc, locale: gb) ?? "-") / \(said(c.needs))")
    check(first.spendShort(now: now, calendar: utc, locale: gb)?.hasPrefix("Dec $532 · next pay ") == true, "the month, short: \(first.spendShort(now: now, calendar: utc, locale: gb) ?? "-")")
    check(first.verdict(now: now, calendar: utc, locale: gb)?.covered == true, "the sketch is covered")
    check(first.cells.count == 5 && first.cells.filter { $0.level == 1 }.count == 3 && first.cells.filter(\.wide).count == 2,
          "one cell for each account, the full ones whole, the Ultra ones wide (\(first.cells))")

    // the bytes: the same twice, round-trip, small
    check(f.encoded() == file(sketch()).encoded() && f.encoded() != nil, "the same inputs give the same bytes")
    check(CapacityWidgetFile.decode(f.encoded()!) == .file(f), "the file reads back as written")
    check((f.encoded()?.count ?? 1 << 30) < 120_000, "the file is small (\(f.encoded()?.count ?? 0) bytes for \(f.frames.count) frames)")

    // versioning and a file that isn't ours: "Open cl_audit"
    var v2 = text(f); v2 = v2.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
    check(CapacityWidgetFile.decode(Data(v2.utf8)) == .unknownVersion, "a newer version is not guessed at")
    check(CapacityWidgetFile.decode(Data("not json".utf8)) == .unreadable && CapacityWidgetFile.decode(Data()) == .unreadable
          && CapacityWidgetFile.decode(Data("{\"version\":1}".utf8)) == .unreadable && CapacityWidgetFile.decode(Data("{\"version\":1,\"written\":1,\"frames\":[]}".utf8)) == .unreadable
          && CapacityWidgetFile.decode(Data(repeating: 32, count: CapacityWidgetFile.maxBytes + 1)) == .unreadable, "garbled, empty, no frames and too large are unreadable")
    let dir = URL(fileURLWithPath: home + "/capwidget-feed")
    try? fm.removeItem(at: dir); try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    check(CapacityWidgetFeed.load(from: dir) == nil, "no file: no frames, the widget says Open cl_audit")
    try? f.encoded()?.write(to: dir.appendingPathComponent("capacity.json"))
    check(CapacityWidgetFeed.load(from: dir) == f, "the widget's reader gives the file's frames")
    try? Data(v2.utf8).write(to: dir.appendingPathComponent("capacity.json"))
    check(CapacityWidgetFeed.load(from: dir) == nil, "a version it doesn't know: no frames")
    try? fm.removeItem(at: dir.appendingPathComponent("capacity.json"))
    try? fm.createSymbolicLink(at: dir.appendingPathComponent("capacity.json"), withDestinationURL: dir)
    check(CapacityWidgetFeed.load(from: dir) == nil, "a link is none of ours")
    check(CapacityWidgetFeed.entries(nil, from: now).count == 1 && CapacityWidgetFeed.entries(nil, from: now)[0].frame == nil, "no file: one entry with no frame")
    try? fm.removeItem(at: dir)

    // nothing in the file that the setting hides, and no id
    let ann = "ann@example.com"
    func withAnn(org: String? = nil) -> [Capacity.ProfileInput] {
        var ins = sketch()
        ins[0] = prof("p-work", ann, account: work, org: org, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)),
                      status: status(92, resets: workReset, read: read, credits: 12), history: [snap(-130, 0, resets: workReset), snap(0, 92, resets: workReset)])
        ins.append(prof("p-odd", "Odd", account: odd, plan: nil, status: nil))
        return ins
    }
    var pr = sketchPrefs(); pr.update(key(work)) { $0.price = 200 }
    let hidden = text(file(withAnn(org: id(20)), pr, blur: true)), shown = text(file(withAnn(org: id(20)), pr, blur: false))
    check(!hidden.contains("ann@") && !hidden.contains("example.com") && hidden.contains("hidden address"), "Show emails off: no address in the file, 'hidden address' in its place")
    check(shown.contains(ann), "Show emails on: the address as the name")
    for (what, t) in [("hidden", hidden), ("shown", shown)] {
        check(!t.contains("00000000-0000-4000") && !t.contains("p-work") && !t.contains("p-main") && !t.contains("p-odd") && !t.contains(id(20)),
              "no account id, profile id or organisation id in the file (\(what))")
    }
    check(CapacityWidgetBuilder.said(id(1), blur: false) == "hidden address" && CapacityWidgetBuilder.said("account " + id(1), blur: false) == "hidden address"
          && CapacityWidgetBuilder.said("Work", blur: true) == "Work" && CapacityWidgetBuilder.said(ann, blur: true) == "hidden address"
          && CapacityWidgetBuilder.said(ann, blur: false) == ann, "a name: an address follows Show emails, an id is never said")
    let notCounted = file(withAnn(), pr).frames[0]
    check(notCounted.accounts == 6 && notCounted.counted == 5 && notCounted.notCounted.map(\.name) == ["Odd"] && notCounted.fullWords.hasSuffix("· 1 not counted"),
          "an account with no plan is 'not counted', named, with the card's reason (\(notCounted.notCounted.map(\.reason)))")

    // the states
    func state(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = CapacityPrefs()) -> CapacityWidgetFrame { file(ins, p).frames[0] }
    let none = state([])
    check(none.kind == .message && none.message?.title == "No profiles yet" && none.short == "No profiles yet", "no profiles")
    let pro = plan("Pro", tier: "default_claude_ai", type: "individual", start: D(2026, 9, 15, 8))
    let noPlan = [prof("a", "A", account: work, plan: nil, status: nil)]
    let noRead = [prof("a", "A", account: work, plan: pro, status: nil)]
    let signedOut = [prof("a", "A", account: work, plan: pro, status: status(10, resets: H(30), read: read, state: "expired"))]
    for (what, ins) in [("no plan", noPlan), ("no reading yet", noRead), ("signed out", signedOut)] {
        let fr = state(ins), e = CapacityCardBuilder.empty(Capacity.model(ins, prefs: CapacityPrefs(), now: now, calendar: utc).lines)
        check(fr.kind == .message && fr.message == e.message && fr.short == e.short && fr.chart == nil, "\(what): the card's words (\(fr.short))")
    }
    check(state(noRead).short == "No reading yet" && state(signedOut).short == "Signed out" && state(noPlan).short == "No account with a plan", "the short words of the three")
    let one = state([prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(40, resets: H(30), read: read))])
    check(one.kind == .ready && one.counted == 1 && one.fullWords == "1 account" && one.chart != nil, "one account: '\(one.fullWords)'")
    let allFull = state(sketch().map { i in prof(i.id, i.name, account: i.seat?.account, plan: i.plan, status: status(0, resets: H(40), read: read)) }, sketchPrefs())
    check(allFull.full == 5 && allFull.fullWords == "all 5 full" && allFull.totalWords[1] == "nothing used yet this week", "everything full: \(allFull.fullWords), \(allFull.totalWords)")
    // short: the week is nearly spent and the pace is high
    let burn = [prof("a", "A", account: work, plan: plan("Pro", tier: "default_claude_ai", type: "individual", start: D(2026, 9, 15, 8)), status: status(95, resets: H(60), read: read),
                     history: [snap(-100, 0, resets: H(60)), snap(-50, 50, resets: H(60)), snap(0, 95, resets: H(60))])]
    let burnFrame = state(burn)
    if case .short = Capacity.model(burn, prefs: CapacityPrefs(), now: now, calendar: utc).timeline.cover {
        check(burnFrame.cover == .short && burnFrame.shortFrom != nil && burnFrame.verdict(now: now, calendar: utc, locale: gb)?.covered == false
              && burnFrame.verdict(now: now, calendar: utc, locale: gb)?.words.hasPrefix("Short from ") == true, "short: \(burnFrame.verdict(now: now, calendar: utc, locale: gb)?.words ?? "-")")
    } else { check(false, "the burn fixture is short on the model") }

    // time passes while the app doesn't: each frame is the model at its moment
    let moments = f.frames.map(\.at)
    check(moments == moments.sorted() && Set(moments).count == moments.count, "the frames' moments are in order, none twice")
    check(moments.contains(labReset.addingTimeInterval(1)) && moments.contains(workReset.addingTimeInterval(1)) && moments.contains(sideEnd.addingTimeInterval(1)),
          "a frame just after each reset in the next days, and after a plan's end")
    // (Lab has no readings kept: the card says "no reading" of it, as the widget does; Work has, so its reset is told)
    let afterLab = f.frame(at: labReset.addingTimeInterval(5))!
    check(afterLab.counted == 4 && afterLab.accounts == 5 && afterLab.notCounted.map(\.name) == ["Lab"] && afterLab.notCounted.first?.reason == "No weekly reading yet",
          "after Lab's reset with no new reading: not counted, no number made up (\(afterLab.notCounted.map(\.reason)))")
    let afterWork = f.frame(at: workReset.addingTimeInterval(5))!
    check(afterWork.counted == 3 && afterWork.notCounted.contains { $0.name == "Work" && $0.reason == CapacityCardBuilder.weekResetWords }
          && afterWork.full == 2,
          "after Work's reset (readings kept): 'week has reset', the card's words, and no new number for it (\(afterWork.notCounted.map(\.reason)), \(afterWork.counted) counted)")
    check(f.frame(at: labReset.addingTimeInterval(-5))!.counted == 5, "...and still counted a moment before")
    check(first.isStale(now: now) == false && first.isStale(now: now.addingTimeInterval(27 * 60)) == false && first.isStale(now: now.addingTimeInterval(32 * 60)),
          "an old reading says it is old once it is")
    check(first.note(now: now.addingTimeInterval(40 * 60)).contains("oldest read 42 min ago"), "the note moves with the time: \(first.note(now: now.addingTimeInterval(40 * 60)))")
    check(first.coming(now: workReset.addingTimeInterval(60)).allSatisfy { $0.at > workReset }, "after the first reset only later changes are listed")
    var shortF = CapacityWidgetFrame(at: now); shortF.cover = .short; shortF.shortFrom = now.addingTimeInterval(1800)
    check(shortF.verdict(now: now, calendar: utc, locale: gb)?.words.hasPrefix("Short from") == true && shortF.verdict(now: now.addingTimeInterval(1790), calendar: utc, locale: gb)?.words == "Nothing left now"
          && said(shortF.needs(now: now.addingTimeInterval(1790), calendar: utc, locale: gb)).hasSuffix("nothing left now"), "'runs out' becomes 'nothing left now' as the moment comes")
    let es = f.entries(from: now)
    check(es.first?.date == now && es.count >= 8 && es.map(\.date) == es.map(\.date).sorted() && es.allSatisfy { $0.date <= now.addingTimeInterval(2 * 3600) }, "the timeline's entries: now, then every five minutes, then every quarter hour (\(es.count))")
    check(f.entries(from: labReset.addingTimeInterval(-60)).contains { $0.date >= labReset && $0.frame.counted == 4 } && f.entries(from: labReset.addingTimeInterval(-60)).first?.frame.counted == 5,
          "an entry at the moment of a reset takes the frame after it")
    check(f.frame(at: now.addingTimeInterval(-3600))?.at == now && f.frame(at: D(2027, 3, 1))?.at == f.frames.last?.at, "before the first frame the first, after the last the last")
    check(f.frames.dropFirst().allSatisfy { $0.at.timeIntervalSince(now) <= CapacityWidgetBuilder.eventHorizon + 3 * 3600 }, "no frame beyond the horizon")
    // a long file keeps its events
    var many = sketch()
    for k in 0..<20 { many.append(prof("p\(k)", "N\(k)", account: id(40 + k), plan: pro, status: status(Double(k), resets: H(5 + Double(k) * 7), read: read))) }
    let big = file(many, CapacityPrefs())
    check(big.frames.count <= CapacityWidgetBuilder.maxFrames && (big.encoded()?.count ?? 1 << 30) < 400_000, "many accounts: at most \(CapacityWidgetBuilder.maxFrames) frames, still small (\(big.frames.count), \(big.encoded()?.count ?? 0) bytes)")

    // the writer: no rewrite and no redraw ask when nothing changed
    let wf = URL(fileURLWithPath: home + "/capwidget-out")
    try? fm.removeItem(at: wf)
    let suite = "capwidget.check"
    let ud = UserDefaults(suiteName: suite)!; ud.removePersistentDomain(forName: suite)
    var gathered = sketch(), clk = now, blurNow = true
    let w = CapacityWidgetWriter(folder: wf, defaults: ud, gather: { gathered }, blur: { blurNow }, clock: { clk }, calendar: utc, locale: gb, ask: {}, background: false, minGap: 0, askGap: 300)
    var asked = 0
    let w2 = CapacityWidgetWriter(folder: wf, defaults: ud, gather: { gathered }, blur: { blurNow }, clock: { clk }, calendar: utc, locale: gb, ask: { asked += 1 }, background: false, minGap: 0, askGap: 300)
    _ = w
    w2.start()
    let url = CapacityWidgetWriter.url(in: wf)
    check(w2.writes == 1 && fm.fileExists(atPath: url.path) && asked == 1, "the first look writes the file once and asks for one redraw (\(w2.writes), \(asked))")
    if let a = try? fm.attributesOfItem(atPath: url.path), let p = a[.posixPermissions] as? Int { check(p & 0o022 == 0 && p & 0o400 != 0, "the file isn't writable by others (\(String(p, radix: 8)))") }
    let pub = PublicSummaries.folder(in: wf)
    check(CapacityWidgetFeed.load(from: pub)?.frames.first?.counted == 5 && CapacityWidgetFeed.load(from: wf) == nil, "what the agent wrote is what the widget reads, in the one folder it may read")
    let stamp = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    clk = now.addingTimeInterval(60); gathered = sketch(); w2.changed(); w2.beat()
    check(w2.writes == 1 && asked == 1, "nothing capacity-related changed: no rewrite, no redraw ask (\(w2.writes), \(asked))")
    check((try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date == stamp, "...the file's own date didn't move")
    // a reading that changes what is drawn: rewritten, and a redraw (the gap since the last one is not over: held)
    gathered[0] = prof("p-work", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(80, resets: workReset, read: read.addingTimeInterval(60), credits: 12), history: [])
    clk = now.addingTimeInterval(120); w2.changed()
    check(w2.writes == 2 && asked == 1, "a new number: the file is rewritten at once, the redraw waits for its gap (\(w2.writes), \(asked))")
    clk = now.addingTimeInterval(600)
    gathered[0] = prof("p-work", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(70, resets: workReset, read: read.addingTimeInterval(500), credits: 12), history: [])
    w2.changed()
    check(w2.writes == 3 && asked == 2, "after the gap the next change asks again (\(w2.writes), \(asked))")
    // a change of Show emails: at once, whatever the gap, and the file holds no address
    gathered = withAnn(); blurNow = false; clk = now.addingTimeInterval(660); w2.privacyChanged()
    check(w2.writes == 4 && asked == 3 && ((try? String(contentsOf: url, encoding: .utf8)) ?? "").contains(ann), "Show emails on: rewritten and asked at once, with the address (\(w2.writes), \(asked))")
    blurNow = true; clk = now.addingTimeInterval(670); w2.privacyChanged()
    let body = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    check(w2.writes == 5 && asked == 4 && !body.contains("ann@") && !body.contains("example.com"), "Show emails off: rewritten and asked at once, no address left (\(w2.writes), \(asked))")
    // the app's choices (its own preferences) are looked at on the beat
    var changed = sketchPrefs(); changed.update(key(work)) { $0.price = 250 }
    CapacityPrefsStore.save(changed, to: ud); clk = now.addingTimeInterval(700); w2.beat()
    check(w2.writes == 6, "a changed capacity or billing choice is picked up on the beat (\(w2.writes))")
    check(CapacityWidgetWriter.digest(first) == CapacityWidgetWriter.digest(file(sketch()).frames[0]) && CapacityWidgetWriter.digest(first) != CapacityWidgetWriter.digest(allFull),
          "the redraw digest: the same for the same numbers, different for other ones")
    ud.removePersistentDomain(forName: suite); try? fm.removeItem(at: wf)
}

// MARK: 16. the Capacity widget after the review

do {
    let gb = Locale(identifier: "en_GB")
    let ann = "ann@example.com"
    func said(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    func frames(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs = sketchPrefs(), blur: Bool = true) -> CapacityWidgetFile {
        CapacityWidgetBuilder.file(CapacityWidgetBuilder.models(ins, prefs: p, now: now, calendar: utc), prefs: p, blur: blur, calendar: utc, locale: gb, written: now)
    }
    let f = frames(sketch()), first = f.frames[0]

    // 1. a Dock icon app's Info.plist keeps no cl-audit:// address
    let plist: NSMutableDictionary = ["CFBundleIdentifier": "x", "CFBundleURLTypes": [["CFBundleURLSchemes": ["cl-audit"]]], "LSUIElement": true]
    Installer.stripAppOnlyKeys(plist)
    check(plist["CFBundleURLTypes"] == nil && plist["CFBundleIdentifier"] as? String == "x" && plist["LSUIElement"] as? Bool == true, "a Dock icon app's plist drops cl_audit's address and keeps the rest")

    // 13. the address that opens the Dashboard is exactly cl-audit://dashboard
    func opens(_ s: String) -> Bool { AppDelegate.opensDashboard([URL(string: s)!]) }
    check(opens("cl-audit://dashboard") && opens("cl-audit://dashboard/") && !opens("cl-audit://dashboard/x") && !opens("cl-audit://dashboard?a=1") && !opens("cl-audit://dashboard#f")
          && !opens("cl-audit://settings") && !opens("https://dashboard") && !opens("cl-audit://u@dashboard") && !opens("cl-audit://dashboard:80"),
          "only cl-audit://dashboard opens the Dashboard: no path, no query, no fragment, no other host or scheme")

    // 3. the digest: a reset's wobble of a fraction of a second changes nothing, a real change does
    func moved(_ s: Double, edit: (inout CapacityWidgetFrame) -> Void) -> Int { var g = first; edit(&g); _ = s; return CapacityWidgetWriter.digest(g) }
    let base = CapacityWidgetWriter.digest(first)
    var wobbleOK = true
    for w in [-0.3, 0.3, 0.45] {
        let d = moved(w) { g in
            g.changes = g.changes.map { var c = $0; c.at = c.at.addingTimeInterval(w); return c }
            g.renewals = g.renewals.map { var r = $0; r.at = r.at.addingTimeInterval(w); return r }
            g.shortFrom = g.shortFrom.map { $0.addingTimeInterval(w * 100) }
        }
        if d != base { wobbleOK = false }
    }
    check(wobbleOK && first.changes.first.map { Int($0.at.timeIntervalSince1970) % 3600 == 0 } == true, "a reset's time wobbling by under half a second (a whole hour, both sides) is the same digest")
    let dLater = moved(0) { g in g.changes[0].at = g.changes[0].at.addingTimeInterval(120) }
    let dMore = moved(0) { g in g.total += 5 }
    let dPrice = moved(0) { g in g.spend?.unpriced = 3 }
    let dEst = moved(0) { g in g.renewals[0].estimated.toggle() }
    check(dLater != base && dMore != base && dPrice != base && dEst != base, "a reset two minutes later, five percent more, a plan without a price or an estimated day is another digest")
    var near = first; near.cover = .short; near.shortFrom = D(2026, 12, 12, 8, 14)
    var near2 = near; near2.shortFrom = D(2026, 12, 12, 8, 17)
    var far = near; far.shortFrom = D(2026, 12, 12, 9, 40)
    check(CapacityWidgetWriter.digest(near) == CapacityWidgetWriter.digest(near2) && CapacityWidgetWriter.digest(near) != CapacityWidgetWriter.digest(far), "the moment of 'short' counts to a quarter of an hour")

    // 11. the signature leaves out what capacity doesn't read, and the history to what it uses
    let ins = sketch(), p0 = sketchPrefs()
    func sig(_ i: [Capacity.ProfileInput], _ p: CapacityPrefs = p0, blur: Bool = true) -> Int { CapacityWidgetWriter.signature(CapacityWidgetWriter.trimmed(i, now: now), prefs: p, blur: blur, calendar: utc, locale: gb) }
    var other = ins
    var st = other[0].status!; st.nextTry = H(2); st.fiveHour = 61; st.fiveHourResets = H(3); st.renewNote = "x"; st.problem = "slow"; st.renewing = true
    other[0].status = st
    check(sig(other) == sig(ins), "a next try, the 5-hour limit and a note are no change to the signature")
    var changed = ins; var st2 = changed[0].status!; st2.weekly = 80; changed[0].status = st2
    var renamed = ins; renamed[1].name = "Main 2"
    var bl = p0; bl.update(key(work)) { $0.price = 250 }
    var blLast = p0; blLast.update(key(test)) { $0.price = 25 }
    var onlyMenu = p0; onlyMenu.menuBarBelow = 50; onlyMenu.placement = .off; onlyMenu.launcherBlock = false
    check(sig(changed) != sig(ins) && sig(renamed) != sig(ins) && sig(ins, bl) != sig(ins) && sig(ins, blLast) != sig(ins) && sig(ins, blur: false) != sig(ins), "the weekly number, a name, a price and Show emails change it")
    check(sig(ins, onlyMenu) == sig(ins), "where the card sits, the launcher block and the menu bar item are no change to it")
    var longHistory = ins; longHistory[2].history = [snap(-24 * 20, 10, resets: H(15)), snap(-24 * 12, 20, resets: H(15)), snap(-5, 30, resets: H(15))]
    let trimmed = CapacityWidgetWriter.trimmed(longHistory, now: now)[2].history
    check(trimmed.count == 1 && trimmed[0].at == H(-5), "readings older than eight days aren't handed to the model")
    var allOld = ins; allOld[2].history = [snap(-24 * 20, 10, resets: H(15)), snap(-24 * 12, 20, resets: H(15))]
    check(CapacityWidgetWriter.trimmed(allOld, now: now)[2].history.map(\.at) == [H(-24 * 12)], "when every reading is older, the newest is kept (a week's end is told from it)")
    check(CapacityWidgetFile.decode(frames(longHistory).encoded()!) == .file(frames(longHistory)), "(the file made from a long history reads back)")

    // 4. the pace turns old: a frame at that moment says no pace and no 'covered'
    let turn = now.addingTimeInterval(86400 + 1)
    let turned = f.frame(at: turn.addingTimeInterval(1))!
    check(f.frames.contains { $0.at == turn } && first.paceWeek != nil && turned.paceWeek == nil && turned.cover == .unknown && turned.verdict(now: turn, calendar: utc, locale: gb) == nil
          && turned.paceWhy?.contains("more than a day old") == true, "a frame for the moment the pace turns old: no pace, nothing 'covered' (\(turned.paceWhy ?? "-"))")

    // 5. an old reading says so in words (medium and small), and in what is spoken
    check(first.staleWords(now: now) == nil && first.staleWords(now: now.addingTimeInterval(5 * 3600)) == "read 5 h ago"
          && first.spoken(now: now.addingTimeInterval(5 * 3600), calendar: utc, locale: gb).contains("read 5 h ago") && !first.spoken(now: now, calendar: utc, locale: gb).contains("old"),
          "an old reading: 'read 5 h ago' (not said while it is fresh), also in the spoken text")

    // 7. the month: an estimated day and a plan with no price, in the launcher block's words
    // (a plan of a size nobody knows has no list price; every plan of a known size has one)
    let unpriced = sketchPrefs()
    let sevenPlan = [prof("p-seven", "Seven", account: id(13), plan: plan("Max", tier: "default_claude_max_7x", start: D(2026, 11, 22, 12)), status: status(10, resets: H(40), read: read))]
    let mu = Capacity.model(sketch() + sevenPlan, prefs: unpriced, now: now, calendar: utc)
    let cardU = CapacityCardBuilder.value(mu, prefs: unpriced, calendar: utc, locale: gb, hides: { _ in false })
    let launcher = CapacityLauncherBuilder.value(mu, card: cardU, calendar: utc, locale: gb, hides: { _ in false })
    let fu = frames(sketch() + sevenPlan, unpriced).frames[0]
    check(fu.spend?.unpriced == 1 && said(launcher.month).contains("1 not priced") && fu.spendShort(now: now, calendar: utc, locale: gb)?.contains(" · 1 not priced · ") == true
          && fu.spendWords(calendar: utc, locale: gb)?.hasSuffix(" · 1 not priced") == true, "a plan with no price: '1 not priced', as the launcher block says it (\(fu.spendShort(now: now, calendar: utc, locale: gb) ?? "-"))")
    check(said(launcher.month).hasSuffix(" est.") && first.renewals.first?.estimated == true && first.spendShort(now: now, calendar: utc, locale: gb)?.hasSuffix("next pay Tue 15 est.") == true,
          "an estimated renewal day says 'est.', as the launcher block does (\(first.spendShort(now: now, calendar: utc, locale: gb) ?? "-"))")
    var typed = sketchPrefs(); typed.update(key(test)) { $0.renewal = D(2026, 12, 15, 8) }
    let ft = frames(sketch(), typed).frames[0]
    check(ft.renewals.first?.estimated == false && ft.spendShort(now: now, calendar: utc, locale: gb)?.hasSuffix("next pay Tue 15") == true, "a typed renewal day says no 'est.'")
    check(first.renewals.allSatisfy { $0.name != "Side" }, "a cancelled plan is no renewal")

    // the writer, again
    let wf = URL(fileURLWithPath: home + "/capwidget-out2")
    try? fm.removeItem(at: wf)
    let suite = "capwidget.check2"
    let ud = UserDefaults(suiteName: suite)!; ud.removePersistentDomain(forName: suite)
    var gathered = sketch(), clk = now, blurNow = true, asked = 0
    let w = CapacityWidgetWriter(folder: wf, defaults: ud, gather: { gathered }, blur: { blurNow }, clock: { clk }, calendar: utc, locale: gb, ask: { asked += 1 }, background: false, minGap: 0, askGap: 300)
    let url = CapacityWidgetWriter.url(in: wf), pub = PublicSummaries.folder(in: wf)
    // (an earlier version kept the file beside the profiles file, where it may still hold addresses)
    let earlier = wf.appendingPathComponent("capacity.json")
    try? fm.createDirectory(at: wf, withIntermediateDirectories: true); try? Data(ann.utf8).write(to: earlier)
    w.start()
    let f0 = CapacityWidgetFeed.load(from: pub)?.frames.first
    // 14. the file is the owner's alone, and no temporary file is left
    let attrs = try? fm.attributesOfItem(atPath: url.path)
    check(w.writes == 1 && (attrs?[.posixPermissions] as? Int) == 0o600 && ((try? fm.contentsOfDirectory(atPath: pub.path)) ?? []) == ["capacity.json"], "the file is written 0600 and nothing else is left in the folder")
    check((try? fm.contentsOfDirectory(atPath: wf.path)) == [PublicSummaries.folderName] && ((try? fm.attributesOfItem(atPath: pub.path))?[.posixPermissions] as? Int) == 0o700,
          "…which is the widget's own, 0700; the file an earlier version kept outside it is gone")
    // 4. made again once an hour whatever changed (and after a wake), the digest deciding about a redraw
    clk = now.addingTimeInterval(1800); w.beat()
    check(w.writes == 1, "nothing changed, half an hour on: no rewrite")
    clk = now.addingTimeInterval(3660); w.beat()
    let again = CapacityWidgetFeed.load(from: pub)
    check(w.writes == 2 && asked == 1 && again?.written == clk && again?.frames.first?.at == clk, "an hour on with nothing changed: the file is made again for the new moment, no redraw asked for (\(w.writes) writes, \(asked) asks; changes \(String(describing: f0?.changes.prefix(3).map(\.amount))) / \(String(describing: again?.frames.first?.changes.prefix(3).map(\.amount))); total \(f0?.total ?? -1) / \(again?.frames.first?.total ?? -1); pace \(String(describing: f0?.paceWeek)) / \(String(describing: again?.frames.first?.paceWeek)); renewals \(f0?.renewals == again?.frames.first?.renewals); spend \(f0?.spend == again?.frames.first?.spend); cells \(f0?.cells == again?.frames.first?.cells))")
    clk = now.addingTimeInterval(3700); w.wake()
    check(w.writes == 3 && asked == 1, "after a wake the file is made again (\(w.writes) writes, \(asked) asks)")
    // 8. Show emails turned off while the file was being made: a file with the old setting is never written
    var named = sketch(); named[0] = prof("p-work", ann, account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(92, resets: workReset, read: read, credits: 12),
                                          history: [snap(-130, 0, resets: workReset), snap(0, 92, resets: workReset)])
    gathered = named; blurNow = false; clk = now.addingTimeInterval(3800); w.privacyChanged()
    check(((try? String(contentsOf: url, encoding: .utf8)) ?? "").contains(ann), "Show emails on: the address is in the file")
    var flipped = false
    let w8 = CapacityWidgetWriter(folder: wf, defaults: ud, gather: { if !flipped { flipped = true; blurNow = true }; return named }, blur: { blurNow }, clock: { clk }, calendar: utc, locale: gb,
                                  ask: { asked += 1 }, background: false, minGap: 0, askGap: 300)
    blurNow = false; flipped = false; clk = now.addingTimeInterval(3900)
    w8.privacyChanged()
    let after = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    check(w8.runs == 2 && w8.writes == 1 && !after.contains("ann@") && !after.contains("example.com"), "the setting flipped to hidden during a run: that run wrote nothing, the next one wrote a file without the address (\(w8.runs) runs, \(w8.writes) writes)")
    // 2. a forced redraw is asked for though the digest is the same (a hidden name nowhere in what is drawn)
    let quiet = [prof("p-q", ann, account: work, plan: plan("Pro", tier: "default_claude_ai", type: "individual", billing: "none", start: D(2026, 9, 15, 8)), status: status(0, resets: H(40), read: read))]
    blurNow = true; gathered = quiet; var asked2 = 0
    let w2 = CapacityWidgetWriter(folder: wf, defaults: ud, gather: { gathered }, blur: { blurNow }, clock: { clk }, calendar: utc, locale: gb, ask: { asked2 += 1 }, background: false, minGap: 0, askGap: 300)
    w2.start()
    let dHidden = CapacityWidgetWriter.digest(frames(quiet, CapacityPrefs(), blur: true).frames[0]), dShown = CapacityWidgetWriter.digest(frames(quiet, CapacityPrefs(), blur: false).frames[0])
    blurNow = false; clk = now.addingTimeInterval(3910); w2.privacyChanged()
    check(dHidden == dShown && w2.writes == 2 && asked2 == 2, "an address-named full account with no payment: the digest is the same, the forced redraw is still asked for (\(asked2) asks)")
    // 9. a file that can't be written while addresses are hidden: the old one is taken away
    blurNow = true; clk = now.addingTimeInterval(7600)
    try? fm.removeItem(at: url); try? fm.createDirectory(at: url.appendingPathComponent("blocks"), withIntermediateDirectories: true)   // (a folder where the file goes: the rename fails)
    try? Data(ann.utf8).write(to: earlier)
    gathered = named; w2.privacyChanged()
    check(CapacityWidgetFeed.load(from: pub) == nil && !fm.fileExists(atPath: earlier.path) && w2.writes == 2, "the file can't be written while addresses are hidden: the widget has none to read, and none is left where an earlier version kept it (\(w2.writes))")
    check(fm.fileExists(atPath: url.appendingPathComponent("blocks").path), "…the folder that is in its place isn't cl_audit's to take away")
    blurNow = false; clk = now.addingTimeInterval(7700); w2.privacyChanged()
    check(fm.fileExists(atPath: url.appendingPathComponent("blocks").path) && w2.writes == 2, "...and with addresses shown the old file stays (no removal)")
    try? fm.removeItem(at: url)
    CapacityWidgetWriter.removeFile(in: wf)
    ud.removePersistentDomain(forName: suite); try? fm.removeItem(at: wf)

    // 10. no agent: the app takes the file away itself, and asks for the redraw
    let af = URL(fileURLWithPath: home + "/capwidget-app")
    try? fm.removeItem(at: af); try? fm.createDirectory(at: PublicSummaries.folder(in: af), withIntermediateDirectories: true)
    try? Data("{}".utf8).write(to: CapacityWidgetWriter.url(in: af))
    var reloads = 0
    CapacityWidgetWriter.hideWithoutAgent(hidden: false, agentRuns: false, folder: af) { reloads += 1 }
    CapacityWidgetWriter.hideWithoutAgent(hidden: true, agentRuns: true, folder: af) { reloads += 1 }
    check(fm.fileExists(atPath: CapacityWidgetWriter.url(in: af).path) && reloads == 0, "addresses shown, or an agent running: the app leaves the file (the agent makes it again)")
    CapacityWidgetWriter.hideWithoutAgent(hidden: true, agentRuns: false, folder: af) { reloads += 1 }
    CapacityWidgetWriter.hideWithoutAgent(hidden: true, agentRuns: false, folder: af) { reloads += 1 }
    check(!fm.fileExists(atPath: CapacityWidgetWriter.url(in: af).path) && reloads == 1, "addresses hidden with no agent: the file is removed and the redraw asked for, once")
    // (an earlier version's file likewise: plain files only)
    let old = af.appendingPathComponent("capacity.json"), elsewhere = af.appendingPathComponent("elsewhere")
    try? Data("{}".utf8).write(to: old)
    CapacityWidgetWriter.hideWithoutAgent(hidden: true, agentRuns: false, folder: af) { reloads += 1 }
    check(!fm.fileExists(atPath: old.path) && reloads == 2, "…an earlier version's file too")
    try? Data("{}".utf8).write(to: elsewhere); try? fm.createSymbolicLink(at: old, withDestinationURL: elsewhere)
    CapacityWidgetWriter.hideWithoutAgent(hidden: true, agentRuns: false, folder: af) { reloads += 1 }
    check((try? fm.destinationOfSymbolicLink(atPath: old.path)) != nil && fm.fileExists(atPath: elsewhere.path) && reloads == 2, "…but a link of that name is left alone")
    try? fm.removeItem(at: af)
}

// MARK: Capacity in the menu bar (Sources/CapacityBar*.swift, CapacityGathering.swift, Modules/audit_ui/CapacityBar*.swift): the item, its menu and the line

do {
    let gbL = Locale(identifier: "en_GB")
    func prefs(_ mode: Capacity.MenuBarItem = .always, below: Int = 30) -> CapacityPrefs { var p = sketchPrefs(); p.menuBar = mode; p.menuBarBelow = below; return p }
    func bar(_ ins: [Capacity.ProfileInput], _ p: CapacityPrefs, at t: Date = now, detail: Bool = false,
             hides: @escaping (String) -> Bool = { _ in false }) -> CapacityBarValue? {
        CapacityBarBuilder.value(Capacity.model(ins, prefs: p, now: t, calendar: utc), prefs: p, detail: detail, calendar: utc, locale: gbL, hides: hides)
    }
    let pro1 = plan("Pro", tier: "default_claude_ai", type: "individual", start: D(2026, 9, 15, 8))
    // (one Ultra account, the compared plan: its week left is the total, so 70% used is 30% left)
    func proAt(_ used: Double) -> [Capacity.ProfileInput] {
        [prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(used, resets: H(40), read: read))]
    }
    /// A value with its next reset at another moment (the countdown's width is checked across them).
    func withNext(_ v: CapacityBarValue, at t: Date) -> CapacityBarValue {
        var v = v; v.next = CapacityBarReset(at: t, moment: "x", amount: "+95%", back: "95%", name: "Work", nameHides: false); return v
    }

    // the sketch's five accounts: the item says the total and the first reset that brings something back, which is Work's (Lab's and Test's are full: they bring nothing)
    let q = bar(sketch(), prefs())!
    check(q.state == .quiet && q.total == "188%" && q.counted == 5 && q.full == 3 && q.accounts == 5 && q.fullWords == "3 of 5 full" && q.headline == "188% left · 3 of 5 full",
          "the item at the sketch's numbers: quiet, 188%, 3 of 5 full (\(q.state), \(q.total), \(q.headline))")
    let workBack = Capacity.model(sketch(), prefs: prefs(), now: now, calendar: utc).timeline.nextBack
    check(q.next?.name == "Work" && q.next?.moment == "Sat 09:00" && workBack?.label == "Work" && q.next?.amount == CapacityWords.change(workBack?.change ?? -1)
          && q.next?.back == CapacityWords.percent(workBack?.change ?? -1) && q.next?.at == workBack?.at,
          "...the next reset is the timeline's own first that brings something back: Work's, Sat 09:00 \(q.next?.amount ?? "-")")
    check(q.after?.name == "Main" && (q.after?.at ?? .distantPast) > (q.next?.at ?? .distantFuture),
          "...and the one after it is Main's, later (\(q.after?.name ?? "-"))")
    let everyReset = CapacityBarBuilder.resets(Capacity.model(sketch(), prefs: prefs(), now: now, calendar: utc), calendar: utc, locale: gbL, hides: { _ in false })
    check(!everyReset.contains { $0.name == "Lab" || $0.name == "Test" } && everyReset.allSatisfy { $0.at > now } && everyReset.map(\.at) == everyReset.map(\.at).sorted(),
          "a full account's reset (Lab's before Work's, Test's) brings nothing and is skipped; the rest are in order (\(everyReset.map(\.name)))")
    check(near(q.fill, 188.0 / 310.0, 0.001) && near(q.tick, 100.0 / 310.0, 0.001), "the gauge is what is left of everything with all accounts full, a tick at one Ultra week (\(q.fill), \(q.tick ?? -1))")
    check(q.unit == "an Ultra week" && CapacityBarBuilder.value(Capacity.model([], prefs: prefs(), now: now, calendar: utc), prefs: prefs(), calendar: utc, locale: gbL) == nil,
          "the unit is the compared plan's week, and no profile at all is no value (nothing to draw)")

    // the three settings: Always, Only when little is left, Off (the item, and the line in the profiles' menus, which follows it)
    let lit = bar(sketch(), prefs(below: 200))!, full = bar(sketch().map { i in prof(i.id, i.name, account: i.seat?.account, plan: i.plan, status: status(0, resets: H(40), read: read)) }, prefs())!
    let noPlan = bar([prof("a", "A", account: work, plan: nil, status: nil)], prefs())!
    // (no reading yet and signed out keep the dash; no plan and plans ended say nothing in the bar at all)
    let noRead = bar([prof("a", "A", account: work, plan: pro1, status: nil)], prefs())!
    let signedOutV = bar([prof("a", "A", account: work, plan: pro1, status: status(10, resets: H(30), read: read, state: "expired"))], prefs())!
    let endedV = bar([prof("a", "A", account: work, plan: plan("Max", tier: max5, start: D(2026, 7, 18, 9)), status: status(nil, resets: nil, read: read, state: "noPlan"))], prefs())!
    check(lit.state == .lit && full.state == .allFull && noPlan.state == .nothing && q.state == .quiet && noRead.state == .nothing, "the states: quiet, lit, all full, nothing countable")
    func shownBy(_ m: Capacity.MenuBarItem) -> [Bool] { [q, lit, full, noRead].map { CapacityBarBuilder.shown(m, $0) } }
    func lineBy(_ m: Capacity.MenuBarItem) -> [Bool] { [q, lit, full, noRead].map { CapacityBarBuilder.lineShown(m, $0) } }
    check(shownBy(.always) == [true, true, true, true] && shownBy(.whenLow) == [false, true, false, false] && shownBy(.off) == [false, false, false, false],
          "Always: up in every state; Only when little is left: up only while lit; Off: never (\(shownBy(.always)) \(shownBy(.whenLow)) \(shownBy(.off)))")
    check(lineBy(.always) == [true, true, true, false] && lineBy(.whenLow) == [true, true, true, false] && lineBy(.off) == [false, false, false, false]
          && !CapacityBarBuilder.shown(.always, nil) && !CapacityBarBuilder.lineShown(.always, nil),
          "the line in a profile's menu is there for Always and for Only when little is left, not for Off or with no number (\(lineBy(.always)) \(lineBy(.whenLow)) \(lineBy(.off)))")
    check(noPlan.silent && !CapacityBarBuilder.shown(.always, noPlan) && !noRead.silent && !signedOutV.silent && signedOutV.message == "Signed out"
          && CapacityBarBuilder.shown(.always, signedOutV) && endedV.silent == CapacityBarBuilder.silentReasons.contains(endedV.message),
          "no account with a plan: the item is not up at all; no reading yet and signed out keep the dash (\(noPlan.message) / \(noRead.message) / \(signedOutV.message) / \(endedV.message))")
    // it works at once, from the app's own preferences domain, as the writer reads it
    do {
        let suite = "capbar.check.\(getpid())", ud = UserDefaults(suiteName: suite)!; ud.removePersistentDomain(forName: suite)
        let g = CapacityGathering()
        g.publish(CapacityWidgetBuilder.models(sketch(), prefs: prefs(), now: now, calendar: utc))
        let item = CapacityBarItem(gathering: g, defaults: ud, calendar: utc, locale: gbL, hides: { _ in false })
        func lineUp(_ i: CapacityBarItem) -> Bool { let p = i.present(now: now); return CapacityBarBuilder.lineShown(p.mode, p.value) }
        check(item.mode == .always && item.present(now: now).shown && item.present(now: now).value?.state == .quiet, "no choice saved: Always, up (the default)")
        var p = prefs(.whenLow, below: 30); CapacityPrefsStore.save(p, to: ud)
        check(item.mode == .whenLow && !item.present(now: now).shown, "Only when little is left, saved: taken at once, no restart; not lit, so out of sight")
        p.menuBarBelow = 200; CapacityPrefsStore.save(p, to: ud)
        check(item.present(now: now).shown && item.present(now: now).value?.state == .lit, "...and the level moved above the total: lit, up (\(item.present(now: now).value?.state ?? .nothing))")
        p.menuBar = .off; CapacityPrefsStore.save(p, to: ud)
        check(item.mode == .off && !item.present(now: now).shown && !lineUp(item), "Off, saved: no item and no line")
        p.menuBar = .always; CapacityPrefsStore.save(p, to: ud)
        check(item.present(now: now).shown && lineUp(item), "Always again: the item and the line are back")
        ud.removePersistentDomain(forName: suite)
    }

    // lit and unlit around the level: what is shown is what is compared ("30%" is never "below 30%")
    check(bar(proAt(70), prefs(below: 30))!.state == .quiet && bar(proAt(70), prefs(below: 31))!.state == .lit && bar(proAt(70), prefs(below: 30))!.total == "30%",
          "30% left: not lit at 30, lit at 31")
    check(bar(proAt(70.4), prefs(below: 30))!.state == .quiet && bar(proAt(70.4), prefs(below: 30))!.total == "30%" && bar(proAt(70.6), prefs(below: 30))!.state == .lit
          && bar(proAt(71.4), prefs(below: 30))!.state == .lit, "29.6% reads 30%, which is not below 30; 29.4% reads 29%, which is")
    check(bar(proAt(98.6), prefs(below: 1))!.state == .quiet && bar(proAt(98.6), prefs(below: 2))!.state == .lit && bar(proAt(99.6), prefs(below: 1))!.state == .lit,
          "the lowest level (1): 1% left is not below 1 (lit from level 2), and under 1% left ('\(bar(proAt(99.6), prefs())!.total)') is")
    check(bar(proAt(100), prefs(below: 30))!.state == .lit && bar(proAt(100), prefs(below: 30))!.total == "0%", "nothing left (0%) is lit")
    check(bar(proAt(0), prefs(below: 999))!.state == .allFull, "everything full is never lit, whatever the level")

    // all full: the total, and nothing to count down to
    check(full.total == "310%" && full.next == nil && full.after == nil && full.fullWords == "all 5 full" && full.headline == "310% · all 5 full"
          && full.upcoming(now: now).isEmpty, "all full: the total and the count only, no next reset (\(full.headline))")
    check(full.drawn(now: now).tail == nil && full.drawn(now: now).amount == nil && full.spoken(now: now).hasSuffix("Every account is full: no reset brings anything back."),
          "all full: nothing after the total in the bar, and the sentence says why (\(full.spoken(now: now)))")

    // nothing countable: no number made up; the card's words say why
    check(noPlan.total == "–" && noPlan.counted == 0 && noPlan.next == nil && noPlan.message == "No account with a plan" && noPlan.fill == 0 && noPlan.tick == nil
          && noPlan.spoken(now: now) == "Capacity: No account with a plan." && noPlan.headline == "No account with a plan",
          "nothing countable: a dash, no gauge, the card's words (\(noPlan.spoken(now: now)))")
    check(noRead.state == .nothing && noRead.message == "No reading yet" && !noRead.spoken(now: now).contains("%"), "no reading yet: the same quiet state, no percent said (\(noRead.spoken(now: now)))")

    // time passes without a new reading: the countdown, a reset that passed, a reading that turned old
    let l = bar(sketch(), prefs(below: 200))!, workAt = l.next!.at
    check(l.drawn(now: now).tail == "in 1 d 6 h" && l.drawn(now: now).amount == l.next?.amount && q.drawn(now: now).tail == "Sat 09:00" && q.drawn(now: now).amount == q.next?.amount,
          "lit counts down (in 1 d 6 h +n%), quiet says the moment (Sat 09:00 +n%) (\(l.drawn(now: now).tail ?? "-"), \(q.drawn(now: now).tail ?? "-"))")
    check(l.drawn(now: now.addingTimeInterval(10)) == l.drawn(now: now) && q.drawn(now: now.addingTimeInterval(3000)) == q.drawn(now: now)
          && l.drawn(now: now.addingTimeInterval(61)) != l.drawn(now: now) && l.drawn(now: now.addingTimeInterval(3600)).tail == "in 1 d 5 h",
          "the picture changes only when its words do: not in ten seconds, a minute when lit, never for a quiet one")
    check(l.upcoming(now: workAt.addingTimeInterval(60)).first?.name == "Main" && l.drawn(now: workAt.addingTimeInterval(60)).tail?.hasPrefix("in ") == true
          && l.drawn(now: workAt.addingTimeInterval(60)).amount == l.after?.amount && q.drawn(now: workAt.addingTimeInterval(60)).tail == q.after?.moment,
          "a reset that has passed is dropped at once (no new reading): the next one is counted down to, not 'in 0 min'")
    check(l.upcoming(now: l.after!.at.addingTimeInterval(60)).isEmpty && l.drawn(now: l.after!.at.addingTimeInterval(60)).tail == nil
          && l.drawn(now: l.after!.at.addingTimeInterval(60)).total == l.total, "both passed: the total alone, until the next model arrives")
    check(CapacityBarWords.countdown(now.addingTimeInterval(42 * 60), now: now) == "42 min" && CapacityBarWords.countdown(now.addingTimeInterval(30 * 3600), now: now) == "1 d 6 h"
          && CapacityBarWords.countdown(now.addingTimeInterval(5 * 3600 + 9 * 60), now: now) == "5 h 09 min" && CapacityBarWords.countdown(now.addingTimeInterval(10 * 86400), now: now) == "10 days"
          && CapacityBarWords.countdown(now, now: now) == "0 min" && CapacityBarWords.countdown(now.addingTimeInterval(-90), now: now) == "0 min",
          "the countdown's words: 42 min, 5 h 09 min, 1 d 6 h, 10 days; never negative")
    check(CapacityBarWords.spokenCountdown(now.addingTimeInterval(30 * 3600), now: now) == "1 day 6 hours" && CapacityBarWords.spokenCountdown(now.addingTimeInterval(5 * 3600 + 540), now: now) == "5 hours 9 minutes"
          && CapacityBarWords.spokenCountdown(now.addingTimeInterval(60), now: now) == "1 minute", "...and said aloud: 1 day 6 hours, 5 hours 9 minutes, 1 minute")
    let secondsAhead: [TimeInterval] = [18_540, 18_480, 21_540, 7_800, 10_860]     // 5 h 09, 5 h 08, 5 h 59, 2 h 10, 3 h 01
    let widths: [CGFloat] = secondsAhead.map { (s: TimeInterval) -> CGFloat in CapacityBarGlyph.width(withNext(l, at: now.addingTimeInterval(s)), now: now) }
    check(Set(widths).count == 1, "the width does not move as the minutes go (monospaced digits, minutes in two figures): \(widths)")
    var old = bar(sketch(), prefs())!; old.oldestRead = now.addingTimeInterval(-40 * 60)
    check(old.old && old.drawn(now: now).old && old.spoken(now: now).contains("oldest reading") && !q.old && !q.drawn(now: now).old, "an old reading is said, in the bar's picture and the words")

    // Show emails off: no address anywhere in what the bar says; the menu's names are the stand-ins the profiles' menus use
    let ann = "ann@example.com"
    let named = sketch().map { i in i.name == "Work" ? prof(i.id, ann, account: work, plan: i.plan, status: status(92, resets: workReset, read: read)) : i }
    let hidden = bar(named, prefs(below: 200), detail: true, hides: { $0.contains("@") })!, shownNames = bar(named, prefs(below: 200), detail: true)!
    check(hidden.next?.name == ann && hidden.next?.nameHides == true && shownNames.next?.nameHides == false, "the app's word on whether a name is an address travels with the name")
    let said3 = [hidden.spoken(now: now), hidden.headline, hidden.fullWords, hidden.total, hidden.drawn(now: now).tail ?? "", hidden.drawn(now: now).amount ?? "", hidden.chart?.summary ?? ""]
        + hidden.upcoming(now: now).map { $0.moment + $0.amount + $0.back }
    check(said3.allSatisfy { !$0.contains("ann") && !$0.contains("example") && !$0.contains("@") },
          "hidden addresses: not one word of the bar, its tooltip, its spoken sentence or the menu's summary holds the address (\(said3.joined(separator: " | ")))")
    check(shownNames.spoken(now: now) == hidden.spoken(now: now) && shownNames.drawn(now: now) == hidden.drawn(now: now),
          "...and the bar and its sentence carry no account name at all: the same with Show emails on or off")

    // the order of the icons: the Capacity item after every profile's, however they are put up again; the profiles' own order is never touched
    let profs = ["main", "work", "new"]
    check(MenuBarOrder.sequence(profiles: profs, capacity: true) == profs + [CapacityBarItem.id] && MenuBarOrder.sequence(profiles: profs, capacity: false) == profs
          && MenuBarOrder.sequence(profiles: [], capacity: true) == [CapacityBarItem.id], "the item is the last of the sequence, alone with no profile icon, and not there with it Off")
    let rounds = MenuBarOrder.plan(MenuBarOrder.sequence(profiles: profs, capacity: true), round: 4)
    check(rounds.map(\.id) == [CapacityBarItem.id, "new", "work", "main"] && rounds.map(\.name).first == "cl_audit 4.03 ~capacity",
          "put up again: made from the last (the item first, since new icons go leftmost), it ends right of every profile's (\(rounds.map(\.name)))")
    check(MenuBarOrder.plan(MenuBarOrder.sequence(profiles: profs, capacity: true), round: 4, rightmost: true).map(\.id) == ["main", "work", "new", CapacityBarItem.id],
          "...and the other way round on a Mac that puts new icons rightmost")
    check(MenuBarOrder.needsRound(before: profs, now: MenuBarOrder.sequence(profiles: profs, capacity: true))
          && !MenuBarOrder.needsRound(before: MenuBarOrder.sequence(profiles: profs, capacity: true), now: profs)
          && !MenuBarOrder.needsRound(before: MenuBarOrder.sequence(profiles: profs, capacity: true), now: MenuBarOrder.sequence(profiles: profs, capacity: true)),
          "the item switched on puts the icons up again once, so it lands after them; switched off, nothing is put up again")
    typealias At = MenuBarOrder.Place
    let seq = MenuBarOrder.sequence(profiles: profs, capacity: true)
    check(MenuBarOrder.outOfOrder(seq, places: ["main": At(screen: 0, minX: 700), "work": At(screen: 0, minX: 740), "new": At(screen: 0, minX: 790), CapacityBarItem.id: At(screen: 0, minX: 600)])
          && !MenuBarOrder.outOfOrder(seq, places: ["main": At(screen: 0, minX: 700), "work": At(screen: 0, minX: 740), "new": At(screen: 0, minX: 790), CapacityBarItem.id: At(screen: 0, minX: 840)]),
          "the item left of a profile's icon is out of order; right of them it is not")
    check(CapacityBarItem.id.contains { !"abcdefghijklmnopqrstuvwxyz0123456789-".contains($0) }, "the item's id can never be a profile's (a profile's is lower-case letters, digits and '-')")
    check(MenuBarOrder.staleKeys(["NSStatusItem Preferred Position cl_audit 3.00 ~capacity", "NSStatusItem Preferred Position cl_audit 4.00 ~capacity"], keep: ["cl_audit 4.00 ~capacity"])
          == ["NSStatusItem Preferred Position cl_audit 3.00 ~capacity"], "older rounds' keys of the item are cleaned up like a profile's")

    // one gathering for the widget and the item: the model in force at the item's own moment
    do {
        let g = CapacityGathering(), ms = CapacityWidgetBuilder.models(sketch(), prefs: prefs(), now: now, calendar: utc)
        var told = 0; g.onMade = { told += 1 }
        check(g.model(at: now) == nil && g.made == nil, "before the first run there is no model")
        g.publish(ms)
        check(told == 1 && g.model(at: now)?.at == now && g.model(at: now.addingTimeInterval(-3600))?.at == now && g.model(at: labReset.addingTimeInterval(5))?.at == labReset.addingTimeInterval(1),
              "published once, told once; the model in force at a moment is the newest made at or before it (a clock set back: the first)")
        check(g.model(at: workReset.addingTimeInterval(5)).flatMap { CapacityBarBuilder.value($0, prefs: prefs(), calendar: utc, locale: gbL) }?.next?.name == "Main"
              && g.model(at: D(2027, 3, 1))?.at == ms.last?.at, "after Work's reset the model made for that moment says Main's is next, and after the last the last")
    }

    // M1: lit needs both the level of the compared plan's week and the same share of the person's own ceiling, so one Pro account (a full
    // Pro week is 10% beside an Ultra comparison) is not lit all week
    func single(_ name: String, tier: String, type: String = "claude_max", used: Double) -> [Capacity.ProfileInput] {
        [prof("a", "A", account: work, plan: plan(name, tier: tier, type: type, start: D(2026, 9, 15, 8)), status: status(used, resets: H(40), read: read))]
    }
    func levelOf(_ ins: [Capacity.ProfileInput], _ level: Int = 30) -> (state: CapacityBarValue.State, total: String) { let v = bar(ins, prefs(below: level))!; return (v.state, v.total) }
    // one Pro: ceiling 10%; 90% of its week used leaves 1%: lit; 50% used leaves 5%, which is under 30 but not under 30% of its ceiling: quiet
    check(levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 50)).state == .quiet && levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 50)).total == "5%"
          && levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 80)).state == .lit && levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 0)).state == .allFull,
          "one Pro account (10% of an Ultra week): 5% left is quiet, 2% left is lit, a full week is never lit")
    // one Max: ceiling 50%; 25% left (half its week) is quiet, 12.5% is lit
    check(levelOf(single("Max", tier: max5, used: 50)).state == .quiet && levelOf(single("Max", tier: max5, used: 75)).state == .lit && levelOf(single("Max", tier: max5, used: 75)).total == "13%",
          "one Max account: half its week left is quiet, a quarter left is lit")
    // one Ultra: ceiling 100%, as it was
    check(levelOf(single("Ultra", tier: ultra, used: 70)).state == .quiet && levelOf(single("Ultra", tier: ultra, used: 71)).state == .lit && levelOf(single("Ultra", tier: ultra, used: 71)).total == "29%",
          "one Ultra account: 30% left is not below 30, 29% is")
    // the sketch's 310%: 188% left is quiet at 30; lit from a level above it; two nearly spent Ultra accounts are lit
    check(levelOf(sketch()).state == .quiet && levelOf(sketch(), 188).state == .quiet && levelOf(sketch(), 189).state == .lit
          && levelOf([prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(95, resets: H(40), read: read)),
                  prof("b", "B", account: main, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(95, resets: H(50), read: read))]).state == .lit,
          "the sketch's 310%: quiet at 188% left, lit from level 189; two Ultra accounts with 10% left are lit")
    check(levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 80), 100).state == .lit && levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 50), 100).state == .lit
          && levelOf(single("Pro", tier: "default_claude_ai", type: "individual", used: 50), 40).state == .quiet,
          "a higher level scales with the person's own ceiling too (level 100: 5% of a 10% ceiling is lit; level 40: 5% is under 40 but not under 40% of 10)")

    // F2: a week that has just reset: its reading isn't in, the model leaves it out, and the total falls by what it held; the item keeps
    // the state it had for 30 minutes at most (and invents no number)
    do {
        func acct2(_ weekHist: Bool) -> [Capacity.ProfileInput] {
            [prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: weekHist ? nil : status(0, resets: H(1), read: read),
                  history: [snap(-10, 40, resets: H(1), who: "w")]),
             prof("b", "B", account: main, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(95, resets: H(80), read: read))]
        }
        let t1 = H(2), t2 = H(2.4), t3 = H(2.6)            // (A's reset was at H(1): at t1 it is an hour old; the hold counts from the first look that sees it)
        func model(_ reset: Bool, at t: Date) -> Capacity.Model { Capacity.model(acct2(reset), prefs: prefs(below: 30), now: t, calendar: utc) }
        let before = model(false, at: now), after = model(true, at: t1)
        check(!CapacityBarBuilder.resetPending(before) && CapacityBarBuilder.resetPending(after) && after.lines.first?.weekReset == true,
              "the fixture: with A's week reset and no reading it is pending, and A is left out of the total")
        func val(_ m: Capacity.Model) -> CapacityBarValue? { CapacityBarBuilder.value(m, prefs: prefs(below: 30), calendar: utc, locale: gbL) }
        check(val(before)?.state == .quiet && val(after)?.state == .lit, "...the raw value goes from quiet (\(val(before)?.total ?? "-")) to lit (\(val(after)?.total ?? "-")) only for that")
        var hold = CapacityBarBuilder.Hold()
        let v0 = CapacityBarBuilder.settle(val(before), pending: false, hold: &hold, now: now)
        let v1 = CapacityBarBuilder.settle(val(after), pending: true, hold: &hold, now: t1)
        check(v0?.state == .quiet && v1?.state == .quiet && v1?.total == val(after)?.total && v1?.fill == val(after)?.fill,
              "kept quiet while the reading is awaited, with the model's own number (\(v1?.total ?? "-"))")
        let v2 = CapacityBarBuilder.settle(val(model(true, at: t2)), pending: true, hold: &hold, now: t1.addingTimeInterval(29 * 60))
        let v3 = CapacityBarBuilder.settle(val(model(true, at: t3)), pending: true, hold: &hold, now: t1.addingTimeInterval(31 * 60))
        check(v2?.state == .quiet && v3?.state == .lit, "...for 30 minutes at most: quiet at 29, the honest lit at 31")
        let v4 = CapacityBarBuilder.settle(val(before), pending: false, hold: &hold, now: t1.addingTimeInterval(40 * 60))
        check(v4?.state == .quiet && hold.pendingSince == nil, "a reading arrives: the model's own value again, the hold forgotten")
        var fresh = CapacityBarBuilder.Hold()
        check(CapacityBarBuilder.settle(val(after), pending: true, hold: &fresh, now: t1)?.state == .lit, "no state before it (the agent just started): the honest state at once")
        // the only account has just reset: counted none, which is the dash; the last value is kept for 30 minutes, then the dash
        let solo: (Bool) -> [Capacity.ProfileInput] = { reset in
            [prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: reset ? nil : status(40, resets: H(1), read: read), history: [snap(-10, 40, resets: H(1), who: "w")])]
        }
        let sBefore = Capacity.model(solo(false), prefs: prefs(), now: now, calendar: utc), sAfter = Capacity.model(solo(true), prefs: prefs(), now: t1, calendar: utc)
        func sv(_ m: Capacity.Model) -> CapacityBarValue? { CapacityBarBuilder.value(m, prefs: prefs(), calendar: utc, locale: gbL) }
        var h2 = CapacityBarBuilder.Hold()
        _ = CapacityBarBuilder.settle(sv(sBefore), pending: false, hold: &h2, now: now)
        let kept = CapacityBarBuilder.settle(sv(sAfter), pending: true, hold: &h2, now: t1)
        let gone = CapacityBarBuilder.settle(sv(sAfter), pending: true, hold: &h2, now: t1.addingTimeInterval(31 * 60))
        check(sv(sAfter)?.state == .nothing && kept?.state == .quiet && kept?.total == sv(sBefore)?.total && gone?.state == .nothing && gone?.message == "No reading yet",
              "the only account has reset: the value it had for 30 minutes (not a dash), then the honest 'No reading yet' (\(kept?.total ?? "-") / \(gone?.message ?? "-"))")
    }

    // F1: what the gathering keeps of a line's history is what the chart reads, and the same chart and value come of it
    do {
        let ms = CapacityWidgetBuilder.models(sketch(), prefs: prefs(), now: now, calendar: utc)
        check(ms[0].lines.contains { $0.history.count > 2 }, "the fixture: a line with more than two readings")
        let g = CapacityGathering(); g.publish(ms)
        check(g.made?.count == ms.count && g.made?.allSatisfy { $0.lines.allSatisfy { $0.history.count <= 2 } } == true, "each model the gathering keeps has at most two readings a line (\(g.made?.map { $0.lines.map(\.history.count).max() ?? 0 }.max() ?? -1))")
        let a = ms[0], b = g.made![0]
        check(CapacityCardBuilder.chart(a, unit: "an Ultra week", total: "x", calendar: utc, locale: gbL, hides: { _ in false })
              == CapacityCardBuilder.chart(b, unit: "an Ultra week", total: "x", calendar: utc, locale: gbL, hides: { _ in false })
              && CapacityBarBuilder.value(a, prefs: prefs(), detail: true, calendar: utc, locale: gbL) == CapacityBarBuilder.value(b, prefs: prefs(), detail: true, calendar: utc, locale: gbL)
              && b.lines.map { $0.history.first(where: { $0.week != nil })?.at } == a.lines.map { $0.history.first(where: { $0.week != nil })?.at }
              && b.lines.map { $0.history.last(where: { $0.week != nil })?.at } == a.lines.map { $0.history.last(where: { $0.week != nil })?.at },
              "the chart, the bar's value, and the first and newest weekly reading of each line are the same from the cut model")
    }

    // M2, F4, F5, F6: the real MenuBarItems logic with the Capacity item, over a menu bar of its own (a seam in place of NSStatusBar): no icon of
    // the person's is touched. New icons go to the left end (or the right, where a Mac does); a slot is placed by macOS only after `settle()`.
    do {
        final class FakeSlot: MenuBarSlot {
            let id: String
            var minX: CGFloat
            var placed = false
            var toggles = 0
            var isVisible = true { didSet { toggles += 1 } }
            init(_ id: String, _ x: CGFloat) { self.id = id; minX = x }
            var item: NSStatusItem? { nil }
            var place: MenuBarOrder.Place? { isVisible && placed ? MenuBarOrder.Place(screen: 0, minX: minX) : nil }
        }
        final class FakeBar: MenuBarHost {
            var live: [FakeSlot] = []
            var made: [String] = []
            var removed = 0
            var rightmost = false
            var accessory: Bool?
            func make(name: String, id: String, delegate: NSMenuDelegate) -> MenuBarSlot {
                let xs = live.map(\.minX)
                let s = FakeSlot(id, rightmost ? (xs.max() ?? 900) + 40 : (xs.min() ?? 1000) - 40)
                live.append(s); made.append(id); return s
            }
            func remove(_ slot: MenuBarSlot) { live.removeAll { $0 === slot }; removed += 1 }
            func setAccessory(_ on: Bool) { accessory = on }
            func settle() { live.forEach { $0.placed = true } }
            func slot(_ id: String) -> FakeSlot? { live.first { $0.id == id } }
            var leftToRight: [String] { live.sorted { $0.minX < $1.minX }.map(\.id) }
        }
        final class Rig {
            let suite: String, capSuite: String, ud: UserDefaults, capUD: UserDefaults
            let bar = FakeBar(), gathering = CapacityGathering()
            var profileCalls = 0
            var items: MenuBarItems!, cap: CapacityBarItem!
            init(_ name: String, mode: Capacity.MenuBarItem, level: Int = 30, model: Bool, restartOf old: Rig? = nil) {
                suite = "capbar.rig.\(name).\(getpid())"; capSuite = suite + ".cap"
                ud = UserDefaults(suiteName: suite)!; capUD = UserDefaults(suiteName: capSuite)!
                if old == nil { ud.removePersistentDomain(forName: suite) }
                capUD.removePersistentDomain(forName: capSuite)
                var p = CapacityPrefs(); p.menuBar = mode; p.menuBarBelow = level; CapacityPrefsStore.save(p, to: capUD)
                if model { gathering.publish(CapacityWidgetBuilder.models(sketch(), prefs: p, now: now, calendar: utc)) }
                make()
            }
            func make() {
                cap = CapacityBarItem(gathering: gathering, defaults: capUD, calendar: utc, locale: Locale(identifier: "en_GB"), hides: { _ in false })
                items = MenuBarItems(profiles: { [unowned self] in profileCalls += 1; return [] }, refresh: { _ in }, host: bar, defaults: ud)
                items.capacity = cap
            }
            func save(_ f: (inout CapacityPrefs) -> Void) { var p = CapacityPrefsStore.load(capUD); f(&p); CapacityPrefsStore.save(p, to: capUD) }
            var rounds: Int { MenuBarOrder.round(ud) }
            func done() { ud.removePersistentDomain(forName: suite); capUD.removePersistentDomain(forName: capSuite) }
        }
        let t0 = now

        // one profile icon, Always, no model yet (the agent has just started): the item is made visible, with the empty gauge; no round, ever
        do {
            let r = Rig("one", mode: .always, model: false)
            r.items.arrange(["p1"], now: t0)
            let cap = r.bar.slot(CapacityBarItem.id)
            check(r.bar.made == [CapacityBarItem.id, "p1"] && cap?.isVisible == true && r.bar.leftToRight == ["p1", CapacityBarItem.id] && r.rounds == 0 && r.bar.accessory == true,
                  "update with one profile icon (Always, no model yet): the item is made, visible, after the icon (\(r.bar.leftToRight)), no round")
            let reading = r.cap.present(now: t0)
            check(reading.value?.message == "Reading usage" && reading.value?.spoken(now: t0) == "Capacity: Reading usage." && reading.shown && reading.value?.state == .nothing,
                  "...saying 'Reading usage' (the tooltip and the spoken sentence) until the first model")
            r.bar.settle(); r.items.arrange(["p1"], now: t0.addingTimeInterval(30)); r.items.arrange(["p1"], now: t0.addingTimeInterval(60))
            r.gathering.publish(CapacityWidgetBuilder.models(sketch(), prefs: CapacityPrefs(), now: now, calendar: utc))
            r.items.capacityChanged(now: t0.addingTimeInterval(61))
            check(r.rounds == 0 && r.bar.removed == 0 && r.bar.made.count == 2 && cap?.isVisible == true && cap?.toggles == 0 && r.profileCalls == 0,
                  "...looks and a new model after it: still no round, nothing made or removed again, the item not toggled, no profile read for the model (\(r.rounds) rounds, \(r.bar.removed) removed, \(r.profileCalls) profile calls)")
            r.done()
        }
        // three profile icons
        var threeRounds = 0
        do {
            let r = Rig("three", mode: .always, model: true)
            r.items.arrange(["p1", "p2", "p3"], now: t0)
            check(r.bar.made == [CapacityBarItem.id, "p3", "p2", "p1"] && r.bar.leftToRight == ["p1", "p2", "p3", CapacityBarItem.id] && r.rounds == 0, "update with three profile icons: made from the last, the item first; left to right p1 p2 p3 and the item (\(r.bar.leftToRight)), no round")
            r.bar.settle(); r.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(30)); r.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(60))
            threeRounds = r.rounds
            check(r.rounds == 0 && r.bar.removed == 0, "...and the looks after it: no round (\(r.rounds))")
            // the agent starts again: the same order is kept, so no round; the icons are only made again
            let again = Rig("three", mode: .always, model: true, restartOf: r)
            again.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(500))
            check(again.rounds == threeRounds && again.bar.removed == 0 && again.bar.leftToRight == ["p1", "p2", "p3", CapacityBarItem.id], "agent restart: no round, the same order (\(again.rounds) rounds)")
            // and the item switched off, then on: one round when it comes back (the icons are put up again so it lands after them), none when it goes
            again.bar.settle(); again.save { $0.menuBar = .off }
            again.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(540))
            check(again.bar.slot(CapacityBarItem.id) == nil && again.rounds == threeRounds && again.bar.removed == 1, "the choice Off: the item is taken away, no round")
            again.save { $0.menuBar = .always }
            again.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(580))
            check(again.rounds == threeRounds + 1 && again.bar.leftToRight == ["p1", "p2", "p3", CapacityBarItem.id], "...and back to Always: one round, the item after the icons (\(again.rounds))")
            again.done(); r.done()
        }
        // F5: no profile at all (or the list not read yet), no item; the empty list is never stored as the order
        do {
            let r = Rig("none", mode: .always, model: true)
            r.items.arrange([], anyProfile: false, now: t0)
            let stored = r.ud.stringArray(forKey: "menuBarProfileOrder") ?? []
            check(r.bar.made.isEmpty && !stored.contains(CapacityBarItem.id) && stored.isEmpty, "no profile: no item made, and the item's id is not stored as the order (\(stored))")
            r.done()
        }
        // profiles, but none with an icon of its own in the menu bar: the item has its own choice in Settings, so it stands alone
        do {
            let r = Rig("alone", mode: .always, model: true)
            r.items.arrange([], anyProfile: true, now: t0)
            check(r.bar.leftToRight == [CapacityBarItem.id] && r.bar.slot(CapacityBarItem.id)?.isVisible == true && r.rounds == 0 && r.bar.accessory == true,
                  "no profile icon, Always: the item stands alone, no round (\(r.bar.leftToRight))")
            r.bar.settle(); r.items.capacityChanged(now: t0.addingTimeInterval(30))
            check(r.bar.made.count == 1 && r.bar.removed == 0 && r.profileCalls == 0, "...a new model only draws it: nothing made again, no profile read")
            r.items.arrange(["p1"], anyProfile: true, now: t0.addingTimeInterval(60))
            check(r.bar.leftToRight == ["p1", CapacityBarItem.id] && r.rounds == 1, "...and the first profile icon stands before it, in one round (\(r.bar.leftToRight), \(r.rounds))")
            r.bar.settle(); r.save { $0.menuBar = .off }; r.items.arrange([], anyProfile: true, now: t0.addingTimeInterval(120))
            check(r.bar.live.isEmpty && r.bar.accessory == false, "...Off with no profile icon: nothing of ours is left in the bar")
            r.done()
        }
        // Only when little is left, going lit for the first time: no round of everyone's icons
        do {
            let r = Rig("low", mode: .whenLow, model: true)
            r.items.arrange(["p1", "p2"], now: t0)
            let cap = r.bar.slot(CapacityBarItem.id)!
            check(cap.isVisible && r.cap.present(now: t0).shown == false && r.rounds == 0, "only when little is left, not lit: the item is made up (blank) so macOS places it in its round")
            r.bar.settle(); r.items.arrange(["p1", "p2"], now: t0.addingTimeInterval(30))
            check(!cap.isVisible && r.rounds == 0 && r.bar.removed == 0, "...and put out of sight once it is placed (it keeps its place): no round")
            r.items.arrange(["p1", "p2"], now: t0.addingTimeInterval(60))
            check(!cap.isVisible && cap.toggles == 1 && r.rounds == 0, "...and stays out of sight at the next looks")
            // an open menu: no visibility change under it; the next look does it
            r.save { $0.menuBarBelow = 200 }
            r.items.menuWillOpen(NSMenu())
            r.items.capacityChanged(now: t0.addingTimeInterval(70))
            check(!cap.isVisible && cap.toggles == 1, "lit while a menu is open: no change of visibility under it")
            r.items.menuDidClose(NSMenu())
            r.items.capacityChanged(now: t0.addingTimeInterval(80))
            check(cap.isVisible && cap.toggles == 2 && r.profileCalls == 0, "...the next look shows it, with no profile read (\(cap.toggles) toggles)")
            r.items.arrange(["p1", "p2"], now: t0.addingTimeInterval(90)); r.items.arrange(["p1", "p2"], now: t0.addingTimeInterval(120))
            check(r.rounds == 0 && r.bar.removed == 0 && r.bar.made.count == 3 && r.bar.leftToRight == ["p1", "p2", CapacityBarItem.id],
                  "going lit for the first time costs no round of the icons: \(r.rounds) rounds, \(r.bar.removed) removed, left to right \(r.bar.leftToRight)")
            r.save { $0.menuBarBelow = 30 }
            r.items.capacityChanged(now: t0.addingTimeInterval(130))
            check(!cap.isVisible, "no longer lit: out of sight again")
            r.done()
        }
        // M2 b: the side is judged only when every icon that is up has been placed
        do {
            let r = Rig("side", mode: .always, model: true)
            r.items.arrange(["p1", "p2"], now: t0)
            r.bar.settle()
            r.bar.rightmost = true           // (a Mac that puts new icons at the right end while the memory says the left)
            r.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(30))       // a new icon: a round, made the wrong way round
            check(r.rounds == 1 && r.bar.leftToRight == [CapacityBarItem.id, "p3", "p2", "p1"], "a new profile icon puts the icons up again once; this Mac made them the wrong way round (\(r.bar.leftToRight))")
            // macOS hasn't placed them yet: nothing is judged, so nothing flips and no further round
            r.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(60))
            check(r.rounds == 1 && !MenuBarOrder.newIconsRightmost(r.ud), "icons macOS hasn't placed yet: the side is not judged (still the left, \(r.rounds) round)")
            r.bar.settle()
            r.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(90))
            check(MenuBarOrder.newIconsRightmost(r.ud) && r.rounds == 2, "every icon placed and the round came out reversed: the side flips and the icons are put up once more (\(r.rounds))")
            r.bar.settle()
            r.items.arrange(["p1", "p2", "p3"], now: t0.addingTimeInterval(130))
            check(r.rounds == 2 && r.bar.leftToRight == ["p1", "p2", "p3", CapacityBarItem.id], "...and the second round stands in order: no third (\(r.bar.leftToRight))")
            r.done()
            // only when little is left, placed and out of sight: it doesn't hold the judgement back (it is not in the bar)
            let s = Rig("side2", mode: .whenLow, model: true)
            s.items.arrange(["p1", "p2"], now: t0)
            s.bar.settle(); s.items.arrange(["p1", "p2"], now: t0.addingTimeInterval(30))
            s.bar.slot("p1")?.minX = 2000                                              // p1 dragged to the right of p2
            s.items.arrange(["p1", "p2"], now: t0.addingTimeInterval(70))
            check(s.rounds == 1 && s.bar.removed == 3, "an icon out of order is put right with the Capacity item out of sight: one round (\(s.rounds) round, \(s.bar.removed) removed)")
            s.done()
        }
    }

    // Capacity settings opens Settings ▸ General at the Capacity card, with the way the agent already asks the app (a launch argument or a note); not a new address
    check(Installer.settingsArguments(account: nil, section: CapacityBarItem.settingsSection) == ["--settings", "--section=capacity-card"]
          && Installer.settingsArguments(account: "p-work", section: nil) == ["--settings", "--account=p-work"] && Installer.settingsArguments(account: nil, section: nil) == ["--settings"],
          "Capacity settings: a cold start is launched with --settings --section=capacity-card; the profile pages' arguments are as they were")
    check(!AppDelegate.opensDashboard([URL(string: "cl-audit://settings?section=capacity-card")!]) && !AppDelegate.opensDashboard([URL(string: "cl-audit://capacity")!]),
          "the cl-audit:// address is not widened: it still opens the Dashboard only")
}

// MARK: every account switched off in Billing, and one switched off whose week has reset (round 3 of the billing switches)

do {
    let gbL = Locale(identifier: "en_GB")
    func saidAll(_ runs: [CapacityRun]) -> String { runs.map(\.text).joined() }
    let ins = sketch()
    let on = Capacity.model(ins, prefs: sketchPrefs(), now: now, calendar: utc)
    var off = sketchPrefs()
    for l in on.lines { off.update(l.key) { $0.excluded = true } }
    let m = Capacity.model(ins, prefs: off, now: now, calendar: utc)
    check(on.totals.counted == 5 && m.totals.counted == 0 && m.totals.accounts == 5 && m.lines.allSatisfy { $0.excluded == .byYou } && m.spend.plans > 0
          && near(m.spend.plans, on.spend.plans),
          "the fixture: every account switched off leaves nothing to count, and the month's money (\(m.spend.plans)) is what it was with them on")
    let money = CapacityCardBuilder.monthMoney(m, calendar: utc, locale: gbL)
    check(money.hasPrefix("December ") && money.contains(CapacityWords.money(m.spend.plans) + " plans"), "the money line is the card's own words (\(money))")
    // the card: no number, its message, and the money line still under it
    let card = CapacityCardBuilder.value(m, prefs: off, calendar: utc, locale: gbL)
    check(card.total == nil && card.message?.title == "Every account is switched off" && saidAll(card.needs) == money && card.rows.count == 5,
          "all switched off, the card says so and keeps the month's money line (\(saidAll(card.needs)))")
    check(card.spoken.contains(money), "...and says it aloud")
    // the launcher block: the panel's short words, and the month's total
    let launcher = CapacityLauncherBuilder.value(m, card: card, calendar: utc, locale: gbL, hides: { _ in false })
    check(launcher.total == nil && launcher.message == "All switched off" && saidAll(launcher.month) == "Dec " + CapacityWords.money(m.spend.total),
          "...the launcher block says All switched off and keeps the month's total (\(saidAll(launcher.month)))")
    // the widget's frame: a message, with the spend the widget's own line reads
    let frame = CapacityWidgetBuilder.frame(m, prefs: off, blur: false, calendar: utc, locale: gbL)
    check(frame.kind == .message && frame.message?.title == "Every account is switched off" && frame.spend.map { near($0.plans, m.spend.plans) && near($0.credits, m.spend.credits) } == true
          && frame.spendWords(calendar: utc, locale: gbL)?.contains(CapacityWords.money(m.spend.plans)) == true,
          "...the widget's frame says so and keeps the spend (\(frame.spendWords(calendar: utc, locale: gbL) ?? "-"))")
    // with nothing spent there is no money line to keep (and nothing made up)
    // (one account of a size nobody knows, no price typed: it has no list price)
    let soloOff = { () -> CapacityPrefs in var p = CapacityPrefs(); p.update(key(work)) { $0.excluded = true }; return p }()
    let free = Capacity.model([prof("a", "A", account: work, plan: plan("Max", tier: "default_claude_max_7x", start: D(2026, 11, 22, 12)), status: status(40, resets: H(40), read: read))],
                              prefs: soloOff, now: now, calendar: utc)
    let freeCard = CapacityCardBuilder.value(free, prefs: soloOff, calendar: utc, locale: gbL)
    check(free.totals.counted == 0 && free.spend.plans == 0 && freeCard.message?.title == "Every account is switched off" && freeCard.needs.isEmpty
          && CapacityLauncherBuilder.value(free, card: freeCard, calendar: utc, locale: gbL).month.isEmpty,
          "with nothing priced there is no money line, in the card or the launcher")
    // …nor in the widget: its message form doesn't say "1 not priced" when the card and the launcher say nothing
    let freeFrame = CapacityWidgetBuilder.frame(free, prefs: soloOff, blur: false, calendar: utc, locale: gbL)
    check(free.spend.unpriced.count == 1 && freeFrame.kind == .message && freeFrame.spendWords(calendar: utc, locale: gbL) == nil && freeFrame.spendShort(now: now, calendar: utc, locale: gbL) == nil,
          "...and none in the widget (\(freeFrame.spendWords(calendar: utc, locale: gbL) ?? "-"))")
    // the menu bar item: the dash with the reason, and no dash drawn for a choice
    let bar = CapacityBarBuilder.value(m, prefs: off, calendar: utc, locale: gbL, hides: { _ in false })
    check(bar?.state == .nothing && bar?.message == "All switched off" && bar?.silent == true && CapacityBarBuilder.shown(.always, bar) == false
          && CapacityBarBuilder.lineShown(.always, bar) == false,
          "the menu bar item says nothing for a deliberate choice: silent, not shown, no line (\(bar?.message ?? "-"))")
    // …while a reason that is not the person's own keeps its dash
    let noRead = CapacityBarBuilder.value(Capacity.model([prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: nil)], prefs: CapacityPrefs(), now: now, calendar: utc),
                                          prefs: CapacityPrefs(), calendar: utc, locale: gbL, hides: { _ in false })
    check(noRead?.silent == false && CapacityBarBuilder.shown(.always, noRead) == true, "...but no reading yet keeps its dash")

    // a week that reset on an account switched off: nothing is waited for, so the item never holds a state for it
    func two() -> [Capacity.ProfileInput] {
        [prof("a", "A", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: nil, history: [snap(-10, 40, resets: H(1), who: "w")]),
         prof("b", "B", account: main, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(95, resets: H(80), read: read))]
    }
    var offA = CapacityPrefs(); offA.update(key(work)) { $0.excluded = true }
    let pending = Capacity.model(two(), prefs: CapacityPrefs(), now: H(2), calendar: utc), left = Capacity.model(two(), prefs: offA, now: H(2), calendar: utc)
    check(pending.lines.first?.weekReset == true && CapacityBarBuilder.resetPending(pending)
          && left.lines.first?.weekReset == true && left.lines.first?.excluded == .byYou && !CapacityBarBuilder.resetPending(left),
          "a reset week with no reading is waited for (up to 30 minutes), unless the account is switched off: then it is not")
}

try? fm.removeItem(atPath: home + "/cfg-plan"); try? fm.removeItem(atPath: home + "/cfg-glue")
print(failed == 0 ? "capacity: \(passed) checks passed" : "capacity: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
