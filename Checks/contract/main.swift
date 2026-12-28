// The contract cases (Contract/cases/*.json) run through cl_audit's own functions. Each case is a language-neutral
// input and the result another implementation must give; this suite loads every file, runs every case through the real code
// (the same functions the app, the Dock tile plug-in and the widget use) and fails on any mismatch, so the JSON stays honest.
// The usage replies, the profile reply, Claude's status feed and the reader's state machine are the agent-usage library's: those
// cases go through the app's wrappers over it (Sources/UsageReplies.swift, Sources/ReaderMachine.swift), so the cases prove the core
// and the wrappers together; the rest (limits, the status file, seats, pace) are the app's and ProfileCore's own Swift.
// Contract/README.md says what a case is and how to read `expected`.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/contract/home (Checks/run.sh sets and guards it). Takes the
// cases folder as its one argument. Nothing here reads a file of the Mac, the Keychain or the network; the data is made up
// (names Work, Main, Side, Lab, Test; addresses at example.com; ids like "acct-test-1").
import AppKit
import Foundation
import ProfileCore
@testable import UsageDockChecks

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/contract/home") else { print("refusing: HOME is \(home)"); exit(2) }
guard CommandLine.arguments.count == 2 else { print("usage: cl_audit-checks-contract <Contract/cases folder>"); exit(2) }
let casesFolder = CommandLine.arguments[1]
/// `passed` and `failed` count the suite's structural checks (the files, the ids, the sources, the operations used, and words in
/// an input the suite doesn't know); `casesPassed` and `casesFailed` count the cases themselves.
var passed = 0, failed = 0, casesPassed = 0, casesFailed = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
}
/// A word in a case's input that the suite doesn't know is a mistake in the case, never a default: it fails the run.
func word(_ v: Any?, _ allowed: [String], _ what: String) -> String? {
    guard let w = v as? String else { return nil }
    check(allowed.contains(w), "\(what): unknown word \"\(w)\" (one of \(allowed.joined(separator: ", ")))")
    return w
}

// MARK: JSON helpers

/// The one "now" of every case that doesn't give its own: 2027-01-15T08:00:00Z.
let t0 = Date(timeIntervalSince1970: 1_800_000_000)

func isBool(_ v: Any?) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
func num(_ v: Any?) -> Double? { (v as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue } }
func str(_ v: Any?) -> String? { v as? String }
func bool(_ v: Any?) -> Bool? { isBool(v) ? (v as? NSNumber)?.boolValue : nil }
func date(_ v: Any?) -> Date? { num(v).map { Date(timeIntervalSince1970: $0) } }
/// A value for the result: null when there is none.
func j<T>(_ v: T?) -> Any { v.map { $0 as Any } ?? NSNull() }
func epoch(_ d: Date?) -> Any { d.map { $0.timeIntervalSince1970 as Any } ?? NSNull() }
func bytes(_ v: Any?) -> Data? { v.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed]) } }
func obj(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }

/// A case's raw bytes: `key` holds a JSON value, or `keyText` holds the bytes as a string (for something that isn't JSON).
func body(_ i: [String: Any], _ key: String) -> Data? {
    if let t = i[key + "Text"] as? String { return Data(t.utf8) }
    return bytes(i[key])
}

func seat(_ v: Any?) -> Seat? {
    guard let d = v as? [String: Any], let a = str(d["account"]) else { return nil }
    return Seat(account: a, organization: str(d["organization"]), email: str(d["email"]))
}
func identity(_ v: Any?) -> AccountIdentity {
    let d = obj(v)
    return AccountIdentity(account: str(d["account"]), email: str(d["email"]), organization: str(d["organization"]),
                           organizationName: str(d["organizationName"]), source: .guessed)
}

// MARK: what each operation answers

func scopedJSON(_ l: ScopedLimit) -> [String: Any] { ["name": l.name, "percent": j(l.percent), "resetsAt": epoch(l.resets)] }
func creditsJSON(_ c: Credits?) -> Any {
    guard let c else { return NSNull() }
    return ["enabled": c.enabled, "used": j(c.used), "cap": j(c.cap), "currency": j(c.currency), "out": c.out] as [String: Any]
}
func usageJSON(_ u: Usage?) -> Any {
    guard let u else { return NSNull() }
    return ["fiveHour": j(u.fiveHour), "fiveHourResetsAt": epoch(u.fiveHourResets), "weekly": j(u.weekly), "weeklyResetsAt": epoch(u.weeklyResets),
            "noFiveHour": u.noFiveHour, "scoped": u.scoped.map(scopedJSON), "credits": creditsJSON(u.credits)] as [String: Any]
}

func opUsageParse(_ i: [String: Any]) -> Any {
    guard let data = body(i, "body") else { return NSNull() }
    return usageJSON(UsageParser.fromAPI(data, now: t0, source: "contract"))
}

func opUsageClaudeCode(_ i: [String: Any]) -> Any {
    let id = str(i["requestId"]) ?? "u1"
    var out = Data()
    for line in (i["lines"] as? [Any]) ?? [] { if let d = bytes(line) { out.append(d); out.append(0x0A) } }
    return ["usage": usageJSON(UsageParser.fromClaudeCode(out, id: id, now: t0, source: "contract")),
            "saidNoLimits": UsageParser.claudeCodeSaidNoLimits(out, id: id)] as [String: Any]
}

func opProfileParse(_ i: [String: Any]) -> Any {
    guard let data = body(i, "body") else { return NSNull() }
    var plan: Any = NSNull()
    if let f = PlanFacts.parse(data) {
        let verdict: String
        switch f.verdict { case .paid: verdict = "paid"; case .none: verdict = "none"; case .unclear: verdict = "unclear" }
        plan = ["orgType": j(f.orgType), "tier": j(f.tier), "billing": j(f.billing), "status": j(f.status),
                "subscriptionCreatedAt": epoch(f.subscriptionCreatedAt), "hasMax": j(f.hasMax), "hasPro": j(f.hasPro),
                "verdict": verdict] as [String: Any]
    }
    let reply = UsageParser.profile(data)
    return ["plan": plan, "accountId": j(reply?.accountId), "organizationId": j(reply?.organizationId), "email": j(reply?.email)] as [String: Any]
}

func opPlanSize(_ i: [String: Any]) -> Any {
    let p = Capacity.PlanFacts(name: str(i["name"]), organizationType: str(i["organizationType"]), organizationTier: str(i["organizationTier"]),
                               userTier: str(i["userTier"]))
    return ["weeklyMultiple": j(p.weeklyMultiple), "isTeam": p.isTeam, "isShown": p.isShown] as [String: Any]
}

func opSeatKey(_ i: [String: Any]) -> Any { SharedReads.key(str(i["account"]) ?? "", str(i["organization"])) }

func opSeatCompare(_ i: [String: Any]) -> Any {
    let a = identity(i["a"]), b = identity(i["b"])
    return ["compare": a.compare(b).rawValue, "sameAccount": a.sameAccount(b)] as [String: Any]
}

func opSeatGroup(_ i: [String: Any]) -> Any {
    let inputs = ((i["profiles"] as? [[String: Any]]) ?? []).map { p in
        Capacity.ProfileInput(id: str(p["id"]) ?? "", name: str(p["name"]) ?? "", seat: seat(p["seat"]))
    }
    let lines = Capacity.lines(inputs, now: date(i["now"]) ?? t0)
    return ["accounts": lines.map { ["key": $0.key, "profiles": $0.profiles] as [String: Any] }, "count": lines.count] as [String: Any]
}

func opReaderBelongs(_ i: [String: Any]) -> Any {
    let m = ReaderMachine(timing: .init(poll: 300, endpointSource: "endpoint"), linked: seat(i["linked"]), firstFetch: t0)
    let c = obj(i["clue"])
    let b: ReaderMachine.Belongs
    if c["address"] != nil || c["expected"] != nil { b = m.belongs(.address(str(c["address"])), expected: str(c["expected"])) }
    else { b = m.belongs(.seat(seat(c["seat"]))) }
    switch b { case .notLinked: return "notLinked"; case .unknown: return "unknown"; case .same: return "same"; case .other: return "other" }
}

/// The reader as a state machine, driven by a script of events. The script has one clock that only moves forward: a step's `at`
/// is seconds after t0 (a step with none is at the time of the step before, the first at t0), and an answer's `asked` (usage,
/// usage_failed, lookup; default `at`) is when its question was asked, never later than `at`. A snapshot's
/// nextTryAfterSeconds and nextLookupAfterSeconds count from the last step's time.
func opReaderScript(_ i: [String: Any]) -> Any {
    var m = ReaderMachine(timing: .init(poll: num(i["pollSeconds"]) ?? 300, endpointSource: "endpoint"), linked: seat(i["linked"]), firstFetch: t0)
    var clock = t0
    func snapshot() -> [String: Any] {
        // the state's kind: the word, and "failed" for any failed("<reason>") (the reason's words are the app's, not pinned)
        ["state": "\(m.state)".hasPrefix("failed") ? "failed" : "\(m.state)", "failing": m.failing, "inFlight": m.inFlight, "backoffSeconds": m.backoff,
         "nextTryAfterSeconds": (m.nextFetch == .distantPast ? NSNull() as Any : m.nextFetch.timeIntervalSince(clock) as Any),
         "nextLookupAfterSeconds": (m.nextLookup == .distantPast ? NSNull() as Any : m.nextLookup.timeIntervalSince(clock) as Any),
         "weekly": j(m.usage?.weekly), "fiveHour": j(m.usage?.fiveHour), "held": m.held != nil, "unconfirmed": m.unconfirmed,
         "numbersOwner": j(m.numbersOwner), "numbersAccount": j(m.numbersAccount), "numbersOrganization": j(m.numbersOrganization),
         "loginEmail": j(m.loginEmail)]
    }
    var observed: [Any] = []
    for s in (i["steps"] as? [[String: Any]]) ?? [] {
        let at = num(s["at"]).map { t0.addingTimeInterval($0) } ?? clock
        check(at >= clock, "reader.script: step \(s["event"] ?? "?") is at \(at.timeIntervalSince(t0)) s, before the step before (\(clock.timeIntervalSince(t0)) s): time only moves forward")
        clock = max(at, clock)
        let asked = num(s["asked"]).map { t0.addingTimeInterval($0) } ?? at
        check(asked <= at, "reader.script: step \(s["event"] ?? "?") was asked at \(asked.timeIntervalSince(t0)) s, after its answer at \(at.timeIntervalSince(t0)) s")
        switch str(s["event"]) ?? "" {
        case "tick":
            _ = m.handle(.tick(now: at, statusLine: nil, folderThere: true))
        case "sign_in":
            let exp = at.addingTimeInterval(num(s["expiresInSeconds"]) ?? 8 * 3600)
            _ = m.handle(.signInRead(.token(key: str(s["key"]) ?? "k1", expiresAt: exp, plan: str(s["plan"])), generation: m.generation, now: at))
        case "lookup":
            _ = m.handle(.lookupAnswer(email: str(s["email"]), key: str(s["key"]) ?? "k1", asked: asked, generation: m.generation,
                                       expected: str(s["expected"]), now: at, account: str(s["account"]), organization: str(s["organization"])))
        case "lookup_failed":
            _ = m.handle(.lookupFailed(now: at))
        case "usage":
            let five = num(s["fiveHour"]), week = num(s["weekly"])
            let u = Usage(fiveHour: five, fiveHourResets: five == nil ? nil : at.addingTimeInterval(3600), weekly: week,
                          weeklyResets: week == nil ? nil : at.addingTimeInterval(86400), fetchedAt: at, source: "endpoint")
            _ = m.handle(.usageAnswer(u, key: str(s["key"]), asked: asked, generation: m.generation, now: at))
        case "usage_failed":
            let f: ReaderMachine.Failure
            switch str(s["failure"]) ?? "" {
            case "rate_limited": f = .rateLimited
            case "sign_in_rejected": f = .signInRejected
            case "unexpected_reply": f = .unexpectedReply
            case "claude_code_no_numbers": f = .network("Claude Code gave no numbers")
            case let w where w.hasPrefix("http:") && Int(w.dropFirst(5)) != nil: f = .http(Int(w.dropFirst(5))!)
            case let w where w.hasPrefix("network:"): f = .network(String(w.dropFirst(8)))
            case let w:
                check(false, "reader.script: unknown failure \"\(w)\" (rate_limited, sign_in_rejected, unexpected_reply, claude_code_no_numbers, http:<n>, network:<text>)")
                f = .unexpectedReply
            }
            _ = m.handle(.usageFailed(f, asked: asked, generation: m.generation, now: at))
        case "folder_signed_in":
            _ = m.handle(.folderLooked(changed: true, seen: seat(s["seat"]), now: at))
        default:
            check(false, "reader.script: unknown event \(s["event"] ?? "nil")")
        }
        if bool(s["observe"]) == true { observed.append(snapshot()) }
    }
    return ["final": snapshot(), "observed": observed] as [String: Any]
}

func opLimitCurrent(_ i: [String: Any]) -> Any {
    let c = Freshness.current(num(i["percent"]), resets: date(i["resetsAt"]), now: date(i["now"]) ?? t0)
    return ["percent": j(c.percent), "resetsAt": epoch(c.resets)] as [String: Any]
}

func opLimitFull(_ i: [String: Any]) -> Any {
    let mode: AtLimit.Mode = word(i["mode"], ["acts", "display"], "limit.full mode") == "display" ? .display : .acts(freshFor: num(i["freshForSeconds"]) ?? 360)
    return ["full": AtLimit.full(num(i["percent"]), resets: date(i["resetsAt"]), readAt: date(i["readAt"]), mode: mode, now: date(i["now"]) ?? t0),
            "rounded100": AtLimit.isFull(num(i["percent"]))] as [String: Any]
}

func opLimitBlocker(_ i: [String: Any]) -> Any {
    let b = AtLimit.blocker(fiveHour: num(i["fiveHour"]), fiveHourResets: date(i["fiveHourResetsAt"]), weekly: num(i["weekly"]),
                            weeklyResets: date(i["weeklyResetsAt"]), now: date(i["now"]) ?? t0)
    func name(_ k: FullLimit.Kind?) -> Any { k.map { ($0 == .fiveHour ? "five_hour" : "week") as Any } ?? NSNull() }
    return ["kind": name(b?.kind), "resetsAt": epoch(b?.resets), "alsoFull": name(b?.alsoFull)] as [String: Any]
}

func opLimitHasFiveHour(_ i: [String: Any]) -> Any {
    let on: Refusal.On? = { switch word(i["refusedOn"], ["five_hour", "week", "unknown"], "limit.has_five_hour refusedOn") { case "five_hour": return .fiveHour; case "week": return .week; case "unknown": return .unknown; default: return nil } }()
    return ["hasFiveHour": Usage.hasFiveHour(fiveHour: num(i["fiveHour"]), week: num(i["weekly"]), refusedOn: on, heldBack: nil)] as [String: Any]
}

/// A profile's read interval in minutes: the app keeps it between 1 and 60 (Config), so the cases take it the same way.
func pollMinutes(_ i: [String: Any]) -> Int { min(max(Int(num(i["pollMinutes"]) ?? 5), 1), 60) }

func opAgeThresholds(_ i: [String: Any]) -> Any {
    let p = pollMinutes(i)
    return ["freshForSeconds": StatusAges.freshFor(pollMinutes: p), "greyAfterSeconds": StatusAges.greyAfter(pollMinutes: p)] as [String: Any]
}

/// A record as a flat result (the fields a reader of the file uses).
func recordJSON(_ r: StatusRecord) -> [String: Any] {
    ["state": r.state, "fiveHour": j(r.fiveHour), "fiveHourResetsAt": epoch(r.fiveHourResets), "weekly": j(r.weekly),
     "weeklyResetsAt": epoch(r.weeklyResets), "updatedAt": epoch(r.updatedAt), "plan": j(r.plan), "noFiveHour": j(r.noFiveHour),
     "noPlanSince": epoch(r.noPlanSince), "scoped": (r.scoped ?? []).map(scopedJSON), "credits": creditsJSON(r.credits),
     "numbersOwner": j(r.numbersOwner), "numbersAccount": j(r.numbersAccount), "numbersOrganization": j(r.numbersOrganization),
     "ownerUnconfirmed": j(r.ownerUnconfirmed), "nextTry": epoch(r.nextTry), "source": j(r.source)]
}

func opRecordDecode(_ i: [String: Any]) -> Any {
    guard let data = body(i, "file"), let r = StatusCodec.decode(data) else { return NSNull() }
    return recordJSON(r)
}

/// What a reader that draws the headline may show of the file now: the record as it is now (a limit past its reset has no number; an
/// expired or absent sign-in, or no plan, shows none), then the headline's answer for the profile's read interval. The widget goes by the
/// same rule in two halves, and is held to it here: cl_audit's summary of the record, made without a clock (PublicSummariesWriter.surface), and
/// the widget's reading of that summary at a moment (Widget/WidgetViews.swift, AgentFiles.profile).
func opRecordShown(_ i: [String: Any]) -> Any {
    guard let data = body(i, "file"), let decoded = StatusCodec.decode(data) else { return NSNull() }
    let now = date(i["now"]) ?? t0
    let ages = StatusAges.of(pollMinutes: pollMinutes(i))
    let raw = decoded.current(now: now)
    let answer = raw.headline(now: now, ages: ages)
    let s = raw.shown(answer, now: now)
    var profile = AccountEntry(id: "main", name: "Main", label: "MAIN", configDir: "~/.claude"); profile.pollMinutes = pollMinutes(i)
    let w = AgentFiles.profile(PublicSummariesWriter.surface(profile, record: decoded), now: now), fable = s.scoped?.first { $0.name == "Fable" }
    check(w.five == s.fiveHour && w.fiveResets == s.fiveHourResets && w.week == s.weekly && w.weekResets == s.weeklyResets && w.fable == fable?.percent
          && w.fableResets == fable?.resets, "record.shown: the widget's numbers aren't the rule's (\(describe(recordJSON(s))))")
    check(w.updated == s.updatedAt && w.plan == s.plan && w.noFive == (s.noFiveHour ?? false) && w.ended == s.noPlan, "record.shown: the widget's plan, shape or time isn't the rule's")
    let age: String
    switch answer.age { case .fresh: age = "fresh"; case .lastKnown: age = "lastKnown"; case .hidden: age = "hidden"; case .undated: age = "undated" }
    var out = recordJSON(s)
    out["age"] = age
    out["numbersShown"] = answer.numbers()
    out["acts"] = answer.acts
    // grey is the app's own stale tier (ProfileDisplay), not a formula of the suite's
    out["grey"] = ProfileDisplay.of(decoded, ages: ages, source: "contract", now: now).tier == .stale
    return out
}

func opCreditsOld(_ i: [String: Any]) -> Any {
    var r = StatusRecord(state: "ok")
    r.credits = Credits(enabled: true, used: 1, cap: nil, currency: "USD", out: false)
    r.creditsAt = date(i["creditsAt"])
    return ["old": r.creditsOld(pollMinutes: pollMinutes(i), now: date(i["now"]) ?? t0)] as [String: Any]
}

func snapshots(_ v: Any?) -> [LimitSnapshot] {
    ((v as? [[String: Any]]) ?? []).map { s in
        LimitSnapshot(at: date(s["at"]) ?? t0, five: num(s["five"]), fiveResets: date(s["fiveResetsAt"]), week: num(s["week"]),
                      weekResets: date(s["weekResetsAt"]), who: str(s["who"]))
    }
}

func opPaceCompute(_ i: [String: Any]) -> Any {
    let kind: LimitKind = word(i["limit"], ["five_hour", "week"], "pace.compute limit") == "five_hour" ? .fiveHour : .week
    guard let p = LimitHistory.pace(snapshots(i["snapshots"]), limit: kind, now: date(i["now"]) ?? t0) else { return NSNull() }
    return ["percentNow": p.percentNow, "perHour": p.perHour, "points": p.points, "spanSeconds": p.span, "projectedAtReset": p.projectedAtReset,
            "resetsAt": p.resets.timeIntervalSince1970, "reachesAt": epoch(p.reachesAt)] as [String: Any]
}

func opPaceHolds(_ i: [String: Any]) -> Any {
    let m = PaceMark(projected: num(i["projected"]) ?? 0, reaches: date(i["reachesAt"]), resets: date(i["resetsAt"]))
    return ["holds": m.holds(percent: num(i["percent"]), resets: date(i["limitResetsAt"]), at: date(i["now"]) ?? t0), "over": m.over] as [String: Any]
}

func levelWord(_ l: ClaudeStatus.Level) -> String { l.rawValue }
func opClaudeStatusParse(_ i: [String: Any]) -> Any {
    let fetched = date(i["now"]) ?? t0
    guard let data = body(i, "feed"), let s = ClaudeStatus.parse(data, now: fetched) else { return NSNull() }
    let at = date(i["at"]) ?? fetched
    var inc: Any = NSNull()
    if let x = s.incident { inc = ["name": x.name, "status": x.status, "startedAt": epoch(x.startedAt)] as [String: Any] }
    return ["overall": levelWord(s.overall), "overallText": j(s.overallText), "claudeCode": levelWord(s.claudeCode), "claudeAI": levelWord(s.claudeAI),
            "api": levelWord(s.api), "incident": inc, "hasProblem": s.hasProblem, "isOutage": s.isOutage, "stale": s.isStale(now: at),
            // (cl_audit's own sentences are not pinned: only whether there is one)
            "hasProblemText": s.readersProblem(now: at) != nil, "hasFailureReason": s.failureReason(now: at) != nil] as [String: Any]
}

func opClaudeStatusBackoff(_ i: [String: Any]) -> Any { ["seconds": ClaudeStatusPoller.backoff(Int(num(i["failures"]) ?? 0))] as [String: Any] }
func opServiceSide(_ i: [String: Any]) -> Any { ["serviceSide": OldNumbers.serviceSide(str(i["state"]) ?? "")] as [String: Any] }

let operations: [String: ([String: Any]) -> Any] = [
    "usage.parse": opUsageParse, "usage.claude_code": opUsageClaudeCode,
    "profile.parse": opProfileParse, "plan.size": opPlanSize,
    "seat.key": opSeatKey, "seat.compare": opSeatCompare, "seat.group": opSeatGroup, "reader.belongs": opReaderBelongs,
    "reader.script": opReaderScript,
    "limit.current": opLimitCurrent, "limit.full": opLimitFull, "limit.blocker": opLimitBlocker, "limit.has_five_hour": opLimitHasFiveHour,
    "age.thresholds": opAgeThresholds, "record.decode": opRecordDecode, "record.shown": opRecordShown, "credits.old": opCreditsOld,
    "pace.compute": opPaceCompute, "pace.holds": opPaceHolds,
    "claude_status.parse": opClaudeStatusParse, "claude_status.backoff": opClaudeStatusBackoff, "claude_status.service_side": opServiceSide,
]

// MARK: comparing

func describe(_ v: Any) -> String {
    if v is NSNull { return "null" }
    if let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys]), let s = String(data: d, encoding: .utf8) { return s }
    return "\(v)"
}

/// What `expected` says must hold of `actual`. An object in `expected` names only the keys that are asserted (a key `actual`
/// has that `expected` doesn't name is not looked at); an absent key and null are the same; arrays match in length and in
/// each element; numbers match within 1e-6 (relative above 1).
func diff(_ expected: Any, _ actual: Any, _ path: String, _ out: inout [String]) {
    if expected is NSNull {
        if !(actual is NSNull) { out.append("\(path): expected null, got \(describe(actual))") }
        return
    }
    if let e = expected as? [String: Any] {
        guard let a = actual as? [String: Any] else { out.append("\(path): expected an object, got \(describe(actual))"); return }
        for (k, v) in e { diff(v, a[k] ?? NSNull(), path + "." + k, &out) }
        return
    }
    if let e = expected as? [Any] {
        guard let a = actual as? [Any] else { out.append("\(path): expected an array, got \(describe(actual))"); return }
        if e.count != a.count { out.append("\(path): expected \(e.count) items, got \(a.count): \(describe(actual))"); return }
        for (n, pair) in zip(e, a).enumerated() { diff(pair.0, pair.1, "\(path)[\(n)]", &out) }
        return
    }
    if isBool(expected) {
        if !(isBool(actual) && bool(expected) == bool(actual)) { out.append("\(path): expected \(describe(expected)), got \(describe(actual))") }
        return
    }
    if let e = num(expected) {
        guard !isBool(actual), let a = num(actual), abs(e - a) <= 1e-6 * max(1, abs(e)) else {
            out.append("\(path): expected \(describe(expected)), got \(describe(actual))"); return
        }
        return
    }
    if let e = expected as? String {
        if (actual as? String) != e { out.append("\(path): expected \(describe(expected)), got \(describe(actual))") }
        return
    }
    out.append("\(path): an expected value of a kind the suite doesn't know: \(expected)")
}

/// The result as JSON would carry it (what another program would see).
func roundTrip(_ v: Any) -> Any {
    guard JSONSerialization.isValidJSONObject(v) || v is String || v is NSNull,
          let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]),
          let back = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) else { return "<not JSON: \(v)>" }
    return back
}

// MARK: loading and running

func lineCount(_ path: String) -> Int? {
    (try? String(contentsOfFile: path, encoding: .utf8)).map { $0.split(separator: "\n", omittingEmptySubsequences: false).count }
}
/// The repository: Contract/cases is two folders down from it.
let repoRoot = ((casesFolder as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent

/// A source in the vendored cl_kit is written `Vendor/cl_kit/…` so it survives a bump: the tag is the first word of Vendor/CL_KIT.
let kitTag = ((try? String(contentsOfFile: repoRoot + "/Vendor/CL_KIT", encoding: .utf8)) ?? "").split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init) ?? ""
func sourcePath(_ file: String) -> String {
    file.hasPrefix("Vendor/cl_kit/") ? "Vendor/cl_kit-\(kitTag)/" + file.dropFirst("Vendor/cl_kit/".count) : file
}

let fm = FileManager.default
let files = ((try? fm.contentsOfDirectory(atPath: casesFolder)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
check(!files.isEmpty, "no case files in \(casesFolder)")
var seenIDs = Set<String>()
var perFile: [(String, Int)] = []
var usedOps = Set<String>()
for name in files {
    guard let data = fm.contents(atPath: casesFolder + "/" + name), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let cases = root["cases"] as? [[String: Any]] else { check(false, "\(name): not a case file (an object with a \"cases\" array)"); continue }
    check(num(root["format"]) == 1, "\(name): \"format\" must be 1")
    check(!(str(root["describes"]) ?? "").isEmpty, "\(name): \"describes\" is missing")
    var n = 0
    for c in cases {
        let id = str(c["id"]) ?? "?"
        let tag = "\(name) \(id)"
        for k in ["id", "rule", "source", "op", "input", "expected"] { if c[k] == nil { check(false, "\(tag): \"\(k)\" is missing") } }
        check(seenIDs.insert(id).inserted, "\(tag): the id is used twice")
        // "source" names where the rule is already checked in cl_audit's own suites: a file and a line that is there
        if let src = str(c["source"]), let colon = src.lastIndex(of: ":"), let line = Int(src[src.index(after: colon)...]) {
            let file = String(src[..<colon])
            check(file.hasPrefix("Checks/") || file.hasPrefix("Sources/") || file.hasPrefix("Vendor/cl_kit/"),
                  "\(tag): source \(src) is not in Checks/, Sources/ or Vendor/cl_kit/ (a vendored file is cited as Vendor/cl_kit/…, not by its tag)")
            check(!kitTag.isEmpty || !file.hasPrefix("Vendor/"), "\(tag): Vendor/CL_KIT names no tag")
            check((lineCount(repoRoot + "/" + sourcePath(file)) ?? 0) >= line && line > 0, "\(tag): source \(src) is not a line of that file")
        } else { check(false, "\(tag): source must be <file>:<line>") }
        guard let op = str(c["op"]), let run = operations[op] else { check(false, "\(tag): unknown op \(str(c["op"]) ?? "nil")"); continue }
        usedOps.insert(op)
        let actual = roundTrip(run(obj(c["input"])))
        var problems: [String] = []
        diff(c["expected"] ?? NSNull(), actual, "expected", &problems)
        if problems.isEmpty { casesPassed += 1 } else { casesFailed += 1; print("FAIL \(tag) (\(str(c["rule"]) ?? "")):"); problems.forEach { print("    \($0)") } }
        n += 1
    }
    perFile.append((name, n))
}
for (name, n) in perFile { print("  \(name): \(n) cases") }
let unused = Set(operations.keys).subtracting(usedOps)
check(unused.isEmpty, "operations no case uses: \(unused.sorted())")
print("contract: \(casesPassed) of \(perFile.map(\.1).reduce(0, +)) cases passed, \(casesFailed) failed, in \(perFile.count) files; structural checks: \(passed) passed, \(failed) failed")
exit(failed == 0 && casesFailed == 0 ? 0 : 1)
