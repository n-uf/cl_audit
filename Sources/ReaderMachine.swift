// The reader (cl_audit's; it came from cl_kit's ProfileCore): one profile's reading of its usage as a state machine. Events in (a tick, a refresh asked
// for, the folder's sign-in looked at, a sign-in read, the usage endpoint's answer or failure, the account lookup's
// answer, a renewal's start and end), actions out (read the sign-in, keep or drop it, look its account up, fetch the usage,
// consider a renewal, numbers taken, plan the read at a reset, save the record, tick again). No clock, no sign-in store, no
// network and no files: `now` comes with every event, and the token never comes in (a sign-in read is known by its key, a short
// hash). The app keeps the timers, does the reading, and performs the actions in the order given.
//
// The rules (when the sign-in is read again, whose numbers they are, the held reading, asking Claude Code after a failed direct
// read, the busy backoff, no plan, the read at a limit's reset, the account lookup's retries) are the agent-usage library's
// (https://github.com/n-uf/agent-usage, claude::reader; its README and docs/design.md state them). This file is the Swift end of
// that state machine: the `ReaderMachine`, `Event`, `Action`, `Failure`, `Request`, `Timing` and `State` the app and its checks
// use, each call one operation of the library (cl_kit's AgentUsageDirect: UsageRules, ReaderEvent, ReaderAction, ReaderView). It is a
// value: it holds the library's snapshot of the reader (opaque here: kept, compared and handed back, never read) and what the library
// shows of it (`reader.view`), so a copy is its own machine. Every question the app asks, `mayRenewByItself`, `renewsIn`, `belongs`,
// `watchesSignIn`, `onOtherAccount`, `resetReadAt`, is the library's answer. The check programs (and only they, `CL_AUDIT_CHECKS`)
// also look at the reader's inner fields through the library's `reader.inspect`.

import AgentUsageDirect
import AgentUsageExchange
import Foundation
import ProfileCore

struct ReaderMachine: Equatable {
    /// What the app sets of the reader's intervals: the profile's read interval and how the app names the endpoint as a source.
    /// Every other interval is the library's own (it keeps them, the reader's `timing` shows them), so a change there is the app's
    /// with the next vendored tag. `signInRetry` is the one the app names itself (nil: the library's).
    struct Timing: Equatable {
        var poll: TimeInterval
        /// How the app names the usage endpoint as a source (its numbers carry no credits of their own when it gave none).
        var endpointSource: String
        /// No sign-in yet, or one in an unknown form: looked for again this often.
        var signInRetry: TimeInterval?

        init(poll: TimeInterval, endpointSource: String) {
            self.poll = poll; self.endpointSource = endpointSource
        }
    }

    /// A reading held until its token's account is known.
    struct Held: Equatable {
        var usage: Usage
        var key: String
    }

    /// The endpoint's answer, or why there is none.
    enum Failure: Equatable {
        /// 401 or 403: the sign-in was rejected (expired).
        case signInRejected
        /// 429: busy.
        case rateLimited
        /// No sign-in to ask with (the kept one is gone), or the folder's sign-in changed while Claude Code was asked: the
        /// read ends as failed, and Claude Code isn't asked.
        case signInGone
        case http(Int)
        /// No answer (the network's own words).
        case network(String)
        /// A 200 whose body isn't a usage answer.
        case unexpectedReply
        /// Only for Claude Code's ask (never the direct read): it answered, successfully, with no limits at all, for a folder
        /// that has a sign-in. Supporting evidence that the account has no plan; the direct failure stands.
        case noLimits
    }

    /// What the app asks the endpoint (or the lookup) with: the kept sign-in's key, the generation it was asked in, and when.
    struct Request: Equatable {
        var key: String
        var generation: Int
        var asked: Date
    }

    enum Event: Equatable {
        /// The app's periodic tick: the status line file's numbers (if it has fresh ones), and whether the profile's folder
        /// is there to read (a folder that's gone is never read).
        case tick(now: Date, statusLine: Usage?, folderThere: Bool)
        /// The folder's sign-in record looked at: `changed` when it names another account than the last look; `seen` the
        /// last account it named.
        case folderLooked(changed: Bool, seen: Seat?, now: Date)
        /// The profile's settings as they are now: its linked account and read interval.
        case profile(linked: Seat?, poll: TimeInterval)
        /// The profile was linked to another account; `folderMoved` when its folder changed with it.
        case relinked(folderMoved: Bool, now: Date)
        /// The profile's folder changed (its own sign-in from now on).
        case folderMoved(now: Date)
        /// Read at the next tick, whatever the schedule.
        case readNow
        /// Refresh now: read the sign-in again and fetch now, and write the record, changed or not.
        case refreshRequested
        /// What was saved last, adopted at the start (numbers, address, their reading's account, plan, renewal note).
        /// (`ownerAccount`: the reading's account id, when the record kept one; `ownerOrganization`: its organisation's id.)
        case adopt(usage: Usage, loginEmail: String?, owner: String?, plan: String?, renewNote: String?, ownerAccount: String? = nil,
                   ownerOrganization: String? = nil)
        /// The sign-in read for generation `generation` came back.
        case signInRead(SignInRead, generation: Int, now: Date)
        /// The folder's sign-in record changed while no sign-in could be read: read it now, at most every `floor`.
        case signInRecordChanged(now: Date, floor: TimeInterval)
        /// The usage endpoint's answer: its numbers in percent (0–100), which replace the last ones; nil: it gave none, and
        /// nothing changes (`key`: the kept sign-in's it was read with; nil when not known).
        case usageAnswer(Usage?, key: String?, asked: Date, generation: Int, now: Date)
        /// (`key`: the kept sign-in's the read was asked with, when the app says it; the one the read under way was asked with
        /// otherwise: what Claude Code's ask is filed under.)
        case usageFailed(Failure, asked: Date, generation: Int, now: Date, key: String? = nil)
        /// The account lookup's answer for `key` (`email` nil: it failed); `expected` is the address the folder's record names;
        /// `account`: the account's id, when the reply gave one; `organization`: its organisation's id (organization.uuid),
        /// when the reply gave one.
        case lookupAnswer(email: String?, key: String, asked: Date, generation: Int, expected: String?, now: Date, account: String? = nil,
                          organization: String? = nil)
        /// The token `key`'s account is known (as a lookup's return).
        case accountFound(email: String, key: String, expected: String?, now: Date, account: String? = nil, organization: String? = nil)
        case lookupFailed(now: Date)
        /// The profile reply's plan facts for the sign-in `key` (nil: the look failed). From the account lookup, and from a
        /// plan look (`.lookUpPlan`).
        case planLooked(PlanFacts?, key: String, asked: Date, generation: Int, now: Date)
        /// What was saved last said there is no plan, since `since`: adopted at the start (read again soon).
        case adoptNoPlan(since: Date)
        /// Numbers to take (as a good reading's): what alerts they call for is the app's.
        case numbers(Usage, now: Date)
        /// A renewal was not started (`note`: the app's words why).
        case renewRefused(note: String)
        /// A renewal started (`note`: the app's words).
        case renewStarted(note: String)
        /// A renewal ended (`note`: the app's words for how), for generation `generation`.
        case renewEnded(note: String, generation: Int)
        /// The record was written.
        case written
        /// The profile was removed: nothing more is read or saved.
        case stop
    }

    enum Action: Equatable {
        /// Read the sign-in (off the main thread), then hand it back as `.signInRead` with this generation.
        case readSignIn(generation: Int)
        /// Keep the sign-in just read, its token included (the app holds the token).
        case keepSignIn
        /// Drop the kept sign-in and its token.
        case forgetSignIn
        /// Look up the account of the kept sign-in (`request.key`).
        case lookUp(Request)
        /// Fetch the usage with the kept sign-in (`request.key`).
        case fetchUsage(Request)
        /// Look at the profile reply for the kept sign-in's plan (`request.key`): answered as `.planLooked`.
        case lookUpPlan(Request)
        /// The account has no plan from now on (`since`: the first time seen): no alerts, no planned read.
        case noPlanBegan(since: Date)
        /// A plan is seen again: normal reads from now on.
        case planBack
        /// The direct read failed: ask Claude Code for the same numbers at once (it needs no token of ours), and hand its
        /// answer back as `.usageAnswer` (or its failure as `.usageFailed`) with this request's key, generation and time.
        /// Never asked for the failure of this ask itself.
        case askThroughClaude(Request)
        /// An automatic renewal may be due: the app asks `mayRenewByItself` with what it reads now.
        case considerRenew
        /// Numbers taken (a good reading): the app's alerts for them (`creditsBefore`: the credits before them).
        case numbersTaken(Usage, creditsBefore: Credits?, now: Date)
        /// Plan a read at this time (a full limit's reset), or cancel the planned one (nil).
        case planResetRead(Date?)
        /// The folder signed in to another account: forget the old account's alert marks, cancel a planned read, say so.
        case startedOver
        /// Linked to another account it doesn't read yet: look at the folder afresh and adopt what was saved for it.
        case lookAfresh
        /// The sign-in read still names the old account: it is read again soon.
        case signInNotThereYet
        /// The folder's record changed while no sign-in could be read: it is read now.
        case recordChanged
        /// Save the record (written when it changed, or when `rewriteDue`).
        case save
        /// Tick again now.
        case tick
    }

    // MARK: the library's reader

    /// A seat as the library takes one: no more than its ids and address.
    private struct SeatIn: Codable {
        var account: String, organization: String?, email: String?
        init(_ s: Seat) { account = s.account; organization = s.organization; email = s.email }
        var seat: Seat { Seat(account: account, organization: organization, email: email) }
    }
    private struct New: Encodable { var firstFetch: Date, linked: SeatIn?, timing: ReaderTiming }
    private struct Made: Decodable { var reader: JSONValue }
    private struct Give: Encodable { var reader: JSONValue, event: Wire }
    private struct Given: Decodable { var reader: JSONValue, actions: [ReaderAction] }
    private struct Look: Encodable { var reader: JSONValue, now: Date }

    /// The reader's state as the library keeps it (its snapshot), opaque: what `==` compares. nil: there is none (the library made no
    /// reader, which is said): then every event does nothing, and the state says that it failed.
    private var snapshot: JSONValue?
    /// What the reader shows (the library's view), taken at the last event's time.
    private var view: State
    /// The time of the last event: the view's times are judged against it.
    private var viewAt: Date

    init(timing: Timing, linked: Seat?, firstFetch: Date) {
        let wire = ReaderTiming(poll: timing.poll, endpointSource: timing.endpointSource, signInRetry: timing.signInRetry)
        let made = usageAnswer("reader.new") { try UsageRules.eval("reader.new", New(firstFetch: firstFetch, linked: linked.map(SeatIn.init), timing: wire), as: Made.self) }
        snapshot = made?.reader; viewAt = firstFetch
        view = made.flatMap { Self.look($0.reader, firstFetch) }.map(State.init) ?? State()
    }

    static func == (a: ReaderMachine, b: ReaderMachine) -> Bool { a.snapshot == b.snapshot }

    /// What a host shows of a reader at `now`.
    private static func look(_ reader: JSONValue, _ now: Date) -> ReaderView? {
        usageAnswer("reader.view") { try UsageRules.eval("reader.view", Look(reader: reader, now: now), as: ReaderView.self) }
    }

    // MARK: the state (the library's view)

    // the numbers and whose they are
    var usage: Usage? { view.usage }
    /// When `usage`'s credits were read from the endpoint (a status line carries the last ones on, with this time kept):
    /// past the bars' grey threshold they are drawn grey even under fresh numbers. nil with no credits.
    var creditsAt: Date? { view.creditsAt }
    var state: FetchState { view.state }
    var plan: String? { view.plan }
    /// The account the numbers were read for: the one looked up for the key they were read with (`numbersKey`); nil while
    /// it isn't known, and for a status line file (which names none).
    var numbersOwner: String? { view.numbersOwner }
    /// The id of `numbersOwner`'s account, when the lookup's reply gave one.
    var numbersAccount: String? { view.numbersAccount }
    /// The id of `numbersAccount`'s organisation (the reply's organization.uuid), when the reply gave one.
    var numbersOrganization: String? { view.numbersOrganization }
    var numbersKey: String? { view.numbersKey }
    var held: Held? { view.held }
    /// The numbers are a reading whose account couldn't be confirmed.
    var unconfirmed: Bool { view.unconfirmed }

    // the plan (the state is `.noPlan` while the account has none)
    /// The first time the account was seen with no plan; nil while it has one (or isn't known to lack one).
    var noPlanSince: Date? { view.noPlanSince }

    // the schedule
    /// When the next read is due.
    var nextFetch: Date { view.nextFetch }
    var inFlight: Bool { view.inFlight }
    var stopped: Bool { view.stopped }
    /// Bumped when the folder or the account read changes: an answer asked for before is dropped.
    var generation: Int { view.generation }

    // renewing
    var renewNote: String? { view.renewNote }
    var renewing: Bool { view.renewing }

    /// The endpoint didn't answer the last time (an error, or busy).
    var failing: Bool { view.failing }

    // the sign-in it keeps (never its token)
    /// The address the account lookup gave for the kept sign-in.
    var loginEmail: String? { view.loginEmail }
    /// The sign-in kept: its key, when it lapses and its plan; nil before one was read.
    var kept: SignInRead? { view.kept }
    /// The kept sign-in was refused (rejected or expired) at the last read.
    var loginRejected: Bool { view.loginRejected }
    /// When the sign-in was last read; `.distantPast` for never.
    var lastLoginRead: Date { view.lastLoginRead }
    /// The next save writes the record even when nothing changed (a refresh asked for, every read's answer).
    var rewriteDue: Bool { view.rewriteDue }

    // MARK: events

    /// One event in; the actions to perform, in order. An event the library refuses (a bad input of ours: said on stderr) changes
    /// nothing and has no actions, except an answer or the end of a renewal: those are a read or a renewal under way, so one
    /// that stands for it goes in instead (`standIn`) and the reader never waits for what won't come.
    mutating func handle(_ event: Event) -> [Action] {
        if let actions = give(event) { return actions }
        guard let instead = Self.standIn(event, now: viewAt, generation: view.generation) else { return [] }
        // (nothing was read for a stand-in, so there is no sign-in to keep: the refused one's is not stored in its name)
        return give(instead)?.filter { $0 != .keepSignIn } ?? []
    }

    /// One event to the library; its actions, or nil when it refuses it.
    private mutating func give(_ event: Event) -> [Action]? {
        guard let reader = snapshot,
              let answer = usageAnswer("reader", { try UsageRules.eval("reader.handle", Give(reader: reader, event: Self.wire(event)), as: Given.self) }) else { return nil }
        snapshot = answer.reader
        if let now = Self.now(of: event), now.timeIntervalSince1970.isFinite { viewAt = now }
        if let v = Self.look(answer.reader, viewAt) { view = State(v) }
        return answer.actions.compactMap(Self.action)
    }

    /// What stands for an answer the library refused. nil for any other event (nothing waits for it). `now` is the last time the
    /// reader was told, `generation` its current one.
    ///
    /// A usage answer or failure, or a plan look, refused under the current generation is a failed one: the usual failure and
    /// retry (never a read again at once, which a refusal that repeats would turn into a tight loop). Refused under any other
    /// generation (an old one, or no number the library takes), it and a renewal's end go in as an old generation's: the library
    /// ends the read or the renewal under way and takes nothing from it. A lookup's answer is always a lookup that answered
    /// nothing under the current generation, as an old one's would not end the look of a profile with no plan.
    private static func standIn(_ e: Event, now: Date, generation current: Int) -> Event? {
        let old = current == 0 ? 1 : current - 1        // never the current one, and a number the library takes
        /// The generation a refused read's stand-in goes in under.
        func like(_ refused: Int) -> Int { refused == current ? current : old }
        /// The time it was asked at, when it is one the library takes.
        func at(_ asked: Date) -> Date { asked.timeIntervalSince1970.isFinite ? asked : now }
        switch e {
        case let .usageAnswer(_, key, asked, generation, _), let .usageFailed(_, asked, generation, _, key):
            return .usageFailed(.unexpectedReply, asked: at(asked), generation: like(generation), now: now, key: key)
        case let .lookupAnswer(_, key, asked, _, expected, _, _, _):
            return .lookupAnswer(email: nil, key: key, asked: at(asked), generation: current, expected: expected, now: now)
        case let .planLooked(_, key, asked, generation, _):
            return .planLooked(nil, key: key, asked: at(asked), generation: like(generation), now: now)
        case .signInRead:
            // the current generation: a sign-in that could not be read, as a failed Keychain read is (looked for again after
            // signInRetry)
            return .signInRead(.unreadable, generation: current, now: now)
        case let .renewEnded(note, _):
            return .renewEnded(note: note, generation: old)
        default:
            return nil
        }
    }

    /// The time an event carries, when it carries one.
    private static func now(of e: Event) -> Date? {
        switch e {
        case let .tick(now, _, _), let .folderLooked(_, _, now), let .relinked(_, now), let .folderMoved(now), let .signInRead(_, _, now),
             let .signInRecordChanged(now, _), let .usageAnswer(_, _, _, _, now), let .usageFailed(_, _, _, now, _),
             let .lookupAnswer(_, _, _, _, _, now, _, _), let .accountFound(_, _, _, now, _, _), let .lookupFailed(now),
             let .planLooked(_, _, _, _, now), let .numbers(_, now):
            return now
        default: return nil
        }
    }

    // MARK: what the app asks of the state (the library's answers)

    /// The profile is linked to no account, or the folder is signed in to the profile's own: the account is the profile's. (Else
    /// the folder is signed in to another account: its numbers show, labelled with it, but no alerts go out about them in this
    /// profile's name and no renewal runs.)
    var onOtherAccount: Bool { view.onOtherAccount }

    /// A renewal may run in the folder as it is now (`folderNow`: the account its record names now): a profile linked to no
    /// account, or one signed in to the profile's own. Never another account's sign-in renewed in its name.
    func renewsIn(folderNow: Seat?) -> Bool {
        struct Ask: Encodable { var reader: JSONValue, folder: SeatIn? }
        struct Answer: Decodable { var renewsIn: Bool }
        return ask("reader.renews_in", as: Answer.self) { Ask(reader: $0, folder: folderNow.map(SeatIn.init)) }?.renewsIn ?? false
    }

    /// An automatic renewal may run now: Renew on, none under way, the folder not on another account as last seen nor now,
    /// and the last attempt a renewal spacing ago or more.
    func mayRenewByItself(autoRenew: Bool, folderNow: Seat?, lastAttempt: Date?, now: Date) -> Bool {
        struct Ask: Encodable { var reader: JSONValue, autoRenew: Bool, folder: SeatIn?, lastAttempt: Date?, now: Date }
        struct Answer: Decodable { var mayRenewByItself: Bool }
        return ask("reader.may_renew_by_itself", as: Answer.self) {
            Ask(reader: $0, autoRenew: autoRenew, folder: folderNow.map(SeatIn.init), lastAttempt: lastAttempt, now: now)
        }?.mayRenewByItself ?? false
    }

    /// The folder's record may be watched for a sign-in: nothing under way, and the last read found none (or one in an
    /// unknown form).
    var watchesSignIn: Bool { view.watchesSignIn }

    /// When to read again for the numbers kept: 2 s after the first full limit resets, or nil.
    func resetReadAt(now: Date) -> Date? { snapshot.flatMap { Self.look($0, now) }?.resetReadAt }

    /// One question about the reader as it is; nil when there is none, or the library refused it.
    private func ask<Q: Encodable, A: Decodable>(_ operation: String, as type: A.Type, _ question: (JSONValue) -> Q) -> A? {
        guard let reader = snapshot else { return nil }
        return usageAnswer(operation) { try UsageRules.eval(operation, question(reader), as: type) }
    }

    // MARK: the library's words

    private static func failure(_ f: Failure) -> ReadFailure {
        switch f {
        case .signInRejected: return .signInRejected
        case .rateLimited: return .busy
        case .signInGone: return .signInGone
        case .http(let code): return .http(code)
        case .network(let why): return .network(why)
        case .unexpectedReply: return .unexpectedReply
        case .noLimits: return .noLimits
        }
    }

    private static func kept(_ r: SignInRead) -> KeptSignIn {
        switch r {
        case let .token(key, expiresAt, plan): return .signedIn(key: key, expiresAt: expiresAt, plan: plan)
        case .notFound: return .notFound
        case .denied: return .denied
        case .unreadable: return .unreadable
        }
    }
    private static func signIn(_ k: KeptSignIn) -> SignInRead {
        switch k {
        case let .signedIn(key, expiresAt, plan): return .token(key: key, expiresAt: expiresAt, plan: plan)
        case .notFound: return .notFound
        case .denied: return .denied
        case .unreadable: return .unreadable
        }
    }

    /// An event as the library takes it.
    private enum Wire: Encodable {
        case event(ReaderEvent)
        /// A usage answer or failure whose sign-in isn't said: the one the read under way was asked with.
        case unkeyed(usage: DirectReading?, failure: ReadFailure?, asked: Date, generation: Int, now: Date)

        private enum Key: String, CodingKey { case event, usage, failure, asked, generation, now }
        func encode(to encoder: Encoder) throws {
            switch self {
            case .event(let e): try e.encode(to: encoder)
            case let .unkeyed(usage, failure, asked, generation, now):
                var c = encoder.container(keyedBy: Key.self)
                try c.encode(failure == nil ? "usageAnswer" : "usageFailed", forKey: .event)
                try c.encodeIfPresent(usage, forKey: .usage); try c.encodeIfPresent(failure, forKey: .failure)
                try c.encode(asked, forKey: .asked); try c.encode(generation, forKey: .generation); try c.encode(now, forKey: .now)
            }
        }
    }

    private static func wire(_ e: Event) -> Wire {
        func request(_ key: String, _ generation: Int, _ asked: Date) -> ReaderRequest { ReaderRequest(key: key, generation: generation, asked: asked) }
        switch e {
        case let .tick(now, line, folderThere): return .event(.tick(now: now, statusLine: line?.direct, folderThere: folderThere))
        case let .folderLooked(changed, seen, now): return .event(.folderLooked(changed: changed, seen: seen, now: now))
        case let .profile(linked, poll): return .event(.profile(linked: linked, poll: poll))
        case let .relinked(folderMoved, now): return .event(.relinked(folderMoved: folderMoved, now: now))
        case let .folderMoved(now): return .event(.folderMoved(now: now))
        case .readNow: return .event(.readNow)
        case .refreshRequested: return .event(.refreshRequested)
        case let .adopt(usage, email, owner, plan, note, ownerAccount, ownerOrganization):
            return .event(.adopt(usage.direct, loginEmail: email, owner: owner, plan: plan, renewNote: note, ownerAccount: ownerAccount, ownerOrganization: ownerOrganization))
        case let .signInRead(read, generation, now): return .event(.signInRead(kept(read), generation: generation, now: now))
        case let .signInRecordChanged(now, floor): return .event(.signInRecordChanged(now: now, floor: floor))
        case let .usageAnswer(usage, key, asked, generation, now):
            guard let key else { return .unkeyed(usage: usage?.direct, failure: nil, asked: asked, generation: generation, now: now) }
            return .event(.usageAnswer(usage?.direct, request(key, generation, asked), now: now))
        case let .usageFailed(f, asked, generation, now, key):
            guard let key else { return .unkeyed(usage: nil, failure: failure(f), asked: asked, generation: generation, now: now) }
            return .event(.usageFailed(failure(f), request(key, generation, asked), now: now))
        case let .lookupAnswer(email, key, asked, generation, expected, now, account, organization):
            return .event(.lookupAnswer(email: email, request(key, generation, asked), expected: expected, now: now, account: account, organization: organization))
        case let .accountFound(email, key, expected, now, account, organization):
            return .event(.accountFound(email: email, key: key, expected: expected, now: now, account: account, organization: organization))
        case let .lookupFailed(now): return .event(.lookupFailed(now: now))
        case let .planLooked(facts, key, asked, generation, now): return .event(.planLooked(facts?.direct, request(key, generation, asked), now: now))
        case let .adoptNoPlan(since): return .event(.adoptNoPlan(since: since))
        case let .numbers(usage, now): return .event(.numbers(usage.direct, now: now))
        case let .renewRefused(note): return .event(.renewRefused(note: note))
        case let .renewStarted(note): return .event(.renewStarted(note: note))
        case let .renewEnded(note, generation): return .event(.renewEnded(note: note, generation: generation))
        case .written: return .event(.written)
        case .stop: return .event(.stop)
        }
    }

    /// The library's action in the app's words; nil for one this build does not know (a newer library's).
    private static func action(_ a: ReaderAction) -> Action? {
        func request(_ r: ReaderRequest) -> Request { Request(key: r.key, generation: r.generation, asked: r.asked) }
        switch a {
        case .readSignIn(let generation): return .readSignIn(generation: generation)
        case .keepSignIn: return .keepSignIn
        case .forgetSignIn: return .forgetSignIn
        case .lookUp(let r): return .lookUp(request(r))
        case .fetchUsage(let r): return .fetchUsage(request(r))
        case .lookUpPlan(let r): return .lookUpPlan(request(r))
        case .noPlanBegan(let since): return .noPlanBegan(since: since)
        case .planBack: return .planBack
        case .askThroughClaude(let r): return .askThroughClaude(request(r))
        case .considerRenew: return .considerRenew
        case let .numbersTaken(u, before, now): return .numbersTaken(Usage(u), creditsBefore: before.map(Credits.init), now: now)
        case .planResetRead(let at): return .planResetRead(at)
        case .startedOver: return .startedOver
        case .lookAfresh: return .lookAfresh
        case .signInNotThereYet: return .signInNotThereYet
        case .recordChanged: return .recordChanged
        case .save: return .save
        case .tick: return .tick
        case .other: return nil
        }
    }

    /// What the reader shows: the library's view in the app's types.
    private struct State {
        var usage: Usage?
        var creditsAt: Date?
        /// (as it is with no reader at all)
        var state = FetchState.failed("the usage library made no reader")
        var plan: String?
        var numbersOwner: String?, numbersAccount: String?, numbersOrganization: String?, numbersKey: String?
        var held: Held?
        var unconfirmed = false
        var noPlanSince: Date?
        var nextFetch = Date.distantPast
        var inFlight = false, failing = true, stopped = false, renewing = false
        var generation = 0
        var renewNote: String?
        var onOtherAccount = false, watchesSignIn = false
        // the sign-in it keeps (never its token)
        var loginEmail: String?
        var kept: SignInRead?
        var loginRejected = false, rewriteDue = false
        var lastLoginRead = Date.distantPast

        init() {}
        init(_ v: ReaderView) {
            usage = v.usage.map(Usage.init); creditsAt = v.creditsAt
            switch v.stateKind {
            case .ok: state = .ok
            case .noLogin: state = .noLogin
            case .expired: state = .expired
            case .denied: state = .denied
            case .unreadable: state = .unreadable
            case .rateLimited: state = .rateLimited
            case .noPlan: state = .noPlan
            case .failed: state = .failed(v.failureReason ?? "")
            case .idle, .other: state = .idle
            }
            plan = v.plan
            numbersOwner = v.numbersOwner; numbersAccount = v.numbersAccount; numbersOrganization = v.numbersOrganization; numbersKey = v.numbersKey
            held = v.held.map { Held(usage: Usage($0.usage), key: $0.key) }
            unconfirmed = v.unconfirmed; noPlanSince = v.noPlanSince
            nextFetch = v.nextFetch ?? .distantPast
            inFlight = v.inFlight; failing = v.failing; stopped = v.stopped; renewing = v.renewing
            generation = v.generation; renewNote = v.renewNote
            onOtherAccount = v.onOtherAccount; watchesSignIn = v.watchesSignIn
            loginEmail = v.loginEmail; kept = v.kept.map(ReaderMachine.signIn)
            loginRejected = v.loginRejected; rewriteDue = v.rewriteDue
            lastLoginRead = v.lastLoginRead ?? .distantPast
        }
    }
}

#if CL_AUDIT_CHECKS
// MARK: - What only the checks look at

/// The reader's inner fields, as the library's `reader.inspect` answers them (for tests and diagnostics: the app never asks). A time
/// the library does not know (never, or none planned) is `.distantPast` here.
extension ReaderMachine {
    /// How a sign-in or a reading's account relates to the account the profile is linked to.
    enum Belongs: Equatable {
        /// The profile is linked to no account (or none is expected): nothing to compare.
        case notLinked
        /// What was read names no account.
        case unknown
        case same
        case other
    }

    /// What names an account: a seat (the folder's record), or an address (the account lookup, the folder's address).
    enum Clue: Equatable {
        case seat(Seat?)
        case address(String?)
    }

    /// (`reader.inspect`'s own names; a member it hasn't is nil)
    private struct Inside: Decodable {
        /// A failure as a snapshot writes it: a word, or {"http": 500} and {"network": "…"}.
        struct Failed: Decodable {
            var failure: Failure?
            private struct Told: Decodable { var http: Int?, network: String? }
            init(from decoder: Decoder) throws {
                if let word = try? decoder.singleValueContainer().decode(String.self) {
                    switch word {
                    case "signInRejected": failure = .signInRejected
                    case "rateLimited": failure = .rateLimited
                    case "signInGone": failure = .signInGone
                    case "unexpectedReply": failure = .unexpectedReply
                    case "noLimits": failure = .noLimits
                    default: failure = nil
                    }
                } else {
                    let t = try Told(from: decoder)
                    failure = t.http.map(Failure.http) ?? t.network.map(Failure.network)
                }
            }
        }
        var timing: ReaderTiming?
        var linked: SeatIn?, seen: SeatIn?
        var loginAccount: String?, loginOrganization: String?, profileFor: String?
        var heldReads: Int?
        var ownerByKey: [String: String]?, accountByKey: [String: String]?, organizationByKey: [String: String]?
        var lookupFails: Int?
        var nextLookup: Date?
        var planFacts: AgentUsageDirect.PlanFacts?
        var planKey: String?
        var planCheckedAt: Date?
        var claudeNoLimitsKey: String?
        var nextPlanCheck: Date?, expiredLineAt: Date?
        var forceLoginRead: Bool?
        var backoff: TimeInterval?
        var askedKey: String?
        var fallingBackFrom: Failed?
        var lastAsked: Date?, signInChangedAt: Date?
        var signInRetries: Int?
    }

    private var inside: Inside? {
        struct Ask: Encodable { var reader: JSONValue }
        return ask("reader.inspect", as: Inside.self) { Ask(reader: $0) }
    }

    /// The account the profile is linked to.
    var linked: Seat? { inside?.linked?.seat }
    /// Whether the library refuses this event as it is (asked of a copy: this reader is left alone). The checks of what stands for
    /// a refused answer ask this first, so none of them can pass without a refusal.
    func refuses(_ event: Event) -> Bool {
        var copy = self
        return copy.give(event) == nil
    }

    /// The reader's intervals in effect.
    var timing: Timing {
        let t = inside?.timing
        var out = Timing(poll: t?.poll ?? 0, endpointSource: t?.endpointSource ?? "")
        out.signInRetry = t?.signInRetry
        return out
    }
    /// The last account the folder's record named (the sign-in watch).
    var seen: Seat? { inside?.seen?.seat }
    var loginAccount: String? { inside?.loginAccount }
    var loginOrganization: String? { inside?.loginOrganization }
    var profileFor: String? { inside?.profileFor }
    var heldReads: Int { inside?.heldReads ?? 0 }
    var ownerByKey: [String: String] { inside?.ownerByKey ?? [:] }
    var accountByKey: [String: String] { inside?.accountByKey ?? [:] }
    var organizationByKey: [String: String] { inside?.organizationByKey ?? [:] }
    var lookupFails: Int { inside?.lookupFails ?? 0 }
    var nextLookup: Date { inside?.nextLookup ?? .distantPast }
    var planFacts: PlanFacts? { inside?.planFacts.map { PlanFacts($0) } }
    var planKey: String? { inside?.planKey }
    var planCheckedAt: Date { inside?.planCheckedAt ?? .distantPast }
    var claudeNoLimitsKey: String? { inside?.claudeNoLimitsKey }
    var nextPlanCheck: Date { inside?.nextPlanCheck ?? .distantPast }
    var expiredLineAt: Date { inside?.expiredLineAt ?? .distantPast }
    var forceLoginRead: Bool { inside?.forceLoginRead ?? false }
    var backoff: TimeInterval { inside?.backoff ?? 0 }
    var askedKey: String? { inside?.askedKey }
    var fallingBackFrom: Failure? { inside?.fallingBackFrom?.failure }
    var lastAsked: Date { inside?.lastAsked ?? .distantPast }
    var signInChangedAt: Date? { inside?.signInChangedAt }
    var signInRetries: Int { inside?.signInRetries ?? 0 }

    /// The kept sign-in is to be read again at `now`: the rule the library's own tick applies (`reader.needs_sign_in_read`).
    func needsSignInRead(now: Date) -> Bool {
        struct Answer: Decodable { var needsSignInRead: Bool }
        return ask("reader.needs_sign_in_read", as: Answer.self) { Look(reader: $0, now: now) }?.needsSignInRead ?? false
    }

    /// The one "is it another account" rule: what a clue names, against the profile's account (the linked seat, by the one
    /// owner rule), or against an expected address (any case). The library's rule (`reader.belongs`).
    func belongs(_ clue: Clue, expected: String? = nil) -> Belongs {
        /// (a member is there though it is null: which one is there says what is asked)
        enum Asked: Encodable {
            case seat(SeatIn?), address(String?, expected: String?)
            private enum Key: String, CodingKey { case seat, address, expected }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: Key.self)
                switch self {
                case .seat(let s): try c.encode(s, forKey: .seat)
                case let .address(a, expected): try c.encode(a, forKey: .address); try c.encode(expected, forKey: .expected)
                }
            }
        }
        struct Ask: Encodable { var linked: SeatIn?, clue: Asked }
        let asked: Asked
        switch clue {
        case .seat(let s): asked = .seat(s.map(SeatIn.init))
        case .address(let a): asked = .address(a, expected: expected)
        }
        let word = usageAnswer("reader.belongs") { try UsageRules.eval("reader.belongs", Ask(linked: linked.map(SeatIn.init), clue: asked), as: String.self) }
        switch word {
        case "notLinked"?: return .notLinked
        case "same"?: return .same
        case "other"?: return .other
        default: return .unknown
        }
    }
}
#endif
