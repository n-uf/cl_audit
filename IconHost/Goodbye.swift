// Goodbye: cl_audit.app is gone and nothing of it runs any more but this Dock icon app: whether what it left goes to the Trash too.
//
// (Moved to the Trash with its agent running, cl_audit asks this itself: Uninstall.offerTrashCleanup. This is for an app that was deleted
// outright.) The wait first is cl_kit's TrashWatcher: 5 seconds of awake time, given up when a cl_audit is back in its place, so an update
// asks nothing. Only what is provably cl_audit's own goes, and only to the Trash: its data folder and the Dock icon apps. What needs
// cl_audit itself stays, and is harmless: Waiting on you's entries in Claude Code's settings (each does nothing once its helper is gone),
// backups in a folder of the person's own (whose they are is read by cl_audit), and pins in the Dock.

import AppKit
import AppLifecycle

@MainActor final class Goodbye {
    private var watcher: TrashWatcher?
    private static let asked = "trashOfferFor"

    /// cl_audit stands in neither Applications folder, its agent isn't running, and the copy the agent last ran from (one kept
    /// elsewhere) isn't there either. An agent that waits with cl_audit in the Trash holds no lease but answers a ping: the question is its own.
    private nonisolated static func managerGone() -> Bool {
        guard !TrashWatch.installed(), !DockTile.agentRuns() else { return false }
        if case .acked = AuditIPCClient().send(.ping) { return false }
        struct Mark: Decodable { var path: String }
        guard let data = SafeRead.whole(AppPlaces.agentMarkURL.path, max: SafeRead.recordMax), let mark = try? JSONDecoder().decode(Mark.self, from: data),
              let app = mark.path.components(separatedBy: "/Contents/").first, !app.contains("/.Trash/"), !app.contains("/.Trashes/") else { return true }
        return TrashWatch.identifier(of: URL(fileURLWithPath: app)) != ManagerOpen.appID
    }

    /// Asked once per time cl_audit goes: the answer is kept.
    func offer() {
        let defaults = UserDefaults.standard
        guard Self.managerGone() else { defaults.removeObject(forKey: Self.asked); return }
        guard defaults.string(forKey: Self.asked) == nil else { return }
        let w = TrashWatcher(gone: { Self.managerGone() })
        watcher = w
        // (the watcher asks and answers on the main queue)
        w.begin { [weak self] answer in MainActor.assumeIsolated { self?.answered(answer) } }
    }

    private func answered(_ answer: TrashWatcher.Answer) {
        watcher = nil
        guard answer == .ask else { return }
        UserDefaults.standard.set("gone", forKey: Self.asked)
        // (from the run loop: inside this block of the main queue the question would hold back every other one, the tile's too)
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated {
                self?.ask()
                // (still here: cl_audit came back while the question stood)
                UserDefaults.standard.removeObject(forKey: Self.asked)
            }
        }
    }

    /// The Dock icon apps, provably cl_audit's: by a bundle id under its own and the profile id in their Info.plist.
    private static func iconApps() -> [URL] {
        TrashWatch.places.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }.filter { app in
            guard app.pathExtension == "app", let i = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return false }
            return i["UsageAccountID"] is String && (i["CFBundleIdentifier"] as? String)?.hasPrefix(ManagerOpen.appID + ".") == true
        }
    }

    /// Returns only when cl_audit came back; either answer ends this app.
    private func ask() {
        let apps = Self.iconApps()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "cl_audit isn't in Applications any more"
        a.informativeText = "Its settings, saved usage and backups\(apps.isEmpty ? "" : " and \(apps.count) Dock icon app\(apps.count == 1 ? "" : "s")") are still on this Mac. Move them to the Trash too? Every Claude Code and Claude window folder is kept, and so are backups you keep in a folder of your own.\n\nPut cl_audit back and this question goes away; its own Uninstall (Settings ▸ General) also tidies the Dock and Claude Code's settings."
        a.addButton(withTitle: "Move Data to Trash")
        a.addButton(withTitle: "Keep Data")
        // (looked at twice a second while the question stands: Put Back or a new copy takes it away)
        let watch = Timer(timeInterval: 0.5, repeats: true) { _ in if !Self.managerGone() { MainActor.assumeIsolated { NSApp.abortModal() } } }
        RunLoop.main.add(watch, forMode: .modalPanel)
        let said = a.runModal()
        watch.invalidate()
        a.window.orderOut(nil)
        // (and once more as it is answered: a copy that is back is never cleaned up after)
        guard Self.managerGone(), said == .alertFirstButtonReturn || said == .alertSecondButtonReturn else { return }
        if said == .alertFirstButtonReturn { moveData(apps) }
        exit(0)
    }

    private func moveData(_ apps: [URL]) {
        let own = Bundle.main.bundleIdentifier
        for app in apps {
            guard let bundle = TrashWatch.identifier(of: app), bundle != own else { continue }
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).forEach { $0.terminate() }
        }
        // (the data folder last: the other icon apps read it until they have quit)
        let failed = (apps + [AppPlaces.folder]).filter { url in
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            return (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) == nil || FileManager.default.fileExists(atPath: url.path)
        }
        guard !failed.isEmpty else { return }
        let a = NSAlert()
        a.messageText = "Some of cl_audit's data couldn't be moved to the Trash"
        a.informativeText = "Still in its place: " + failed.map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: ", ") + ". Move it to the Trash yourself."
        a.addButton(withTitle: "Done")
        a.runModal()
    }
}
