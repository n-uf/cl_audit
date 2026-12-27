// UninstallData: how Uninstall takes cl_audit's own things away: to the Trash, where they can be put back from, each with an outcome
// of its own. What couldn't be moved is said and can be tried again; nothing is deleted in its place.
//
// Only what is provably cl_audit's goes: its data folder (settings, saved usage, the readings it shares, its billing register, its
// backups), its Dock icon apps, and in a backups folder the person chose the backups whose own manifest says they are cl_audit's, with
// the compact storage there and the originals set aside for it. The chosen folder itself, anything else in it and anything behind a link stay.

import Foundation
import os

extension Uninstall {
    /// One thing Uninstall was to take away, and what came of it.
    struct Item: Equatable {
        enum Outcome: Equatable {
            /// In the Trash.
            case trashed
            /// It wasn't there.
            case absent
            /// Still where it was, and why.
            case failed(String)
        }
        var what: String
        var url: URL
        var outcome: Outcome
        var failed: Bool { if case .failed = outcome { return true }; return false }

        /// "cl_audit's data folder (~/Library/…): you don't have permission": for the note at the end.
        var words: String {
            guard case .failed(let why) = outcome else { return what }
            return "\(what) (\(tilde(url.path))): \(why)"
        }
    }

    /// How an uninstall ended: every item's outcome, and what was kept on purpose, in words.
    struct Report {
        var items: [Item] = []
        var kept: [String] = []
        /// cl_audit.app, left in its place because something couldn't be moved: it is what tries again.
        var app: URL?
        /// Why nothing at all was done (a flow under way: Uninstall.holdFlows), or nil.
        var refused: String?
        var failed: [Item] { items.filter(\.failed) }
        var complete: Bool { refused == nil && failed.isEmpty }

        /// What to say when it isn't: each thing left, and how to go on.
        var problem: String? {
            if let refused { return refused }
            guard !complete else { return nil }
            return "Couldn't be moved to the Trash: " + failed.map(\.words).joined(separator: "; ")
                + ". Try again, or move them to the Trash yourself." + (app == nil ? "" : " cl_audit itself stays until they are gone.")
        }
    }

    /// The lock every flow that moves or copies sessions takes (Flows), once an uninstall has it: kept until this process ends, which it
    /// does after an uninstall, another try included. What such a flow is writing, and what it needs to be undone, lies in the data
    /// folder: it never goes to the Trash under one, and none starts while it goes.
    /// (the one replaced is let go outside the unfair lock, so its FlowLock isn't freed under it. That alone closes no file: `Held` is a
    /// struct with no deinit, whose files stay open and locked until its `release()`)
    static var flows: FlowLock.Held? {
        get { flowsLock.withLockUnchecked { $0 } }
        set {
            var old = newValue
            flowsLock.withLockUnchecked { swap(&$0, &old) }
            withExtendedLifetime(old) {}
        }
    }
    private static let flowsLock = OSAllocatedUnfairLock<FlowLock.Held?>(uncheckedState: nil)

    /// Takes that lock, or says why an uninstall can't start now: a backup, export, restore, import, move or switch is under way (here or
    /// in another process), or it can't be told. Nothing is touched then. With nothing at the data folder and no Claude folder to
    /// delete (`deleteConfig`, `deleteWindow`), no lock is taken: its file lies in that folder, and taking it would make the folder again.
    static func holdFlows(deleteConfig: Set<String> = [], deleteWindow: Set<String> = []) -> String? {
        guard flows == nil else { return nil }
        if deleteConfig.isEmpty, deleteWindow.isEmpty, Installer.isAbsent(Store.folder) { return nil }
        do { flows = try Flows.takeLock(); return nil }
        catch { return PlainWords.why(error) + " Nothing was uninstalled." }
    }

    /// Moves one thing to the Trash. A check gives its own: none touches the person's.
    /// (a copy is handed out, so it runs outside the lock, and the one replaced is let go outside it too)
    static var toTrash: (URL) throws -> Void {
        get { toTrashLock.withLockUnchecked { $0 } }
        set {
            var old = newValue
            toTrashLock.withLockUnchecked { swap(&$0, &old) }
            withExtendedLifetime(old) {}
        }
    }
    private static let toTrashLock = OSAllocatedUnfairLock<(URL) throws -> Void>(uncheckedState: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })

    /// `url` to the Trash (a link itself, never what it points at); looked at again afterwards, so "moved" means it is gone from here.
    static func trash(_ url: URL, _ what: String) -> Item {
        guard there(url) else { return Item(what: what, url: url, outcome: .absent) }
        do { try toTrash(url) } catch { return Item(what: what, url: url, outcome: .failed(PlainWords.why(error))) }
        return Item(what: what, url: url, outcome: there(url) ? .failed("it is still there") : .trashed)
    }

    /// The Dock icon apps, the backups in a folder the person chose, then cl_audit's own folder (last: what says which backups are its
    /// own is read from it). Each on its own: one that fails holds up no other.
    static func moveData(apps: [URL], folder: URL, places: [URL]) -> [Item] {
        apps.map { trash($0, $0.deletingPathExtension().lastPathComponent) }
            + places.flatMap { placedBackups($0, own: folder) }.map { trash($0, "Backups of cl_audit") }
            + [trash(folder, "cl_audit's data folder, with its backups")]
    }

    /// Where the person has cl_audit keep its backups (Settings ▸ General ▸ Backups), as the app's own preferences say it: the agent and
    /// a Dock icon app have preferences of their own, which don't.
    static func backupsPlace(_ defaults: UserDefaults = CapacityPrefsStore.defaults) -> URL {
        let p = defaults.string(forKey: BackupPrefs.placeKey) ?? ""
        return p.isEmpty ? BackupPrefs.defaultPlace : URL(fileURLWithPath: expand(p))
    }

    /// What in a chosen backups folder is cl_audit's: a profile's folder whole when it holds verified backups and nothing else, else
    /// each verified backup in it. None for its own folder's backups (they go with it), and never the chosen folder itself.
    static func placedBackups(_ place: URL, own: URL) -> [URL] {
        let mine = FolderKey.canonical(own.path), here = FolderKey.canonical(place.path)
        guard here != mine, !here.hasPrefix(mine + "/") else { return [] }
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: place.path)) ?? []).sorted().flatMap { profile -> [URL] in
            let dir = place.appendingPathComponent(profile)
            guard plainFolder(dir) else { return [] }
            // (a manifest that reads, names this profile and this backup: SessionsBackup.load)
            let verified = SessionsBackup.list(profile: profile, place: place).map(\.id).filter { plainFolder(dir.appendingPathComponent($0)) }
            guard !verified.isEmpty else { return [] }
            let others = Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).subtracting(verified).subtracting([".DS_Store"])
            return others.isEmpty ? [dir] : verified.sorted().map { dir.appendingPathComponent($0) }
        } + placedStore(place)
    }

    /// What compact storage keeps in a chosen backups folder: `v2`, when it says it is cl_audit's, and `.retired`, the originals set aside
    /// after they were taken over. Each whole when it holds nothing else, or else its own things one by one.
    private static func placedStore(_ place: URL) -> [URL] {
        let fm = FileManager.default
        func own(_ dir: URL, _ mine: (String) -> Bool) -> [URL] {
            guard plainFolder(dir), let all = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
            let names = all.filter { $0 != ".DS_Store" }
            return names.allSatisfy(mine) ? [dir] : names.filter(mine).sorted().map { dir.appendingPathComponent($0) }
        }
        let isOurs = BackupCAS.isStore(place)
        let store = place.appendingPathComponent(BackupCAS.folderName), aside = place.appendingPathComponent(BackupCAS.retiredName)
        let parts: Set<String> = ["store.json", "lock", "snapshots", "blobs", "staging", "policy.json", "sweep.json"]
        // (an original is known by its record beside it: BackupCAS.retired. An empty folder is only taken with the store it belongs to)
        let kept = Set(BackupCAS.retired(place).flatMap { [$0.name, $0.name + ".json"] })
        return (isOurs ? own(store) { parts.contains($0) || $0.hasPrefix(".safefs-") } : [])
            + (kept.isEmpty && !isOurs ? [] : own(aside) { kept.contains($0) || $0.hasPrefix(".safefs-") })
    }

    /// Only what failed, once more; then cl_audit itself, when nothing is left in the way.
    static func retry(_ r: Report) -> Report {
        var out = r
        out.items = r.items.map { $0.failed ? trash($0.url, $0.what) : $0 }
        if out.complete, let app = r.app { out.app = nil; out.items.append(trash(app, "cl_audit")) }
        return out
    }

    private static func there(_ url: URL) -> Bool { var st = stat(); return lstat(url.path, &st) == 0 }
    private static func plainFolder(_ url: URL) -> Bool { var st = stat(); return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR }

    // MARK: cl_audit.app in the Trash: the answer

    enum TrashAnswer: Equatable {
        /// Move Data to Trash.
        case move
        /// Keep Data.
        case keep
        /// The app came back while the question stood: nothing is done.
        case cameBack
    }

    /// Does what the person answered. Either answer ends the background agent for good and leaves with 0 (launchd starts an agent again
    /// only after another exit); an app that came back changes nothing, and the caller goes on.
    static func finish(_ answer: TrashAnswer, move: () -> Report, tell: (Report) -> Void, unregister: () -> Void, leave: (Int32) -> Void) {
        switch answer {
        case .cameBack: return
        case .move:
            let r = move()
            if !r.complete { tell(r) }
        case .keep: break
        }
        unregister()
        leave(0)
    }
}
