// Reader: one profile's usage, read by the cl_audit agent (Agent.swift), which keeps one reader per profile.
//
// The sign-in is kept in memory and the Keychain is read only when it's needed: at the start, when the kept sign-in
// has expired or was refused (then at most every 10 minutes), or on Refresh now. Reads go through /usr/bin/security,
// the way Claude Code reads it, so they don't prompt (KeychainSignIn, Keychain.swift). The usage comes from Anthropic's
// usage endpoint, with the status line file as a fallback while it is fresh (written in the last 15 minutes, no reset
// passed); the account check from its profile endpoint.
// What a reader sees is saved to status/<id>.json (no secrets) for the Dock icons and the cl_audit window.
//
// The reading's logic and state are ReaderMachine's (Sources/ReaderMachine.swift): events in, actions out. This
// class is its driver: it keeps the timers, looks at the folder's sign-in record (ClaudeAuth's watch), reads the Keychain
// (the token stays here, never in the machine), asks the endpoints, reads the status line file, feeds what comes back to
// the machine, and performs its actions in order (the alerts, the saved record, the read at a reset). Readings are also shared with
// other programs of this user through files (SharedReadings.swift): its own go out, a peer's newer one is shown as the peer's.

import AgentUsageDirect
import AgentUsageExchange
import AppKit
import audit_ui
import ClaudeAuth
import ClaudeHooks
import os
import ProfileCore
import Runs
@preconcurrency import UserNotifications

/// Everything it decides, it decides on the main thread, which its timers and every answer come back to; the blocking work runs on queues of
/// its own with values alone. What it holds is behind one lock (LockedFields), so the reader itself may cross to those queues and back.
final class UsageReader: Sendable {
    /// What changes in a reader; what each is, its property below says.
    private struct Fields {
        var entry: AccountEntry, account: Account, defaults: UserDefaults
        var machine: ReaderMachine, credential: DirectCredential? = nil, lastStatus: Data? = nil
        var alerting: Set<String> = [], roomWatch = CreditAlerts.RoomWatch(), signInHealth = SignInHealth(), renewFailures = 0
        var resetRead: DispatchWorkItem?, signIn = SignInWatch(), planName: String?
        var forceFresh = false, lastResolved: ResolvedAccount?
        // the readings shared with other programs
        var ownDeadline: Deadline?, directDeadline: Deadline?, leftOut = 0, lookedUp: [String: Seat] = [:]
        var peer: (seen: SharedReadings.Seen, basis: Basis)?, looking = false, lookAgain = false, looked = false, lookedFor: Basis?
        // waiting on you, and the sign-in's record
        var waitWatch: WaitingWatch, pendingPrepared = false, loginStamp = RecordStamp.none
        // Claude Code's own word
        var readingSeen: (key: String, generation: Int, at: Date)?
        var processWord: (word: SignedInAccount, generation: Int, folder: String, at: Date)?
        var asking = false, lastAsk: Date, askedAbout: ShortAsk.State? = nil, askRetried: ShortAsk.State? = nil
        var keptSignIn: (key: String, folder: String, generation: Int)?, readingOrganizationName: (key: String, name: String?)?
        var nameFetchedFor: Date?
    }
    private let fields: LockedFields<Fields>

    private(set) var entry: AccountEntry { get { fields.entry } set { fields.entry = newValue } }
    private(set) var account: Account { get { fields.account } set { fields.account = newValue } }
    private var defaults: UserDefaults { fields.defaults }           // the agent's: alert marks and renewal times, per profile id

    /// The reading's state and rules (whose numbers, the held reading, the schedule, the kept sign-in without its token).
    private(set) var machine: ReaderMachine { get { fields.machine } set { fields.machine = newValue } }
    /// The kept sign-in with its token: here only. The machine knows it by its key (`keyHash8`).
    private var credential: DirectCredential? { get { fields.credential } set { fields.credential = newValue } }
    private var lastStatus: Data? { get { fields.lastStatus } set { fields.lastStatus = newValue } }
    /// Alerts being handed to macOS.
    private var alerting: Set<String> { get { fields.alerting } set { fields.alerting = newValue } }
    private let limitMarker = LimitMarker()      // the paces and the newest jump for the card (LimitHistory.swift)
    /// The spend reading after reading, with the plan's room (noteCredits).
    private var roomWatch: CreditAlerts.RoomWatch { get { fields.roomWatch } set { fields.roomWatch = newValue } }
    /// The Terminal sign-in seen working, and its loss alerted (noteSignIn).
    private var signInHealth: SignInHealth { get { fields.signInHealth } set { fields.signInHealth = newValue } }
    /// cl_audit's own renewals failed while online, in a row, since it last worked.
    private var renewFailures: Int { get { fields.renewFailures } set { fields.renewFailures = newValue } }
    /// Reads again the moment a full limit resets.
    private var resetRead: DispatchWorkItem? { get { fields.resetRead } set { fields.resetRead = newValue } }
    /// Claude Code signed in to another account in this folder: .claude.json names another seat.
    private var signIn: SignInWatch { get { fields.signIn } set { fields.signIn = newValue } }
    /// Claude's own name for the plan ("Ultra"), from that same .claude.json.
    private var planName: String? { get { fields.planName } set { fields.planName = newValue } }

    /// How the numbers name their source: the usage endpoint's, and Claude Code's (UsageSourceName).
    static let endpointSource = UsageSourceName.endpoint
    static let claudeSource = UsageSourceName.claude

    var id: String { entry.id }
    private var expectedEmail: String? { account.expectedEmail() }
    var usage: Usage? { machine.usage }
    var state: FetchState { machine.state }
    /// A reading whose token's account isn't known yet: held (not shown, not alerted) until it is (profileFound).
    var heldReading: (usage: Usage, key: String)? { machine.held.map { ($0.usage, $0.key) } }
    /// The numbers shown are a reading whose account couldn't be confirmed (its lookup keeps failing).
    var unconfirmed: Bool { machine.unconfirmed }
    /// Anthropic didn't answer the last time (an error or "busy"): for the main display.
    var failing: Bool { machine.failing }
    /// The last read failed on the service's side (busy, an HTTP 5xx, an unexpected reply): what Claude's status may explain.
    var failingOnService: Bool { OldNumbers.serviceSide("\(machine.state)") }

    /// The machine's intervals for a profile: its read interval, cl_audit's other values (Timing's defaults: at most one
    /// automatic renewal per 30 minutes, even across restarts, and the rest).
    static func timing(_ e: AccountEntry) -> ReaderMachine.Timing {
        var t = ReaderMachine.Timing(poll: TimeInterval(max(e.pollMinutes, 1) * 60), endpointSource: endpointSource)
        t.signInRetry = signInRetry
        return t
    }

    /// `startIn`: seconds until the first fetch, so profiles don't all ask at once.
    init(_ e: AccountEntry, defaults: UserDefaults, startIn: TimeInterval = 0) {
        // (the first short ask no sooner than the profile's first read: the profiles' asks are staggered as their reads are)
        fields = LockedFields(Fields(
            entry: e, account: Account(e), defaults: defaults,
            machine: ReaderMachine(timing: Self.timing(e), linked: e.seat, firstFetch: Date().addingTimeInterval(startIn)),
            waitWatch: WaitingWatch(notified: Set(defaults.stringArray(forKey: Self.notifiedKey(e.id)) ?? [])),
            lastAsk: Date().addingTimeInterval(startIn - ShortAsk.floor)))
        LimitHistory.preload(e.id)               // its percent log read into memory, off this thread
        adoptSaved()                             // the numbers don't blank while the agent restarts
        Self.adoptOldMarks(e.id, into: defaults)
        lookAtFolder(follow: false)              // the first look: what the folder is signed in to now
        perform([.planResetRead(machine.resetReadAt(now: Date()))])
    }

    /// Hands an event to the machine and performs what it says.
    private func send(_ event: ReaderMachine.Event, keep: (() -> Void)? = nil) {
        let actions = machine.handle(event)          // (the machine is in its place again before its actions are performed)
        perform(actions, keep: keep)
    }

    /// The machine's actions, in order. `keep` stores a sign-in just read (its token stays in this class).
    private func perform(_ actions: [ReaderMachine.Action], keep: (() -> Void)? = nil) {
        for action in actions {
            switch action {
            case .readSignIn(let gen): readSignIn(gen: gen)
            case .keepSignIn: keep?()
            case .forgetSignIn: credential = nil; forgetSignInWords()
            case .lookUp(let req): lookUpEmail(req)
            case .fetchUsage(let req): fetchUsage(req)
            case .lookUpPlan(let req): lookUpPlan(req)
            case .noPlanBegan:
                agentLog.log("reader \(self.id, privacy: .public): the account has no plan; its profile is looked at about every hour")
                resetRead?.cancel(); resetRead = nil
            case .planBack:
                agentLog.log("reader \(self.id, privacy: .public): the account has a plan again; reading its numbers")
            case .askThroughClaude(let req): askThroughClaude(req)
            case .considerRenew: maybeRenew()
            case let .numbersTaken(u, before, now):
                // a reading taken for its confirmed account: the one another profile on the same seat reuses (SharedReads)
                SharedReads.note(u, owner: machine.numbersAccount, organization: machine.numbersOrganization)
                // …and the one other programs of this user may show (SharedReadings): only what this reader itself read from Anthropic
                // goes there (numbers Claude Code gave are in the records already, or mustn't be: askClaude)
                if u.source == Self.endpointSource, let seat = numbersSeat, let key = machine.numbersKey {
                    SharedReadings.live?.publish(u, seat: seat, key: key, creditsRead: machine.creditsAt == u.fetchedAt)
                }
                alertGate(u, before: before, now: now)
            case .planResetRead(let at): planResetRead(at)
            case .startedOver:
                agentLog.log("reader \(self.id, privacy: .public): Claude Code is signed in to another account; reading the new sign-in")
                resetRead?.cancel(); resetRead = nil
                roomWatch = CreditAlerts.RoomWatch()      // another account's spend: its first reading only notes where it is
                signInHealth = SignInHealth(); renewFailures = 0     // another account's sign-in: only a change seen alerts
                Self.forgetLimitMarks(id, in: defaults)   // no "is back" or "full" alert from the switch itself
            case .lookAfresh:
                signIn = SignInWatch(); lookAtFolder(follow: false); roomWatch = CreditAlerts.RoomWatch()
                signInHealth = SignInHealth(); renewFailures = 0
                adoptSaved()
                agentLog.log("reader \(self.id, privacy: .public): the profile works on another account; reading it")
            case .signInNotThereYet:
                agentLog.log("reader \(self.id, privacy: .public): the Keychain still has the old sign-in; reading it again soon")
            case .recordChanged:
                agentLog.log("reader \(self.id, privacy: .public): the folder's sign-in record changed; reading the sign-in now")
            case .save: save()
            case .tick: tick()
            }
        }
    }

    /// Carry on from what was saved last, if it was read for the profile's account (after a switch the saved numbers are
    /// the old account's, and `only(for:)` leaves them out). A saved status that names no account is taken only by a
    /// profile not linked to one.
    private func adoptSaved() {
        // (no plan, saved for this profile's account: it carries on, and its profile is looked at again at once)
        // (as for numbers: a profile linked to an account takes it only from a record that names whose it was)
        if let s = Store.status(entry.id), s.noPlan, let since = s.noPlanSince, entry.seat == nil || s.readFor != nil,
           !s.readForAnother(than: entry.seat?.email) {
            send(.adoptNoPlan(since: since))
        }
        // (numbers that were all another program's are never this reader's own: they are looked at again, lookAtPeers)
        guard let saved = Store.status(entry.id), saved.numbersShared != true, entry.seat == nil || saved.readFor != nil,
              let s = Optional(saved.only(for: entry.seat?.email)), let at = s.updatedAt, s.fiveHour != nil || s.weekly != nil else { return }
        let u = Usage(fiveHour: s.fiveHour, fiveHourResets: s.fiveHourResets, weekly: s.weekly,
                      weeklyResets: s.weeklyResets, fetchedAt: at, source: s.source ?? Self.endpointSource,
                      scoped: s.scoped ?? [], credits: s.credits, noFiveHour: s.noFiveHour ?? false)
        // (the saved numbers' own reading is their account)
        send(.adopt(usage: u, loginEmail: s.loginEmail, owner: s.readingOwner, plan: s.plan, renewNote: s.renewNote,
                    ownerAccount: s.readingAccount, ownerOrganization: s.readingOrganization))
    }

    /// The profile's settings changed: another account (a switch), another folder to read, or another interval reads
    /// again at once.
    func update(_ e: AccountEntry) {
        guard e != entry, !machine.stopped else { return }
        let seatChanged = !(e.seat.map { $0.same(entry.seat) } ?? (entry.seat == nil))
        let pollChanged = e.pollMinutes != entry.pollMinutes
        entry = e
        send(.profile(linked: e.seat, poll: Self.timing(e).poll))
        if seatChanged {
            let want = Account(e)
            let folderMoved = want.configDir != account.configDir
            account = want
            // the profile works on another account (a switch): replies under way for an old folder are dropped; unless the
            // folder is signed in to it already (FolderRules.noteAccounts: its numbers, read since that sign-in, are this
            // account's and show now), the old one's numbers, sign-in and marks go (no "is back" from the switch itself)
            // and the new one's are read afresh (the machine's .lookAfresh); then a tick
            send(.relinked(folderMoved: folderMoved, now: Date()))
            // (another folder: every word about the old one goes. The same folder: only what the machine's own forgetting
            // of the kept sign-in takes, .forgetSignIn; a folder already on the new account keeps its sign-in and words)
            if folderMoved { forgetWords() }
            return
        }
        if followFolder() || pollChanged { forceFresh = true; send(.readNow); tick(); return }
        if renewsByItself && state == .expired { maybeRenew() }
        save()
    }

    /// The profile's choice (Renew sign-in).
    private var renewsByItself: Bool { entry.autoRenew }

    /// Bumped when the folder or the account read changes: a reply asked for before is dropped.
    var generation: Int { machine.generation }

    /// The profile's folder changed (Settings ▸ Claude Code ▸ Folder): read from there from now on, its own sign-in;
    /// replies under way for the old folder are dropped. True when it moved.
    @discardableResult
    private func followFolder(now: Date = Date()) -> Bool {
        let want = Account(entry)
        guard want.configDir != account.configDir else { return false }
        account = want
        send(.folderMoved(now: now))
        signIn = SignInWatch(); lookAtFolder(follow: false)
        forgetWords()
        return true
    }

    /// The profile was removed: a read or renewal still under way saves nothing and tells the other programs nothing, and the kept sign-in
    /// goes, with what was noted of it.
    func stop() {
        send(.stop)
        credential = nil; keptSignIn = nil
        resetRead?.cancel(); resetRead = nil
    }

    /// The profile was disabled: as `stop`, and its Waiting on you notifications still showing are taken back. Its record, its
    /// alert marks, its limit history and the helper in its Claude Code settings stay as they are: they are what it goes on from
    /// once it is on again, with a new reader.
    func rest() {
        if !machine.stopped, !waitWatch.notified.isEmpty {
            tellWaiting(waitWatch.look(log: WaitingOnYou.logURL(id).path, folder: account.authFolder, choice: nil))
        }
        stop()
    }

    /// Every 30 s: the status line file if it's newer and fresh (UsageParser.fromStatusLine), a fetch when it's due, and the saved status. A full limit whose
    /// reset has passed is read again at once (then at most once a minute until Anthropic's numbers move on).
    func tick() {
        guard !machine.stopped else { return }
        lookAtFolder(follow: true)
        // the profile's folder isn't there any more: no read of its sign-in at all, whatever was made while it existed.
        // A link to a folder is read (only launching refuses links: FolderGuard.folderReady)
        let dir = account.configDir
        send(.tick(now: Date(), statusLine: UsageParser.fromStatusLine(account),
                   folderThere: Account.isDefault(configDir: dir) || FolderGuard.isFolder(dir)))
        lookAtPeers()
    }

    /// While a limit is full, a read the moment it resets (2 s after), so the cards, the Dock icon and the "back"
    /// alert follow at once rather than at the next scheduled read. nil: none planned.
    private func planResetRead(_ at: Date?) {
        resetRead?.cancel(); resetRead = nil
        guard let at, !machine.stopped else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.machine.stopped else { return }
            self.forceFresh = true
            self.send(.readNow)
            self.tick()
        }
        resetRead = item
        DispatchQueue.main.asyncAfter(deadline: .now() + at.timeIntervalSince(Date()), execute: item)
    }

    /// Refresh now (a Dock icon, the dashboard, the cl_audit window after a switch): fetch now, read the sign-in again, and
    /// write the record at once, changed or not.
    func refreshNow() { forceFresh = true; send(.refreshRequested); tick() }

    /// The next usage read goes to Anthropic, never a shared seat's reading (SharedReads): Refresh now, a read at a reset,
    /// another folder or interval.
    private var forceFresh: Bool { get { fields.forceFresh } set { fields.forceFresh = newValue } }

    // MARK: another account signed in

    /// The last answer the resolver gave (its time kept while nothing else changed, so the record isn't rewritten).
    private var lastResolved: ResolvedAccount? { get { fields.lastResolved } set { fields.lastResolved = newValue } }

    /// One look at the folder's .claude.json (ClaudeAuth's watch): the machine learns the account it names, and with
    /// `follow`, that Claude Code was signed in to another account since the last look (it starts over: the kept sign-in,
    /// the numbers and the alert marks are the old account's, and the new sign-in is read now, so no stale numbers and no
    /// "Wrong account" until Refresh now). The folder signed in to another account than the profile's
    /// (ReaderMachine.onOtherAccount): its numbers show, labelled with that account (AccountResolver), but no alerts go
    /// out about them in this profile's name and no renewal runs, until the profile follows it (FolderRules.noteAccounts).
    private func lookAtFolder(follow: Bool) {
        let dir = account.configDir
        let changed = signIn.look(stamp: SignInWatch.stamp(configDir: dir)) {
            planName = Account.planName(configDir: dir)       // read with it: no extra reads
            return Account.signedInSeat(configDir: dir)
        }
        send(.folderLooked(changed: follow && changed, seen: signIn.seen, now: Date()))
    }

    // MARK: fetching

    /// The sign-in read (the machine decided it is needed: none yet, Refresh now, or expired/refused, then at most every 10
    /// minutes). The Keychain is read off the main thread (a locked Keychain can keep /usr/bin/security waiting), so one
    /// profile never holds up the others or the agent's rules. The token is kept here; the machine gets its key.
    private func readSignIn(gen: Int) {
        let acct = account
        // the folder's sign-in record as it was before the read: a change after it is read again (watchSignIn)
        let stamp = SignInWatch.stamp(configDir: acct.configDir)
        // and who the record named as the read starts (the one folder reader's generation): Anthropic's reply for this sign-in
        // is a verified word only while the record names nobody else since (readingVerified), so a reply for a sign-in read
        // before a sign-in or a switch never counts for the account after it
        let recordGeneration = Account.codeRecord(configDir: acct.configDir).generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = KeychainSignIn.read(acct)
            DispatchQueue.main.async {
                guard let self else { return }
                // (read for a folder or account it no longer reads: dropped, read again; else kept, then asked with)
                self.send(.signInRead(Self.described(found), generation: gen, now: Date())) {
                    self.credential = nil
                    self.loginStamp = stamp
                    if case .signedIn(let c) = found { self.credential = c; self.keptSignIn = (c.keyHash8, acct.configDir, recordGeneration) }
                }
            }
        }
    }

    /// A sign-in as the machine knows it: without its token, by the token's short hash.
    static func described(_ found: DirectSignIn) -> SignInRead {
        switch found {
        case .signedIn(let c): return .token(key: c.keyHash8, expiresAt: c.expiresAt, plan: c.plan)
        case .notFound: return .notFound
        case .denied: return .denied
        case .unreadable: return .unreadable
        }
    }

    /// The kept sign-in, for the request the machine asked for (made with its key).
    private func credential(for key: String) -> DirectCredential? { credential.flatMap { $0.keyHash8 == key ? $0 : nil } }

    /// The usage, asked with the kept sign-in; the answer goes to `finish`. A seat another profile shares (SharedReads) that
    /// profile's reader read within this one's interval is answered with that reading instead: one read per seat per cycle.
    /// Never for a read asked for now (Refresh now, a read at a reset, another interval: `forceFresh`).
    private func fetchUsage(_ req: ReaderMachine.Request) {
        // (no kept sign-in for its key: never asked, but answered as a failure, so the read under way ends)
        guard let kept = credential(for: req.key) else {
            send(.usageFailed(.signInGone, asked: req.asked, generation: req.generation, now: Date(), key: req.key))
            return
        }
        let now = Date(), fresh = forceFresh
        forceFresh = false
        if !fresh, machine.numbersKey == req.key,
           let u = SharedReads.reuse(owner: machine.numbersAccount, organization: machine.numbersOrganization,
                                     folder: Account.signedInSeat(configDir: account.configDir), have: machine.usage?.fetchedAt,
                                     within: Self.timing(entry).poll, now: now) {
            agentLog.log("reader \(self.id, privacy: .public): another profile read this account just now; its numbers are taken, no second read")
            send(.usageAnswer(u, key: req.key, asked: req.asked, generation: req.generation, now: now))
            return
        }
        whenAllowed(.subscriptionAPI, req) { me in
            me.unlessCovered(req, fresh: fresh) { me in
                // (the kept sign-in can have gone while the shared records were looked at)
                guard me.credential(for: req.key) != nil else {
                    me.send(.usageFailed(.signInGone, asked: req.asked, generation: req.generation, now: Date(), key: req.key))
                    return
                }
                me.leftOut = 0
                Self.usageSeam(kept) { [weak me] data, resp, err in
                    DispatchQueue.main.async {
                        me?.finish(data: data, response: resp as? HTTPURLResponse, error: err, asked: req.asked, gen: req.generation, key: req.key)
                    }
                }
            }
        }
    }

    /// How the usage endpoint is asked (the kept sign-in; its answer on any thread): a check that counts the asks gives its own.
    /// (Each seam here is kept under a lock and copied out of it: it is never called with the lock held, so it may set itself.)
    typealias UsageSeam = (_ with: DirectCredential, _ done: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> Void
    private static let usageSeamState = OSAllocatedUnfairLock<UsageSeam>(uncheckedState: { credential, done in
        DirectTransport.send(request("usage", credential), done: done)
    })
    static var usageSeam: UsageSeam {
        get { usageSeamState.withLockUnchecked { $0 } }
        set { usageSeamState.replace(with: newValue) }
    }

    // MARK: readings shared with other programs of this user (SharedReadings)

    /// A deadline of the provider's, for the folder and account read when it was met (the machine's generation): another account's says
    /// nothing about this one. A sign-in renewed in between is still the same account's.
    private struct Deadline {
        var until: Date, generation: Int
    }
    /// The one Anthropic gave this reader itself (a 429's Retry-After): kept to until it passes or a direct read is answered, whatever
    /// the shared records say or couldn't be told.
    private var ownDeadline: Deadline? { get { fields.ownDeadline } set { fields.ownDeadline = newValue } }
    /// The latest in force for the direct read, whoever met it: what the next try is said by.
    private var directDeadline: Deadline? { get { fields.directDeadline } set { fields.directDeadline = newValue } }
    private func live(_ d: Deadline?, now: Date = Date()) -> Date? {
        d.flatMap { $0.generation == machine.generation && $0.until > now ? $0.until : nil }
    }
    private var blockedUntil: Date? { live(directDeadline) }

    /// Runs `ask` unless the provider told this Mac's user (this app, or another program) to wait: a scheduled read and Refresh now
    /// alike. Then the read ends with nothing changed: no failure, no other source asked in its place, the next one at the usual pace.
    /// Without an exchange (a check build) only this reader's own deadline counts.
    private func whenAllowed(_ source: UsageSource, _ req: ReaderMachine.Request, _ ask: @escaping @Sendable (UsageReader) -> Void) {
        let direct = source == .subscriptionAPI
        let decide: @Sendable (UsageReader, Date?) -> Void = { me, shared in
            guard me.stillFor(req) else { return }
            // (the scheduled read is the direct one: Claude Code's own deadline says nothing about when it comes next)
            let until = direct ? [shared, me.live(me.ownDeadline)].compactMap { $0 }.max() : shared
            if direct { me.directDeadline = until.map { Deadline(until: $0, generation: req.generation) } }
            guard let until else { ask(me); return }
            agentLog.log("reader \(me.id, privacy: .public): the provider asked to wait until \(until, privacy: .public); \(source.rawValue, privacy: .public) isn't asked")
            me.endUnchanged(req)
        }
        guard let shared = SharedReadings.live else { decide(self, nil); return }
        shared.blocked(source, seat: seat(for: req.key), folder: account.authFolder) { [weak self] until in
            if let self { decide(self, until) }
        }
    }

    /// The request is still one of the folder and account read. After the reader was stopped nothing is done; for an older one the read
    /// ends as its answer would have (the machine drops it and reads afresh).
    private func stillFor(_ req: ReaderMachine.Request) -> Bool {
        guard !machine.stopped else { return false }
        guard machine.generation == req.generation else {
            send(.usageAnswer(nil, key: req.key, asked: req.asked, generation: req.generation, now: Date()))
            return false
        }
        return true
    }

    /// The read under way ends with nothing asked and nothing of the reader's own changed; what the others know is looked at.
    private func endUnchanged(_ req: ReaderMachine.Request) {
        send(.usageAnswer(nil, key: req.key, asked: req.asked, generation: req.generation, now: Date()))
        lookAtPeers()
    }

    /// Scheduled reads left out in a row because another program had just read the same limits, and how many may be: the alerts, the
    /// history, a model's own limits and the credits come from this reader's own reads alone, so at least every third one is made.
    private var leftOut: Int { get { fields.leftOut } set { fields.leftOut = newValue } }
    private static let leftOutAtMost = 2

    /// Runs `ask` unless this is a scheduled read (`fresh`: one asked for now) and another program read the seat's plan limits within
    /// this reader's interval: then the read ends, and that program's numbers show as its own (lookAtPeers).
    private func unlessCovered(_ req: ReaderMachine.Request, fresh: Bool, _ ask: @escaping @Sendable (UsageReader) -> Void) {
        guard !fresh, leftOut < Self.leftOutAtMost, let shared = SharedReadings.live, let seat = seat(for: req.key) else { ask(self); return }
        shared.covered(seat, folder: account.authFolder, within: Self.timing(entry).poll, noFiveHour: machine.usage?.noFiveHour ?? false) { [weak self] yes in
            guard let self, self.stillFor(req) else { return }
            guard yes else { ask(self); return }
            self.leftOut += 1
            agentLog.log("reader \(self.id, privacy: .public): another program read this account just now; its numbers show, no second read")
            self.endUnchanged(req)
        }
    }

    /// The seat the numbers were read for, by both its ids (the token's own account lookup): what may be shared and compared. nil while
    /// it isn't confirmed.
    private var numbersSeat: Seat? { machine.unconfirmed ? nil : Self.whole(machine.numbersAccount, machine.numbersOrganization) }

    /// A seat by both its ids, or none.
    private static func whole(_ account: String?, _ organization: String?, email: String? = nil) -> Seat? {
        guard let account, !account.isEmpty, let organization, !organization.isEmpty else { return nil }
        return Seat(account: account, organization: organization, email: email)
    }

    /// The seats the account lookups named, by the sign-in's key: known from the lookup on, before any numbers were read with it (a
    /// start, a sign-in just renewed).
    private var lookedUp: [String: Seat] { get { fields.lookedUp } set { fields.lookedUp = newValue } }
    private func noteSeat(_ key: String, account: String?, organization: String?) {
        guard let seat = Self.whole(account, organization) else { return }
        if lookedUp.count > 20 { lookedUp = [:] }              // (one a renewal; only the newest is ever asked for)
        lookedUp[key] = seat
    }

    /// The seat the folder's own record names, by both its ids.
    private var folderSeat: Seat? {
        Account.signedInSeat(configDir: account.configDir).flatMap { Self.whole($0.account, $0.organization, email: $0.email) }
    }

    /// The seat a sign-in is of: the token's own lookup's; before that came, the folder's word, while the folder has named nobody else
    /// since the sign-in was read (it is checked again as something is written under it). nil: not known.
    private func seat(for key: String?) -> Seat? {
        guard let key else { return nil }
        if let seat = (machine.numbersKey == key ? numbersSeat : nil) ?? lookedUp[key] { return seat }
        return keptSignInHolds(key) ? folderSeat : nil
    }

    /// Tells the others that asking gave nothing, under the seat the sign-in is known to be of (none known: nothing is said).
    private func share(_ failed: SharedReadings.Failed, _ source: UsageSource, key: String?, now: Date) {
        guard let seat = seat(for: key) else { return }
        SharedReadings.live?.publish(failed, source: source, seat: seat, key: key, folder: account.authFolder, at: now)
    }

    /// What the other programs' readings are set beside: this reader's own numbers with their seat, or, when it has none to show (the
    /// first read isn't in, or its own sign-in is gone), the seat the folder names and nothing.
    private struct Basis: Equatable {
        var account: String, organization: String
        /// The reader has none of its own to show.
        var alone: Bool
        /// …because its sign-in is gone: its own older numbers in the shared records don't show either.
        var peersOnly: Bool
        var generation: Int
    }
    private var basis: Basis? {
        guard !machine.stopped, machine.state != .noPlan else { return nil }
        let gone = machine.state == .noLogin || machine.state == .expired
        let unread = machine.state == .denied || machine.state == .unreadable
        func on(_ s: Seat?, alone: Bool) -> Basis? {
            s.map { Basis(account: $0.account, organization: $0.organization ?? "", alone: alone, peersOnly: gone, generation: machine.generation) }
        }
        if machine.usage != nil, !gone {
            // (numbers of an account that isn't confirmed are compared with nothing)
            if let own = numbersSeat { return on(own, alone: false) }
            guard unread else { return nil }
        }
        return on(folderSeat, alone: true)
    }

    /// What the other programs' records held for that basis, as last looked at. Never the machine's: no alert, no history, no schedule
    /// and no record of cl_audit's own comes from it.
    private var peer: (seen: SharedReadings.Seen, basis: Basis)? { get { fields.peer } set { fields.peer = newValue } }
    private var looking: Bool { get { fields.looking } set { fields.looking = newValue } }
    private var lookAgain: Bool { get { fields.lookAgain } set { fields.lookAgain = newValue } }
    /// One look has come back in this run.
    private var looked: Bool { get { fields.looked } set { fields.looked = newValue } }
    /// The basis last looked at: another one is looked at as soon as it is saved.
    private var lookedFor: Basis? { get { fields.lookedFor } set { fields.lookedFor = newValue } }

    /// Looks at what the other programs wrote: when one says so, and at every tick (a notice can be lost).
    func lookAtPeers() {
        guard !looking else { lookAgain = true; return }
        guard let shared = SharedReadings.live, let basis else { lookedFor = nil; return }
        looking = true; lookedFor = basis
        shared.look(Seat(account: basis.account, organization: basis.organization), folder: account.authFolder,
                    peersOnly: basis.peersOnly) { [weak self] found in
            guard let self else { return }
            self.looking = false
            let before = self.shownWithPeers()
            self.peer = found.map { ($0, basis) }
            let first = !self.looked
            self.looked = true
            if first || self.shownWithPeers() != before { self.save() }
            if self.lookAgain { self.lookAgain = false; self.lookAtPeers() }
        }
    }

    /// The numbers to show when another program saw some of them later (SharedReadings.merged): each limit's newest, the reader's own
    /// where there is no newer one. nil: the reader's own stand as they are.
    private func shownWithPeers(now: Date = Date()) -> SharedReadings.Shown? {
        guard let p = peer, let basis, p.basis == basis else { return nil }
        return SharedReadings.merged(p.seen, over: basis.alone ? nil : machine.usage, creditsAt: basis.alone ? nil : machine.creditsAt, now: now)
    }

    /// The direct read failed: Claude Code, signed in to the same folder, is asked for the same numbers (SharedReadings.ask: one
    /// run at a time across profiles, off the main thread). Its answer goes to the machine as the direct one does, under
    /// the request's key and generation (dropped there when the folder or account read has moved on since); numbers it
    /// couldn't give are a failure, which lets the direct failure's backoff apply. No token is involved.
    ///
    /// Whose numbers: Claude Code answers for whatever the folder is signed in to when it runs, so the kept sign-in the
    /// request stands for must still be the folder's: `keptSignInHolds` compares the record's count of who it named now
    /// with the count taken when that sign-in was read (readSignIn), never with one taken when the ask was sent (a switch
    /// between the read and a failed direct read would pass). It is asked before the run starts (not holding: nothing is
    /// started) and again when it ends (not holding: the numbers are never filed, they may be another account's). Either
    /// way the ask ends as a failure that asks nobody else, and the direct failure stands. The record being rewritten by
    /// Claude Code during the run (the same account named) moves nothing. A folder or account moved on in the machine is
    /// dropped there by the request's generation.
    ///
    /// Asked once among all of this user's programs when the seat is known (askTogether); alone, as ever, when it isn't.
    private func askThroughClaude(_ req: ReaderMachine.Request) {
        agentLog.log("reader \(self.id, privacy: .public): the usage read failed; asking Claude Code for the numbers")
        let wanted: @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            return !self.machine.stopped && self.machine.generation == req.generation && self.keptSignInHolds(req.key)
        }
        whenAllowed(.claudeCode, req) { me in
            if let shared = SharedReadings.live, let seat = me.seat(for: req.key), let claude = Self.claudeForAll {
                me.askTogether(req, shared, seat: seat, claude: claude, wanted: wanted)
            } else { me.askThroughClaude(req, wanted: wanted) }
        }
    }

    /// Where `claude` is, for an ask made together with the other programs (looked for off the main thread). nil: never asked so (a check
    /// build runs no `claude`; a check gives a stand-in).
#if CL_AUDIT_CHECKS
    private static let claudeForAllState = OSAllocatedUnfairLock<(@Sendable () -> String?)?>(initialState: nil)
#else
    private static let claudeForAllState = OSAllocatedUnfairLock<(@Sendable () -> String?)?>(initialState: { ClaudeCLI.find() })
#endif
    static var claudeForAll: (@Sendable () -> String?)? {
        get { claudeForAllState.withLock { $0 } }
        set { claudeForAllState.replace(with: newValue) }
    }

    /// The seat's numbers asked of Claude Code under the lock every program of this user takes for it (SharedReadings.askClaude), so two
    /// of them never run a `claude` each for one seat. Its own answer is this reader's reading, as from the ask alone; what another
    /// program found meanwhile shows as that one's, and the direct failure stands. The library files the outcome itself.
    private func askTogether(_ req: ReaderMachine.Request, _ shared: SharedReadings, seat: Seat, claude: @escaping @Sendable () -> String?, wanted: @escaping @Sendable () -> Bool) {
        shared.ask(seat: seat, folder: account.authFolder, claude: claude, stillWanted: wanted) { [weak self] asked in
            guard let self else { return }
            let now = Date()
            func failed(_ f: ReaderMachine.Failure) { self.send(.usageFailed(f, asked: req.asked, generation: req.generation, now: now, key: req.key)) }
            guard self.keptSignInHolds(req.key), asked != .otherAccount else {
                agentLog.log("reader \(self.id, privacy: .public): the folder isn't signed in to the account read any more; Claude Code's numbers are not taken")
                failed(.signInGone)
                return
            }
            switch asked {
            case .numbers(let usage):
                self.send(.usageAnswer(usage, key: req.key, asked: req.asked, generation: req.generation, now: now))
            case .noLimits:
                agentLog.log("reader \(self.id, privacy: .public): Claude Code answered with no limits")
                failed(.noLimits)
            case .leftToOthers:
                agentLog.log("reader \(self.id, privacy: .public): another program asks Claude Code for this account; no second one is started")
                if self.stillFor(req) { self.endUnchanged(req) }
            case .nothing, .otherAccount:
                agentLog.log("reader \(self.id, privacy: .public): Claude Code gave no numbers either")
                failed(.network(Self.claudeFailure))
            }
        }
    }

    private func askThroughClaude(_ req: ReaderMachine.Request, wanted: @escaping @Sendable () -> Bool) {
        Self.claudeUsageSeam(account.authFolder, wanted) { [weak self] usage, noLimits in
            // (removed or disabled while Claude Code was asked: as `finish`)
            guard let self, !self.machine.stopped else { return }
            let now = Date()
            if let usage {
                if self.keptSignInHolds(req.key) {
                    self.send(.usageAnswer(usage, key: req.key, asked: req.asked, generation: req.generation, now: now))
                    return
                }
                agentLog.log("reader \(self.id, privacy: .public): the folder's sign-in changed since it was read; Claude Code's numbers are not taken")
                self.send(.usageFailed(.signInGone, asked: req.asked, generation: req.generation, now: now, key: req.key))
            } else if !self.keptSignInHolds(req.key) {
                agentLog.log("reader \(self.id, privacy: .public): the folder's sign-in changed since it was read; Claude Code was not asked")
                self.send(.usageFailed(.signInGone, asked: req.asked, generation: req.generation, now: now, key: req.key))
            } else if noLimits {
                // answered, with no limits at all, for a folder that has this sign-in: the direct failure stands, and the profile's
                // plan is looked at (no plan says exactly this)
                agentLog.log("reader \(self.id, privacy: .public): Claude Code answered with no limits")
                self.share(.init(outcome: .empty), .claudeCode, key: req.key, now: now)
                self.send(.usageFailed(.noLimits, asked: req.asked, generation: req.generation, now: now, key: req.key))
            } else {
                agentLog.log("reader \(self.id, privacy: .public): Claude Code gave no numbers either")
                self.share(.init(outcome: .unavailable, stage: "ask"), .claudeCode, key: req.key, now: now)
                self.send(.usageFailed(.network(Self.claudeFailure), asked: req.asked, generation: req.generation, now: now, key: req.key))
            }
        }
    }

    /// How a failed ask of Claude Code is worded to the machine (which only lets the direct failure stand).
    static let claudeFailure = "Claude Code gave no numbers"

    /// The kept sign-in is the one with this key, read from this folder, and the folder's record has named nobody else since
    /// the Keychain read started (the generation stored with it, as `readingVerified` uses it).
    private func keptSignInHolds(_ key: String) -> Bool {
        guard let kept = keptSignIn, kept.key == key, kept.folder == account.configDir else { return false }
        return Account.codeRecord(configDir: account.configDir).generation == kept.generation
    }

    /// How Claude Code is asked for a folder whose seat isn't known (the folder, whether the ask is still wanted; its numbers, or nil, on
    /// the main thread): a check build never runs `claude` (CL_AUDIT_CHECKS: no numbers, at once), and a check gives its own.
    /// (`done`'s `noLimits`: Claude Code answered, successfully, with no limits at all.)
    typealias ClaudeUsageSeam = (_ folder: AuthFolder, _ stillWanted: @escaping @Sendable () -> Bool,
                                 _ done: @escaping @Sendable (Usage?, _ noLimits: Bool) -> Void) -> Void
#if CL_AUDIT_CHECKS
    private static let claudeUsageSeamState = OSAllocatedUnfairLock<ClaudeUsageSeam>(uncheckedState: { _, _, done in done(nil, false) })
#else
    private static let claudeUsageSeamState = OSAllocatedUnfairLock<ClaudeUsageSeam>(uncheckedState: { folder, wanted, done in
        guard let shared = SharedReadings.live else { done(nil, false); return }
        shared.ask(seat: nil, folder: folder, claude: { ClaudeCLI.find() }, stillWanted: wanted) { asked in
            if case .numbers(let u) = asked { done(u, false) } else { done(nil, asked == .noLimits) }
        }
    })
#endif
    static var claudeUsageSeam: ClaudeUsageSeam {
        get { claudeUsageSeamState.withLockUnchecked { $0 } }
        set { claudeUsageSeamState.replace(with: newValue) }
    }

    /// While a profile waits for a sign-in to show up, it looks again this often.
    static let signInRetry: TimeInterval = 60
    // MARK: waiting on you

    private var waitWatch: WaitingWatch { get { fields.waitWatch } set { fields.waitWatch = newValue } }
    /// The log's pending folder was made or repaired in this agent run.
    private var pendingPrepared: Bool { get { fields.pendingPrepared } set { fields.pendingPrepared = newValue } }
    /// The profile's sessions waiting on the person, as the last look worked them out (written into the record by save()).
    var waitingLines: [WaitingLine] { waitWatch.lines }

    /// Every 3 s (the agent's sign-in look), while Waiting on you is on: the kit's Board over the profile's log and Claude
    /// Code's session files (WaitingWatch); new rows notified and cleared ones taken back as the profile's choice says. The
    /// record follows with the save() after it.
    func watchWaiting(makeBoard: ((String, AuthFolder) -> Waiting.Board)? = nil) {
        guard !machine.stopped else { return }
        // the helper script as this build's kit has it, written again once per agent run (an update may change it): tried
        // once, whatever comes of it (a failure is logged, never retried every 3 s)
        if entry.waiting != nil, !Self.helperTried.withLock({ $0 }), FileManager.default.fileExists(atPath: WaitingOnYou.helper.path),
           Self.helperTried.withLock({ tried in defer { tried = true }; return !tried }) {       // (looked at and set in one go: one try)
            if !Waiting.writeHelper(to: WaitingOnYou.helper) { agentLog.error("waiting on you: the helper couldn't be written again") }
        }
        // the log's pending folder (the helper marks sessions in it) made or repaired once per agent run, as the kit asks
        if entry.waiting != nil, !pendingPrepared {
            pendingPrepared = Waiting.preparePending(WaitingOnYou.logURL(id).path)
        }
        let step = waitWatch.look(log: WaitingOnYou.logURL(id).path, folder: account.authFolder, choice: entry.waiting,
                                  makeBoard: makeBoard ?? { Waiting.Board(log: $0, folder: $1) })
        tellWaiting(step)
    }

    /// Posts the notifications of a look and takes back those whose rows are gone.
    private func tellWaiting(_ step: WaitingWatch.Step) {
        guard !step.post.isEmpty || !step.clear.isEmpty else { return }
        // what was notified and still shows, kept: a restart of the agent never notifies it again
        defaults.set(waitWatch.notified.sorted(), forKey: Self.notifiedKey(id))
        let me = id, name = account.name, sound = entry.waiting?.sound ?? false
        let runs = (step.clear.isEmpty ? [] : [["--waiting-clear"] + step.clear.map { WaitingWatch.id(me, key: $0) }])
            + step.post.map { ["--waiting-alert", WaitingWatch.id(me, key: $0.key), WaitingWatch.title(name, $0), "waiting.\(me)", sound ? "sound" : "silent"] }
        if let t = Self.testWaiting { t(runs); return }
        // one queue for the agent's posts and clears, in order: a clear never overtakes a slow post
        Self.alertQueue.async {
            for args in runs {
                let code = Self.runApp(args)
                if code != 0 { agentLog.log("\(me, privacy: .public): waiting \(args[0], privacy: .public) not done (\(code))") }
            }
        }
    }

    /// The agent's one queue for Waiting on you's notifications.
    private static let alertQueue = DispatchQueue(label: "local.usage-n-uf.waiting-alerts", qos: .utility)

    /// Where the agent keeps a profile's notified rows.
    static func notifiedKey(_ id: String) -> String { "waitingNotified.\(id)" }

    /// The helper script was written again (or tried) in this agent run.
    private static let helperTried = OSAllocatedUnfairLock(initialState: false)

    /// Checks only: takes the runs of cl_audit's program for the waiting notifications (each one's arguments, in order)
    /// instead of running them.
    private static let testWaitingState = OSAllocatedUnfairLock<(([[String]]) -> Void)?>(uncheckedState: nil)
    static var testWaiting: (([[String]]) -> Void)? {
        get { testWaitingState.withLockUnchecked { $0 } }
        set { testWaitingState.replace(with: newValue) }
    }

    /// cl_audit's own program with `args` (main.swift's modes), 20 s at most: its exit code, 1 when it couldn't run.
    private static func runApp(_ args: [String]) -> Int32 {
        guard let app = LegacyCleanup.agentParentApp() else { return 1 }
        return Runs.Runner.run(Runs.Program(app.appendingPathComponent("Contents/MacOS/UsageDock").path, args, folder: .inherited,
                                            timeout: 20, grace: 0, killAfterGrace: false))?.status ?? 1
    }

    /// The sign-in watch reads the Keychain no more often than this per profile.
    private static let watchFloorState = OSAllocatedUnfairLock<TimeInterval>(initialState: 30)
    static var watchFloor: TimeInterval {
        get { watchFloorState.withLock { $0 } }
        set { watchFloorState.withLock { $0 = newValue } }
    }

    /// The folder's .claude.json (Claude Code writes it as it signs in) as it was when the Keychain was last read.
    private var loginStamp: RecordStamp { get { fields.loginStamp } set { fields.loginStamp = newValue } }

    /// Every few seconds (the agent's sign-in watch): a profile with no readable sign-in looks at its folder's
    /// .claude.json, one stat, and when it changed since the last read, reads the Keychain at once, so the "no sign-in"
    /// goes within seconds of Claude Code finishing the login instead of on the read schedule.
    func watchSignIn() {
        guard machine.watchesSignIn else { return }
        let stamp = SignInWatch.stamp(configDir: account.configDir)
        guard stamp != loginStamp else { return }
        // Claude Code rewrites ~/.claude.json often (settings, projects): only a record that names an account is a sign-in...
        guard Account.signedInSeat(configDir: account.configDir) != nil else { loginStamp = stamp; return }
        // ...and the Keychain is read at most every 30 seconds, whatever the record does
        send(.signInRecordChanged(now: Date(), floor: Self.watchFloor))
    }

    static func request(_ path: String, _ credential: DirectCredential) -> URLRequest { DirectTransport.oauthRequest(path, credential) }

    /// The kept sign-in's account, from Anthropic's profile endpoint; the answer goes to the machine (dropped there when
    /// another folder or account is read since, or it was the old account's sign-in).
    private func lookUpEmail(_ req: ReaderMachine.Request) {
        // (no kept sign-in for its key: never asked, but answered as a failed lookup, tried again later)
        guard let kept = credential(for: req.key) else {
            send(.lookupAnswer(email: nil, key: req.key, asked: req.asked, generation: req.generation, expected: expectedEmail, now: Date()))
            return
        }
        Self.profileSeam(kept) { [weak self] data, ok in
            let reply = ok ? data.flatMap(UsageParser.profile) : nil
            let email = reply?.email
            // (the reply's account id too: whose the numbers are, known by the id where the folder's record has no address; its
            // organisation's: one login's personal and Team seats are told apart by it; and that one's name: a running claude names its
            // organisation by name only, so the short ask's word is compared by it)
            let account = reply?.accountId, organization = reply?.organizationId, organizationName = reply?.organizationName
            // (and its plan: no plan is told from this reply, PlanFacts)
            let plan = reply.flatMap { PlanFacts($0) }
            DispatchQueue.main.async {
                // (removed or disabled while it was asked, and let go or not: as `finish`)
                guard let self, !self.machine.stopped else { return }
                // (whose the numbers are published as is told by this very reply, so before the machine takes it: SharedReadings.identify)
                if ok, let data { SharedReadings.live?.identify(kept, reply: data) }
                if ok { self.readingOrganizationName = (req.key, organizationName) }      // (a failed lookup changes nothing)
                self.noteSeat(req.key, account: account, organization: organization)
                self.send(.lookupAnswer(email: email, key: req.key, asked: req.asked, generation: req.generation,
                                        expected: self.expectedEmail, now: Date(), account: account, organization: organization))
                // (right after a switch the store can still hold the old sign-in: its reply names another address than the
                // folder's, and its plan isn't the account's; the machine drops it too while the new sign-in is retrying)
                if let plan, self.isFoldersAccount(email) { self.planSeen(plan, req) }
            }
        }
    }

    /// The address a profile reply named is the folder's account (or none is expected): only then are its plan facts used.
    private func isFoldersAccount(_ address: String?) -> Bool {
        guard let expected = expectedEmail, !expected.isEmpty else { return true }
        guard let address else { return false }
        return address.caseInsensitiveCompare(expected) == .orderedSame
    }

    /// The profile's plan facts (from a lookup of the account or a plan look): logged (the plan words and the key names only),
    /// then to the machine.
    private func planSeen(_ plan: PlanFacts?, _ req: ReaderMachine.Request) {
        if let plan { agentLog.log("reader \(self.id, privacy: .public): plan from profile: \(plan.logFields, privacy: .public)") }
        send(.planLooked(plan, key: req.key, asked: req.asked, generation: req.generation, now: Date()))
    }

    /// The profile reply looked at for the plan alone (no plan: about every hour; a failed read Claude Code had no limits for).
    /// Answered as `.planLooked`, nil when it failed (also when there is no kept sign-in for the key).
    private func lookUpPlan(_ req: ReaderMachine.Request) {
        guard let kept = credential(for: req.key) else { planSeen(nil, req); return }
        Self.profileSeam(kept) { [weak self] data, ok in
            let reply = ok ? data.flatMap(UsageParser.profile) : nil
            // (another account's reply counts as a look that failed)
            DispatchQueue.main.async { guard let self else { return }; self.planSeen(self.isFoldersAccount(reply?.email) ? reply.flatMap { PlanFacts($0) } : nil, req) }
        }
    }

    /// How the profile endpoint is asked (the kept sign-in; its body and whether it was a 200, on any thread): a check gives its own.
    typealias ProfileSeam = (_ with: DirectCredential, _ done: @escaping @Sendable (Data?, Bool) -> Void) -> Void
#if CL_AUDIT_CHECKS
    private static let profileSeamState = OSAllocatedUnfairLock<ProfileSeam>(uncheckedState: { _, done in done(nil, false) })      // (a check build never asks the network)
#else
    private static let profileSeamState = OSAllocatedUnfairLock<ProfileSeam>(uncheckedState: { credential, done in
        DirectTransport.send(request("profile", credential)) { data, resp, err in
            done(data, err == nil && (resp as? HTTPURLResponse)?.statusCode == 200)
        }
    })
#endif
    static var profileSeam: ProfileSeam {
        get { profileSeamState.withLockUnchecked { $0 } }
        set { profileSeamState.replace(with: newValue) }
    }

    /// The account of the token `key` came back: it is the sign-in's address, and the owner of the numbers read with that
    /// token. A reading held for it (read before its owner was known) is taken now, with its alerts.
    /// Once the account is back, the numbers shown as "account not confirmed" are its own, and the usual rules (alerts
    /// included) apply to them. (Right after a sign-in change, a token whose account isn't the folder's is read again
    /// soon: the Keychain can still hold the old sign-in for a moment.)
    /// (`account`: the account's id, when the reply gave one; `organization`: its organisation's id.)
    func profileFound(_ email: String, key: String, account: String? = nil, organization: String? = nil) {
        noteSeat(key, account: account, organization: organization)
        send(.accountFound(email: email, key: key, expected: expectedEmail, now: Date(), account: account, organization: organization))
    }

    /// The token's account couldn't be looked up: tried again later, a little later each time (1, 2, 4… minutes, at most 30).
    func lookupFailed(now: Date = Date()) { send(.lookupFailed(now: now)) }

    /// The usage endpoint's reply, handed to the machine. Whose these numbers are is the account of the token they were
    /// read with, never the folder's .claude.json; a token whose account isn't known yet has its reading held, and at the
    /// second reading still without an owner, shown as "account not confirmed" (ReaderMachine).
    func finish(data: Data?, response: HTTPURLResponse?, error: Error?, asked: Date = Date(), gen: Int, key: String? = nil) {
        // (removed or disabled while it was asked: nothing of the answer is kept, nor told to the other programs)
        guard !machine.stopped else { return }
        let now = Date()
        let failure: ReaderMachine.Failure
        if let error {
            // no connection at all is said as such (OldNumbers: "no internet"); any other failure in the system's words
            let offline: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed]
            failure = .network((error as? URLError).map { offline.contains($0.code) } == true ? OldNumbers.offline : error.localizedDescription)
        } else {
            switch response?.statusCode ?? 0 {
            case 200:
                guard let data, let u = UsageParser.fromAPI(data, source: Self.endpointSource) else { failure = .unexpectedReply; break }
                if gen == machine.generation { ownDeadline = nil; directDeadline = nil }
                send(.usageAnswer(u, key: key, asked: asked, generation: gen, now: now))
                return
            case 401, 403: failure = .signInRejected
            case 429: failure = .rateLimited
            case let code: failure = .http(code)
            }
        }
        // (a reply for a folder or account this reader has moved on from says nothing about the numbers' seat now)
        if gen == machine.generation, let failed = Self.shared(failure, retryAfter: response?.value(forHTTPHeaderField: "Retry-After"), now: now) {
            share(failed, .subscriptionAPI, key: key, now: now)
            if let until = failed.notBefore { ownDeadline = Deadline(until: until, generation: gen); directDeadline = ownDeadline }
        }
        send(.usageFailed(failure, asked: asked, generation: gen, now: now, key: key))
    }

    /// A direct read's failure as the shared records say it (SharedReadings); nil: nothing was asked. Only the provider's own Retry-After
    /// is a deadline for the others: this reader's back-off is its own.
    static func shared(_ f: ReaderMachine.Failure, retryAfter: String?, now: Date) -> SharedReadings.Failed? {
        switch f {
        case .rateLimited: return .init(outcome: .busy, stage: "http", notBefore: SharedReadings.retryAfter(retryAfter, now: now))
        case .signInRejected: return .init(outcome: .accessDenied, stage: "http")      // (filed for others as "unavailable")
        case .http: return .init(outcome: .unavailable, stage: "http")
        case .unexpectedReply: return .init(outcome: .invalidResponse, stage: "parse")
        case .network(let why): return why == OldNumbers.offline ? .init(outcome: .offline) : .init(outcome: .unavailable, stage: "network")
        case .signInGone, .noLimits: return nil
        }
    }

    /// A good reading: keep it, send what alerts it calls for, and plan the read at the next reset (saving is the
    /// caller's).
    func apply(_ u: Usage, now: Date = Date()) { send(.numbers(u, now: now)) }

    /// The machine took a good reading (`u`, its credits carried on): the alerts it calls for.
    private func alertGate(_ u: Usage, before: Credits?, now: Date) {
        // Alerts only for numbers that may act, as ProfileCore's Headline says it for every screen: the profile's own (in the
        // split Terminal's, under its name as the card shows them, Store.ages, but none while a switch waits or when the
        // reading names no account; never a reading the sign-in has moved on from), confirmed, and fresh by the
        // reading's own time (a reading held until its account was confirmed, and confirmed more than the read interval
        // later, is only last known: its alerts wait for the next read). And none for another account than the profile's
        // (onOtherAccount, until it follows it). A seat several profiles share alerts once per level and window: each alert
        // asks the ledger (SharedReads.claim) after this profile's own switch and level decided it.
        let resolved = answer()
        let a = Headline.of(resolved.owner(reading: nil, unconfirmed: unconfirmed), signedIn: true, readAt: u.fetchedAt,
                            now: now, ages: Store.ages(entry, resolved: resolved))
        if !machine.onOtherAccount, a.acts, a.numbers() {
            noteLimitHistory(u, now: now)
            noteBack(u)
            // the account in use as the resolver says it now (the record is saved after this)
            var view = StatusRecord(state: "ok"); view.resolved = resolved
            checkThresholds(u, inUse: AccountView.of(view))
            noteCredits(u, before: before, now: now)
        }
        // (then the machine's .planResetRead: the read at the next reset)
    }

    /// A good reading goes into the limit history (LimitHistory.swift); a week that rose 15 points within an hour sends one
    /// alert (at the profile's alerts switch), with the likely drivers read off the main thread. Tried once.
    private func noteLimitHistory(_ u: Usage, now: Date) {
        let k = "spike.\(id)"
        let last = (defaults.object(forKey: k) as? Double).map { Date(timeIntervalSince1970: $0) }
        // (whose numbers: the address of the account they were read for, always that one so the key never flips between an id
        // and an address; only a hash of it is kept)
        let spike = LimitHistory.record(u, profile: id, owner: machine.numbersOwner?.lowercased(), lastSpike: last, now: now)
        limitMarker.update(entry: entry, now: now) { [weak self] in self?.save() }       // (the card's paces and jump, written with the record)
        guard let spike else { return }
        defaults.set(spike.burst.timeIntervalSince1970, forKey: k)
        guard entry.notify else { return }
        let e = entry, name = account.name
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let body = LimitHistory.alertBody(spike, entry: e)
            DispatchQueue.main.async {
                self?.sendOnce(title: LimitHistory.alertTitle(spike, name: name), body: body, slot: "spike",
                               stamp: String(Int(spike.burst.timeIntervalSince1970)))
            }
        }
    }

    // MARK: renewing an expired sign-in

    private var renewKey: String { "lastRenewAttempt.\(id)" }

    /// An automatic renewal, when the machine allows it (ReaderMachine.mayRenewByItself): Renew sign-in on, none under way,
    /// the folder signed in to the account the profile works on as the watch saw it and as it is now (one signed in to
    /// another account is never renewed in its name), and none in the last 30 minutes, even across restarts.
    private func maybeRenew() {
        // (never while the short ask runs on the folder: two claudes never refresh one folder's sign-in at once; skipped
        // without a mark, so the next tick may renew)
        guard !asking else { return }
        let last = defaults.object(forKey: renewKey) as? Date
        guard machine.mayRenewByItself(autoRenew: renewsByItself, folderNow: Account.signedInSeat(configDir: account.configDir),
                                       lastAttempt: last, now: Date()) else { return }
        renewLogin()
    }

    /// Runs Claude Code once for this profile's folder so it swaps its access key (see ClaudeCLI.renew). Finding
    /// Claude Code and running it happen off the main thread.
    func renewLogin() {
        guard !machine.renewing, !machine.stopped else { return }
        // its folder isn't there (deleted, or a link): never renewed, nothing started (Claude Code would make it again)
        guard FolderGuard.folderReady(account.configDir) else {
            send(.renewRefused(note: "Not renewed: its Claude Code folder isn't there")); return
        }
        // never in a folder signed in to another account, whose sign-in would be renewed in this profile's name; the
        // profile follows that one by itself, or signs back in with Log in…
        guard machine.renewsIn(folderNow: Account.signedInSeat(configDir: account.configDir)) else {
            send(.renewRefused(note: "Not renewed: this folder is signed in to another account")); return
        }
        defaults.set(Date(), forKey: renewKey)
        send(.renewStarted(note: "Renewing the sign-in through Claude Code…"))
        let acct = account, gen = machine.generation, seat = entry.seat
        _ = Self.online()          // (starts the network watch, so it has the network's word by the time the renewal ends)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let claude = ClaudeCLI.find()
            // (ClaudeAuth checks the folder's account again as it runs: never another account's sign-in renewed)
            let outcome = claude.map { Self.renewSeam?($0) ?? ClaudeCLI.renewOutcome($0, account: acct, expecting: seat) }
            let ok = outcome == .done
            // (asked once it ended: the Mac may have come online meanwhile, e.g. just after waking)
            let online = Self.online()
            DispatchQueue.main.async {
                guard let self else { return }
                // (renewed for a folder or account it no longer reads: its words would be about another sign-in, so the
                // machine drops them; else it reads the sign-in again now)
                let note = claude == nil ? "Couldn't renew: Claude Code isn't installed"
                    : ok ? "Sign-in renewed at \(Self.when(Date()))" : "Couldn't renew the sign-in: run Claude Code for this profile once"
                // a renewal that ran and failed while the Mac is online counts towards "expired" (noteSignIn: two in a row);
                // offline, or no claude to run, says nothing about the sign-in
                // (one that never started, its folder not ready or signed in to another account, isn't the sign-in failing)
                if outcome == .failed, online, gen == self.machine.generation { self.renewFailures += 1 }
                self.send(.renewEnded(note: note, generation: gen))
            }
        }
    }

    // MARK: alerts

    /// One alert per limit and reset, from cl_audit (the agent), at the profile's level, and one when the limit is
    /// full, saying when it's back ("Back at 15:28, in 1h 42m"). No e-mail addresses. The reset is marked as alerted
    /// only once macOS took the alert, so one that couldn't be shown (alerts not allowed yet) comes when they are.
    private func checkThresholds(_ u: Usage, inUse: AccountView) {
        guard entry.notify else { return }
        let limit = Double(entry.notifyPercent)
        // a model's own weekly limit (Fable) alerts like the two: at the level, and when full with when it's back
        let all = [("5h", "5-hour limit", "5-hour limit", u.fiveHour, u.fiveHourResets),
                   ("wk", "Weekly limit", "weekly limit", u.weekly, u.weeklyResets)]
            + (entry.showFable ? u.scoped : []).map { ($0.key, "\($0.name) weekly limit", "\($0.name) weekly limit", $0.percent, $0.resets) }
        for (key, title, fullName, p, resets) in all {
            guard let p else { continue }
            let full = AtLimit.isFull(p)
            guard full || p >= limit else { continue }
            let stamp = resets.map { Int($0.timeIntervalSince1970.rounded()) }
            // no reset time: at most one a day
            let mark = stamp.map(String.init) ?? "day-\(Int(Date().timeIntervalSince1970 / 86400))"
            // the level alert's mark (n5h), and the full one's (f5h): a limit that is full also counts as alerted
            // for its level
            let k = "\(full ? "f" : "n")\(key).\(id)", levelKey = "n\(key).\(id)"
            // one alert per reset: Anthropic's reset time wobbles by a fraction of a second between replies, so
            // marks within 10 minutes of each other are the same reset (windows are hours apart)
            let seat = seatKey, slot = full ? "f.\(key)" : "n\(Int(limit)).\(key)"
            if let old = defaults.string(forKey: k), old == mark || Self.sameReset(old, stamp) {
                // sent already (its mark survives a restart, the ledger doesn't): the ledger learns it, so another
                // profile on a shared seat doesn't send it again
                SharedReads.noteSent(seat: seat, slot: slot, mark: old, by: id)
                continue
            }
            guard !alerting.contains(k) else { continue }
            // a shared seat: another profile on it already alerted this level (or full) in this window, so not again
            guard SharedReads.claim(seat: seat, slot: slot, mark: mark, by: id) else { continue }
            alerting.insert(k)
            let c = UNMutableNotificationContent()
            // the 5-hour or weekly limit full holds the profile back: another of its accounts with room is offered, with
            // a Switch account… button (Switch.swift), never naming it: the one offer every place makes
            // (SwitchOffer.fullOffer: never the account in use); Fable's own limit doesn't hold it back
            let offer = full && (key == "5h" || key == "wk")
                ? SwitchOffer.fullOffer(for: Store.loadChecked()?.first { $0.id == id } ?? entry, view: inUse) : nil
            if full {
                c.title = "Claude \(account.name): \(fullName) full"
                let back = resets.map { "Back \(Self.backWords($0)), in \(TimeWords.countdown($0))" } ?? "Reset time unknown"
                c.body = SwitchWords.alertLine(offer, accounts: entry.standby.count).map { "\(back). \($0)" } ?? back
            } else {
                c.title = "Claude \(account.name): \(title) at \(Int(p.rounded()))%"
                if let resets { c.body = "Resets \(Self.when(resets))" }
            }
            c.threadIdentifier = id
            let me = id, kind = full ? "f" : "n", gen = generation, heading = c.title, body = c.body
            // sent by cl_audit's own program, so the alert comes from cl_audit in /Applications (the app System
            // Settings ▸ Notifications lists), not from this helper inside it
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let code = Self.post(id: "\(me).\(kind)\(key).\(mark)", title: heading, body: body, thread: me, offer: offer)
                DispatchQueue.main.async {
                    self?.alerting.remove(k)
                    if code != 0 { SharedReads.release(seat: seat, slot: slot, mark: mark, by: me) }    // another profile may send it
                    // marked only for the account it was about (not one read since a switch, whose marks were cleared)
                    if code == 0, let self, !self.machine.stopped, self.generation == gen {
                        self.defaults.set(mark, forKey: k)
                        if full { self.defaults.set(mark, forKey: levelKey) }
                    }
                }
                switch code {
                case 0: agentLog.log("\(me, privacy: .public): alert sent: \(title, privacy: .public) \(full ? "full" : "at \(Int(p.rounded()))%", privacy: .public)")
                case 2: agentLog.log("\(me, privacy: .public): alert waits: notifications for cl_audit aren't allowed")
                default: agentLog.error("\(me, privacy: .public): alert not sent (\(code))")
                }
            }
        }
    }

    /// "at 15:28" today, else "Thu 09:00", "11 Nov" (after "Back").
    static func backWords(_ d: Date, now: Date = Date()) -> String {
        String(TimeWords.back(d, now: now).dropFirst("back ".count))
    }

    /// Notify when back: a limit read as full is remembered (full5h.<id>: its reset time, or "?"). When it no longer is
    /// and no other limit still holds the profile back, one alert: "Claude Work is back · The 5-hour limit reset at
    /// 15:28". Remembered whatever the switch says; sent only with it on, and tried once (a late "back" is no use).
    private func noteBack(_ u: Usage, now: Date = Date()) {
        let five = AtLimit.isFull(u.fiveHour), week = AtLimit.isFull(u.weekly)
        var back: [(name: String, mark: String)] = []
        for (key, name, full, resets) in [("5h", "5-hour", five, u.fiveHourResets), ("wk", "weekly", week, u.weeklyResets)] {
            let k = "full\(key).\(id)"
            if full {
                let v = resets.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "?"
                if defaults.string(forKey: k) != v { defaults.set(v, forKey: k) }
            } else if let was = defaults.string(forKey: k) {
                defaults.removeObject(forKey: k)
                back.append((name, was))
            }
        }
        // a model's own limit (Fable) has its own "back": "Claude Main: Fable is back", unless one of the two still holds
        // the profile back (its reset brings the profile's own "back")
        for s in entry.showFable ? u.scoped : [] {
            let k = "full\(s.key).\(id)"
            if AtLimit.isFull(s.percent) {
                let v = s.resets.map { String(Int($0.timeIntervalSince1970.rounded())) } ?? "?"
                if defaults.string(forKey: k) != v { defaults.set(v, forKey: k) }
            } else if let was = defaults.string(forKey: k) {
                defaults.removeObject(forKey: k)
                guard entry.notifyBack, !five, !week else { continue }
                let t = Int(was).map { Date(timeIntervalSince1970: TimeInterval($0)) }
                sendOnce(title: "Claude \(account.name): \(s.name) is back",
                         body: t.map { "The \(s.name) weekly limit reset at \(TimeWords.when($0, now: now))" }
                            ?? "The \(s.name) weekly limit has room again",
                         slot: s.key, stamp: was)
            }
        }
        // the other limit still full: the profile isn't back yet (that one's reset sends it)
        guard !back.isEmpty, !five, !week, entry.notifyBack else { return }
        let body: String
        if back.count == 2 {
            body = "The 5-hour and weekly limits reset"
        } else if let t = Int(back[0].mark).map({ Date(timeIntervalSince1970: TimeInterval($0)) }) {
            body = "The \(back[0].name) limit reset at \(TimeWords.when(t, now: now))"
        } else {
            body = "The \(back[0].name) limit has room again"
        }
        sendOnce(title: "Claude \(account.name) is back", body: body, slot: "back", stamp: back.map(\.mark).joined(separator: "-"))
    }

    /// The seat this reader's numbers were read for (SharedReads.key), for the alert ledger; nil: not confirmed yet.
    private var seatKey: String? {
        machine.numbersAccount.flatMap { $0.isEmpty ? nil : SharedReads.key($0, machine.numbersOrganization) }
    }

    /// One alert that isn't kept for later ("back", credits): tried once.
    private func sendOnce(title: String, body: String, slot: String, stamp: String) {
        let me = id, k = "\(slot).\(id)", seat = seatKey
        guard !machine.stopped, !alerting.contains(k) else { return }
        // a shared seat: once per window for the seat (its stamp: a reset's, or the moment credits started)
        guard SharedReads.claim(seat: seat, slot: slot, mark: stamp, by: me) else { return }
        alerting.insert(k)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let code = Self.post(id: "\(me).\(slot).\(stamp)", title: title, body: body, thread: me)
            DispatchQueue.main.async {
                self?.alerting.remove(k)
                if code != 0 { SharedReads.release(seat: seat, slot: slot, mark: stamp, by: me) }
            }
            switch code {
            case 0: agentLog.log("\(me, privacy: .public): \(slot, privacy: .public) alert sent")
            case 2: agentLog.log("\(me, privacy: .public): \(slot, privacy: .public) alert dropped: notifications for cl_audit aren't allowed")
            default: agentLog.error("\(me, privacy: .public): \(slot, privacy: .public) alert not sent (\(code))")
            }
        }
    }

    /// Usage credits: one alert when the profile starts spending them ("Claude Work is using usage credits"), again
    /// only after it stopped; one when they run out, seen happen (not when they were already out at the first read).
    /// With a cap, one at 50, 80 and 100% of it, each once a month as the spend crosses it (CreditAlerts.capStep); and one
    /// when the spend goes up twice in a row while no plan limit is full (CreditAlerts.RoomWatch), once until the episode
    /// is over. The cap's 100% alert, once sent, stands for "out of usage credits" (at that reading or a later one); credits
    /// spent while the plan has room are the room alert's, never "is using usage credits" (that one comes with a full
    /// limit). The marks are kept whatever the switch says; the alerts are sent at the profile's alerts switch, tried once.
    private func noteCredits(_ u: Usage, before: Credits?, now: Date = Date()) {
        guard let c = u.credits else { return }
        // the cap's levels
        let capKey = "crcap.\(id)", step = CreditAlerts.capStep(c, kept: defaults.string(forKey: capKey), now: now)
        if let mark = step.mark, mark != defaults.string(forKey: capKey) { defaults.set(mark, forKey: capKey) }
        if let level = step.alert, entry.notify {
            sendOnce(title: CreditAlerts.capTitle(account.name, c, level: level), body: CreditAlerts.capBody(c, level: level),
                     slot: "crcap\(level)", stamp: CreditAlerts.month(now))
        }
        // the spend going up while the plan has room: only from readings that gave the credits (a status line carries the
        // last ones on, which says nothing about the spend). Its stamp is the reading's own time, so a profile on the same
        // account given the same reading (SharedReads) doesn't alert it again
        if machine.creditsAt == u.fetchedAt {
            let roomKey = "crroom.\(id)"
            switch roomWatch.look(u) {
            case let .room(amount, since):
                if defaults.object(forKey: roomKey) == nil {
                    defaults.set(Int(u.fetchedAt.timeIntervalSince1970), forKey: roomKey)
                    if entry.notify {
                        sendOnce(title: CreditAlerts.roomTitle(account.name),
                                 body: CreditAlerts.roomBody(u, c, amount: amount, since: since, now: now),
                                 slot: "crroom", stamp: String(Int(u.fetchedAt.timeIntervalSince1970)))
                    }
                }
            case .flat:
                defaults.removeObject(forKey: roomKey)          // a read cycle with no spend: the next episode alerts again
            case .none:
                break
            }
        }
        let k = "cr.\(id)"
        if c.inUse(fiveHour: u.fiveHour, weekly: u.weekly, now: now) {
            if defaults.object(forKey: k) == nil, !CreditAlerts.room(u) {
                defaults.set(Int(now.timeIntervalSince1970), forKey: k)
                if entry.notify {
                    let why = AtLimit.isFull(u.fiveHour) ? "The 5-hour limit is full" : AtLimit.isFull(u.weekly) ? "The weekly limit is full"
                        : u.scoped.first { AtLimit.isFull($0.percent) }.map { "The \($0.name) weekly limit is full" }
                    let body = [why, c.spentWords.map { "\($0) so far" }].compactMap { $0 }.joined(separator: " · ")
                    sendOnce(title: "Claude \(account.name) is using usage credits", body: body.isEmpty ? "Usage credits are paid for" : body,
                             slot: "credits", stamp: String(Int(now.timeIntervalSince1970)))
                }
            }
        } else {
            defaults.removeObject(forKey: k)
        }
        // (the cap's 100% alert went out, at this reading or an earlier one this month: it said it already. A 100% only
        // noted, at a first reading or a cap change, said nothing)
        if c.out, let before, !before.out, entry.notify, !step.capAlerted {
            sendOnce(title: "Claude \(account.name) is out of usage credits",
                     body: "Past a full limit, Claude stops until credits are added or the limit resets",
                     slot: "creditsOut", stamp: String(Int(now.timeIntervalSince1970)))
        }
    }

    /// The Terminal sign-in seen working and then lost in a way that won't come back by itself (SignInHealth: gone, read
    /// so twice `signInRetry` apart; expired only when a token that hadn't lapsed was rejected, read again and rejected
    /// again, or two of cl_audit's renewals in a row failed while online): one alert, at the profile's alerts switch, tried
    /// once; armed again once it reads.
    private func noteSignIn() {
        let m = machine
        var rejectedKey: String?
        // "hadn't lapsed": more than 5 minutes left on its own clock (a Mac's clock a little off never makes the routine
        // lapse look like a refusal). A token that names no lapse time can't be told from a lapsed one: never counted
        if m.loginRejected, case let .token(key, expiresAt, _)? = m.kept, let lapses = expiresAt, lapses > Date().addingTimeInterval(5 * 60) {
            rejectedKey = key
        }
        if m.state == .ok { renewFailures = 0 }
        guard let lost = signInHealth.look(state: m.state, rejectedKey: rejectedKey, signInRead: m.lastLoginRead,
                                           renewFailed: renewFailures >= 2, retry: Self.signInRetry),
              entry.notify else { return }
        sendOnce(title: SignInHealth.title(account.name, lost), body: SignInHealth.body,
                 slot: "signin", stamp: String(Int(Date().timeIntervalSince1970)))
    }

    /// Whether the Mac is online now (a renewal that failed offline says nothing about the sign-in). A seam for the checks.
    private static let onlineState = OSAllocatedUnfairLock<() -> Bool>(uncheckedState: { Online.now })
    static var online: () -> Bool {
        get { onlineState.withLockUnchecked { $0 } }
        set { onlineState.replace(with: newValue) }
    }
#if CL_AUDIT_CHECKS
    /// For the checks: a renewal's outcome without running claude (given the claude found).
    private static let renewSeamState = OSAllocatedUnfairLock<(@Sendable (String) -> Authenticator.Outcome)?>(initialState: nil)
    static var renewSeam: (@Sendable (String) -> Authenticator.Outcome)? {
        get { renewSeamState.withLock { $0 } }
        set { renewSeamState.replace(with: newValue) }
    }
#else
    static let renewSeam: (@Sendable (String) -> Authenticator.Outcome)? = nil
#endif

    /// Tests only: takes the alerts instead of macOS (id, title, body, thread).
    /// (Copied out of its lock before it runs.)
    static var testPoster: ((String, String, String, String, String?) -> Int32)? {  // (…, thread, switch key)
        get { testPosterHeld.withLockUnchecked { $0 } }
        set { testPosterHeld.replace(with: newValue) }
    }
    private static let testPosterHeld = OSAllocatedUnfairLock<((String, String, String, String, String?) -> Int32)?>(uncheckedState: nil)

    /// Hands one alert to cl_audit's own program (UsageDock --post-alert). 0 sent, 2 not allowed, else failed. With a
    /// switch offer, the alert has its Switch account… button.
    static func post(id: String, title: String, body: String, thread: String, offer: SwitchOffer? = nil) -> Int32 {
        if let t = testPoster { return t(id, title, body, thread, offer?.key) }
        guard let app = LegacyCleanup.agentParentApp() else { return 1 }
        // (Runs' Runner: 20 s at most, then asked to end and left to; in the agent's own folder and environment)
        let args = ["--post-alert", id, title, body, thread] + (offer.map { [$0.key] } ?? [])
        return Runs.Runner.run(Runs.Program(app.appendingPathComponent("Contents/MacOS/UsageDock").path, args, folder: .inherited,
                                            timeout: 20, grace: 0, killAfterGrace: false))?.status ?? 1
    }

    static func sameReset(_ old: String, _ stamp: Int?) -> Bool { SharedReads.sameReset(old, stamp) }

    /// The marks the profile's own Dock icon app kept before the agent read usage (its last alert per limit, its last
    /// renewal), so an alert already shown isn't shown again.
    static func adoptOldMarks(_ id: String, into d: UserDefaults) {
        guard d.object(forKey: "adopted.\(id)") == nil else { return }
        d.set(true, forKey: "adopted.\(id)")
        guard let old = UserDefaults(suiteName: "\(Installer.managerID).\(id)") else { return }
        for key in ["n5h", "nwk"] where d.string(forKey: "\(key).\(id)") == nil {
            if let m = old.string(forKey: key) { d.set(m, forKey: "\(key).\(id)") }
        }
        if d.object(forKey: "lastRenewAttempt.\(id)") == nil, let t = old.object(forKey: "lastRenewAttempt") as? Date {
            d.set(t, forKey: "lastRenewAttempt.\(id)")
        }
    }

    /// Everything the agent keeps for a removed profile.
    static func forget(_ id: String, in d: UserDefaults) {
        for k in ["lastRenewAttempt", "adopted", "loginItemForgotten", "dockPlace", "waitingNotified", "spike"] {
            d.removeObject(forKey: "\(k).\(id)")
        }
        LimitHistory.forget(id)
        forgetLimitMarks(id, in: d)
    }

    /// What the alerts remember about the limits (levels reached, full, credits), as when the profile is new.
    static func forgetLimitMarks(_ id: String, in d: UserDefaults) {
        for k in ["n5h", "nwk", "f5h", "fwk", "full5h", "fullwk", "cr", "crcap", "crroom"] {
            d.removeObject(forKey: "\(k).\(id)")
        }
        // a model's own limit: nm…, fm…, fullm… ("nmfable.<id>")
        for k in d.dictionaryRepresentation().keys where k.hasSuffix(".\(id)")
            && (k.hasPrefix("nm") || k.hasPrefix("fm") || k.hasPrefix("fullm")) {
            d.removeObject(forKey: k)
        }
    }

    // MARK: saved status

    /// Writes status/<id>.json when what this reader sees changed, and always after a refresh asked for or a read
    /// (`rewriteDue`); the write posts the "changed" notice. The agent is the record's one writer.
    func save() {
        // (what is shown: this reader's own numbers, each limit another program saw later with that one's, or theirs alone)
        let m = machine, basis = basis, shown = shownWithPeers(), usage = shown?.usage ?? m.usage, state = m.state
        guard !m.stopped else { return }
        if basis != lookedFor { lookAtPeers() }           // (its answer saves again when it changes what shows)
        // (a start with no numbers of its own: the first look, a moment away, says whether there are any, and saves. Until then what was
        // saved last stays, so numbers of another program's don't blank while the agent restarts)
        if usage == nil, looking, !looked { return }
        let folder = shown != nil && basis?.alone == true ? folderSeat : nil
        noteSignIn()
        var status = StatusRecord(state: "\(state)")
        status.loginEmail = m.loginEmail; status.expectedEmail = expectedEmail
        status.fiveHour = usage?.fiveHour; status.weekly = usage?.weekly; status.updatedAt = usage?.fetchedAt
        status.renewNote = m.renewNote; status.fiveHourResets = usage?.fiveHourResets; status.weeklyResets = usage?.weeklyResets
        status.plan = planName ?? m.plan; status.source = usage?.source; status.problem = state.menuText; status.renewing = m.renewing
        status.scoped = usage.map { $0.scoped.isEmpty ? nil : $0.scoped } ?? nil; status.credits = usage?.credits
        status.creditsAt = usage?.credits == nil ? nil : shown == nil ? m.creditsAt : shown?.creditsAt
        status.noFiveHour = usage?.noFiveHour == true ? true : nil
        // (a limit seen at another time than the one said for them all has its own beside it)
        let others = shown.map { s in s.times.filter { $0.value != s.usage.fetchedAt } } ?? [:]
        status.limitTimes = others.isEmpty ? nil : others
        status.numbersShared = folder == nil ? nil : true
        status.limitMarks = usage == nil ? nil : limitMarker.marks
        status.noPlanSince = state == .noPlan ? m.noPlanSince : nil
        // (whether the folder's Claude Code offers week resets, for the Dock panel's key: the icon never reads .claude.json)
        status.offersWeekResets = WeekReset.offered(account, now: Date()) ? true : nil
        // decided here, for every surface: no percent past its limit's reset, and an expired sign-in with no fresh numbers
        // has none at all (no bars, "login expired", Log in…). The reader keeps its own copy, to read again at a reset
        status = status.current()
        // (numbers that are all another program's were measured for the very seat the folder names, by both its ids)
        status.numbersOwner = folder == nil ? m.numbersOwner : folder?.email
        status.numbersAccount = folder == nil ? m.numbersAccount : folder?.account
        status.numbersOrganization = folder == nil ? m.numbersOrganization : folder?.organization
        status.ownerUnconfirmed = folder == nil && m.unconfirmed ? true : nil
        // the sessions waiting on the person (Waiting on you): every surface draws them from here, none reads Claude Code's files
        status.waiting = waitWatch.lines.isEmpty ? nil : WaitingLines(Array(waitWatch.lines.prefix(WaitingLines.cap)))
        // when it reads next, for old numbers' "next try in 2 min" (none while it waits for something else: read at once)
        // (never sooner than the provider allows)
        let next = max(m.nextFetch, blockedUntil ?? .distantPast)
        status.nextTry = next > Date() && next < .distantFuture ? next : nil
        // Claude's own service status, from the agent's one poll (ClaudeStatusPoller): the same for every profile, so the
        // app, the Dock tile and the widget read it from the record they already read
        // (the same value until its content changes or 15 minutes pass: a record isn't rewritten at every fetch)
        // (the poll is the main actor's, as every save is made there)
        status.claudeStatus = ClaudeStatusSetting.on ? MainActor.assumeIsolated { ClaudeStatusPoller.shared.forRecords() } : nil
        // the one answer about the account (AccountResolver), written here once for every surface to read: the numbers
        // stay, labelled with the account they were read for (no "otherAccount" state for the profile's own folder)
        var r = answer(shared: folder)
        if var last = lastResolved { last.at = r.at; if last == r { r.at = lastResolved!.at } }
        lastResolved = r
        status.resolved = r
        if let data = StatusCodec.encode(status), data != lastStatus || m.rewriteDue {
            send(.written)
            lastStatus = Store.writeStatus(id, status)
        }
        considerAsk()
        considerNameFetch()
    }

    /// The account answer for what this reader sees now (AccountResolver): Claude Code's account by cl_kit's rule (the
    /// folder's record through the one folder reader, under the verified word: the short ask's, else the reading's own
    /// account while its sign-in is the kept one), with the numbers' own reading as their account. `shared`: the numbers shown are all
    /// another program's, for this seat (never a verified word: the folder's own names it).
    private func answer(shared: Seat? = nil) -> ResolvedAccount {
        let list = Store.loadChecked() ?? []
        let me = list.first { $0.id == id } ?? entry
        let look = Account.codeRecord(configDir: me.configDir)
        let verified = readingVerified(look)
        return AccountResolver.resolve(me, among: list, app: AppSignIn.cached(for: me),
                                       code: look.account, loginEmail: shared == nil ? machine.numbersOwner : shared?.email,
                                       loginAccount: shared == nil ? machine.numbersAccount : shared?.account,
                                       loginOrganization: shared == nil ? machine.numbersOrganization : shared?.organization,
                                       loginOrganizationName: shared == nil ? readingAccount?.organizationName : nil,
                                       readingVerified: verified && shared == nil, process: standingWord(look),
                                       names: AccountList.names(), recordTooLarge: Account.recordTooLarge(configDir: me.configDir),
                                       newestSwitch: SwitchLedger.receipts(profile: me.id).first)
    }

    // MARK: Claude Code's own word (the short ask)

    /// The reading's sign-in as this reader first saw it: its key (the token's short hash), the record's generation then
    /// (Account.records), and when.
    private var readingSeen: (key: String, generation: Int, at: Date)? { get { fields.readingSeen } set { fields.readingSeen = newValue } }
    /// The short ask's answer: a short-lived claude's own `initialize` account on this folder, the record's generation it
    /// was asked at, the folder, and when it came.
    private var processWord: (word: SignedInAccount, generation: Int, folder: String, at: Date)? {
        get { fields.processWord }
        set { fields.processWord = newValue }
    }
    private var asking: Bool { get { fields.asking } set { fields.asking = newValue } }
    /// When the last ask started (set at start-up so the first asks of the profiles come at their staggered first reads).
    private var lastAsk: Date { get { fields.lastAsk } set { fields.lastAsk = newValue } }
    /// What the last ask (or the first look) was about.
    private var askedAbout: ShortAsk.State? { get { fields.askedAbout } set { fields.askedAbout = newValue } }
    /// The state whose ask came back with no word and was tried once more (a failed ask is tried again once, after the floor).
    private var askRetried: ShortAsk.State? { get { fields.askRetried } set { fields.askRetried = newValue } }
    /// The kept sign-in as it was read: its key (the token's short hash), its folder, and the record's generation as the read
    /// started (readSignIn).
    private var keptSignIn: (key: String, folder: String, generation: Int)? { get { fields.keptSignIn } set { fields.keptSignIn = newValue } }
    /// The organisation's name in Anthropic's reply for a sign-in (its key): the short ask's word names its organisation by
    /// name only, so it is compared by it.
    private var readingOrganizationName: (key: String, name: String?)? {
        get { fields.readingOrganizationName }
        set { fields.readingOrganizationName = newValue }
    }

    /// Forgets every word about the folder (another folder): asked afresh, the first look a baseline again.
    private func forgetWords() {
        forgetSignInWords(); processWord = nil; askedAbout = nil; askRetried = nil
    }

    /// Forgets what belonged to the kept sign-in, as the machine forgets it (.forgetSignIn: a sign-in or a switch on the
    /// folder, a relink that reads afresh): its key and generation, its reply's organisation name. The short ask's word (tied
    /// to the record's generation) and what the last ask was about stay, so the sign-in change itself is still asked about.
    private func forgetSignInWords() {
        readingSeen = nil; keptSignIn = nil; readingOrganizationName = nil
    }

#if CL_AUDIT_CHECKS
    /// For the checks: what the reader keeps of the words (nothing else reads it).
    var wordsForChecks: (kept: Bool, word: SignedInAccount?, askedAbout: ShortAsk.State?, organizationName: String?, lastAsk: Date) {
        (keptSignIn != nil, processWord?.word, askedAbout, readingOrganizationName?.name, lastAsk)
    }
    /// For the checks: a kept sign-in as readSignIn keeps it (its key, read at the record's generation now), without the
    /// Keychain.
    func keepForChecks(key: String) {
        keptSignIn = (key, account.configDir, Account.codeRecord(configDir: account.configDir).generation)
    }
    /// For the checks: a kept sign-in with its token (its key the token's short hash), as readSignIn keeps it.
    func keepForChecks(token: String) {
        credential = DirectCredential(token)
        keepForChecks(key: Account.sha8(token))
    }
    /// For the checks: one event to the machine, its actions performed as the reader performs them (a sign-in read without
    /// the Keychain; with no token kept, no request leaves). `fresh`: the read it brings is one asked for now, as Refresh now's.
    func sendForChecks(_ event: ReaderMachine.Event, fresh: Bool = false) { if fresh { forceFresh = true }; send(event) }
#endif

    /// The organisation's name in Anthropic's profile reply (organization.name), when it gives one.
    static func organizationName(_ data: Data) -> String? { UsageParser.profile(data)?.organizationName }

    /// The reading's own account as Anthropic's reply named it (the profile lookup for its token: the account and its
    /// organisation by id, and by name when the reply gave one); nil: no reading of this run (none, the status line's, or
    /// one adopted from the last run, whose token wasn't read here).
    private var readingAccount: SignedInAccount? {
        guard let key = machine.numbersKey else { return nil }
        let withID = machine.numbersAccount != nil
        let a = SignedInAccount(accountID: machine.numbersAccount, email: machine.numbersOwner,
                                organizationID: withID ? machine.numbersOrganization : nil,
                                organizationName: withID && readingOrganizationName?.key == key ? readingOrganizationName?.name : nil,
                                origin: .server)
        return a.names ? a : nil
    }

    /// Anthropic's reply for the reading's sign-in is a verified word (between asks) while that sign-in is the one the folder
    /// keeps: read by this reader from this folder (not adopted from the last run, not another profile's shared reading),
    /// not gone, and the record naming nobody else since the Keychain read STARTED (a sign-in or a switch landing between
    /// the read and its lookup's answer: not verified, so the old account's reply never counts for the new one).
    private func readingVerified(_ look: FolderRecordReader.Look) -> Bool {
        guard let key = machine.numbersKey, readingAccount != nil, machine.state != .noLogin,
              let kept = keptSignIn, kept.key == key, kept.folder == account.configDir else { return false }
        // (readingSeen only for when the reading's sign-in was seen, against the short ask's word: anew with each read of it)
        if readingSeen?.key != key || readingSeen?.generation != kept.generation { readingSeen = (key, kept.generation, Date()) }
        return kept.generation == look.generation
    }

    /// The short ask's word while it stands: asked on this folder at the record's generation now, and newer than the
    /// reading's sign-in (a sign-in read after it is the newer word).
    private func standingWord(_ look: FolderRecordReader.Look) -> SignedInAccount? {
        guard let p = processWord, p.folder == account.configDir, p.generation == look.generation else { return nil }
        if let seen = readingSeen, seen.at > p.at { return nil }
        return p.word
    }

    /// After each save: the short ask, when its rule says so (ShortAsk.due): only when the sign-in changed (the record names
    /// someone else since the last ask) or the record and Anthropic's reply disagree, each state asked once, at most once
    /// every ShortAsk.floor, never while one runs, and only in the profile's own folder (a profile is one folder; a standby
    /// account has none and is never asked).
    private func considerAsk(now: Date = Date()) {
        guard !machine.stopped else { return }
        let look = Account.codeRecord(configDir: account.configDir)
        let reading = readingVerified(look) ? readingAccount : nil
        let state = ShortAsk.State(generation: look.generation, reading: reading.flatMap(ShortAsk.seatText))
        let differs = reading != nil && FolderSignIn.answer(record: look.account, verified: reading).verdict == .differs
        // the record left alone for a moment (a switch or a sign-in may still be writing it: the ask waits for the next save)
        let quiet = Account.recordStamp(Account.claudeJSON(configDir: account.configDir)).modified
            .map { now.timeIntervalSince($0) >= Self.recordQuietFor } ?? true
        // (a record that names nobody, signed out: nothing to ask about; never while a renewal runs: two claudes never
        // refresh one folder's sign-in at once. Either way the first look still sets what later looks are compared with,
        // so a sign-in during a start-up renewal is still asked about once it ends; never a disagreement, which is asked
        // about once nothing holds it back)
        guard look.account != nil, !machine.renewing, quiet,
              ShortAsk.due(last: askedAbout, now: state, differs: differs, lastAsk: lastAsk, at: now, asking: asking,
                           folderReady: FolderGuard.folderReady(account.configDir)) else {
            if askedAbout == nil, !differs { askedAbout = state }        // the first look: nothing changed yet
            return
        }
        askedAbout = state; lastAsk = now
        ask(generation: look.generation, about: state)
    }

    /// Asks Claude Code itself, off the main thread: a short-lived claude on the profile's own folder, its `initialize`
    /// account and nothing else (ClaudeAsk: no model message, traceless, nothing kept, a timeout). Its word stands until the
    /// record names someone else or a newer sign-in is read; one that names another account than Anthropic's reply has the
    /// sign-in read again (the Keychain has moved on).
    private func ask(generation gen: Int, about state: ShortAsk.State) {
        let folder = account.authFolder, dir = account.configDir
        // (never a folder that isn't there as a plain folder: nothing is made)
        guard FolderGuard.mayLaunch("ask", dir) else { return }
        asking = true
        agentLog.log("reader \(self.id, privacy: .public): asking Claude Code which account it is on (a short claude, no message)")
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let word = Self.askSeam(folder)
            DispatchQueue.main.async {
                guard let self else { return }
                self.asking = false
                guard !self.machine.stopped, self.account.configDir == dir else { return }
                guard let word else {
                    agentLog.log("reader \(self.id, privacy: .public): Claude Code didn't say which account it is on")
                    // tried once more after the floor (a state no look has: due again), then left until the state changes
                    if self.askRetried != state, self.askedAbout == state {
                        self.askRetried = state
                        self.askedAbout = ShortAsk.State(generation: -1, reading: nil)
                    }
                    return
                }
                self.processWord = (word, gen, dir, Date())
                // Another account: the Keychain has moved on, so the sign-in is read again. The same account, its seat not told
                // (a running claude names its organisation by name only, "<address>'s Organization" on a personal seat, and
                // this reading has its id alone): held back until the reply's organisation name comes (fetched once per read,
                // considerNameFetch), then the names decide (A5). A word naming no organisation says nothing about the seat.
                let m = self.readingAccount?.match(word)
                if m == .different {
                    agentLog.log("reader \(self.id, privacy: .public): Claude Code is on another account than the sign-in read; reading the sign-in again")
                    self.forceFresh = true
                    self.send(.refreshRequested)
                } else {
                    agentLog.log("reader \(self.id, privacy: .public): Claude Code \(m == .seatNotKnown ? "named its account; its seat is told by the sign-in's organisation name" : "confirmed its account", privacy: .public)")
                }
                self.save()             // (its save fetches the organisation name the seat needs: considerNameFetch)
            }
        }
    }

    /// The reading (its time) the organisation name was last fetched for: one fetch per read.
    private var nameFetchedFor: Date? { get { fields.nameFetchedFor } set { fields.nameFetchedFor = newValue } }

    /// After each save: the reply's organisation name for the kept sign-in, when the short ask's word (an organisation by
    /// name) can't be told from the reading (by id alone): fetched from Anthropic's profile reply, once per read. Until a
    /// name comes the seat isn't known and the numbers stay held back (A2: fail closed, never taken for a match); a failed
    /// reply or one with no name is tried again at the next regular read, never with another ask.
    private func considerNameFetch() {
        let look = Account.codeRecord(configDir: account.configDir)
        guard let word = standingWord(look), word.organizationName != nil, let r = readingAccount, r.organizationName == nil,
              r.match(word) == .seatNotKnown, let key = machine.numbersKey, let readAt = machine.usage?.fetchedAt,
              nameFetchedFor != readAt, let kept = credential(for: key) else { return }
        nameFetchedFor = readAt
        let dir = account.configDir
        Self.nameSeam(kept) { [weak self] data in
            let name = data.flatMap(Self.organizationName)
            DispatchQueue.main.async {
                guard let self, !self.machine.stopped, self.account.configDir == dir, self.machine.numbersKey == key else { return }
                agentLog.log("reader \(self.id, privacy: .public): the sign-in's organisation \(name == nil ? "not named yet: held back until the next read" : "named: its seat is told by it", privacy: .public)")
                guard let name else { return }
                self.readingOrganizationName = (key, name)
                self.save()
            }
        }
    }

    /// How the reply's organisation name is fetched (the profile endpoint with the kept sign-in; its data, or nil on a
    /// failure): a check build never goes to the network, and a check gives its own.
    typealias NameSeam = (_ with: DirectCredential, _ done: @escaping @Sendable (Data?) -> Void) -> Void
#if CL_AUDIT_CHECKS
    private static let nameSeamState = OSAllocatedUnfairLock<NameSeam>(uncheckedState: { _, done in done(nil) })
#else
    private static let nameSeamState = OSAllocatedUnfairLock<NameSeam>(uncheckedState: { credential, done in
        DirectTransport.send(UsageReader.request("profile", credential)) { data, resp, err in
            done(err == nil && (resp as? HTTPURLResponse)?.statusCode == 200 ? data : nil)
        }
    })
#endif
    static var nameSeam: NameSeam {
        get { nameSeamState.withLockUnchecked { $0 } }
        set { nameSeamState.replace(with: newValue) }
    }

    /// How long the folder's record must have been left alone before the short ask (a check sets 0).
    private static let recordQuietForState = OSAllocatedUnfairLock<TimeInterval>(initialState: 5)
    static var recordQuietFor: TimeInterval {
        get { recordQuietForState.withLock { $0 } }
        set { recordQuietForState.withLock { $0 = newValue } }
    }

    /// How the short ask runs: a check build never runs `claude` (CL_AUDIT_CHECKS: no word), and a check gives its own.
#if CL_AUDIT_CHECKS
    private static let askSeamState = OSAllocatedUnfairLock<(AuthFolder) -> SignedInAccount?>(uncheckedState: { _ in nil })
#else
    private static let askSeamState = OSAllocatedUnfairLock<(AuthFolder) -> SignedInAccount?>(uncheckedState: { askClaude($0) })
#endif
    static var askSeam: (AuthFolder) -> SignedInAccount? {
        get { askSeamState.withLockUnchecked { $0 } }
        set { askSeamState.replace(with: newValue) }
    }

    /// The short ask on a folder (blocks up to ClaudeAsk's timeout and its stop: off the main thread): `claude` found, run on
    /// the folder alone (its environment: ClaudeAuth's allow-list, traceless), its `initialize` account as a running
    /// claude's own word; nil when it isn't installed or said nothing.
    static func askClaude(_ folder: AuthFolder) -> SignedInAccount? {
        guard let claude = ClaudeCLI.find() else { return nil }
        let env = folder.environment(ProcessInfo.processInfo.environment, claude: claude, traceless: true)
        let a = ClaudeAsk.ask(claude: claude, environment: env, folder: folder.path, timeout: 20)
        return SignedInAccount.process(a.account.map { $0 as [String: Any] })
    }

    static func when(_ d: Date) -> String { TimeWords.when(d) }
}

/// The short ask's rule (UsageReader.considerAsk), pure for the checks. A short-lived claude costs a second or two and a
/// Node process, so it runs only when the sign-in changed or the record and Anthropic's reply disagree, never on a tick.
enum ShortAsk {
    /// At most one ask per profile this often.
    static let floor: TimeInterval = 10 * 60

    /// What an ask is about: the record's generation (the one folder reader's count of who it named) and the reading's
    /// seat (`seatText`; nil: no verified reading).
    struct State: Equatable {
        var generation: Int
        var reading: String?
    }

    /// A reading's seat as one text, only to tell one seat from another (the text cl_kit's AccountKey once gave): its
    /// account id in normal form (else "email:" and its address in lower case), then, when an organisation is named, "|"
    /// and its id in normal form (else "name:" and its name in lower case). "%" and "|" inside either part are escaped
    /// ("%25", "%7C"), so a name holding a "|" can't pass for another seat. Nil when it names nobody.
    static func seatText(_ a: SignedInAccount) -> String? {
        func escape(_ s: String) -> String { s.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "|", with: "%7C") }
        guard let account = a.accountID.map(AccountID.normal) ?? a.email.map({ "email:" + $0.lowercased() }) else { return nil }
        let org = a.organizationID.map(AccountID.normal) ?? a.organizationName.map { "name:" + $0.lowercased() }
        return escape(account) + (org.map { "|" + escape($0) } ?? "")
    }

    /// Ask now? `last`: what the last ask, or the first look, was about (nil: nothing looked at yet); `now`: the state now;
    /// `differs`: the record and the verified reading name another account or seat. Yes only for a state not asked about
    /// yet whose record changed since (a sign-in, a switch, a sign-out) or that disagrees, at least `floor` after the last
    /// ask, none running, on a folder that is there. The first look asks only when it disagrees.
    static func due(last: State?, now: State, differs: Bool, lastAsk: Date, at: Date, asking: Bool, folderReady: Bool) -> Bool {
        guard !asking, folderReady, at.timeIntervalSince(lastAsk) >= floor else { return false }
        guard let last else { return differs }
        return last != now && (now.generation != last.generation || differs)
    }
}

/// Which account a profile's folder is signed in to, looked at on every tick: its .claude.json names a seat. ClaudeAuth's
/// SignInChangeWatch over the record (read again only when its date, size or file changed; signing out isn't a change,
/// signing in to another account after it is), with the seat it last named, which the reader compares exactly
/// (Seat.same) where it always has.
struct SignInWatch {
    private var watch = SignInChangeWatch()
    private(set) var seen: Seat?                                  // the last account the file named

    /// One look: true when the file names another account than the last one it named.
    mutating func look(stamp new: RecordStamp, seat: () -> Seat?) -> Bool {
        var named: Seat?
        let changed = watch.look(stamp: new) { named = seat(); return named.map(SignedInAccount.init) }
        if let named { seen = named }
        return changed
    }

    /// The .claude.json's stamp (ClaudeAuth's RecordStamp: date, size, file; .none when there's none).
    static func stamp(configDir: String) -> RecordStamp { RecordStamp.of(Account.claudeJSON(configDir: configDir)) }
}

/// Shared seats (operator, 2026-11-22): one account may be several profiles', each with its own folder and sign-in, so
/// the agent keeps one reading per seat (account id and organisation) and a reader whose sign-in is on that seat takes it
/// instead of asking Anthropic again within its interval: one usage read per seat per cycle, no extra 429s. Main thread only
/// (the readers' actions and replies all run there). Its alerts go out once per level and window, from the first profile
/// that actually alerts (`claim`, the ledger).
enum SharedReads {
    private static let lastState = OSAllocatedUnfairLock<[String: Usage]>(uncheckedState: [:])
    static var last: [String: Usage] {
        get { lastState.withLockUnchecked { $0 } }
        set { lastState.replace(with: newValue) }
    }

    /// A seat as a key: its id and organisation in their normal form ("" for none recorded).
    static func key(_ account: String, _ organization: String?) -> String {
        AccountID.normal(account) + "/" + AccountID.normal(organization ?? "")
    }

    /// A reading taken for its confirmed account (`owner`, with its organisation): kept for that seat, newest only.
    static func note(_ u: Usage, owner: String?, organization: String?) {
        guard let owner, !owner.isEmpty else { return }
        let k = key(owner, organization)
        let was = lastState.withLockUnchecked { last -> Usage? in
            if let old = last[k], old.fetchedAt >= u.fetchedAt { return nil }
            return last.updateValue(u, forKey: k)
        }
        withExtendedLifetime(was) {}            // (let go of once the lock is free)
    }

    /// The reading another profile took for this seat, to take instead of a read of its own: only when this reader's own
    /// last reading was confirmed for that seat (`owner`, `organization`, read with the key asked with: the caller's), its
    /// folder is still signed in to that very seat (`folder`, the organisation too: never across a switch, never a personal
    /// seat for a Team one), it is newer than what this reader has (`have`), and no older than `within` (the reader's
    /// interval). nil: read as usual.
    static func reuse(owner: String?, organization: String?, folder: Seat?, have: Date?, within: TimeInterval, now: Date = Date()) -> Usage? {
        guard let owner, !owner.isEmpty, let folder, AccountID.same(folder.account, owner),
              AccountID.sameOrganization(folder.organization, organization),
              let u = last[key(owner, organization)] else { return nil }
        let age = now.timeIntervalSince(u.fetchedAt)
        guard age >= 0, age < within, have.map({ u.fetchedAt > $0 }) ?? true else { return nil }
        return u
    }

    // MARK: the alert ledger

    /// Per seat (`key`) and slot (a limit at a level, "n80.5h", or full, "f.5h"; "back", a model's back, credits): the window's
    /// mark of the alert that went out, and the profile that sent it. Main thread only. (noteSent, claim and release each look and
    /// write under one hold of the lock; what they call under it, mayAlert and sameWindow, works on what it is given alone.)
    private static let alertedState = OSAllocatedUnfairLock<[String: (mark: String, by: String)]>(uncheckedState: [:])
    static var alerted: [String: (mark: String, by: String)] {
        get { alertedState.withLockUnchecked { $0 } }
        set { alertedState.replace(with: newValue) }
    }

    /// Whether a profile may send this alert for a shared seat, by the ledger alone (pure): yes, unless another profile already
    /// sent the same slot in the same window (the same mark, or reset times within 10 minutes: Anthropic's wobble). A seat not
    /// known (nil) never shares: always yes. Each profile's own switch and threshold decide before this is asked, so a
    /// profile with alerts off, a higher level, a failed read or a slower interval never stands in for another.
    static func mayAlert(_ ledger: [String: (mark: String, by: String)], seat: String?, slot: String, mark: String, by id: String) -> Bool {
        guard let seat, let had = ledger[seat + "#" + slot] else { return true }
        guard had.by != id else { return true }
        return !sameWindow(had.mark, mark)
    }

    /// Two marks of one window: the same text, or each reset in them within 10 minutes of the other's (`sameReset`).
    /// A joined mark ("back" after both limits: "r1-r2") is compared part by part, so a second's wobble in either reset is
    /// still the same window.
    static func sameWindow(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = a.split(separator: "-", omittingEmptySubsequences: false), y = b.split(separator: "-", omittingEmptySubsequences: false)
        guard x.count == y.count else { return false }
        return zip(x, y).allSatisfy { p, q in p == q || sameReset(String(p), Int(q)) }
    }

    /// Two reset times (seconds, the older one as it was kept) within 10 minutes of each other: one reset.
    static func sameReset(_ old: String, _ stamp: Int?) -> Bool {
        guard let a = Int(old), let b = stamp else { return false }
        return abs(a - b) < 600
    }

    /// An alert this profile sent before (its own mark, kept across restarts, says so) that the ledger doesn't hold: noted as
    /// this profile's, so another profile on the same seat doesn't send it again. One another profile sent in that window
    /// stays its own. nil seat: nothing kept.
    static func noteSent(seat: String?, slot: String, mark: String, by id: String) {
        guard let seat else { return }
        let was = alertedState.withLockUnchecked { alerted -> (mark: String, by: String)? in
            guard mayAlert(alerted, seat: seat, slot: slot, mark: mark, by: id) else { return nil }
            if let had = alerted[seat + "#" + slot], had.by == id, sameWindow(had.mark, mark) { return nil }
            return alerted.updateValue((mark, id), forKey: seat + "#" + slot)
        }
        withExtendedLifetime(was) {}            // (let go of once the lock is free)
    }

    /// The same, and when yes, this profile claims the slot (it is the one that alerts). nil seat: yes, nothing kept.
    static func claim(seat: String?, slot: String, mark: String, by id: String) -> Bool {
        let (may, was) = alertedState.withLockUnchecked { alerted -> (Bool, (mark: String, by: String)?) in
            guard mayAlert(alerted, seat: seat, slot: slot, mark: mark, by: id) else { return (false, nil) }
            return (true, seat.flatMap { alerted.updateValue((mark, id), forKey: $0 + "#" + slot) })
        }
        withExtendedLifetime(was) {}            // (let go of once the lock is free)
        return may
    }

    /// An alert that couldn't be shown after all: its claim goes, so another profile on the seat may send it.
    static func release(seat: String?, slot: String, mark: String, by id: String) {
        guard let seat else { return }
        let was = alertedState.withLockUnchecked { alerted -> (mark: String, by: String)? in
            guard let had = alerted[seat + "#" + slot], had.by == id, had.mark == mark else { return nil }
            return alerted.removeValue(forKey: seat + "#" + slot)
        }
        withExtendedLifetime(was) {}            // (let go of once the lock is free)
    }
}
