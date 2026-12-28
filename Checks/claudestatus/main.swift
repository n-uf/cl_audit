// Claude's own service status (Sources/ClaudeStatus.swift, ClaudeStatusPoller.swift): the feed's JSON read into the model, the
// poll's timing and what it keeps, the record's optional field, and the words a failed usage read gets. Fixture JSON only, shaped
// like Statuspage's summary.json; the poll's fetch is a closure here, so nothing touches the network.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/claudestatus/home (Checks/run.sh sets and guards it).
import AppKit
import Foundation
import ProfileCore
@testable import UsageDockChecks

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/claudestatus/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}

let now = Date(timeIntervalSince1970: 1_800_000_000)

// MARK: fixtures

/// A component as the summary lists it.
func component(_ name: String, _ status: String = "operational", group: Bool = false) -> String {
    "{\"id\":\"c\(abs(name.hashValue) % 100000)\",\"name\":\"\(name)\",\"status\":\"\(status)\",\"group\":\(group),\"position\":1}"
}
func incident(_ name: String, status: String = "investigating", impact: String = "minor", started: String = "2026-12-03T10:15:00.000-08:00",
              components: [String] = ["Claude Code"]) -> String {
    let cs = components.map { "{\"name\":\"\($0)\",\"status\":\"degraded_performance\"}" }.joined(separator: ",")
    return "{\"id\":\"i1\",\"name\":\"\(name)\",\"status\":\"\(status)\",\"impact\":\"\(impact)\",\"started_at\":\"\(started)\",\"created_at\":\"\(started)\",\"components\":[\(cs)]}"
}
func summary(indicator: String = "none", description: String = "All Systems Operational", components: [String], incidents: [String] = []) -> Data {
    Data("{\"page\":{\"id\":\"p\",\"name\":\"Claude\"},\"status\":{\"indicator\":\"\(indicator)\",\"description\":\"\(description)\"},\"components\":[\(components.joined(separator: ","))],\"incidents\":[\(incidents.joined(separator: ","))],\"scheduled_maintenances\":[]}".utf8)
}
let normal = [component("claude.ai"), component("platform.claude.com"), component("Claude API (api.anthropic.com)"),
              component("Claude Code"), component("Claude for Government")]

// MARK: all operational

let ok = ClaudeStatus.parse(summary(components: normal), now: now)
check(ok != nil && ok?.overall == .operational && ok?.overallText == "All Systems Operational", "all operational: the overall indicator and the page's words")
check(ok?.claudeCode == .operational && ok?.claudeAI == .operational && ok?.api == .operational && ok?.incident == nil, "all operational: the three parts fine, no incident")
check(ok?.fetchedAt == now && ok?.readersProblem(now: now) == nil && ok?.failureReason(now: now) == nil, "all operational: no problem, no failure reason")

// MARK: a degraded component

let degraded = ClaudeStatus.parse(summary(indicator: "minor", description: "Minor Service Outage",
    components: [component("claude.ai"), component("Claude API (api.anthropic.com)"), component("Claude Code", "degraded_performance")],
    incidents: [incident("Elevated errors on Claude Code")]), now: now)
check(degraded?.overall == .degraded && degraded?.claudeCode == .degraded && degraded?.api == .operational && degraded?.claudeAI == .operational,
      "degraded: Claude Code degraded, the others fine, overall minor")
check(degraded?.incident?.name == "Elevated errors on Claude Code" && degraded?.incident?.status == "investigating", "degraded: the incident's name and status")
let started = degraded?.incident?.startedAt
check(started.map { abs($0.timeIntervalSince1970 - 1_796_321_700) < 1 } == true, "degraded: the incident's start time, from an ISO time with fractions and an offset (got \(String(describing: started)))")
check(degraded?.failureReason(now: now) == "Claude reports a problem: Elevated errors on Claude Code", "degraded: the failure reason names the incident")
// no incident listed: the part and how
let noIncident = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance"), component("Claude API (api.anthropic.com)")]), now: now)
check(noIncident?.failureReason(now: now) == "Claude reports a problem: Claude Code is slower than usual", "degraded with no incident listed: the part is named")
// only claude.ai has the problem: not what a usage read needs
let aiOnly = ClaudeStatus.parse(summary(indicator: "minor", components: [component("claude.ai", "partial_outage"), component("Claude Code"), component("Claude API (api.anthropic.com)")],
                                        incidents: [incident("claude.ai login errors", components: ["claude.ai"])]), now: now)
check(aiOnly?.claudeAI == .partialOutage && aiOnly?.claudeCode == .operational && aiOnly?.hasProblem == true
      && aiOnly?.failureReason(now: now) == "Claude reports a problem: claude.ai login errors",
      "a claude.ai problem counts: the sketch's three parts are Claude Code, claude.ai and the API")
// the page's overall indicator alone is not a problem (it also covers the Console, the cloud platforms and Government)
let overallOnly = ClaudeStatus.parse(summary(indicator: "major", components: [component("claude.ai"), component("Claude Code"), component("Claude API (api.anthropic.com)"),
                                                                              component("platform.claude.com", "major_outage")]), now: now)
check(overallOnly?.overall == .partialOutage && overallOnly?.hasProblem == false && overallOnly?.notice(now: now) == nil, "the overall indicator and other components are ignored")

// MARK: a major outage with an incident

let major = ClaudeStatus.parse(summary(indicator: "critical", description: "Major System Outage",
    components: [component("claude.ai", "major_outage"), component("Claude API (api.anthropic.com)", "major_outage"), component("Claude Code", "partial_outage")],
    incidents: [incident("Minor docs problem", impact: "none", components: ["platform.claude.com"]),
                incident("API unavailable", status: "identified", impact: "critical", started: "2026-12-03T09:00:00Z", components: ["Claude API (api.anthropic.com)", "Claude Code"]),
                incident("Old thing", status: "resolved", impact: "critical", components: ["Claude Code"])]), now: now)
check(major?.overall == .majorOutage && major?.api == .majorOutage && major?.claudeCode == .partialOutage && major?.claudeAI == .majorOutage, "major outage: every part's level")
check(major?.incident?.name == "API unavailable" && major?.incident?.status == "identified", "major outage: the incident that touches the API and Claude Code and has the worst impact, not a resolved one")
check(major?.failureReason(now: now) == "Claude reports an outage: API unavailable" && major?.isOutage == true, "major outage: the failure reason says an outage")
check(ClaudeStatus.parse(summary(indicator: "maintenance", components: [component("Claude Code", "under_maintenance")]), now: now)?.readersProblem(now: now) == nil,
      "planned maintenance is no problem")

// MARK: a renamed or missing component is unknown, never an outage

let renamed = ClaudeStatus.parse(summary(indicator: "minor", components: [component("claude.ai"), component("Claude API (api.anthropic.com)"), component("Code assistant", "major_outage")]), now: now)
check(renamed?.claudeCode == .unknown && renamed?.claudeAI == .operational && renamed?.api == .operational, "renamed Claude Code: unknown, the others as they are")
check(renamed?.readersProblem(now: now) == nil && renamed?.failureReason(now: now) == nil, "renamed component: no false outage")
let missing = ClaudeStatus.parse(summary(indicator: "none", components: []), now: now)
check(missing?.claudeCode == .unknown && missing?.claudeAI == .unknown && missing?.api == .unknown && missing?.overall == .operational, "no components at all: all three unknown, overall as the page says")
let oddWord = ClaudeStatus.parse(summary(indicator: "sideways", components: [component("Claude Code", "on_fire")]), now: now)
check(oddWord?.overall == .unknown && oddWord?.claudeCode == .unknown && oddWord?.readersProblem(now: now) == nil, "a word we don't know is unknown, not a problem")
let groups = ClaudeStatus.parse(summary(components: [component("Claude Code", "major_outage", group: true), component("Claude Code", "operational")]), now: now)
check(groups?.claudeCode == .operational, "a group header with the name is not the component")
let twice = ClaudeStatus.parse(summary(components: [component("Claude Code", "operational"), component("Claude Code CLI", "degraded_performance")]), now: now)
check(twice?.claudeCode == .degraded, "two entries for one part: the worst")
let longName = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")],
    incidents: [incident("Errors\\non\\t Claude    Code " + String(repeating: "x", count: 300))]), now: now)
check((longName?.incident?.name.count ?? 999) <= 120 && longName?.incident?.name.hasPrefix("Errors on Claude Code") == true && longName?.incident?.name.contains("\n") == false,
      "an incident's name is one short line")

// MARK: malformed

for (what, bytes) in [("not JSON", Data("<html>502 Bad Gateway</html>".utf8)), ("empty", Data()), ("truncated", Data("{\"status\":{\"indicator\":\"no".utf8)),
                      ("a list", Data("[1,2]".utf8)), ("no status object", Data("{\"components\":[]}".utf8)), ("status not an object", Data("{\"status\":\"ok\"}".utf8))] {
    check(ClaudeStatus.parse(bytes, now: now) == nil, "malformed (\(what)): not a status")
}
check(ClaudeStatus.parse(Data("{\"status\":{\"indicator\":\"none\"},\"components\":[{\"name\":5},7,null,{\"status\":\"x\"}],\"incidents\":[3,{\"name\":null}]}".utf8), now: now)?.overall == .operational,
      "odd entries inside a good summary are skipped")

// MARK: staleness

let fresh = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")], incidents: [incident("Elevated errors on Claude Code")]), now: now)!
check(!fresh.isStale(now: now) && !fresh.isStale(now: now.addingTimeInterval(30 * 60)) && fresh.isStale(now: now.addingTimeInterval(30 * 60 + 1)), "stale after 30 minutes")
check(fresh.failureReason(now: now.addingTimeInterval(29 * 60)) != nil && fresh.failureReason(now: now.addingTimeInterval(31 * 60)) == nil && fresh.readersProblem(now: now.addingTimeInterval(31 * 60)) == nil,
      "a stale status gives no failure reason")

// MARK: the poll

/// A poll whose fetch answers from a script of results; `calls` counts the fetches and `requests` keeps them.
final class Script {
    var answers: [(Data?, Int, Error?)] = []
    var calls = 0
    var requests: [URLRequest] = []
    var holdAnswer = false
    var held: ((Data?, HTTPURLResponse?, Error?) -> Void)?
    lazy var poller = ClaudeStatusPoller { [unowned self] req, done in
        self.calls += 1; self.requests.append(req)
        var next: (Data?, Int, Error?) = (nil, 0, URLError(.timedOut))
        if !self.answers.isEmpty { next = self.answers.removeFirst() }
        let (d, code, e) = next
        let resp = HTTPURLResponse(url: req.url!, statusCode: code == 0 ? 200 : code, httpVersion: nil, headerFields: nil)
        if self.holdAnswer { self.held = done } else { done(d, e == nil ? resp : nil, e) }
    }
}
let good = summary(components: normal), bad = summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")], incidents: [incident("Elevated errors on Claude Code")])
let s = Script()
s.answers = [(good, 200, nil), (bad, 200, nil), (nil, 0, URLError(.notConnectedToInternet)), (Data("oops".utf8), 200, nil), (Data("{}".utf8), 503, nil),
             (Data("{}".utf8), 503, nil), (good, 200, nil), (bad, 200, nil)]
let p = s.poller
check(p.status == nil && p.failures == 0, "the poll's state is unknown until the first good fetch")
p.tick(now: now)
check(s.calls == 1 && p.status?.overall == .operational && p.status?.fetchedAt == now, "the first tick fetches at once and keeps the answer")
// at most every 5 minutes
p.tick(now: now.addingTimeInterval(60)); p.tick(now: now.addingTimeInterval(299))
check(s.calls == 1, "no second fetch inside 5 minutes")
p.tick(now: now.addingTimeInterval(300))
check(s.calls == 2 && p.status?.overall == .degraded && p.status?.incident?.name == "Elevated errors on Claude Code", "the next fetch at 5 minutes replaces the state")
let lastGood = p.status
// a failed fetch keeps the last good state, and waits longer, then longer
p.tick(now: now.addingTimeInterval(600))
check(s.calls == 3 && p.status == lastGood && p.failures == 1, "a fetch error keeps the last good state")
p.tick(now: now.addingTimeInterval(659))
check(s.calls == 3, "after one failure, a minute before the next try (the network may only be waking)")
p.tick(now: now.addingTimeInterval(660))
check(s.calls == 4 && p.status == lastGood && p.failures == 2, "a reply that isn't a summary is a failure and keeps the state")
p.tick(now: now.addingTimeInterval(660 + 599))
check(s.calls == 4, "after two failures in a row, 10 minutes")
p.tick(now: now.addingTimeInterval(660 + 600))
check(s.calls == 5 && p.status == lastGood && p.failures == 3, "an HTTP 503 is a failure and keeps the state")
p.tick(now: now.addingTimeInterval(1260 + 1199))
check(s.calls == 5, "after three, 20 minutes")
p.tick(now: now.addingTimeInterval(1260 + 1200))
check(s.calls == 6 && p.failures == 4 && p.nextAt == now.addingTimeInterval(2460 + 1800), "the wait is capped at 30 minutes")
// the kept state ages: 30 minutes after its fetch it is stale, with no further fetch needed
check(p.status?.isStale(now: now.addingTimeInterval(300 + 31 * 60)) == true && p.status?.failureReason(now: now.addingTimeInterval(300 + 31 * 60)) == nil,
      "the kept state is marked stale after 30 minutes")
// a good fetch ends the backoff
let again = now.addingTimeInterval(2460 + 1800)
p.tick(now: again)
check(s.calls == 7 && p.failures == 0 && p.status?.overall == .operational && p.nextAt == again.addingTimeInterval(300), "a good fetch resets the backoff to 5 minutes")
// one fetch at a time
let held = Script(); held.answers = [(good, 200, nil)]; held.holdAnswer = true
held.poller.tick(now: now); held.poller.tick(now: now.addingTimeInterval(1000))
check(held.calls == 1, "no second fetch while one is out")
held.held?(good, HTTPURLResponse(url: ClaudeStatus.feedURL, statusCode: 200, httpVersion: nil, headerFields: nil), nil)
check(held.poller.status?.overall == .operational, "its answer is kept when it comes")

// the request: a plain GET to the one feed, nothing of ours in it
let req = s.requests[0]
check(req.url == URL(string: "https://status.claude.com/api/v2/summary.json") && req.httpMethod == "GET", "the request is a GET of status.claude.com's summary feed")
check(req.httpShouldHandleCookies == false && req.value(forHTTPHeaderField: "Cookie") == nil && req.value(forHTTPHeaderField: "Authorization") == nil && req.httpBody == nil,
      "no cookies, no credentials, no body")
check(req.timeoutInterval <= 15, "a short timeout")
let headers = (req.allHTTPHeaderFields ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: "\n").lowercased()
// (whoever runs this: the account's own short and full name, never one written down here)
let person = [NSUserName(), NSFullUserName()].map { $0.lowercased() }.filter { !$0.isEmpty }
check(!person.isEmpty && req.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0 (Macintosh)"
      && !(["cl_audit", "usage-dock", "claude", "n-uf"] + person).contains { headers.contains($0) },
      "a generic User-Agent, no names in the headers")

// MARK: the record carries it

var rec = StatusRecord(state: "rateLimited"); rec.claudeStatus = degraded
let bytes = StatusCodec.encode(rec)
let back = bytes.flatMap(StatusCodec.decode)
check(back?.claudeStatus == degraded?.drawable(now: Date()) && back?.claudeStatus?.incident?.name == "Elevated errors on Claude Code",
      "the status survives the record's codec")
// (the encode above used a fixture time in 2027: well inside a hundred years)
check(StatusCodec.decode(Data("{\"state\":\"ok\"}".utf8))?.claudeStatus == nil, "a record from before the field decodes with it empty")
check(StatusCodec.encode(StatusRecord(state: "ok")).flatMap { String(data: $0, encoding: .utf8) }?.contains("claudeStatus") == false, "no status: the field is left out of the bytes")
let hostile = "{\"state\":\"ok\",\"claudeStatus\":{\"overall\":\"operational\",\"claudeCode\":\"warp\",\"claudeAI\":\"operational\",\"api\":\"operational\",\"fetchedAt\":1e15}}"
check(StatusCodec.decode(Data(hostile.utf8))?.claudeStatus == nil, "an absurd fetch time drops the status")
let odd = "{\"state\":\"ok\",\"claudeStatus\":{\"overall\":\"new-word\",\"claudeCode\":\"warp\",\"claudeAI\":\"operational\",\"api\":\"operational\",\"fetchedAt\":1800000000,\"incident\":{\"name\":\"A\\nB\",\"status\":\"x\",\"startedAt\":1e15}}}"
let oddBack = StatusCodec.decode(Data(odd.utf8))?.claudeStatus
check(oddBack?.overall == .unknown && oddBack?.claudeCode == .unknown && oddBack?.incident?.name == "A B" && oddBack?.incident?.startedAt == nil,
      "an unknown word reads as unknown, an incident's name is one line, an absurd start time is left out")

// MARK: the failure reason in the old-numbers lines

let soon = now.addingTimeInterval(110)
let st = fresh   // fetched at `now`, Claude Code degraded, an incident named
check(OldNumbers.failedLine(state: "rateLimited", nextTry: soon, now: now) == "Last refresh failed: usage service busy · next try in 2 min", "without a status: the existing words, unchanged")
check(OldNumbers.failedLine(state: "rateLimited", nextTry: soon, claude: st, now: now)
      == "Last refresh failed · Claude reports a problem: Elevated errors on Claude Code · next try in 2 min", "a busy service while Claude reports a problem: that is the reason, with the title")
check(OldNumbers.failedLine(state: "failed(\"HTTP 500\")", nextTry: nil, claude: st, now: now) == "Last refresh failed · Claude reports a problem: Elevated errors on Claude Code",
      "an HTTP error: the same")
check(OldNumbers.reason(state: "rateLimited", nextTry: soon, claude: st, now: now) == "Claude reports a problem: Elevated errors on Claude Code · next try in 2 min", "the amber line's reason")
check(OldNumbers.line(from: now.addingTimeInterval(-3600), state: "rateLimited", nextTry: soon, claude: st, now: now).hasSuffix(" · Claude reports a problem: Elevated errors on Claude Code · next try in 2 min"),
      "the amber line says it too, with the next try after \" · \"")
check(OldNumbers.reason(state: "rateLimited", nextTry: soon, now: now) == "the usage service is busy, next try in 2 min", "(the usage-service sentence keeps its comma)")
check(OldNumbers.failedLine(state: "failed(\"offline\")", nextTry: nil, claude: st, now: now) == "Last refresh failed: no internet", "no connection: no internet, whatever Claude says")
check(["ok", "idle", "expired", "noLogin", "denied", "unreadable"].allSatisfy { OldNumbers.failedLine(state: $0, nextTry: soon, claude: st, now: now) == nil }, "a sign-in state or no failure: no failed line")
check(OldNumbers.reason(state: "expired", nextTry: soon, claude: st, now: now) == "the sign-in needs renewing"
      && OldNumbers.reason(state: "ok", nextTry: nil, claude: st, now: now) == nil, "a sign-in that ran out keeps its words, a good read has no reason")
check(OldNumbers.failedLine(state: "rateLimited", nextTry: soon, claude: st, now: now.addingTimeInterval(31 * 60)) == "Last refresh failed: usage service busy · next try in 2 min"
      || OldNumbers.failedLine(state: "rateLimited", nextTry: nil, claude: st, now: now.addingTimeInterval(31 * 60)) == "Last refresh failed: usage service busy",
      "a stale status says nothing: the existing words")
let fine = ok!
check(OldNumbers.failedLine(state: "rateLimited", nextTry: soon, claude: fine, now: now) == "Last refresh failed: usage service busy · next try in 2 min", "Claude fine: the existing words")
check(OldNumbers.failedLine(state: "rateLimited", nextTry: soon, claude: renamed, now: now) == "Last refresh failed: usage service busy · next try in 2 min", "a part not known: the existing words")

// MARK: the notice the screens draw (the sketch's four states)

var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
let at1410 = utc.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14, minute: 10))!
let at1432 = utc.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14, minute: 32))!
let t1410 = "2026-12-03T14:10:00Z"
let degradedAt = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")],
                                            incidents: [incident("Elevated errors on Claude Code", started: t1410)]), now: at1432)!
let nDegraded = degradedAt.notice(now: at1432, calendar: utc)
check(nDegraded?.kind == .problem && nDegraded?.hasMark == true
      && nDegraded?.text == "Claude reports a problem: Elevated errors on Claude Code · since 14:10", "degraded or partial: amber, the incident's title and when it started (got \(String(describing: nDegraded?.text)))")
let outageAt = ClaudeStatus.parse(summary(indicator: "critical", components: [component("claude.ai", "major_outage")],
                                          incidents: [incident("claude.ai is unavailable", impact: "critical", started: t1410, components: ["claude.ai"])]), now: at1432)!
let nOutage = outageAt.notice(now: at1432, calendar: utc)
check(nOutage?.kind == .outage && nOutage?.hasMark == true && nOutage?.text == "Claude reports an outage: claude.ai is unavailable · since 14:10", "major outage: red, \"an outage\" in the words")
check(degradedAt.notice(now: at1432.addingTimeInterval(31 * 60), calendar: utc) == nil, "a feed that can't be read (stale): no mark, no line")
check(ok!.notice(now: now) == nil && missing?.notice(now: now) == nil && renamed?.notice(now: now) == nil, "nothing reported, unknown or renamed: no mark and no line, never \"all fine\"")
let noStart = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")]), now: now)!
check(noStart.notice(now: now)?.text == "Claude reports a problem: Claude Code is slower than usual", "no incident listed: the part's own words, no time")

// resolved: the dot goes at once, the line stays, muted, for 30 minutes (the poll remembers the problem that ended)
let t = Script()
t.answers = [(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")], incidents: [incident("Elevated errors on Claude Code", started: t1410)]), 200, nil),
             (summary(components: normal), 200, nil), (summary(components: normal), 200, nil), (summary(components: normal), 200, nil),
             (summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")], incidents: [incident("Another thing", started: t1410)]), 200, nil)]
let tp = t.poller
tp.tick(now: at1432)
check(tp.status?.notice(now: at1432, calendar: utc)?.kind == .problem && tp.status?.resolved == nil, "a problem open: no resolved memory")
let wellAt = at1432.addingTimeInterval(300)
tp.tick(now: wellAt)
let nResolved = tp.status?.notice(now: wellAt, calendar: utc)
check(nResolved?.kind == .resolved && nResolved?.hasMark == false && nResolved?.text == "Claude resolved a problem at 14:37: Elevated errors on Claude Code",
      "resolved: no mark, the line says when and what (got \(String(describing: nResolved?.text)))")
tp.tick(now: wellAt.addingTimeInterval(300))
check(tp.status?.notice(now: wellAt.addingTimeInterval(300), calendar: utc)?.kind == .resolved && tp.status?.resolved?.at == wellAt, "a later good fetch keeps the resolved line, from when it ended")
check(tp.status?.notice(now: wellAt.addingTimeInterval(30 * 60), calendar: utc)?.kind == .resolved
      && tp.status?.notice(now: wellAt.addingTimeInterval(30 * 60 + 1), calendar: utc) == nil, "the resolved line stays 30 minutes and then goes")
tp.tick(now: wellAt.addingTimeInterval(600))
tp.tick(now: wellAt.addingTimeInterval(900))
check(tp.status?.notice(now: wellAt.addingTimeInterval(900), calendar: utc)?.kind == .problem && tp.status?.resolved == nil, "a new problem clears the resolved line")
// the resolved memory in the record, and a hostile one
let hostileResolved = "{\"state\":\"ok\",\"claudeStatus\":{\"overall\":\"operational\",\"claudeCode\":\"operational\",\"claudeAI\":\"operational\",\"api\":\"operational\",\"fetchedAt\":1800000000,\"resolved\":{\"name\":\"A\\nB\",\"at\":1e15}}}"
check(StatusCodec.decode(Data(hostileResolved.utf8))?.claudeStatus?.resolved == nil, "a resolved memory with an absurd time is dropped")

// the poll looks at once after a usage read fails (the sketch: once, if the last fetch is over a minute old)
let goodAnswer: (Data?, Int, Error?) = (good, 200, nil)
let q = Script(); q.answers = Array(repeating: goodAnswer, count: 8)
let qp = q.poller
qp.tick(now: now)
qp.reads(failing: ["a"], now: now.addingTimeInterval(30)); qp.tick(now: now.addingTimeInterval(30))
check(q.calls == 1, "a read fails within a minute of the last fetch: no extra fetch")
qp.reads(failing: [], now: now.addingTimeInterval(40))
qp.reads(failing: ["a"], now: now.addingTimeInterval(90)); qp.tick(now: now.addingTimeInterval(90))
check(q.calls == 2, "a read fails over a minute after the last fetch: it looks at once")
qp.reads(failing: ["a"], now: now.addingTimeInterval(200)); qp.tick(now: now.addingTimeInterval(200))
check(q.calls == 2, "one profile that keeps failing asks once, not at every tick")
qp.reads(failing: ["a"], now: now.addingTimeInterval(400)); qp.tick(now: now.addingTimeInterval(400))
check(q.calls == 3, "(the regular fetch every 5 minutes goes on)")
qp.reads(failing: ["a", "b"], now: now.addingTimeInterval(500)); qp.tick(now: now.addingTimeInterval(500))
check(q.calls == 4, "another profile failing too: the set grew, it looks at once")
qp.reads(failing: ["b"], now: now.addingTimeInterval(520)); qp.reads(failing: ["a", "b"], now: now.addingTimeInterval(600)); qp.tick(now: now.addingTimeInterval(600))
check(q.calls == 5, "a profile that recovered and fails again re-arms it")
qp.reads(failing: [], now: now.addingTimeInterval(610)); qp.reads(failing: ["c"], now: now.addingTimeInterval(700)); qp.tick(now: now.addingTimeInterval(700))
check(q.calls == 6, "the next run of failures looks again")
qp.forget()
check(qp.status == nil && qp.failures == 0, "forget (the setting off): nothing kept")

// MARK: the screens' values (ProfileShow) and the off switch

let me = "00000000-0000-4000-8000-000000000001"
let entry = AccountEntry(id: me, name: "Work", label: "WORK", configDir: home + "/work")
func readRecord(_ state: String, claude: ClaudeStatus?, readMinutesAgo: Double = 12) -> StatusRecord {
    var r = StatusRecord(state: state); r.loginEmail = "ann@example.com"; r.expectedEmail = "ann@example.com"
    r.fiveHour = 64; r.weekly = 78; r.fiveHourResets = now.addingTimeInterval(7800); r.weeklyResets = now.addingTimeInterval(61200)
    r.updatedAt = now.addingTimeInterval(-readMinutesAgo * 60); r.nextTry = now.addingTimeInterval(110); r.claudeStatus = claude
    return r
}
let live = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance")], incidents: [incident("Elevated errors on Claude Code", started: t1410)]), now: now)!
let goodRead = ProfileShow.of(entry, raw: readRecord("ok", claude: live), now: now)
check(goodRead.claudeNotice(now: now)?.kind == .problem && goodRead.claudeLine(now: now)?.text.hasPrefix("Claude reports a problem: Elevated errors on Claude Code") == true
      && goodRead.numbersLine(now: now) == nil && !goodRead.numbersLineSaysClaude(now: now), "a good read during an incident: the mark and its own line")
let failedRead = ProfileShow.of(entry, raw: readRecord("rateLimited", claude: live), now: now)
check(failedRead.claudeNotice(now: now)?.hasMark == true && failedRead.claudeLine(now: now) == nil && failedRead.numbersLineSaysClaude(now: now)
      && failedRead.numbersLine(now: now)?.text == "Last refresh failed · Claude reports a problem: Elevated errors on Claude Code · next try in 2 min",
      "a failed read during an incident: one line, not two (the mark stays) (got \(String(describing: failedRead.numbersLine(now: now)?.text)))")
let oldFailed = ProfileShow.of(entry, raw: readRecord("rateLimited", claude: live, readMinutesAgo: 43), now: now)
check(oldFailed.old(now: now)?.line.hasSuffix(" · Claude reports a problem: Elevated errors on Claude Code · next try in 2 min") == true && oldFailed.claudeLine(now: now) == nil,
      "old numbers: the amber line names the incident, and says it once")
let busy = ProfileShow.of(entry, raw: readRecord("rateLimited", claude: ok), now: now)
check(busy.claudeNotice(now: now) == nil && busy.numbersLine(now: now)?.text == "Last refresh failed: usage service busy · next try in 2 min", "no incident: the busy words stay")
let gone = ProfileShow.of(entry, raw: readRecord("ok", claude: nil), now: now)
check(gone.claudeNotice(now: now) == nil && gone.claudeLine(now: now) == nil, "a profile whose record has no status: nothing")
let wellNow = ClaudeStatus.parse(summary(components: normal), now: now)!.following(live, now: now)
let ended = ProfileShow.of(entry, raw: readRecord("ok", claude: wellNow), now: now)
check(ended.claudeNotice(now: now)?.kind == .resolved && ended.claudeNotice(now: now)?.hasMark == false && ended.claudeLine(now: now)?.kind == .resolved,
      "a resolved problem: no mark, its muted line stays")
// the off switch
ClaudeStatusSetting.set(false)
check(ProfileShow.of(entry, raw: readRecord("ok", claude: live), now: now).claudeNotice(now: now) == nil
      && ProfileShow.of(entry, raw: readRecord("rateLimited", claude: live), now: now).numbersLine(now: now)?.text == "Last refresh failed: usage service busy · next try in 2 min",
      "the setting off: no mark, no line, and a failed read keeps its usage-service words")
ClaudeStatusSetting.set(true)
check(ClaudeStatusSetting.on && ProfileShow.of(entry, raw: readRecord("ok", claude: live), now: now).claudeNotice(now: now) != nil, "on by default and after turning it on again")

// MARK: review fixes

// only the service's own failures get Claude's reason, never the Mac's
let signInGone = "failed(\"the sign-in to ask with is gone\")", timedOut = "failed(\"The request timed out.\")"
check(OldNumbers.failedLine(state: signInGone, nextTry: soon, claude: st, now: now) == "Last refresh failed · next try in 2 min"
      && OldNumbers.failedLine(state: timedOut, nextTry: soon, claude: st, now: now) == "Last refresh failed · next try in 2 min"
      && OldNumbers.reason(state: signInGone, nextTry: nil, claude: st, now: now) == "the last read failed"
      && OldNumbers.reason(state: timedOut, nextTry: nil, claude: st, now: now) == "the last read failed",
      "a sign-in that is gone or a timeout is the Mac's, not Claude's: the status isn't blamed")
for state in ["failed(\"A server with the specified hostname could not be found.\")", "failed(\"The network connection was lost.\")",
              "failed(\"A TLS error caused the secure connection to fail.\")", "failed(\"HTTP 404\")", "failed(\"HTTP 401\")", "failed(\"HTTP 5\")", "failed(\"HTTP 5xx\")",
              "failed(\"offline\")", "expired", "noLogin", "ok"] {
    check(!OldNumbers.serviceSide(state) && !OldNumbers.claudeSays(state: state, claude: st, now: now), "not the service's side: \(state)")
}
for state in ["rateLimited", "failed(\"HTTP 500\")", "failed(\"HTTP 503\")", "failed(\"HTTP 529\")", "failed(\"unexpected reply\")"] {
    check(OldNumbers.serviceSide(state) && OldNumbers.claudeSays(state: state, claude: st, now: now), "the service's side: \(state)")
}

// a record's claudeStatus of another shape never blanks the record
for (what, json) in [("a dropped field", "{\"state\":\"ok\",\"claudeStatus\":{\"overall\":\"x\"}}"),
                     ("a string", "{\"state\":\"ok\",\"claudeStatus\":\"junk\"}"), ("a number", "{\"state\":\"ok\",\"claudeStatus\":5}"),
                     ("a null", "{\"state\":\"ok\",\"claudeStatus\":null}"), ("a list", "{\"state\":\"ok\",\"claudeStatus\":[1,2]}"),
                     ("a null level and incident", "{\"state\":\"ok\",\"claudeStatus\":{\"overall\":null,\"claudeCode\":null,\"incident\":null}}")] {
    let r = StatusCodec.decode(Data(json.utf8))
    check(r != nil && r?.state == "ok" && r?.claudeStatus == nil, "the record decodes with claudeStatus empty: \(what)")
}
let nullStatus = "{\"state\":\"ok\",\"fiveHour\":12,\"claudeStatus\":{\"overall\":\"degraded\",\"claudeCode\":\"degraded\",\"claudeAI\":\"operational\",\"api\":\"operational\",\"fetchedAt\":1800000000,\"incident\":{\"name\":\"Errors\",\"status\":null,\"startedAt\":\"soon\"},\"resolved\":{\"name\":3}}}"
let nullBack = StatusCodec.decode(Data(nullStatus.utf8))
check(nullBack?.fiveHour == 12 && nullBack?.claudeStatus?.incident?.name == "Errors" && nullBack?.claudeStatus?.incident?.status == "investigating"
      && nullBack?.claudeStatus?.incident?.startedAt == nil && nullBack?.claudeStatus?.resolved == nil && nullBack?.claudeStatus?.claudeCode == .degraded,
      "a null status, a time of another shape and a bad resolved memory are left out, the rest kept")
check(StatusCodec.decode(Data("{\"state\":\"ok\",\"claudeStatus\":{\"fetchedAt\":1800000000,\"incident\":{\"status\":\"x\"}}}".utf8))?.claudeStatus?.incident == nil,
      "an incident with no name is left out")

// an incident is named only if it touches a part that has the problem
let consoleOnly = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance"), component("platform.claude.com")],
    incidents: [incident("Console sign-in errors", impact: "major", components: ["platform.claude.com"])]), now: now)
check(consoleOnly?.incident == nil && consoleOnly?.failureReason(now: now) == "Claude reports a problem: Claude Code is slower than usual",
      "an incident on the Console isn't named for a Claude Code problem: the part's own words")
let both = ClaudeStatus.parse(summary(indicator: "minor", components: [component("Claude Code", "degraded_performance"), component("platform.claude.com")],
    incidents: [incident("Console sign-in errors", impact: "critical", components: ["platform.claude.com"]), incident("Elevated errors on Claude Code", impact: "minor")]), now: now)
check(both?.incident?.name == "Elevated errors on Claude Code", "the incident that touches the part with the problem is named, whatever else is open")
// a part with no problem and an incident that touches only it
let wellButIncident = ClaudeStatus.parse(summary(components: [component("Claude Code")], incidents: [incident("Elevated errors on Claude Code")]), now: now)
check(wellButIncident?.incident == nil && wellButIncident?.notice(now: now) == nil, "an incident on a part that reads operational: no problem, no name")

// the cap, and the poll's records
check(ClaudeStatus.parse(Data(count: ClaudeStatus.maxBytes + 1), now: now) == nil, "a body over the cap isn't parsed")
let r1 = Script(); r1.answers = [(good, 200, nil), (good, 200, nil), (good, 200, nil), (bad, 200, nil)]
let rp = r1.poller
check(rp.forRecords() == nil, "records: nothing before the first fetch")
rp.tick(now: now)
let first = rp.forRecords()
rp.tick(now: now.addingTimeInterval(300))
check(rp.status?.fetchedAt == now.addingTimeInterval(300) && rp.forRecords() == first && rp.forRecords()?.fetchedAt == now, "records: the same value while its content hasn't changed")
rp.tick(now: now.addingTimeInterval(900))
check(rp.forRecords()?.fetchedAt == now.addingTimeInterval(900), "records: renewed after 15 minutes, inside the 30 of staleness")
rp.tick(now: now.addingTimeInterval(1200))
check(rp.forRecords()?.overall == .degraded && rp.forRecords()?.fetchedAt == now.addingTimeInterval(1200), "records: a change is written at once")
check(ClaudeStatusPoller.backoff(0) == 300 && ClaudeStatusPoller.backoff(1) == 60 && ClaudeStatusPoller.backoff(2) == 600 && ClaudeStatusPoller.backoff(3) == 1200
      && ClaudeStatusPoller.backoff(9) == 1800, "the backoff: a minute, 10, 20, then 30 minutes")

print("checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
