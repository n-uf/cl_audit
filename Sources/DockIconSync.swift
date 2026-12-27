// DockIconSync: makes the Dock icon apps match the profiles. It stands above what it uses: Installer (Installer.swift) makes, renames and signs
// one app, AccountRemoval (Removal.swift) takes one away with what macOS kept for it, DockManager (Dock.swift) moves the Dock's pins.

import AppKit
import os

enum DockIconSync {
    /// Make /Applications match the account list: add, update, rename and remove icon apps,
    /// then start the ones that aren't running. `source` is the app to copy (this one). While another process changes them,
    /// nothing is done, and the log says so.
    @discardableResult
    static func sync(_ accounts: [AccountEntry], source: URL = Bundle.main.bundleURL) -> [String] {
        let depth = busy.withLock { $0 += 1; return $0 }
        defer { busy.withLock { $0 -= 1 } }
        let lock: BundleSwapLock
        // (inside another sync, which waits on the run loop for an app to quit: that one can't go on while this one waits)
        do { lock = try Installer.lockBundles(wait: depth > 1 ? 0 : nil) }
        catch { return ["couldn't update the Dock icon apps: \(PlainWords.why(error))"] }
        var restyled: [URL] = []
        let log = syncLocked(accounts, source: source, restyled: &restyled)
        lock.release()                      // the Dock has a lock of its own, and a restart to wait for
        // Last: the Dock's pins follow the profiles by id (a renamed app's pin moves in place, leftovers go, new looks
        // get a fresh entry), in one Dock restart at most.
        DockManager.reconcilePins(accounts, renew: restyled)
        // the agent pins and starts what this sync just installed
        DistributedNotificationCenter.default().postNotificationName(Installer.appsChangedNote, object: nil, userInfo: nil, deliverImmediately: true)
        return log
    }

    private static func syncLocked(_ accounts: [AccountEntry], source: URL, restyled: inout [URL]) -> [String] {
        var log: [String] = []
        // (compared as written, no link followed)
        let wanted = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, Installer.appURL($0)) })
        for (url, id) in Installer.installed() where wanted[id]?.path != url.path {
            if let to = wanted[id], let e = accounts.first(where: { $0.id == id }) {
                guard Installer.hasPlainName(e) else {
                    log.append("couldn't rename \(url.deletingPathExtension().lastPathComponent): the new name can't be an app's")
                    continue
                }
                // (a link where it should go is never written through nor taken away: the app stays under its old name)
                if Installer.fileKind(to) == S_IFLNK {
                    log.append("couldn't rename \(url.deletingPathExtension().lastPathComponent): a link is in the new name's place")
                    continue
                }
                // Renamed: the same app moves to its new name. Its bundle id, settings, login item and Dock place stay;
                // the change is cl_audit's, so it mustn't read "not in the Dock" as "hidden".
                DockManager.markChange(bundleID: Installer.bundleID(e))
                Installer.stop(url)
                if Installer.moveLocked(url, to: to, for: e) { log.append("renamed \(url.deletingPathExtension().lastPathComponent) → \(to.deletingPathExtension().lastPathComponent)"); continue }
                // couldn't move it: the old copy goes and a new one is installed below
                try? FileManager.default.removeItem(at: url)
                Installer.run(Installer.lsregister, ["-u", url.path])
                log.append("removed \(url.deletingPathExtension().lastPathComponent)")
            } else if Store.isGone(id) {
                // The profile is gone (one that can't be read isn't): everything macOS and the app kept for it goes too.
                Installer.stop(url)
                try? FileManager.default.removeItem(at: url)
                AccountRemoval.purgeApp(id: id, app: url)
                log.append("removed \(url.deletingPathExtension().lastPathComponent)")
            }
        }
        // Leftovers of accounts removed by earlier versions.
        let live = Set(accounts.map(\.id)).union(Installer.installed().map(\.id))
        for id in AccountRemoval.orphanIDs(keeping: live) where Store.isGone(id) {
            AccountRemoval.purgeApp(id: id, app: Installer.appsFolder.appendingPathComponent("cl_audit \(id).app"))
            log.append("cleaned up \(id)")
        }
        for e in accounts {
            let dst = Installer.appURL(e)
            // A copy is made once Usage in the Dock is on; one already made is kept (and kept up to date) when it's
            // turned off, so it comes back as it was. The agent reads the usage either way.
            let exists = FileManager.default.fileExists(atPath: dst.path)
            // A disabled profile has none: the agent takes it away as soon as the profile is disabled, and this does where the agent
            // isn't running. Everything set for it stays, its place in the Dock too, so the next sync after it is on again makes it.
            guard e.enabled else {
                AccountRemoval.removeDockAppLocked(id: e.id, app: dst)
                if exists { log.append("removed \(dst.deletingPathExtension().lastPathComponent)") }
                continue
            }
            guard e.runs.dockIcon || exists else { continue }
            if Installer.needsInstall(e, at: dst, source: source) {
                let lookChanged = Installer.lookDiffers(e, at: dst)
                let wasRunning = Installer.isRunning(e)
                // one you started stays yours after the restart (the agent quits only its own once the Dock draws the tile)
                let yours = Installer.running(e).contains { !DockTile.agentStarted(Processes.arguments(of: $0.processIdentifier)) }
                Installer.stop(dst)
                do { try Installer.installLocked(e, at: dst, source: source); log.append("installed \(dst.deletingPathExtension().lastPathComponent)") }
                catch { log.append("couldn't install \(e.name): \(PlainWords.why(error))"); continue }
                if lookChanged { restyled.append(dst) }
                // as it was: running again if it ran (in the background, its window left as it is); nothing else is
                // started here, the agent runs the opening rules
                if wasRunning && e.runs.dockIcon {
                    Installer.run("/usr/bin/open", ["-g", dst.path, "--args", "--no-follow"] + (yours ? [DockTile.startedByYou] : []))
                }
            }
        }
        return log
    }

    // MARK: Redrawing the icon file when a profile's look changes

    /// The Dock keeps the picture of a pinned tile with its Dock entry, even through restarts: re-registering, a new
    /// date, a renamed icon file, starting the app or restarting the Dock don't reach it. So once a pinned copy's
    /// style, colour or frame changed, its Dock entry is renewed in place and the Dock restarted (once for all of
    /// them), as for Show in the Dock. A copy only reinstalled for a new build keeps its look and leaves the Dock alone.
    static func refreshDock(_ restyled: [URL]) {
        guard !restyled.isEmpty else { return }
        DockManager.reconcilePins(Store.load(), renew: restyled)
    }

    /// Above zero while `sync` or `refreshLooks` runs (both wait on the run loop while an app quits, so a timer could
    /// otherwise start one inside the other).
    private static let busy = OSAllocatedUnfairLock(initialState: 0)
    private static let lookWork = OSAllocatedUnfairLock<DispatchWorkItem?>(uncheckedState: nil)

    /// Called by cl_audit whenever the profiles were saved (Settings, or a Dock icon's own menu): a moment after the
    /// last change, redraws the icon file of each profile whose style, colour or frame changed. Waiting lets a run
    /// of clicks through the styles end in one reinstall, not one per click.
    static func lookMayHaveChanged(after delay: TimeInterval = 2.5) {
        let w = DispatchWorkItem {
            if busy.withLock({ $0 }) > 0 { lookMayHaveChanged(after: 1); return }
            refreshLooks(Store.active())
        }
        let old = lookWork.withLockUnchecked { held -> DispatchWorkItem? in
            let was = held; held = w; return was
        }
        old?.cancel()
        withExtendedLifetime(old) {}
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// Reinstalls the stopped copies whose look changed, so the picture shown while the app isn't running matches
    /// the live tile. A running copy draws its own tile, so it's left alone until it quits (cl_audit calls this again
    /// then): no restart of the app or the Dock while you try styles. Renames, new and removed profiles are left
    /// to `sync`.
    @discardableResult
    static func refreshLooks(_ accounts: [AccountEntry], source: URL = Bundle.main.bundleURL) -> [String] {
        // (nothing to redraw, no lock: it would make the data folder again after an uninstall)
        guard accounts.contains(where: { Installer.lookDiffers($0, at: Installer.appURL($0)) && !Installer.isRunning($0) }) else { return [] }
        let depth = busy.withLock { $0 += 1; return $0 }
        defer { busy.withLock { $0 -= 1 } }
        let lock: BundleSwapLock
        do { lock = try Installer.lockBundles(wait: depth > 1 ? 0 : nil) }
        catch { return ["couldn't redraw the Dock icon apps: \(PlainWords.why(error))"] }
        var restyled: [URL] = []
        let log = refreshLooksLocked(accounts, source: source, restyled: &restyled)
        lock.release()
        refreshDock(restyled)
        return log
    }

    private static func refreshLooksLocked(_ accounts: [AccountEntry], source: URL, restyled: inout [URL]) -> [String] {
        var log: [String] = []
        for e in accounts {
            let dst = Installer.appURL(e)
            guard Installer.lookDiffers(e, at: dst), !Installer.isRunning(e) else { continue }
            do { try Installer.installLocked(e, at: dst, source: source); log.append("redrew \(dst.deletingPathExtension().lastPathComponent)") }
            catch { log.append("couldn't redraw \(e.name): \(PlainWords.why(error))"); continue }
            restyled.append(dst)
        }
        return log
    }
}
