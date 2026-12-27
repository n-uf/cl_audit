// SessionsReceipts: what the restores, and the moves to the default profile, wrote down about themselves, and the questions the other
// flows ask of it: what stopped half way, which backup a restore read from, whether an Undo still applies. Only the records: a run, an
// Undo and a page's words are the flows' own (SessionsRestore.swift, DefaultProfile.swift), so a backup or a re-point can ask here
// without reaching them.

import Foundation
import os
import ProfileCore

enum RestoreReceipts {
    /// Where restores keep their receipts.
    static var root: URL { Store.folder.appendingPathComponent("restores") }

    // MARK: the receipt

    /// What a run put back, for Undo and for finishing it. The header is receipt.json; the steps are journal.jsonl.
    struct Receipt: StoredReceipt, Equatable {
        struct Step: Equatable {
            enum Kind: String, Codable { case entry, tasks, transcript, file, dir, setup, config }
            /// A file of the Claude window's (written and taken back only while it is closed).
            var inWindow: Bool { kind == .entry || kind == .tasks || kind == .config }
            var kind: Kind
            var path: String
            var sha: String?
            var bytes: Int64
            var done = false
            /// An Undo has dealt with it for good: taken back, already gone, or left because it changed since. Only a
            /// restored transcript a running session held stays unsettled, for the next Undo.
            var settled = false
        }
        var id: String
        var profile: String
        var dataDir: String
        var codeDir: String
        var backup: String
        var backupPlace: String
        var target: SeatID?
        var started: Date
        var planned = 0                     // files to write when it started (more when it was finished later)
        var finished: Date?
        var undone: Date?
        /// "Leave it as it is": the person closed it as it stands (nothing written, moved or deleted; Finish and Undo no
        /// longer apply).
        var leftAsIs: Date?
        var stopped: String?                // why it stopped, when it did
        var problems: [String] = []
        var sidebar: SidebarPlan?
        var changed: [String] = []          // there and different: left as they were (capped)
        var changedCount = 0
        var inUse: [String] = []
        var inUseCount = 0
        var deletedCount = 0
        var partialCount = 0                // shorter copies of a backup file that were there: left as they were
        var undoLeft = 0                    // an Undo left this many restored transcripts in place (a session holds them): it is still open
        var importedFrom: String?           // an import: the export file's name (the receipt is then "Undo last import")
        var sessionsAdded = 0               // an import: the sessions (transcripts) it added, for the Sessions card
        var entriesAdded = 0                // an import: the Code-tab entries it added (never counted as sessions)
        var setupAdded: [String] = []       // Claude Code's setup it added, by unit ("skill foo", "CLAUDE.md"): what Undo takes back, listed
        var configAdded = false             // it added the window's claude_desktop_config.json (MCP settings)
        var tasksAdded: [String] = []       // an import: the scheduled tasks it added, paused, by name (turned on in the window; the first 200)
        var tasksAddedCount = 0             // …all of them
        var tasksRisky = 0                  // …of them, with permission checks off, approved permissions or a carried mode
        var steps: [Step] = []              // from the journal

        private enum CodingKeys: String, CodingKey {
            case id, profile, dataDir, codeDir, backup, backupPlace, target, started, planned, finished, undone, leftAsIs, stopped, problems,
                 sidebar, changed, changedCount, inUse, inUseCount, deletedCount, partialCount, undoLeft, importedFrom, sessionsAdded, entriesAdded,
                 setupAdded, configAdded, tasksAdded, tasksAddedCount, tasksRisky
        }

        /// Wrote something and neither finished, was undone nor was left as it is: Undo applies, and so does finishing it.
        var unfinished: Bool { undone == nil && finished == nil && leftAsIs == nil && !steps.isEmpty }
        var back: Int { steps.filter { $0.done && $0.kind != .dir }.count }
        /// Written down but not marked done and not checked (a window file while the window was open): probably there, and
        /// Undo takes it back if it is exactly what the step says; not counted in `back`.
        var unchecked: Int { steps.filter { !$0.done && $0.kind != .dir }.count }
        /// Window files this receipt still has to answer for: entry and task steps an Undo hasn't settled yet. A second Undo
        /// with only transcripts left never needs the window.
        var windowTouched: Bool { steps.contains { $0.inWindow && !$0.settled } }
    }

    /// A line of the journal.
    struct Event: Codable {
        var op: String                      // intent, done, gone
        var kind: Receipt.Step.Kind?
        var path: String
        var sha: String?
        var bytes: Int64?
    }

    /// The restores' receipts: restores/<id>/receipt.json, the header (`store.load` reads it alone, no journal: enough to tell
    /// whether a restore is unfinished), and journal.jsonl beside it, the steps (`load` folds them in).
    static var store: ReceiptStore<Receipt> {
        ReceiptStore(root: root, layout: .folders(file: "receipt.json"), validID: SessionsSupport.validReceiptID, idMustMatch: true, journalFile: "journal.jsonl")
    }

    /// The receipt with its steps (from the journal).
    static func load(_ id: String) -> Receipt? {
        guard var r = store.load(id) else { return nil }
        r.steps = steps(id)
        return r
    }

    private static func steps(_ id: String) -> [Receipt.Step] {
        var out: [Receipt.Step] = []
        for e in store.events(id, of: Event.self) {                         // (a line cut short by a crash is skipped)
            switch e.op {
            case "intent": out.append(Receipt.Step(kind: e.kind ?? .file, path: e.path, sha: e.sha, bytes: e.bytes ?? 0))
            case "done": if let i = out.lastIndex(where: { $0.path == e.path }) { out[i].done = true; if let h = e.sha { out[i].sha = h } }
            case "gone": out.removeAll { $0.path == e.path && !$0.done }
            case "settled": if let i = out.lastIndex(where: { $0.path == e.path }) { out[i].settled = true }
            default: break
            }
        }
        return out
    }

    /// The journal beside a receipt, opened to append (one line written down before each file).
    static func openJournal(_ id: String) -> Journal<Event>? { store.journal(id, of: Event.self) }

    /// Every restore, newest first (the store's order: two started in one second in the order they were made).
    static func receipts() -> [Receipt] {
        store.list().map(withSteps)
    }

    /// Restores that wrote something and neither finished, were undone nor were left as they are, newest first (every
    /// profile's, or one's). Only the headers of the others are read: the journal of a long finished restore is never folded
    /// for this.
    static func unfinished(profile: String? = nil) -> [Receipt] {
        store.list()
            .filter { $0.finished == nil && $0.undone == nil && $0.leftAsIs == nil && (profile == nil || $0.profile == profile) }
            .map(withSteps).filter(\.unfinished)
    }

    /// A header with its steps from the journal (what `load` reads).
    private static func withSteps(_ h: Receipt) -> Receipt {
        var r = h
        r.steps = steps(h.id)
        return r
    }

    /// Every restore's header, newest first (no journals read).
    static func headers() -> [Receipt] { store.list() }

    /// Why a restore, an import, their Undo or a folder pick of this profile may not start, or nil: another restore of it stopped half
    /// way. `except`: the receipt of the restore the caller is itself finishing or undoing.
    static func restoreBlocker(profile: String, except id: String? = nil) -> String? {
        halfWay(profile: profile, except: id).map { "A restore of this profile stopped half way on \(SessionsSupport.dateWords($0.started)). Finish it or undo it first." }
    }

    /// The newest restore of this profile that stopped half way, but for `except`.
    static func halfWay(profile: String, except id: String? = nil) -> Receipt? { unfinished(profile: profile).first { $0.id != id } }

    // MARK: old receipts

    /// Finished, undone and left-as-it-is restores' receipts go when their backup is gone or after 30 days, whichever first.
    /// One that wrote something and neither finished, was undone nor was left as it is is never taken away; nor one started
    /// in the last hour (it may be running). `backupExists`: whether a backup is there, nil when its place can't be looked at.
    /// `onRetire`: an import's receipt is about to go, and what was kept beside its backup for its Undo goes with it.
    static func prune(profile: String?, now: Date, backupExists: (_ profile: String, _ id: String, _ place: URL) -> Bool?,
                      onRetire: (_ restore: String, _ backup: SessionsBackupRef) -> Void) {
        let fm = FileManager.default
        for n in store.ids() {
            guard let h = store.load(n), profile == nil || h.profile == profile else { continue }
            if h.finished == nil && h.undone == nil && h.leftAsIs == nil {
                if !(load(n)?.steps.isEmpty ?? true) || now.timeIntervalSince(h.started) < 3600 { continue }
            }
            // half undone: Undo again still has files to take back (it needs no backup); not once it was left as it is
            if h.undone == nil, h.leftAsIs == nil, h.undoLeft > 0 { continue }
            let end = h.finished ?? h.undone ?? h.leftAsIs ?? h.started
            // gone only when the place can be looked at (its folder for this profile, or the store there) and the backup isn't in either
            // form: a place on a disk that isn't plugged in says nothing
            let b = SessionsBackupRef(profile: h.profile, id: h.backup, place: URL(fileURLWithPath: h.backupPlace))
            if backupExists(b.profile, b.id, b.place) == false || now.timeIntervalSince(end) > 30 * 86400 {
                // (an import's side files go with it: SessionsSideApply.swift)
                if h.importedFrom != nil { onRetire(n, b) }
                try? fm.removeItem(at: store.folder(n))
            }
        }
    }
}

/// A receipt written by an earlier build has fewer keys: every one that has a default is read if present, else defaulted
/// (the synthesized decoding would fail on the first missing one, and an unreadable header drops the receipt).
extension RestoreReceipts.Receipt {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), profile: try c.decode(String.self, forKey: .profile),
                  dataDir: try c.decode(String.self, forKey: .dataDir), codeDir: try c.decode(String.self, forKey: .codeDir),
                  backup: try c.decode(String.self, forKey: .backup), backupPlace: try c.decode(String.self, forKey: .backupPlace),
                  target: try c.decodeIfPresent(SeatID.self, forKey: .target), started: try c.decode(Date.self, forKey: .started))
        planned = try c.decodeIfPresent(Int.self, forKey: .planned) ?? 0
        finished = try c.decodeIfPresent(Date.self, forKey: .finished)
        undone = try c.decodeIfPresent(Date.self, forKey: .undone)
        leftAsIs = try c.decodeIfPresent(Date.self, forKey: .leftAsIs)
        stopped = try c.decodeIfPresent(String.self, forKey: .stopped)
        problems = try c.decodeIfPresent([String].self, forKey: .problems) ?? []
        sidebar = try c.decodeIfPresent(SidebarPlan.self, forKey: .sidebar)
        changed = try c.decodeIfPresent([String].self, forKey: .changed) ?? []
        changedCount = try c.decodeIfPresent(Int.self, forKey: .changedCount) ?? 0
        inUse = try c.decodeIfPresent([String].self, forKey: .inUse) ?? []
        inUseCount = try c.decodeIfPresent(Int.self, forKey: .inUseCount) ?? 0
        deletedCount = try c.decodeIfPresent(Int.self, forKey: .deletedCount) ?? 0
        partialCount = try c.decodeIfPresent(Int.self, forKey: .partialCount) ?? 0
        undoLeft = try c.decodeIfPresent(Int.self, forKey: .undoLeft) ?? 0
        importedFrom = try c.decodeIfPresent(String.self, forKey: .importedFrom)
        sessionsAdded = try c.decodeIfPresent(Int.self, forKey: .sessionsAdded) ?? 0
        entriesAdded = try c.decodeIfPresent(Int.self, forKey: .entriesAdded) ?? 0
        setupAdded = try c.decodeIfPresent([String].self, forKey: .setupAdded) ?? []
        configAdded = try c.decodeIfPresent(Bool.self, forKey: .configAdded) ?? false
        tasksAdded = try c.decodeIfPresent([String].self, forKey: .tasksAdded) ?? []
        tasksAddedCount = try c.decodeIfPresent(Int.self, forKey: .tasksAddedCount) ?? tasksAdded.count
        tasksRisky = try c.decodeIfPresent(Int.self, forKey: .tasksRisky) ?? 0
    }
}

/// The moves to the default profile (DefaultProfile.swift says what one is).
enum DefaultMoveReceipts {
    enum Kind: String, Codable { case windowOnly, otherFolder }

    // MARK: the record (what Undo puts back besides the files)

    struct Record: StoredReceipt, Equatable, Identifiable {
        var id: String
        var kind: Kind
        var profile: String                 // the profile that is (or becomes) the default one
        var oldProfile: String?             // otherFolder: the profile whose window and sessions moved
        var flipped = false                 // `profile`'s window kind was changed from oldDesktop
        var oldDesktop: DesktopMode = .separate
        var oldDesktopDataDir = ""
        var linkedSeat = false              // the move linked `profile` to the account ~/.claude is signed in to
        var created = false                 // the move made `profile` (a ~/.claude profile there was none of)
        var oldDataDir = ""                 // the window data folder that was moved from (expanded)
        var backup: String                  // the backup of the old window's data, under `profile`'s backups
        var backupPlace: String
        var defaultBackup: String?          // the backup of the usual app's own data made first
        var started: Date
        var receipt: String?                // the restore's receipt
        var finished: Date?
        var undone: Date?
        /// otherFolder: what became of the old profile after the move ("standby" or "removed"). From then on the move can't
        /// be undone: Undo would take a profile or a folder away that now holds the only copy of something.
        var oldHandled: String?
        /// A stopped move closed as it stood (leaveAsIs): what it did stays, nothing was undone.
        var leftAsIs: Date?

        /// The move changed something (the window kind, a link, a new profile) or wrote a receipt, and is neither finished,
        /// undone nor left as it is: the card must say so.
        var open: Bool { undone == nil && finished == nil && leftAsIs == nil && (flipped || linkedSeat || created || receipt != nil) }
    }

    static var folder: URL { Store.folder.appendingPathComponent("default-moves") }

    /// The moves' records: default-moves/<id>.json.
    static var store: ReceiptStore<Record> { ReceiptStore(root: folder, layout: .flat) }

    static func save(_ r: Record) {
        try? store.save(r)
        // save() also runs on the restore's thread (attachReceipt) while the cards read all() on the main one
        forgetCache()
    }

    private struct Kept {
        var list: (stamp: Date?, list: [Record])?
        var forgotten = 0                   // forgetCache() bumps it: a read under way then keeps nothing
    }
    /// The records, kept until the folder changes: the cards that ask are drawn every few seconds.
    private static let kept = OSAllocatedUnfairLock(uncheckedState: Kept())

    static func all() -> [Record] {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
        let (hit, started) = kept.withLockUnchecked { ($0.list, $0.forgotten) }
        if let c = hit, c.stamp == stamp { return c.list }
        // oldest first, in the order they were made (the store's: started, then its first-save key): standing() takes the last,
        // unfinished() the newest open; the file names are UUIDs, so their order said nothing
        let list: [Record] = store.list().reversed()
        let old = kept.withLockUnchecked { k -> (stamp: Date?, list: [Record])? in
            guard k.forgotten == started else { return nil }
            let was = k.list; k.list = (stamp, list); return was
        }
        withExtendedLifetime(old) {}
        return list
    }

    /// Forgets the kept records (a check that changes the folder under it).
    static func forgetCache() {
        let old = kept.withLockUnchecked { k -> (stamp: Date?, list: [Record])? in
            let was = k.list; k.list = nil; k.forgotten += 1; return was
        }
        withExtendedLifetime(old) {}
    }

    static func record(forReceipt id: String) -> Record? { all().first { $0.receipt == id } }

    /// Writes the restore's receipt id into the move's record, the moment the engine first writes the receipt (a crash or
    /// quit after that still finds the restore, to Finish or Undo). Called from the restore's thread: disk only.
    static func attachReceipt(record id: String, receipt: String) {
        forgetCache()
        guard var r = all().first(where: { $0.id == id }), r.receipt != receipt else { return }
        r.receipt = receipt
        save(r)
    }

    /// The restore that belongs to a move: the one its record names, else, for a crash between the engine's first write and
    /// the record's, the restore of this profile that read the move's backup.
    static func restoreFor(_ r: Record) -> RestoreReceipts.Receipt? {
        if let id = r.receipt, let h = RestoreReceipts.store.load(id) { return h }
        return RestoreReceipts.headers().first { $0.profile == r.profile && $0.backup == r.backup }
    }

    /// A move that is open: it changed the profile (or wrote files) and wasn't finished or undone, e.g. cl_audit quit part
    /// way. The card sends the user to that restore's Finish or Undo when files were written, and offers "Put it back" only
    /// when none were.
    static func unfinished(involving profile: String? = nil) -> Record? {
        for var r in all().reversed() where r.open && (profile == nil || r.profile == profile || r.oldProfile == profile) {
            // its restore was finished from the Restore page (after a restart, say): the move is done, the record catches up
            if let rc = restoreFor(r), rc.finished != nil, rc.undone == nil {
                r.receipt = rc.id; r.finished = rc.finished; save(r)
                continue
            }
            return r
        }
        return nil
    }

    /// Why this move can't be undone any more, or nil: its old profile was kept as a standby account or removed.
    static func undoRefusal(_ r: Record) -> String? {
        r.oldHandled.map { undoRefusalWords(removed: $0 == "removed") }
    }

    static func undoRefusalWords(removed: Bool) -> String {
        "The old profile was \(removed ? "removed" : "kept as a standby account"), so this move can't be undone from here. Its backup is listed under Sessions in the default profile's settings."
    }

    /// The same, for a restore receipt (the engine's refusal of Undo).
    static func undoRefusal(receipt id: String) -> String? { record(forReceipt: id).flatMap(undoRefusal) }

    /// The old profile was removed (the remove flow): a standing move that carried it over can't be undone any more.
    static func noteOldRemoved(profile id: String) {
        for var r in all() where r.oldProfile == id && r.undone == nil && r.oldHandled == nil { r.oldHandled = "removed"; save(r) }
    }

    /// The move this profile's window data came with, still standing (not undone): the import made into the old window
    /// before it has been carried over; its own Undo would only change the old window's folder.
    static func standing(profile: String) -> Record? { all().last { $0.profile == profile && $0.receipt != nil && $0.undone == nil } }
}
