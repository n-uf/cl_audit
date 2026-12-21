// The reader (cl_audit's; it came from cl_kit's ProfileCore): one profile's reading of its usage as a state machine. Events in (a tick, a refresh asked
// for, the folder's sign-in looked at, a sign-in read, the usage endpoint's answer or failure, the account lookup's
// answer, a renewal's start and end), actions out (read the sign-in, keep or drop it, look its account up, fetch the usage,
// consider a renewal, numbers taken, plan the read at a reset, save the record, tick again). No clock, no sign-in store, no
// network and no files: `now` comes with every event, and the token never comes in (a sign-in read is known by its key, a short
// hash the app makes). The app keeps the timers, does the reading, and performs the actions in the order given.
//
// The rules (when the sign-in is read again, whose numbers they are, the held reading, asking Claude Code after a failed direct
// read, the busy backoff, no plan, the read at a limit's reset, the account lookup's retries) are the agent-usage library's
// (https://github.com/n-uf/agent-usage, claude::reader; its README and docs/design.md state them). This file is the Swift end of
// that state machine: the same `ReaderMachine`, `Event`, `Action`, `Failure`, `Request`, `Timing` and `State` the app and its checks
// always used, converted to the library's JSON and back (UsageCore.swift has the conversions of the readings), and the machine's
// state read through the library's view (`au_reader_view`: what a host shows of the reader, which is all the app asks of it). It is a
// value like before: a copy is its own machine (the library's reader is made again from its snapshot, kept as opaque text, when two
// Swift values share one and one of them moves on). Every question the app asks, `mayRenewByItself`, `renewsIn`, `belongs`,
// `watchesSignIn`, `onOtherAccount`, `resetReadAt`, is the library's answer. What the view lacks (five facts the app asks of the
// sign-in, and the reader's inner workings the check programs look at) is read out of the library's snapshot (`Inside`).

import AgentUsage
import Foundation
import ProfileCore

struct ReaderMachine: Equatable {
    /// The reader's intervals: the library's values by default; `poll` is the profile's read interval. The defaults are the
    /// library's own (read from a reader, never written here), so a change there is the app's with the next vendored tag.
    struct Timing: Equatable {
        var poll: TimeInterval
        /// No sign-in yet, or one in an unknown form: looked for again this often.
        var signInRetry: TimeInterval
        /// A rejected or expired sign-in is read again at most this often.
        var keptSignInRetry: TimeInterval
        /// A token that expires within this is read again.
        var expiresSoon: TimeInterval
        /// A full limit past its reset is read again at most this often.
        var resetRereadFloor: TimeInterval
        /// The endpoint busy: the backoff starts here, doubles, and stops at the cap.
        var backoffFloor: TimeInterval
        var backoffCap: TimeInterval
        /// The endpoint busy: the whole wait to the next try (the interval plus the backoff) is at most this; a longer
        /// interval of the profile's own is kept.
        var busyWaitCap: TimeInterval
        /// The account lookup failing: tried again after this, doubled each time, at most the cap.
        var lookupRetry: TimeInterval
        var lookupCap: TimeInterval
        /// An account with no plan isn't read for numbers: its profile is looked at this often (and right after a sign-in
        /// change), and a plan seen again reads at once.
        var noPlanRecheck: TimeInterval
        /// A profile look that failed while there is no plan is tried again after this.
        var noPlanRetry: TimeInterval
        /// The profile is looked at again for a failed read Claude Code had no limits for at most this often.
        var planCheckFloor: TimeInterval
        /// Right after the folder signed in to another account, the store can still hold the old sign-in: within this
        /// window, a sign-in whose account isn't the folder's is read again, at most `newSignInRetries` times, `newSignInStep`
        /// more seconds apart each time.
        var newSignInWindow: TimeInterval
        var newSignInRetries: Int
        var newSignInStep: TimeInterval
        /// At most one automatic renewal per this long.
        var renewSpacing: TimeInterval
        /// How the app names the usage endpoint as a source (its numbers carry no credits of their own when it gave none).
        var endpointSource: String

        init(poll: TimeInterval, endpointSource: String) {
            self = Self.libraryDefaults
            self.poll = poll; self.endpointSource = endpointSource
        }

        private static let seconds: [(String, WritableKeyPath<Timing, TimeInterval>)] = [
            ("poll", \.poll), ("signInRetry", \.signInRetry), ("keptSignInRetry", \.keptSignInRetry), ("expiresSoon", \.expiresSoon),
            ("resetRereadFloor", \.resetRereadFloor), ("backoffFloor", \.backoffFloor), ("backoffCap", \.backoffCap),
            ("busyWaitCap", \.busyWaitCap), ("lookupRetry", \.lookupRetry), ("lookupCap", \.lookupCap), ("noPlanRecheck", \.noPlanRecheck),
            ("noPlanRetry", \.noPlanRetry), ("planCheckFloor", \.planCheckFloor), ("newSignInWindow", \.newSignInWindow),
            ("newSignInStep", \.newSignInStep), ("renewSpacing", \.renewSpacing),
        ]

        /// From the library's own form of its intervals.
        fileprivate init(library o: [String: Any]) {
            poll = 0; signInRetry = 0; keptSignInRetry = 0; expiresSoon = 0; resetRereadFloor = 0; backoffFloor = 0; backoffCap = 0
            busyWaitCap = 0; lookupRetry = 0; lookupCap = 0; noPlanRecheck = 0; noPlanRetry = 0; planCheckFloor = 0; newSignInWindow = 0
            newSignInRetries = UsageCore.int(o["newSignInRetries"]) ?? 0; newSignInStep = 0; renewSpacing = 0
            endpointSource = o["endpointSource"] as? String ?? ""
            for (key, path) in Self.seconds { self[keyPath: path] = UsageCore.double(o[key]) ?? 0 }
        }

        /// The library's form of these intervals (what its snapshot carries as `timing`).
        fileprivate var wire: [String: Any] {
            var o: [String: Any] = ["newSignInRetries": newSignInRetries, "endpointSource": endpointSource]
            for (key, path) in Self.seconds { o[key] = UsageCore.n(self[keyPath: path]) }
            return o
        }

        /// The library's values, asked of a reader once.
        private static let libraryDefaults: Timing = {
            let core = Core(config: ["firstFetch": 0, "pollSeconds": 300, "endpointSource": "endpoint"])
            return Timing(library: (UsageCore.object(core.snapshot()) ?? [:])["timing"] as? [String: Any] ?? [:])
        }()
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

    // MARK: the library's reader

    /// One reader of the library (`AuReader`), freed with its last owner. Calls on one are serialised by the library.
    private final class Core {
        let handle: OpaquePointer

        /// A new reader (`au_reader_new`): `firstFetch`, `pollSeconds`, `linked`, `endpointSource`.
        init(config: [String: Any]) {
            guard let text = UsageCore.json(config), let h = Self.make(text, restoring: false) else { fatalError("agent-usage: no reader for \(config)") }
            handle = h
        }

        /// A reader from a snapshot (`au_reader_restore`).
        init(restoring snapshot: String) {
            guard let h = Self.make(snapshot, restoring: true) else { fatalError("agent-usage: a reader's own snapshot was refused") }
            handle = h
        }

        deinit { au_reader_free(handle) }

        private static func make(_ text: String, restoring: Bool) -> OpaquePointer? {
            var failure: UnsafeMutablePointer<CChar>?
            let h = restoring ? au_reader_restore(text, &failure) : au_reader_new(text, &failure)
            if let failure { UsageCore.report(String(cString: failure)); au_free(failure) }
            return h
        }

        /// The reader's whole state as JSON text.
        func snapshot() -> String {
            guard let raw = au_reader_snapshot(handle) else { return "{}" }
            defer { au_free(raw) }
            return String(cString: raw)
        }

        /// What a host shows of the reader at `now` (`au_reader_view`).
        func view(now: Date) -> [String: Any] {
            guard let raw = au_reader_view(handle, now.timeIntervalSince1970) else { return [:] }
            defer { au_free(raw) }
            return UsageCore.object(String(cString: raw)) ?? [:]
        }

        /// One event (JSON) in; the library's answer (`actions`, or an `error`) out.
        func handle(_ event: String) -> [String: Any]? {
            guard let raw = au_reader_handle(handle, event) else { return nil }
            defer { au_free(raw) }
            return UsageCore.object(String(cString: raw))
        }
    }

    private var core: Core
    /// The reader's state as the library keeps it (its snapshot), opaque: what `==` compares and what a copy is made from.
    private var snapshot: String
    /// What the reader shows (the library's view), taken at the last event's time.
    private var view: State
    /// The time of the last event: the view's times are judged against it.
    private var viewAt: Date
    /// The rest of the reader's state, from its snapshot (see `Inside`).
    private var inside: Inside

    init(timing: Timing, linked: Seat?, firstFetch: Date) {
        var core = Core(config: ["firstFetch": UsageCore.t(firstFetch), "pollSeconds": UsageCore.n(timing.poll), "linked": UsageCore.seat(linked),
                                 "endpointSource": timing.endpointSource])
        var snapshot = core.snapshot()
        #if CL_AUDIT_CHECKS
        // (the library's reader takes the interval and the source; the checks' other intervals go in through its state)
        if Timing(poll: timing.poll, endpointSource: timing.endpointSource) != timing, var o = UsageCore.object(snapshot) {
            o["timing"] = timing.wire
            if let patched = UsageCore.json(o) { core = Core(restoring: patched); snapshot = core.snapshot() }
        }
        #endif
        self.core = core; self.snapshot = snapshot
        viewAt = firstFetch
        view = State(core.view(now: firstFetch))
        inside = Inside(UsageCore.object(snapshot) ?? [:])
    }

    static func == (a: ReaderMachine, b: ReaderMachine) -> Bool { a.snapshot == b.snapshot }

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

    // MARK: events

    /// One event in; the actions to perform, in order. An event the library refuses (a bad input of ours: said on stderr) changes
    /// nothing and has no actions.
    mutating func handle(_ event: Event) -> [Action] {
        guard let text = UsageCore.json(Self.wire(event)) else { return [] }
        if !isKnownUniquelyReferenced(&core) { core = Core(restoring: snapshot) }       // (a copy of this value is its own reader)
        guard let answer = core.handle(text) else { return [] }
        if let why = answer["error"] as? String { UsageCore.report("reader: \(why)"); return [] }
        snapshot = core.snapshot()
        if let now = Self.now(of: event) { viewAt = now }
        view = State(core.view(now: viewAt))
        inside = Inside(UsageCore.object(snapshot) ?? [:])
        return ((answer["actions"] as? [[String: Any]]) ?? []).compactMap(Self.action)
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

    /// The one "is it another account" rule: what a clue names, against the profile's account (the linked seat, by the one
    /// owner rule), or against an expected address (any case). The library's rule (`reader.belongs`).
    func belongs(_ clue: Clue, expected: String? = nil) -> Belongs {
        let c: [String: Any]
        switch clue {
        case .seat(let s): c = ["seat": UsageCore.seat(s)]
        case .address(let a): c = ["address": UsageCore.s(a), "expected": UsageCore.s(expected)]
        }
        switch UsageCore.word("reader.belongs", ["linked": UsageCore.seat(linked), "clue": c]) {
        case "notLinked": return .notLinked
        case "same": return .same
        case "other": return .other
        default: return .unknown
        }
    }

    /// A renewal may run in the folder as it is now (`folderNow`: the account its record names now): a profile linked to no
    /// account, or one signed in to the profile's own. Never another account's sign-in renewed in its name.
    func renewsIn(folderNow: Seat?) -> Bool {
        UsageCore.eval("reader.renews_in", ["reader": UsageCore.object(snapshot) ?? [:], "folder": UsageCore.seat(folderNow)])?["renewsIn"] as? Bool ?? false
    }

    /// An automatic renewal may run now: Renew on, none under way, the folder not on another account as last seen nor now,
    /// and the last attempt a renewal spacing ago or more.
    func mayRenewByItself(autoRenew: Bool, folderNow: Seat?, lastAttempt: Date?, now: Date) -> Bool {
        UsageCore.eval("reader.may_renew_by_itself", ["reader": UsageCore.object(snapshot) ?? [:], "autoRenew": autoRenew,
                                                      "folder": UsageCore.seat(folderNow), "lastAttempt": UsageCore.t(lastAttempt),
                                                      "now": UsageCore.t(now)])?["mayRenewByItself"] as? Bool ?? false
    }

    /// The folder's record may be watched for a sign-in: nothing under way, and the last read found none (or one in an
    /// unknown form).
    var watchesSignIn: Bool { view.watchesSignIn }

    /// When to read again for the numbers kept: 2 s after the first full limit resets, or nil.
    func resetReadAt(now: Date) -> Date? { UsageCore.date(core.view(now: now)["resetReadAt"]) }

    // MARK: the library's JSON

    private static func failureWire(_ f: Failure) -> Any {
        switch f {
        case .signInRejected: return "signInRejected"
        case .rateLimited: return "rateLimited"
        case .signInGone: return "signInGone"
        case .http(let code): return ["http": code]
        case .network(let why): return ["network": why]
        case .unexpectedReply: return "unexpectedReply"
        case .noLimits: return "noLimits"
        }
    }

    private static func failureOf(_ v: Any?) -> Failure? {
        if let w = v as? String {
            switch w {
            case "signInRejected": return .signInRejected
            case "rateLimited": return .rateLimited
            case "signInGone": return .signInGone
            case "unexpectedReply": return .unexpectedReply
            case "noLimits": return .noLimits
            default: return nil
            }
        }
        guard let o = v as? [String: Any] else { return nil }
        if let code = UsageCore.int(o["http"]) { return .http(code) }
        if let why = o["network"] as? String { return .network(why) }
        return nil
    }

    private static func signInWire(_ r: SignInRead) -> Any {
        switch r {
        case let .token(key, expiresAt, plan): return ["kind": "token", "key": key, "expiresAt": UsageCore.t(expiresAt), "plan": UsageCore.s(plan)] as [String: Any]
        case .notFound: return ["kind": "notFound"]
        case .denied: return ["kind": "denied"]
        case .unreadable: return ["kind": "unreadable"]
        }
    }

    private static func signInOf(_ v: Any?) -> SignInRead? {
        guard let o = v as? [String: Any] else { return nil }
        switch o["kind"] as? String {
        case "token": return (o["key"] as? String).map { .token(key: $0, expiresAt: UsageCore.date(o["expiresAt"]), plan: o["plan"] as? String) }
        case "notFound": return .notFound
        case "denied": return .denied
        case "unreadable": return .unreadable
        default: return nil
        }
    }

    /// An event in the library's JSON: its name under `event`, its fields in camelCase, times in seconds since 1970.
    private static func wire(_ e: Event) -> [String: Any] {
        let t = UsageCore.t, s = UsageCore.s
        switch e {
        case let .tick(now, line, folderThere):
            return ["event": "tick", "now": t(now), "statusLine": UsageCore.usage(line), "folderThere": folderThere]
        case let .folderLooked(changed, seen, now):
            return ["event": "folderLooked", "changed": changed, "seen": UsageCore.seat(seen), "now": t(now)]
        case let .profile(linked, poll):
            return ["event": "profile", "linked": UsageCore.seat(linked), "poll": UsageCore.n(poll)]
        case let .relinked(folderMoved, now):
            return ["event": "relinked", "folderMoved": folderMoved, "now": t(now)]
        case let .folderMoved(now):
            return ["event": "folderMoved", "now": t(now)]
        case .readNow:
            return ["event": "readNow"]
        case .refreshRequested:
            return ["event": "refreshRequested"]
        case let .adopt(usage, email, owner, plan, note, ownerAccount, ownerOrganization):
            return ["event": "adopt", "usage": UsageCore.usage(usage), "loginEmail": s(email), "owner": s(owner), "plan": s(plan),
                    "renewNote": s(note), "ownerAccount": s(ownerAccount), "ownerOrganization": s(ownerOrganization)]
        case let .signInRead(read, generation, now):
            return ["event": "signInRead", "read": signInWire(read), "generation": generation, "now": t(now)]
        case let .signInRecordChanged(now, floor):
            return ["event": "signInRecordChanged", "now": t(now), "floor": UsageCore.n(floor)]
        case let .usageAnswer(usage, key, asked, generation, now):
            return ["event": "usageAnswer", "usage": UsageCore.usage(usage), "key": s(key), "asked": t(asked), "generation": generation, "now": t(now)]
        case let .usageFailed(failure, asked, generation, now, key):
            return ["event": "usageFailed", "failure": failureWire(failure), "asked": t(asked), "generation": generation, "now": t(now), "key": s(key)]
        case let .lookupAnswer(email, key, asked, generation, expected, now, account, organization):
            return ["event": "lookupAnswer", "email": s(email), "key": key, "asked": t(asked), "generation": generation, "expected": s(expected),
                    "now": t(now), "account": s(account), "organization": s(organization)]
        case let .accountFound(email, key, expected, now, account, organization):
            return ["event": "accountFound", "email": email, "key": key, "expected": s(expected), "now": t(now), "account": s(account),
                    "organization": s(organization)]
        case let .lookupFailed(now):
            return ["event": "lookupFailed", "now": t(now)]
        case let .planLooked(facts, key, asked, generation, now):
            return ["event": "planLooked", "facts": UsageCore.facts(facts), "key": key, "asked": t(asked), "generation": generation, "now": t(now)]
        case let .adoptNoPlan(since):
            return ["event": "adoptNoPlan", "since": t(since)]
        case let .numbers(usage, now):
            return ["event": "numbers", "usage": UsageCore.usage(usage), "now": t(now)]
        case let .renewRefused(note):
            return ["event": "renewRefused", "note": note]
        case let .renewStarted(note):
            return ["event": "renewStarted", "note": note]
        case let .renewEnded(note, generation):
            return ["event": "renewEnded", "note": note, "generation": generation]
        case .written:
            return ["event": "written"]
        case .stop:
            return ["event": "stop"]
        }
    }

    private static func request(_ o: [String: Any]) -> Request? {
        guard let key = o["key"] as? String, let gen = UsageCore.int(o["generation"]), let asked = UsageCore.date(o["asked"]) else { return nil }
        return Request(key: key, generation: gen, asked: asked)
    }

    /// An action from the library's JSON; nil for one this build does not know (a newer library's).
    private static func action(_ o: [String: Any]) -> Action? {
        switch o["action"] as? String {
        case "readSignIn": return UsageCore.int(o["generation"]).map { .readSignIn(generation: $0) }
        case "keepSignIn": return .keepSignIn
        case "forgetSignIn": return .forgetSignIn
        case "lookUp": return request(o).map { .lookUp($0) }
        case "fetchUsage": return request(o).map { .fetchUsage($0) }
        case "lookUpPlan": return request(o).map { .lookUpPlan($0) }
        case "noPlanBegan": return UsageCore.date(o["since"]).map { .noPlanBegan(since: $0) }
        case "planBack": return .planBack
        case "askThroughClaude": return request(o).map { .askThroughClaude($0) }
        case "considerRenew": return .considerRenew
        case "numbersTaken":
            guard let u = UsageCore.usage(state: o["usage"] as? [String: Any]), let now = UsageCore.date(o["now"]) else { return nil }
            return .numbersTaken(u, creditsBefore: UsageCore.credits(state: o["creditsBefore"] as? [String: Any]), now: now)
        case "planResetRead": return .planResetRead(UsageCore.date(o["at"]))
        case "startedOver": return .startedOver
        case "lookAfresh": return .lookAfresh
        case "signInNotThereYet": return .signInNotThereYet
        case "recordChanged": return .recordChanged
        case "save": return .save
        case "tick": return .tick
        default: return nil
        }
    }

    /// What the reader shows: the library's view (`au_reader_view`), documented in its header.
    private struct State {
        var usage: Usage?
        var creditsAt: Date?
        var state: FetchState
        var plan: String?
        var numbersOwner: String?, numbersAccount: String?, numbersOrganization: String?, numbersKey: String?
        var held: Held?
        var unconfirmed: Bool
        var noPlanSince: Date?
        var nextFetch: Date
        var inFlight: Bool, failing: Bool, stopped: Bool, renewing: Bool
        var generation: Int
        var renewNote: String?
        var onOtherAccount: Bool, watchesSignIn: Bool

        init(_ o: [String: Any]) {
            usage = UsageCore.usage(state: o["usage"] as? [String: Any])
            creditsAt = UsageCore.date(o["creditsAt"])
            let reason = o["failureReason"] as? String ?? ""
            switch o["stateKind"] as? String {
            case "ok": state = .ok
            case "noLogin": state = .noLogin
            case "expired": state = .expired
            case "denied": state = .denied
            case "unreadable": state = .unreadable
            case "rateLimited": state = .rateLimited
            case "noPlan": state = .noPlan
            case "failed": state = .failed(reason)
            default: state = .idle
            }
            plan = o["plan"] as? String
            numbersOwner = o["numbersOwner"] as? String; numbersAccount = o["numbersAccount"] as? String
            numbersOrganization = o["numbersOrganization"] as? String; numbersKey = o["numbersKey"] as? String
            held = (o["held"] as? [String: Any]).flatMap { h in
                UsageCore.usage(state: h["usage"] as? [String: Any]).flatMap { u in (h["key"] as? String).map { Held(usage: u, key: $0) } }
            }
            unconfirmed = UsageCore.bool(o["unconfirmed"]) ?? false
            noPlanSince = UsageCore.date(o["noPlanSince"])
            nextFetch = UsageCore.date(o["nextFetch"]) ?? .distantPast
            inFlight = UsageCore.bool(o["inFlight"]) ?? false; failing = UsageCore.bool(o["failing"]) ?? false
            stopped = UsageCore.bool(o["stopped"]) ?? false; renewing = UsageCore.bool(o["renewing"]) ?? false
            generation = UsageCore.int(o["generation"]) ?? 0
            renewNote = o["renewNote"] as? String
            onOtherAccount = UsageCore.bool(o["onOtherAccount"]) ?? false; watchesSignIn = UsageCore.bool(o["watchesSignIn"]) ?? false
        }
    }
}

// MARK: - The rest of the state

/// The rest of the reader's state (the schedule's inner workings, the keys' tables, the plan facts, the sign-in kept), read out of the
/// library's snapshot, which the library keeps private. The app asks only five things of it (`loginEmail`, `kept`, `loginRejected`,
/// `lastLoginRead`, `rewriteDue`: the library's view has none of them, a gap in it); the rest is for the check programs
/// (`CL_AUDIT_CHECKS`) alone.
extension ReaderMachine {
    struct Inside {
        var timing: Timing
        var linked: Seat?, seen: Seat?
        var loginEmail: String?, loginAccount: String?, loginOrganization: String?, profileFor: String?
        var heldReads: Int
        var ownerByKey: [String: String], accountByKey: [String: String], organizationByKey: [String: String]
        var lookupFails: Int
        var nextLookup: Date
        var planFacts: PlanFacts?
        var planKey: String?
        var planCheckedAt: Date
        var claudeNoLimitsKey: String?
        var nextPlanCheck: Date
        var kept: SignInRead?
        var lastLoginRead: Date, expiredLineAt: Date
        var loginRejected: Bool, forceLoginRead: Bool
        var backoff: TimeInterval
        var askedKey: String?
        var fallingBackFrom: Failure?
        var lastAsked: Date
        var rewriteDue: Bool
        var signInChangedAt: Date?
        var signInRetries: Int

        init(_ o: [String: Any]) {
            func strings(_ v: Any?) -> [String: String] { (v as? [String: String]) ?? [:] }
            func seat(_ k: String) -> Seat? { UsageCore.seat(o[k] as? [String: Any]) }
            func date(_ k: String) -> Date { UsageCore.date(o[k]) ?? .distantPast }
            timing = Timing(library: o["timing"] as? [String: Any] ?? [:])
            linked = seat("linked"); seen = seat("seen")
            loginEmail = o["loginEmail"] as? String; loginAccount = o["loginAccount"] as? String
            loginOrganization = o["loginOrganization"] as? String; profileFor = o["profileFor"] as? String
            heldReads = UsageCore.int(o["heldReads"]) ?? 0
            ownerByKey = strings(o["ownerByKey"]); accountByKey = strings(o["accountByKey"]); organizationByKey = strings(o["organizationByKey"])
            lookupFails = UsageCore.int(o["lookupFails"]) ?? 0
            nextLookup = date("nextLookup")
            planFacts = UsageCore.facts(state: o["planFacts"] as? [String: Any])
            planKey = o["planKey"] as? String; planCheckedAt = date("planCheckedAt")
            claudeNoLimitsKey = o["claudeNoLimitsKey"] as? String; nextPlanCheck = date("nextPlanCheck")
            kept = ReaderMachine.signInOf(o["kept"])
            lastLoginRead = date("lastLoginRead"); expiredLineAt = date("expiredLineAt")
            loginRejected = UsageCore.bool(o["loginRejected"]) ?? false; forceLoginRead = UsageCore.bool(o["forceLoginRead"]) ?? false
            backoff = UsageCore.double(o["backoff"]) ?? 0
            askedKey = o["askedKey"] as? String; fallingBackFrom = ReaderMachine.failureOf(o["fallingBackFrom"])
            lastAsked = date("lastAsked"); rewriteDue = UsageCore.bool(o["rewriteDue"]) ?? false
            signInChangedAt = UsageCore.date(o["signInChangedAt"])
            signInRetries = UsageCore.int(o["signInRetries"]) ?? 0
        }
    }

    /// The address the account lookup gave for the kept sign-in.
    var loginEmail: String? { inside.loginEmail }
    /// The sign-in kept: its key, when it lapses and its plan; nil with none.
    var kept: SignInRead? { inside.kept }
    /// The kept sign-in was refused (rejected or expired) at the last read.
    var loginRejected: Bool { inside.loginRejected }
    /// When the sign-in was last read.
    var lastLoginRead: Date { inside.lastLoginRead }
    /// The next save writes the record even when nothing changed (a refresh asked for, every read's answer).
    var rewriteDue: Bool { inside.rewriteDue }

    /// The account the profile is linked to.
    var linked: Seat? { inside.linked }

    #if CL_AUDIT_CHECKS
    var timing: Timing { inside.timing }
    /// The last account the folder's record named (the sign-in watch).
    var seen: Seat? { inside.seen }
    var loginAccount: String? { inside.loginAccount }
    var loginOrganization: String? { inside.loginOrganization }
    var profileFor: String? { inside.profileFor }
    var heldReads: Int { inside.heldReads }
    var ownerByKey: [String: String] { inside.ownerByKey }
    var accountByKey: [String: String] { inside.accountByKey }
    var organizationByKey: [String: String] { inside.organizationByKey }
    var lookupFails: Int { inside.lookupFails }
    var nextLookup: Date { inside.nextLookup }
    var planFacts: PlanFacts? { inside.planFacts }
    var planKey: String? { inside.planKey }
    var planCheckedAt: Date { inside.planCheckedAt }
    var claudeNoLimitsKey: String? { inside.claudeNoLimitsKey }
    var nextPlanCheck: Date { inside.nextPlanCheck }
    var expiredLineAt: Date { inside.expiredLineAt }
    var forceLoginRead: Bool { inside.forceLoginRead }
    var backoff: TimeInterval { inside.backoff }
    var askedKey: String? { inside.askedKey }
    var fallingBackFrom: Failure? { inside.fallingBackFrom }
    var lastAsked: Date { inside.lastAsked }
    var signInChangedAt: Date? { inside.signInChangedAt }
    var signInRetries: Int { inside.signInRetries }

    /// The kept sign-in is read again only when needed: none yet, a refresh asked for, or one rejected, expired or about
    /// to (then at most every `keptSignInRetry`; one not found or in an unknown form every `signInRetry`). (The library's
    /// tick decides this itself; the checks ask it as a rule of the state.)
    func needsSignInRead(now: Date) -> Bool {
        var usable = false
        if case let .token(_, expiresAt, _)? = kept {
            usable = !loginRejected && (expiresAt ?? .distantFuture) > now.addingTimeInterval(timing.expiresSoon)
        }
        let wait: TimeInterval = kept == nil ? 0 : (kept?.waits ?? false) ? timing.signInRetry : timing.keptSignInRetry
        return forceLoginRead || (!usable && now.timeIntervalSince(lastLoginRead) >= wait)
    }
    #endif
}
