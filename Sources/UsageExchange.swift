// UsageExchange: the readings cl_audit shares with other programs of this Mac's user, and what it takes from theirs (the library's
// v2 exchange, AIUsage in UsageCore.swift). Files only: no network, no server, no token.
//
// - What cl_audit measured itself goes into a folder of its own, readings/v2/<product>/<vendor>/s-<16 hex>.json under its data folder
//   (folders 0700, files 0600). A record holds percents, reset times, credits, when and from where, and an opaque key for the seat:
//   never an address, a name, a path, a prompt or a token. Only a reading whose account is known by its ids is written: one taken by
//   the token's own account lookup, or one Claude Code gave while the folder names that same account. The older status/ records are
//   for this app's own screens and never go in.
// - The peers' folders (cl_quick's, and the temporary one of the library's command) are only read, and never made.
// - A peer's newer reading of the same seat is shown with its own time and source (`fresher`). It never becomes a reading of
//   cl_audit's: it is not given to the reader's machine, sends no alert and is never published again.
// - A provider's "busy, not before …" that any of them met is kept to, also on Refresh now (`blocked`). A peer's word counts for ten
//   minutes at most (the library's rule).
//
// Everything runs on one queue of its own; the answers come back on the main thread.

import Foundation
import ProfileCore

final class UsageExchange {
    /// Said to every program of this user after a record was written: no object and no user info, only "look again". A lost one does no
    /// harm (the readers look again at their own pace).
    static let changed = Notification.Name("local.n-uf.agent-usage.changed")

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
    /// would make it again.
    func close() {
        lock.lock(); closed = true; lock.unlock()
        queue.sync {}
    }
    private var open: Bool { lock.lock(); defer { lock.unlock() }; return !closed }

    // MARK: what the reader calls (main thread; the work is on the queue)

    func publish(_ u: Usage, seat: Seat, folder: String, creditsRead: Bool) {
        let refusals = Source(app: u.source) == .claudeCode ? ClaudeUsageAsk.refusals(at: u.fetchedAt) : []
        queue.async { [self] in _ = publishNow(u, seat: seat, folder: folder, creditsRead: creditsRead, refusals: refusals) }
    }

    func publish(_ f: Failed, source: Source, seat: Seat, folder: String, at: Date) {
        queue.async { [self] in _ = publishNow(f, source: source, seat: seat, folder: folder, at: at) }
    }

    /// Until when this source is not to be asked (nil: it may be): `then` on the main thread.
    func blocked(_ source: Source, seat: Seat?, folder: String, now: Date = Date(), then: @escaping (Date?) -> Void) {
        queue.async { [self] in
            let until = blockedUntil(source, seat: seat, folder: folder, now: now)
            DispatchQueue.main.async { then(until) }
        }
    }

    /// Another program's newer reading of the numbers in `own`, or nil: `then` on the main thread.
    func fresher(than own: Usage, seat: Seat, folder: String, now: Date = Date(), then: @escaping (Usage?) -> Void) {
        queue.async { [self] in
            let found = peerReading(than: own, seat: seat, folder: folder, now: now)
            DispatchQueue.main.async { then(found) }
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
    private func proof(_ source: Source, _ key: AIUsage.SeatKey, _ folder: String) -> AIUsage.Proof {
        source == .direct ? .verified(key) : .claudeFolder(folder, home: home)
    }

    /// Writes that asking a source gave nothing (the last numbers keep their own time).
    func publishNow(_ f: Failed, source: Source, seat: Seat, folder: String, at: Date, now: Date = Date()) -> Bool {
        guard let key = seatKey(seat), let checked = AIUsage.instant(at) else { return false }
        var check: [String: Any] = ["source": source.rawValue, "outcome": f.outcome, "checkedAt": checked]
        if let stage = f.stage { check["failureStage"] = stage }
        if let until = f.notBefore.flatMap(AIUsage.instant) { check["nextTryAt"] = until }
        return write(Self.record(key, windows: [], credits: [], check: check), proof: proof(source, key, folder), now: now)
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

    /// A newer reading of the same seat, for showing only. The seat is verified now: the numbers' own account by its ids, and the folder
    /// still signed in to it.
    func peerReading(than own: Usage, seat: Seat, folder: String, now: Date) -> Usage? {
        guard let key = seatKey(seat), folderSeat(folder) == key,
              case .success(let r) = AIUsage.peek(key, product: Self.product, now: now, maxAge: Self.maxAge, owner: owner, peers: peers),
              let meters = r.meters else { return nil }
        return Self.fresher(meters, than: own, now: now)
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

    /// `own` with every limit it shows replaced by a newer observation; nil when one of them has none. A record keeps one time for all
    /// its numbers, so a peer that saw only one limit since is left out rather than shown under a wrong time. The time is the oldest of
    /// the observations taken, each one's own, never this look's.
    static func fresher(_ meters: [AIUsage.Meter], than own: Usage, now: Date) -> Usage? {
        func over(_ resets: Date?) -> Bool { resets.map { $0 <= now } ?? false }
        func newer(_ id: String, _ scope: String) -> AIUsage.Meter? {
            meters.first { $0.id == id && $0.scope == scope && ($0.usedPercent != nil || $0.state != "active") && $0.observedAt > own.fetchedAt.addingTimeInterval(0.001) }
        }
        var u = own, taken: [AIUsage.Meter] = []
        if let m = newer("five_hour", "all") {
            u.noFiveHour = m.state == "inapplicable"
            u.fiveHour = u.noFiveHour ? nil : m.usedPercent ?? 0
            u.fiveHourResets = m.resetsAt
            taken.append(m)
        } else if own.fiveHour != nil, !over(own.fiveHourResets) { return nil }
        if let m = newer("weekly", "all"), m.usedPercent != nil {
            u.weekly = m.usedPercent; u.weeklyResets = m.resetsAt
            taken.append(m)
        } else if own.weekly != nil, !over(own.weeklyResets) { return nil }
        for (i, l) in own.scoped.enumerated() {
            if let scope = modelScope(l.name), let m = newer("weekly", scope), m.usedPercent != nil {
                u.scoped[i] = ScopedLimit(name: l.name, percent: m.usedPercent, resets: m.resetsAt)
                taken.append(m)
            } else if l.percent != nil, !over(l.resets) { return nil }
        }
        guard let oldest = taken.min(by: { $0.observedAt < $1.observedAt }) else { return nil }
        u.fetchedAt = oldest.observedAt
        u.source = Source.words(oldest.source)
        return u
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
