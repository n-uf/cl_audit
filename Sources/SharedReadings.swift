// SharedReadings: what cl_audit does with the readings this user's programs share (cl_kit's AgentUsageExchange, over agent-usage's v2
// exchange): what it publishes, what it shows of another program's, and when it leaves a source alone. Files only: no network, no server,
// no token.
//
// - What cl_audit measured itself goes into a folder of its own, readings/v2/<product>/<vendor>/s-<16 hex>.json under its data folder
//   (folders 0700, files 0600). A record holds percents, reset times, credits, when and from where, and an opaque key for the seat:
//   never an address, a name, a path, a prompt or a token. A direct reading is published only with a proof of whose it is: Anthropic's
//   profile reply for the very sign-in it was read with (`identify`). Claude Code's answers are the library's to file. The older status/
//   records are for this app's own screens and never go in.
// - The peers' folders (cl_quick's, and the temporary one of the library's command) are only read, and never made.
// - A peer's newer reading of the same seat is shown limit by limit, each with the time it was observed at (`merged`). It never becomes
//   a reading of cl_audit's: it is not given to the reader's machine, sends no alert and is never published again.
// - While a peer's reading is fresh, a scheduled read is left out (`covered`), and Claude Code is asked for a seat's numbers by one
//   program at a time (`askClaude`, under the library's lock).
// - A provider's "busy, not before …" that any of them met is kept to, also on Refresh now (`blocked`). A peer's word counts for ten
//   minutes at most (the library's rule).
//
// The exchange runs its calls on queues of its own; the answers the reader asks for come back on the main thread.

import AgentUsageDirect
import AgentUsageExchange
import AppLifecycle
import ClaudeAuth
import Foundation
import os
import ProfileCore

/// Every writer of the data folder that outlives a click goes through here, so that Uninstall can stop them for good before it moves the
/// folder to the Trash (Uninstall.run drains it).
enum AppGate { static let writers = LifecycleGate() }

final class SharedReadings: Sendable {
    /// Said to every program of this user after a record was written ("look again"; the kit posts it). A lost one does no harm: the
    /// readers look again at their own pace. "local.n-uf.agent-usage.changed", the same for every program that shares readings.
    static let changed = NoticeNames.exchange("agent-usage.changed")
    static let notificationPrefix = NoticeNames.exchangePrefix + "n-uf"

    static let vendor = "anthropic"

    /// Why asking a source gave nothing.
    struct Failed: Equatable, Sendable {
        var outcome: SourceCheck.Outcome
        var stage: String?
        /// The provider's own busy deadline (its Retry-After), never cl_audit's schedule.
        var notBefore: Date?
    }

    /// How the app names a record's source (the refresh key's tip: "numbers from Claude Code").
    static func words(_ source: UsageSource) -> String {
        switch source {
        case .subscriptionAPI: return UsageSourceName.endpoint
        case .claudeCode: return UsageSourceName.claude
        case let s where s.rawValue == "status_line": return "Claude Code's status line"
        default: return source.rawValue
        }
    }

    let exchange: UsageExchange
    /// By the sign-in's key: whose it is, as Anthropic's profile reply for it says.
    private let proofs = OSAllocatedUnfairLock(initialState: LastUsed<Task<SeatProof?, Never>>(20))
    private let asks = InTurn()

    init(_ exchange: UsageExchange) { self.exchange = exchange }

    /// `owner`: this app's data folder; `peers`: the folders it may look into.
    convenience init(owner: URL, peers: [URL], home: String = NSHomeDirectory(), prefix: String = SharedReadings.notificationPrefix, gate: LifecycleGate? = nil,
                     clock: @escaping @Sendable () -> Date = { Date() }) {
        self.init(UsageExchange(.init(owner: owner, peers: peers, home: home, notificationPrefix: prefix, gate: gate, records: Account.records, clock: clock)))
    }

#if CL_AUDIT_CHECKS
    /// A check build shares nothing unless a check gives it folders of its own.
    static var live: SharedReadings? {
        get { liveHeld.withLockUnchecked { $0 } }
        set {
            let old = liveHeld.withLockUnchecked { held -> SharedReadings? in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let liveHeld = OSAllocatedUnfairLock<SharedReadings?>(uncheckedState: nil)
#else
    /// The agent's own. (The window reads through it too: it never publishes a Claude reading, only the agent has a reader.)
    static let live: SharedReadings? = SharedReadings(owner: Store.folder, peers: peerRoots(), gate: AppGate.writers)
#endif

    /// The other programs' folders, named and nothing more: cl_quick's data folder beside this app's, and the library command's in the
    /// user's own temporary folder (asked of the system, never of $TMPDIR). None is made; one that isn't there has no readings.
    static func peerRoots(data: URL = Store.folder) -> [URL] {
        [data.deletingLastPathComponent().appendingPathComponent("cl_quick", isDirectory: true)] + [UsageExchange.Configuration.commandFolder].compactMap { $0 }
    }

    /// Nothing is written from now on, and what is being written is waited for: Uninstall moves the folder away next, and a late write
    /// would make it again. (An ask of Claude Code under way ends by its own time limit.)
    func close() async { await exchange.close() }

    // MARK: what the reader calls (main thread; the work is elsewhere)

    /// Anthropic's profile reply for a sign-in came in: whose it is, for what is read with it from now on.
    func identify(_ credential: DirectCredential, reply: Data) {
        let exchange = exchange
        // (one a renewal, of every profile's sign-in: a profile's reply is read once a sign-in, so one in use must not be lost to another's)
        let proof = Task { await Self.proof(credential, reply: reply, exchange) }
        let old = proofs.withLock { $0.keep(proof, for: credential.keyHash8) }
        withExtendedLifetime(old) {}            // (let go of once the lock is free)
    }

    func publish(_ u: Usage, seat: Seat, key: String, creditsRead: Bool) {
        Task { await publishNow(u, seat: seat, key: key, creditsRead: creditsRead) }
    }

    /// `key`: the sign-in's; when no reply has said whose that is, the folder must name the seat as the record is written.
    func publish(_ f: Failed, source: UsageSource, seat: Seat, key: String?, folder: AuthFolder, at: Date) {
        Task { await publishNow(f, source: source, seat: seat, key: key, folder: folder, at: at) }
    }

    /// Until when this source is not to be asked (nil: it may be): `then` on the main thread.
    @preconcurrency
    func blocked(_ source: UsageSource, seat: Seat?, folder: AuthFolder, then: @escaping @MainActor @Sendable (Date?) -> Void) {
        answer(then) { await self.blockedUntil(source, seat: seat, folder: folder) }
    }

    /// What the records hold of a seat now, or nil: `then` on the main thread. (`merged` says what of it is newer than one's own.)
    @preconcurrency
    func look(_ seat: Seat, folder: AuthFolder, peersOnly: Bool, then: @escaping @MainActor @Sendable (Seen?) -> Void) {
        answer(then) { await self.seen(seat, folder: folder, peersOnly: peersOnly) }
    }

    /// Whether another program has read the seat's plan limits within `within`: `then` on the main thread.
    @preconcurrency
    func covered(_ seat: Seat, folder: AuthFolder, within: TimeInterval, noFiveHour: Bool, then: @escaping @MainActor @Sendable (Bool) -> Void) {
        answer(then) { await self.coveredByPeers(seat, folder: folder, within: within, noFiveHour: noFiveHour) }
    }

    /// Claude Code asked for the folder's numbers, one ask at a time across every profile. `seat`: the one the numbers must be of; nil:
    /// it isn't known, and what comes back is the folder's own to show and shared with nobody. `claude`: where it is (looked for off the
    /// main thread). `stillWanted` is asked on the main thread just before the ask would start (a reader removed or its folder or account
    /// moved on while the ask waited): when it says no, nothing is started. `done` on the main thread.
    @preconcurrency
    func ask(seat: Seat?, folder: AuthFolder, claude: @escaping @Sendable () -> String?, stillWanted: @escaping @MainActor @Sendable () -> Bool,
             done: @escaping @MainActor @Sendable (Asked) -> Void) {
        answer(done) { [self] in
            await asks.run {
                guard await MainActor.run(body: stillWanted), let claude = await offMain({ FolderGuard.folderReady(folder.path) ? claude() : nil }) else { return .nothing }
                return await self.askClaude(claude, seat: seat, folder: folder, limit: Self.timeout)
            }
        }
    }

    /// An ask of Claude Code is stopped after this long.
    static let timeout: TimeInterval = 30

    private func answer<T: Sendable>(_ then: @escaping @MainActor @Sendable (T) -> Void, _ work: @escaping @Sendable () async -> T) {
        Task { let r = await work(); await MainActor.run { then(r) } }
    }

    // MARK: the work (never on the main thread)

    /// The proof that a direct reading is of the account its sign-in's profile reply names: the library reads the reply itself, as the
    /// answer to a read with that sign-in. Nothing goes over the network: Anthropic has answered already.
    private static func proof(_ credential: DirectCredential, reply: Data, _ exchange: UsageExchange) async -> SeatProof? {
        do {
            let reader = try await DirectReader.open(.init(folder: AuthFolder(path: exchange.configuration.home)), exchange: exchange,
                                                     credentials: Held(credential: credential), http: Answered(profile: reply))
            let proof = try await reader.proof(of: reader.read(DirectReadRequest(profile: true)))
            await reader.close(saving: false)
            return proof
        } catch { reportUsage("whose a sign-in is: \(error)"); return nil }
    }
    private struct Held: CredentialSource {
        let credential: DirectCredential
        func credential(for folder: AuthFolder) -> DirectSignIn { .signedIn(credential) }
    }
    /// The one reply there is; there are no numbers to be had here.
    private struct Answered: HTTPTransport {
        let profile: Data
        func get(_ request: DirectHTTPRequest) async throws(DirectHTTPFailure) -> DirectHTTPReply {
            request.url.lastPathComponent == "profile" ? DirectHTTPReply(status: 200, body: profile) : DirectHTTPReply(status: 503, body: Data())
        }
    }

    /// Whose the sign-in with this key is; nil: no reply has said, or it named no whole seat.
    private func proven(_ key: String?) async -> SeatProof? {
        guard let key, let known = proofs.withLock({ $0.use(key) }) else { return nil }
        return await known.value
    }

    /// Writes a direct reading of cl_audit's own under its seat, and says so. True when it was written.
    @discardableResult
    func publishNow(_ u: Usage, seat: Seat, key: String, creditsRead: Bool) async -> Bool {
        guard u.source == UsageSourceName.endpoint, let mine = await seatKey(seat) else { return false }
        guard let proof = await proven(key), proof.seat == mine else { reportUsage("not shared: whose the sign-in is isn't confirmed"); return false }
        // (credits carried on from an older reading keep that one's time: they are not this one's to publish)
        guard var record = u.direct.record(for: mine, withCredits: creditsRead, producerVersion: Self.producer) else { return false }
        // (what is left of the cap too: the kit's record gives the two amounts and leaves this to its caller)
        for i in record.credits.indices { record.credits[i].remaining = Self.left(of: record.credits[i].limit, after: record.credits[i].used) }
        return await write(record, proof)
    }

    /// `limit - used`, exactly, and never below zero; nil when one of them isn't known.
    static func left(of limit: ExactDecimal?, after used: ExactDecimal?) -> ExactDecimal? {
        let plain = Locale(identifier: "en_US_POSIX")
        guard let limit, let used, let all = Decimal(string: limit.text, locale: plain), let gone = Decimal(string: used.text, locale: plain) else { return nil }
        return ExactDecimal("\(max(all - gone, 0))")
    }

    /// Writes that asking a source gave nothing (the last numbers keep their own time).
    @discardableResult
    func publishNow(_ f: Failed, source: UsageSource, seat: Seat, key: String?, folder: AuthFolder, at: Date) async -> Bool {
        guard let mine = await seatKey(seat) else { return false }
        var proof = source == .subscriptionAPI ? await proven(key) : nil
        if proof?.seat != mine { proof = try? await exchange.folderProof(folder) }
        guard let proof, let record = UsageRecord.failed(mine, source: source, outcome: f.outcome, stage: f.stage, nextTryAt: f.notBefore, at: at, producerVersion: Self.producer) else { return false }
        return await write(record, proof)
    }

    private func write(_ record: UsageRecord, _ proof: SeatProof) async -> Bool {
        do {
            switch try await exchange.publish(record, verifiedBy: proof) {
            case .published: return true
            case .refused(let why): reportUsage("not shared: \(why.rawValue)")
            }
        } catch { reportUsage("not shared: \(error)") }
        return false
    }

    /// The program's version as the contract takes one; a build with none says the library's.
    private static var producer: String { Store.version.first?.isNumber == true ? Store.version : UsageExchange.libraryVersion }

    func blockedUntil(_ source: UsageSource, seat: Seat?, folder: AuthFolder) async -> Date? {
        // (before a token's account is known, the folder's own record says whose limits these are: enough to leave a busy provider alone)
        var key: SeatKey?
        if let seat { key = await seatKey(seat) }
        if key == nil { key = await folderSeat(folder) }
        guard let key, let r = try? await exchange.peek(key) else { return nil }
        return r.busyUntil(source, now: exchange.configuration.clock())
    }

    /// What the records hold of a seat, for showing only. The seat is verified now: by both its ids, and the folder still signed in to it.
    /// `peersOnly`: this app's own records are left out (its sign-in is gone, and its own old numbers with it).
    func seen(_ seat: Seat, folder: AuthFolder, peersOnly: Bool) async -> Seen? {
        guard let key = await seatKey(seat), await folderSeat(folder) == key,
              let shown = try? await exchange.peek(key, scope: peersOnly ? .peers : .everyone).snapshot else { return nil }
        return Seen(shown)
    }

    /// The other programs' records alone hold both plan limits (the 5-hour one unless the plan has none), each observed within `within`.
    /// One limit of two is no reading: the other would go unread.
    func coveredByPeers(_ seat: Seat, folder: AuthFolder, within: TimeInterval, noFiveHour: Bool) async -> Bool {
        guard let there = await seen(seat, folder: folder, peersOnly: true) else { return false }
        let now = exchange.configuration.clock()
        return (noFiveHour ? [UsageWindow.weekly] : [UsageWindow.fiveHour, UsageWindow.weekly]).allSatisfy { id in
            there.windows.contains { $0.id == id && $0.scope == UsageWindow.everything && $0.says && now.timeIntervalSince($0.observedAt.date) < within }
        }
    }

    // MARK: Claude Code, asked by one program at a time

    /// What an ask of Claude Code came to.
    enum Asked: Equatable {
        /// Claude Code's own answer to this program. It is in the shared records already, or can't be (whose it is wasn't certain).
        case numbers(Usage)
        /// It answered, with no limits at all: what it says for a folder whose account has no plan, and for one with no sign-in.
        case noLimits
        /// It was asked and gave nothing, or wasn't asked (no `claude`, the folder not there, no longer wanted).
        case nothing
        /// Not asked: another program has just asked or is asking, or the provider said to wait. What they found is in their records.
        case leftToOthers
        /// Claude Code is on another account than this seat: whatever it said is dropped.
        case otherAccount
    }

    /// Asks Claude Code for a seat's numbers, once among all of this user's programs: whoever holds the seat's lock asks, the others wait
    /// and use what it found (the library's refresh, which starts `claude` in its own clean way and writes the result into this app's own
    /// record). Called when the reader needs numbers (its direct read failed): what is there already, one window a chat has just seen say,
    /// isn't enough then (`isManual`), but an answer that came since it began to wait, or seconds ago, is, and a provider's deadline holds
    /// all the same. Takes up to `limit` twice.
    func askClaude(_ claude: String, seat: Seat?, folder: AuthFolder, limit: TimeInterval) async -> Asked {
        var key: SeatKey?
        if let seat {
            guard let subject = Self.subject(seat) else { return .nothing }
            do { key = try await exchange.seatKey(for: subject) } catch { return error.kind == .closed ? .leftToOthers : .nothing }
        }
        let began = exchange.configuration.clock(), r: UsageResult
        do {
            r = try await exchange.refresh(RefreshRequest(.claudeCode(claude: claude, folder: folder), seat: key, isManual: true, wait: .seconds(limit), timeout: .seconds(limit)))
        } catch {
            if error.kind == .closed { return .leftToOthers }
            reportUsage("Claude Code not asked: \(error)")
            return .nothing
        }
        if r.degraded == .identityChanged { return .otherAccount }
        switch r.refresh {
        case .refreshed:
            // (this app's own record after its write, under the seat the ask itself found when none was given. The result holds the peers'
            // readings too: when the record can't be had, only what is Claude Code's and new in it is the answer)
            var own: UsageResult?
            if r.published == true, let key = key ?? r.seatKey { own = try? await exchange.peek(key, scope: .own) }
            return Self.answered(own ?? r, since: began, ownRecord: own != nil).map(Asked.numbers) ?? .nothing
        case .failed:
            let said = r.check(.claudeCode)?.outcome
            return said == .empty || said == .noPlan || said == .noSignIn ? .noLimits : .nothing
        default: return .leftToOthers
        }
    }

    /// Both ids, or no key: a Claude account's limits belong to an organisation.
    private static func subject(_ seat: Seat) -> SeatSubject? {
        guard !seat.account.isEmpty, let org = seat.organization, !org.isEmpty else { return nil }
        return .account(vendor: vendor, id: seat.account, organization: org)
    }
    func seatKey(_ seat: Seat) async -> SeatKey? {
        guard let subject = Self.subject(seat) else { return nil }
        return try? await exchange.seatKey(for: subject)
    }

    private func folderSeat(_ folder: AuthFolder) async -> SeatKey? { try? await exchange.seat(of: folder).seatKey }

    // MARK: pure: what is newer in the records

    /// A seat's limits and balances as the library picked them from the records, each with its own time and source.
    struct Seen: Equatable, Sendable {
        var windows: [UsageWindow]
        var credits: [UsageCredit] = []

        init(windows: [UsageWindow], credits: [UsageCredit] = []) { self.windows = windows; self.credits = credits }
        init(_ s: UsageResult.Snapshot) { self.init(windows: s.windows.map(\.window), credits: s.credits.map(\.credit)) }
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
        func newer(_ id: String, _ scope: String = UsageWindow.everything) -> UsageWindow? {
            seen.windows.first { $0.id == id && $0.scope == scope && $0.says && $0.observedAt.date > since }
        }
        var u = own ?? Usage(fetchedAt: now, source: ""), took = false
        var from: [String: (at: Date, source: String)] = [:]
        /// One's own number still stands: it has one, and its reset hasn't passed.
        func keep(_ key: String, _ percent: Double?, _ resets: Date?) {
            if let own, percent != nil, !Freshness.passed(resets, now: now) { from[key] = (own.fetchedAt, own.source) }
        }
        func take(_ key: String, _ w: UsageWindow) { from[key] = (w.observedAt.date, words(w.source)); took = true }

        keep("5h", u.fiveHour, u.fiveHourResets); keep("wk", u.weekly, u.weeklyResets)
        if let w = newer(UsageWindow.fiveHour) {
            take("5h", w)
            u.noFiveHour = w.state == .inapplicable
            if u.noFiveHour { from["5h"] = nil }
            u.fiveHour = u.noFiveHour ? nil : w.usedPercent ?? 0
            u.fiveHourResets = w.resetsAt?.date
        }
        if let w = newer(UsageWindow.weekly), w.usedPercent != nil {
            take("wk", w)
            u.weekly = w.usedPercent; u.weeklyResets = w.resetsAt?.date
        }
        for (i, l) in u.scoped.enumerated() {
            keep(l.key, l.percent, l.resets)
            guard let scope = ClaudeMeter.scope(model: l.name), let w = newer(UsageWindow.weekly, scope), w.usedPercent != nil else { continue }
            take(l.key, w)
            u.scoped[i] = ScopedLimit(name: l.name, percent: w.usedPercent, resets: w.resetsAt?.date)
        }
        // (a model's limit only the others have seen since)
        let named = Set(u.scoped.compactMap { ClaudeMeter.scope(model: $0.name) })
        for w in seen.windows where w.id == UsageWindow.weekly && !named.contains(w.scope) && w.usedPercent != nil && w.observedAt.date > since {
            guard let name = modelName(w.scope) else { continue }
            let l = ScopedLimit(name: name, percent: w.usedPercent, resets: w.resetsAt?.date)
            take(l.key, w)
            u.scoped.append(l)
        }
        var creditsAt = creditsAt ?? (own?.credits == nil ? nil : own?.fetchedAt)
        if let c = extra(seen.credits), c.observedAt.date > max(since, creditsAt ?? .distantPast) {
            u.credits = Credits.carry(Credits(c), from: own?.credits, now: c.observedAt.date)
            creditsAt = c.observedAt.date; took = true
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
    static func answered(_ r: UsageResult, since: Date, ownRecord: Bool) -> Usage? {
        let seen = r.snapshot.map(Seen.init) ?? Seen(windows: [])
        func new(_ source: UsageSource, _ at: UTCInstant) -> Bool { source == .claudeCode && at.date > since.addingTimeInterval(-0.001) }
        func plan(_ id: String) -> UsageWindow? {
            seen.windows.first { $0.id == id && $0.scope == UsageWindow.everything && $0.says && (ownRecord || new($0.source, $0.observedAt)) }
        }
        let five = plan(UsageWindow.fiveHour), week = plan(UsageWindow.weekly).flatMap { $0.usedPercent == nil ? nil : $0 }
        guard let at = [five, week].compactMap({ $0?.observedAt.date }).min() else { return nil }
        var u = Usage(fetchedAt: at, source: UsageSourceName.claude)
        u.noFiveHour = five?.state == .inapplicable
        u.fiveHour = u.noFiveHour ? nil : five.map { $0.usedPercent ?? 0 }; u.fiveHourResets = five?.resetsAt?.date
        u.weekly = week?.usedPercent; u.weeklyResets = week?.resetsAt?.date
        u.scoped = seen.windows.filter { $0.id == UsageWindow.weekly && $0.usedPercent != nil && new($0.source, $0.observedAt) }.compactMap { w in
            modelName(w.scope).map { ScopedLimit(name: $0, percent: w.usedPercent, resets: w.resetsAt?.date) }
        }
        u.credits = extra(seen.credits).flatMap { new($0.source, $0.observedAt) ? Credits($0) : nil }
        return u
    }

    /// Claude's usage credits among a seat's balances.
    private static func extra(_ all: [UsageCredit]) -> UsageCredit? { all.first { $0.id == "extra_usage" && $0.scope == UsageWindow.everything } }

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

extension UsageWindow {
    /// It says how much is used: a percent, or that nothing is or the plan has no such limit.
    var says: Bool { usedPercent != nil || state != .active }
}

extension Credits {
    /// A balance as the records say it.
    init(_ c: UsageCredit) {
        self.init(enabled: c.enabled ?? false, used: c.used?.approximate, cap: c.limit?.approximate, currency: c.currency, out: c.exhausted ?? false)
    }
}

/// Blocking work on a queue for that, awaited: never on the main thread or one of Swift's.
@preconcurrency func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { c in DispatchQueue.global(qos: .utility).async { c.resume(returning: work()) } }
}

/// At most `limit` values by key: one more takes the place of the one unused longest, never of the others.
struct LastUsed<Value> {
    private let limit: Int
    private var values: [String: Value] = [:]
    /// The keys, the one unused longest first.
    private(set) var keys: [String] = []

    init(_ limit: Int) { self.limit = max(1, limit) }

    /// Gives back what it let go of for it: the key's value before, and the ones there was no more room for.
    @discardableResult
    mutating func keep(_ value: Value, for key: String) -> [Value] {
        var gone = values.updateValue(value, forKey: key).map { [$0] } ?? []
        touch(key)
        while keys.count > limit { if let old = values.removeValue(forKey: keys.removeFirst()) { gone.append(old) } }
        return gone
    }
    mutating func use(_ key: String) -> Value? {
        guard let value = values[key] else { return nil }
        touch(key)
        return value
    }
    private mutating func touch(_ key: String) { keys.removeAll { $0 == key }; keys.append(key) }
}

extension LastUsed: Sendable where Value: Sendable {}

/// One piece of work at a time, in the order asked.
actor InTurn {
    private var last: Task<Void, Never>?
    @preconcurrency func run<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
        let before = last
        let mine = Task { await before?.value; return await work() }
        last = Task { _ = await mine.value }
        return await mine.value
    }
}
