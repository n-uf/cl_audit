// CapacityBilling: the app's side of Settings ▸ General ▸ Capacity and Billing, and of the account page's billing line. No view: it
// holds what the module's views (Modules/audit_ui/Billing*.swift, CapacitySettingsCard.swift) draw and says what their edits do.
//
// The one store is CapacityPrefs (CapacityPrefsStore, one value under one key). This object keeps one copy of it, one gathering of the
// profiles' values (`Capacity.inputs`, files: read when a card shows and when the profiles change, never in a body) and the model worked
// out from the two. It pushes the result into three things the views observe:
//   - `source`, the Billing rows, shared by every place that edits an account's billing (the Billing card and the account's own page):
//     they all observe this one source, so an edit in one shows in the others at once;
//   - `choices`, the display choices of the Capacity card (where it sits on the Dashboard is one of them: a change is followed at once);
//   - `card`, what the Dashboard's capacity card and top panel draw (CapacityCardBuilder, Sources/CapacityCard.swift): worked out from
//     the model, re-worded once a minute while one is on screen.
// An edit writes the prefs through CapacityPrefsStore at once and pushes the rows again. The prefs are read again at the start of every
// edit and every refresh, so a change made by another process (the agent, `defaults write`) is never written over by an edit made
// on a stale copy; UserDefaults' change notice (this process's own changes only) pushes the rows at once for a change made here,
// by another place. A push of rows equal to the ones held publishes nothing.
//
// The files are read only while a place that shows billing is on screen (`shown` / `hidden` count them): the notices of the
// profiles changing only mark the reading stale while none is, and the next `shown` reads it. The reading is done off the main
// thread (`gather` touches files only) and published on the main one.
//
// The launcher's capacity block is a second place, with a visibility of its own (`launcherShown` / `launcherHidden`, asked by the app when the
// palette opens and closes): open, it is seen the whole time, whatever the Dashboard's window is doing, so its numbers are read and its timer
// runs; the Dashboard's window is seen only while it can be seen (`seen`). With neither seen nothing is read, worked out or re-worded. The
// launcher shows `launcher` (a value beside `card`, worked out in `push`) as it stands the moment it opens: it never waits for a read.
//
// Every edit is also a dated statement in the subscription register (SubscriptionRegister.swift), written before the prefs; the prefs stay
// what the app calculates with. What the register can't tell shows as one line in the account's row (`reviewWords`).
//
// Foundation and the module's values only (no view).

import AgentUsageDirect
import audit_ui
import Foundation
#if CL_AUDIT_CHECKS
import os
#endif
import ProfileCore

@MainActor final class CapacityBilling {
    #if CL_AUDIT_CHECKS
    /// A check build never touches the app's own preferences or the Mac's profiles: its own per-process domain and nothing gathered.
    static let shared: CapacityBilling = {
        CapacityPrefsStore.domain = "cl-audit-capacity-test-\(getpid())"
        return CapacityBilling(gather: { sample })
    }()
    /// The profiles the shared one reads in a check build (sample accounts a check or a picture sets; none by default).
    nonisolated static var sample: [Capacity.ProfileInput] {
        get { sampleHeld.withLockUnchecked { $0 } }
        set {
            let old = sampleHeld.withLockUnchecked { held -> [Capacity.ProfileInput] in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    nonisolated private static let sampleHeld = OSAllocatedUnfairLock<[Capacity.ProfileInput]>(uncheckedState: [])
    #else
    static let shared: CapacityBilling = {
        let c = CapacityBilling(background: true, register: SubscriptionRegisterStore(folder: Store.folder.appendingPathComponent("billing", isDirectory: true)))
        c.watch(); c.saved = { tellAgent() }
        return c
    }()
    #endif

    let source: BillingSource
    let choices: Feed<CapacityChoices>
    /// What the Dashboard's capacity card and top panel show (Sources/CapacityCard.swift): `loading` until the first reading of the profiles is in.
    let card = Feed(CapacityCardValue())
    /// What the launcher's capacity block shows (Sources/CapacityLauncher.swift), worked out beside the card's from the same model. The launcher
    /// takes the value held at once when it opens (`loading` before the first reading is in), and the new one when it lands.
    let launcher = Feed(CapacityLauncherValue())
    /// Whether the card has anything to say (some profile exists): the one thing the Dashboard's window needs of it, so the window
    /// is not redrawn each time the card's numbers move.
    let present = Feed(true)          // (the card says "reading" until the first reading is in, as it does with profiles)

    private let defaults: UserDefaults
    private let gather: () -> [Capacity.ProfileInput]
    private let clock: () -> Date
    private let calendar: Calendar
    private(set) var prefs: CapacityPrefs
    private var inputs: [Capacity.ProfileInput] = []
    private var gathered: Date?
    private var model: Capacity.Model
    /// The same with the disabled profiles' accounts in it (Capacity.model's `all`): what Billing lists and the register is told.
    private var recorded: Capacity.Model
    private var observer: NSObjectProtocol?
    /// How many places showing billing are on screen (on the Dashboard's window: it is "seen" while the window can be seen); the reading
    /// of the files is stale when the profiles changed while none was.
    private var visible = 0
    /// The launcher is open (its own place: it is seen the whole time it is open, whatever the Dashboard's window is doing).
    private var launcherOpen = false
    /// Whether a place showing capacity can be seen now: the Dashboard's (its window can be seen) or the launcher's (it is open).
    /// Nothing is read, worked out or re-worded while none can.
    private var active: Bool { (visible > 0 && seen()) || launcherOpen }
    private var stale = false
    /// Read off the main thread (the app), or at once (the checks).
    private let background: Bool
    private var gathering = false, again = false
    /// The profiles were read at least once (the card says "reading" before).
    private var loaded = false
    /// While a place showing capacity is on screen, the card is worked out again every minute: time passes (a reading grows old, "now" moves)
    /// with no new file read. Only the app has one.
    private var ticker: Timer?
    /// Whether the Dashboard's window can be seen (open, not minimised, not covered): the app sets it. Nothing is read, worked out or
    /// re-worded for a window that can't be seen; what changed meanwhile is noted and taken when it can be seen again.
    var seen: () -> Bool = { true }
    /// How many times the card was worked out (a seam for the checks).
    private(set) var pushes = 0

    /// `defaults`: where the prefs live (the app's own domain). `gather`, `clock` and `calendar` are seams for the checks;
    /// `background`: the app reads the files off the main thread, a check wants the rows at once.
    /// `register`: where the billing facts are kept with their history (SubscriptionRegister.swift); nil (a check's own): not kept.
    init(defaults: UserDefaults = CapacityPrefsStore.defaults, calendar: Calendar = .autoupdatingCurrent, clock: @escaping () -> Date = { Date() },
         gather: @escaping () -> [Capacity.ProfileInput] = { Capacity.inputs(Store.load()) }, background: Bool = false,
         register: SubscriptionRegisterStore? = nil) {
        self.defaults = defaults; self.calendar = calendar; self.clock = clock; self.gather = gather; self.background = background
        self.register = register
        let p = CapacityPrefsStore.load(defaults)
        prefs = p
        model = Capacity.model([], prefs: p, now: clock(), calendar: calendar)
        recorded = model
        // (weak: the source lives in this object, so a strong reference back would keep the two alive for ever)
        weak var holder: CapacityBilling?
        source = BillingSource(edit: { key, e in holder?.apply(key, e) })
        choices = Feed(Self.choices(p))
        holder = self
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            self?.reloadPrefs()
        }
    }

    deinit {
        ticker?.invalidate()
        observer.map { NotificationCenter.default.removeObserver($0) }
        watchers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }

    // MARK: what goes in, what comes out

    /// Reads the profiles' values again (files) and pushes; the prefs are read again first. Asked when a place shows billing and
    /// when the profiles change while one is shown; at most once a few seconds (a status written by every read doesn't make it
    /// read again each time).
    func refresh(force: Bool = false) {
        let prefsChanged = loadPrefs()
        let now = clock()
        // (a clock set back makes the last reading look to be in the future: that is no age at all, and not a reason to wait)
        if !force, let g = gathered, now.timeIntervalSince(g) >= 0, now.timeIntervalSince(g) < 5 {
            if prefsChanged { push() }
            // what was asked for isn't dropped: one more reading at the end of the five seconds, however many asks came
            trailAfter(5 - now.timeIntervalSince(g))
            return
        }
        trailing?.cancel(); trailing = nil
        stale = false
        guard background else {
            inputs = gather(); held += 1
            gathered = now
            loaded = true
            syncRegister()
            push()
            return
        }
        if prefsChanged { push() }
        if gathering { again = true; return }       // one reading at a time; one more when it is done
        gathering = true
        let read = gather
        // the files are read, and the model worked out from them, off the main thread; the main one takes the result
        let atPrefs = prefs, at = now, cal = calendar
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ins = read()
            let worked = Capacity.model(ins, prefs: atPrefs, now: at, calendar: cal)
            DispatchQueue.main.async {
                guard let self else { return }
                self.inputs = ins; self.held += 1
                self.gathered = self.clock()
                self.gathering = false
                self.loaded = true
                self.syncRegister()
                // (prefs changed meanwhile: the model is worked out again from them, there)
                self.push(worked: self.prefs == atPrefs ? worked : nil)
                // (a change noted during the reading is read again only if a place can still be seen; else it is noted, and taken when one can)
                if self.again { self.again = false; if self.active { self.refresh(force: true) } else { self.stale = true } }
            }
        }
    }

    /// The one more reading asked for within the throttle's five seconds (a status notice that came a moment after the last gathering).
    private var trailing: DispatchWorkItem?
    private func trailAfter(_ delay: TimeInterval) {
        guard trailing == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.trailing = nil
            // (not in sight any more: noted, and taken when it is)
            if self.active { self.refresh(force: true) } else { self.stale = true }
        }
        trailing = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, delay), execute: item)
    }

    /// A place showing billing or capacity came on screen: read again if the profiles changed while none was (or never was read).
    func shown() {
        visible += 1
        // (a window nobody can see reads nothing: it is noted, and read when it can be seen)
        if seen() { refresh(force: stale || gathered == nil) } else { stale = true }
        startTicker()
    }

    /// The launcher opened: the numbers are made fresh for it, off the main thread, and the
    /// minute's timer runs while it is open, whether the Dashboard's window is open or not. The launcher shows the value held at once (the
    /// feeds are never emptied) and takes the new one when it is in; nothing here waits for a read. A launcher with its block switched off
    /// (Settings ▸ General ▸ Capacity ▸ In the launcher) reads nothing. Asked again while open, it does nothing more.
    func launcherShown() {
        guard !launcherOpen else { return }
        reloadPrefs()                   // (a change made by another process is taken now)
        guard prefs.launcherBlock else { return }
        launcherOpen = true
        // (as the Dashboard's place does: read at once what changed while nothing could be seen, else read again unless the last
        // reading is under five seconds old, which also words the numbers again: "read 2 min ago" is not yesterday's)
        refresh(force: stale || gathered == nil)
        startTicker()
    }

    /// The launcher closed. The timer stops unless the Dashboard's window can still be seen.
    func launcherHidden() {
        guard launcherOpen else { return }
        launcherOpen = false
        // (a minute that went by with nothing to see it is noted: the Dashboard's window, back in sight, words the card again)
        if !active { if ticker != nil { tickMissed = true }; stopTicker() }
    }

    /// Whether the launcher counts as open (a seam for the checks).
    var launcherIsOpen: Bool { launcherOpen }

    /// The minute's timer runs only while a place can be seen: the Dashboard's, while its window can be seen (not closed or covered),
    /// or the launcher, while it is open.
    private func startTicker() {
        guard background, ticker == nil, active else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
    }
    private func stopTicker() { ticker?.invalidate(); ticker = nil }
    /// Whether the minute's timer runs (a seam for the checks).
    var tickerRunning: Bool { ticker != nil }

    /// The minute's tick: time has passed (a reading grew old, "now" moved), so the card is worked out again from the profiles' values held.
    /// Not for a place nobody can see (a window that is closed or covered, with the launcher shut): it is noted, and done when it can be seen again.
    func tick() {
        guard loaded else { return }
        guard active else { tickMissed = true; stopTicker(); return }
        repush()
    }
    private var tickMissed = false

    /// The Dashboard's window came in sight or went out of it (closed, minimised, covered, on another Space).
    /// What happened while it couldn't be seen is taken now: the profiles read once if they changed, the card re-worded if only time passed.
    func windowSeenChanged() {
        guard visible > 0 else { return }
        // (out of sight: the timer stops now, not at its next minute; back in sight it starts again. An open launcher keeps it running)
        guard active else { if ticker != nil { tickMissed = true; stopTicker() }; return }
        startTicker()
        // (a first reading already under way isn't asked for twice; a change noted since it began is one more, after it)
        if stale || (gathered == nil && !gathering) { refresh(force: true) }
        else if tickMissed { repush() }
    }

    /// Time passed with the profiles as they are: the model is worked out again, off the main thread (the app), and the main one takes it
    /// and puts the words to it. (A reading of the files that lands first, or a change of the prefs, makes the one worked out here old: dropped.)
    private func repush() {
        tickMissed = false
        guard background else { push(); return }
        let ins = inputs, atPrefs = prefs, at = clock(), cal = calendar, generation = held
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let worked = Capacity.model(ins, prefs: atPrefs, now: at, calendar: cal)
            DispatchQueue.main.async {
                guard let self, self.held == generation, self.prefs == atPrefs else { return }
                self.push(worked: worked)
            }
        }
    }
    /// Counts the readings of the files taken (a worked-out model is for one of them).
    private var held = 0

    /// A place showing billing or capacity went off screen.
    func hidden() {
        visible = max(0, visible - 1)
        if !active { stopTicker() }
    }

    /// The prefs as they are stored now, pushing when they differ from the copy held (the Capacity card's choices need nothing else).
    func reloadPrefs() { if loadPrefs() { push() } }

    /// Takes the stored prefs as the copy held; true when they differ from it.
    @discardableResult private func loadPrefs() -> Bool {
        let p = CapacityPrefsStore.load(defaults)
        guard p != prefs else { return false }
        prefs = p
        return true
    }

    /// Watches the profiles' files: a change of the profiles (a name, an account) or a new read asks for a fresh gathering, while a
    /// place showing billing is on screen; otherwise the reading is marked stale and the next `shown` takes it. The app's one object
    /// does it; a check's own doesn't.
    func watch() {
        let dn = DistributedNotificationCenter.default()
        watchers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in self?.profilesChanged(force: true) })
        watchers.append(dn.addObserver(forName: Store.statusChanged, object: nil, queue: .main) { [weak self] _ in self?.profilesChanged(force: false) })
    }

    /// The profiles or their readings changed: read again while a place showing billing is on screen, else only note it.
    func profilesChanged(force: Bool) {
        // (a window nobody can see reads no file: it is noted, and the read comes when the window can be seen again)
        if active { refresh(force: force) } else { stale = true }
    }
    private var watchers: [NSObjectProtocol] = []

    /// Works the rows, the total, the choices and the card out of the model: `worked`, one made off the main thread from these same
    /// prefs, or else one made here from the profiles' values held (no file is read here).
    private func push(worked: Capacity.Model? = nil) {
        pushes += 1
        model = worked ?? Capacity.model(inputs, prefs: prefs, now: clock(), calendar: calendar)
        // (what is recorded of a disabled profile's account stays listed, and told to the register as it was: its plan is paid all the same,
        // so Billing's month total is that of the rows above it. The capacity places below take the enabled ones' model)
        recorded = inputs.allSatisfy(\.enabled) ? model : Capacity.model(inputs, prefs: prefs, now: model.at, calendar: calendar, all: true)
        let rows = Self.rows(recorded, prefs: prefs, review: reviewWords)
        source.set(accounts: rows, total: Self.total(recorded, rows: rows))
        choices.value = Self.choices(prefs)
        if loaded {
            card.value = CapacityCardBuilder.value(model, prefs: prefs, calendar: calendar)
            launcher.value = CapacityLauncherBuilder.value(model, card: card.value, calendar: calendar)
            if present.value != card.value.isShown { present.value = card.value.isShown }
            resolveRegister()
        }
    }

    // MARK: what an edit does

    private func save(_ p: CapacityPrefs) {
        prefs = p
        CapacityPrefsStore.save(p, to: defaults)
        push()
        saved()
    }

    /// Said after the choices are saved. The app's one object tells the agent at once (the agent draws the menu bar item from these choices;
    /// it would take them at its next look, within 30 s, anyway); a check's own says nothing to a real agent.
    var saved: () -> Void = {}
    nonisolated static func tellAgent() {
        DistributedNotificationCenter.default().postNotificationName(CapacityBarItem.changeNote, object: nil, userInfo: nil, deliverImmediately: true)
    }

    func apply(_ key: String, _ e: BillingEdit) {
        loadPrefs()                     // another process may have written since: edit what is stored, not an older copy
        syncRegister()                  // (and what is stored is in the register before the edit is)
        var p = prefs
        let touched: [String]
        switch e {
        case .date(let d): p.update(key) { $0.renewal = d }; touched = ["renewal"]
        case .price(let v): p.update(key) { $0.price = v }; touched = ["price"]
        // every editor goes through setCancelled: it records when it was cancelled, and Active again clears the typed end
        case .cancelled(let c): p.setCancelled(c, key: key, now: clock()); touched = ["cancelled", "cancelledAt"]
        // the capacity switch: lit counts the account in Capacity (the default, kept as no entry), off leaves it out
        case .counted(let on): p.update(key) { $0.excluded = !on }; touched = ["excluded"]
        }
        // the register first, then the prefs, then the register's word that they have it: whatever stops in between is finished at the
        // next look (syncRegister). Where it can't be written the edit still counts: it is taken in from the prefs later
        if var b = book, let store = register {
            let facts = b.edit(key, to: p.account(key), touched: touched, plan: plans[key], now: clock(), calendar: calendar)
            if store.save(b) { book = b; note("edit", [(key, facts)]) }
        }
        save(p)
        settleProjection()
    }

    // MARK: the subscription register (SubscriptionRegister.swift)

    private let register: SubscriptionRegisterStore?
    /// The register as last written; nil: none kept, or not read yet.
    private var book: SubscriptionRegister?
    /// The files are a newer version's, or can't be read: left alone, and the prefs do as they always did.
    private var registerLeftAlone = false
    /// What the resolver finds the statements disagree about, by account, and the register's revision it was asked for.
    private var disputed: [String: [String]] = [:]
    private var resolvedRevision = -1
    /// The register as written (a seam for the checks).
    var registerForChecks: SubscriptionRegister? { book }

    /// Every account's plan as the profiles' folders say it now.
    private var plans: [String: Capacity.PlanFacts] {
        inputs.reduce(into: [:]) { out, i in
            let k = Capacity.key(i.seat, profile: i.id)
            if out[k] == nil, let plan = i.plan { out[k] = plan }
        }
    }

    /// Takes in what the prefs hold and the register doesn't: everything the first time (after a copy of the bytes as they were), then
    /// only what changed. With nothing new nothing is written.
    private func syncRegister() {
        guard let store = register, !registerLeftAlone else { return }
        let data = defaults.data(forKey: CapacityPrefsStore.key)
        let stored = data.map(SubscriptionRegister.Legacy.all) ?? [:]
        var b: SubscriptionRegister
        if let book { b = book } else {
            switch store.load() {
            case .leaveAlone: registerLeftAlone = true; return
            case .register(let r): b = r
            case .none:
                // (no copy kept, nothing taken over: tried again at the next look)
                if !stored.isEmpty, let data, !store.keepBefore(data) { return }
                b = SubscriptionRegister()
            }
        }
        let done = b.sync(stored, plans: plans, now: clock(), calendar: calendar)
        if !done.isEmpty {
            guard store.save(b) else { return }
            for change in [SubscriptionRegister.Change.imported, .outside, .classified, .conflict] {
                note("\(change)", done.filter { $0.change == change }.map { ($0.key, $0.facts) }, revision: b.revision)
            }
        }
        book = b
        settleProjection()
    }

    /// What was edited and isn't in the prefs yet goes there; then the register notes that it is.
    private func settleProjection() {
        guard var b = book, let store = register else { return }
        let waiting = b.purchases.filter { $0.value.pending != nil }
        guard !waiting.isEmpty else { return }
        let stored = CapacityPrefsStore.load(defaults)
        var p = stored
        for (key, purchase) in waiting { p.set(key, purchase.pending!.prefs) }
        if p != stored { save(p) }
        // (as the prefs give it back, not as it was meant; a time of cancelling with no cancellation is nothing the old form keeps, nor is
        // a value it couldn't read: `changed` counts neither as an edit when it is only gone)
        let kept = CapacityPrefsStore.load(defaults)
        guard waiting.allSatisfy({ key, purchase in
            let meant = purchase.pending!
            return SubscriptionRegister.changed(meant, .init(kept.account(key), keeping: meant)).allSatisfy { $0 == "cancelledAt" && !meant.cancelled }
        }) else { return }
        for key in waiting.keys { b.projected(key) }
        guard store.save(b) else { return }
        book = b
        note("projected", waiting.keys.sorted().map { ($0, []) })
    }

    private func note(_ kind: String, _ changes: [(key: String, facts: [SubscriptionRegister.Fact])], revision: Int? = nil) {
        guard let store = register else { return }
        for c in changes {
            store.note(kind, revision: revision ?? book?.revision ?? 0, purchase: SubscriptionRegister.purchaseID(c.key), facts: c.facts, at: clock())
        }
    }

    /// Asks the resolver, off the main thread, what the statements come to when they changed; a disagreement shows in the account's row.
    private func resolveRegister() {
        guard background, let b = book, b.revision != resolvedRevision else { return }
        resolvedRevision = b.revision
        let pays = Dictionary(recorded.lines.map { ($0.key, $0.payment) }, uniquingKeysWith: { a, _ in a }), now = clock()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.disputed(b, payments: pays, now: now)
            DispatchQueue.main.async {
                guard let self, self.disputed != found else { return }
                self.disputed = found
                self.push()
            }
        }
    }

    /// The fields each account's statements disagree about (the library's `subscription.resolve`; off the main thread).
    nonisolated static func disputed(_ b: SubscriptionRegister, payments: [String: Capacity.Payment], now: Date) -> [String: [String]] {
        b.purchases.reduce(into: [:]) { out, e in
            guard !e.value.facts.isEmpty else { return }
            let estimates = payments[e.key].map { SubscriptionRegister.estimate($0, now: now) } ?? []
            guard let input = e.value.register(asOf: now, purpose: .coverage, estimates: estimates) else {
                reportUsage("a purchase has a statement the library can't be given"); return
            }
            let fields = usageAnswer("subscription.resolve") { try UsageRules.resolve(input) }?.needsReview.map(\.field) ?? []
            if !fields.isEmpty { out[e.key] = fields }
        }
    }

    /// One line for each account whose facts need a look the person can give them.
    private var reviewWords: [String: String] {
        guard let b = book else { return [:] }
        return b.purchases.reduce(into: [:]) { out, e in
            out[e.key] = e.value.review.lazy.compactMap { Self.words($0, calendar: self.calendar) }.first
                ?? disputed[e.key]?.first.map { "What is recorded disagrees about \($0 == "price" ? "the price" : "when this plan ends"): type it again." }
        }
    }

    nonisolated static func words(_ r: SubscriptionRegister.Review, calendar: Calendar) -> String? {
        let field = r.field == "price" ? "price" : r.field == "renewal" ? "date" : "billing choice"
        func day(_ t: String?) -> String? {
            t.flatMap(Double.init).map { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "d MMM yyyy"
                return f.string(from: Date(timeIntervalSince1970: $0)) }
        }
        switch r.code {
        case .account: return nil                      // (nothing the person can do about it here)
        case .dateMeaning: return "Nothing on this Mac says whether this plan renews or ends on that date."
        case .dateZone: return "The date was typed in another time zone: check the day."
        case .cancellation: return "Billing is on, but a cancellation was recorded\(day(r.found).map { " on \($0)" } ?? ""): check the switch."
        case .unreadable: return "The saved \(field) couldn't be read: set it again."
        case .conflict:
            let kept = r.field == "renewal" ? day(r.kept) : r.kept, found = r.field == "renewal" ? day(r.found) : r.found
            guard r.field == "price" || r.field == "renewal" else { return "The billing choice was changed in two places: check it." }
            return "The \(field) was changed in two places (\(kept ?? "none") here, \(found ?? "none") elsewhere): set the right one."
        }
    }

    /// A change in the Capacity card.
    func setChoices(_ c: CapacityChoices) {
        loadPrefs()
        var p = prefs
        if let v = Capacity.ComparedPlan(rawValue: c.compared) { p.compared = v }
        if let v = Capacity.Placement(rawValue: c.placement) { p.placement = v }
        if let v = Capacity.MenuBarItem(rawValue: c.menuBar) { p.menuBar = v }
        if CapacityPrefs.menuBarLevels.contains(c.menuBarBelow) { p.menuBarBelow = c.menuBarBelow }
        p.launcherBlock = c.launcher
        save(p)
    }

    // MARK: pure: values for the views

    /// Where the Dashboard shows the capacity card, from the card's choices (one the app has no name for is the default: the top).
    nonisolated static func placement(_ c: CapacityChoices) -> Capacity.Placement { Capacity.Placement(rawValue: c.placement) ?? .top }

    nonisolated static func choices(_ p: CapacityPrefs) -> CapacityChoices {
        CapacityChoices(compared: p.compared.rawValue, placement: p.placement.rawValue, menuBar: p.menuBar.rawValue,
                        menuBarBelow: p.menuBarBelow, launcher: p.launcherBlock, planSizes: Capacity.planSizesLine(compared: p.compared))
    }

    nonisolated static var options: CapacityOptions {
        CapacityOptions(compare: Capacity.ComparedPlan.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                        placement: Capacity.Placement.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                        menuBar: Capacity.MenuBarItem.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                        menuBarOff: Capacity.MenuBarItem.off.rawValue, levels: CapacityPrefs.menuBarLevels)
    }

    /// One row per paid account, and per plan that is not billed on its account (a gift, a promotion, with a plan shown). An
    /// account billed "none" with no plan shown isn't listed, nor one that shows no plan and has nothing to say. An account whose
    /// end has passed (`Exclusion.endPassed`), or whose record shows no paid plan any more, is an Ended row, dimmed: one line when
    /// the end was worked out or read from the record, its fields when the person typed it (so it can be undone). A price field is
    /// there only while the plan pays this month (`paysThisMonth`), which is what puts it in the total.
    /// `review`: a line for an account whose recorded facts need a look (`reviewWords`).
    nonisolated static func rows(_ m: Capacity.Model, prefs: CapacityPrefs, review: [String: String] = [:]) -> [BillingAccount] {
        m.lines.compactMap { l in
            let pay = l.payment
            var kind: BillingKind
            var date = pay.date
            switch pay.kind {
            case .noBilling: return nil
            case .organisation: kind = .organisation
            case .renews: kind = .renews
            case .ends: kind = .ends
            case .notBilled: kind = .notBilled
            case .ended: kind = .ended
            case .unknown:
                // no start date and none typed: a plan the record shows is listed (its date waits to be typed); no plan is no row
                guard l.plan?.isShown == true else { return nil }
                kind = .unknown
            }
            if case .endPassed(let end)? = l.excluded { kind = .ended; date = end }
            // plan words: its name, and "size unknown" when the usage tier doesn't say (never a guess)
            var words: [String] = []
            if kind == .organisation { words = ["Team"] }
            else {
                if let n = l.plan?.name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { words.append(n) }
                if l.plan != nil, l.weeklyMultiple == nil, kind != .ended { words.append("size unknown") }
            }
            return BillingAccount(key: l.key, name: l.label, plan: words.joined(separator: " · "), kind: kind, date: date,
                                  estimated: kind == .ended ? false : pay.estimated, price: pay.price, priceIsDefault: pay.priceIsDefault,
                                  cancelled: prefs.account(l.key).cancelled, profiles: l.profiles, since: l.plan?.startedAt,
                                  typed: prefs.account(l.key).renewal != nil, paysThisMonth: pay.pays, counted: !prefs.account(l.key).excluded,
                                  review: review[l.key])
        }
    }

    /// The month's line: the plans paying this month and the extra credits, with the paying accounts that have no price told and
    /// those whose credits aren't known this month (the last reading with credits is older: never $0).
    nonisolated static func total(_ m: Capacity.Model, rows: [BillingAccount]) -> BillingTotal? {
        guard !rows.isEmpty else { return nil }
        func names(_ keys: [String]) -> [String] { keys.compactMap { k in m.lines.first { $0.key == k }?.label } }
        // a priced plan with no renewal day yet pays nothing this month (nothing to go by): said, not left silent
        let noDay = rows.filter { $0.kind == .unknown && $0.price != nil }.map(\.name)
        // the middle of the month: any moment of it names it, whatever zone the words are said in
        return BillingTotal(month: m.spend.month.start.addingTimeInterval(m.spend.month.duration / 2), plans: m.spend.plans, credits: m.spend.credits,
                            unpriced: names(m.spend.unpriced), creditsUnknown: names(m.spend.creditsUnknown), noRenewalDay: noDay)
    }
}
