// Claude's own service status (Sources/ClaudeStatus.swift, ClaudeStatusPoller.swift): the feed's JSON read into the model, the
// poll's timing and what it keeps, the record's optional field, and the words a failed usage read gets. Fixture JSON only, shaped
// like Statuspage's summary.json; the poll's fetch is a closure here, so nothing touches the network.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/claudestatus/home (Checks/run.sh sets and guards it).
import AppKit
import Foundation
import ProfileCore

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
check(aiOnly?.claudeAI == .partialOutage && aiOnly?.readersProblem(now: now) == nil, "a claude.ai-only problem is no reason for a failed usage read")

// MARK: a major outage with an incident

let major = ClaudeStatus.parse(summary(indicator: "critical", description: "Major System Outage",
    components: [component("claude.ai", "major_outage"), component("Claude API (api.anthropic.com)", "major_outage"), component("Claude Code", "partial_outage")],
    incidents: [incident("Minor docs problem", impact: "none", components: ["platform.claude.com"]),
                incident("API unavailable", status: "identified", impact: "critical", started: "2026-12-03T09:00:00Z", components: ["Claude API (api.anthropic.com)", "Claude Code"]),
                incident("Old thing", status: "resolved", impact: "critical", components: ["Claude Code"])]), now: now)
check(major?.overall == .majorOutage && major?.api == .majorOutage && major?.claudeCode == .partialOutage && major?.claudeAI == .majorOutage, "major outage: every part's level")
check(major?.incident?.name == "API unavailable" && major?.incident?.status == "identified", "major outage: the incident that touches the API and Claude Code and has the worst impact, not a resolved one")
check(major?.failureReason(now: now) == "Claude reports a problem: API unavailable", "major outage: the failure reason")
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
             (good, 200, nil), (bad, 200, nil)]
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
p.tick(now: now.addingTimeInterval(600 + 599))
check(s.calls == 3, "after one failure, 10 minutes before the next try")
p.tick(now: now.addingTimeInterval(600 + 600))
check(s.calls == 4 && p.status == lastGood && p.failures == 2, "a reply that isn't a summary is a failure and keeps the state")
p.tick(now: now.addingTimeInterval(1200 + 1199))
check(s.calls == 4, "after two failures, 20 minutes")
p.tick(now: now.addingTimeInterval(1200 + 1200))
check(s.calls == 5 && p.status == lastGood && p.failures == 3, "an HTTP 503 is a failure and keeps the state")
check(p.nextAt == now.addingTimeInterval(2400 + 1800), "the wait is capped at 30 minutes")
// the kept state ages: 30 minutes after its fetch it is stale, with no further fetch needed
check(p.status?.isStale(now: now.addingTimeInterval(300 + 31 * 60)) == true && p.status?.failureReason(now: now.addingTimeInterval(300 + 31 * 60)) == nil,
      "the kept state is marked stale after 30 minutes")
// a good fetch ends the backoff
let again = now.addingTimeInterval(2400 + 1800)
p.tick(now: again)
check(s.calls == 6 && p.failures == 0 && p.status?.overall == .operational && p.nextAt == again.addingTimeInterval(300), "a good fetch resets the backoff to 5 minutes")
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
check(req.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0 (Macintosh)" && !["cl_audit", "usage-dock", "claude", "denis", "n-uf"].contains { headers.contains($0) },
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
      == "Last refresh failed · Claude reports a problem: Elevated errors on Claude Code · next try in 2 min", "a busy service while Claude reports a problem: that is the reason")
check(OldNumbers.failedLine(state: "failed(\"HTTP 500\")", nextTry: nil, claude: st, now: now) == "Last refresh failed · Claude reports a problem: Elevated errors on Claude Code",
      "an HTTP error: the same")
check(OldNumbers.reason(state: "rateLimited", nextTry: soon, claude: st, now: now) == "Claude reports a problem: Elevated errors on Claude Code, next try in 2 min", "the amber line's reason")
check(OldNumbers.line(from: now.addingTimeInterval(-3600), state: "rateLimited", nextTry: soon, claude: st, now: now).hasSuffix(" · Claude reports a problem: Elevated errors on Claude Code, next try in 2 min"),
      "the amber line says it too")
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

print("checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
