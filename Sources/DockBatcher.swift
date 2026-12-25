// DockBatcher: many changes to the Dock's lists as one write and one restart, and the caution needed before believing that an icon left it.
//
//   DockBatchPlanner      pure: a batch of operations and the lists as they are -> the lists as they should be
//   DockVanishQuarantine  pure: icons gone from the Dock, look by look -> which were really taken out, and which looks to distrust
//   DockBatchReconciler   the batch applied through a backend, under a lock file: at most one write and one restart, unless the Dock
//                         dropped the change
//
// Nothing here knows the real Dock: its backend reads, writes and restarts. A batch says what the lists should become, never how to edit
// them, so applying it to lists that already match changes nothing. That is also how a restart is checked: the batch is applied to what
// the Dock kept, and it held when nothing is left to change.

import Darwin
import Foundation

// MARK: - The lists

/// One tile of the Dock's lists.
struct DockEntry: Equatable, Sendable {
    /// nil: the Dock hasn't stamped the tile with one yet.
    var bundleID: String?
    /// As stored, or a file URL. Empty for a tile that is no app (a spacer): no operation ever matches it.
    var path: String
    /// Which picture the tile carries: a renewed tile has a higher one. The backend keeps it with the tile.
    var revision: Int = 0
}

/// The Dock's two lists of apps: pinned (persistent-apps) and recently used (recent-apps).
struct DockLists: Equatable, Sendable {
    var pinned: [DockEntry]
    var recent: [DockEntry] = []
}

/// How two spellings of an app's place are compared: absolute, no trailing slash, any case, a file URL like its path. Text only, the disk
/// isn't asked, so it is the same everywhere. "" is no place at all.
enum DockPath {
    static func key(_ path: String) -> String {
        var text = path
        if text.lowercased().hasPrefix("file://") { text = URL(string: text)?.path ?? String(text.dropFirst("file://".count)) }
        var parts: [Substring] = []
        for part in text.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return parts.joined(separator: "/").lowercased()
    }
}

// MARK: - The operations

/// What an arrangement does with the pins of the standard Claude app.
enum DockClaudeMode: String, CaseIterable, Sendable {
    /// Exactly one, just before the icons (or where it is, when the icons aren't kept together).
    case one
    case none
    /// Left as they are.
    case leave
}

/// One wish about the Dock. The bundle id is an app's handle: a tile with the same one is that app's wherever it points, so an app that
/// was renamed keeps its tile's place. Without one on either side, the path decides.
enum DockBatchOperation: Equatable, Sendable {
    /// Pinned once. A pin already there stays in its place; a new one goes after `afterPath` ("": first; nil or not pinned: last).
    case pin(bundleID: String?, path: String, afterPath: String?)
    /// In neither list.
    case unpin(bundleID: String?, path: String)
    /// A fresh tile for a pinned app whose picture changed: its revision becomes at least `revision`. Naming the revision is what makes
    /// repeating the operation harmless, so each later picture of the same app needs a higher one. An app that isn't pinned stays so.
    case renew(bundleID: String?, path: String, revision: Int = 1)
    /// `iconsTogether`: the apps in `orderedPaths` pinned side by side in this order, where the first of them was. Otherwise only the Claude
    /// pins are looked after.
    case arrange(orderedPaths: [String], claudePath: String?, claudeMode: DockClaudeMode, iconsTogether: Bool)
}

// MARK: - The planner

/// The lists a batch asks for. The batch is boiled down first to one wish per app, the last one given (pinned or not, where, which
/// revision), and one arrangement, the last. An arrangement counts as pinning what it orders. Only then are the lists changed, once, so
/// apply(ops, apply(ops, lists)) == apply(ops, lists) for any batch, a contradictory one included. Tiles of other apps keep their order and
/// are never dropped, not even one that is there twice.
enum DockBatchPlanner {
    static func apply(_ operations: [DockBatchOperation], to lists: DockLists) -> DockLists {
        let wishes = Wishes(operations)
        guard !wishes.isEmpty else { return lists }
        var slots = existing(lists.pinned, wishes)
        insertMissing(&slots, wishes)               // before the unpinned ones go: a pin may take its place after one of them
        slots.removeAll { $0.app.map { wishes.apps[$0].pinned == false } ?? false }
        for i in slots.indices {
            if let a = slots[i].app, let wanted = wishes.apps[a].revision, slots[i].entry.revision < wanted { slots[i].entry.revision = wanted }
        }
        var pinned = slots.map(\.entry)
        if let a = wishes.arrangement { pinned = arranged(pinned, a) }
        let recent = lists.recent.filter { e in wishes.app(of: e).map { wishes.apps[$0].pinned != false } ?? true }
        return DockLists(pinned: pinned, recent: recent)
    }

    /// A tile on its way through the plan.
    private struct Slot {
        var entry: DockEntry
        /// Whose it is, by index in Wishes.apps; nil: another app's.
        var app: Int?
        /// For a new pin: the neighbours it was put after, near and far, so the next one after the same neighbour goes behind it.
        var follows: Set<String> = []
    }

    /// The tiles there now: one per app of the batch (its own id's first), moved to where the app is now; unpinned ones still in.
    private static func existing(_ pinned: [DockEntry], _ wishes: Wishes) -> [Slot] {
        let owners = pinned.map(wishes.app(of:))
        var kept: [Int: Int] = [:]
        for (i, owner) in owners.enumerated() {
            guard let owner else { continue }
            if let k = kept[owner] {
                let id = wishes.apps[owner].bundleID
                if id != nil, pinned[k].bundleID != id, pinned[i].bundleID == id { kept[owner] = i }
            } else { kept[owner] = i }
        }
        var out: [Slot] = []
        for (i, entry) in pinned.enumerated() {
            guard let owner = owners[i] else { out.append(Slot(entry: entry, app: nil)); continue }
            let app = wishes.apps[owner]
            if app.pinned != false {
                guard kept[owner] == i else { continue }
                if !app.key.isEmpty, app.key != DockPath.key(entry.path) {
                    out.append(Slot(entry: DockEntry(bundleID: app.bundleID ?? entry.bundleID, path: app.path, revision: entry.revision), app: owner))
                    continue
                }
            }
            out.append(Slot(entry: entry, app: owner))
        }
        return out
    }

    private static func insertMissing(_ slots: inout [Slot], _ wishes: Wishes) {
        let there = Set(slots.compactMap(\.app))
        var waiting = wishes.apps.indices
            .filter { wishes.apps[$0].pinned == true && !wishes.apps[$0].key.isEmpty && !there.contains($0) }
            .sorted { wishes.apps[$0].decided < wishes.apps[$1].decided }
        while !waiting.isEmpty {
            // one whose neighbour is itself still to come waits for it (in a circle, somebody has to go first)
            let next = waiting.firstIndex { w in
                guard let after = wishes.apps[w].after, !after.isEmpty else { return true }
                return !waiting.contains { $0 != w && wishes.apps[$0].key == after }
            } ?? 0
            let index = waiting.remove(at: next), app = wishes.apps[index]
            var slot = Slot(entry: DockEntry(bundleID: app.bundleID, path: app.path), app: index)
            var at = slots.count
            if let after = app.after {
                let neighbour = after.isEmpty ? nil : slots.firstIndex { DockPath.key($0.entry.path) == after }
                if after.isEmpty || neighbour != nil {
                    at = neighbour.map { $0 + 1 } ?? 0
                    slot.follows = (neighbour.map { slots[$0].follows } ?? []).union([after])
                    while at < slots.count, slots[at].follows.contains(after) { at += 1 }
                }
            }
            slots.insert(slot, at: at)
        }
    }

    private static func arranged(_ pinned: [DockEntry], _ a: Wishes.Arrangement) -> [DockEntry] {
        let ordered = Set(a.ordered.map(\.key))
        var out: [DockEntry] = [], anchor: Int?, claude: DockEntry?, found: [String: DockEntry] = [:]
        for entry in pinned {
            let key = DockPath.key(entry.path)
            if a.claudeMode != .leave, let place = a.claude, key == place.key {
                if a.iconsTogether { anchor = anchor ?? out.count } else if a.claudeMode == .one, claude == nil { out.append(entry) }
                claude = claude ?? entry
            } else if ordered.contains(key) {
                anchor = anchor ?? out.count
                found[key] = found[key] ?? entry
            } else {
                out.append(entry)
            }
        }
        var group: [DockEntry] = []
        if a.claudeMode == .one, let place = a.claude, a.iconsTogether || claude == nil { group.append(claude ?? DockEntry(path: place.path)) }
        group += a.ordered.map { found[$0.key] ?? DockEntry(path: $0.path) }
        out.insert(contentsOf: group, at: anchor ?? out.count)
        return out
    }
}

/// A batch boiled down: one wish per app, and one arrangement in the apps' current places.
private struct Wishes {
    struct App {
        let id: String
        var bundleID: String?
        var path = "", key = ""
        /// nil: nothing was said about it (only renewed).
        var pinned: Bool?
        /// The key of the neighbour a new pin goes after; "": first.
        var after: String?
        var revision: Int?
        /// The operation that last said pinned or not, and the last that named the app at all.
        var decided = -1, named = -1
    }
    struct Place { var path: String; var key: String }
    struct Arrangement { var ordered: [Place] = []; var claude: Place?; var claudeMode: DockClaudeMode; var iconsTogether: Bool }
    private struct Mention { let index: Int; let key: String; let app: String }

    private(set) var apps: [App] = []
    private(set) var arrangement: Arrangement?
    private var mentions: [Mention] = []
    private var byBundleID: [String: Int] = [:], byKey: [String: Int] = [:]
    var isEmpty: Bool { apps.isEmpty && arrangement == nil }

    init(_ operations: [DockBatchOperation]) {
        collect(operations)
        dropOutdated()
        if let last = operations.lastIndex(where: { if case .arrange = $0 { return true } else { return false } }) {
            arrange(operations[last], at: last)
        }
        for (i, app) in apps.enumerated() {
            if let id = app.bundleID { byBundleID[id] = i }
            // (a path that one app left and another took is the other's)
            if !app.key.isEmpty, byKey[app.key].map({ apps[$0].pinned == false }) ?? true { byKey[app.key] = i }
        }
    }

    /// Whose tile this is, of the batch's apps.
    func app(of entry: DockEntry) -> Int? {
        if let id = entry.bundleID, let i = byBundleID[id] { return i }
        return byKey[DockPath.key(entry.path)]
    }

    private mutating func collect(_ operations: [DockBatchOperation]) {
        func handle(_ op: DockBatchOperation) -> (bundleID: String?, path: String)? {
            switch op {
            case .pin(let id, let path, _), .unpin(let id, let path), .renew(let id, let path, _): return (id?.isEmpty == true ? nil : id, path)
            case .arrange: return nil
            }
        }
        let named: [(index: Int, id: String, key: String)] = operations.enumerated().compactMap { i, op in
            handle(op).flatMap { h in h.bundleID.map { (i, $0, DockPath.key(h.path)) } }
        }
        for (i, op) in operations.enumerated() {
            guard let (given, path) = handle(op) else { continue }
            let key = DockPath.key(path)
            guard given != nil || !key.isEmpty else { continue }
            // without a bundle id, it's the app another operation puts at this path: the one before it, or else the one after
            let id = given ?? named.last { $0.index < i && $0.key == key }?.id ?? named.first { $0.index > i && $0.key == key }?.id
            let name = id.map { "id " + $0 } ?? "path " + key
            var at = apps.count
            if let known = apps.firstIndex(where: { $0.id == name }) { at = known } else { apps.append(App(id: name, bundleID: id)) }
            apps[at].named = i
            if !key.isEmpty { apps[at].path = path; apps[at].key = key; mentions.append(Mention(index: i, key: key, app: name)) }
            switch op {
            case .pin(_, _, let after): apps[at].pinned = true; apps[at].decided = i; apps[at].after = after.map(DockPath.key)
            case .unpin: apps[at].pinned = false; apps[at].decided = i
            case .renew(_, _, let revision): apps[at].revision = max(apps[at].revision ?? revision, revision)
            case .arrange: break
            }
        }
    }

    /// Two apps can't be at one path: the later word stands, and what was said of the other is out of date.
    private mutating func dropOutdated() {
        let all = apps
        apps.removeAll { a in
            a.pinned != false && !a.key.isEmpty && all.contains { $0.pinned != false && $0.key == a.key && $0.named > a.named }
        }
    }

    /// The app an arrangement means by a path: the one there now, or else the one that was last (or is next) said to be there.
    private func meant(_ key: String, at index: Int) -> Int? {
        if let i = apps.firstIndex(where: { $0.pinned != false && $0.key == key }) { return i }
        let there = mentions.filter { m in m.key == key && apps.contains { $0.id == m.app } }
        guard let m = there.last(where: { $0.index < index }) ?? there.first else { return nil }
        return apps.firstIndex { $0.id == m.app }
    }

    /// The place of an app the arrangement pins, or nil when it was unpinned after it.
    private mutating func pinnedPlace(_ path: String, at index: Int) -> Place? {
        let key = DockPath.key(path)
        guard !key.isEmpty else { return nil }
        guard let i = meant(key, at: index) else { return Place(path: path, key: key) }
        if apps[i].pinned == false {
            guard apps[i].decided < index else { return nil }
            apps[i].path = path; apps[i].key = key
        }
        if apps[i].pinned != true { apps[i].pinned = true; apps[i].decided = index; apps[i].after = nil }
        return Place(path: apps[i].path, key: apps[i].key)
    }

    private mutating func arrange(_ operation: DockBatchOperation, at index: Int) {
        guard case .arrange(let orderedPaths, let claudePath, let claudeMode, let together) = operation else { return }
        var out = Arrangement(claudeMode: claudeMode, iconsTogether: together)
        if let claudePath, claudeMode != .leave, !DockPath.key(claudePath).isEmpty {
            let key = DockPath.key(claudePath), there = meant(key, at: index)
            out.claude = there.map { Place(path: apps[$0].path, key: apps[$0].key) } ?? Place(path: claudePath, key: key)
            if claudeMode == .one {
                if let place = pinnedPlace(claudePath, at: index) { out.claude = place } else { out.claudeMode = .none }
            } else if let i = there, apps[i].pinned == true {
                if apps[i].decided > index { out.claudeMode = .leave } else { apps[i].pinned = nil }
            }
        } else {
            out.claudeMode = .leave
        }
        if together {
            var seen = Set<String>()
            for path in orderedPaths {
                if out.claudeMode != .leave, DockPath.key(path) == out.claude?.key { continue }
                guard let place = pinnedPlace(path, at: index), seen.insert(place.key).inserted else { continue }
                if out.claudeMode != .leave, place.key == out.claude?.key { continue }
                out.ordered.append(place)
            }
        }
        arrangement = out
    }
}

// MARK: - Icons gone from the Dock

/// Whether an icon that is missing from the Dock was taken out by hand. A Dock that was just reset, or whose list is being written, shows
/// the same thing for a moment, and believing it would take every icon's app away. So a list that can't be read, an empty one, or several
/// icons gone at once is quarantined: nothing was removed, and the count of looks starts over. One icon alone has to be missing at two
/// looks in a row. While another icon is missing because cl_audit itself is changing it, the look doesn't count either.
struct DockVanishQuarantine: Equatable, Sendable {
    /// One managed icon, as it should be.
    struct Icon: Equatable, Sendable {
        var id: String
        var bundleID: String?
        var path: String
        /// It isn't meant to be in the Dock.
        var hidden = false
        /// false: cl_audit is changing its place right now, so the Dock says nothing about anybody's wish.
        var settled = true
    }

    enum Reason: Equatable, Sendable {
        case unreadableOrEmpty
        case massDisappearance(count: Int)
    }

    enum Event: Equatable, Sendable {
        /// This look proves nothing. Always the only event of its look.
        case quarantined(Reason)
        /// Taken out of the Dock. Said again at every look until the icon is given as hidden, so a missed one isn't lost.
        case confirmedRemoved(String)
        /// A hidden icon is in the Dock: it was put back.
        case confirmedPresent(String)
    }

    /// How many looks in a row an icon has to be missing: two at least.
    let requiredLooks: Int
    /// The one icon that is missing, and for how many looks.
    private(set) var missing: String?
    private(set) var looks = 0

    init(requiredLooks: Int = 2) { self.requiredLooks = max(2, requiredLooks) }

    /// One look at the Dock. `pinned`: nil when its list can't be read.
    mutating func observe(_ pinned: [DockEntry]?, icons: [Icon]) -> [Event] {
        var known = Set<String>()
        let icons = icons.filter { known.insert($0.id).inserted }
        let expected = icons.filter { !$0.hidden }
        guard let pinned, !pinned.isEmpty else {
            reset()
            return expected.isEmpty ? [] : [.quarantined(.unreadableOrEmpty)]
        }
        let ids = Set(pinned.compactMap(\.bundleID)).subtracting([""]), places = Set(pinned.map { DockPath.key($0.path) }).subtracting([""])
        func isThere(_ icon: Icon) -> Bool { icon.bundleID.map(ids.contains) == true || places.contains(DockPath.key(icon.path)) }

        let gone = expected.filter { !isThere($0) }, settled = gone.filter(\.settled)
        if settled.count > 1 {
            reset()
            return [.quarantined(.massDisappearance(count: settled.count))]
        }
        var events = icons.filter { $0.hidden && $0.settled && isThere($0) }.map { Event.confirmedPresent($0.id) }
        guard gone.count == 1, let one = settled.first else { reset(); return events }
        looks = missing == one.id ? min(looks + 1, requiredLooks) : 1
        missing = one.id
        if looks >= requiredLooks { events.append(.confirmedRemoved(one.id)) }
        return events
    }

    private mutating func reset() { missing = nil; looks = 0 }
}

// MARK: - The reconciler

/// Where the lists live and how the Dock is restarted: the real one, or a stand-in.
struct DockBatchBackend: Sendable {
    /// nil: the lists can't be read (never the same as a Dock with nothing pinned).
    var read: @Sendable () async throws -> DockLists?
    var write: @Sendable (DockLists) async throws -> Void
    /// Returns once the new Dock has started and settled.
    var restart: @Sendable () async throws -> Void
}

enum DockBatchError: Error, Equatable, CustomStringConvertible {
    /// Someone else held the lock all the while; nothing was written.
    case lockTimeout
    /// The lock file or its folder is a link; nothing was written.
    case symlinkRefused
    /// The lock file can't be made or opened, or isn't a plain file (errno); nothing was written.
    case lockUnavailable(Int32)
    /// The lists can't be read, so nothing (more) was written; `afterWrites`: how often it had been.
    case unreadable(afterWrites: Int)
    /// The Dock lost the change every time.
    case changeDropped(attempts: Int)

    var description: String {
        switch self {
        case .lockTimeout: return "another change to the Dock is still under way, so nothing was written"
        case .symlinkRefused: return "the Dock's lock file or its folder is a link, so nothing was written"
        case .lockUnavailable(let code): return "the Dock's lock file can't be opened (error \(code)), so nothing was written"
        case .unreadable(let writes): return "the Dock's lists can't be read (\(writes) writes before)"
        case .changeDropped(let attempts): return "the Dock didn't keep the change after \(attempts) attempts"
        }
    }
}

/// How a batch ended, when the Dock is as it asked.
struct DockBatchOutcome: Equatable, Sendable {
    /// The lists as the Dock has them now.
    var lists: DockLists
    /// 0 when they already matched, 1 normally, more when the Dock dropped the change.
    var writes: Int
    var restarts: Int
}

/// Applies a batch: one writer at a time, the lists read fresh under the lock, one write and one restart for all of it (none when nothing
/// differs), and a look at what the Dock kept. Only a change that is gone from there is written again. It returns when the Dock is as asked
/// and throws otherwise; without the lock, or without lists to change, nothing is written.
actor DockBatchReconciler {
    private let backend: DockBatchBackend
    private let lock: DockBatchLock
    private let maxAttempts: Int

    /// `lockURL`: the one file every writer of the Dock's lists locks (a flock).
    init(backend: DockBatchBackend, lockURL: URL, lockTimeout: TimeInterval = 60, maxAttempts: Int = 3) {
        self.backend = backend
        self.lock = DockBatchLock(url: lockURL, timeout: lockTimeout)
        self.maxAttempts = max(1, maxAttempts)
    }

    @discardableResult
    func reconcile(_ operations: [DockBatchOperation]) async throws -> DockBatchOutcome {
        let fd = try await lock.acquire()
        defer { DockBatchLock.release(fd) }
        var writes = 0, restarts = 0
        var hadPins = false, wrotePins = false      // before the last write, and in it
        while true {
            guard let now = try await backend.read() else { throw DockBatchError.unreadable(afterWrites: writes) }
            // (pins were there, pins were written, and none are there now: a Dock that was reset. That is no success, even when the batch
            // asks nothing more of an empty list; and written again, the other apps' pins would be lost)
            if writes > 0, hadPins, wrotePins, now.pinned.isEmpty { throw DockBatchError.unreadable(afterWrites: writes) }
            let wanted = DockBatchPlanner.apply(operations, to: now)
            if wanted == now { return DockBatchOutcome(lists: now, writes: writes, restarts: restarts) }
            guard writes < maxAttempts else { throw DockBatchError.changeDropped(attempts: writes) }
            try Task.checkCancellation()            // never between a write and its restart
            hadPins = !now.pinned.isEmpty
            wrotePins = !wanted.pinned.isEmpty
            try await backend.write(wanted)
            writes += 1
            try await backend.restart()
            restarts += 1
        }
    }
}

/// The lock file: taken, or an error. Never followed through a link, neither the file nor its folder.
struct DockBatchLock: Sendable {
    /// No trailing slash (but "/" itself): with one, O_NOFOLLOW would follow a link.
    let folderPath: String
    /// "", "." or "..": the path names no file.
    let fileName: String
    let timeout: TimeInterval

    init(url: URL, timeout: TimeInterval) {
        (folderPath, fileName) = Self.split(url.path)
        self.timeout = timeout > 0 ? min(timeout, 3600) : 0
    }

    /// The folder and the file of a path, without empty parts, "." and "..". Text only, the disk isn't asked: Foundation's own way of
    /// standardizing a path resolves links in one with "..", and then nobody sees that there was a link. By bytes, as the system reads a
    /// path: a slash before a combining accent is no "/" to String.
    private static func split(_ path: String) -> (folder: String, file: String) {
        let absolute = path.utf8.first == UInt8(ascii: "/")
        var parts: [String] = []
        for part in path.utf8.split(separator: UInt8(ascii: "/")).map({ String(Substring($0)) }) where part != "." {
            if part != ".." { parts.append(part) }
            else if let last = parts.last, last != ".." { parts.removeLast() }
            else if !absolute { parts.append(part) }
        }
        let file = parts.popLast() ?? "", folder = (absolute ? "/" : "") + parts.joined(separator: "/")
        return (folder.isEmpty ? "." : folder, file)
    }

    /// Waits up to `timeout` seconds, looking every few hundredths of one. Give the result to `release`.
    func acquire() async throws -> Int32 {
        guard !["", ".", ".."].contains(fileName) else { throw DockBatchError.lockUnavailable(folderPath == "/" ? EISDIR : EINVAL) }
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(timeout))
        let folder = try openFolder()
        defer { close(folder) }
        while true {
            let fd = try openFile(in: folder)
            do {
                while flock(fd, LOCK_EX | LOCK_NB) != 0 {
                    let code = errno
                    guard code == EWOULDBLOCK || code == EINTR else { throw DockBatchError.lockUnavailable(code) }
                    guard clock.now < deadline else { throw DockBatchError.lockTimeout }
                    try await Task.sleep(for: .milliseconds(20))
                }
                if isCurrent(fd, in: folder) { return fd }
            } catch {
                Self.release(fd)
                throw error
            }
            // the file was replaced while we waited: this lock keeps nobody out. (Let go of here, past the catch: once, whatever comes next)
            Self.release(fd)
            guard clock.now < deadline else { throw DockBatchError.lockTimeout }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    static func release(_ fd: Int32) {
        flock(fd, LOCK_UN)
        close(fd)
    }

    private func openFolder() throws -> Int32 {
        let path = folderPath, flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open(path, flags)
        if fd < 0, errno == ENOENT {
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            fd = open(path, flags)
        }
        guard fd < 0 else { return fd }
        let code = errno
        var st = stat()
        // (ELOOP says it by itself: the link may be gone again by now)
        if code == ELOOP || (lstat(path, &st) == 0 && st.st_mode & S_IFMT == S_IFLNK) { throw DockBatchError.symlinkRefused }
        throw DockBatchError.lockUnavailable(code)
    }

    private func openFile(in folder: Int32) throws -> Int32 {
        var fd: Int32 = -1, code: Int32 = 0, tries = 0
        repeat {
            fd = openat(folder, fileName, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            code = errno
            tries += 1
            // (APFS can answer so for a moment when two make the file at once)
        } while fd < 0 && (code == EINTR || code == ENOENT || code == EEXIST) && tries < 50
        guard fd >= 0 else {
            throw code == ELOOP ? DockBatchError.symlinkRefused : DockBatchError.lockUnavailable(code)
        }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { close(fd); throw DockBatchError.lockUnavailable(EFTYPE) }
        guard fchmod(fd, 0o600) == 0 else { let code = errno; close(fd); throw DockBatchError.lockUnavailable(code) }
        return fd
    }

    private func isCurrent(_ fd: Int32, in folder: Int32) -> Bool {
        var ours = stat(), there = stat()
        return fstat(fd, &ours) == 0 && fstatat(folder, fileName, &there, AT_SYMLINK_NOFOLLOW) == 0
            && ours.st_dev == there.st_dev && ours.st_ino == there.st_ino
    }
}
