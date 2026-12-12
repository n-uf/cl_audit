// The reader (cl_audit's; it came from cl_kit's ProfileCore): one profile's reading of its usage as a state machine. Events in (a tick, a refresh asked
// for, the folder's sign-in looked at, a sign-in read, the usage endpoint's answer or failure, the account lookup's
// answer, a renewal's start and end), actions out (read the sign-in,
// keep or drop it, look its account up, fetch the usage, consider a renewal, numbers taken, plan the read at a reset, save
// the record, tick again). No clock, no sign-in store, no network and no files: `now` comes with every event, and the token
// never comes in (a sign-in read is known by its key, a short hash the app makes). The app keeps the timers, does the
// reading, and performs the actions in the order given.
//
// The rules, as cl_audit's reader always had them:
// - the kept sign-in is read again only when needed: none yet, a refresh asked for, or one that is expired, rejected or
//   about to expire (then at most every `Timing.keptSignInRetry`; one not found or in an unknown form every
//   `Timing.signInRetry`);
// - the folder signed in to another account since the last look: everything of the old account goes (numbers, kept
//   sign-in, plan, renewal note) and the new sign-in is read at once; answers asked for before that are the old account's;
// - whose numbers they are: the account looked up for the token they were read with. A reading whose token's account isn't
//   known yet is held; at the second such reading it shows as "account not confirmed"; a token once confirmed keeps its
//   account through a lookup outage;
// - a direct read that fails (busy, another HTTP code, an odd reply, a network error that isn't "offline") asks Claude Code
//   for the same numbers at once (`.askThroughClaude`, its answer or failure coming back as the same events, for the same
//   key and generation); only when that fails too does the failure apply. A failure of that ask never asks again;
// - the endpoint busy (429): a backoff, doubled each time (`Timing.backoffFloor` to `backoffCap`), the whole wait to the
//   next try at most `busyWaitCap` (10 minutes); a rejected sign-in
//   (401/403) is expired, and a renewal is considered (neither asks Claude Code);
// - a full limit whose reset has passed is read again at once (at most every `Timing.resetRereadFloor`);
// - no plan (`.noPlan`): the profile reply's plan facts (PlanFacts) say the account has neither Max nor Pro and no paid
//   organisation type, or they don't settle it while Claude Code answered with no limits (`Failure.noLimits`) for the
//   folder's sign-in. Never from a busy answer alone. Then no usage is read at the interval's pace: the profile is looked at
//   about every hour (`Timing.noPlanRecheck`; five minutes after a look that failed; at once on Refresh now), and a plan
//   seen again, or numbers read, ends it. A sign-in change forgets it (it is read afresh); `noPlanSince` is the first day.
// The one "is it another account" rule is `belongs(_:)`.

import Foundation
import ProfileCore

struct ReaderMachine: Equatable {
    /// The reader's intervals: cl_audit's values by default; `poll` is the profile's read interval.
    struct Timing: Equatable {
        var poll: TimeInterval
        /// No sign-in yet, or one in an unknown form: looked for again this often.
        var signInRetry: TimeInterval = 60
        /// A rejected or expired sign-in is read again at most this often.
        var keptSignInRetry: TimeInterval = 10 * 60
        /// A token that expires within this is read again.
        var expiresSoon: TimeInterval = 60
        /// A full limit past its reset is read again at most this often.
        var resetRereadFloor: TimeInterval = 60
        /// The endpoint busy: the backoff starts here, doubles, and stops at the cap.
        var backoffFloor: TimeInterval = 120
        var backoffCap: TimeInterval = 10 * 60
        /// The endpoint busy: the whole wait to the next try (the interval plus the backoff) is at most this; a longer
        /// interval of the profile's own is kept.
        var busyWaitCap: TimeInterval = 10 * 60
        /// The account lookup failing: tried again after this, doubled each time, at most the cap.
        var lookupRetry: TimeInterval = 60
        var lookupCap: TimeInterval = 1800
        /// An account with no plan isn't read for numbers: its profile is looked at this often (and right after a sign-in
        /// change), and a plan seen again reads at once.
        var noPlanRecheck: TimeInterval = 3600
        /// A profile look that failed while there is no plan is tried again after this.
        var noPlanRetry: TimeInterval = 300
        /// The profile is looked at again for a failed read Claude Code had no limits for at most this often.
        var planCheckFloor: TimeInterval = 600
        /// Right after the folder signed in to another account, the store can still hold the old sign-in: within this
        /// window, a sign-in whose account isn't the folder's is read again, at most `newSignInRetries` times, `newSignInStep`
        /// more seconds apart each time.
        var newSignInWindow: TimeInterval = 5 * 60
        var newSignInRetries = 4
        var newSignInStep: TimeInterval = 15
        /// At most one automatic renewal per this long.
        var renewSpacing: TimeInterval = 30 * 60
        /// How the app names the usage endpoint as a source (its numbers carry no credits of their own when it gave none).
        var endpointSource: String

        init(poll: TimeInterval, endpointSource: String) { self.poll = poll; self.endpointSource = endpointSource }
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

    private(set) var timing: Timing

    // the profile
    private(set) var linked: Seat?
    /// The last account the folder's record named (the sign-in watch).
    private(set) var seen: Seat?

    // the numbers and whose they are
    private(set) var usage: Usage?
    /// When `usage`'s credits were read from the endpoint (a status line carries the last ones on, with this time kept):
    /// past the bars' grey threshold they are drawn grey even under fresh numbers. nil with no credits.
    private(set) var creditsAt: Date?
    private(set) var state: FetchState = .idle
    private(set) var plan: String?
    private(set) var loginEmail: String?
    /// The id of `loginEmail`'s account, when the lookup's reply gave one.
    private(set) var loginAccount: String?
    /// The id of its organisation, when the lookup's reply gave one.
    private(set) var loginOrganization: String?
    /// The key the address was looked up for.
    private(set) var profileFor: String?
    /// The account the numbers were read for: the one looked up for the key they were read with (`numbersKey`); nil while
    /// it isn't known, and for a status line file (which names none).
    private(set) var numbersOwner: String?
    /// The id of `numbersOwner`'s account, when the lookup's reply gave one (nil whenever `numbersOwner` is, and when the
    /// reply named no id): with it, whose the numbers are is known by the id, not only the address.
    private(set) var numbersAccount: String?
    /// The id of `numbersAccount`'s organisation (the reply's organization.uuid), when the reply gave one: one login's
    /// personal and Team seats share the account id and the address, and only this tells them apart.
    private(set) var numbersOrganization: String?
    private(set) var numbersKey: String?
    private(set) var held: Held?
    /// Readings in a row held for the key being held.
    private(set) var heldReads = 0
    /// The numbers are a reading whose account couldn't be confirmed.
    private(set) var unconfirmed = false
    /// Keys whose account was confirmed.
    private(set) var ownerByKey: [String: String] = [:]
    /// Their accounts' ids, where the lookup's reply gave one.
    private(set) var accountByKey: [String: String] = [:]
    /// Their organisations' ids, where the lookup's reply gave one.
    private(set) var organizationByKey: [String: String] = [:]
    private(set) var lookupFails = 0
    private(set) var nextLookup = Date.distantPast

    // the plan: the profile reply's facts (the state is `.noPlan` while the account has none)
    /// The first time the account was seen with no plan; nil while it has one (or isn't known to lack one).
    private(set) var noPlanSince: Date?
    /// The plan facts of the profile reply last read, and for which sign-in key and when.
    private(set) var planFacts: PlanFacts?
    private(set) var planKey: String?
    private(set) var planCheckedAt = Date.distantPast
    /// Claude Code answered with no limits at all (for this sign-in key) since numbers were last taken.
    private(set) var claudeNoLimitsKey: String?
    /// While there is no plan: when the profile is looked at next.
    private(set) var nextPlanCheck = Date.distantPast

    // the sign-in and the schedule
    private(set) var kept: SignInRead?
    private(set) var lastLoginRead = Date.distantPast
    /// When the newest status line taken while the sign-in was expired was written (Claude Code working: it has renewed it).
    private(set) var expiredLineAt = Date.distantPast
    private(set) var loginRejected = false
    private(set) var forceLoginRead = false
    private(set) var nextFetch: Date
    private(set) var backoff: TimeInterval = 0
    private(set) var inFlight = false
    /// The key of the kept sign-in the read under way was asked with (what Claude Code's ask is answered under).
    private(set) var askedKey: String?
    /// The direct read's failure while Claude Code is asked about the same read (`.askThroughClaude`); nil: none is.
    private(set) var fallingBackFrom: Failure?
    private(set) var lastAsked = Date.distantPast
    /// The next save writes the record even when nothing changed (a refresh asked for, every read's answer).
    private(set) var rewriteDue = false
    private(set) var stopped = false
    /// When the folder signed in to another account: older answers and status lines are the old account's.
    private(set) var signInChangedAt: Date?
    private(set) var signInRetries = 0
    /// The key whose account lookup named another account than the folder's, in the first minutes after a sign-in change
    /// (the store still held the old sign-in): its profile reply's plan facts are not the folder's.
    private var unsettledKey: String?
    /// Bumped when the folder or the account read changes: an answer asked for before is dropped.
    private(set) var generation = 0

    // renewing
    private(set) var renewNote: String?
    private(set) var renewing = false

    init(timing: Timing, linked: Seat?, firstFetch: Date) {
        self.timing = timing; self.linked = linked; nextFetch = firstFetch
    }

    /// The endpoint didn't answer the last time (an error, or busy).
    var failing: Bool {
        if case .failed = state { return true }
        return state == .rateLimited
    }

    /// The folder is signed in to another account than the profile's: its numbers show, labelled with it, but no alerts go
    /// out about them in this profile's name and no renewal runs.
    var onOtherAccount: Bool { belongs(.seat(seen)) == .other }

    /// The one "is it another account" rule: what a clue names, against the profile's account (the linked seat, by the one
    /// owner rule, `Seat.sameAccount`: the ids in any case), or against an expected address (any case).
    func belongs(_ clue: Clue, expected: String? = nil) -> Belongs {
        switch clue {
        case .seat(let s):
            guard let linked else { return .notLinked }
            guard let s else { return .unknown }
            return s.sameAccount(linked) ? .same : .other
        case .address(let a):
            guard let expected else { return .notLinked }
            guard let a else { return .unknown }
            return a.lowercased() == expected.lowercased() ? .same : .other
        }
    }

    /// A renewal may run in the folder as it is now (`folderNow`: the account its record names now): a profile linked to no
    /// account, or one signed in to the profile's own. Never another account's sign-in renewed in its name.
    func renewsIn(folderNow: Seat?) -> Bool {
        let b = belongs(.seat(folderNow))
        return b == .notLinked || b == .same
    }

    /// An automatic renewal may run now: Renew on, none under way, the folder not on another account as last seen nor now,
    /// and the last attempt `Timing.renewSpacing` ago or more.
    func mayRenewByItself(autoRenew: Bool, folderNow: Seat?, lastAttempt: Date?, now: Date) -> Bool {
        guard autoRenew, !renewing, !onOtherAccount, renewsIn(folderNow: folderNow) else { return false }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < timing.renewSpacing { return false }
        return true
    }

    /// The folder's record may be watched for a sign-in: nothing under way, and the last read found none (or one in an
    /// unknown form).
    var watchesSignIn: Bool {
        !stopped && !inFlight && (kept?.waits ?? false) && (state == .noLogin || state == .unreadable)
    }

    /// The kept sign-in is read again only when needed: none yet, a refresh asked for, or one rejected, expired or about
    /// to (then at most every `keptSignInRetry`; one not found or in an unknown form every `signInRetry`).
    func needsSignInRead(now: Date) -> Bool {
        var usable = false
        if case let .token(_, expiresAt, _)? = kept {
            usable = !loginRejected && (expiresAt ?? .distantFuture) > now.addingTimeInterval(timing.expiresSoon)
        }
        let wait: TimeInterval = kept == nil ? 0 : (kept?.waits ?? false) ? timing.signInRetry : timing.keptSignInRetry
        return forceLoginRead || (!usable && now.timeIntervalSince(lastLoginRead) >= wait)
    }

    /// A limit read as full whose reset time has passed: the numbers are out of date.
    static func resetPassed(_ u: Usage, now: Date) -> Bool {
        (AtLimit.isFull(u.fiveHour) && Freshness.passed(u.fiveHourResets, now: now))
            || (AtLimit.isFull(u.weekly) && Freshness.passed(u.weeklyResets, now: now))
    }

    /// When to read again for a full limit's reset: 2 s after the first full limit resets, or nil.
    static func resetReadAt(_ u: Usage, now: Date) -> Date? {
        [(u.fiveHour, u.fiveHourResets), (u.weekly, u.weeklyResets)]
            .compactMap { AtLimit.isFull($0.0) ? $0.1 : nil }.filter { $0 > now }.min()?.addingTimeInterval(2)
    }

    /// The read planned for the numbers kept now.
    func resetReadAt(now: Date) -> Date? { stopped ? nil : usage.flatMap { Self.resetReadAt($0, now: now) } }

    // MARK: events

    mutating func handle(_ event: Event) -> [Action] {
        switch event {
        case let .tick(now, statusLine, folderThere):
            return tick(now: now, statusLine: statusLine, folderThere: folderThere)
        case let .folderLooked(changed, s, now):
            seen = s
            return changed ? startOver(now: now) : []
        case let .profile(l, poll):
            linked = l; timing.poll = poll
            return []
        case let .relinked(folderMoved, now):
            let readsNewAlready = !folderMoved && belongs(.seat(seen)) == .same
            if folderMoved { generation += 1 }
            var out: [Action] = []
            if !readsNewAlready { out += startOver(now: now) + [.lookAfresh] }
            return out + [.tick]
        case let .folderMoved(now):
            loginEmail = nil; loginAccount = nil; loginOrganization = nil; profileFor = nil; nextFetch = .distantPast; kept = nil
            numbersOwner = nil; numbersAccount = nil; numbersOrganization = nil; numbersKey = nil; held = nil; heldReads = 0; unconfirmed = false
            forgetPlan()
            generation += 1
            signInChangedAt = now
            return [.forgetSignIn]
        case .readNow:
            nextFetch = .distantPast; nextPlanCheck = .distantPast
            return []
        case .refreshRequested:
            nextFetch = .distantPast; forceLoginRead = true; rewriteDue = true; nextPlanCheck = .distantPast
            return []
        case let .adopt(u, email, owner, p, note, ownerAccount, ownerOrganization):
            usage = u; loginEmail = email; numbersOwner = owner; plan = p; renewNote = note
            numbersAccount = owner == nil ? nil : ownerAccount
            numbersOrganization = numbersAccount == nil ? nil : ownerOrganization
            return []
        case let .signInRead(read, gen, now):
            guard gen == generation else { inFlight = false; nextFetch = .distantPast; return [.tick] }
            kept = read; lastLoginRead = now; loginRejected = false; forceLoginRead = false
            return [.keepSignIn] + ask(read, generation: gen, now: now)
        case let .signInRecordChanged(now, floor):
            guard now.timeIntervalSince(lastLoginRead) >= floor else { return [] }
            forceLoginRead = true; nextFetch = .distantPast; nextPlanCheck = .distantPast
            return [.recordChanged, .tick]
        case let .usageAnswer(answer, key, asked, gen, now):
            return answered(.answer(answer), key: key, asked: asked, generation: gen, now: now)
        case let .usageFailed(failure, asked, gen, now, key):
            return answered(.failed(failure), key: key, asked: asked, generation: gen, now: now)
        case let .lookupAnswer(email, key, asked, gen, expected, now, account, organization):
            guard gen == generation else { return [] }
            if let at = signInChangedAt, asked < at { return [] }
            let out: [Action]
            if let email { out = found(email, account: account, organization: organization, key: key, expected: expected, now: now) }
            else { lookupFailed(now: now); out = [] }
            // no plan: this lookup was the hourly look (its plan facts follow as .planLooked when the reply had them); a
            // failed one ends it here, tried again soon
            if state == .noPlan {
                inFlight = false
                if email == nil { nextPlanCheck = now.addingTimeInterval(timing.noPlanRetry) }
            }
            return out + [.save]
        case let .planLooked(facts, key, asked, gen, now):
            return planLooked(facts, key: key, asked: asked, generation: gen, now: now)
        case let .adoptNoPlan(since):
            guard !stopped, state == .idle, usage == nil else { return [] }
            state = .noPlan; noPlanSince = since; nextPlanCheck = .distantPast
            return []
        case let .accountFound(email, key, expected, now, account, organization):
            return found(email, account: account, organization: organization, key: key, expected: expected, now: now)
        case let .lookupFailed(now):
            lookupFailed(now: now)
            return []
        case let .numbers(u, now):
            return take(u, now: now)
        case let .renewRefused(note):
            guard !stopped else { return [] }
            renewNote = note
            return [.save]
        case let .renewStarted(note):
            guard !stopped else { return [] }
            renewing = true; renewNote = note
            return [.save]
        case let .renewEnded(note, gen):
            guard !stopped else { return [] }
            renewing = false
            guard gen == generation else { return [] }
            renewNote = note; nextFetch = .distantPast; nextPlanCheck = .distantPast; forceLoginRead = true
            return [.tick]
        case .written:
            rewriteDue = false
            return []
        case .stop:
            stopped = true
            return [.planResetRead(nil)]
        }
    }

    // MARK: the steps

    private mutating func tick(now: Date, statusLine: Usage?, folderThere: Bool) -> [Action] {
        guard !stopped else { return [] }
        var out: [Action] = []
        // (no plan: a status line written since the first day and the last profile look is Claude Code reading limits, so
        // there is a plan: its numbers end "no plan". One older than those is the last plan's, not believed)
        let noPlanSeen = max(noPlanSince ?? .distantPast, planCheckedAt)
        if state != .noPlan || (statusLine?.fetchedAt ?? .distantPast) > noPlanSeen, var local = statusLine,
           local.fetchedAt > (usage?.fetchedAt ?? .distantPast), local.fetchedAt > (signInChangedAt ?? .distantPast) {
            // the status line has only the two limits: the model limits and credits stay as the endpoint last gave them
            local.scoped = usage?.scoped ?? []; local.credits = usage?.credits
            local.noFiveHour = usage?.noFiveHour ?? false
            if local.noFiveHour { local.fiveHour = nil; local.fiveHourResets = nil }
            usage = local
            numbersOwner = nil; numbersAccount = nil; numbersOrganization = nil; numbersKey = nil    // the status line names no account: whose these are isn't known
            if state == .expired { expiredLineAt = local.fetchedAt }
            if state == .noPlan { out += take(local, now: now) }
        }
        // the kept sign-in expired (or was rejected), and Claude Code wrote its status line since it was read: Claude
        // Code is working, so it has renewed its own sign-in. Read it now (at most every `signInRetry`) rather than
        // after `keptSignInRetry`, so "expired" (which shows no numbers) doesn't outlast the renewal. Asked at every tick,
        // not only at the line's: a line taken within `signInRetry` of the read still calls for it once that minute is up
        if state == .expired, expiredLineAt > lastLoginRead, now.timeIntervalSince(lastLoginRead) >= timing.signInRetry, !forceLoginRead {
            forceLoginRead = true; nextFetch = .distantPast
        }
        if let u = usage, Self.resetPassed(u, now: now), !failing, now.timeIntervalSince(lastAsked) >= timing.resetRereadFloor {
            nextFetch = .distantPast
        }
        // no plan: no usage reads at the interval's pace; the profile is looked at about every hour
        if state == .noPlan {
            if now >= nextPlanCheck, folderThere { out += checkPlan(now: now) }
            return out + [.save]
        }
        if now >= nextFetch, folderThere { out += fetch(now: now) }
        return out + [.save]
    }

    // MARK: no plan

    /// The profile's plan facts forgotten, and with them "no plan": another account, or another folder.
    private mutating func forgetPlan() {
        noPlanSince = nil; planFacts = nil; planKey = nil; planCheckedAt = .distantPast; claudeNoLimitsKey = nil
        nextPlanCheck = .distantPast
        if state == .noPlan { state = .idle }       // (another account or folder: it is read afresh, not "no plan" without a day)
    }

    /// While there is no plan: the sign-in is read when needed, then only the profile is asked (the same path as a read).
    private mutating func checkPlan(now: Date) -> [Action] {
        guard !inFlight else { return [] }
        nextPlanCheck = now.addingTimeInterval(timing.noPlanRecheck)
        inFlight = true
        if needsSignInRead(now: now) { return [.readSignIn(generation: generation)] }
        return ask(kept ?? .notFound, generation: generation, now: now)
    }

    /// What the plan facts of `key`'s sign-in say, with what Claude Code said: begins "no plan" (a profile reply that says
    /// there is none; or one that doesn't settle it, with Claude Code answering without limits for the same sign-in), or
    /// ends it (a plan seen). Numbers read for the sign-in outrank a profile reply that raced them (state `.ok`).
    private mutating func judgePlan(now: Date) -> [Action] {
        guard let facts = planFacts, let key = planKey else { return [] }
        switch facts.verdict {
        case .paid:
            guard state == .noPlan else { noPlanSince = nil; return [] }     // (a plan seen: no first day to keep, even from an expired state)
            noPlanSince = nil; state = .idle; nextFetch = .distantPast; backoff = 0; rewriteDue = true
            return [.planBack, .tick]
        case .none, .unclear:
            let evidence = facts.verdict == .none || claudeNoLimitsKey == key
            guard evidence, state != .ok else { return [] }
            if state == .noPlan { nextPlanCheck = now.addingTimeInterval(timing.noPlanRecheck); return [] }
            let since = noPlanSince ?? now
            noPlanSince = since; state = .noPlan; backoff = 0; held = nil; heldReads = 0
            usage = nil; creditsAt = nil; inFlight = false            // (a read still under way answers into "no plan": nothing changes)
            nextPlanCheck = now.addingTimeInterval(timing.noPlanRecheck); nextFetch = nextPlanCheck
            rewriteDue = true
            return [.noPlanBegan(since: since), .planResetRead(nil)]
        }
    }

    private mutating func planLooked(_ facts: PlanFacts?, key: String, asked: Date, generation gen: Int, now: Date) -> [Action] {
        let checking = state == .noPlan             // the hourly look ends here (a look that came with a first lookup isn't it)
        if checking { inFlight = false }
        guard !stopped, gen == generation else { return checking ? [.tick] : [] }
        if let at = signInChangedAt, asked < at { return [] }
        if case let .token(k, _, _)? = kept, k != key { return [] }       // the sign-in moved on since it was asked for
        // a reply for a sign-in that isn't the folder's yet (right after a switch the store can hold the old account's): its
        // plan is the old account's, so it counts as a look that failed
        let facts = unsettledKey == key ? nil : facts
        guard let facts else {
            // the look failed: a profile with no plan looks again soon (not at the hour)
            if checking { nextPlanCheck = now.addingTimeInterval(timing.noPlanRetry) }
            return [.save]
        }
        planFacts = facts; planKey = key; planCheckedAt = now
        return judgePlan(now: now) + [.save]
    }

    /// The folder signed in to another account: the kept sign-in, the numbers and the alert marks are the old account's.
    private mutating func startOver(now: Date) -> [Action] {
        kept = nil; forceLoginRead = true; loginRejected = false
        loginEmail = nil; loginAccount = nil; loginOrganization = nil; profileFor = nil; plan = nil; renewNote = nil
        usage = nil; creditsAt = nil; state = .idle; backoff = 0; forgetPlan()
        numbersOwner = nil; numbersAccount = nil; numbersOrganization = nil; numbersKey = nil; held = nil; heldReads = 0; unconfirmed = false
        signInChangedAt = now; signInRetries = 0
        generation += 1                           // answers under way are the old account's
        nextFetch = .distantPast
        return [.forgetSignIn, .startedOver]
    }

    /// The wait to the next try: the interval, plus the backoff while the endpoint is busy, that sum at most
    /// `busyWaitCap` (never under the interval itself).
    private var wait: TimeInterval { max(timing.poll, min(timing.poll + backoff, timing.busyWaitCap)) }

    private mutating func fetch(now: Date) -> [Action] {
        guard !inFlight else { return [] }
        lastAsked = now
        nextFetch = now.addingTimeInterval(wait)
        inFlight = true
        if needsSignInRead(now: now) { return [.readSignIn(generation: generation)] }
        return ask(kept ?? .notFound, generation: generation, now: now)
    }

    private mutating func ask(_ read: SignInRead, generation gen: Int, now: Date) -> [Action] {
        guard !stopped else { inFlight = false; return [] }
        guard case let .token(key, expiresAt, p) = read else {
            inFlight = false
            rewriteDue = true                    // a read's answer: written, changed or not
            if state == .noPlan { noPlanSince = nil }       // (no sign-in to look at any more: not "no plan" now, whatever it is)
            state = read.failure
            // signed out: nothing to renew, so what the last renewal said ("run Claude Code for this profile once") is no help now
            if read == .notFound { renewNote = nil }
            // no sign-in yet (or one it can't read): look again soon, not at the next read interval
            if read.waits { nextFetch = now.addingTimeInterval(timing.signInRetry) }
            return [.save]
        }
        plan = p
        askedKey = key
        // no plan: only the profile is asked, and the account looked up with it when it isn't known yet (a reader that
        // started on a saved "no plan"). A lapsed sign-in is an expired one (its own words and renewal), the first day kept:
        // the next profile look that says no plan goes back to "no plan" with it
        if state == .noPlan {
            if let expiresAt, expiresAt < now { inFlight = false; rewriteDue = true; state = .expired; return [.save, .considerRenew] }
            let req = Request(key: key, generation: gen, asked: now)
            // (the account's lookup answers with the plan facts too: one reply, both)
            if profileFor != key, ownerByKey[key] == nil, now >= nextLookup { return [.lookUp(req)] }
            return [.lookUpPlan(req)]
        }
        if let expiresAt, expiresAt < now { inFlight = false; rewriteDue = true; state = .expired; return [.save, .considerRenew] }
        var out: [Action] = []
        // the token's account: looked up once per token (a confirmed one keeps its owner), again with backoff while it fails
        if profileFor != key, ownerByKey[key] == nil, now >= nextLookup { out.append(.lookUp(Request(key: key, generation: gen, asked: now))) }
        out.append(.fetchUsage(Request(key: key, generation: gen, asked: now)))
        return out
    }

    private enum Outcome { case answer(Usage?), failed(Failure) }

    /// A direct read's failure Claude Code is asked about at once: busy (429), another HTTP code, a reply that isn't a usage
    /// answer, a network error. Not "no internet" (Claude Code has none either) and not a rejected sign-in (the expiry and
    /// renewal path is its own).
    static func triesClaudeCode(after failure: Failure) -> Bool {
        switch failure {
        case .signInRejected, .signInGone, .noLimits: return false
        case .network(let why): return why != OldNumbers.offline
        case .rateLimited, .http, .unexpectedReply: return true
        }
    }

    private mutating func answered(_ result: Outcome, key: String?, asked: Date, generation gen: Int, now: Date) -> [Action] {
        let direct = fallingBackFrom                 // set: this is Claude Code's answer, asked after that direct failure
        fallingBackFrom = nil
        inFlight = false
        guard !stopped else { return [] }
        // asked for a folder or account it no longer reads, or with the old account's sign-in: not this account's numbers
        if gen != generation { nextFetch = .distantPast; return [.tick] }           // read again now, for what it reads now
        if let at = signInChangedAt, asked < at { nextFetch = .distantPast; return [] }
        // the direct read failed: Claude Code is asked for the numbers at once, the read still under way (only a direct
        // failure asks; the failure of that ask ends here, with the direct one's backoff)
        if direct == nil, state != .noPlan, case .failed(let failure) = result, Self.triesClaudeCode(after: failure), let askKey = key ?? askedKey {
            fallingBackFrom = failure; inFlight = true
            return [.askThroughClaude(Request(key: askKey, generation: gen, asked: asked))]
        }
        rewriteDue = true                        // a read's answer: written, changed or not
        var result = result
        var saidNoLimits = false
        if let direct {
            // Claude Code's ask failed, or said nothing: the direct failure stands, as it always did
            if case .answer(nil) = result { result = .failed(direct) }
            if case .failed(.noLimits) = result { saidNoLimits = true }
            if case .failed = result { result = .failed(direct) }
        }
        var out: [Action] = []
        switch result {
        case .answer(let answer):
            guard let u = answer else { break }      // an empty answer: nothing changes; else it replaces the numbers
            out = reading(u, key: key, now: now)
        case .failed where state == .noPlan:
            break                                    // no plan: a failed read says nothing more (the profile is looked at, by the hour)
        case .failed(let failure):
            switch failure {
            case .noLimits: break                    // (only ever an ask's, handled above)
            case .network(let why): state = .failed(why)
            case .unexpectedReply: state = .failed("unexpected reply")
            case .signInGone: state = .failed("the sign-in to ask with is gone")
            case .signInRejected:
                state = .expired
                loginRejected = true
                out = [.considerRenew]
            case .rateLimited:
                state = .rateLimited
                backoff = min(max(backoff * 2, timing.backoffFloor), timing.backoffCap)
                nextFetch = now.addingTimeInterval(wait)
            case .http(let code):
                state = .failed("HTTP \(code)")
            }
        }
        // Claude Code answered, successfully, with no limits while the folder has this sign-in: supporting evidence for "no
        // plan", judged with the profile's plan facts (looked at again when they are older than the floor)
        if saidNoLimits, let k = key ?? askedKey {
            claudeNoLimitsKey = k
            if planKey == k, planFacts != nil, now.timeIntervalSince(planCheckedAt) < timing.planCheckFloor { out += judgePlan(now: now) }
            else { out.append(.lookUpPlan(Request(key: k, generation: gen, asked: now))) }
        }
        return out + [.save]
    }

    /// Whose a good reading is: the account of the key it was read with; never the folder's record. A key whose account
    /// isn't known yet: held (neither shown nor alerted) until its lookup comes back; the numbers before it, whose account
    /// is known, stay meanwhile. A key confirmed before keeps its account (a lookup outage never blanks or freezes it). At
    /// the second reading still without an account, the numbers show as "account not confirmed".
    private mutating func reading(_ u: Usage, key: String?, now: Date) -> [Action] {
        if let key, let known = profileFor == key ? loginEmail : ownerByKey[key] {
            held = nil; heldReads = 0; unconfirmed = false
            numbersKey = key; numbersOwner = known; numbersAccount = profileFor == key ? loginAccount : accountByKey[key]
            numbersOrganization = profileFor == key ? loginOrganization : organizationByKey[key]
            return take(u, now: now)
        } else if let key {
            // (a key already shown as not confirmed stays shown so, read after read)
            if !(unconfirmed && numbersKey == key) {
                heldReads = held?.key == key ? heldReads + 1 : 1
                guard heldReads >= 2 else { held = Held(usage: u, key: key); state = .ok; return [] }
            }
            held = nil
            numbersKey = key; numbersOwner = nil; numbersAccount = nil; numbersOrganization = nil; unconfirmed = true
            return take(u, now: now)
        } else {
            held = nil
            numbersKey = nil; numbersOwner = nil; numbersAccount = nil; numbersOrganization = nil; unconfirmed = false
            return take(u, now: now)
        }
    }

    /// A good reading kept: its credits carried on, the state ok, no backoff; the app's alerts, then the read at its reset.
    private mutating func take(_ u: Usage, now: Date) -> [Action] {
        var u = u
        let before = usage?.credits, readNow = u.credits != nil
        // a status line file has no credits: keep the last ones the endpoint gave
        // (Claude Code's answer, like the status line's, names no credits when it has none: the last ones carry on)
        u.credits = Credits.carry(u.credits, from: before, now: now) ?? (u.source == timing.endpointSource ? nil : before)
        // (when they were read: this reading's time when it gave them, else the carried ones' own)
        creditsAt = u.credits == nil ? nil : readNow ? u.fetchedAt : creditsAt
        usage = u; state = .ok; backoff = 0
        // numbers are a plan: no "no plan" any more (the facts of a profile reply that lagged are not believed over them)
        let wasNoPlan = noPlanSince != nil
        noPlanSince = nil; claudeNoLimitsKey = nil
        if wasNoPlan { return [.planBack, .numbersTaken(u, creditsBefore: before, now: now), .planResetRead(resetReadAt(now: now))] }
        return [.numbersTaken(u, creditsBefore: before, now: now), .planResetRead(resetReadAt(now: now))]
    }

    /// The account of the key came back: it is the sign-in's address, and the account of the numbers read with that key. A
    /// reading held for it is taken now; numbers shown as "account not confirmed" are its own from now on.
    /// (`account`: the account's id, when the reply gave one; `organization`: its organisation's id, kept only with it.)
    private mutating func found(_ email: String, account: String?, organization: String? = nil, key: String, expected: String?,
                                now: Date) -> [Action] {
        let account = account.flatMap { $0.isEmpty ? nil : $0 }
        let organization = account == nil ? nil : organization.flatMap { $0.isEmpty ? nil : $0 }
        loginEmail = email; loginAccount = account; loginOrganization = organization; profileFor = key
        var out = checkNewSignIn(email, organization: organization, expected: expected, now: now)
        unsettledKey = out.isEmpty ? nil : key        // (a plan reply for this key, answered with it, is another account's)
        ownerByKey[key] = email; accountByKey[key] = account; organizationByKey[key] = organization
        lookupFails = 0; nextLookup = .distantPast
        if let h = held, h.key == key {
            held = nil; heldReads = 0
            numbersKey = key; numbersOwner = email; numbersAccount = account; numbersOrganization = organization
            out += take(h.usage, now: now)
        } else if numbersKey == key {
            numbersOwner = email; numbersAccount = account; numbersOrganization = organization    // the numbers read with this key: its account's
            if unconfirmed, let u = usage { unconfirmed = false; out += take(u, now: now) }
        }
        return out
    }

    /// Right after the folder signed in to another account, the store can still hold the old sign-in: when the sign-in's
    /// account isn't the one the folder's record names, it is read again a few times. Another account is another address,
    /// or (one login's personal and Team seats share the address) another organisation than the one the folder's record
    /// named last (`seen`), when both are known.
    private mutating func checkNewSignIn(_ email: String, organization: String? = nil, expected: String?, now: Date) -> [Action] {
        let otherSeat = organization.map { o in (seen?.organization).map { !$0.isEmpty && !AccountID.sameOrganization(o, $0) } ?? false } ?? false
        guard let at = signInChangedAt, now.timeIntervalSince(at) < timing.newSignInWindow, signInRetries < timing.newSignInRetries,
              belongs(.address(email), expected: expected) == .other || otherSeat else { return [] }
        signInRetries += 1
        forceLoginRead = true
        nextFetch = now.addingTimeInterval(timing.newSignInStep * TimeInterval(signInRetries))
        return [.signInNotThereYet]
    }

    /// The account lookup failed: tried again later, a little later each time.
    private mutating func lookupFailed(now: Date) {
        lookupFails += 1
        nextLookup = now.addingTimeInterval(min(timing.lookupRetry * pow(2, Double(lookupFails - 1)), timing.lookupCap))
    }
}
