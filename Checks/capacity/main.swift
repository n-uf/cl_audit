// "Capacity across accounts", the numbers (Sources/Capacity*.swift) on made-up profiles: a plan's size from its usage tier (20x, 5x, a
// team seat's own tier, an unknown one), one account counted once however many profiles share it, the totals and the full count,
// the pace (none from too little history), the timeline (a full account's reset brings back 0, a cancelled plan's end, several weekly
// resets in a long window, short or covered), the renewal estimate (the 31st into a 30-day month, a typed date, no billing, a team
// seat), this month's spend, the prefs' bytes, and the record's new fields read from a real file in the throwaway home.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/capacity/home (Checks/run.sh sets and guards it). Fake data only:
// sample names (Work, Main, Lab, Side, Test), example.com addresses and made-up ids. Nothing here reads the Mac's own records.
import AppKit
import Foundation
import ProfileCore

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
    Capacity.ProfileInput(id: pid, name: name, seat: account.map { Seat(account: $0, organization: org) }, plan: plan, status: status, history: history)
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
        plan(name, tier: org, type: type, user: user).multiple
    }
    check(mult("Ultra", "default_claude_max_20x") == 20, "a 20x tier is 20")
    check(mult("Max", "default_claude_max_5x") == 5, "a 5x tier is 5")
    check(mult("Max", "default_claude_max_20x", user: "default_claude_max_5x", type: "claude_team") == 5, "a team seat's own tier wins over its organisation's")
    check(mult("Max", "default_claude_max_5x", user: "  ", type: "claude_team") == 5, "a blank own tier is none: the organisation's is taken")
    check(mult("Team", nil, user: "default_claude_max_20x", type: "claude_team") == 20, "a seat's own tier alone sizes it")
    check(mult("Pro", nil, type: "individual") == 1, "a Pro plan with no tier is 1")
    check(mult("Pro", "default_claude_ai", type: "individual") == 1, "a tier with no multiple is 1")
    check(mult("pro", "default_claude_pro") == 1, "a Pro plan's own tier (no multiple) is 1")
    check(mult("Ultra", nil) == nil, "no tier under a plan that isn't Pro: not known, never guessed")
    check(mult(nil, nil) == nil, "no tier, no name: not known")
    check(mult("Max", "default_claude_max") == nil, "a tier with no multiple under a Max plan: not known")
    check(Capacity.trailingMultiple("default_claude_max_20x") == 20 && Capacity.trailingMultiple("x") == nil
          && Capacity.trailingMultiple("default_0x") == nil && Capacity.trailingMultiple("default_20") == nil && Capacity.trailingMultiple("") == nil,
          "the multiple is the last _<n>x, n above 0")
    check(plan("Team", tier: nil, type: "claude_team").isTeam && !plan("Max", tier: ultra).isTeam, "a team seat is organisationType claude_team")

    // size against the compared plan
    let five = plan("Max", tier: max5)
    var q = CapacityPrefs()
    func size(_ c: Capacity.ComparedPlan) -> Double? {
        q.compared = c
        return Capacity.lines([prof("a", "A", account: work, plan: five, status: status(50, resets: H(10), read: read))], prefs: q, now: now, calendar: utc).first?.size
    }
    check(size(.ultra) == 0.25 && size(.max) == 1 && size(.pro) == 5, "size = multiple / the compared plan's: 5x is 0.25 of Ultra, 1 of Max, 5 of Pro")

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
    check(facts?.name == "Ultra" && facts?.multiple == 5 && facts?.billingType == "stripe_subscription"
          && abs(facts?.startedAt?.timeIntervalSince(D(2026, 11, 22, 12)) ?? 99) < 1, "plan facts from the record: name, the seat's tier first, the start date with its fractions")
    check(ClaudeFiles.oauthBlock(at: cfg + "/.claude.json")?["billingType"] == nil && ClaudeFiles.oauthBlock(at: cfg + "/.claude.json")?["planDisplayName"] as? String == "Ultra",
          "the kit's parse (oauthBlock) is unchanged")
    check(Capacity.PlanFacts(ClaudeFiles.Record(["emailAddress": "x@example.com", "accessToken": "t"])) == nil, "a record with no plan fields has no plan facts")
    check(Capacity.parseDate("2026-11-22T12:00:00Z") == D(2026, 11, 22, 12) && Capacity.parseDate("2026-11-22") == D(2026, 11, 22)
          && Capacity.parseDate("soon") == nil, "start dates: with or without fractions, a day alone, junk is none")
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
    // a personal plan and a team seat on one account id are two accounts
    ls = Capacity.lines([prof("p1", "Me", account: work, plan: shared, status: status(10, resets: H(5), read: read)),
                         prof("p2", "Team", account: work, org: id(91), plan: shared, status: status(20, resets: H(5), read: read))], now: now, calendar: utc)
    check(ls.count == 2 && ls[0].key != ls[1].key, "the same account id in another organisation is another account")
    // a profile with no account is never merged with another and is left out, with its reason
    ls = Capacity.lines([prof("p1", "Nobody", account: nil, plan: shared, status: status(10, resets: H(5), read: read)),
                         prof("p2", "Also nobody", account: nil, plan: shared, status: status(10, resets: H(5), read: read))], now: now, calendar: utc)
    check(ls.count == 2 && ls.allSatisfy { $0.excluded == .noAccount }, "profiles with no account: each its own, left out as no account")
    // numbers read for another account are not this account's; with no other reading it has none
    ls = Capacity.lines([prof("p1", "Work", account: work, plan: shared, status: status(40, resets: H(30), read: read, account: main))], now: now, calendar: utc)
    check(ls[0].excluded == .otherAccountsNumbers && ls[0].weekUsed == nil, "a reading for another account is dropped, and said so")
    ls = Capacity.lines([prof("p1", "Work", account: work, plan: shared, status: status(40, resets: H(30), read: read, account: main)),
                         prof("p2", "Work 2", account: work, plan: shared, status: status(25, resets: H(30), read: now.addingTimeInterval(-3600), account: work))],
                        now: now, calendar: utc)
    check(ls[0].excluded == nil && ls[0].weekUsed == 25, "the account's own older reading is used when the newer one is another's")
    // no reading, a passed reset, a signed-out profile
    ls = Capacity.lines([prof("a", "A", account: work, plan: shared, status: nil),
                         prof("b", "B", account: main, plan: shared, status: status(40, resets: H(-1), read: now.addingTimeInterval(-7200))),
                         prof("c", "C", account: lab, plan: shared, status: status(40, resets: H(5), read: read, state: "noLogin"))], now: now, calendar: utc)
    check(ls.allSatisfy { $0.excluded == .noReading }, "no record, a week whose reset has passed, a signed-out sign-in: no reading, left out")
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
    check(m.lines.map { $0.size } == [1, 1, 0.25, 0.25, 0.05], "sizes against Ultra: 1, 1, 0.25, 0.25, 0.05")
    check(zip(m.lines.map { $0.left }, [8.0, 70, 25, 25, 5]).allSatisfy { near($0, $1) }, "week left x size: 8, 70, 25, 25, 5 (percent of an Ultra week)")
    check(near(m.totals.left, 133) && near(m.totals.ceiling, 255), "133% left of 255% when all are full (the sketch's numbers)")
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
    check(near(mm.totals.left, 8 * 4 + 70 * 4 + 100 + 100 + 20) && near(mm.totals.ceiling, 400 + 400 + 100 + 100 + 20), "against a Max (5x) week: Ultra counts 4, Pro 0.2")
    // an unknown tier is left out of the totals, with its reason, never guessed
    var withOdd = sketch()
    withOdd.append(prof("p-odd", "Odd", account: odd, plan: plan("Ultra", tier: nil), status: status(10, resets: H(40), read: read)))
    let wo = Capacity.model(withOdd, prefs: sketchPrefs(), now: now, calendar: utc)
    check(near(wo.totals.left, 133) && wo.totals.counted == 5 && wo.totals.accounts == 6 && wo.totals.full == 3, "an account of unknown size is not in the totals")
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
    // sized: a Max account's rise counts a quarter
    var h = [snap(-100, 0, resets: H(50)), snap(-50, 20, resets: H(50)), snap(0, 40, resets: H(50))]
    var ls = Capacity.lines([prof("a", "A", account: lab, plan: plan("Max", tier: max5), status: status(40, resets: H(50), read: read), history: h)], now: now, calendar: utc)
    check(near(Capacity.pace(ls, now: now)?.perDay, 40 * 0.25 / (100.0 / 24)), "a 5x account's use counts 0.25 of an Ultra's")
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
    // Main: 30 used so far + its share of the pace over 83 hours
    check(near(t.events[3].change, 100 - (70 - (30.0 / 3.5) * (83.0 / 24))), "Main's reset brings back what it has used by then: \(t.events[3].change)")
    // an end takes what the account has left then
    check(near(t.events[5].change, -25) && t.events[5].price == 100, "Side ends: -25 (a full Max week), leaving the totals")
    check(t.events[4].change == 0 && t.events[4].price == 20, "Test's renewal on the 15th, $20, with no effect on what's left")
    // the line
    let atWorkBefore = 133 - P * 1.25
    let atMainBefore = atWorkBefore + 100 - P * (83.0 - 30) / 24
    let atEndBefore = atMainBefore + t.events[3].change - P * (165.0 - 83) / 24
    check(t.future.count == 8 && t.future[0] == Capacity.Point(at: now, value: 133), "the line starts at what's left now: 133")
    check(t.future[1].at == workReset && near(t.future[1].value, atWorkBefore) && t.future[2].at == workReset && near(t.future[2].value, atWorkBefore + 100),
          "falls with the pace to Work's reset, then jumps up by what comes back")
    check(t.future[3].at == mainReset && near(t.future[3].value, atMainBefore) && near(t.future[4].value, atMainBefore + t.events[3].change), "and again at Main's")
    check(t.future[5].at == sideEnd && near(t.future[5].value, atEndBefore) && near(t.future[6].value, atEndBefore - 25), "steps down by 25 where Side ends")
    check(t.future[7].at == t.to && near(t.future[7].value, atEndBefore - 25 - P * 3.0 / 24), "and goes on falling to the end of the window")
    check(t.ceiling == [Capacity.Point(at: now, value: 255), Capacity.Point(at: sideEnd, value: 255), Capacity.Point(at: sideEnd, value: 230), Capacity.Point(at: t.to, value: 230)],
          "the top line (all full) is 255, steps to 230 where Side ends")
    check(t.future.allSatisfy { $0.value >= 0 && $0.value <= 255 }, "never below 0 or above everything")
    check(t.cover == .covered && t.runsOutAt == nil && t.nextBack?.label == "Work", "at this pace it's covered to every reset; the next that brings capacity back is Work's")

    // the same without a pace: flat between events, what comes back is only what's been used, "unknown" not "covered"
    let np = Capacity.model(sketch(history: false), prefs: sketchPrefs(), now: now, calendar: utc)
    check(np.pace == nil && np.timeline.cover == .unknown && np.timeline.runsOutAt == nil, "no pace: cover is unknown")
    check(near(np.timeline.events[1].change, 92) && near(np.timeline.events[3].change, 30), "...and a reset brings back only what's used so far: 92, 30")
    check(near(np.timeline.future[1].value, 133) && near(np.timeline.future[2].value, 225) && np.timeline.future.allSatisfy { $0.value <= 255 }, "...the line is flat to the first reset (133), then +92")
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
    // a reset that comes first: covered (even if it runs short later, past the reset)
    let soon = [prof("a", "Work", account: work, plan: plan("Ultra", tier: ultra), status: status(92, resets: H(5), read: read),
                     history: [snap(-100, 0, resets: H(5)), snap(-50, 40, resets: H(5)), snap(0, 92, resets: H(5))])]
    let cov = Capacity.model(soon, now: now, calendar: utc)
    check(cov.timeline.cover == .covered && cov.timeline.runsOutAt != nil && cov.timeline.runsOutAt! > H(5), "a reset before it runs out: covered; it runs out later, which runsOutAt still says")
    // several weekly resets in a long window, a full account's every one listed as 0
    let long = Capacity.model(soon + [prof("b", "Lab", account: lab, plan: plan("Max", tier: max5), status: status(0, resets: H(20), read: read))], now: now, days: 21, calendar: utc)
    let wr = long.timeline.events.filter { $0.label == "Work" && $0.kind == .reset }, lr = long.timeline.events.filter { $0.label == "Lab" && $0.kind == .reset }
    check(wr.map(\.at) == [H(5), H(5 + 168), H(5 + 336)] && lr.map(\.at) == [H(20), H(20 + 168), H(20 + 336)], "21 days: three weekly resets of each account")
    check(lr.allSatisfy { $0.change == 0 && $0.isFull } && near(wr[1].change, min(100, long.pace!.byAccount[key(work)]! * 7 * 1)), "...a full account's all 0; a later one brings back a week of expected use, capped")
    // a cancelled account's end ahead of its reset: the reset isn't listed after it; an ended plan is out already
    var ended = sketchPrefs(); ended.update(key(work)) { $0.cancelled = true; $0.renewal = H(10) }
    let em = Capacity.model(sketch(), prefs: ended, now: now, calendar: utc)
    check(!em.timeline.events.contains { $0.label == "Work" && $0.kind == .reset } && em.timeline.events.contains { $0.label == "Work" && $0.kind == .end },
          "Work cancelled and ending before its reset: its end is listed, its reset is not")
    let workLeft = max(0, 8 - em.pace!.byAccount[key(work)]! * 10 / 24)
    check(near(em.timeline.events.first { $0.label == "Work" && $0.kind == .end }!.change, -workLeft), "...taking what it has left by then")
    var past = sketchPrefs(); past.update(key(work)) { $0.cancelled = true; $0.renewal = H(-5) }
    let pm = Capacity.model(sketch(), prefs: past, now: now, calendar: utc)
    check(pm.lines[0].excluded == nil && pm.lines[0].payment.kind == .ends && near(pm.totals.left, 133),
          "cancelled, its day passed, and the record still shows the plan: not ended (the plan is still there), still counted")
    check(!pm.timeline.events.contains { $0.label == "Work" && $0.kind == .end }, "...and its past end is no event")
    var gone = sketch(); gone[0].plan = nil
    let gm = Capacity.model(gone, prefs: past, now: now, calendar: utc)
    check(gm.lines[0].excluded == .ended && gm.lines[0].payment.kind == .ended && near(gm.totals.left, 125) && gm.totals.counted == 4,
          "cancelled, its day passed and the record no longer shows the plan: ended (derived), out of the totals")
    check(!gm.spend.paying.contains(key(work)), "...and out of this month's spend")
    // the past: from history, ends at now
    check(m.timeline.past.last == Capacity.Point(at: now, value: 133) && !m.timeline.pastComplete, "the past ends at now with what's left; it isn't complete while some accounts have no readings")
    check(m.timeline.past.first.map { $0.at >= H(-48) && $0.at < H(-47) } == true && m.timeline.past.count > 90, "the past is the last two days, every half hour")
    let late = Capacity.model(sketch(workSpan: 0.5), prefs: sketchPrefs(), now: now, calendar: utc).timeline
    check(late.past.isEmpty, "readings under an hour long: no past")
    check(near(m.timeline.past.first?.value, 30 + 100 + 55), "two days ago: Work at its reading by then (70% used: 30 left), Main (0 used: 100), the three with no readings held at 55")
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
    check(nb.kind == .noBilling && nb.date == nil && !nb.pays, "billing type none: no payment, even with a start date and a price")
    let team = pay(plan("Team", tier: max5, type: "claude_team", start: start31), typed, at: now)
    check(team.kind == .organisation && team.date == nil && !team.pays, "a team seat: its organisation pays, no renewal of its own, even with a typed date")
    check(pay(plan("Max", tier: max5), at: now).kind == .unknown && pay(nil, at: now).kind == .unknown, "no start date and no typed one: unknown, no guess")
    // cancelled: the date is the end
    let canc = pay(plan("Max", tier: max5, start: D(2026, 7, 18, 9)), CapacityPrefs.AccountPrefs(cancelled: true, renewal: D(2026, 12, 18)), at: now)
    check(canc.kind == .ends && canc.date == D(2026, 12, 18) && !canc.estimated && !canc.pays, "cancelled with a typed day: it ends that day, and the end day isn't a payment")
    let cest = pay(plan("Max", tier: max5, start: D(2026, 7, 3, 9)), CapacityPrefs.AccountPrefs(cancelled: true), at: now)
    check(cest.kind == .ends && cest.date == D(2027, 1, 3, 9) && cest.estimated && cest.thisMonth == D(2026, 12, 3, 9), "cancelled with none typed: ends at the next estimated renewal; this month's earlier payment was made")
    check(pay(plan("Max", tier: max5), CapacityPrefs.AccountPrefs(cancelled: true), at: now).kind == .unknown, "cancelled with no date to go by: unknown")
    // the year's day list
    let ds = Capacity.occurrences(of: start31, in: D(2026, 2, 1)...D(2026, 6, 30, 23), calendar: utc, includeAnchor: false)
    check(ds == [D(2026, 2, 28, 10, 30), D(2026, 3, 31, 10, 30), D(2026, 4, 30, 10, 30), D(2026, 5, 31, 10, 30), D(2026, 6, 30, 10, 30)], "occurrences month by month, each from the 31st")
    // a time zone shows in the day: 23:30 UTC on the 31st is the 1st elsewhere
    var tokyo = Calendar(identifier: .gregorian); tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    check(Capacity.payment(plan("Max", tier: max5, start: D(2026, 1, 31, 23, 30)), prefs: none, now: D(2026, 2, 10), calendar: tokyo).date == D(2026, 2, 28, 23, 30),
          "the day is the one in the user's calendar: 31 Jan 23:30 UTC is the 1st in Tokyo, so the next renewal is 1 Mar there (28 Feb 23:30 UTC)")
}

// MARK: 7. this month's spend

do {
    let m = Capacity.model(sketch(), prefs: sketchPrefs(), now: now, calendar: utc)
    check(m.lines.map { $0.payment.kind } == [.renews, .renews, .renews, .ends, .renews], "Side ends; the others renew")
    check(m.lines.map { $0.payment.date } == [D(2026, 12, 22, 12), D(2027, 1, 3, 10), D(2026, 12, 21, 9), D(2026, 12, 18), D(2026, 12, 15, 8)], "renewal dates from each start: 22 Dec, 3 Jan, 21 Dec, the 18th, 15 Dec")
    check(near(m.spend.plans, 520) && near(m.spend.credits, 12) && near(m.spend.total, 532), "December: Work 200 + Main 200 (paid on the 3rd) + Lab 100 + Test 20, no payment for Side, + $12 credits")
    check(m.spend.paying == [key(work), key(main), key(lab), key(test)] && m.spend.unpriced.isEmpty && m.spend.month.start == D(2026, 12, 1), "who pays this month, in December")
    // no price told: named, adds nothing
    var np = sketchPrefs(); np.update(key(work)) { $0.price = nil }
    let nm = Capacity.model(sketch(), prefs: np, now: now, calendar: utc)
    check(near(nm.spend.plans, 320) && nm.spend.unpriced == [key(work)] && nm.lines[0].payment.price == nil,
          "Ultra has no list price: untold, it adds nothing and is named")
    // the plan's own price until one is typed: Pro 20, Max (5x) 100; a typed one wins
    var dp = sketchPrefs()
    for k in [key(lab), key(test)] { dp.update(k) { $0.price = nil } }
    let dm = Capacity.model(sketch(), prefs: dp, now: now, calendar: utc)
    check(dm.lines[2].payment.price == 100 && dm.lines[2].payment.priceIsDefault && dm.lines[4].payment.price == 20 && dm.lines[4].payment.priceIsDefault
          && dm.lines[0].payment.price == 200 && !dm.lines[0].payment.priceIsDefault && near(dm.spend.plans, 520) && dm.spend.unpriced.isEmpty,
          "Max 5x and Pro are priced from the plan (100, 20), flagged as the plan's own; a typed price is not")
    dp.update(key(lab)) { $0.price = 90 }
    check(Capacity.model(sketch(), prefs: dp, now: now, calendar: utc).lines[2].payment.price == 90, "a typed price overrides the plan's")
    check(Capacity.defaultPrice(plan("Team", tier: max5, type: "claude_team")) == nil && Capacity.defaultPrice(nil) == nil
          && Capacity.defaultPrice(plan("Ultra", tier: ultra)) == nil && Capacity.defaultPrice(plan("Max", tier: nil)) == nil
          && Capacity.payment(plan("Max", tier: max5, billing: "none"), prefs: .init(), now: now, calendar: utc).price == nil,
          "no default for a team seat, an Ultra, an unknown plan, or an account billed none")
    var st = CapacityPrefs.AccountPrefs()
    check(st.state == .active, "billing state: Active by default")
    st.state = .cancelled
    check(st.cancelled && st.state == .cancelled && !st.isEmpty, "...Cancelled sets the flag")
    // team seat and no billing pay nothing; credits of a shared account count once
    let sharedCredits = [prof("p1", "Work", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(10, resets: H(30), read: read, credits: 12)),
                         prof("p2", "Work 2", account: work, plan: plan("Ultra", tier: ultra, start: D(2026, 11, 22, 12)), status: status(10, resets: H(30), read: now.addingTimeInterval(-60), credits: 15)),
                         prof("p3", "Team", account: main, org: id(91), plan: plan("Team", tier: max5, type: "claude_team", start: D(2026, 5, 4)), status: status(10, resets: H(30), read: read)),
                         prof("p4", "Free", account: lab, plan: plan("Max", tier: max5, billing: "none", start: D(2026, 5, 4)), status: status(10, resets: H(30), read: read))]
    var sp = CapacityPrefs()
    for k in [key(work), key(main, id(91)), key(lab)] { sp.update(k) { $0.price = 100 } }
    let sm = Capacity.model(sharedCredits, prefs: sp, now: now, calendar: utc)
    check(near(sm.spend.plans, 100) && near(sm.spend.credits, 15) && sm.spend.paying == [key(work)], "a team seat and an account with no billing add no plan; a shared account's credits (its newest reading's) count once")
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
    let key0 = "capacityPrefs"
    UserDefaults.standard.removeObject(forKey: key0)
    check(CapacityPrefsStore.load() == CapacityPrefs(), "nothing kept: the defaults")
    CapacityPrefsStore.save(p)
    check(CapacityPrefsStore.load() == p && CapacityPrefsStore.load().account(key(side)).renewal == sideEnd && CapacityPrefsStore.load().account(key(side)).cancelled,
          "saved and read back whole: compared plan, placement, the launcher switch, each account's price, cancelled and date")
    UserDefaults.standard.removeObject(forKey: key0)
    // an entry that says nothing isn't kept
    var e = CapacityPrefs(); e.update("a/") { $0.price = 5 }; e.update("a/") { $0.price = nil }
    check(e.accounts.isEmpty, "an account with nothing said is dropped")
    // versions: an older value (fewer fields), a newer one (more), unknown names, junk
    let older = Data(#"{"version":1,"compared":"max"}"#.utf8)
    UserDefaults.standard.set(older, forKey: key0)
    check(CapacityPrefsStore.load().compared == .max && CapacityPrefsStore.load().placement == .top && CapacityPrefsStore.load().launcherBlock, "a value with fewer fields reads with the rest at their defaults")
    let newer = Data(#"{"version":9,"compared":"ultra","placement":"floating","somethingNew":{"a":1},"launcherBlock":false,"accounts":{"a/":{"price":40,"cancelled":true,"renewal":1800000000,"tier":"x"},"b/":{"price":-3,"renewal":"soon"}}}"#.utf8)
    UserDefaults.standard.set(newer, forKey: key0)
    let n = CapacityPrefsStore.load()
    check(n.placement == .top && !n.launcherBlock && n.account("a/").price == 40 && n.account("a/").cancelled && n.account("a/").renewal == Date(timeIntervalSince1970: 1_800_000_000),
          "a newer value keeps what this build knows; a placement it has no name for is the default")
    check(n.account("b/").price == nil && n.account("b/").renewal == nil, "a negative price and a date that isn't one are none")
    CapacityPrefsStore.save(n)
    check(CapacityPrefsStore.load().version == CapacityPrefs.currentVersion, "saved in this build's version")
    UserDefaults.standard.set(Data("{not json".utf8), forKey: key0)
    check(CapacityPrefsStore.load() == CapacityPrefs(), "junk is the defaults")
    UserDefaults.standard.removeObject(forKey: key0)
    check(Capacity.ComparedPlan.allCases.map(\.multiple) == [20, 5, 1] && Capacity.ComparedPlan.ultra.title == "Ultra", "compared plans: Ultra 20, Max 5, Pro 1")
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
    check(ins.count == 2 && ins[0].seat?.account == work && ins[0].plan?.multiple == 20 && ins[0].plan?.startedAt == D(2026, 11, 22, 12), "the folder's record gives the account and plan")
    check(ins[0].status?.weekly == 25 && ins[0].history.count == 4, "the saved status record and the limit history are the profile's own")
    check(ins[1].seat?.account == work && ins[1].plan == nil && ins[1].status == nil, "a folder with no record: the linked account, no plan facts")
    let model = Capacity.model(ins, now: rn, calendar: utc)
    check(model.lines.count == 1 && model.lines[0].profiles == ["zz-cap1", "zz-cap2"] && near(model.totals.left, 75), "two profiles of one linked account: one line, from the one that was read")
    check(model.lines[0].plan?.multiple == 20, "...and the plan of the one whose record has it")
    LimitHistory.forget("zz-cap1")
    try? fm.removeItem(at: Store.statusFolder.appendingPathComponent("zz-cap1.json"))
}

try? fm.removeItem(atPath: home + "/cfg-plan"); try? fm.removeItem(atPath: home + "/cfg-glue")
print(failed == 0 ? "capacity: \(passed) checks passed" : "capacity: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
