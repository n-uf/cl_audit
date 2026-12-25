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

import AppKit

enum DockWriter {
    /// The Dock's two lists of apps: pinned (persistent-apps) and recently used (recent-apps).
    struct Lists {
        var pinned: [[String: Any]]
        var recent: [[String: Any]]
        func same(_ o: Lists) -> Bool { (pinned as NSArray).isEqual(o.pinned) && (recent as NSArray).isEqual(o.recent) }
    }

    /// Where the lists live and how the Dock is restarted (the real Dock, or a stand-in for tests).
    struct Backend {
        /// nil: the lists can't be read (never the same as a Dock with nothing pinned).
        var read: () -> Lists?
        var write: (Lists) -> Void
        /// Restarts the Dock and returns once the new one has started and settled.
        var restart: () -> Void
    }

    static var backend = Backend.dock
    static var lockURL = Store.folder.appendingPathComponent("dock.lock")
    /// How long a change waits for another writer's to end, in seconds. A check's seam.
    static var lockWait: TimeInterval = 60
    /// Command-line runs (--sync, --pin) end right after their work, so they change the Dock before returning.
    static var inline = false

    private static let queue = DispatchQueue(label: "local.usage-n-uf.dock-writer", qos: .utility)

    /// Changes the Dock's lists in the background (inline for command-line runs). `done` gets whether the Dock
    /// ended up as asked; it's called on the main thread.
    static func update(_ what: String, _ change: @escaping (inout Lists) -> Void, done: ((Bool) -> Void)? = nil) {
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
        var wrote = 0
        for _ in 1...tries {
            guard let now = backend.read() else { return unreadable() }
            var next = now
            change(&next)
            if next.same(now) {
                if wrote > 0 { dockLog.log("\(what, privacy: .public): kept by the Dock after \(wrote) write(s)") }
                return true
            }
            if wrote > 0 { dockLog.log("\(what, privacy: .public): the Dock lost the change, writing again") }
            dockLog.log("\(what, privacy: .public): writing \(next.pinned.count) pins, restarting the Dock")
            backend.write(next)
            backend.restart()
            wrote += 1
        }
        // the last restart: did it keep it?
        guard var check = backend.read() else { return unreadable() }
        let before = check
        change(&check)
        let ok = check.same(before)
        dockLog.log("\(what, privacy: .public): \(ok ? "kept" : "still not kept", privacy: .public) after \(wrote) write(s)")
        return ok
    }
}

extension DockWriter.Backend {
    /// The real Dock.
    static let dock = DockWriter.Backend(
        read: {
            // (the pins missing: the list can't be read. A Mac that never showed recent apps just has none)
            guard let pinned = DockManager.pins() else { return nil }
            let recent = CFPreferencesCopyAppValue("recent-apps" as CFString, DockManager.dock)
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
