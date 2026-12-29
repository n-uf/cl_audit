// ToolService: the run-time of the non-Claude tool profiles (Codex, Antigravity), one a program. No view here.
//
// - The profiles are tools.json in cl_audit's own folder, under accounts.lock, and their readings tool-status/<id>.json (ToolProfiles.swift).
// - ToolProfileCollector (ToolCollector.swift) says who is due and writes; what reads a tool is the exchange (cl_kit's UsageExchange), under
//   this Mac's own seat keys: Codex's session files (its sign-in file is never opened), and Antigravity's own command, which is started
//   only after the person's consent (ToolCollectionGate).
// - migrateOnce: the profiles made once, from files and the old Dashboard card's choice. Nothing is started by it.
// - A profile whose alerts are on is told about by the group and limit that crossed (ToolAlertEvaluator), through the agent's alert.
// - close: for Uninstall. Once it returns nothing here writes to the data folder or starts anything.

import AgentUsageExchange
import AppLifecycle
import CryptoKit
import Darwin
import Foundation
import os
import ProfileCore

actor ToolService {
    /// Said after tools.json or a tool's status was written (object: the writing process's id).
    static let changed = NoticeNames.app("tools-changed")
    /// What the person said about Antigravity on the old Dashboard card (OtherProducts.swift): "shown" or "hidden".
    static let legacyAntigravityKey = "otherProduct.antigravity"
    private static let alertsKey = "toolAlerts"
    private static let antigravityFolder = ".gemini/antigravity-cli"

    /// One notification, as it is sent.
    struct Alert: Equatable, Sendable {
        var id: String
        var title: String
        var body: String
        var thread: String
    }

#if CL_AUDIT_CHECKS
    /// A check build finds nothing and tells nobody unless a check makes a service of its own.
    static let shared = ToolService(owner: Store.folder, home: Store.folder.appendingPathComponent("no-home").path,
                                    defaults: UserDefaults(suiteName: "cl-audit-tools-\(Darwin.getpid())") ?? .standard,
                                    prefix: "test.\(Darwin.getpid())", announce: {}, send: { _ in 1 })
#else
    static let shared = ToolService(owner: Store.folder, home: NSHomeDirectory(), defaults: CapacityPrefsStore.defaults, gate: AppGate.writers)
#endif

    nonisolated let store: ToolProfilesStore
    private let exchange: UsageExchange
    private let collector: ToolProfileCollector
    private let home: String
    private let defaults: UserDefaults
    private let clock: @Sendable () -> Date
    private let announce: @Sendable () -> Void
    private let send: @Sendable (Alert) -> Int32
    /// The moment a `collectDue(now:)` or `refresh(id:now:)` is taken to run at.
    private let moment: OSAllocatedUnfairLock<Date?>
    /// The profiles a person asked about, while they are read: how many asks of each are under way.
    private let asked: OSAllocatedUnfairLock<[String: Int]>
#if CL_AUDIT_CHECKS
    /// Called as a tool is about to be read, with whether a person asked: a check holds the read there.
    nonisolated let readingForChecks = OSAllocatedUnfairLock<(@Sendable (Bool) async -> Void)?>(initialState: nil)
    nonisolated var askedForChecks: [String: Int] { asked.withLock { $0 } }
#endif
    private let closed = OSAllocatedUnfairLock(initialState: false)
    /// Every call that may write, so that `close` can wait for them.
    private let calls = LifecycleGate()
    private let files = DispatchQueue(label: "n-uf.cl-audit.tool-service", qos: .utility)
    private var sweep: Task<[ToolCollectionResult], Never>?
    private var alerting: Task<Void, Never>?
    private var trouble: String?

    init(owner: URL, home: String, defaults: UserDefaults, prefix: String = SharedReadings.notificationPrefix, gate: LifecycleGate? = nil,
         clock: @escaping @Sendable () -> Date = { Date() }, announce: @escaping @Sendable () -> Void = { ToolService.post() },
         send: @escaping @Sendable (Alert) -> Int32 = { UsageReader.post(id: $0.id, title: $0.title, body: $0.body, thread: $0.thread) }) {
        let moment = OSAllocatedUnfairLock<Date?>(initialState: nil), asked = OSAllocatedUnfairLock<[String: Int]>(initialState: [:])
        let time: @Sendable () -> Date = { moment.withLock { $0 } ?? clock() }
        let store = ToolProfilesStore(baseFolder: owner)
        let exchange = UsageExchange(.init(owner: owner, home: home, notificationPrefix: prefix, gate: gate, clock: time))
#if CL_AUDIT_CHECKS
        let probe = Probe(exchange: exchange, home: home, asked: asked, reading: readingForChecks)
#else
        let probe = Probe(exchange: exchange, home: home, asked: asked)
#endif
        self.store = store
        self.exchange = exchange
        collector = ToolProfileCollector(store: store, clock: time, runner: { await probe.read($0) })
        self.home = home
        self.defaults = defaults
        self.clock = time
        self.announce = announce
        self.send = send
        self.moment = moment
        self.asked = asked
    }

    private static func post() {
#if !CL_AUDIT_CHECKS
        DistributedNotificationCenter.default().postNotificationName(changed, object: "\(Darwin.getpid())", userInfo: nil, deliverImmediately: true)
#endif
    }

    /// Says tools.json was written by someone else than the service (Settings), so the agent takes it in at once.
    static func postChanged() { post() }

    // MARK: what the program calls

    /// Makes tools.json from what this Mac has, when it isn't there: files and the old card's choice, nothing started. A Mac with
    /// nothing to put in it gets no file. True when it was written.
    @discardableResult
    func migrateOnce() async -> Bool {
        await whileOpen(false) {
            let wrote = await self.migrate()
            if wrote { self.announce() }
            return wrote
        }
    }

    /// The old Dashboard card's Show limits and Stop, kept on the Antigravity profile until the card goes.
    func applyLegacyAntigravity(shown: Bool) async {
        await whileOpen(()) {
            let made = await self.migrate()
            let chosen = await self.choose(shown: shown)
            if made || chosen { self.announce() }
        }
    }

    /// The profiles as tools.json has them now; what was kept about alerts of one that is gone is let go of.
    @discardableResult
    func reload() async -> [ToolProfileEntry] {
        await whileOpen([]) { await self.reread() }
    }

    /// Reads every profile that is due. A call made while one is under way takes that one's results.
    @discardableResult
    func collectDue(now: Date? = nil) async -> [ToolCollectionResult] {
        if let sweep { return await sweep.value }
        let task = Task { await self.sweepNow(now) }
        sweep = task
        defer { sweep = nil }
        return await task.value
    }

    /// A person asked: the profile `id`, or every one (nil), is read now, when the gate lets it be.
    @discardableResult
    func refresh(id: String? = nil, now: Date? = nil) async -> [ToolCollectionResult] {
        await whileOpen([]) { await self.readNow(id, at: now) }
    }

    /// Ends for good: nothing begins any more, what is under way is waited for (Antigravity's command ends by its own time limit).
    /// Uninstall moves the data folder away next, and a late write would make it again.
    func close() async {
        closed.withLock { $0 = true }
        await collector.close()
        await exchange.close()
        await calls.drain()
    }

    // MARK: the work

    private func whileOpen<T: Sendable>(_ otherwise: T, _ body: @escaping @Sendable () async -> T) async -> T {
        guard !closed.withLock({ $0 }) else { return otherwise }
        return (try? await calls.write { await body() }) ?? otherwise
    }

    /// Store calls wait for locks and the disk: never on Swift's own threads.
    private func offActor<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        let queue = files
        return await withCheckedContinuation { done in queue.async { done.resume(returning: body()) } }
    }

    private func sweepNow(_ now: Date?) async -> [ToolCollectionResult] {
        await whileOpen([]) { await self.readDue(at: now) }
    }

    private func readDue(at now: Date?) async -> [ToolCollectionResult] {
        moment.withLock { $0 = now }
        defer { moment.withLock { $0 = nil } }
        let results = await collector.collectDue()
        await settle(results)
        return results
    }

    private func readNow(_ id: String?, at now: Date?) async -> [ToolCollectionResult] {
        let ids = await reread().map(\.id).filter { id == nil || $0 == id }
        moment.withLock { $0 = now }
        defer { moment.withLock { $0 = nil } }
        var results: [ToolCollectionResult] = []
        for one in ids {
            asked.withLock { $0[one, default: 0] += 1 }
            results.append(await collector.collect(profileID: one, force: true))
            asked.withLock { $0[one] = $0[one].flatMap { $0 > 1 ? $0 - 1 : nil } }
        }
        await settle(results)
        return results
    }

    private func reread() async -> [ToolProfileEntry] {
        let store = self.store
        guard let profiles = await offActor({ try? store.load().profiles }) else { return [] }
        // (nor what was kept about a folder or a command the profile no longer has)
        let sources = Dictionary(profiles.map { ($0.id, $0.sourceID) }, uniquingKeysWith: { a, _ in a }), kept = alertStates()
        let current = kept.filter { sources[$0.key] != nil && sources[$0.key] == $0.value.source }
        if current.count != kept.count { keep(current) }
        return profiles
    }

    private func settle(_ results: [ToolCollectionResult]) async {
        var wrote = false, failed: String?
        for result in results {
            switch result {
            case .collected(let record):
                wrote = true
                await alert(record)
            case .timedOut: wrote = true
            case .storeFailed(_, let why): failed = why
            default: break
            }
        }
        // (once a trouble, not at every tick)
        if let failed, failed != trouble { agentLog.error("tools: not saved: \(failed, privacy: .private)") }
        trouble = failed
        if wrote { announce() }
    }

    // MARK: the profiles made

    private func migrationInput(_ state: ToolProfilesFileState, codex: String?, choice: String?, accents: [String]) -> ToolMigrationInput {
        ToolMigrationInput(fileState: state, codexFolder: codex, antigravityFolder: home + "/" + Self.antigravityFolder,
                           antigravityBinaryCandidates: Self.agyPlaces(home: home), legacyAntigravityPreference: choice, usedAccents: accents)
    }

    private func migrate() async -> Bool {
        let store = self.store
        let state = await offActor { ToolMigrationPlanner.inspectStoreFileState(at: store) }
        guard case .missing = state else {
            if case .unreadable(let why) = state { agentLog.error("tools: tools.json can't be read, left as it is: \(why, privacy: .private)") }
            return false
        }
        // (the profiles' file is read under its lock, which may be waited for)
        let accents = await offActor { Store.load().map { $0.accentColor.rawValue } }
        let input = migrationInput(state, codex: home + "/.codex", choice: defaults.string(forKey: Self.legacyAntigravityKey), accents: accents)
        return await offActor {
            guard case .create(let planned) = ToolMigrationPlanner.plan(input),
                  !planned.profiles.isEmpty || !planned.dismissedDefaults.isEmpty else { return false }
            var made = false
            do {
                try store.edit { document in
                    // (another cl_audit made it in between: its stays)
                    guard document.profiles.isEmpty, document.dismissedDefaults.isEmpty else { return }
                    document = planned
                    made = true
                }
            } catch {
                agentLog.error("tools: tools.json wasn't made: \(PlainWords.why(error), privacy: .public)")
                return false
            }
            return made
        }
    }

    /// Consent given or taken back on the old card: on the profile cl_audit found itself, which is made if it wasn't yet.
    private func choose(shown: Bool) async -> Bool {
        let store = self.store
        guard case .present(let document) = await offActor({ ToolMigrationPlanner.inspectStoreFileState(at: store) }) else { return false }
        let found = document.profiles.first { $0.provider == .antigravity && $0.autoDiscovered }
        if let found, found.probeConsent == shown { return false }
        if found == nil, !shown || document.profiles.contains(where: { $0.provider == .antigravity }) { return false }
        let input = migrationInput(.missing, codex: nil, choice: "shown", accents: document.profiles.map(\.accent))
        return await offActor {
            var added: ToolProfileEntry?
            if found == nil {
                guard case .create(let planned) = ToolMigrationPlanner.plan(input), let entry = planned.profiles.first else { return false }
                added = entry
            }
            do {
                try store.edit { latest in
                    if let found, let i = latest.profiles.firstIndex(where: { $0.id == found.id }) {
                        latest.profiles[i].probeConsent = shown
                    } else if let added, !latest.profiles.contains(where: { $0.provider == .antigravity }) {
                        latest.dismissedDefaults.removeAll { $0 == ProviderKind.antigravity.rawValue }
                        latest.profiles.append(added)
                    }
                }
            } catch {
                agentLog.error("tools: the choice wasn't saved: \(PlainWords.why(error), privacy: .public)")
                return false
            }
            return true
        }
    }

    // MARK: alerts

    private func alertStates() -> [String: ToolAlertState] {
        defaults.data(forKey: Self.alertsKey).flatMap { try? JSONDecoder().decode([String: ToolAlertState].self, from: $0) } ?? [:]
    }

    private func keep(_ states: [String: ToolAlertState]) {
        if let data = try? JSONEncoder().encode(states) { defaults.set(data, forKey: Self.alertsKey) }
    }

    /// One evaluation at a time: two of one reading would send it twice.
    private func alert(_ record: ToolStatusRecord) async {
        let before = alerting
        let turn = Task {
            await before?.value
            await self.evaluate(record)
        }
        alerting = turn
        await turn.value
    }

    private func evaluate(_ record: ToolStatusRecord) async {
        let store = self.store, id = record.profileID
        guard !closed.withLock({ $0 }), let profile = await offActor({ (try? store.load())?.profiles.first { $0.id == id } }) else { return }
        // (a reading of what the profile no longer is, is told to nobody)
        guard record.extraFields[ToolStatusRecord.sourceFieldName] == .string(profile.sourceID) else { return }
        let now = clock(), kept = alertStates()[id], fresh = ToolAlertState(source: profile.sourceID)
        let prior = kept?.source == profile.sourceID ? kept ?? fresh : fresh
        let config = ToolAlertConfig(notifyPercent: Double(profile.effectiveNotifyPercent), notifyBack: profile.effectiveNotifyBack)
        let found = ToolAlertEvaluator.evaluate(profile: profile, windows: record.limits, observedAt: record.updatedAt, now: now, config: config, priorState: prior)
        var next = found.nextState
        let grouped = profile.capabilities.supportsMultiGroupLimits || found.visibleGroups.count > 1
        for event in found.events {
            let alert = Self.words(event, profile: profile, grouped: grouped, now: now), send = self.send
            let code = await withCheckedContinuation { done in DispatchQueue.global(qos: .utility).async { done.resume(returning: send(alert)) } }
            // (not sent: as if it hadn't happened, so the next reading tries again)
            if code != 0 {
                let slot = ToolAlertSlotKey(profileID: id, groupID: event.groupID, windowKind: event.windowKind)
                next.slots[slot] = prior.slots[slot]
            }
        }
        guard next != kept ?? fresh else { return }
        var states = alertStates()
        states[id] = next
        keep(states)
    }

    static func words(_ event: ToolAlertEvent, profile: ToolProfileEntry, grouped: Bool, now: Date) -> Alert {
        let provider = event.provider.displayName
        var who = profile.name.isEmpty ? provider : profile.name
        if !who.localizedCaseInsensitiveContains(provider) { who = "\(provider) \(who)" }
        if grouped, event.groupID != "all" { who += " · \(event.groupLabel)" }
        let limit: String
        switch event.windowKind {
        case .fiveHour: limit = "5-hour limit"
        case .weekly: limit = "weekly limit"
        case .other: limit = "limit"
        }
        let stamp = event.resetsAt.map { Int($0.timeIntervalSince1970) } ?? Int(now.timeIntervalSince1970 / 86400)
        let id = "\(profile.id).\(event.kind.rawValue).\(event.groupID).\(event.windowKind.rawValue).\(stamp)"
        switch event.kind {
        case .thresholdCrossed:
            return Alert(id: id, title: "\(who): \(limit) at \(Int(event.usedPercent.rounded()))%",
                         body: event.resetsAt.map { "Resets \(TimeWords.when($0, now: now))" } ?? "", thread: profile.id)
        case .recovered:
            return Alert(id: id, title: "\(who): \(limit) has room again", body: "", thread: profile.id)
        }
    }

    // MARK: reading a tool

    /// Where `agy` installs itself.
    static func agyPlaces(home: String) -> [String] { [home + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"] }

    /// The HOME `agy` is run with for a profile's folder: the folder's own home, or the folder itself.
    static func antigravityHome(_ folder: String) -> String { ToolMigrationPlanner.antigravityHome(folder) }

    /// The profile name a folder's local seat key is made from, as agent-usage makes it: "default" for the tool's usual folder in
    /// the user's own home (the account's, whatever $HOME says), else a short hash of the real path.
    static func seatProfile(folder: String, usual: String, userHome: String? = ToolService.accountHome()) -> String {
        func real(_ path: String) -> String {
            guard let resolved = Darwin.realpath(path, nil) else { return path }
            defer { Darwin.free(resolved) }
            return String(cString: resolved)
        }
        let own = real(folder)
        if let userHome, own == real(userHome + "/" + usual) { return "default" }
        let digits = SHA256.hash(data: Data(own.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "folder-" + digits
    }

    static func accountHome() -> String? {
        var entry = passwd(), found: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16 * 1024)
        return buffer.withUnsafeMutableBufferPointer { space -> String? in
            guard Darwin.getpwuid_r(Darwin.getuid(), &entry, space.baseAddress, space.count, &found) == 0, found != nil,
                  let dir = entry.pw_dir else { return nil }
            return String(cString: dir)
        }
    }

    /// What the exchange answered, as a status record takes it. A reading is as old as its newest limit.
    static func outcome(of result: UsageResult, seatKey: SeatKey, provider: ProviderKind) -> ToolCollectionOutcome {
        var limits: [ToolLimitWindow] = [], observed: [Date] = []
        for reading in result.snapshot?.windows ?? [] {
            let window = reading.window
            guard window.state != .inapplicable, let used = window.usedPercent else { continue }
            limits.append(ToolLimitWindow(group: window.scope, kind: ToolLimitWindowKind(rawValue: window.id), usedPercent: used,
                                          resetsAt: window.resetsAt?.date, active: window.state == .active))
            observed.append(window.observedAt.date)
        }
        guard result.refresh != .failed, result.refresh != .noSource, let newest = observed.max() else {
            let check = result.checks.max { $0.checkedAt.date < $1.checkedAt.date }
            return .failure(state: check?.outcome == .empty ? "empty" : "error",
                            problem: "\(provider.displayName) gave no reading" + (check.map { " (\($0.outcome.rawValue))" } ?? ""),
                            seatKey: seatKey.rawValue)
        }
        let credit = result.snapshot?.credits.first { $0.credit.remaining != nil }?.credit
        return .ok(limits: limits, creditsRemaining: credit?.remaining?.approximate, creditsCurrency: credit?.currency,
                   seatKey: seatKey.rawValue, collectedAt: newest)
    }

    /// The collector's runner: one profile's tool, asked through the exchange.
    private struct Probe: Sendable {
        let exchange: UsageExchange
        let home: String
        let asked: OSAllocatedUnfairLock<[String: Int]>
#if CL_AUDIT_CHECKS
        let reading: OSAllocatedUnfairLock<(@Sendable (Bool) async -> Void)?>
#endif

        func read(_ profile: ToolProfileEntry) async -> ToolCollectionOutcome {
            guard ToolCollectionGate.evaluate(profile).isAllowed else {
                return .failure(state: "gated", problem: "cl_audit isn't allowed to read it")
            }
            // (no link anywhere in its path, the user's own, and nobody else can write to it)
            guard let verified = try? ToolDirectorySecurity.openVerifiedOwnedDirectory(at: profile.folder) else {
                return .failure(problem: "Its folder isn't there, or isn't safe to read")
            }
            _ = Darwin.close(verified.fd)
            let folder = verified.normalizedPath
            let source: RefreshRequest.Source, vendor: String, product: Product, seatFolder: String, usual: String
            switch profile.provider {
            case .codex:
                (source, vendor, product, seatFolder, usual) = (.codexSessions(folder: folder), "openai", .codex, folder, ".codex")
            case .antigravity:
                let places = profile.agyPath.map { [$0] } ?? ToolService.agyPlaces(home: home)
                guard let agy = places.lazy.compactMap({ ToolMigrationPlanner.probeExecutableBinary(at: $0) }).first else {
                    return .failure(problem: "Antigravity's command (agy) isn't there, or isn't safe to run")
                }
                let own = ToolService.antigravityHome(folder), mine = ToolService.antigravityFolder
                (source, vendor, product, seatFolder, usual) = (.antigravity(agy: agy, home: own), "google", .antigravity, own + "/" + mine, mine)
            case .claude, .unsupported:
                return .failure(problem: "This version of cl_audit can't read \(profile.provider.displayName)")
            }
            do {
                let key = try await exchange.localSeatKey(vendor: vendor, product: product, profile: ToolService.seatProfile(folder: seatFolder, usual: usual))
                let manual = asked.withLock { $0[profile.id] != nil }
#if CL_AUDIT_CHECKS
                await reading.withLock { $0 }?(manual)
#endif
                // (just short of the interval: another program's reading of this round is enough)
                let age = manual ? 10 : max(30, profile.effectivePollMinutes * 60 - 30)
                let result = try await exchange.refresh(RefreshRequest(source, maxAge: .seconds(age), isManual: manual, wait: .seconds(5), timeout: .seconds(20)))
                return ToolService.outcome(of: result, seatKey: result.seatKey ?? key, provider: profile.provider)
            } catch {
                return .failure(problem: PlainWords.why(error))
            }
        }
    }
}
