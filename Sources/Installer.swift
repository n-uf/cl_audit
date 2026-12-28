// Installer: keeps one Dock icon app per profile in /Applications, and finds the folders the settings window offers (Detect).
//
//   ~/Library/Application Support/usage-n-uf/icon-fingerprints/<id>.json what each icon app was made of (IconHostIntegrity.swift)
//   ~/Library/Application Support/usage-n-uf/bundles.lock     held by whoever changes the icon apps
//
// The settings app ("cl_audit") has no account of its own. Each icon app's Info.plist carries UsageAccountID, so it knows which entry of
// accounts.json (Config.swift) it shows.

import AppKit
import audit_ui
import CryptoKit
import os
import ProfileCore
import Runs
import SafeFS

// MARK: - Finding folders for the settings window

enum Detect {
    /// Claude Code settings folders: ~/.claude (always, even before it exists) plus every ~/.claude-* folder (cl_kit's
    /// AccountSources.claudeFolders: links to folders included, never claude-transplant's ~/.claude-switch), with the account
    /// each is set up for.
    static func configFolders() -> [FolderChoice] {
        let dirs = ["~/.claude"] + AccountSources.claudeFolders(home: NSHomeDirectory()).filter { $0 != "~/.claude" }
        return dirs.map { FolderChoice(path: $0, detail: Account.expectedEmail(configDir: $0)) }
    }

    /// Claude desktop data folders other than the standard one ("Claude-…" in Application Support).
    static func desktopDataFolders() -> [FolderChoice] {
        let support = expand("~/Library/Application Support")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: support)) ?? []
        return names.sorted()
            .filter { $0.hasPrefix("Claude-") && $0 != "Claude-3p" }
            .map { FolderChoice(path: "~/Library/Application Support/\($0)", detail: nil) }
    }
}

// MARK: - Installing one icon app per account

enum Installer {
    static let managerID = ManagerOpen.appID
    /// Where the Dock icon apps are kept. A check's seam.
    static var appsFolder: URL {
        get { appsFolderHeld.withLock { $0 } }
        set { appsFolderHeld.withLock { $0 = newValue } }
    }
    private static let appsFolderHeld = OSAllocatedUnfairLock(initialState: ManagerOpen.appsFolder)
    static var oldAppsFolders: [URL] { ManagerOpen.oldAppsFolders }
    /// The program of a Dock icon app (IconHost/), as cl_audit.app carries it and as each app's own.
    static let iconProgram = "AuditIconHost"
    static func iconHost(in source: URL) -> URL { source.appendingPathComponent("Contents/Helpers/\(iconProgram)") }

    static func appURL(_ e: AccountEntry) -> URL {
        appsFolder.appendingPathComponent("cl_audit \(e.name.trimmingCharacters(in: .whitespaces)).app")
    }

    static func bundleID(_ e: AccountEntry) -> String { "\(managerID).\(e.id)" }

    static func info(_ app: URL) -> NSDictionary? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    }

    /// Dock icon apps installed (here or in an old location): provably cl_audit's, by a bundle id under
    /// local.usage-n-uf. and the profile id in their Info.plist.
    static func installed() -> [(url: URL, id: String)] {
        // (each path is its folder's as given and a name in it, as appURL makes them, so the two compare as they are)
        let urls = ([appsFolder] + oldAppsFolders).flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appendingPathComponent($0) }
        }
        return urls.compactMap { u in
            guard u.pathExtension == "app", let i = info(u), let id = i["UsageAccountID"] as? String,
                  (i["CFBundleIdentifier"] as? String)?.hasPrefix(managerID + ".") == true else { return nil }
            return (u, id)
        }
    }

    // MARK: One process at a time

    /// Held by whoever changes a Dock icon app, in any cl_audit process (BundleSwapLock). A check's seam, as the wait is.
    static var bundleLockURL: URL {
        get { bundleLockURLHeld.withLock { $0 } }
        set { bundleLockURLHeld.withLock { $0 = newValue } }
    }
    private static let bundleLockURLHeld = OSAllocatedUnfairLock(initialState: Store.folder.appendingPathComponent("bundles.lock"))
    /// How long a change waits for another one's to end, in seconds.
    static var bundleLockWait: TimeInterval {
        get { bundleLockWaitHeld.withLock { $0 } }
        set { bundleLockWaitHeld.withLock { $0 = newValue } }
    }
    private static let bundleLockWaitHeld = OSAllocatedUnfairLock<TimeInterval>(initialState: BundleSwapLock.defaultTimeout)
    /// The lock AtomicBundleSwap takes for its one step. It always takes one, and a process that holds `bundleLockURL` can't take that
    /// again: so a file of its own, taken only under `bundleLockURL`, where nobody else wants it.
    private static var swapLockURL: URL {
        bundleLockURL.deletingLastPathComponent().appendingPathComponent(bundleLockURL.deletingPathExtension().lastPathComponent + "-swap.lock")
    }

    /// The right to change Dock icon apps, or an error: then nothing may be changed. Whoever holds it calls the `…Locked` functions only.
    static func lockBundles(wait: TimeInterval? = nil) throws -> BundleSwapLock {
        do { return try BundleSwapLock.acquire(at: bundleLockURL, timeout: wait ?? bundleLockWait) }
        catch {
            dockLog.error("the Dock icon apps weren't changed: \(PlainWords.why(error), privacy: .public)")
            throw error
        }
    }

    // MARK: What each app was made of

    static var fingerprintsFolder: URL { Store.folder.appendingPathComponent("icon-fingerprints") }

    /// Where the fingerprint of a profile's Dock icon app is kept; nil: its id is no plain file name.
    static func fingerprintURL(for id: String) -> URL? {
        // (by its bytes too: as characters, a "/" with a combining mark after it is no "/")
        guard DockTile.plainID(id) != nil, !id.utf8.contains(UInt8(ascii: "/")) else { return nil }
        return fingerprintsFolder.appendingPathComponent("\(id).json")
    }

    /// The fingerprint kept for it; nil: none, or one that can't be read as itself (a link, another file kind, not a fingerprint).
    static func storedFingerprint(for id: String) -> IconHostIntegrity.BundleFingerprint? {
        guard let url = fingerprintURL(for: id),
              let data = try? Folder(fingerprintsFolder.path).read(url.lastPathComponent, max: 4096) else { return nil }
        return try? JSONDecoder().decode(IconHostIntegrity.BundleFingerprint.self, from: data)
    }

    /// Whether the app at `app` still is the one cl_audit made for the profile, by the fingerprint kept for it (none: no). Only then may its
    /// program be run, or the app be signed anew. A link in the place of the app or of a part of it: no.
    static func isAsMade(_ app: URL, id: String) -> Bool {
        guard let expected = storedFingerprint(for: id) else { return false }
        return !IconHostIntegrity.needsInstall(installed: app, executableName: iconProgram, expected: expected)
    }

    /// Written whole or not at all, the owner's only; a link in the file's place is replaced, one in the folder's place refused.
    private static func store(_ fingerprint: IconHostIntegrity.BundleFingerprint, for id: String) throws {
        guard let url = fingerprintURL(for: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(fingerprint)
        try FileManager.default.createDirectory(at: fingerprintsFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Folder(fingerprintsFolder.path).replace(url.lastPathComponent, data)
    }

    /// The app is gone, or about to be: so is its fingerprint. Makes no folder.
    static func removeFingerprint(for id: String) {
        guard let url = fingerprintURL(for: id) else { return }
        try? Folder(fingerprintsFolder.path).remove(url.lastPathComponent)
    }

    // MARK: Making, renaming and signing one app (DockIconSync makes them all match the profiles)

    static func needsInstall(_ e: AccountEntry, at dst: URL, source: URL) -> Bool {
        guard let i = info(dst),
              i["UsageAccountID"] as? String == e.id,
              i["UsageLabel"] as? String == e.label,
              i["UsageColor"] as? String == e.color.rawValue,
              i["UsageFrame"] as? String == (e.frame?.rawValue ?? "none"),
              i["UsageStyle"] as? String == e.style.rawValue,
              i["CFBundleName"] as? String == dst.deletingPathExtension().lastPathComponent,
              i["CFBundleIdentifier"] as? String == bundleID(e) else { return true }
        // a copy that names a Dock tile plug-in it no longer has (a copy that couldn't get one names none: installing it
        // again on every sync wouldn't help; the next build tries again)
        if i["NSDockTilePlugIn"] != nil,
           !FileManager.default.fileExists(atPath: dst.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)").path) { return true }
        // Signing a copy changes its programs, so copies are matched by the ones they were made from.
        guard i["UsageBuild"] as? String == iconStamp(source) else { return true }
        // What the copy says of itself isn't enough: its program and Info.plist must be the ones it was made with. A copy from before
        // fingerprints were kept has none, and is made again once.
        return !isAsMade(dst, id: e.id)
    }

    /// A short fingerprint of an app's program (the agent's mark says it: Agent.swift).
    static func buildStamp(_ source: URL) -> String { stamp([source.appendingPathComponent("Contents/MacOS/UsageDock")]) }

    /// A short fingerprint of what a Dock icon app is made of (the icon host and the Dock tile plug-in), stored in its Info.plist: one
    /// made of the same two is up to date, whatever else changed in cl_audit.
    static func iconStamp(_ source: URL) -> String {
        stamp([iconHost(in: source), source.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)/Contents/MacOS/DockTile")])
    }

    private static func stamp(_ programs: [URL]) -> String {
        var hash = SHA256()
        for p in programs {
            guard let data = try? Data(contentsOf: p, options: .alwaysMapped) else { return "unknown" }
            hash.update(data: data)
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// A rename: moves the profile's app to its new name and writes that name inside it (re-signed and registered
    /// again), instead of building a new one. False when it couldn't (then sync installs a fresh copy).
    static func move(_ from: URL, to: URL, for e: AccountEntry) -> Bool {
        guard let lock = try? lockBundles() else { return false }
        defer { lock.release() }
        return moveLocked(from, to: to, for: e)
    }

    static func moveLocked(_ from: URL, to: URL, for e: AccountEntry) -> Bool {
        let fm = FileManager.default
        // Only an app that still is what cl_audit made: a new signature and fingerprint would pass a changed one off as cl_audit's
        guard isAsMade(from, id: e.id) else { return false }
        if let kind = fileKind(to) {
            // something already at the new name: only a copy of this same profile, or a broken one, may be replaced; never a link
            guard kind == S_IFDIR, info(to).map({ $0["UsageAccountID"] as? String == e.id }) ?? true else { return false }
            try? fm.removeItem(at: to)
        }
        guard (try? fm.moveItem(at: from, to: to)) != nil else { return false }
        run(lsregister, ["-u", from.path])
        let plistURL = to.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSMutableDictionary(contentsOf: plistURL) else { return false }
        let name = to.deletingPathExtension().lastPathComponent
        plist["CFBundleName"] = name
        plist["CFBundleDisplayName"] = name
        guard (try? plist.write(to: plistURL)) != nil,
              run("/usr/bin/codesign", ["--force", "--sign", "-", to.path]) == 0 else { return false }
        do { try store(IconHostIntegrity.fingerprint(of: to, executableName: iconProgram), for: e.id) }
        catch {
            dockLog.error("\(e.id, privacy: .public): renamed, but its fingerprint wasn't kept: \(PlainWords.why(error), privacy: .public)")
            return false
        }
        forgetOldIcon(to)
        return true
    }

    /// What is at `url` itself, a link not followed; nil: nothing is.
    static func fileKind(_ url: URL) -> mode_t? {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0 ? st.st_mode & S_IFMT : nil
    }

    static func isLink(_ url: URL) -> Bool { fileKind(url) == S_IFLNK }

    /// Nothing at all is at `url`, not even a link that leads nowhere. What can't be looked at counts as something.
    static func isAbsent(_ url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    /// Whether the profile's name can be an app's: one name in a folder, as AccountEntry.problem asks of it. The profiles file can be edited
    /// by hand. (By its bytes: as characters, a "/" with a combining mark after it is no "/".)
    static func hasPlainName(_ e: AccountEntry) -> Bool { !e.name.utf8.contains { $0 == UInt8(ascii: "/") || $0 == 0 } }

    /// What a Dock icon app's Info.plist keeps of cl_audit's: not its address (cl-audit://, which the Capacity widget's click uses: a copy that
    /// claimed it too could be the app macOS opens the address with), nor what only cl_audit asks macOS for.
    static func stripAppOnlyKeys(_ plist: NSMutableDictionary) {
        plist.removeObject(forKey: "CFBundleURLTypes")
        plist.removeObject(forKey: "NSAppleEventsUsageDescription")
    }

    /// A new Dock icon app is made beside its place under a name that starts with this. It ends in no ".app", so neither macOS nor
    /// `installed()` takes a half-made one for an app.
    static let stagingPrefix = ".cl_audit-staging-"

    /// A profile's Dock icon app, made here: the icon host as its one program, the Dock tile plug-in, its own icon and Info.plist. Nothing
    /// else of cl_audit's is in it. It is made and signed beside `dst` and takes its place in one step: on any error before that, what was
    /// at `dst` and its fingerprint are as they were.
    static func install(_ e: AccountEntry, at dst: URL, source: URL) throws {
        let lock = try lockBundles()
        defer { lock.release() }
        try installLocked(e, at: dst, source: source)
    }

    static func installLocked(_ e: AccountEntry, at dst: URL, source: URL) throws {
        let fm = FileManager.default, folder = dst.deletingLastPathComponent()
        guard fingerprintURL(for: e.id) != nil, hasPlainName(e) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard let plist = NSMutableDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")) else { throw CocoaError(.fileReadCorruptFile) }
        guard fm.fileExists(atPath: iconHost(in: source).path) else { throw CocoaError(.fileNoSuchFile) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // (what a process that was stopped half-way left: only the lock's holder makes one, so none of these is in use)
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(stagingPrefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        let staged = folder.appendingPathComponent(stagingPrefix + UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        let contents = staged.appendingPathComponent("Contents")
        for f in ["MacOS", "Resources"] { try fm.createDirectory(at: contents.appendingPathComponent(f), withIntermediateDirectories: true) }
        try fm.copyItem(at: iconHost(in: source), to: contents.appendingPathComponent("MacOS/\(iconProgram)"))
        let tile = installTile(e, at: staged, source: source)
        // A downloaded cl_audit carries macOS's download mark, and the copy would too: every Dock icon app
        // would then ask to be allowed in Privacy & Security. The copy is made here, so it isn't a download.
        run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])

        let plistURL = contents.appendingPathComponent("Info.plist")
        let name = dst.deletingPathExtension().lastPathComponent
        plist["CFBundleExecutable"] = iconProgram
        plist["CFBundleIdentifier"] = bundleID(e)
        plist["CFBundleName"] = name
        plist["CFBundleDisplayName"] = name
        plist["UsageAccountID"] = e.id
        plist["UsageLabel"] = e.label
        plist["UsageColor"] = e.color.rawValue
        plist["UsageFrame"] = e.frame?.rawValue ?? "none"
        plist["UsageStyle"] = e.style.rawValue
        plist["UsageBuild"] = iconStamp(source)
        plist["NSDockTilePlugIn"] = tile ? DockTile.bundleName : nil
        stripAppOnlyKeys(plist)
        try plist.write(to: plistURL)

        let tmp = fm.temporaryDirectory.appendingPathComponent("usage-n-uf-\(e.id).iconset")
        try? fm.removeItem(at: tmp)
        Painter.writeIconset(label: e.label, style: e.style, tint: e.color, frame: e.frame, to: tmp)
        run("/usr/bin/iconutil", ["-c", "icns", "-o", contents.appendingPathComponent("Resources/AppIcon.icns").path, tmp.path])
        try? fm.removeItem(at: tmp)

        // The app is made here, so it is signed here (ad hoc, like the build), with no entitlement.
        if run("/usr/bin/codesign", ["--force", "--sign", "-", staged.path]) != 0 { throw CocoaError(.fileWriteUnknown) }
        let fingerprint = try IconHostIntegrity.fingerprint(of: staged, executableName: iconProgram)
        try AtomicBundleSwap.replace(destination: dst, withStaged: staged, lockURL: swapLockURL, executableName: iconProgram, expected: fingerprint)
        // (not kept: the new app is in place all the same, and the next sync makes it again)
        let kept = Result { try store(fingerprint, for: e.id) }
        forgetOldIcon(dst)
        try kept.get()
    }

    /// The Dock tile plug-in (DockTile/) from `source` into the copy's PlugIns, its Info.plist naming the copy's profile,
    /// build and class (DockTile.className), signed before the copy is. False when `source` has none (an older build) or
    /// it couldn't be placed: the copy then names no plug-in and draws its tile only while it runs.
    static func installTile(_ e: AccountEntry, at dst: URL, source: URL) -> Bool {
        let fm = FileManager.default
        let from = source.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)")
        guard fm.fileExists(atPath: from.path) else { return false }
        let plugIns = dst.appendingPathComponent("Contents/PlugIns"), to = plugIns.appendingPathComponent(DockTile.bundleName)
        let build = iconStamp(source)
        do {
            try fm.createDirectory(at: plugIns, withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: to)
            let url = to.appendingPathComponent("Contents/Info.plist")
            guard let p = NSMutableDictionary(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
            p["CFBundleIdentifier"] = bundleID(e) + ".docktile"
            p["UsageAccountID"] = e.id
            p["UsageBuild"] = build
            p["NSPrincipalClass"] = DockTile.className(e.id, build: build)
            try p.write(to: url)
            guard run("/usr/bin/codesign", ["--force", "--sign", "-", to.path]) == 0 else { throw CocoaError(.fileWriteUnknown) }
            return true
        } catch {
            try? fm.removeItem(at: plugIns)
            return false
        }
    }

    /// macOS keeps showing an app's old icon after the file changed: a new date on the bundle and registering it
    /// again with Launch Services make Cmd-Tab and Finder read the new icon file. The Dock needs `DockIconSync.refreshDock`.
    static func forgetOldIcon(_ app: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
        run(lsregister, ["-f", app.path])
    }

    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// The installed copy shows a different style, colour or frame than its profile has now.
    static func lookDiffers(_ e: AccountEntry, at dst: URL) -> Bool {
        guard let i = info(dst), i["UsageAccountID"] as? String == e.id else { return false }
        return i["UsageStyle"] as? String != e.style.rawValue
            || i["UsageColor"] as? String != e.color.rawValue
            || i["UsageFrame"] as? String != (e.frame?.rawValue ?? "none")
    }

    /// A profile's Dock icon app while it runs, by its bundle id: the same before and after a rename.
    static func running(_ e: AccountEntry) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID(e))
    }

    /// The one that was clicked, for what comes forward in its place (Handover); nil: none runs.
    static func iconApp(_ e: AccountEntry) -> NSRunningApplication? { running(e).first { !$0.isTerminated } }

    /// The app at `url` while it runs: by its bundle id when it's a Dock icon app, else by its path.
    static func running(_ url: URL) -> [NSRunningApplication] {
        if let id = info(url)?["CFBundleIdentifier"] as? String, id.hasPrefix(managerID + ".") {
            return NSRunningApplication.runningApplications(withBundleIdentifier: id)
        }
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    static func isRunning(_ e: AccountEntry) -> Bool { !running(e).isEmpty }
    static func isRunning(_ url: URL) -> Bool { !running(url).isEmpty }

    static func stop(_ url: URL) {
        let apps = running(url)
        guard !apps.isEmpty else { return }
        // (off the main thread the run loop has nothing to wait for and returns at once: the wait would spin)
        func pause(_ seconds: TimeInterval) {
            if Thread.isMainThread { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) } else { Thread.sleep(forTimeInterval: seconds) }
        }
        if let id = info(url)?["UsageAccountID"] as? String {
            DistributedNotificationCenter.default().postNotificationName(quietQuitNote, object: id, userInfo: nil, deliverImmediately: true)
            pause(0.3)
        }
        apps.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(3)
        while apps.contains(where: { !$0.isTerminated }) && Date() < deadline { pause(0.1) }
        apps.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
    }

    /// Posted after cl_audit installed, renamed or removed Dock icon apps.
    static let appsChangedNote = AppPlaces.appsChanged
    static let iconQuitNote = DockTile.iconQuitNote
    static let quietQuitNote = DockTile.quietQuitNote
    /// Asks the agent to fetch every profile's numbers now, or one's (its id as the object).
    static let refreshAllNote = AppPlaces.refreshAll

    // Opening cl_audit itself, from any of its programs (ManagerOpen.swift).
    static let openSettingsNote = ManagerOpen.settingsNote
    static let sectionKey = ManagerOpen.sectionKey
    static let openDashboardNote = ManagerOpen.dashboardNote
    static let authReturnNote = ManagerOpen.authReturnNote
    static let openSwitchNote = ManagerOpen.switchNote
    static func settingsArguments(account: String?, section: String?) -> [String] { ManagerOpen.settingsArguments(account: account, section: section) }
    // (On the main actor, as ManagerOpen's are; the rest of Installer is not.)
    @preconcurrency @MainActor static func openDashboard() { ManagerOpen.dashboard() }
    @preconcurrency @MainActor static func openSettings(account: String? = nil, section: String? = nil) { ManagerOpen.settings(account: account, section: section) }
    /// Open Settings where a link points (SettingsLink): the profile's page, at its section.
    @preconcurrency @MainActor static func openSettings(_ link: SettingsLink) { openSettings(account: link.profile, section: link.section) }

    /// A check's stand-in for the open (so a check never starts or notifies the real app). The lock guards only which one is used;
    /// it runs outside it.
    static var authReturnSeam: ((String) -> Void)? {
        get { authReturnOpening.withLockUnchecked { $0 } }
        set {
            let old = authReturnOpening.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}
        }
    }
    private static let authReturnOpening = OSAllocatedUnfairLock<((String) -> Void)?>(uncheckedState: nil)

    /// Opens cl_audit on the place a pending sign-in of this profile left (a cl_audit that isn't running starts and finds the
    /// pending return itself: AuthReturn.Event.launch).
    @preconcurrency @MainActor static func openAuthReturn(profile: String, inPlaceOf front: NSRunningApplication? = nil) {
        if let seam = authReturnSeam { seam(profile); return }
        ManagerOpen.open(authReturnNote, object: profile, inPlaceOf: front)
    }

    /// Open cl_audit on the Switch page for `key` ("<profile>~<standby account>"): from the menu bar icon's menu, or the alert's
    /// Switch button.
    @preconcurrency @MainActor static func openSwitch(_ key: String, inPlaceOf front: NSRunningApplication? = nil) {
        ManagerOpen.open(openSwitchNote, object: key, arguments: ["--switch=\(key)"], inPlaceOf: front)
    }

    /// Runs a tool and waits for it (Runs' Runner, in cl_audit's own working folder and environment, its output dropped);
    /// with `timeout`, it is asked to end after that many seconds (SIGTERM, never killed: given 0.2 s, then left to end by
    /// itself) and -1 comes back. -1 also when it couldn't start.
    @discardableResult
    static func run(_ tool: String, _ args: [String], timeout: TimeInterval? = nil) -> Int32 {
        Runs.Runner.run(Runs.Program(tool, args, folder: .inherited, timeout: timeout ?? .infinity, grace: 0.2, killAfterGrace: false))?.status ?? -1
    }
}
