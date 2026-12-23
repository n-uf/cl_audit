// UsageCore: the Swift end of agent-usage, the open-source Rust library that holds the usage logic (https://github.com/n-uf/agent-usage):
// how a usage reply, Claude Code's answer, the profile reply and Claude's status page are read, and when the reader reads (the
// state machine, ReaderMachine.swift). It is vendored as a static library (Vendor/AGENT_USAGE, scripts/vendor.sh) and linked into the
// app only: never the widget, never the Dock tile plug-in, which read the status file and nothing else.
//
// What lives here is the boundary and nothing of the rules: the app's types (Usage, Credits, Seat, PlanFacts, ClaudeStatus) go to the
// core as JSON and come back as the same types, and the names the rest of the app and the checks always used (UsageParser,
// PlanFacts.parse, ClaudeStatus.parse) are kept, each one a call. The core never reads a credential, a file or a clock: every
// call here carries its `now`. Reader.swift still does the Keychain read, the HTTP requests and running `claude`; it hands the
// bodies and answers to the core. The one part that does touch files is `AIUsage` below: the readings shared with other programs of
// this user (UsageExchange.swift), never on the main thread and never with a token.
//
// Times cross as seconds since 1970 (a Date's own `timeIntervalSince1970`, so a time that went through the core comes back to the
// same second and fraction it was given); an unbounded time in the core's state is the words "distantPast" / "distantFuture".
// Money crosses as exact decimal text. A number that is not finite crosses as "unknown" (JSON has no NaN).

import AgentUsage
import Foundation
import ProfileCore

enum UsageCore {
    // MARK: the calls

    /// One host operation of the core (`au_eval`): its JSON object, or nil when the core answers null (no limits in the reply,
    /// not a profile, not a status feed) or refuses the input (said on stderr: an input of ours the core does not take).
    static func eval(_ op: String, _ input: [String: Any]) -> [String: Any]? {
        guard let text = json(input), let raw = au_eval(op, text) else { return nil }
        defer { au_free(raw) }
        guard let out = object(String(cString: raw)) else { return nil }
        if let why = out["error"] as? String { report("\(op): \(why)"); return nil }
        return out
    }

    /// An operation that answers one word (`reader.belongs`), or nil.
    static func word(_ op: String, _ input: [String: Any]) -> String? {
        guard let text = json(input), let raw = au_eval(op, text) else { return nil }
        defer { au_free(raw) }
        return (try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8), options: [.fragmentsAllowed])) as? String
    }

    /// What the core refused or could not do, once per call, on stderr (the agent's own log keeps no such thing; a check sees it).
    static func report(_ what: String) { fputs("agent-usage: \(what)\n", stderr) }

    /// The core's version (the library's own word).
    static var version: String { String(cString: au_version()) }

    // MARK: JSON

    static func json(_ o: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o) else {
            report("an input that is not JSON: \(o)")
            return nil
        }
        return String(data: d, encoding: .utf8)
    }

    static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) as? [String: Any]
    }

    /// A body's text for the core (`bodyText`: the core reads the JSON itself, and anything that is not JSON reads as nothing);
    /// nil when the bytes are not UTF-8 text.
    static func text(_ data: Data) -> String? { String(data: data, encoding: .utf8) }

    // MARK: values out (Swift to JSON)

    /// A number the core may read: unknown (null) when there is none or it is not finite.
    static func n(_ x: Double?) -> Any { x.flatMap { $0.isFinite ? $0 : nil } ?? NSNull() }
    /// A time as seconds since 1970, null when there is none.
    static func t(_ d: Date?) -> Any { n(d?.timeIntervalSince1970) }
    static func s(_ x: String?) -> Any { x ?? NSNull() }

    /// An amount as exact decimal text (4.2 is "4.2", never 4.2000000000000002); nil when it is not finite.
    static func decimal(_ x: Double?) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        let plain = "\(x)"
        guard plain.contains("e") || plain.contains("E") else { return plain }
        var f = String(format: "%.18f", x)
        while f.hasSuffix("0") { f.removeLast() }
        if f.hasSuffix(".") { f.removeLast() }
        return f
    }

    static func seat(_ x: Seat?) -> Any {
        guard let x else { return NSNull() }
        return ["provider": "claude", "account": x.account, "organization": s(x.organization), "email": s(x.email)] as [String: Any]
    }

    /// A reading in the core's form (what an event carries).
    static func usage(_ u: Usage?) -> Any {
        guard let u else { return NSNull() }
        return ["fiveHour": n(u.fiveHour), "fiveHourResets": t(u.fiveHourResets), "weekly": n(u.weekly), "weeklyResets": t(u.weeklyResets),
                "fetchedAt": t(u.fetchedAt), "source": u.source, "noFiveHour": u.noFiveHour,
                "scoped": u.scoped.map { ["name": $0.name, "percent": n($0.percent), "resetsAt": t($0.resets)] as [String: Any] },
                "credits": credits(u.credits)] as [String: Any]
    }

    static func credits(_ c: Credits?) -> Any {
        guard let c else { return NSNull() }
        return ["enabled": c.enabled, "used": decimal(c.used), "cap": decimal(c.cap), "currency": s(c.currency), "out": c.out,
                "spentAt": t(c.spentAt)] as [String: Any]
    }

    static func facts(_ f: PlanFacts?) -> Any {
        guard let f else { return NSNull() }
        return ["orgType": s(f.orgType), "tier": s(f.tier), "billing": s(f.billing), "status": s(f.status),
                "subscriptionCreatedAt": t(f.subscriptionCreatedAt), "hasMax": f.hasMax.map { $0 as Any } ?? NSNull(),
                "hasPro": f.hasPro.map { $0 as Any } ?? NSNull()] as [String: Any]
    }

    // MARK: values in (JSON to Swift)

    static func double(_ v: Any?) -> Double? {
        guard let x = v as? NSNumber, CFGetTypeID(x) != CFBooleanGetTypeID() else { return nil }
        return x.doubleValue
    }
    static func int(_ v: Any?) -> Int? { double(v).map { Int($0) } }
    static func bool(_ v: Any?) -> Bool? {
        guard let x = v as? NSNumber, CFGetTypeID(x) == CFBooleanGetTypeID() else { return nil }
        return x.boolValue
    }

    /// A time: a number, or the core's words for an unbounded one.
    static func date(_ v: Any?) -> Date? {
        if let w = v as? String { return w == "distantPast" ? .distantPast : w == "distantFuture" ? .distantFuture : nil }
        return double(v).map { Date(timeIntervalSince1970: $0) }
    }

    static func seat(_ o: [String: Any]?) -> Seat? {
        guard let o, let account = o["account"] as? String else { return nil }
        return Seat(account: account, organization: o["organization"] as? String, email: o["email"] as? String)
    }

    /// A reading from the core's own form (events, actions and the reader's state: `fiveHourResets`, `scoped[].resetsAt`, the
    /// amounts as text).
    static func usage(state o: [String: Any]?) -> Usage? {
        guard let o, let at = date(o["fetchedAt"]) else { return nil }
        var u = Usage(fiveHour: double(o["fiveHour"]), fiveHourResets: date(o["fiveHourResets"]), weekly: double(o["weekly"]),
                      weeklyResets: date(o["weeklyResets"]), fetchedAt: at, source: o["source"] as? String ?? "")
        u.scoped = scoped(o["scoped"])
        u.credits = credits(state: o["credits"] as? [String: Any])
        u.noFiveHour = bool(o["noFiveHour"]) ?? false
        return u
    }

    static func credits(state c: [String: Any]?) -> Credits? {
        c.map { c in
            Credits(enabled: bool(c["enabled"]) ?? false, used: amount(c["used"]), cap: amount(c["cap"]), currency: c["currency"] as? String,
                    out: bool(c["out"]) ?? false, spentAt: date(c["spentAt"]))
        }
    }

    private static func scoped(_ v: Any?) -> [ScopedLimit] {
        ((v as? [[String: Any]]) ?? []).compactMap { w in
            (w["name"] as? String).map { ScopedLimit(name: $0, percent: double(w["percent"]), resets: date(w["resetsAt"])) }
        }
    }

    /// An exact amount (text, or a number) as the Double the app keeps.
    private static func amount(_ v: Any?) -> Double? { (v as? String).flatMap { Double($0) } ?? double(v) }

    static func facts(state o: [String: Any]?) -> PlanFacts? {
        guard let o else { return nil }
        var f = PlanFacts()
        f.orgType = o["orgType"] as? String; f.tier = o["tier"] as? String; f.billing = o["billing"] as? String
        f.status = o["status"] as? String; f.subscriptionCreatedAt = date(o["subscriptionCreatedAt"])
        f.hasMax = bool(o["hasMax"]); f.hasPro = bool(o["hasPro"])
        return f
    }
}

// MARK: - The usage replies (what UsageParser always did, now the core's)

/// Anthropic's usage reply, Claude Code's answer and the profile reply read into the app's types. Each function is one call of the
/// core; the rules (the windows, the model limits, the credits, which plans have no five-hour limit, the dates) are its.
enum UsageParser {
    /// A date as a reply writes it (ISO 8601 text, or epoch seconds or milliseconds), read as the reply would be.
    static func date(_ v: Any?) -> Date? {
        guard v is String || v is NSNumber else { return nil }
        return fiveHour(["utilization": 0, "resets_at": v as Any])?.fiveHourResets
    }

    /// A window's percent under any of its names.
    static func percent(_ w: [String: Any]) -> Double? { fiveHour(w)?.fiveHour }

    /// (a window read through the core: the reply with just this one window)
    private static func fiveHour(_ w: [String: Any]) -> Usage? {
        guard JSONSerialization.isValidJSONObject(w) else { return nil }
        return UsageCore.usage(state: UsageCore.eval("usage.parse", ["body": ["five_hour": w], "now": 0, "source": ""])?["reading"] as? [String: Any])
    }

    /// Accepts {five_hour:{utilization,resets_at}, seven_day:{…}} and a {limits:[{type,percent,resets_at}]} variant.
    /// `now`: when it was read; `source`: how an app names where the numbers came from.
    static func fromAPI(_ data: Data, now: Date = Date(), source: String) -> Usage? {
        guard let text = UsageCore.text(data) else { return nil }
        return UsageCore.usage(state: UsageCore.eval("usage.parse", ["bodyText": text, "now": UsageCore.t(now), "source": source])?["reading"] as? [String: Any])
    }

    /// Claude Code's own answer to a `get_usage` control request, read from its output (stream-json, one JSON object a line): the
    /// numbers in the `control_response` for request `id`. nil: no such answer, an error answer, `rate_limits` null or empty of
    /// numbers. Never reads, logs or keeps a token.
    static func fromClaudeCode(_ output: Data, id: String, now: Date = Date(), source: String) -> Usage? {
        guard let out = claudeCode(output, id: id, now: now, source: source) else { return nil }
        return UsageCore.usage(state: (out["usage"] as? [String: Any])?["reading"] as? [String: Any])
    }

    /// Claude Code answered the `get_usage` request for `id` successfully, with `rate_limits` null (or not there): what it says
    /// for a folder with no plan, and for one with no sign-in at all. Never for an error answer, no answer, or limits with no
    /// numbers in them.
    static func claudeCodeSaidNoLimits(_ output: Data, id: String) -> Bool {
        claudeCode(output, id: id, now: Date(), source: "")?["saidNoLimits"] as? Bool ?? false
    }

    private static func claudeCode(_ output: Data, id: String, now: Date, source: String) -> [String: Any]? {
        // (decoded one line at a time: an output cut inside a multi-byte character, by the ask's timeout or its size cap, loses that
        // last line and nothing else, so the answer before it, and the "no limits" word, still count. The lines that decode go as
        // one text, `output`, which the core splits and parses itself; its `lines` input takes parsed objects, not text)
        let text = output.split(separator: 0x0A).compactMap { String(data: Data($0), encoding: .utf8) }.joined(separator: "\n")
        return UsageCore.eval("usage.claude_code", ["output": text, "requestId": id, "now": UsageCore.t(now), "source": source])
    }

    /// First e-mail address anywhere in the profile reply (it sits under account.email_address / email).
    static func email(_ data: Data) -> String? { profile(data)?["email"] as? String }

    /// The account's id in the profile reply (account.uuid), or nil when it names none (or an empty one).
    static func accountID(_ data: Data) -> String? { profile(data)?["accountId"] as? String }

    /// The account's organisation id in the profile reply (organization.uuid), or nil when it names none (or an empty one).
    static func organizationID(_ data: Data) -> String? { profile(data)?["organizationId"] as? String }

    /// The profile reply read by the core: its ids, address and plan facts.
    static func profile(_ data: Data) -> [String: Any]? {
        guard let text = UsageCore.text(data) else { return nil }
        return UsageCore.eval("profile.parse", ["bodyText": text])
    }
}

// MARK: - The plan facts

extension PlanFacts {
    /// The facts out of a profile reply's bytes; nil when it isn't a JSON object. (The core reads the plan and names the keys the
    /// reply's account and organisation objects have, names only, never values, for the log line.)
    static func parse(_ data: Data) -> PlanFacts? {
        guard let reply = UsageParser.profile(data), var f = UsageCore.facts(state: reply["plan"] as? [String: Any]) else { return nil }
        f.accountKeys = reply["accountKeys"] as? [String] ?? []
        f.organizationKeys = reply["organizationKeys"] as? [String] ?? []
        return f
    }

    /// What the facts say: a plan, no plan, or not clear (the core's rule, asked with the three fields it decides on).
    var verdict: Verdict {
        var account: [String: Any] = [:], organization: [String: Any] = [:]
        if let hasMax { account["has_claude_max"] = hasMax }
        if let hasPro { account["has_claude_pro"] = hasPro }
        if let orgType { organization["organization_type"] = orgType }
        let plan = UsageCore.eval("profile.parse", ["body": ["account": account, "organization": organization]])?["plan"] as? [String: Any]
        switch plan?["verdict"] as? String {
        case "paid": return .paid
        case "none": return .none
        default: return .unclear
        }
    }
}

// MARK: - The v2 exchange (readings shared with other programs of this user)

/// The library's v2 calls, typed. What a program measured is a record in a folder of its own, and any of them may read the others'
/// (the library's contract/v2/README.md); `UsageExchange` is what cl_audit does with it.
///
/// Every call reads or writes files, and a refresh waits for a program, so none runs on the main thread: called there it does
/// nothing and says `.mainThread`. Every text the library hands back is copied and freed here (`au_free`), in the one `call`.
/// Times cross as UTC text, percents and amounts as exact decimal text, both as the contract writes them.
enum AIUsage {
    struct Failure: Error, Equatable {
        /// The library's own kinds, and the one this facade adds.
        enum Kind: String { case badInput, unknownOp, noTransport, unsupported, `internal`, mainThread }
        var kind: Kind
        var words: String
    }
    typealias Answer<T> = Result<T, Failure>

    /// An opaque seat ("anthropic/s-…", "openai/local-…"). It says two readings are of one seat and nothing about who sent them.
    struct SeatKey: RawRepresentable, Hashable {
        var rawValue: String
        /// Known only as this Mac's own profile: never compared with another program's readings, never shared.
        var isLocal: Bool { rawValue.contains("/local-") }
    }

    /// What names a seat.
    enum Subject: Equatable {
        /// The vendor's stable ids (Claude needs both).
        case account(vendor: String, account: String, organization: String?)
        /// This Mac's profile of a product that names no account.
        case local(vendor: String, product: String, profile: String)
    }

    struct Provider: Equatable {
        var vendor: String, product: String, source: String
        /// Reading it starts no program.
        var passive: Bool
        var verifiedIdentity: Bool
    }

    /// A product found on this Mac, from its files alone. `folder` can hold a private name: for this Mac's eyes, never in a record.
    struct Found: Equatable {
        var provider: Provider
        var folder: String
        var seat: SeatKey?
    }

    /// One meter as the selection shows it: the winning observation, with its own time.
    struct Meter: Equatable {
        var id: String, scope: String
        var state: String                       // active, idle, inapplicable
        var unit: String
        var used: String?, limit: String?, remaining: String?
        var refusal: String?
        var resetsAt: Date?
        var observedAt: Date
        var source: String
        var fresh: Bool
        /// Its end isn't known: shown with its date, never acted on.
        var displayOnly: Bool
        var usedPercent: Double? { unit == "percent" ? used.flatMap(Double.init) : nil }
        /// It says how much is used: a percent, or that nothing is or the plan has no such limit.
        var says: Bool { usedPercent != nil || state != "active" }
    }

    /// One balance (Claude's usage credits) as the selection shows it, with its own time.
    struct Balance: Equatable {
        var id: String, scope: String
        var currency: String?
        var used: String?, limit: String?
        var enabled: Bool, exhausted: Bool
        var observedAt: Date
        var source: String
    }

    /// The latest result of asking one source.
    struct Check: Equatable {
        var source: String, outcome: String
        var checkedAt: Date
        var failureStage: String?
        /// The provider's busy deadline in force (a peer's word for it counts for ten minutes at most: the library's rule).
        var nextTryAt: Date?
        var wholeQuota: Bool
    }

    struct Reading: Equatable {
        var seat: SeatKey?
        var product: String
        /// nil: nothing can be shown (the checks say why).
        var meters: [Meter]?
        var balances: [Balance] = []
        var checks: [Check]
        var refresh: String
        var published: Bool
        var degraded: String?
        var conflict: String?
    }

    /// The one source a refresh may ask.
    enum Source: Equatable {
        case codexSessions(folder: String)
        case antigravity(agy: String)
        /// Claude Code on a folder of this user's.
        case claudeCode(claude: String, folder: String)

        fileprivate func wire(home: String) -> [String: Any] {
            switch self {
            case let .claudeCode(claude, folder): return ["kind": "claude_code", "claude": claude, "configDir": folder, "home": home]
            case .codexSessions(let folder): return ["kind": "codex_sessions", "folder": folder, "home": home]
            case .antigravity(let agy): return ["kind": "antigravity_cli", "agy": agy, "home": home]
            }
        }
    }

    /// How the host knows whose a record is; the library looks again right before the file takes its place.
    enum Proof: Equatable {
        /// The host verified it itself (the token's own account).
        case verified(SeatKey)
        /// The Claude Code folder must still name the seat as the record is written.
        case claudeFolder(String, home: String)
    }

    // MARK: the calls

    static func providers() -> Answer<[Provider]> {
        call({ _ in au_providers() }, [:]).map { ($0["providers"] as? [[String: Any]] ?? []).compactMap(provider) }
    }

    /// What there is of the products on this Mac (`home`): files looked at, nothing started.
    static func discover(home: String) -> Answer<[Found]> {
        call(au_discover, ["home": home]).map { o in
            (o["sources"] as? [[String: Any]] ?? []).compactMap { s in
                guard let p = provider(s), let folder = s["folder"] as? String else { return nil }
                return Found(provider: p, folder: folder, seat: (s["seatKey"] as? String).map(SeatKey.init(rawValue:)))
            }
        }
    }

    static func seatKey(_ subject: Subject) -> Answer<SeatKey> {
        let request: [String: Any]
        switch subject {
        case let .account(vendor, account, organization):
            request = ["vendor": vendor, "accountId": account, "organizationId": UsageCore.s(organization)]
        case let .local(vendor, product, profile):
            request = ["kind": "local", "vendor": vendor, "product": product, "profile": profile]
        }
        return call(au_v2_seat_key, request).flatMap(key)
    }

    /// The seat a Claude Code folder is signed in to, by its own record; nil: it names none (whole).
    static func claudeFolderSeat(_ configDir: String, home: String) -> Answer<SeatKey?> {
        call(au_claude_folder_identity, ["configDir": configDir, "home": home]).map { ($0["seatKey"] as? String).map(SeatKey.init(rawValue:)) }
    }

    /// What is known now: files only, no lock, nothing asked, nothing made.
    static func peek(_ seat: SeatKey, product: String, now: Date, maxAge: TimeInterval, owner: URL?, peers: [URL]) -> Answer<Reading> {
        var request: [String: Any] = ["now": UsageCore.t(now), "seatKey": seat.rawValue, "product": product, "maxAgeSecs": UsageCore.n(maxAge),
                                      "peerRoots": peers.map(\.path)]
        if let owner { request["ownerRoot"] = owner.path }
        return call(au_v2_peek, request).map(reading)
    }

    /// Publishes a measurement this program already has (`record`: the contract's own form). true: written. false with the
    /// library's word when it was not.
    static func observe(_ record: [String: Any], proof: Proof, now: Date, owner: URL) -> Answer<(published: Bool, reason: String?)> {
        let identity: [String: Any]
        switch proof {
        case .verified(let seat): identity = ["verifiedSeatKey": seat.rawValue]
        case let .claudeFolder(dir, home): identity = ["claudeConfigDir": dir, "home": home]
        }
        return call(au_v2_observe, ["now": UsageCore.t(now), "ownerRoot": owner.path, "record": record, "identity": identity])
            .map { ($0["published"] as? Bool ?? false, $0["reason"] as? String) }
    }

    /// Asks one source, once among all of this user's programs that want the same seat: whoever asks holds the seat's lock, the others
    /// wait for it (`wait`) and take what it found. `seat`: refused when the source is on another one.
    static func refresh(_ source: Source, seat: SeatKey? = nil, now: Date, maxAge: TimeInterval, manual: Bool = false, wait: TimeInterval = 5,
                        timeout: TimeInterval = 30, owner: URL, peers: [URL] = [], home: String) -> Answer<Reading> {
        var request: [String: Any] = ["now": UsageCore.t(now), "ownerRoot": owner.path, "peerRoots": peers.map(\.path), "maxAgeSecs": UsageCore.n(maxAge),
                                      "manual": manual, "waitSecs": UsageCore.n(wait), "timeoutSecs": UsageCore.n(timeout), "source": source.wire(home: home)]
        if let seat { request["seatKey"] = seat.rawValue }
        return call(au_v2_refresh, request).map(reading)
    }

    /// What a register's purchase resolves to (`subscription.resolve`: contract/v2/subscription.schema.json in, its result out).
    static func resolveSubscription(_ register: [String: Any]) -> Answer<[String: Any]> {
        call({ au_eval("subscription.resolve", $0) }, register)
    }

    // MARK: the one way over

    private static func call(_ f: (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?, _ request: [String: Any]) -> Answer<[String: Any]> {
        guard !Thread.isMainThread else { return .failure(Failure(kind: .mainThread, words: "called on the main thread")) }
        guard let text = UsageCore.json(request) else { return .failure(Failure(kind: .badInput, words: "a request that is not JSON")) }
        guard let raw = f(text) else { return .failure(Failure(kind: .internal, words: "no answer")) }
        defer { au_free(raw) }
        guard let o = UsageCore.object(String(cString: raw)) else { return .failure(Failure(kind: .internal, words: "an answer that is not JSON")) }
        if let why = o["error"] as? String {
            return .failure(Failure(kind: (o["kind"] as? String).flatMap(Failure.Kind.init(rawValue:)) ?? .internal, words: why))
        }
        return .success(o)
    }

    private static func key(_ o: [String: Any]) -> Answer<SeatKey> {
        (o["seatKey"] as? String).map { .success(SeatKey(rawValue: $0)) } ?? .failure(Failure(kind: .internal, words: "no seat key"))
    }

    private static func provider(_ o: [String: Any]) -> Provider? {
        guard let vendor = o["vendor"] as? String, let product = o["product"] as? String, let source = o["source"] as? String else { return nil }
        return Provider(vendor: vendor, product: product, source: source, passive: o["passive"] as? Bool ?? false,
                        verifiedIdentity: o["verifiedIdentity"] as? Bool ?? false)
    }

    private static func reading(_ o: [String: Any]) -> Reading {
        let meters = (o["snapshot"] as? [String: Any]).map { ($0["windows"] as? [[String: Any]] ?? []).compactMap(meter) }
        let balances = ((o["snapshot"] as? [String: Any])?["credits"] as? [[String: Any]] ?? []).compactMap(balance)
        return Reading(seat: (o["seatKey"] as? String).map(SeatKey.init(rawValue:)), product: o["product"] as? String ?? "", meters: meters,
                       balances: balances, checks: (o["checks"] as? [[String: Any]] ?? []).compactMap(check), refresh: o["refresh"] as? String ?? "",
                       published: o["published"] as? Bool ?? false, degraded: o["degraded"] as? String, conflict: o["conflict"] as? String)
    }

    private static func meter(_ w: [String: Any]) -> Meter? {
        guard let id = w["id"] as? String, let scope = w["scope"] as? String, let state = w["state"] as? String, let unit = w["unit"] as? String,
              let source = w["source"] as? String, let at = (w["observedAt"] as? String).flatMap(date) else { return nil }
        return Meter(id: id, scope: scope, state: state, unit: unit, used: w["used"] as? String, limit: w["limit"] as? String,
                     remaining: w["remaining"] as? String, refusal: w["refusal"] as? String, resetsAt: (w["resetsAt"] as? String).flatMap(date),
                     observedAt: at, source: source, fresh: w["freshness"] as? String == "fresh", displayOnly: w["displayOnly"] as? Bool ?? false)
    }

    private static func balance(_ c: [String: Any]) -> Balance? {
        guard let id = c["id"] as? String, let scope = c["scope"] as? String, let source = c["source"] as? String,
              let at = (c["observedAt"] as? String).flatMap(date) else { return nil }
        return Balance(id: id, scope: scope, currency: c["currency"] as? String, used: c["used"] as? String, limit: c["limit"] as? String,
                       enabled: c["enabled"] as? Bool ?? false, exhausted: c["exhausted"] as? Bool ?? false, observedAt: at, source: source)
    }

    private static func check(_ c: [String: Any]) -> Check? {
        guard let source = c["source"] as? String, let outcome = c["outcome"] as? String, let at = (c["checkedAt"] as? String).flatMap(date) else { return nil }
        return Check(source: source, outcome: outcome, checkedAt: at, failureStage: c["failureStage"] as? String,
                     nextTryAt: (c["nextTryAt"] as? String).flatMap(date), wholeQuota: c["throttleScope"] as? String == "quota_domain")
    }

    // MARK: times as the contract writes them

    /// A moment as UTC text to the microsecond ("2026-12-23T09:00:00Z"); nil for one the contract can't write.
    static func instant(_ d: Date) -> String? {
        let t = d.timeIntervalSince1970
        guard t.isFinite, abs(t) < 200_000_000_000 else { return nil }
        let micros = Int64((t * 1_000_000).rounded())
        var secs = time_t(micros / 1_000_000), rest = micros % 1_000_000
        if rest < 0 { rest += 1_000_000; secs -= 1 }
        var c = tm()
        guard gmtime_r(&secs, &c) != nil, (0...9999).contains(Int(c.tm_year) + 1900) else { return nil }
        let head = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", Int(c.tm_year) + 1900, Int(c.tm_mon) + 1, Int(c.tm_mday), Int(c.tm_hour), Int(c.tm_min), Int(c.tm_sec))
        guard rest != 0 else { return head + "Z" }
        var tail = String(format: "%06d", Int(rest))
        while tail.hasSuffix("0") { tail.removeLast() }
        return head + "." + tail + "Z"
    }

    /// The moment such a text names.
    static func date(_ text: String) -> Date? {
        guard text.hasSuffix("Z") else { return nil }
        let parts = text.dropLast().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let head = parts.first else { return nil }
        let n = head.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int32($0) }
        guard n.count == 6 else { return nil }
        var c = tm()
        c.tm_year = n[0] - 1900; c.tm_mon = n[1] - 1; c.tm_mday = n[2]; c.tm_hour = n[3]; c.tm_min = n[4]; c.tm_sec = n[5]
        let whole = Double(timegm(&c))
        guard parts.count == 2 else { return Date(timeIntervalSince1970: whole) }
        guard let fraction = Double("0." + parts[1]) else { return nil }
        return Date(timeIntervalSince1970: whole + fraction)
    }
}

// MARK: - Claude's status page

extension ClaudeStatus {
    /// The summary feed's bytes as a status fetched at `now`. nil when they aren't a summary at all (not JSON, no `status` object,
    /// or bigger than `maxBytes`), which the poll treats as a failed fetch. Anything inside that is missing or odd is `.unknown`.
    static func parse(_ data: Data, now: Date = Date()) -> ClaudeStatus? {
        guard let text = UsageCore.text(data),
              let o = UsageCore.eval("claude_status.parse", ["feedText": text, "now": UsageCore.t(now)]) else { return nil }
        func level(_ k: String) -> Level { Level(rawValue: o[k] as? String ?? "") ?? .unknown }
        var status = ClaudeStatus(overall: level("overall"), overallText: o["overallText"] as? String, claudeCode: level("claudeCode"),
                                  claudeAI: level("claudeAI"), api: level("api"), incident: nil, fetchedAt: now)
        if let i = o["incident"] as? [String: Any], let name = i["name"] as? String {
            status.incident = Incident(name: name, status: i["status"] as? String ?? "investigating", startedAt: UsageCore.date(i["startedAt"]))
        }
        return status
    }
}
