// Managing the Dock (Settings ▸ Dashboard ▸ Dock, off by default): keeps the profile icons pinned together in
// account order with the cl_audit app last, and keeps at most one Claude pin, placed before the group. macOS ties
// running Claude windows to Claude pins in its own order, so several pins get mixed up; the profile icons are
// the reliable way to reach each account's window. Only the Dock's pin list (com.apple.dock persistent-apps)
// is changed, and the Dock restarts once, only when it doesn't match the settings. The list is saved before the first
// change so it can be restored.

import AppKit
import audit_ui
import Combine
import os

/// What cl_audit does to the Dock, for `log show --predicate 'subsystem == "local.usage-n-uf"'`.
let dockLog = Logger(subsystem: "local.usage-n-uf", category: "dock")

@preconcurrency @MainActor
final class DockPrefs: ObservableObject {
    static let shared = DockPrefs()
    private let d = UserDefaults.standard

    enum Icons: String, CaseIterable, Sendable { case together, leave }
    enum ClaudePins: String, CaseIterable, Sendable { case one, none, leave }
    /// The two choices as they are now, for the work off the main thread.
    struct Choices: Sendable { var icons: Icons, claude: ClaudePins }
    var choices: Choices { Choices(icons: icons, claude: claude) }

    @Published var manage: Bool { didSet { d.set(manage, forKey: "dockManage") } }
    @Published var icons: Icons { didSet { d.set(icons.rawValue, forKey: "dockIcons") } }
    @Published var claude: ClaudePins { didSet { d.set(claude.rawValue, forKey: "dockClaude") } }

    private init() {
        manage = d.bool(forKey: "dockManage")
        icons = Icons(rawValue: d.string(forKey: "dockIcons") ?? "") ?? .together
        claude = ClaudePins(rawValue: d.string(forKey: "dockClaude") ?? "") ?? .one
    }

    /// The pin list as it was before cl_audit's first change, and when it was saved.
    var backup: [[String: Any]]? {
        backupData.flatMap(Self.list)
    }
    /// The same as it is kept, and read back (on any thread).
    var backupData: Data? { d.data(forKey: "dockBackup") }
    nonisolated static func list(_ data: Data) -> [[String: Any]]? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]]
    }
    var backupDate: Date? { d.object(forKey: "dockBackupDate") as? Date }

    func saveBackup(_ list: [[String: Any]]) {
        guard d.data(forKey: "dockBackup") == nil,
              let data = try? PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0) else { return }
        d.set(data, forKey: "dockBackup"); d.set(Date(), forKey: "dockBackupDate")
        objectWillChange.send()
    }

    func clearBackup() { d.removeObject(forKey: "dockBackup"); d.removeObject(forKey: "dockBackupDate"); objectWillChange.send() }
}

enum DockManager {
    // (the list itself and how it is read are DockWriter's)
    /// The Dock's pinned apps; [] when it has none, nil when its list can't be read (DockWriter.pins).
    static func pins() -> [[String: Any]]? { DockWriter.pins() }

    /// Reads the list. A check's seam.
    static var readPins: () -> [[String: Any]]? {
        get { DockWriter.readPins }
        set { DockWriter.readPins = newValue }
    }

    static func path(_ tile: [String: Any]) -> String? {
        guard let t = tile["tile-data"] as? [String: Any], let f = t["file-data"] as? [String: Any],
              let s = f["_CFURLString"] as? String else { return nil }
        let k = DockPath.key(s)
        return k.isEmpty ? nil : k
    }

    static func key(_ url: URL) -> String { DockPath.key(url.path) }

    static var claudeURL: URL { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Launcher.claudeBundleID) ?? URL(fileURLWithPath: "/Applications/Claude.app") }
    static var settingsURL: URL { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Installer.managerID) ?? Bundle.main.bundleURL }

    /// A new pin for an app (DockWriter.tile).
    static func tile(_ url: URL) -> [String: Any] { DockWriter.tile(url) }

    /// The profile id of a pinned cl_audit icon app (from its Info.plist), or nil.
    static func iconAppID(_ p: String) -> String? {
        let full = p.hasPrefix("/") ? p : "/" + p
        return Installer.info(URL(fileURLWithPath: full))?["UsageAccountID"] as? String
    }

    /// Whether a pinned app is a cl_audit icon app (by its Info.plist), even one whose account is gone.
    static func isIconApp(_ p: String) -> Bool {
        iconAppID(p) != nil
    }

    /// The batch operations `plan` and `tidy` apply via `DockBatchPlanner`.
    private static func tidyOperations(for current: [[String: Any]], accounts: [AccountEntry], prefs: DockPrefs.Choices) -> [DockBatchOperation] {
        let claudeMode: DockClaudeMode
        switch prefs.claude {
        case .one: claudeMode = .one
        case .none: claudeMode = .none
        case .leave: claudeMode = .leave
        }
        let managesIcons = prefs.icons == .together
        var operations: [DockBatchOperation] = []
        var orderedPaths: [String] = []
        if managesIcons {
            let ours = Set(accounts.map { key(Installer.appURL($0)) } + [key(settingsURL)])
            // a profile with no Dock icon (Usage in the Dock off, or disabled) is never pinned: its pin (if any) is dropped, not placed in the group
            let wantedURLs = (accounts.filter(\.runs.dockIcon).map { Installer.appURL($0) } + [settingsURL])
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            let wantedKeys = Set(wantedURLs.map(key))
            orderedPaths = wantedURLs.map(\.path)
            // an installed icon app matching a listed profile ID (even at a non-canonical path) or a profile known to be gone is ours;
            // an unread/future profile's icon app is left untouched
            for t in current {
                guard let p = path(t), !wantedKeys.contains(p) else { continue }
                let isOurs = ours.contains(p) || iconAppID(filePath(t) ?? p).map { id in
                    accounts.contains { $0.id == id } || Store.isGone(id)
                } == true
                if isOurs {
                    operations.append(.unpin(bundleID: nil, path: filePath(t) ?? p))
                }
            }
        }
        operations.append(.arrange(
            orderedPaths: orderedPaths,
            claudePath: claudeURL.path,
            claudeMode: claudeMode,
            iconsTogether: managesIcons
        ))
        return operations
    }

    /// The pin list as these settings want it, from the current one. Apps that aren't cl_audit's or Claude stay in place.
    @preconcurrency @MainActor static func plan(_ current: [[String: Any]], accounts: [AccountEntry], prefs: DockPrefs) -> [[String: Any]] {
        let ops = tidyOperations(for: current, accounts: accounts, prefs: prefs.choices)
        return DockWriter.planBatch(ops, to: DockWriter.Lists(pinned: current, recent: [])).pinned
    }

    static func same(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool { a.map(path) == b.map(path) }

    static func fileURL(_ tile: [String: Any]) -> URL? {
        guard let t = tile["tile-data"] as? [String: Any], let f = t["file-data"] as? [String: Any],
              let s = f["_CFURLString"] as? String, !s.isEmpty else { return nil }
        return s.lowercased().hasPrefix("file://") ? URL(string: s) : URL(fileURLWithPath: s)
    }

    static let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

    // (what the pins look like, and the card that shows them: DockPictures.swift)

    private static let icons = OSAllocatedUnfairLock(uncheckedState: [String: NSImage]())
    static func icon(_ url: URL) -> NSImage {
        let path = url.path
        if let i = icons.withLockUnchecked({ $0[path] }) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)         // (asked outside the lock: the first answer kept is the one given)
        let result = icons.withLockUnchecked { kept in
            if let first = kept[path] { return first }
            kept[path] = i
            return i
        }
        withExtendedLifetime(i) {}                             // (a losing image is released after the lock, never inside it)
        return result
    }

    /// Pins cl_audit looks after: its icon apps and Claude.
    static func managedMarks(_ tiles: [[String: Any]], accounts: [AccountEntry]) -> Set<Int> {
        let ours = Set(accounts.map { key(Installer.appURL($0)) } + [key(settingsURL), key(claudeURL)])
        return Set(tiles.indices.filter { i in
            guard let p = path(tiles[i]) else { return false }
            return ours.contains(p) || iconAppID(filePath(tiles[i]) ?? p).map { id in
                accounts.contains { $0.id == id } || Store.isGone(id)
            } == true
        })
    }

    /// The pins that keep their order between `now` and `after` (longest common run), by index on each side.
    static func kept(_ now: [[String: Any]], _ after: [[String: Any]]) -> (now: Set<Int>, after: Set<Int>) {
        let n = now.map { path($0) ?? "" }, a = after.map { path($0) ?? "" }
        var table = Array(repeating: Array(repeating: 0, count: a.count + 1), count: n.count + 1)
        for i in stride(from: n.count - 1, through: 0, by: -1) {
            for j in stride(from: a.count - 1, through: 0, by: -1) {
                table[i][j] = n[i] == a[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var kn = Set<Int>(), ka = Set<Int>(), i = 0, j = 0
        while i < n.count && j < a.count {
            if n[i] == a[j] { kn.insert(i); ka.insert(j); i += 1; j += 1 }
            else if table[i + 1][j] >= table[i][j + 1] { i += 1 } else { j += 1 }
        }
        return (kn, ka)
    }

    /// Pins in `now` that go: removed, or moved away from here.
    static func removedMarks(_ now: [[String: Any]], _ after: [[String: Any]]) -> Set<Int> {
        Set(now.indices).subtracting(kept(now, after).now)
    }

    /// Pins in `after` that are new, or moved here.
    static func changedMarks(_ now: [[String: Any]], _ after: [[String: Any]]) -> Set<Int> {
        Set(after.indices).subtracting(kept(now, after).after)
    }

    /// Whether the profile icons are pinned side by side, in profile order, with the cl_audit app last. The profiles that have one, as in
    /// `plan`: an app not taken away yet (disabled a moment ago) isn't missed. `exists`: the file system.
    static func iconsInOrder(_ tiles: [[String: Any]], accounts: [AccountEntry],
                             exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        let ours = Set(accounts.map { key(Installer.appURL($0)) } + [key(settingsURL)])
        let wanted = (accounts.filter(\.runs.dockIcon).map { Installer.appURL($0) } + [settingsURL]).filter { exists($0.path) }.map(key)
        let paths = tiles.map(path)
        let found = paths.indices.filter { i in
            guard let p = paths[i] else { return false }
            return wanted.contains(p) || ours.contains(p) || iconAppID(filePath(tiles[i]) ?? p).map { id in
                accounts.contains { $0.id == id } || Store.isGone(id)
            } == true
        }
        guard let first = found.first else { return wanted.isEmpty }
        let contiguous = found == Array(first..<(first + found.count))
        return contiguous && found.compactMap { paths[$0] } == wanted
    }

    /// One line for the card: whether the Dock already matches, and what differs.
    @preconcurrency @MainActor static func status(accounts: [AccountEntry], prefs: DockPrefs) -> (tidy: Bool, text: String) {
        guard !Store.exists || Store.loadWhole() != nil else { return (false, "The profiles file can't be read") }
        guard let current = pins() else { return (false, "The Dock's list can't be read") }
        let claudePins = current.filter { path($0) == key(claudeURL) }.count
        if same(current, plan(current, accounts: accounts, prefs: prefs)) {
            return (true, "Claude pinned \(claudePins == 0 ? "nowhere" : claudePins == 1 ? "once" : "\(claudePins) times")"
                    + (prefs.icons == .together ? ", profile icons together" : ""))
        }
        var parts: [String] = []
        if prefs.claude == .one && claudePins != 1 { parts.append(claudePins == 0 ? "Claude isn't pinned" : "Claude is pinned \(claudePins) times") }
        if prefs.claude == .one && claudePins == 1 && prefs.icons == .together { parts.append("Claude is pinned, but not just before the profile icons") }
        if prefs.claude == .none && claudePins > 0 { parts.append("Claude is pinned \(claudePins == 1 ? "once" : "\(claudePins) times")") }
        if prefs.icons == .together && !iconsInOrder(current, accounts: accounts) { parts.append("the profile icons are apart or out of order") }
        if parts.count > 1, parts.contains("Claude is pinned, but not just before the profile icons"), parts.contains("the profile icons are apart or out of order") {
            parts.removeAll { $0 == "Claude is pinned, but not just before the profile icons" }
        }
        let reason = parts.isEmpty ? "the pins differ" : parts.joined(separator: "; ")
        return (false, reason.prefix(1).uppercased() + reason.dropFirst())
    }

    /// Writes the planned list and restarts the Dock, only if it differs. Saves the original list first.
    @discardableResult
    @preconcurrency @MainActor static func tidy(accounts: [AccountEntry], prefs given: DockPrefs? = nil) -> Bool {
        let prefs = given ?? .shared
        guard !Store.exists || Store.loadWhole() != nil else { return false }
        guard let current = pins() else { return false }
        let wanted = plan(current, accounts: accounts, prefs: prefs)
        guard !same(current, wanted) else { return false }
        prefs.saveBackup(current)
        let choices = prefs.choices
        DockWriter.updateBatch("arrange the Dock", operations: { l in
            guard !Store.exists || Store.loadWhole() != nil else { return [] }
            let ops = tidyOperations(for: l.pinned, accounts: accounts, prefs: choices)
            let w = DockWriter.planBatch(ops, to: DockWriter.Lists(pinned: l.pinned, recent: [])).pinned
            return same(l.pinned, w) ? [] : ops
        })
        return true
    }

    /// After accounts change (Apply, add, remove, rename): tidy when "Manage the Dock" is on.
    @preconcurrency @MainActor static func afterAccountsChanged(_ accounts: [AccountEntry]) {
        guard DockPrefs.shared.manage else { return }
        tidy(accounts: accounts)
    }

    /// Where an app is pinned now: its left neighbour's path ("" = first in the Dock), or nil when it isn't pinned (or that can't be read).
    /// The agent keeps this per profile, so a Dock icon removed with Usage in the Dock off comes back to its place.
    static func place(of app: URL) -> String? {
        let list = pins() ?? [], k = key(app)
        guard let i = list.firstIndex(where: { path($0) == k }) else { return nil }
        return i > 0 ? (path(list[i - 1]) ?? "") : ""
    }

    /// One icon to pin, and the neighbour it goes after (`pinInBackground`).
    struct PinRequest: Equatable, Sendable {
        var app: URL
        var after: String?
    }

    /// Usage in the Dock off: the app's pin and any recent-apps entry out, in one Dock write (one restart, none when
    /// it's in neither). Turned back on meanwhile, nothing is taken out. `done` runs on the main thread.
    @preconcurrency static func unpin(_ app: URL, done: @escaping @Sendable () -> Void) {
        unpinBatch([app], done: done)
    }

    /// The same for several apps at once: still one Dock write. One turned back on meanwhile stays; the others go.
    @preconcurrency static func unpinBatch(_ apps: [URL], done: @escaping @Sendable () -> Void) {
        guard !apps.isEmpty else { done(); return }
        apps.forEach(markChange)
        let label = apps.count == 1 ? "unpin \(key(apps[0]))" : "unpin \(apps.count) icons"
        DockWriter.updateBatch(label, operations: { _ in
            apps.filter { wantsShown($0) != true }.map { .unpin(bundleID: nil, path: $0.path) }
        }, done: { _ in done() })
    }

    /// Usage in the Dock on: pins the app at its remembered place (after `neighbour`; nil, or a neighbour that's gone:
    /// after the other cl_audit icons). In the background: it waits for the Dock to settle, pins, and checks after
    /// the Dock restarts.
    /// (`done` on the main thread, at once when there is nothing to do: call this there.)
    @preconcurrency static func pinInBackground(_ app: URL, after neighbour: String?, done: @escaping @Sendable () -> Void = {}) {
        pinBatchInBackground([PinRequest(app: app, after: neighbour)], wait: 4, done: done)
    }

    /// The same for several apps at once: one wait and one Dock write for those not pinned yet.
    /// (`wait` 0 with `DockWriter.inline`: all of it before returning.)
    @preconcurrency static func pinBatchInBackground(_ items: [PinRequest], wait: TimeInterval = 4, done: @escaping @Sendable () -> Void = {}) {
        guard !items.isEmpty else { done(); return }
        items.forEach { markChange($0.app) }
        let current = pins()
        let missing = items.filter { item in !(current?.contains { path($0) == key(item.app) } ?? false) }
        guard !missing.isEmpty else {
            let label = items.count == 1 ? "pin \(key(items[0].app))" : "pin \(items.count) icons"
            dockLog.log("\(label, privacy: .public): already pinned")
            done()
            return
        }
        if DockWriter.inline && wait <= 0 {
            pinBatch(missing, wait: 0)
            missing.forEach { markChange($0.app) }
            done()
            return
        }
        DispatchQueue.global(qos: .utility).async {
            pinBatch(missing, wait: wait)
            missing.forEach { markChange($0.app) }  // "ours" for a while after the write, too, not only before it
            DispatchQueue.main.async(execute: done)
        }
    }

    // MARK: Show in the Dock follows the Dock

    /// A Dock icon app's own preferences (where its pin place and change time are kept). Inside that app (and its
    /// --pin helper) they are the standard ones: macOS gives no suite named after the app's own bundle id, so the
    /// change mark was neither written nor read there, and turning Show in the Dock on was undone at once.
    static func appDefaults(_ app: URL) -> UserDefaults? {
        guard let id = Installer.info(app)?["CFBundleIdentifier"] as? String else { return nil }
        return id == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: id)
    }

    /// cl_audit is changing this icon's place in the Dock (switch flipped, app relaunching, pin retries): for a
    /// while, a difference between the switch and the Dock is ours, not yours.
    static func markChange(_ app: URL) { appDefaults(app)?.set(Date(), forKey: "dockChangeAt") }
    /// The same, by bundle id (for a copy that is being replaced and has no Info.plist to read right now).
    static func markChange(bundleID id: String) {
        (id == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: id))?.set(Date(), forKey: "dockChangeAt")
    }

    /// What `reconcilePins` does to the Dock's list, without touching the Dock (so it can be tested).
    /// - `want`: each profile's bundle id → where its Dock icon app is now (named after the profile).
    /// - `hidden`: bundle ids of profiles whose Show in the Dock is off.
    /// - `renew`: bundle ids whose picture changed (their entry is replaced by a fresh one; the Dock keeps a picture
    ///   with the entry, through restarts).
    /// - `exists` / `bundleIDAt`: the file system, for pins the Dock hasn't stamped with a bundle id.
    struct PinPlan { var list: [[String: Any]]; var changed = false; var notes: [String] = []; var marked: [URL] = [] }
    private static func pinOperations(
        _ list: [[String: Any]],
        want: [String: URL],
        hidden: Set<String>,
        renew: Set<String>,
        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        resolveBundleID: ([String: Any]) -> String?
    ) -> (operations: [DockBatchOperation], changed: Bool, notes: [String], marked: [URL]) {
        var operations: [DockBatchOperation] = []
        var notes: [String] = []
        var marked: [URL] = []
        var changed = false
        var seen = Set<String>()
        var stalePaths: [String] = []

        for t in list {
            guard let p = filePath(t) else { continue }
            let u = URL(fileURLWithPath: p)
            let bid = resolveBundleID(t)
            if let bid, hidden.contains(bid) {
                // a hidden profile isn't in the Dock: its pin goes (wherever it points), it never moves
                notes.append("drop pin of \(bid), which is hidden"); changed = true
            } else if let bid, let app = want[bid] {
                if seen.contains(bid) { notes.append("drop second pin of \(bid)"); changed = true; continue }
                seen.insert(bid)
                if key(app) != key(u) {
                    notes.append("pin of \(bid) follows \(u.lastPathComponent) → \(app.lastPathComponent)")
                    marked.append(app); changed = true
                } else if renew.contains(bid) {
                    notes.append("fresh pin for \(bid) (new look)")
                    marked.append(app); changed = true
                }
            } else if isIconAppPath(u) && !exists(p) {
                notes.append("drop pin of \(u.lastPathComponent), which is gone"); changed = true
                stalePaths.append(p)
            }
        }
        for bid in hidden.sorted() {
            operations.append(.unpin(bundleID: bid, path: ""))
        }
        var activeKeys = Set<String>()
        for bid in seen.sorted() {
            guard let app = want[bid] else { continue }
            activeKeys.insert(key(app))
            operations.append(.renew(bundleID: bid, path: app.path, revision: renew.contains(bid) ? 1 : 0))
        }
        for p in stalePaths where !activeKeys.contains(DockPath.key(p)) {
            operations.append(.unpin(bundleID: nil, path: p))
        }
        return (operations, changed, notes, marked)
    }

    static func planPins(_ list: [[String: Any]], want: [String: URL], hidden: Set<String> = [], renew: Set<String> = [],
                         exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                         bundleIDAt: (URL) -> String? = { Installer.info($0)?["CFBundleIdentifier"] as? String }) -> PinPlan {
        func resolveBundleID(_ t: [String: Any]) -> String? {
            if let bid = (t["tile-data"] as? [String: Any])?["bundle-identifier"] as? String, !bid.isEmpty { return bid }
            guard let p = filePath(t), exists(p) else { return nil }
            return bundleIDAt(URL(fileURLWithPath: p))
        }
        let built = pinOperations(list, want: want, hidden: hidden, renew: renew, exists: exists, resolveBundleID: resolveBundleID)
        let planned = DockWriter.planBatch(built.operations, to: DockWriter.Lists(pinned: list, recent: []), resolveBundleID: resolveBundleID).pinned
        return PinPlan(list: planned, changed: built.changed, notes: built.notes, marked: built.marked)
    }

    /// Where Dock icon apps live and how they're named: /Applications/cl_audit <name>.app (not cl_audit itself).
    static func isIconAppPath(_ u: URL) -> Bool {
        u.deletingLastPathComponent().path == Installer.appsFolder.path && u.pathExtension == "app"
            && u.lastPathComponent.hasPrefix("cl_audit ")
    }

    /// The Dock's pins of Dock icon apps, matched to profiles by bundle id (the profile's fixed handle), not by the
    /// app's name: a pin left at an old name (a rename) moves to the current one in the same place, a second pin of
    /// the same profile goes, pins of apps that are gone go, and a pin whose picture changed is renewed. Reads the
    /// Dock fresh; one Dock restart, only when something changed.
    static func reconcilePins(_ accounts: [AccountEntry], renew: [URL] = []) {
        let want = Dictionary(accounts.map { (Installer.bundleID($0), Installer.appURL($0)) }, uniquingKeysWith: { a, _ in a })
        let hidden = Set(accounts.filter { !$0.runs.dockIcon }.map(Installer.bundleID))
        let renewIDs = Set(renew.compactMap { Installer.info($0)?["CFBundleIdentifier"] as? String })
        let resolveBundleID: @Sendable ([String: Any]) -> String? = { t in
            if let bid = (t["tile-data"] as? [String: Any])?["bundle-identifier"] as? String, !bid.isEmpty { return bid }
            guard let p = filePath(t), FileManager.default.fileExists(atPath: p) else { return nil }
            return Installer.info(URL(fileURLWithPath: p))?["CFBundleIdentifier"] as? String
        }
        let loggedNotes = OSAllocatedUnfairLock(initialState: Set<String>())
        DockWriter.updateBatch("Dock icons", resolveBundleID: resolveBundleID, postProcess: { l in
            // the recent apps part of the Dock can hold a renamed or removed app's old name too
            l.recent.removeAll { t in filePath(t).map { isIconAppPath(URL(fileURLWithPath: $0)) && !FileManager.default.fileExists(atPath: $0) } ?? false }
        }, operations: { l in
            let built = pinOperations(l.pinned, want: want, hidden: hidden, renew: renewIDs, resolveBundleID: resolveBundleID)
            if built.changed {
                built.marked.forEach(markChange)
                for note in built.notes where loggedNotes.withLock({ $0.insert(note).inserted }) {
                    dockLog.log("\(note, privacy: .public)")
                }
            }
            return built.operations
        })
    }

    /// A tile's file path as stored (not lowercased).
    static func filePath(_ tile: [String: Any]) -> String? {
        guard let t = tile["tile-data"] as? [String: Any], let f = t["file-data"] as? [String: Any],
              let s = f["_CFURLString"] as? String, !s.isEmpty else { return nil }
        return (s.lowercased().hasPrefix("file://") ? URL(string: s) : URL(fileURLWithPath: s))?.standardized.path
    }

    static func changing(_ app: URL) -> Bool {
        guard let d = appDefaults(app) else { return false }
        d.synchronize()
        return (d.object(forKey: "dockChangeAt") as? Date).map { Date().timeIntervalSince($0) < 30 } ?? false
    }

    /// Whether this Dock icon app's profile wants it in the Dock right now (nil: not a profile's app).
    /// Read fresh each time, so a pin or unpin still under way stops when the switch has been flipped back.
    static func wantsShown(_ app: URL) -> Bool? {
        guard let id = Installer.info(app)?["UsageAccountID"] as? String,
              let e = Store.load().first(where: { $0.id == id }) else { return nil }
        return e.runs.dockIcon
    }

    /// `pendingKeys`: apps being pinned in the same batch, which may be named as a neighbour before they are in the list.
    private static func resolvedAfterPath(in list: [[String: Any]], after neighbour: String?, pendingKeys: Set<String> = []) -> String? {
        if let n = neighbour {
            if n.isEmpty { return "" }
            let nk = DockPath.key(n)
            if pendingKeys.contains(nk) || list.contains(where: { path($0) == nk }) { return n }
        }
        if let j = list.lastIndex(where: { t in path(t).map { $0 != key(settingsURL) && isIconApp($0) } ?? false }),
           let p = filePath(list[j]) ?? path(list[j]) {
            return p
        }
        return nil
    }

    /// The helper's work: wait for the Dock to settle, pin, check, and try once more.
    static func pinFromHelper(_ app: URL, after neighbour: String?) {
        pinBatch([PinRequest(app: app, after: neighbour)], wait: 4)
    }

    /// The same for several apps: one wait and one write, so one Dock restart.
    static func pinBatch(_ items: [PinRequest], wait: TimeInterval = 4) {
        guard !items.isEmpty else { return }
        // The Dock is busy with the apps that just started, and rewrites its list as it restarts: pin once it has
        // settled, then check after the restart and try again (up to three times). A profile that no longer wants
        // its icon shown (the switch was flipped back meanwhile) is left out.
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        items.forEach { markChange($0.app) }
        let label = items.count == 1 ? "pin \(key(items[0].app))" : "pin \(items.count) icons"
        DockWriter.applyBatchNow(label) { l in
            let wanted = items.filter { wantsShown($0.app) != false }
            guard !wanted.isEmpty else { return [] }
            let pendingKeys = Set(wanted.map { key($0.app) })
            return wanted.map {
                .pin(bundleID: nil, path: $0.app.path,
                     afterPath: resolvedAfterPath(in: l.pinned, after: $0.after, pendingKeys: pendingKeys.subtracting([key($0.app)])))
            }
        }
    }

    /// Pins an app if it isn't pinned: after `neighbour` ("" = first), or else right after the other cl_audit icons.
    static func pin(_ app: URL, after neighbour: String? = nil) {
        DockWriter.updateBatch("pin \(key(app))", operations: { l in
            [.pin(bundleID: nil, path: app.path, afterPath: resolvedAfterPath(in: l.pinned, after: neighbour))]
        })
    }

    /// The list with `app` pinned (unchanged if it already is).
    static func pinned(_ list: [[String: Any]], _ app: URL, after neighbour: String? = nil) -> [[String: Any]] {
        let op = DockBatchOperation.pin(bundleID: nil, path: app.path, afterPath: resolvedAfterPath(in: list, after: neighbour))
        return DockWriter.planBatch([op], to: DockWriter.Lists(pinned: list, recent: [])).pinned
    }

    /// Whether the app is pinned; nil when the Dock's list can't be read. `isPinned`: known to be.
    static func pinState(_ app: URL) -> Bool? { pins().map { $0.contains { path($0) == key(app) } } }
    static func isPinned(_ app: URL) -> Bool { pinState(app) ?? false }

    @preconcurrency @MainActor static func restore(prefs given: DockPrefs? = nil) {
        let prefs = given ?? .shared
        guard let kept = prefs.backupData, DockPrefs.list(kept) != nil else { return }
        DockWriter.update("restore the Dock", { l in if let list = DockPrefs.list(kept), !same(l.pinned, list) { l.pinned = list } },
                          done: { ok in if ok { MainActor.assumeIsolated { prefs.clearBackup() } } })
    }

}

/// The switches follow the Dock: when a profile's Usage in the Dock and the Dock disagree and cl_audit isn't changing it, you dragged the
/// icon out, or kept it in the Dock by hand. The agent looks every 30 s (AgentRules.tick). Turning a switch off takes the icon's app away,
/// so it needs a list that can be read, one icon gone from it, and the same one gone at the next look too. A list that can't be read, an
/// empty one, or several icons gone at once is a Dock that was reset or is being written, not icons dragged out: no switch follows it.
struct DockFollow {
    /// Why icons out of the Dock turned no switch off at the last look.
    enum Held: Equatable {
        case unreadable, empty, several(Int)
        var words: String {
            switch self {
            case .unreadable: return "its list can't be read"
            case .empty: return "it has no pinned apps at all"
            case .several(let n): return "\(n) Dock icons are out of it at once"
            }
        }
    }
    private(set) var held: Held?
    private var quarantine = DockVanishQuarantine(requiredLooks: 2)

    /// One look: the switches to change, each with Usage in the Dock off (`hidden`) or on. `profiles`: those whose Dock icon app is
    /// installed (never a disabled one's: its icon is out because the profile is off, and its switch stays as it was set). `settled`: the
    /// ones whose place in the Dock cl_audit isn't changing itself; the others only count towards several gone at once.
    mutating func look(_ profiles: [AccountEntry], settled: Set<String>, pins: [[String: Any]]?) -> [(id: String, hidden: Bool)] {
        let icons = profiles.filter(\.enabled).map { e in
            DockVanishQuarantine.Icon(
                id: e.id,
                bundleID: Installer.bundleID(e),
                path: Installer.appURL(e).path,
                hidden: e.iconHidden,
                settled: settled.contains(e.id)
            )
        }
        let entries = pins.map { $0.map { DockWriter.entry(for: $0) } }
        let events = quarantine.observe(entries, icons: icons)
        if pins == nil {
            held = .unreadable
            return []
        }
        held = nil
        var out: [(id: String, hidden: Bool)] = []
        for event in events {
            switch event {
            case .quarantined(.unreadableOrEmpty):
                held = .empty
            case .quarantined(.massDisappearance(let count)):
                held = .several(count)
            case .confirmedPresent(let id):
                out.append((id: id, hidden: false))
            case .confirmedRemoved(let id):
                out.append((id: id, hidden: true))
            }
        }
        return out
    }
}
