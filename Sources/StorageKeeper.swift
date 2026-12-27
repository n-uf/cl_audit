// StorageKeeper: what cl_audit's own data takes on this Mac, and the few things that are ever done about it. The app's side of Settings ▸
// General's storage cards (audit_ui's StorageInspectorView.swift): `StorageWork` looks and does, on any thread and with everything handed
// in; `StorageKeeper` runs it for the page and at the app's start.
//
// Nothing goes by itself. Over the budget, a removed profile's backups, the originals kept after a move to compact storage: each is
// counted and shown, and goes only when the person has said so on the page. What the app does on its own is
//   - at its start: reads the compact copies of originals that are still kept (two starts prove them, BackupCAS.recordStart);
//   - once a day: makes older compact backups cold (BackupRetention.daily), and puts the billing journal's past months away;
//   - in a backups folder that holds no backup yet: begins with compact storage. Where there are backups already it begins when the person
//     presses Make compact: an older cl_audit can't read it.
//
// Everything that takes a backup away or moves one runs with the lock every switch, restore, import, backup and move takes (Flows), and
// with the backups an unfinished one of them names (SessionsBackup.held) as they are at that moment. All of it goes through AppGate, so
// Uninstall can stop it before it moves the data.

import AppKit
import AppLifecycle
import audit_ui
import Combine
import Foundation
import os
import ProfileCore
import SafeFS

enum StorageWork {
    /// The ids in the profile list, the disabled profiles' too: their backups are a profile's like any other. nil when it isn't there or
    /// can't be read, a single profile in it included: then nobody's backups are called a removed profile's.
    static func profiles() -> Set<String>? { Store.loadWhole().map { Set($0.map(\.id)) } }

    /// The policy kept with the backups. What General ▸ Backups says is kept is kept here too, where that is more.
    static func policy(_ store: BackupCAS) -> BackupRetention.Policy {
        var p = BackupRetention.policy(store)
        p.keepLast = max(p.last, BackupPrefs.keepLast); p.keepDays = max(p.days, BackupPrefs.keepDays)
        return p
    }

    /// Whether the backups go to `place` now. (By the path: a folder's URL ends in a slash once the folder is there.)
    static func isChosen(_ place: URL) -> Bool { place.path == BackupPrefs.placeURL.path }

    /// `body` with nothing else moving or copying sessions, given the backups that must stay as they are.
    static func alone<T>(_ place: URL, _ body: (_ held: Set<String>) throws -> T) throws -> T {
        let lock = try Flows.takeLock()
        defer { lock.release() }
        return try body(SessionsBackup.held(place: place))
    }

    // MARK: looking

    struct Look {
        var state: StorageInspectorState
        /// The backups the page's question is about.
        var candidates: [BackupRetention.Candidate] = []
    }

    /// The backups that are folders of their own and may move to compact storage now, oldest first, and how many have to wait: named by an
    /// unfinished switch or restore, or an import's that still holds its side files (they go 30 days after it, and only from a folder).
    static func movable(_ place: URL, held: Set<String>) -> (now: [LegacyBackup], waiting: Int) {
        let all = LegacyBackup.all(place), now = all.filter { !held.contains($0.id) && !hasSideFiles($0) }
        return (now, all.count - now.count)
    }

    private static func hasSideFiles(_ b: LegacyBackup) -> Bool { var st = stat(); return lstat(b.folder + "/" + SideFiles.dirName, &st) == 0 }

    /// Everything the page shows. Looks only.
    static func look(place: URL, profiles: Set<String>?, folder: URL = Store.folder, apps: [URL] = [], now: Date = Date()) throws -> Look {
        let held = SessionsBackup.held(place: place), old = LegacyBackup.all(place)
        var note = "", store: BackupCAS?
        do { store = try BackupCAS.existing(place) } catch { note = sentence(error) }
        var out = Look(state: StorageInspectorState(budget: .init(usedBytes: 0), note: note))
        if let store {
            let p = policy(store), plan = try BackupRetention.plan(store, profiles: profiles, held: held, policy: p, now: now)
            out.candidates = plan.candidates
            out.state.budget = .init(mode: p.mode == .auto ? .auto : .ask, usedBytes: plan.physicalBytes, limitBytes: plan.budgetBytes, candidates: plan.candidates.count,
                                     reclaimableBytes: plan.reclaimableBytes, keepLast: p.last, keepDays: p.days, unreadable: plan.unreadable)
        } else {
            let p = BackupRetention.Policy(keepLast: max(5, BackupPrefs.keepLast), keepDays: BackupPrefs.keepDays)
            out.state.budget = .init(usedBytes: DiskSize.measure(old.map(\.folder))?.exclusive ?? 0, limitBytes: p.budgetBytes, keepLast: p.last, keepDays: p.days, compact: false)
        }
        // (a store that can't be opened: whose backups lie in it isn't known)
        let gone = note.isEmpty ? try BackupRetention.orphans(place: place, profiles: profiles) ?? [] : []
        out.state.orphans = gone.map { o in
            .init(id: o.profile, name: o.profile, backups: o.snapshots + o.legacy, newest: o.newest.map(day) ?? "", physicalBytes: o.physicalBytes, logicalBytes: o.logicalBytes,
                  pinned: store?.list(profile: o.profile).snapshots.contains(where: \.pinned) ?? false)
        }
        out.state.compaction = note.isEmpty ? compaction(place, store, held: held) : .stopped(note)
        out.state.place = place.path
        out.state.categories = categories(place: place, profiles: profiles, folder: folder, apps: apps, old: old, store: store)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"
        out.state.measured = "measured " + f.string(from: now)
        return out
    }

    /// Where the move to compact storage stands: what waits for the person comes first.
    private static func compaction(_ place: URL, _ store: BackupCAS?, held: Set<String>) -> StorageInspectorState.Compaction {
        let kept = store?.retired() ?? [], proved = kept.filter { $0.eligible && !held.contains($0.id) }
        func size(_ folders: [String]) -> Int64 { DiskSize.measure(folders)?.exclusive ?? 0 }
        if let store, !proved.isEmpty { return .ready(backups: proved.count, bytes: size(proved.map { store.retiredPath + "/" + $0.name })) }
        let old = movable(place, held: held)
        if !old.now.isEmpty { return .offered(backups: old.now.count, bytes: size(old.now.map(\.folder))) }
        if !kept.isEmpty { return .proving(backups: kept.count, starts: min(kept.map(\.verifiedStarts).min() ?? 0, BackupCAS.startsNeeded), needed: BackupCAS.startsNeeded) }
        guard old.waiting == 0 else {
            return .stopped("\(old.waiting) \(old.waiting == 1 ? "backup stays" : "backups stay") as \(old.waiting == 1 ? "it is" : "they are") for now: a switch, a restore or an import still needs \(old.waiting == 1 ? "it" : "them").")
        }
        return .none
    }

    private static func categories(place: URL, profiles: Set<String>?, folder: URL, apps: [URL], old: [LegacyBackup], store: BackupCAS?) -> [StorageInspectorState.Category] {
        // backups in a folder the person picked: only what is cl_audit's there
        var also: [(folder: String, as: StorageMeasure.Category)] = []
        if FolderKey.canonical(place.path) != FolderKey.canonical(folder.appendingPathComponent("backups").path) {
            let known = profiles.map { Set($0.map(BackupCAS.key)) }
            also = old.map { b in (b.folder, known.map { $0.contains(BackupCAS.key(b.profile)) ? .backupsActive : .backupsOrphaned } ?? .backupsUnclassified) }
            if BackupCAS.isStore(place) { also.append((place.path + "/" + BackupCAS.folderName, .backupsCompact)) }
            also += BackupCAS.retired(place).map { (place.path + "/" + BackupCAS.retiredName + "/" + $0.name, .backupsRetired) }
        }
        let r = StorageMeasure.measure(folder: folder, profiles: profiles, dockIconApps: apps, also: also)
        // (what the files add up to as they were: a compact backup's before it was compressed, the journal's months too)
        let backedUp = store?.list().snapshots.reduce(Int64(0)) { $0 + $1.logicalBytes }
        let journal = (try? SubscriptionRegisterStore(folder: folder.appendingPathComponent("billing", isDirectory: true)).history())?.count
        func row(_ id: String, _ name: String, _ from: [StorageMeasure.Category], listed: Int64? = nil) -> StorageInspectorState.Category? {
            let s = from.map { r[$0] }
            guard s.contains(where: { $0.files > 0 }) else { return nil }
            return .init(id: id, name: name, physicalBytes: s.reduce(0) { $0 + $1.uniquePrivateBytes }, logicalBytes: max(listed ?? 0, s.reduce(0) { $0 + $1.logicalBytes }))
        }
        return [row("compact", "Compact backups", [.backupsCompact], listed: backedUp), row("backups", "Backups in folders", [.backupsActive, .backupsUnclassified]),
                row("retired", "Originals kept for now", [.backupsRetired]), row("orphans", "Backups of removed profiles", [.backupsOrphaned]),
                row("restores", "Records of restores", [.restores]), row("billing", "Billing", [.billing], listed: journal.map(Int64.init)),
                row("history", "Limit history", [.limitHistory]), row("readings", "Shared readings", [.readingsV2]), row("apps", "Dock icon apps", [.dockIconApps]),
                row("other", "Everything else", [.other])].compactMap { $0 }
    }

    // MARK: doing, each after the person said so

    /// Moves one backup to compact storage. False: it has to stay for now.
    static func takeOver(_ old: LegacyBackup, place: URL, launch: String, now: Date = Date()) throws -> Bool {
        try alone(place) { held in
            guard !held.contains(old.id), !hasSideFiles(old), FileManager.default.fileExists(atPath: old.folder) else { return false }
            try BackupCAS(place: place).migrate(old, launch: launch, held: held, now: now)
            return true
        }
    }

    /// Deletes those of `chosen` that may still go.
    static func deleteCandidates(_ chosen: [BackupRetention.Candidate], place: URL, profiles: Set<String>?, now: Date = Date()) throws -> BackupRetention.Report? {
        let done = try alone(place) { held in
            SessionsBackup.letGo(place: place)      // (one looked at a moment ago is unpacked still, and would keep what is to be freed)
            return try BackupCAS.existing(place).map { try BackupRetention.apply(chosen, $0, profiles: profiles, held: held, policy: policy($0), confirmed: true, now: now) }
        }
        SessionsRestore.prune(now: now)             // the receipts of restores from them go too, as when one is deleted by hand
        return done
    }

    static func trashOrphan(_ profile: String, place: URL, profiles: Set<String>?, trash: (URL) throws -> Void = BackupCAS.toTrash) throws {
        try alone(place) { held in
            SessionsBackup.letGo(place: place)
            try BackupRetention.trashOrphan(profile, place: place, profiles: profiles, held: held, confirmed: true, trash: trash)
        }
        SessionsRestore.prune()
    }

    /// Moves the proved originals to the Trash. How many went; the first that couldn't is thrown, after the others.
    @discardableResult
    static func trashOriginals(place: URL, trash: (URL) throws -> Void = BackupCAS.toTrash) throws -> Int {
        try alone(place) { held in
            guard let store = try BackupCAS.existing(place) else { return 0 }
            var gone = 0, failure: Error?
            for r in store.retired() where r.eligible && !held.contains(r.id) {
                do { try store.trashRetired(r.name, confirmed: true, trash: trash); gone += 1 } catch { failure = failure ?? error }
            }
            if let failure { throw failure }
            return gone
        }
    }

    // MARK: by itself

    /// A start of the app: the copies of originals that are still kept are read whole (`launch`: this start's own name), and compact storage
    /// begins where there is nothing to move.
    static func begin(place: URL, launch: String) {
        if let store = SessionsBackup.store(place) {
            if store.retired().contains(where: { !$0.eligible }) { _ = try? store.recordStart(launch) }
        } else if isFresh(place) { _ = try? BackupCAS(place: place) }
    }

    /// No backup lies here in any form, and the folder can be begun with: cl_audit's own, or a picked one that is there now (one that isn't
    /// may be a disk that isn't plugged in: nothing is made in its place).
    static func isFresh(_ place: URL) -> Bool {
        let fm = FileManager.default, own = FolderKey.canonical(place.path) == FolderKey.canonical(BackupPrefs.defaultPlace.path)
        guard fm.fileExists(atPath: own ? place.deletingLastPathComponent().path : place.path) else { return false }
        return !fm.fileExists(atPath: place.path + "/" + BackupCAS.folderName) && LegacyBackup.all(place).isEmpty
    }

    /// The look once a day, by the policy the page shows. It takes backups away only under one that says so (`auto`, which nothing in the
    /// app sets), and then as every other step that does.
    static func daily(place: URL, profiles: Set<String>?, now: Date = Date(), stop: () -> Bool = { false }) throws {
        guard let store = try BackupCAS.existing(place) else { return }
        let p = policy(store)
        func sweep(_ held: Set<String>) throws { _ = try BackupRetention.daily(store, profiles: profiles, held: held, policy: p, now: now, stop: stop) }
        if p.mode == .auto { try alone(place, sweep) } else { try sweep(SessionsBackup.held(place: place)) }
    }

    // MARK: words

    static func day(_ d: Date) -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM yyyy"; return f.string(from: d) }

    /// An error as a sentence of its own.
    static func sentence(_ e: Error) -> String {
        let why = PlainWords.why(e)
        return why.prefix(1).uppercased() + why.dropFirst() + (why.hasSuffix(".") ? "" : ".")
    }

    /// "May go: Work · 2 Nov 2026 · 1.2 GB; …", the first eight. `name`: a profile's, by its id.
    static func words(_ c: [BackupRetention.Candidate], name: (String) -> String) -> String {
        let shown = c.prefix(8).map { "\(name($0.profile)) · \(day($0.createdAt)) · \(SessionsBackup.sizeWords($0.logicalBytes)) listed" }
        return BackupRetention.mayGo + shown.joined(separator: "; ") + (c.count > 8 ? "; and \(c.count - 8) more." : ".")
    }
}

/// Said once, from any thread: stop between two steps.
private final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    func raise() { lock.lock(); up = true; lock.unlock() }
    var isUp: Bool { lock.lock(); defer { lock.unlock() }; return up }
}

@MainActor final class StorageKeeper {
    static let shared = StorageKeeper()

    /// What the page shows; nil until the backups folder has been looked at. One feed for as long as this lives, so that a page made again
    /// goes on watching the same.
    let feed = Feed<StorageInspectorState?>(nil)
    private(set) var state: StorageInspectorState? { get { feed.value } set { feed.value = newValue } }
    /// The backups folder `state` and `candidates` are from. What the person says yes to is done there or not at all.
    private var measured: URL?
    private var candidates: [BackupRetention.Candidate] = []
    /// The backups folder as last heard of, and how often it or what is kept in it changed: a look begun before that says nothing any more.
    private var place = BackupPrefs.placeURL, round = 0
    private var watching: AnyCancellable?
    /// Something the person asked for is under way: the keys do nothing more until it is done.
    private var busy = false
    private var looking = false, again = false
    /// What the next look is to say.
    private var said: String?
    private var looked = Date.distantPast
    private var timer: Timer?
    /// This start of the app.
    private let launch = UUID().uuidString.lowercased()
    private let trash: (URL) throws -> Void

    /// `trash`: a check's own.
    init(trash: @escaping (URL) throws -> Void = BackupCAS.toTrash) {
        self.trash = trash
        let p = BackupPrefs.shared
        // (heard a turn later: a published value is told before it is kept, and everything here reads what is kept)
        watching = Publishers.CombineLatest3(p.$place, p.$last, p.$days).removeDuplicates { $0 == $1 }.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.changed() } }
    }

    /// General ▸ Backups says something else: another folder, or how many are kept. What was counted under the old choice goes at once and it
    /// is looked at again. A folder that is new here is begun with as at a start, so that its first backup is compact already: before the
    /// app's own start too (10 s after it opens), which may then begin here once more. That changes nothing: the store is there, and a
    /// start's reading of the copies counts once for a `launch`.
    private func changed() {
        let now = BackupPrefs.placeURL, moved = now.path != place.path
        place = now; round += 1; candidates = []
        guard moved else {
            // (the sizes stay true; what may go doesn't, nor a list of it that is being shown)
            state?.budget.candidates = 0; state?.budget.reclaimableBytes = 0
            if state?.note.hasPrefix(BackupRetention.mayGo) == true { state?.note = "" }
            return refresh(force: true)
        }
        state = nil; measured = nil; said = nil
        let launch = launch
        Task {
            // (one that has compact storage is shown at once: beginning there may read all its copies)
            if case .success(true) = await work({ _ in BackupCAS.isStore(now) }), StorageWork.isChosen(now) { refresh(force: true) }
            _ = await work { _ in if StorageWork.isChosen(now) { StorageWork.begin(place: now, launch: launch) } }
            if StorageWork.isChosen(now) { refresh(force: true) }
        }
    }

    // MARK: the app's start, and every few hours

    /// Once, when the app has started.
    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in Task { @MainActor in await self?.tidy() } }
        let launch = launch
        Task {
            _ = await work { _ in StorageWork.begin(place: BackupPrefs.placeURL, launch: launch) }
            await tidy()
        }
    }

    private func tidy() async {
        _ = await work { stop in try StorageWork.daily(place: BackupPrefs.placeURL, profiles: StorageWork.profiles(), stop: stop) }
        let journal = SubscriptionRegisterStore(folder: Store.folder.appendingPathComponent("billing", isDirectory: true))
        // (closed now, put away once nobody can still be writing to it)
        if case .success(.settling?) = await work({ _ in journal.rotate() }) {
            try? await Task.sleep(for: .seconds(journal.rotation.settle + 5))
            _ = await work { _ in journal.rotate() }
        }
        if state != nil { refresh(force: true) }
    }

    /// Blocking work on a queue for that, as one write of the app's: none begins once Uninstall stops the writers, and `stop` says so to
    /// one that is under way.
    private func work<T>(_ body: @escaping (_ stop: @escaping () -> Bool) throws -> T) async -> Result<T, Error> {
        let flag = StopFlag()
        // (the locks guard only the handing over: the work runs outside them, and what a result replaces is let go of outside them)
        let bodyBox = OSAllocatedUnfairLock(uncheckedState: body)
        let out = OSAllocatedUnfairLock<Result<T, Error>>(uncheckedState: .failure(LifecycleGate.Closed()))
        try? await AppGate.writers.write {
            await withTaskCancellationHandler {
                await offMain {
                    let run = bodyBox.withLockUnchecked { $0 }
                    let result = Result { try run { flag.isUp } }
                    let prev = out.withLockUnchecked { state in let was = state; state = result; return was }
                    withExtendedLifetime(prev) {}
                }
            } onCancel: { flag.raise() }
        }
        return out.withLockUnchecked { state in let result = state; state = .failure(LifecycleGate.Closed()); return result }
    }

    // MARK: the page

    /// Looks again, off the main thread. Not forced, at most once a minute: the cards ask whenever they show.
    func refresh(force: Bool = false, note: String? = nil) {
        if let note { said = note }
        if looking { again = again || force; if let note { state?.note = note }; return }
        guard force || Date().timeIntervalSince(looked) > 60 else { return }
        guard !busy else { return }
        looking = true
        let at = round, place = BackupPrefs.placeURL
        Task {
            let found = await work { _ in try StorageWork.look(place: place, profiles: StorageWork.profiles(), apps: Installer.installed().map(\.url)) }
            looking = false; looked = Date()
            if busy { return }                              // (what is under way looks again when it is done)
            guard at == round, StorageWork.isChosen(place) else { again = false; return refresh(force: true) }
            measured = place
            switch found {
            case .success(let l):
                // (a list of what may go that is still being shown stays only while the same backups may)
                let kept = BackupRetention.carried(state?.note, was: candidates, now: l.candidates)
                candidates = l.candidates
                var s = l.state
                if let note = said ?? kept, s.note.isEmpty { s.note = note }
                state = s
            case .failure(let e):
                candidates = []
                if state == nil { state = StorageInspectorState(budget: .init(usedBytes: 0), place: place.path) }
                state?.note = "Couldn't look at the storage: " + StorageWork.sentence(e)
            }
            said = nil
            if again { again = false; refresh(force: true) }
        }
    }

    /// The folder the page's numbers are from, for something the person asks for there. nil: something is under way, there are no numbers
    /// yet, or the backups go to another folder by now: then nothing is done, and that one is looked at.
    private func asked() -> URL? {
        guard !busy, state != nil, let measured else { return nil }
        guard StorageWork.isChosen(measured) else { changed(); return nil }
        return measured
    }

    /// What came of something done in `there`, for a page that may show another folder by now.
    private func words(_ s: String, _ there: URL) -> String { StorageWork.isChosen(there) || s.isEmpty ? s : "In \(tilde(there.path)): \(s)" }

    /// One thing the person asked for: `body` off the main thread, given the folder it was asked about, what came of it as the page's note,
    /// then a new look.
    private func act<T>(_ meanwhile: String, _ body: @escaping (_ place: URL) throws -> T, _ said: @escaping (T) -> String) {
        guard let there = asked() else { return }
        busy = true
        state?.note = meanwhile
        Task {
            let r = await work { _ in try body(there) }
            busy = false
            switch r {
            case .success(let v): refresh(force: true, note: words(said(v), there))
            case .failure(let e): refresh(force: true, note: words(StorageWork.sentence(e), there))
            }
        }
    }

    private static func name(_ id: String) -> String { Store.load().first { $0.id == id }.map { $0.name.isEmpty ? id : $0.name } ?? id }
    private static func count(_ n: Int) -> String { "\(n) \(n == 1 ? "backup" : "backups")" }

    var actions: StorageInspectorActions {
        StorageInspectorActions(
            showCandidates: { [weak self] in
                guard let self, !busy, !candidates.isEmpty else { return }
                state?.note = StorageWork.words(candidates, name: Self.name)
            },
            deleteCandidates: { [weak self] in
                guard let self, !candidates.isEmpty else { return }
                let chosen = candidates
                act("Deleting \(Self.count(chosen.count))…", { try StorageWork.deleteCandidates(chosen, place: $0, profiles: StorageWork.profiles()) }) {
                    $0.map { "Deleted \(Self.count($0.deleted.count)), which freed \(SessionsBackup.sizeWords($0.freedBytes))." } ?? "Nothing was deleted."
                }
            },
            inspectOrphan: { [weak self] id in
                guard let place = self?.asked() else { return }
                let own = SessionsBackup.folder(profile: id, place: place)
                let compact = place.appendingPathComponent("\(BackupCAS.folderName)/snapshots/\(id)")
                NSWorkspace.shared.activateFileViewerSelecting([own, compact].filter { FileManager.default.fileExists(atPath: $0.path) })
            },
            trashOrphan: { [weak self, trash] id in
                self?.act("Moving the backups of \(id) to the Trash…", { try StorageWork.trashOrphan(id, place: $0, profiles: StorageWork.profiles(), trash: trash) }) {
                    "The backups of \(id) are in the Trash."
                }
            },
            compact: { [weak self] in self?.compact() },
            trashOriginals: { [weak self, trash] in
                self?.act("Moving the originals to the Trash…", { try StorageWork.trashOriginals(place: $0, trash: trash) }) {
                    "\($0) \($0 == 1 ? "original is" : "originals are") in the Trash."
                }
            })
    }

    /// The move to compact storage: one backup at a time, each a step of its own (a switch or a restore gets its turn between two), then the
    /// older ones made cold. What stops it is said, with every original where it was. Another backups folder chosen meanwhile stops it too: it
    /// is asked for again there, or when the person comes back to this one.
    private func compact() {
        guard let place = asked() else { return }
        busy = true
        let launch = launch
        state?.note = ""
        Task {
            var stopped: String?, done = 0
            let found = await work { _ in StorageWork.movable(place, held: SessionsBackup.held(place: place)).now }
            let todo = (try? found.get()) ?? []
            state?.compaction = .running(done: 0, total: todo.count)
            for old in todo {
                guard StorageWork.isChosen(place) else { stopped = "The backups go to another folder now."; break }
                var tries = 0
                while true {
                    let r = await work { _ in try StorageWork.takeOver(old, place: place, launch: launch) }
                    if case .failure(let e) = r {
                        // (another flow has its turn: waited for, half a minute at most)
                        if case SwitchError.busy = e, tries < 10 { tries += 1; try? await Task.sleep(for: .seconds(3)); continue }
                        stopped = StorageWork.sentence(e)
                    }
                    break
                }
                if stopped != nil { break }
                done += 1
                state?.compaction = .running(done: done, total: todo.count)
            }
            // (an ask is all it is: only .auto deletes, and that not here)
            _ = await work { stop in try BackupCAS.existing(place)?.compactOlder(active: StorageWork.profiles(), stop: { stop() || !StorageWork.isChosen(place) }) }
            busy = false
            refresh(force: true, note: words(stopped.map { "The move to compact storage stopped, and nothing was lost: \($0)" } ?? "", place))
        }
    }
}

extension StorageInspectorCards {
    init(keeper: StorageKeeper) {
        self.init(feed: keeper.feed, actions: MainActor.assumeIsolated { keeper.actions }, appear: { MainActor.assumeIsolated { keeper.refresh() } })
    }
}
