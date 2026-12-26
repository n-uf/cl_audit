// DefaultProfileRunner: the steps of "Make the default profile the one Claude opens directly" (DefaultProfile.swift is
// the logic, DefaultProfilePage.swift the page). It orders the moves; the writing is the restore engine's, through a
// RestoreRunner (RestoreRunner.swift) for the profile, so closing the usual window, the receipt, Stop, Finish, the sidebar
// session and Undo are the Restore page's own.
//
//   windowOnly    close both windows → back up (the old window's data, the usual app's data) → the profile becomes the
//                 usual app's (desktop = .standard, saved) → restore the old window's backup into the usual app's data
//   otherFolder   Claude Code signs into ~/.claude (Terminal; the old profile's address filled in; waits for the account to
//                 show up) → the ~/.claude profile is made (or taken) and linked → the same four steps, plus the old
//                 profile's transcripts → the old profile stays as a standby account of it, or is removed (the page)
//
// Cancel works while waiting for the sign-in and while the windows close; a stopped restore keeps what is back (Finish or
// Undo on its page). Undo (the restore's) also puts the window kind back (SettingsModel.defaultMoveUndone).

import AppKit
import Combine
import ProfileCore

final class DefaultProfileRunner: ObservableObject {
    enum Phase: Equatable {
        case ready                      // the offer
        case signingIn                  // otherFolder: Claude Code's login in Terminal, waiting for the account
        case closing                    // both windows asked to quit
        case backingUp
        case moving                     // the restore runs (its page shows the details)
        case done
        case failed(String)
        case undone
    }

    let situation: DefaultProfile.Situation
    private weak var model: SettingsModel?
    @Published private(set) var phase: Phase = .ready
    @Published private(set) var note: String?
    @Published private(set) var inner: RestoreRunner?
    @Published private(set) var record: DefaultProfile.Record?
    /// The profile that is (becomes) the default one: the old one itself, or the ~/.claude profile.
    @Published private(set) var targetID: String?
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    /// The holds on the usual window and the old profile's own window while they close and the backups are made (ClaudeWindow.swift).
    private var holds: [WindowHold] = []
    private let markName = "default-" + UUID().uuidString.prefix(8).lowercased()
    private var seatAtAsk: Seat?
    private var signInStarted: Date?

    init(situation: DefaultProfile.Situation, model: SettingsModel) {
        self.situation = situation; self.model = model
        targetID = situation.kind == .windowOnly ? situation.old.id : situation.target?.id
    }

    /// Renders only: the page at a step.
    func preview(_ p: Phase, note n: String? = nil, inner i: RestoreRunner? = nil, record r: DefaultProfile.Record? = nil, nothingToMove nothing: Bool = false) {
        phase = p; note = n; inner = i; record = r; nothingToMove = nothing
    }

    /// The restore found nothing to write (an empty old window): only the window kind changed.
    @Published private(set) var nothingToMove = false

    var isRunning: Bool {
        switch phase {
        case .signingIn, .closing, .backingUp, .moving: return true
        default: return false
        }
    }

    /// Something of the move runs now (Leave it as it is waits for it): a running phase, except a move whose restore stopped
    /// (its page's Stop, a failed write, the window opening): this page stays at .moving then, and only that restore's
    /// Finish (its own run, under the lock and its window mark) goes on.
    var underWay: Bool {
        guard isRunning else { return false }
        guard phase == .moving, let i = inner else { return true }
        switch i.phase {
        case .stopped, .left: return false
        default: return true
        }
    }

    // MARK: the entries

    private var old: AccountEntry { model?.accounts.first { $0.id == situation.old.id } ?? situation.old }
    var target: AccountEntry? { targetID.flatMap { id in model?.accounts.first { $0.id == id } } }

    /// The old profile's window data folder as it is now (expanded), and the folder its Claude Code transcripts are in.
    private var oldDataDir: String { Account(old).claudeUserDataDir ?? "" }
    private var oldCodeDir: String { Account(old).configDir }

    // MARK: going

    func start() {
        var again = false
        if case .failed = phase { again = true }
        guard phase == .ready || again, let m = model else { return }
        note = nil
        // the profiles changed since the page opened (the offer no longer applies): nothing starts
        if DefaultProfile.situation(m.accounts) == nil {
            phase = .failed("The profiles changed; open the offer again."); return
        }
        if situation.kind == .windowOnly { closeWindows(); return }
        // otherFolder: ~/.claude must be signed in first (Claude Code's own login; nothing is moved or copied)
        // (the record is read through ClaudeFiles, again only when it changed: this page is on the main thread, and
        // ~/.claude.json can be large)
        if Account.signedInSeat(configDir: "~/.claude") != nil { prepareTarget(); return }
        guard let claude = m.requireClaude() else { phase = .failed(m.noClaudeWhy); return }
        let email = old.seat?.email ?? Account.expectedEmail(configDir: old.configDir)
        let probe = AccountEntry(id: "default", name: "default", label: "DEFAULT", configDir: "~/.claude")
        let started = ClaudeLogin.startLogin(claude, account: Account(probe), email: email, creating: true)
        guard started == .opened else { phase = .failed(ClaudeLogin.loginWords(started, folder: probe.configDir)); return }
        seatAtAsk = Account.signedInSeat(configDir: "~/.claude")
        signInStarted = Date()
        phase = .signingIn
        tick(every: 2) { [weak self] in
            guard let self else { return true }
            guard self.phase == .signingIn else { return true }
            if let started = self.signInStarted, Date().timeIntervalSince(started) > 3600 {
                self.phase = .ready; self.note = "The sign-in didn't finish in an hour; start again."; return true
            }
            guard Account.signedInSeat(configDir: "~/.claude") != nil else { return false }
            AuthReturn.ended(folder: "~/.claude")          // the account is there: the page shows it for the grace (AuthReturn)
            self.prepareTarget()
            return true
        }
    }

    /// Cancel while waiting for the sign-in or for the windows to close: nothing was written, and the ~/.claude profile this
    /// page had made (or linked) for the move goes again.
    func cancel() {
        timer?.invalidate(); timer = nil
        guard phase == .signingIn || phase == .closing else { return }
        if phase == .signingIn { AuthReturn.clear(folder: "~/.claude") }          // nothing to come back to
        endHolds()
        rollbackPrepared()
        phase = .ready
        note = "Cancelled. Nothing was moved."
    }

    /// Step 1 done (or not needed): the ~/.claude profile is there, linked to the account ~/.claude is signed in to.
    func prepareTarget() {
        guard let m = model, let seat = Account.signedInSeat(configDir: "~/.claude") else { return }
        if let t = target {
            if t.seat == nil, let i = m.accounts.firstIndex(where: { $0.id == t.id }) {
                m.accounts[i] = DefaultProfile.linked(t, seat: seat); pendingLinked = true; pendingLinkedID = t.id
            }
        } else {
            switch Self.makeDefaultProfile(from: old, among: m.accounts, seat: seat) {
            case .success(let e): m.accounts.append(e); targetID = e.id; pendingCreated = true; pendingLinked = true
            case .failure(let err): phase = .failed(PlainWords.why(err)); return
            }
        }
        closeWindows()
    }
    private var pendingCreated = false, pendingLinked = false
    private var pendingLinkedID: String?

    /// Before the move began (no record yet): what step one did to the profile list is taken back, so a retry starts clean
    /// and a ~/.claude profile that was only made for this never lingers.
    private func rollbackPrepared() {
        guard record == nil, let m = model, let id = targetID else { return }
        if pendingCreated {
            m.accounts.removeAll { $0.id == id }
            targetID = situation.target?.id
        } else if pendingLinked, pendingLinkedID == id, let i = m.accounts.firstIndex(where: { $0.id == id }) {
            m.accounts[i].seat = nil
        }
        pendingCreated = false; pendingLinked = false; pendingLinkedID = nil
    }

    /// The ~/.claude profile the offer makes when there is none: named after its account, looking like the old profile.
    static func makeDefaultProfile(from old: AccountEntry, among accounts: [AccountEntry], seat: Seat) -> Result<AccountEntry, Error> {
        var d = NewAccountDraft()
        let takenIDs = Set(accounts.map(\.id) + Store.unreadIDs())
        let base = FirstRun.suggestedName(folder: "~/.claude")
        var name = base
        var n = 2
        while accounts.contains(where: { $0.name.lowercased() == name.lowercased() }) || takenIDs.contains(Store.newID(from: name, taken: [])) {
            name = "\(base) \(n)"; n += 1
        }
        d.name = name; d.color = old.color; d.share = []; d.template = old
        d.source = .existing; d.existingDir = "~/.claude"
        d.standardTaken = FolderRules.windowOwner(.standard, FolderKey.standardDataDir, among: accounts) != nil
        do { try NewAccountSetup.createOrConnect(&d) } catch { return .failure(error) }
        var e = d.entry
        var s = seat; s.linkedAt = Date(); e.seat = s
        return .success(e)
    }

    // MARK: close both windows

    /// The usual Claude window (the usual app's data, Claude Code in ~/.claude: what the default profile has after the move; it
    /// opens again only when that profile has its Claude window on) and the old profile's own window (when it has its own data folder).
    private func windowEntries() -> [AccountEntry] {
        var usual = target ?? old
        usual.desktop = .standard; usual.desktopDataDir = ""; usual.configDir = "~/.claude"
        return oldDataDir.isEmpty ? [usual] : [usual, old]
    }

    /// The windows a try before this one asked to quit and that didn't close in time (by data folder): if one closed by its own
    /// answer since, it was closed for this move.
    private var stalledKeys: Set<String> = []

    /// Checks only: false leaves every Claude window alone (a check on a Mac that has Claude open must never quit it).
    nonisolated(unsafe) static var closesWindows = true

    private func closeWindows() {
        guard Self.closesWindows, let id = targetID else { return }
        // one at a time: a switch, restore or import of either window under way holds it
        let hs = windowEntries().map { WindowHold($0, profile: id, run: markName) }
        holds = hs
        for h in hs where !h.claim() {
            endHolds(); rollbackPrepared()
            phase = .failed("Another switch or restore of one of the Claude windows is under way. Wait for it, then try again."); return
        }
        if let why = Flows.busy() { endHolds(); rollbackPrepared(); phase = .failed(why); return }
        if hs.contains(where: { !$0.isClosed }) { phase = .closing }
        var waiting = hs.count, stalled = false
        for h in hs {
            h.close(askedBefore: stalledKeys.contains(h.key), closed: { [weak self] in
                self?.stalledKeys.remove(h.key)
                waiting -= 1
                guard waiting == 0, !stalled, let self, self.holds.first === hs.first else { return }       // (not cancelled)
                self.backUp()
            }, stalled: { [weak self] in
                self?.stalledKeys.insert(h.key)
                guard !stalled else { return }
                stalled = true
                guard let self else { return }
                self.endHolds(); self.rollbackPrepared(); self.phase = .ready
                self.note = "A window didn't close; it may be asking about work under way. Answer it, then try again. Nothing was written."
            })
        }
    }

    /// The move ends before anything moved (cancelled, a window that didn't close, the backup): the marks go, and each window it
    /// closed opens again as it was (one still closing is watched a minute more, WindowHold.cancelClosing).
    private func endHolds() {
        let hs = holds
        holds = []
        for h in hs { if h.isClosing { h.cancelClosing(busy: { [weak self] in self?.holds.isEmpty == false }) } else { h.finish() } }
    }

    // MARK: back up, then move

    private func backUp() {
        guard let id = targetID else { return }
        phase = .backingUp
        let place = BackupPrefs.placeURL
        let kind = situation.kind
        let oldDir = oldDataDir, oldCode = oldCodeDir
        let windows = holds.map(\.account)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: Result<(String, String), Error> = Result {
                let lock: FlowLock.Held
                do { lock = try Flows.takeLock() } catch { throw BackupError("\(error)") }
                defer { lock.release() }
                let now = Date()
                let oldID = SessionsBackup.newID(now)
                try SessionsBackup.make(SessionsBackup.Source(profile: id, dataDir: oldDir, codeDir: oldCode),
                                        id: oldID, kind: .manual, window: true, transcripts: kind == .otherFolder, place: place, now: now)
                let usualID = SessionsBackup.newID(now.addingTimeInterval(1))
                do {
                    try SessionsBackup.make(SessionsBackup.Source(profile: id, dataDir: FolderKey.standardDataDir, codeDir: "~/.claude"),
                                            id: usualID, kind: .manual, window: true, transcripts: false, place: place, now: now.addingTimeInterval(1))
                } catch { SessionsBackup.discard(profile: id, id: oldID, place: place); throw error }
                // still closed? a window that opened meanwhile may have changed what was copied: both are taken away
                guard !windows.contains(where: ClaudeWindow.isOpen) else {
                    SessionsBackup.discard(profile: id, id: oldID, place: place); SessionsBackup.discard(profile: id, id: usualID, place: place)
                    throw BackupError("A Claude window opened during the backup; nothing was moved. Close it and try again.")
                }
                return (oldID, usualID)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let (oldID, usualID)): self.move(backup: oldID, usualBackup: usualID, place: place)
                case .failure(let err):
                    self.endHolds(); self.rollbackPrepared()
                    self.phase = .failed("The backup couldn't be made (\(PlainWords.why(err))). Nothing moved. Backups go to \(tilde(place.path)); General ▸ Backups changes that.")
                }
            }
        }
    }

    private func move(backup: String, usualBackup: String, place: URL) {
        guard let m = model, let id = targetID, let i = m.accounts.firstIndex(where: { $0.id == id }) else { return }
        let seat = Account.signedInSeat(configDir: "~/.claude")
        var r = DefaultProfile.Record(id: UUID().uuidString.lowercased(), kind: situation.kind, profile: id,
                                      oldProfile: situation.kind == .otherFolder ? situation.old.id : nil,
                                      backup: backup, backupPlace: place.path, defaultBackup: usualBackup, started: Date())
        r.oldDataDir = oldDataDir
        r.created = pendingCreated
        r.linkedSeat = pendingLinked || (situation.kind == .windowOnly && m.accounts[i].seat == nil)
        if situation.kind == .windowOnly {
            // the profile becomes the usual app's window: saved before the restore, so its entries land in the usual app's data
            r.flipped = true; r.oldDesktop = m.accounts[i].desktop; r.oldDesktopDataDir = m.accounts[i].desktopDataDir
            m.accounts[i] = DefaultProfile.moved(m.accounts[i], seat: seat)
        }
        DefaultProfile.save(r)
        record = r
        m.apply()
        holds.forEach { $0.release() }      // the restore claims the usual window itself (the holds still know what they closed)
        // a Mac whose usual app never ran has no data folder yet: an empty one, so the entries have somewhere to go
        try? FileManager.default.createDirectory(atPath: expand(FolderKey.standardDataDir), withIntermediateDirectories: true)
        let key = RestoreKey(profile: id, backup: backup, place: place.path)
        let runner = m.restoreRunner(key)
        inner = runner
        phase = .moving
        // the receipt's id goes into the record the moment the engine writes it: a quit part way still finds the restore
        runner.onReceipt = { [rid = r.id] receipt in DefaultProfile.attachReceipt(record: rid, receipt: receipt) }
        runner.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.innerChanged() } }.store(in: &cancellables)
        runner.refresh()
        // the preview is counted off the main thread: start once it is there
        tick(every: 0.3) { [weak self] in
            guard let self, self.phase == .moving else { return true }
            guard let p = runner.plan else { return false }
            if let why = p.refusal ?? runner.notYet?.words { self.fail(why); return true }
            if p.count == 0 { self.finishWithoutRestore(); return true }
            // the usual window this move closed stays closed for the restore, which opens it again when it ends; the old
            // profile's own window stays closed (its sessions now live in the usual window), unless the restore fails before
            // writing anything (fail)
            if self.holds.first?.closedByUs == true { runner.windowClosedForThis() }
            self.oldHold = self.holds.count > 1 ? self.holds[1] : nil
            self.holds = []
            runner.start()
            return true
        }
    }

    /// The restore's own page shows each step; this follows it to its end.
    private func innerChanged() {
        guard let runner = inner, var r = record else { return }
        if let rc = runner.receipt, r.receipt != rc.id { r.receipt = rc.id; record = r; DefaultProfile.save(r) }
        switch runner.phase {
        case .done, .sidebar:
            if phase == .moving, runner.receipt != nil {
                r.finished = Date(); record = r; DefaultProfile.save(r)
                phase = .done
                oldHold = nil
                model?.forgetRestore()
            }
        case .failed(let why):
            if phase == .moving { fail(why) }
        case .undone:
            if phase != .undone { phase = .undone; model?.defaultMoveUndone(r.id) }
        default: break
        }
        objectWillChange.send()
    }

    /// Nothing in the old window to move (no entries, no transcripts): only the window kind changes, and it is done.
    private func finishWithoutRestore() {
        guard var r = record else { return }
        r.finished = Date(); record = r; DefaultProfile.save(r)
        nothingToMove = true
        phase = .done
        // the usual window opens again if the move closed it; the old profile's own window stays closed
        let usual = holds.first
        holds = []
        usual?.finish()
    }

    /// The old profile's own window, closed by this move, while the restore runs: it opens again only if the restore fails
    /// before writing anything.
    private var oldHold: WindowHold?

    /// The restore refused or couldn't start before writing anything: the window kind goes back, as it was, and each window the
    /// move closed opens again (before the restore started, through the holds; once it started, the restore opens the usual
    /// one itself and the old profile's own window opens here).
    private func fail(_ why: String) {
        let nothingMoved = record.map { DefaultProfile.restoreFor($0) == nil } ?? true
        if let m = model, let r = record, nothingMoved { m.defaultMoveUndone(r.id, quiet: true) }
        endHolds()
        if nothingMoved { oldHold?.finish() }
        oldHold = nil
        phase = .failed(why)
    }

    /// "Undo this move": the restore's Undo; its end puts the window kind back. Not once the old profile was kept as a
    /// standby account or removed.
    func undo() {
        if let r = record, let why = DefaultProfile.undoRefusal(r) { note = why; return }
        inner?.undo()
    }

    /// The move can't be undone any more (the old profile was kept as a standby account or removed).
    var undoRefused: String? { record.flatMap { DefaultProfile.undoRefusal($0) } ?? (oldRemoved ? DefaultProfile.undoRefusalWords(removed: true) : nil) }

    /// The old profile is gone from the list (removed from the remove flow).
    private var oldRemoved: Bool {
        situation.kind == .otherFolder && phase == .done && model?.accounts.contains { $0.id == situation.old.id } == false
    }

    /// The old profile has been dealt with (kept as a standby account, or removed): the page's last step is done.
    var oldDone: Bool { oldHandled || record?.oldHandled != nil || oldRemoved }

    // MARK: what the old profile becomes (otherFolder)

    /// The old profile may stay as a standby account of the default profile: another account than the default's.
    var canKeepOldAsStandby: Bool {
        guard situation.kind == .otherFolder, let t = target, let s = old.seat, s.email != nil else { return false }
        return Self.mayKeep(s, on: t)
    }

    /// The old profile's account may stand by on `t`: `t` doesn't have that seat, by the one owner rule (in use or standing
    /// by, one remembered by its address included), and joining it to `t`'s list as StandbyTidy keeps it (one entry per
    /// seat, never the account in use: StandbyTidy.merge) adds an entry. The same account id in another organisation is
    /// another seat, so it may.
    static func mayKeep(_ s: Seat, on t: AccountEntry) -> Bool {
        guard !t.has(s) else { return false }
        let before = StandbyTidy.merge([], into: t.standby, inUse: t.seat)
        let after = StandbyTidy.merge([StandbyAccount(email: s.email ?? "", seat: s, id: "keep")], into: t.standby, inUse: t.seat)
        return after.count > before.count
    }

    /// `e`'s standby list once the old profile's own standby accounts join it: StandbyTidy.merge (each seat once, never `e`'s
    /// account in use), after leaving out one the one owner rule says `e` has already (an entry remembered by its address,
    /// or `e`'s account in use known by its address), so the next tidy changes nothing.
    static func merged(_ old: [StandbyAccount], into e: AccountEntry) -> [StandbyAccount] {
        let incoming = old.filter { q in
            !(e.seat.map { q.identity.sameAccount(AccountIdentity($0)) } ?? false) && !e.standby.contains { $0.identity.sameAccount(q.identity) }
        }
        return StandbyTidy.merge(incoming, into: e.standby, inUse: e.seat)
    }

    /// Keep it: the default profile remembers the old one's account as a standby account (signed out there: switching to it
    /// signs it in on the default profile's folder), and the old profile leaves the list. Its own standby accounts go along.
    /// The old profile's folder, with its sessions, settings and sign-in, stays exactly as it is and is never offered for
    /// the Trash; only the folders an earlier cl_audit made for its standby sign-ins join the default profile's Folders from
    /// before. Nothing is moved, copied or signed out.
    /// The default profile's leftovers once the old profile is kept as a standby account: its own, plus only the folders an
    /// earlier cl_audit made for the old profile's standby sign-ins; never the old profile's own folder (its sessions,
    /// settings and CLAUDE.md stay exactly as they are) nor the default's.
    static func leftovers(of old: AccountEntry, into e: AccountEntry) -> [String] {
        var out = e.leftoverFolders
        for d in old.leftoverFolders where !out.contains(d) && !FolderKey.overlaps(d, e.configDir) && !FolderKey.overlaps(d, old.configDir) {
            out.append(d)
        }
        return out
    }

    func keepOldAsStandby() {
        guard canKeepOldAsStandby, let m = model, let t = target, let ti = m.accounts.firstIndex(where: { $0.id == t.id }),
              let s = old.seat else { return }
        let st = Store.lastStatus(of: old)
        var e = m.accounts[ti]
        e.standby.append(StandbyAccount(email: s.email ?? "", seat: Seat(account: s.account, organization: s.organization, email: s.email),
                                        plan: st?.plan, lastInUse: Date(), lastWeek: st?.weekly, lastWeekResets: st?.weeklyResets))
        // its own standby accounts go along, each once (one account, one standby list), never the default's account in use
        e.standby = Self.merged(old.standby, into: e)
        e.leftoverFolders = Self.leftovers(of: old, into: e)
        m.accounts[ti] = e
        m.remove(old.id)
        m.apply()
        if var r = record { r.oldHandled = "standby"; record = r; DefaultProfile.save(r) }
        oldHandled = true
        note = "\(old.name)'s account now stands by on \(e.name), signed out. \(tilde(expand(old.configDir))) stays exactly as it is, with its sessions and settings."
        objectWillChange.send()
    }

    /// Remove it: the existing remove flow (it signs its own folder out with `claude auth logout`, and asks about deleting it).
    func removeOld() {
        guard let m = model else { return }
        m.askRemove(old.id)         // the sheet asks; once it is removed (SettingsModel.removeAccount) the move can't be undone
    }
    @Published private(set) var oldHandled = false

    // MARK: timer

    private func tick(every s: TimeInterval, _ step: @escaping () -> Bool) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: s, repeats: true) { [weak self] t in
            if step() { t.invalidate(); if self?.timer === t { self?.timer = nil } }
        }
    }

    deinit { timer?.invalidate() }
}

extension SettingsModel {
    /// The restore of a default-profile move was undone (or never started): the window kind and link go back, the profile the
    /// move made goes. Everything else about the profile is as it is.
    func defaultMoveUndone(_ recordID: String, quiet: Bool = false) {
        guard var r = DefaultProfile.all().first(where: { $0.id == recordID }), r.undone == nil, r.leftAsIs == nil else { return }
        if DefaultProfile.undoRefusal(r) != nil { return }
        // files were written and the restore wasn't undone: the window kind stays with them (Finish or Undo on the restore's page)
        if let rc = DefaultProfile.restoreFor(r), rc.undone == nil { return }
        if let i = accounts.firstIndex(where: { $0.id == r.profile }) {
            if r.created { accounts.remove(at: i); refreshFirstRun(); if selection == r.profile { selection = accounts.first?.id } }
            else { accounts[i] = DefaultProfile.reverted(accounts[i], r) }
        }
        r.undone = Date()
        DefaultProfile.save(r)
        apply()
        if !quiet { message = "Undid the move to the default profile" }
    }

    /// "Leave it as it is" on the card "The move stopped" (DefaultProfile.leaveAsIs): refused while the move runs; a Restore
    /// page kept on its restore then shows it left. Its words go in the message line (the card goes with the open move).
    func defaultMoveLeft(_ recordID: String) {
        if let d = defaultProfile, d.underWay { message = "The move to the default profile is under way. Wait for it to end."; return }
        let rc = DefaultProfile.all().first { $0.id == recordID }.flatMap(DefaultProfile.restoreFor)?.id
        do {
            let words = try DefaultProfile.leaveAsIs(recordID)
            if let rc { restoreLeft(rc) }
            if !words.isEmpty { message = words }
        } catch { message = PlainWords.why(error) }
        objectWillChange.send()
    }
}
