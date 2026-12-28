// DockWriter: the one way cl_audit, its Dock icon apps and their helper processes change the Dock's lists.
//
// The Dock keeps its lists in memory and saves them as it quits, so a list written while it runs is lost when it
// is asked to quit: right after a Dock icon app quit and started again (a rename), it saved its old list over ours
// on every try. So the Dock is stopped with SIGKILL, which it can't intercept to save; macOS starts it again at
// once and it reads the lists as written. Every change therefore goes through here:
// one writer at a time (a lock file shared by all cl_audit processes), the lists read fresh, the change applied,
// the Dock restarted and waited for, and the change applied again to what the Dock kept. When the Dock lost it,
// it is written again (three tries at most). Changes say what the lists should become ("pin X", "drop Y"), so
// applying one again to a list that already has it changes nothing.

@preconcurrency import AppKit
import os

enum DockWriter {
    /// The Dock's two lists of apps: pinned (persistent-apps) and recently used (recent-apps).
    struct Lists {
        var pinned: [[String: Any]]
        var recent: [[String: Any]]
        func same(_ o: Lists) -> Bool { (pinned as NSArray).isEqual(o.pinned) && (recent as NSArray).isEqual(o.recent) }
    }

    /// Where the lists live and how the Dock is restarted (the real Dock, or a stand-in for tests).
    struct Backend: Sendable {
        /// nil: the lists can't be read (never the same as a Dock with nothing pinned).
        var read: @Sendable () -> Lists?
        var write: @Sendable (Lists) -> Void
        /// Restarts the Dock and returns once the new one has started and settled.
        var restart: @Sendable () -> Void
    }

    /// (Copied out of its lock and called outside it; one replaced is let go of outside it too.)
    static var backend: Backend {
        get { backendHeld.withLock { $0 } }
        set {
            let old = backendHeld.withLock { held -> Backend in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let backendHeld = OSAllocatedUnfairLock<Backend>(initialState: .dock)
    static var lockURL: URL {
        get { lockURLHeld.withLock { $0 } }
        set { lockURLHeld.withLock { $0 = newValue } }
    }
    private static let lockURLHeld = OSAllocatedUnfairLock(initialState: Store.folder.appendingPathComponent("dock.lock"))
    /// How long a change waits for another writer's to end, in seconds. A check's seam.
    static var lockWait: TimeInterval {
        get { lockWaitHeld.withLock { $0 } }
        set { lockWaitHeld.withLock { $0 = newValue } }
    }
    private static let lockWaitHeld = OSAllocatedUnfairLock<TimeInterval>(initialState: 60)
    /// Command-line runs (--sync, --pin) end right after their work, so they change the Dock before returning.
    static var inline: Bool {
        get { inlineHeld.withLock { $0 } }
        set { inlineHeld.withLock { $0 = newValue } }
    }
    private static let inlineHeld = OSAllocatedUnfairLock(initialState: false)

    private static let queue = DispatchQueue(label: "local.usage-n-uf.dock-writer", qos: .utility)

    /// Changes the Dock's lists in the background (inline for command-line runs). `done` gets whether the Dock
    /// ended up as asked; it's called on the main thread.
    @preconcurrency
    static func update(_ what: String, _ change: @escaping @Sendable (inout Lists) -> Void, done: (@Sendable (Bool) -> Void)? = nil) {
        if inline { let ok = updateNow(what, change); done?(ok); return }
        queue.async {
            let ok = updateNow(what, change)
            if let done { DispatchQueue.main.async { done(ok) } }
        }
    }

    /// The same, waiting for it (off the main thread, or in a helper process). Without the lock (its file can't be opened, or another
    /// writer held it for `lockWait`) or without lists to change (they can't be read), the Dock is left as it is: false.
    @discardableResult
    static func updateNow(_ what: String, _ change: (inout Lists) -> Void, tries: Int = 3) -> Bool {
        try? FileManager.default.createDirectory(at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lock: FileLock
        do { lock = try FileLock(lockURL, wait: lockWait, every: 0.2) }
        catch {
            dockLog.error("\(what, privacy: .public): the Dock wasn't changed: \(PlainWords.why(error), privacy: .public)")
            return false
        }
        defer { lock.release() }
        func unreadable() -> Bool {
            dockLog.error("\(what, privacy: .public): the Dock's lists can't be read, nothing written")
            return false
        }
        func resetEmpty(afterWrites writes: Int) -> Bool {
            dockLog.error("\(what, privacy: .public): the Dock returned an empty pin list after \(writes) write(s), aborting to protect existing pins")
            return false
        }
        let maxTries = max(1, tries)
        var wrote = 0
        var hadPins = false, wrotePins = false      // before the last write, and in it
        for _ in 1...maxTries {
            guard let now = backend.read() else { return unreadable() }
            // Pins were there, pins were written, and none are there now: a Dock that was reset. That is no success, even when the change
            // asks nothing more of an empty list; and written again, third-party pins would be lost.
            if wrote > 0, hadPins, wrotePins, now.pinned.isEmpty { return resetEmpty(afterWrites: wrote) }
            var next = now
            change(&next)
            if next.same(now) {
                if wrote > 0 { dockLog.log("\(what, privacy: .public): kept by the Dock after \(wrote) write(s)") }
                return true
            }
            if wrote > 0 { dockLog.log("\(what, privacy: .public): the Dock lost the change, writing again") }
            dockLog.log("\(what, privacy: .public): writing \(next.pinned.count) pins, restarting the Dock")
            hadPins = !now.pinned.isEmpty
            wrotePins = !next.pinned.isEmpty
            backend.write(next)
            backend.restart()
            wrote += 1
        }
        // the last restart: did it keep it?
        guard var check = backend.read() else { return unreadable() }
        if wrote > 0, hadPins, wrotePins, check.pinned.isEmpty { return resetEmpty(afterWrites: wrote) }
        let before = check
        change(&check)
        let ok = check.same(before)
        dockLog.log("\(what, privacy: .public): \(ok ? "kept" : "still not kept", privacy: .public) after \(wrote) write(s)")
        return ok
    }

    // MARK: - The Dock's own list and a tile in it

    private static let domain = "com.apple.dock" as CFString

    /// The Dock's pinned apps; [] when it has none, nil when its list can't be read (missing, or not a list of tiles), which says nothing
    /// about what is in the Dock.
    static func pins() -> [[String: Any]]? { readPins() }

    /// Reads the list. A check's seam. The lock guards only which reading is used; the reading itself runs outside it.
    static var readPins: () -> [[String: Any]]? {
        get { pinsReader.withLockUnchecked { $0 } }
        set {
            let old = pinsReader.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}                    // (let go of once the lock is free)
        }
    }
    private static let pinsReader = OSAllocatedUnfairLock<() -> [[String: Any]]?>(uncheckedState: {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue("persistent-apps" as CFString, domain) as? [[String: Any]]
    })

    /// The recently used apps as the Dock has them, whatever they are; nil: a Mac that never showed any.
    fileprivate static func recentApps() -> CFPropertyList? { CFPreferencesCopyAppValue("recent-apps" as CFString, domain) }

    /// A new pin for an app (what `defaults write … persistent-apps -array-add` would add).
    static func tile(_ url: URL) -> [String: Any] {
        ["tile-type": "file-tile",
         "tile-data": ["file-label": url.deletingPathExtension().lastPathComponent,
                       "file-data": ["_CFURLString": url.absoluteString, "_CFURLStringType": 15]]]
    }

    // MARK: - Batch planning & application (backed by DockBatchPlanner)

    /// Converts a Dock plist tile into a `DockEntry`, keeping the raw `_CFURLString` path and bundle id.
    static func entry(
        for tile: [String: Any],
        revision: Int = 0,
        resolveBundleID: ([String: Any]) -> String? = { _ in nil }
    ) -> DockEntry {
        let data = tile["tile-data"] as? [String: Any]
        let rawPath = (data?["file-data"] as? [String: Any])?["_CFURLString"] as? String ?? ""
        let rawBundleID = resolveBundleID(tile) ?? (data?["bundle-identifier"] as? String)
        let bundleID = rawBundleID?.isEmpty == true ? nil : rawBundleID
        return DockEntry(bundleID: bundleID, path: rawPath, revision: revision)
    }

    private static func fileURL(for path: String) -> URL {
        if path.lowercased().hasPrefix("file://"), let url = URL(string: path) { return url }
        return URL(fileURLWithPath: path)
    }

    /// Pure projection of `operations` onto plist `Lists` via `DockBatchPlanner`. Untouched tiles keep their exact plist dictionaries;
    /// newly inserted, renamed, or renewed tiles get fresh `tile(_:)` entries.
    static func planBatch(
        _ operations: [DockBatchOperation],
        to lists: Lists,
        resolveBundleID: ([String: Any]) -> String? = { _ in nil }
    ) -> Lists {
        var renewed: [String: (oldTile: [String: Any]?, revision: Int)] = [:]
        return planBatch(operations, to: lists, resolveBundleID: resolveBundleID, renewed: &renewed)
    }

    private static func planBatch(
        _ operations: [DockBatchOperation],
        to lists: Lists,
        resolveBundleID: ([String: Any]) -> String?,
        renewed: inout [String: (oldTile: [String: Any]?, revision: Int)]
    ) -> Lists {
        guard !operations.isEmpty else { return lists }
        let inPinned: [DockEntry] = lists.pinned.map { tile in
            let base = entry(for: tile, revision: 0, resolveBundleID: resolveBundleID)
            let k = DockPath.key(base.path)
            if !k.isEmpty, let prev = renewed[k] {
                let changed = prev.oldTile.map { !(tile as NSDictionary).isEqual(to: $0) } ?? true
                if changed { return DockEntry(bundleID: base.bundleID, path: base.path, revision: prev.revision) }
            }
            return base
        }
        let inRecent: [DockEntry] = lists.recent.map { tile in
            entry(for: tile, revision: 0, resolveBundleID: resolveBundleID)
        }
        let current = DockLists(pinned: inPinned, recent: inRecent)
        let wanted = DockBatchPlanner.apply(operations, to: current)
        if wanted == current { return lists }

        var usedPinned = Array(repeating: false, count: lists.pinned.count)
        var outPinned: [[String: Any]] = []
        outPinned.reserveCapacity(wanted.pinned.count)
        for out in wanted.pinned {
            if let idx = inPinned.indices.first(where: { !usedPinned[$0] && inPinned[$0] == out }) {
                usedPinned[idx] = true
                outPinned.append(lists.pinned[idx])
                continue
            }
            let outKey = DockPath.key(out.path)
            if !outKey.isEmpty, out.revision > 0 {
                if let idx = inPinned.indices.first(where: {
                    !usedPinned[$0]
                    && inPinned[$0].bundleID == out.bundleID
                    && DockPath.key(inPinned[$0].path) == outKey
                    && out.revision > inPinned[$0].revision
                }) {
                    usedPinned[idx] = true
                    renewed[outKey] = (oldTile: lists.pinned[idx], revision: out.revision)
                } else {
                    renewed[outKey] = (oldTile: nil, revision: out.revision)
                }
            }
            outPinned.append(tile(fileURL(for: out.path)))
        }

        var usedRecent = Array(repeating: false, count: lists.recent.count)
        var outRecent: [[String: Any]] = []
        outRecent.reserveCapacity(wanted.recent.count)
        for out in wanted.recent {
            if let idx = inRecent.indices.first(where: { !usedRecent[$0] && inRecent[$0] == out }) {
                usedRecent[idx] = true
                outRecent.append(lists.recent[idx])
            }
        }
        return Lists(pinned: outPinned, recent: outRecent)
    }

    /// Applies a batch of Dock operations synchronously via `DockBatchPlanner` under the Dock lock: at most one write and one restart
    /// unless the Dock drops the change, and never writing over an empty post-restart Dock reset.
    @discardableResult
    static func applyBatch(
        _ what: String,
        operations: [DockBatchOperation],
        tries: Int = 3,
        resolveBundleID: ([String: Any]) -> String? = { _ in nil }
    ) -> Bool {
        applyBatchNow(what, tries: tries, resolveBundleID: resolveBundleID) { _ in operations }
    }

    /// The same, building the batch from the fresh Dock lists on each attempt.
    @discardableResult
    static func applyBatchNow(
        _ what: String,
        tries: Int = 3,
        resolveBundleID: ([String: Any]) -> String? = { _ in nil },
        postProcess: (inout Lists) -> Void = { _ in },
        operations: (Lists) -> [DockBatchOperation]
    ) -> Bool {
        var renewed: [String: (oldTile: [String: Any]?, revision: Int)] = [:]
        return updateNow(what, { lists in
            let ops = operations(lists)
            if !ops.isEmpty {
                lists = planBatch(ops, to: lists, resolveBundleID: resolveBundleID, renewed: &renewed)
            }
            postProcess(&lists)
        }, tries: tries)
    }

    /// Applies a batch in the background (inline when `DockWriter.inline` is true); `done` runs on the main thread.
    @preconcurrency
    static func updateBatch(
        _ what: String,
        resolveBundleID: @escaping @Sendable ([String: Any]) -> String? = { _ in nil },
        postProcess: @escaping @Sendable (inout Lists) -> Void = { _ in },
        operations: @escaping @Sendable (Lists) -> [DockBatchOperation],
        done: (@Sendable (Bool) -> Void)? = nil
    ) {
        if inline {
            let ok = applyBatchNow(what, resolveBundleID: resolveBundleID, postProcess: postProcess, operations: operations)
            done?(ok)
            return
        }
        queue.async {
            let ok = applyBatchNow(what, resolveBundleID: resolveBundleID, postProcess: postProcess, operations: operations)
            if let done { DispatchQueue.main.async { done(ok) } }
        }
    }
}

extension DockWriter.Backend {
    /// The real Dock.
    static let dock = DockWriter.Backend(
        read: {
            // (the pins missing: the list can't be read. A Mac that never showed recent apps just has none)
            guard let pinned = DockWriter.pins() else { return nil }
            let recent = DockWriter.recentApps()
            guard recent == nil || recent is [[String: Any]] else { return nil }
            return DockWriter.Lists(pinned: pinned, recent: recent as? [[String: Any]] ?? [])
        },
        write: { l in
            let d = "com.apple.dock" as CFString
            CFPreferencesSetAppValue("persistent-apps" as CFString, l.pinned as CFArray, d)
            CFPreferencesSetAppValue("recent-apps" as CFString, l.recent as CFArray, d)
            CFPreferencesAppSynchronize(d)
        },
        restart: {
            let old = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
            // SIGKILL: a normal quit lets the Dock save its in-memory lists over the ones just written
            Installer.run("/usr/bin/killall", ["-KILL", "Dock"])
            // the new Dock: started (another process id) and given a moment to read and settle its lists
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                Thread.sleep(forTimeInterval: 0.25)
                if let a = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
                   a.processIdentifier != old, a.isFinishedLaunching { break }
            }
            Thread.sleep(forTimeInterval: 2)
        })
}
