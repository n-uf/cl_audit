// SessionsBackupStore: a profile's backups (SessionsBackup.swift) in compact storage (BackupCAS.swift), beside those that are folders of
// their own. What a backup holds is the same in both: the folder with its backup.json. Whoever lists, restores or exports one asks
// SessionsBackup and never learns which it is.
//
// - A store is looked in first, then the folders. One backup found in both (it is being taken over, or that stopped half way) is one.
// - A new backup goes into the store where there is one; it is built as a folder all the same (SessionsBackup.make), taken in whole, and
//   stays a folder when the store won't take it. Whether there is a store is the person's choice, or a new backups folder's
//   (StorageKeeper.swift).
// - Files are read by their paths (a restore, an export), so a backup of the store is unpacked for its reader (`Unpacked`).
// - `held` names the backups no sweep, take-over or move to the Trash may touch now. Every call of BackupRetention's and of
//   BackupCAS.migrate is given it.

import Foundation
import os

extension SessionsBackup {
    /// The store of a backups place, nil when it has none (or a newer cl_audit's: its backups aren't listed, and nothing is written there).
    static func store(_ place: URL) -> BackupCAS? { try? BackupCAS.existing(place) }

    /// Whether a backup is in the store of a place; nil: there is no store there, or it can't be told (a disk that isn't plugged in, say, or
    /// a newer cl_audit's store, which may keep its backups elsewhere: that is no word that this one is gone).
    static func stored(profile: String, id: String, place: URL) -> Bool? {
        guard validProfile(profile), validID(id), BackupCAS.storeVersion(place) == BackupCAS.version else { return nil }
        var st = stat()
        if lstat(place.appendingPathComponent("\(BackupCAS.folderName)/snapshots/\(profile)/\(id)/manifest.json").path, &st) == 0 { return true }
        return errno == ENOENT ? false : nil
    }

    /// Whether a backup is there, in either form; nil when its place can't be looked at.
    static func there(profile: String, id: String, place: URL) -> Bool? {
        guard validProfile(profile) else { return nil }
        let dir = folder(profile: profile, place: place), fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent(id).path) { return true }
        if BackupCAS.isStore(place) { return stored(profile: profile, id: id, place: place) }
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue ? false : nil
    }

    /// What Show in Finder selects: the backup's folder, or its record in the store.
    static func shown(profile: String, id: String, place: URL) -> URL {
        let own = folder(profile: profile, place: place).appendingPathComponent(id)
        guard !FileManager.default.fileExists(atPath: own.path), stored(profile: profile, id: id, place: place) == true else { return own }
        return place.appendingPathComponent("\(BackupCAS.folderName)/snapshots/\(profile)/\(id)")
    }

    // MARK: making and removing

    /// A backup built as a folder, taken into the store. False: the store has nothing of it, and the folder is as it was.
    static func keep(_ partial: URL, as m: Manifest, in store: BackupCAS) -> Bool {
        var kind = BackupCAS.Kind.manual
        if case .beforeSwitch = m.kind { kind = .preSwitch }
        guard let made = try? store.ingest(tree: partial.path, profile: m.profile, id: m.id, kind: kind, createdAt: m.created) else { return false }
        if made.leftOut == 0 { return true }
        try? store.delete(m.profile, m.id)
        _ = try? store.gc(only: made.blobs)
        return false
    }

    /// Takes a backup out of the store, with what only it needed; one that isn't in it is no failure.
    static func removeStored(profile: String, id: String, place: URL) throws {
        guard let store = store(place), stored(profile: profile, id: id, place: place) == true else { return }
        // (the original in .retired is proved by this copy: with the copy gone it could never go)
        guard !store.retired().contains(where: { $0.id == id && BackupCAS.key($0.profile) == BackupCAS.key(profile) }) else {
            throw CASError.refused("its original is still kept beside the compact copy (Settings ▸ General ▸ Compact storage): that goes to the Trash first")
        }
        let blobs = (try? store.load(profile, id).blobs) ?? []
        try store.delete(profile, id)
        forgetUnpacked(profile: profile, id: id, place: place)
        // (what couldn't be cleared away now goes with the next look over the backups)
        _ = try? store.gc(only: blobs)
    }

    // MARK: listing

    /// A backup.json read from the store, for as long as the store's own record of the backup is the same file: reading one goes through
    /// the whole record, and the pages list the backups often.
    private struct Read { var number: UInt64, size: Int64, changed: timespec, manifest: Manifest }
    private static let read = OSAllocatedUnfairLock(uncheckedState: [String: Read]())

    static func listStored(profile: String, place: URL) -> [Manifest] {
        guard let store = store(place), let ids = try? store.ids(profile) else { return [] }
        return ids.compactMap { loadStored(profile, $0, store) }
    }

    static func loadStored(profile: String, id: String, place: URL) -> Manifest? {
        guard stored(profile: profile, id: id, place: place) == true, let store = store(place) else { return nil }
        return loadStored(profile, id, store)
    }

    private static func loadStored(_ profile: String, _ id: String, _ store: BackupCAS) -> Manifest? {
        var st = stat()
        guard let path = try? store.manifestPath(profile, id), lstat(path, &st) == 0 else { return nil }
        if let r = read.withLockUnchecked({ $0[path] }), r.number == st.st_ino, r.size == st.st_size, r.changed.tv_sec == st.st_mtimespec.tv_sec, r.changed.tv_nsec == st.st_mtimespec.tv_nsec { return r.manifest }
        guard let data = try? store.contents(profile, id, "backup.json", max: 256 << 20), let m = decoded(data, profile, id) else { return nil }
        let new = Read(number: st.st_ino, size: st.st_size, changed: st.st_mtimespec, manifest: m)
        let old = read.withLockUnchecked { held -> (all: [String: Read]?, one: Read?) in
            var full: [String: Read]?
            if held.count > 500 { full = held; held = [:] }
            return (full, held.updateValue(new, forKey: path))
        }
        withExtendedLifetime(old) {}            // (let go of once the lock is free)
        return m
    }

    // MARK: reading one by its paths

    /// The backups unpacked now: the last one for a while after it was asked for (a preview looks at one again and again), any other for as
    /// long as a reader holds it.
    private final class Weak { weak var it: BackupCAS.Unpacked?; init(_ u: BackupCAS.Unpacked) { it = u } }
    private struct Views {
        var open: [String: Weak] = [:]
        var last: (key: String, it: BackupCAS.Unpacked, asked: Date)?
        /// The one timer that looks whether the last one can go is under way: another backup asked for starts no second.
        var letsGo = false
        #if CL_AUDIT_TESTING
        var timersSet = 0
        #endif

        /// Takes the last one out. Whoever gets it lets go of it with the lock free: the end of an unpacked backup clears its folder away.
        mutating func takeLast() -> BackupCAS.Unpacked? {
            defer { last = nil }
            return last?.it
        }

        /// The last one, taken out, when nobody asked for it for so long.
        mutating func takeIdle(_ idle: TimeInterval) -> BackupCAS.Unpacked? {
            guard let l = last, Date().timeIntervalSince(l.asked) >= idle else { return nil }
            return takeLast()
        }
    }
    /// Held for a look or a change only, never while a disk is read or written.
    private static let views = OSAllocatedUnfairLock(uncheckedState: Views())
    /// One backup is unpacked at a time, and whoever asks for the same one, or clears it away, waits for that: the disk's work is done in
    /// this queue's turn, on the asker's own thread. Never asked for from inside itself.
    private static let unpacking = DispatchQueue(label: "cl_audit.backup.unpacking")
    /// How long the last one stays after it was last asked for: a cold one takes real room.
    static let unpackedStays: TimeInterval = 600

    private static func unpackKey(_ profile: String, _ id: String, _ place: URL) -> String { FolderKey.canonical(place.path) + "\0" + profile + "\0" + id }

    /// The backup as a folder: whoever reads its files keeps this until done. nil: it is a folder of its own already, or isn't there.
    /// Off the main thread: every file is read once.
    static func unpacked(profile: String, id: String, place: URL) throws -> BackupCAS.Unpacked? {
        guard !FileManager.default.fileExists(atPath: folder(profile: profile, place: place).appendingPathComponent(id).path),
              stored(profile: profile, id: id, place: place) == true else { return nil }
        return try unpacking.sync {
            let key = unpackKey(profile, id, place), it: BackupCAS.Unpacked
            if let u = views.withLockUnchecked({ $0.open[key]?.it }) { it = u } else {
                guard let store = try BackupCAS.existing(place) else { return nil }
                withExtendedLifetime(views.withLockUnchecked { $0.takeLast() }) {}          // (its room first)
                it = try store.unpack(profile, id)
            }
            // (`others`: what is still unpacked, held until the lock is free, so none of them ends under it)
            let (starts, others) = views.withLockUnchecked { v -> (Bool, [BackupCAS.Unpacked]) in
                let others = v.open.values.compactMap(\.it) + [v.takeLast()].compactMap { $0 }
                v.open = v.open.filter { $0.value.it != nil }
                v.open[key] = Weak(it)
                v.last = (key, it, Date())
                defer { v.letsGo = true }
                return (!v.letsGo, others)
            }
            withExtendedLifetime(others) {}
            if starts { letGoLater() }
            return it
        }
    }

    /// Lets go of the last one once nobody asked for it for so long; true: there is none any more.
    @discardableResult
    static func letGo(idle: TimeInterval) -> Bool {
        unpacking.sync {
            withExtendedLifetime(views.withLockUnchecked { $0.takeIdle(idle) }) {}
            return views.withLockUnchecked { $0.last == nil }
        }
    }

    /// Lets go of the last one unpacked from a place, whichever it is, unless a reader holds it: before anything is cleared away there, as
    /// what is unpacked keeps its contents. It is unpacked again when it is asked for again.
    static func letGo(place: URL) {
        unpacking.sync {
            let here = FolderKey.canonical(place.path) + "\0"
            withExtendedLifetime(views.withLockUnchecked { v in v.last?.key.hasPrefix(here) == true ? v.takeLast() : nil }) {}
        }
    }

    #if CL_AUDIT_TESTING
    /// How often the timer that looks whether the last one can go was set, for a check.
    static var timersSet: Int { views.withLockUnchecked { $0.timersSet } }
    #endif

    /// Sets that timer (`letsGo` is true from before this until it finds nothing left).
    private static func letGoLater() {
        #if CL_AUDIT_TESTING
        views.withLockUnchecked { $0.timersSet += 1 }
        #endif
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + unpackedStays / 2) {
            unpacking.sync {
                withExtendedLifetime(views.withLockUnchecked { $0.takeIdle(unpackedStays) }) {}
                // (whether one is left and `letsGo` in one step)
                let again = views.withLockUnchecked { v -> Bool in v.letsGo = v.last != nil; return v.letsGo }
                if again { letGoLater() }
            }
        }
    }

    private static func forgetUnpacked(profile: String, id: String, place: URL) {
        unpacking.sync {
            let key = unpackKey(profile, id, place)
            withExtendedLifetime(views.withLockUnchecked { v -> BackupCAS.Unpacked? in
                v.open[key] = nil
                return v.last?.key == key ? v.takeLast() : nil
            }) {}
        }
    }

    // MARK: what stays, whatever is swept

    /// The backups of a place that nothing may sweep, take over or move to the Trash now:
    /// - those a switch, a restore, an import or the move to the default profile that isn't finished names in its receipt;
    /// - every one made for a switch whose receipt is there and can't be read, and the one an unreadable restore's receipt still names (every
    ///   backup of its profile when not even that can be told);
    /// - every backup of a profile whose Claude window a run holds closed at this moment (SwitchMarker).
    /// Whichever place a receipt names doesn't matter: an id is one backup's. A run that begins later is held off by the lock its caller
    /// takes (Flows.takeLock), so ask with the lock held.
    static func held(place: URL) -> Set<String> {
        let fm = FileManager.default
        func inside(_ dir: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") } }
        func isThere(_ u: URL) -> Bool { var st = stat(); return lstat(u.path, &st) == 0 }
        var ids = Set<String>(), whole = Set<String>(), unread: [String] = []
        for n in inside(SwitchLedger.root) where isThere(SwitchLedger.store.url(n)) {
            guard let r = SwitchLedger.store.load(n) else { unread.append(n); continue }
            if r.unfinished, let b = r.backup { ids.insert(b) }
        }
        for r in RestoreReceipts.unfinished() { ids.insert(r.backup) }
        let store = store(place)
        let profiles = Set(inside(place).filter(validProfile) + (store.map { BackupCAS.names($0.path("snapshots")) } ?? []))
        for n in inside(RestoreReceipts.root) where isThere(RestoreReceipts.store.url(n)) && RestoreReceipts.store.load(n) == nil {
            let said = (SafeFiles.readPlain(RestoreReceipts.store.url(n).path, max: 64 << 20)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            if let b = said?["backup"] as? String, validID(b) { ids.insert(b) } else { whole.formUnion(profiles.filter { n.hasSuffix("-" + $0) }) }
        }
        for r in DefaultMoveReceipts.all() where r.open { ids.formUnion([r.backup, r.defaultBackup].compactMap { $0 }) }
        for m in SwitchMarker.all() { whole.insert(m.profile) }
        for n in unread {
            for p in profiles where n.hasSuffix("-" + p) {
                for m in list(profile: p, place: place) where m.kind == .beforeSwitch(n) { ids.insert(m.id) }
            }
        }
        for p in whole where validProfile(p) {
            ids.formUnion(inside(folder(profile: p, place: place)).filter(validID))
            if let store { ids.formUnion((try? store.ids(p)) ?? []) }
        }
        return ids
    }
}

extension SessionsRestore.Backup {
    /// The folder to read it from: its own, or, for one in compact storage, where it is unpacked now (every file is read once: off the
    /// main thread). A long reader keeps `unpacked()` meanwhile.
    var dir: URL { (try? unpacked())?.folder ?? own }
    /// Its own folder, there or not: what may be changed or taken away.
    var own: URL { SessionsBackup.folder(profile: profile, place: place).appendingPathComponent(id) }
    /// The backup as a folder to read from (SessionsBackup.unpacked): keep what this returns for as long as its files are read.
    func unpacked() throws -> BackupCAS.Unpacked? { try SessionsBackup.unpacked(profile: profile, id: id, place: place) }
}
