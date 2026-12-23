// UsageExchange: the readings cl_audit shares with other programs of this Mac's user, and what it takes from theirs (the library's
// v2 exchange, AIUsage in UsageCore.swift). Files only: no network, no server, no token.
//
// - What cl_audit measured itself goes into a folder of its own, readings/v2/<product>/<vendor>/s-<16 hex>.json under its data folder
//   (folders 0700, files 0600). A record holds percents, reset times, credits, when and from where, and an opaque key for the seat:
//   never an address, a name, a path, a prompt or a token. Only a reading whose account is known by its ids is written: one taken by
//   the token's own account lookup, or one Claude Code gave while the folder names that same account. The older status/ records are
//   for this app's own screens and never go in.
// - The peers' folders (cl_quick's, and the temporary one of the library's command) are only read, and never made.
// - A peer's newer reading of the same seat is shown limit by limit, each with the time it was observed at (`merged`). It never becomes
//   a reading of cl_audit's: it is not given to the reader's machine, sends no alert and is never published again.
// - While a peer's reading is fresh, a scheduled read is left out (`covered`), and Claude Code is asked for a seat's numbers by one
//   program at a time (`askClaude`, under the library's lock).
// - A provider's "busy, not before …" that any of them met is kept to, also on Refresh now (`blocked`). A peer's word counts for ten
//   minutes at most (the library's rule).
//
// Everything runs on one queue of its own, but for Claude Code's ask (ClaudeUsageAsk's); the answers come back on the main thread.

import Foundation
import ProfileCore

final class UsageExchange {
    /// Said to every program of this user after a record was written: no object and no user info, only "look again". A lost one does no
    /// harm (the readers look again at their own pace). "local.n-uf.agent-usage.changed", the same for every program that shares readings.
    static let changed = NoticeNames.exchange("agent-usage.changed")

    static let vendor = "anthropic", product = "claude"

    /// Where a reading came from, as the records say it.
    enum Source: String {
        case direct = "subscription_api"
        case claudeCode = "claude_code"

        /// The record's word for how the app names a reading's source; nil: one that carries no account (the status line's), never shared.
        init?(app: String) {
            switch app {
            case UsageReader.endpointSource: self = .direct
            case UsageReader.claudeSource: self = .claudeCode
            default: return nil
            }
        }

        /// Anthropic's own reply is dated by it; Claude Code hands on what it holds, so only its receipt is known.
        var timeBasis: String { self == .direct ? "source" : "capture" }

        /// How the app names a record's source (the refresh key's tip: "numbers from Claude Code").
        static func words(_ source: String) -> String {
            switch source {
            case direct.rawValue: return UsageReader.endpointSource
            case claudeCode.rawValue: return UsageReader.claudeSource
            case "status_line": return "Claude Code's status line"
            default: return source
            }
        }
    }

    /// Why asking a source gave nothing.
    struct Failed: Equatable {
        var outcome: String
        var stage: String?
        /// The provider's own busy deadline (its Retry-After), never cl_audit's schedule.
        var notBefore: Date?
    }

    /// A limit the provider refuses to go past now, and the word it gave.
    struct Refusal: Equatable {
        var id: String, scope: String
        var reason: String?
    }

    let owner: URL
    let peers: [URL]
    private let home: String
    private let announce: () -> Void
    private let queue = DispatchQueue(label: "local.usage-n-uf.exchange", qos: .utility)
    private let lock = NSLock()
    private var closed = false
    /// Claude Code being asked (askClaude): what the library writes at its end is waited for by `close`.
    private let asking = DispatchGroup()

    /// `owner`: this app's data folder; `peers`: the folders it may look into; `announce`: says a record was written.
    init(owner: URL, peers: [URL], home: String = NSHomeDirectory(), announce: @escaping () -> Void) {
        self.owner = owner; self.peers = peers; self.home = home; self.announce = announce
    }

#if CL_AUDIT_CHECKS
    /// A check build shares nothing unless a check gives it folders of its own.
    nonisolated(unsafe) static var live: UsageExchange?
#else
    /// The agent's own. (The window reads through it too: it never publishes a Claude reading, only the agent has a reader.)
    nonisolated(unsafe) static var live: UsageExchange? = UsageExchange(owner: Store.folder, peers: peerRoots(), announce: post)
#endif

    static func post() {
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// The other programs' folders, named and nothing more: cl_quick's data folder beside this app's, and the library command's in the
    /// user's own temporary folder (asked of the system, never of $TMPDIR). None is made; one that isn't there has no readings.
    static func peerRoots(data: URL = Store.folder) -> [URL] {
        var out = [data.deletingLastPathComponent().appendingPathComponent("cl_quick", isDirectory: true)]
        var buffer = [CChar](repeating: 0, count: 1024)
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        if n > 1, n <= buffer.count { out.append(URL(fileURLWithPath: String(cString: buffer), isDirectory: true).appendingPathComponent("n-uf-au/v2/cli", isDirectory: true)) }
        return out
    }

    /// Nothing is written from now on, and what is being written is waited for: Uninstall moves the folder away next, and a late write
    /// would make it again. (An ask of Claude Code under way ends by its own time limit; it never needs the main thread meanwhile.)
    func close() {
        lock.lock(); closed = true; lock.unlock()
        queue.sync {}
        asking.wait()
    }
    private var open: Bool { lock.lock(); defer { lock.unlock() }; return !closed }

    // MARK: what the reader calls (main thread; the work is on the queue)

    func publish(_ u: Usage, seat: Seat, folder: String, creditsRead: Bool) {
        let refusals = Source(app: u.source) == .claudeCode ? ClaudeUsageAsk.refusals(at: u.fetchedAt) : []
        queue.async { [self] in _ = publishNow(u, seat: seat, folder: folder, creditsRead: creditsRead, refusals: refusals) }
    }

    /// `byFolder`: the seat is the folder's word, not the token's own lookup, so the folder must still name it as the record is written.
    func publish(_ f: Failed, source: Source, seat: Seat, byFolder: Bool = false, folder: String, at: Date) {
        queue.async { [self] in _ = publishNow(f, source: source, seat: seat, byFolder: byFolder, folder: folder, at: at) }
    }

    /// Until when this source is not to be asked (nil: it may be): `then` on the main thread.
    func blocked(_ source: Source, seat: Seat?, folder: String, now: Date = Date(), then: @escaping (Date?) -> Void) {
        queue.async { [self] in
            let until = blockedUntil(source, seat: seat, folder: folder, now: now)
            DispatchQueue.main.async { then(until) }
        }
    }

    /// What the records hold of a seat now, or nil: `then` on the main thread. (`merged` says what of it is newer than one's own.)
    func look(_ seat: Seat, folder: String, peersOnly: Bool, now: Date = Date(), then: @escaping (Seen?) -> Void) {
        queue.async { [self] in
            let found = seen(seat, folder: folder, peersOnly: peersOnly, now: now)
            DispatchQueue.main.async { then(found) }
        }
    }

    /// Whether another program has read the seat's plan limits within `within`: `then` on the main thread.
    func covered(_ seat: Seat, folder: String, within: TimeInterval, noFiveHour: Bool, now: Date = Date(), then: @escaping (Bool) -> Void) {
        queue.async { [self] in
            let yes = coveredByPeers(seat, folder: folder, within: within, noFiveHour: noFiveHour, now: now)
            DispatchQueue.main.async { then(yes) }
        }
    }

    // MARK: the work (never on the main thread)

    /// Writes a reading of cl_audit's own under its seat, and says so. True when it was written.
    func publishNow(_ u: Usage, seat: Seat, folder: String, creditsRead: Bool, refusals: [Refusal] = [], now: Date = Date()) -> Bool {
        guard let source = Source(app: u.source), let key = seatKey(seat),
              let record = Self.record(key, usage: u, source: source, creditsRead: creditsRead, refusals: refusals) else { return false }
        return write(record, proof: proof(source, key, folder), now: now)
    }

    /// The direct reply is the token's own account's, which the lookup named by its ids; Claude Code answers for whatever the folder is
    /// signed in to, so the folder must still name this seat as the record is written. A failure is a statement about a seat too.
    /// (`byFolder`: the token's account isn't looked up yet, and the seat is the folder's word.)
    private func proof(_ source: Source, _ key: AIUsage.SeatKey, _ folder: String, byFolder: Bool = false) -> AIUsage.Proof {
        source == .direct && !byFolder ? .verified(key) : .claudeFolder(folder, home: home)
    }

    /// Writes that asking a source gave nothing (the last numbers keep their own time).
    func publishNow(_ f: Failed, source: Source, seat: Seat, byFolder: Bool = false, folder: String, at: Date, now: Date = Date()) -> Bool {
        guard let key = seatKey(seat), let checked = AIUsage.instant(at) else { return false }
        var check: [String: Any] = ["source": source.rawValue, "outcome": f.outcome, "checkedAt": checked]
        if let stage = f.stage { check["failureStage"] = stage }
        if let until = f.notBefore.flatMap(AIUsage.instant) { check["nextTryAt"] = until }
        return write(Self.record(key, windows: [], credits: [], check: check), proof: proof(source, key, folder, byFolder: byFolder), now: now)
    }

    private func write(_ record: [String: Any], proof: AIUsage.Proof, now: Date) -> Bool {
        guard open else { return false }
        switch AIUsage.observe(record, proof: proof, now: now, owner: owner) {
        case .success(let done):
            if done.published { announce() } else { UsageCore.report("not shared: \(done.reason ?? "?")") }
            return done.published
        case .failure(let f):
            UsageCore.report("not shared: \(f.words)")
            return false
        }
    }

    func blockedUntil(_ source: Source, seat: Seat?, folder: String, now: Date) -> Date? {
        // (before a token's account is known, the folder's own record says whose limits these are: enough to leave a busy provider alone)
        guard let key = seat.flatMap(seatKey) ?? folderSeat(folder),
              case .success(let r) = AIUsage.peek(key, product: Self.product, now: now, maxAge: Self.maxAge, owner: owner, peers: peers) else { return nil }
        return r.checks.filter { $0.source == source.rawValue || $0.wholeQuota }.compactMap(\.nextTryAt).filter { $0 > now }.max()
    }

    /// What the records hold of a seat, for showing only. The seat is verified now: by both its ids, and the folder still signed in to it.
    /// `peersOnly`: this app's own records are left out (its sign-in is gone, and its own old numbers with it).
    func seen(_ seat: Seat, folder: String, peersOnly: Bool, now: Date) -> Seen? {
        guard let key = seatKey(seat), folderSeat(folder) == key,
              case .success(let r) = AIUsage.peek(key, product: Self.product, now: now, maxAge: Self.maxAge, owner: peersOnly ? nil : owner, peers: peers),
              let meters = r.meters else { return nil }
        return Seen(meters: meters, balances: r.balances)
    }

    /// The other programs' records alone hold both plan limits (the 5-hour one unless the plan has none), each observed within `within`.
    /// One limit of two is no reading: the other would go unread.
    func coveredByPeers(_ seat: Seat, folder: String, within: TimeInterval, noFiveHour: Bool, now: Date) -> Bool {
        guard let there = seen(seat, folder: folder, peersOnly: true, now: now) else { return false }
        return (noFiveHour ? ["weekly"] : ["five_hour", "weekly"]).allSatisfy { id in
            there.meters.contains { $0.id == id && $0.scope == "all" && $0.says && now.timeIntervalSince($0.observedAt) < within }
        }
    }

    // MARK: Claude Code, asked by one program at a time

    /// What a coordinated ask of Claude Code came to.
    enum Asked: Equatable {
        /// Claude Code's own answer to this program. It is in the shared records already, or can't be (whose it is wasn't certain).
        case numbers(Usage)
        /// It answered, with no limits at all.
        case noLimits
        /// It was asked and gave nothing.
        case nothing
        /// Not asked: another program has just asked or is asking, or the provider said to wait. What they found is in their records.
        case leftToOthers
        /// Claude Code is on another account than this seat: whatever it said is dropped.
        case otherAccount
    }

    /// Asks Claude Code for a seat's numbers, once among all of this user's programs: whoever holds the seat's lock asks, the others wait
    /// and use what it found (the library's `au_v2_refresh`, which writes the result into this app's own record). Called when the reader
    /// needs numbers (its direct read failed): what is there already, one window a chat has just seen say, isn't enough then (`manual`),
    /// but an answer that came since it began to wait, or seconds ago, is, and a provider's deadline holds all the same. Blocks up to
    /// `limit` twice and a few seconds; not on the main thread.
    func askClaude(_ claude: String, seat: Seat, folder: String, limit: TimeInterval) -> Asked {
        guard let key = seatKey(seat) else { return .nothing }
        // (entered under the lock: a `close` after this waits for it)
        lock.lock()
        guard !closed else { lock.unlock(); return .leftToOthers }
        asking.enter(); lock.unlock()
        defer { asking.leave() }
        // (another program's ask is waited for two seconds at a time, so that `close` is heard meanwhile)
        let end = Date().addingTimeInterval(limit)
        var began = Date(), answer: AIUsage.Reading?
        repeat {
            began = Date()
            switch AIUsage.refresh(.claudeCode(claude: claude, folder: folder), seat: key, now: began, maxAge: Self.maxAge, manual: true, wait: 2,
                                   timeout: limit, owner: owner, peers: peers, home: home) {
            case .success(let r): answer = r
            case .failure(let f): UsageCore.report("Claude Code not asked: \(f.words)"); return .nothing
            }
        } while answer?.refresh == "in_progress" && open && Date() < end
        guard let r = answer else { return .nothing }
        if r.published { announce() }
        if r.degraded == "identity_changed" { return .otherAccount }
        switch r.refresh {
        case "refreshed":
            // (this app's own record after its write; the result itself when nothing could be written)
            var own = r
            if r.published, case .success(let mine) = AIUsage.peek(key, product: Self.product, now: Date(), maxAge: Self.maxAge, owner: owner, peers: []) { own = mine }
            return Self.answered(own, since: began, ownRecord: r.published).map(Asked.numbers) ?? .nothing
        case "failed":
            let said = r.checks.first { $0.source == Source.claudeCode.rawValue }?.outcome
            return ["empty", "no_plan", "no_sign_in"].contains(said) ? .noLimits : .nothing
        default: return .leftToOthers
        }
    }

    /// How old a reading with no known reset may be and still be shown (the contract's own limit).
    private static let maxAge: TimeInterval = 300

    /// Both ids, or no key: a Claude account's limits belong to an organisation.
    private func seatKey(_ seat: Seat) -> AIUsage.SeatKey? {
        guard !seat.account.isEmpty, let org = seat.organization, !org.isEmpty else { return nil }
        return try? AIUsage.seatKey(.account(vendor: Self.vendor, account: seat.account, organization: org)).get()
    }

    private func folderSeat(_ folder: String) -> AIUsage.SeatKey? { (try? AIUsage.claudeFolderSeat(folder, home: home).get()) ?? nil }

    // MARK: pure: the records, and what is newer in them

    /// A seat's limits and balances as the library picked them from the records, each with its own time and source.
    struct Seen: Equatable {
        var meters: [AIUsage.Meter]
        var balances: [AIUsage.Balance] = []
    }

    /// Numbers to show, some of them another program's.
    struct Shown: Equatable {
        /// `fetchedAt` and `source` are those of the older of the plan's own two limits, so neither looks newer than it is.
        var usage: Usage
        /// When each limit shown was observed: "5h", "wk", and a model's own by ScopedLimit.key.
        var times: [String: Date]
        var creditsAt: Date?
    }

    /// `own` with each limit, and the credits, replaced by a newer observation where there is one; what has none stays as it is, with its
    /// own time. `own` nil: what the records hold alone. nil: nothing in them is newer. No time here is ever this look's.
    static func merged(_ seen: Seen, over own: Usage?, creditsAt: Date? = nil, now: Date) -> Shown? {
        let since = own.map { $0.fetchedAt.addingTimeInterval(0.001) } ?? .distantPast
        func newer(_ id: String, _ scope: String) -> AIUsage.Meter? { seen.meters.first { $0.id == id && $0.scope == scope && $0.says && $0.observedAt > since } }
        var u = own ?? Usage(fetchedAt: now, source: ""), took = false
        var from: [String: (at: Date, source: String)] = [:]
        /// One's own number still stands: it has one, and its reset hasn't passed.
        func keep(_ key: String, _ percent: Double?, _ resets: Date?) {
            if let own, percent != nil, resets.map({ $0 > now }) ?? true { from[key] = (own.fetchedAt, own.source) }
        }
        func take(_ key: String, _ m: AIUsage.Meter) { from[key] = (m.observedAt, Source.words(m.source)); took = true }

        keep("5h", u.fiveHour, u.fiveHourResets); keep("wk", u.weekly, u.weeklyResets)
        if let m = newer("five_hour", "all") {
            take("5h", m)
            u.noFiveHour = m.state == "inapplicable"
            if u.noFiveHour { from["5h"] = nil }
            u.fiveHour = u.noFiveHour ? nil : m.usedPercent ?? 0
            u.fiveHourResets = m.resetsAt
        }
        if let m = newer("weekly", "all"), m.usedPercent != nil {
            take("wk", m)
            u.weekly = m.usedPercent; u.weeklyResets = m.resetsAt
        }
        for (i, l) in u.scoped.enumerated() {
            keep(l.key, l.percent, l.resets)
            guard let scope = modelScope(l.name), let m = newer("weekly", scope), m.usedPercent != nil else { continue }
            take(l.key, m)
            u.scoped[i] = ScopedLimit(name: l.name, percent: m.usedPercent, resets: m.resetsAt)
        }
        // (a model's limit only the others have seen since)
        let named = Set(u.scoped.compactMap { modelScope($0.name) })
        for m in seen.meters where m.id == "weekly" && !named.contains(m.scope) && m.usedPercent != nil && m.observedAt > since {
            guard let name = modelName(m.scope) else { continue }
            let l = ScopedLimit(name: name, percent: m.usedPercent, resets: m.resetsAt)
            take(l.key, m)
            u.scoped.append(l)
        }
        var creditsAt = creditsAt ?? (own?.credits == nil ? nil : own?.fetchedAt)
        if let b = balance(seen.balances), b.observedAt > max(since, creditsAt ?? .distantPast) {
            u.credits = Credits.carry(credits(b), from: own?.credits, now: b.observedAt)
            creditsAt = b.observedAt; took = true
        }
        guard took else { return nil }
        let plan = [from["5h"], from["wk"]].compactMap { $0 }
        if let oldest = (plan.isEmpty ? Array(from.values) : plan).min(by: { ($0.at, $0.source) < ($1.at, $1.source) }) {
            u.fetchedAt = oldest.at; u.source = oldest.source
        } else if own == nil { return nil }
        return Shown(usage: u, times: from.mapValues(\.at), creditsAt: creditsAt)
    }

    /// Claude Code's answer to this program out of what the library made of it. Where Anthropic's own earlier figure for the same week
    /// showed more use, that one stands, and its time with it. nil: no plan limit in it.
    static func answered(_ r: AIUsage.Reading, since: Date, ownRecord: Bool) -> Usage? {
        let meters = r.meters ?? []
        func new(_ source: String, _ at: Date) -> Bool { source == Source.claudeCode.rawValue && at > since.addingTimeInterval(-0.001) }
        func plan(_ id: String) -> AIUsage.Meter? { meters.first { $0.id == id && $0.scope == "all" && $0.says && (ownRecord || new($0.source, $0.observedAt)) } }
        let five = plan("five_hour"), week = plan("weekly").flatMap { $0.usedPercent == nil ? nil : $0 }
        guard let at = [five, week].compactMap({ $0?.observedAt }).min() else { return nil }
        var u = Usage(fetchedAt: at, source: UsageReader.claudeSource)
        u.noFiveHour = five?.state == "inapplicable"
        u.fiveHour = u.noFiveHour ? nil : five.map { $0.usedPercent ?? 0 }; u.fiveHourResets = five?.resetsAt
        u.weekly = week?.usedPercent; u.weeklyResets = week?.resetsAt
        u.scoped = meters.filter { $0.id == "weekly" && $0.usedPercent != nil && new($0.source, $0.observedAt) }.compactMap { m in
            modelName(m.scope).map { ScopedLimit(name: $0, percent: m.usedPercent, resets: m.resetsAt) }
        }
        u.credits = balance(r.balances).flatMap { new($0.source, $0.observedAt) ? credits($0) : nil }
        return u
    }

    /// Claude's usage credits among a seat's balances.
    private static func balance(_ all: [AIUsage.Balance]) -> AIUsage.Balance? { all.first { $0.id == "extra_usage" && $0.scope == "all" } }
    private static func credits(_ b: AIUsage.Balance) -> Credits {
        Credits(enabled: b.enabled, used: b.used.flatMap(Double.init), cap: b.limit.flatMap(Double.init), currency: b.currency, out: b.exhausted)
    }

    static func record(_ seat: AIUsage.SeatKey, usage u: Usage, source: Source, creditsRead: Bool, refusals: [Refusal] = []) -> [String: Any]? {
        guard let at = AIUsage.instant(u.fetchedAt) else { return nil }
        let seen: [String: Any] = ["observedAt": at, "timeBasis": source.timeBasis, "source": source.rawValue]
        func window(_ id: String, _ scope: String, _ seconds: Int, _ percent: Double?, _ resets: Date?, state: String) -> [String: Any]? {
            var w: [String: Any] = ["id": id, "scope": scope, "cadence": ["kind": "fixed", "seconds": seconds], "state": state, "unit": "percent"]
            w.merge(seen) { a, _ in a }
            if state == "inapplicable" { return w }
            let known = quantities(percent)
            w.merge(known) { a, _ in a }
            if state == "idle" { w["resetsAt"] = NSNull() } else if let r = resets.flatMap(AIUsage.instant) { w["resetsAt"] = r }
            let refusal = refusals.first { $0.id == id && $0.scope == scope }
            if let refusal { w["refusal"] = refusalWord(refusal.reason) }
            // (neither a number, a reset nor a refusal: nothing was said about it, and an older observation keeps its own time)
            return known.isEmpty && w["resetsAt"] == nil && refusal == nil ? nil : w
        }
        let five = u.noFiveHour ? "inapplicable" : u.fiveHour == 0 && u.fiveHourResets == nil ? "idle" : "active"
        var windows = [window("five_hour", "all", 18_000, u.fiveHour, u.fiveHourResets, state: five),
                       window("weekly", "all", 604_800, u.weekly, u.weeklyResets, state: "active")].compactMap { $0 }
        var scopes = Set<String>()
        for l in u.scoped {
            guard let scope = modelScope(l.name), scopes.insert(scope).inserted else { continue }
            if let w = window("weekly", scope, 604_800, l.percent, l.resets, state: "active") { windows.append(w) }
        }
        guard !windows.isEmpty else { return nil }
        var credits: [[String: Any]] = []
        // (credits carried on from an older reading keep that one's time: they are not this one's to publish)
        if creditsRead, let c = u.credits { credits = [credit(c, seen)] }
        return record(seat, windows: windows, credits: credits, check: ["source": source.rawValue, "outcome": "ok", "checkedAt": at])
    }

    static func record(_ seat: AIUsage.SeatKey, windows: [[String: Any]], credits: [[String: Any]], check: [String: Any]) -> [String: Any] {
        ["schemaVersion": 2, "producerVersion": producer, "vendor": vendor, "product": product, "seatKey": seat.rawValue,
         "windows": windows, "credits": credits, "checks": [check]]
    }

    /// The program's version as the contract takes one; a build with none says the library's.
    private static var producer: String { Store.version.first?.isNumber == true ? Store.version : UsageCore.version }

    private static func credit(_ c: Credits, _ seen: [String: Any]) -> [String: Any] {
        var o: [String: Any] = ["id": "extra_usage", "scope": "all", "unit": "money", "enabled": c.enabled, "exhausted": c.out]
        o.merge(seen) { a, _ in a }
        // (amounts only with a currency to read them in)
        if let currency = c.currency?.uppercased(), currency.count == 3, currency.allSatisfy({ $0.isASCII && $0.isLetter }) {
            let used = exact(c.used), cap = exact(c.cap)
            if let used { o["used"] = text(used) }
            if let cap { o["limit"] = text(cap) }
            if let used, let cap { o["remaining"] = text(max(cap - used, 0)) }
            if used != nil || cap != nil { o["currency"] = currency }
        }
        return o
    }

    /// A percent as used, limit and remaining, which must add up; nothing for one that isn't known.
    private static func quantities(_ percent: Double?) -> [String: Any] {
        guard let used = exact(percent) else { return [:] }
        return ["used": text(used), "limit": "100", "remaining": text(max(100 - used, 0))]
    }

    /// The number as it reads (61.4, never 61.399999999999999); nil when unknown, not finite or below zero.
    private static func exact(_ x: Double?) -> Decimal? {
        guard let x, x >= 0, let t = UsageCore.decimal(x) as? String else { return nil }
        return Decimal(string: t, locale: Locale(identifier: "en_US_POSIX"))
    }
    private static func text(_ d: Decimal) -> String { "\(d)" }

    /// The reasons the contract has words for; any other is "other".
    private static func refusalWord(_ reason: String?) -> String {
        let known = ["limit_reached", "five_hour_limit", "weekly_limit", "out_of_credits", "spend_limit_reached", "plan_not_eligible"]
        return reason.flatMap { known.contains($0) ? $0 : nil } ?? "other"
    }

    /// A model's name as a record's scope: "Sonnet 4.5" is "model:sonnet-4-5" (the library's own rule for display names).
    static func modelScope(_ name: String) -> String? {
        var out = ""
        for c in name.unicodeScalars {
            if c.isASCII, c.properties.isAlphabetic || (48...57).contains(c.value) { out.unicodeScalars.append(c) }
            else if !out.isEmpty, !out.hasSuffix("-") { out += "-" }
            if out.count >= 40 { break }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? nil : "model:" + out.lowercased()
    }

    /// The name to show for a scope no reading of this app's has named: "model:sonnet-4-5" is "Sonnet 4.5". nil: not a model's.
    static func modelName(_ scope: String) -> String? {
        guard scope.hasPrefix("model:") else { return nil }
        var out = "", number = false
        for part in scope.dropFirst(6).split(separator: "-") {
            let digits = part.allSatisfy(\.isNumber)
            if !out.isEmpty { out += number && digits ? "." : " " }
            out += part.prefix(1).uppercased() + part.dropFirst(); number = digits
        }
        return out.isEmpty ? nil : out
    }

    // MARK: Retry-After

    /// The provider's own deadline in a busy reply (seconds, or an HTTP date); nil: it named none.
    static func retryAfter(_ header: String?, now: Date) -> Date? {
        guard let h = header?.trimmingCharacters(in: .whitespaces), !h.isEmpty else { return nil }
        if let s = Double(h) { return s.isFinite && s > 0 ? now.addingTimeInterval(s) : nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: h).flatMap { $0 > now ? $0 : nil }
    }
}
