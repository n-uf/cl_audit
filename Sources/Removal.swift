// Removing an account. Always: its Dock icon app and everything macOS keeps for it (open-at-login entry,
// preferences, caches, network storage, saved window state, Dock pin, Launch Services record), its saved
// status, its Terminal scripts and its place in the dashboard. Optionally its folders too: the Claude Code
// folder (signed out first, so its Keychain login goes) and the separate Claude window's data folder.
// The default ~/.claude and the standard Claude window are never deleted.

import AppKit
import CLUI
import SwiftUI

enum AccountRemoval {
    static let library = URL(fileURLWithPath: expand("~/Library"))

    // MARK: what macOS keeps for an icon app

    /// Files macOS and the app keep for an icon app's bundle id, in ~/Library.
    static func leftovers(_ id: String) -> [URL] {
        let b = "\(Installer.managerID).\(id)"
        return ["Caches/\(b)", "HTTPStorages/\(b)", "HTTPStorages/\(b).binarycookies", "Preferences/\(b).plist",
                "Saved Application State/\(b).savedState", "WebKit/\(b)", "Application Support/\(b)"]
            .map { library.appendingPathComponent($0) }
    }

    /// Removes what an icon app leaves behind once the app itself is gone.
    static func purgeApp(id: String, app: URL) {
        purgeFiles(id)
        Store.removeStatus(id)
        DockTile.forget(id)
        unpinFromDock(app)
        Installer.run(lsregister, ["-u", app.path])
    }

    /// The files macOS keeps for any bundle id in ~/Library (cl_audit's own and the agent's, at Uninstall).
    static func libraryFiles(bundleID b: String) -> [URL] {
        ["Caches/\(b)", "HTTPStorages/\(b)", "HTTPStorages/\(b).binarycookies", "Preferences/\(b).plist",
         "Saved Application State/\(b).savedState", "WebKit/\(b)", "Application Support/\(b)"].map { library.appendingPathComponent($0) }
    }

    /// The files macOS keeps for a Dock icon app's bundle id (its preferences, also from cfprefsd's memory).
    static func purgeFiles(_ id: String) {
        let fm = FileManager.default
        Installer.run("/usr/bin/defaults", ["delete", "\(Installer.managerID).\(id)"])
        for u in leftovers(id) where fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
    }

    /// Usage in the Dock off: the profile's Dock icon app goes, with what macOS keeps for it (a login item from older
    /// versions, preferences, caches, saved state, its Launch Services record). Its settings, saved usage and the
    /// agent's alert marks and Dock place stay, so turning it back on brings it back as it was. The agent takes it
    /// out of the Dock first (DockManager.unpin).
    static func removeDockApp(id: String, app: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: app.path) else { return }
        // only a copy made of this build's icon host knows --forget-login-item (an older one would just start)
        if let this = LegacyCleanup.thisApp, Installer.info(app)?["UsageBuild"] as? String == Installer.iconStamp(this) {
            Installer.run(app.appendingPathComponent("Contents/MacOS/\(Installer.iconProgram)").path, ["--forget-login-item"])
        }
        Installer.stop(app)
        try? fm.removeItem(at: app)
        Installer.run(lsregister, ["-u", app.path])
        Installer.run("/usr/bin/defaults", ["delete", "\(Installer.managerID).\(id)"])
        for u in leftovers(id) where fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
        DockTile.forget(id)
    }

    /// Ids that still have files in ~/Library but no account (left by older versions); cleaned on each sync.
    static func orphanIDs(keeping ids: Set<String>) -> [String] {
        let prefix = "\(Installer.managerID)."
        var found = Set<String>()
        for sub in ["Caches", "HTTPStorages", "Preferences", "Saved Application State", "WebKit", "Application Support"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: library.appendingPathComponent(sub).path)) ?? []
            for var n in names {
                // Strip the extension first, so the settings app's own "local.usage-n-uf.plist" isn't read as an id.
                for ext in [".plist", ".savedState", ".binarycookies"] where n.hasSuffix(ext) { n = String(n.dropLast(ext.count)) }
                guard n.hasPrefix(prefix) else { continue }
                let id = String(n.dropFirst(prefix.count))
                if !id.isEmpty, !id.contains("."), !ids.contains(id) { found.insert(id) }
            }
        }
        return found.sorted()
    }

    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// Takes the app out of the Dock: its kept (pinned) icon and its place among recent apps, so no "?" stays
    /// behind. Only entries pointing at exactly this app are touched; the Dock restarts only if one was there.
    static func unpinFromDock(_ app: URL) {
        let target = app.standardizedFileURL.path
        func isApp(_ item: [String: Any]) -> Bool { DockManager.filePath(item) == target }
        DockWriter.update("take \(app.lastPathComponent) out of the Dock") { l in
            l.pinned.removeAll(where: isApp)
            l.recent.removeAll(where: isApp)
        }
    }

    // MARK: the account's folders

    /// Why the folders can't be deleted, or nil when they can.
    static func folderBlock(_ e: AccountEntry, among accounts: [AccountEntry]) -> String? {
        if Account(e).isDefaultDir { return "~/.claude is the default Claude Code folder; it's never deleted" }
        let others = accounts.filter { $0.id != e.id }
        let linked = others.filter { linksInto(e.configDir, from: $0.configDir) }
        if !linked.isEmpty {
            return "\(linked.map(\.name).joined(separator: ", ")) share\(linked.count == 1 ? "s" : "") items from \(e.configDir)"
        }
        return nil
    }

    /// The folders "Delete its folders" would delete.
    static func folders(_ e: AccountEntry) -> [String] {
        var out: [String] = []
        if !Account(e).isDefaultDir, FileManager.default.fileExists(atPath: expand(e.configDir)) { out.append(e.configDir) }
        if e.desktop == .separate, !e.desktopDataDir.isEmpty,
           FolderKey.canonical(e.desktopDataDir) != FolderKey.canonical(FolderKey.standardDataDir),
           FileManager.default.fileExists(atPath: expand(e.desktopDataDir)) { out.append(e.desktopDataDir) }
        return out
    }

    /// Whether `folder` holds links pointing into `dir` (another account shares items from it).
    static func linksInto(_ dir: String, from folder: String) -> Bool {
        let fm = FileManager.default, base = expand(folder), key = FolderKey.canonical(dir)
        for name in (try? fm.contentsOfDirectory(atPath: base)) ?? [] {
            let p = (base as NSString).appendingPathComponent(name)
            guard let dest = try? fm.destinationOfSymbolicLink(atPath: p) else { continue }
            let abs = dest.hasPrefix("/") ? dest : (base as NSString).appendingPathComponent(dest)
            let k = FolderKey.canonical(abs)
            if k == key || k.hasPrefix(key + "/") { return true }
        }
        return false
    }

    /// Running Claude that uses the account's folders (they must be closed before deleting them); a Claude Code whose folder
    /// is unknown may use any.
    static func runsUsing(_ e: AccountEntry, _ runs: [ClaudeRun]) -> [ClaudeRun] {
        runs.filter { r in
            switch r.kind {
            case .desktop: return e.desktop == .separate && !e.desktopDataDir.isEmpty
                && (r.folder == ClaudeRun.unknownFolder || FolderKey.overlaps(r.folder, e.desktopDataDir))
            case .codeTab, .terminal: return r.folder == ClaudeRun.unknownFolder || FolderKey.overlaps(r.folder, e.configDir)
            }
        }
    }

    /// What keeps the account's folders from being deleted now, from what RunsMonitor saw, or nil: which Claude runs couldn't
    /// be checked (`runs` nil: never taken for "none runs"), or Claude uses them (`runsUsing`).
    static func runsBlock(_ e: AccountEntry, runs: [ClaudeRun]?) -> String? {
        guard let runs else { return RunsMonitor.failedWords + ", so its folders aren't deleted" }
        return runsUsing(e, runs).isEmpty ? nil : "Close Claude first: it's using these folders"
    }

    /// Total size of a folder, without following links. Call off the main thread.
    static func size(_ path: String) -> Int64 {
        let url = URL(fileURLWithPath: expand(path))
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isSymbolicLinkKey]) else { return 0 }
        var total: Int64 = 0
        for case let u as URL in walk {
            let v = try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isSymbolicLinkKey])
            if v?.isSymbolicLink == true { walk.skipDescendants(); continue }
            total += Int64(v?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Signs the Claude Code folder out (its Keychain login goes), quits its Claude window and deletes the
    /// folders. Links inside are removed, never what they point to. Blocks; call off the main thread.
    /// Returns what couldn't be deleted.
    static func deleteFolders(_ e: AccountEntry, claude: String?, config: Bool = true, window: Bool = true) -> [String] {
        let fm = FileManager.default
        let dirs = folders(e).filter { $0 == e.configDir ? config : window }
        if dirs.contains(e.configDir), let claude, Account.expectedEmail(configDir: e.configDir) != nil {
            ClaudeCLI.logout(claude, configDir: e.configDir)
        }
        // its own window quits first (confirmed by identity, pid and start time), 5 s at most
        if window && e.desktop == .separate { _ = ClaudeWindow.quitAndWait(Account(e), seconds: 5) }
        var failed: [String] = []
        for d in dirs {
            do { try fm.removeItem(at: URL(fileURLWithPath: expand(d))) } catch { failed.append(d) }
        }
        return failed
    }

    /// Terminal scripts written for the folder (sign-in and "open in Terminal").
    static func removeScripts(_ configDir: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: ClaudeCLI.loginScript(configDir))
        try? fm.removeItem(at: fm.temporaryDirectory.appendingPathComponent("usage-n-uf-claude-\(Account.sha8(configDir)).command"))
    }
}

// MARK: - The dialog

/// Remove an account: what always goes, and a choice to keep or delete its folders.
struct RemoveAccountSheet: View {
    let entry: AccountEntry
    @ObservedObject var model: SettingsModel
    @StateObject private var monitor = RunsMonitor()
    @State private var deleteFolders = false
    @State private var sizes: [String: Int64] = [:]
    @State private var checking = false
    @StateObject private var gate = ClickGate()    // the click-time look; Cancel, Esc and closing call it off
    @Environment(\.dismiss) private var dismiss

    private var folders: [String] { AccountRemoval.folders(entry) }
    private var block: String? { AccountRemoval.folderBlock(entry, among: model.accounts) }
    private var running: [ClaudeRun] { deleteFolders ? AccountRemoval.runsUsing(entry, monitor.runs) : [] }
    /// What RunsMonitor saw: nil when it couldn't check which Claude runs.
    private var seen: [ClaudeRun]? { monitor.failed ? nil : monitor.runs }
    private var canRemove: Bool { !deleteFolders || (block == nil && monitor.checked && AccountRemoval.runsBlock(entry, runs: seen) == nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Remove “\(entry.name)”").font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 4) {
                Text("ALWAYS REMOVED").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                bullet("Its Dock icon “cl_audit \(entry.name)”, and its pin in the Dock")
                bullet("Its saved usage, the alert marks cl_audit keeps for it, preferences and caches")
                bullet("Its place on the dashboard")
                if entry.waiting != nil { bullet("Waiting on you: cl_audit's helper in its Claude Code settings, and its list") }
            }

            VStack(spacing: 1) {
                option(selected: !deleteFolders, title: "Keep its folders",
                       detail: "\(entry.configDir) and its sign-in stay; you can add it again later") { deleteFolders = false }
                option(selected: deleteFolders, title: "Delete its folders too",
                       detail: block ?? (folders.isEmpty ? "Nothing to delete" : "Signs out, then deletes " + folders.map(describe).joined(separator: " and ") + ", with its history"),
                       disabled: block != nil || folders.isEmpty) { deleteFolders = true }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .faceWindow(radius: 6)

            if deleteFolders && monitor.failed { failedBox } else if deleteFolders && !running.isEmpty { runningBox }

            HStack(spacing: 10) {
                Button("Cancel") { gate.cancel(); dismiss() }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button(deleteFolders ? "Remove and delete folders" : "Remove") {
                    guard !gate.busy else { return }
                    let e = entry
                    guard deleteFolders else { dismiss(); model.removeAccount(e, deleteFolders: false); return }
                    // the folders go only on a look made now: couldn't check, or Claude using them, keeps them (the box says
                    // why); a cancel or closing meanwhile drops the look, and nothing is deleted
                    gate.look(monitor) { fresh in
                        guard deleteFolders, AccountRemoval.runsBlock(e, runs: fresh) == nil else { return }
                        dismiss()
                        model.removeAccount(e, deleteFolders: true)
                    }
                }
                .buttonStyle(.pill(.red, compact: true))
                .disabled(!canRemove || gate.busy)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            monitor.start(folders: model.accounts.map(\.configDir))
            let list = folders
            DispatchQueue.global(qos: .utility).async {
                let s = Dictionary(uniqueKeysWithValues: list.map { ($0, AccountRemoval.size($0)) })
                DispatchQueue.main.async { sizes = s }
            }
        }
        .onDisappear { gate.cancel(); monitor.stop() }
    }

    /// "~/.claude-work (632 MB)", or "its Claude window's data (455 MB)" for the window's data folder.
    private func describe(_ path: String) -> String {
        let name = path == entry.configDir ? path : "its Claude window's data"
        guard let b = sizes[path] else { return name }
        return "\(name) (\(ByteCountFormatter.string(fromByteCount: b, countStyle: .file)))"
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(Color.secondary.opacity(0.6)).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0.height / 2 + 4 }
            Text(s).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func option(selected: Bool, title: String, detail: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                LEDRadio(on: selected).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(selected ? 0.1 : 0.03))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }

    /// Which Claude runs couldn't be checked: the folders stay until it can be.
    private var failedBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AccountRemoval.runsBlock(entry, runs: nil) ?? "").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
            HStack {
                Spacer()
                Button {
                    checking = true; monitor.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { checking = false }
                } label: { Text(checking ? "Checking…" : "Check again") }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(checking)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.35)))
    }

    /// Claude still using the folders: they must be closed first.
    private var runningBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Close Claude first: it's using these folders").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
            ForEach(running, id: \.id) { r in
                Text(r.words)
                    .font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
            }
            HStack {
                if running.contains(where: { $0.kind == .desktop }) {
                    Button("Quit its Claude window") {
                        ClaudeWindow.quit(Account(entry))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { monitor.refresh() }
                    }
                    .buttonStyle(.pill(.red, compact: true))
                }
                Spacer()
                Button {
                    checking = true; monitor.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { checking = false }
                } label: { Text(checking ? "Checking…" : "Check again") }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(checking)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.35)))
    }
}

// MARK: - What older versions left behind

/// Before the agent, each Dock icon app read its own usage and was its own login item. The agent clears these once
/// (the apps kept for profiles with Usage in the Dock off go in Rules.swift: they aren't kept any more).
enum LegacyCleanup {
    static func run(_ accounts: [AccountEntry], defaults: UserDefaults) {
        forgetLoginItems(defaults: defaults)
        forgetBackOffers(defaults: defaults)
    }

    /// "The other account is back" (26.11.13 and earlier) is gone with the standby accounts' numbers: its offers
    /// (switches/back/<profile>~<id>.json, cl_audit's own files) and the agent's "was full" marks (sbfull.<key>) go once.
    static func forgetBackOffers(defaults: UserDefaults, root: URL = SwitchEngine.root) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("back"))
        for k in defaults.dictionaryRepresentation().keys where k.hasPrefix("sbfull.") { defaults.removeObject(forKey: k) }
    }

    /// The cl_audit.app this process belongs to (the agent's parent, or cl_audit itself).
    static var thisApp: URL? { Agent.isAgent ? agentParentApp() : Bundle.main.bundleURL }

    /// The login item each Dock icon copy registered for itself. macOS lets only an app remove its own, so each copy's
    /// program does it (--forget-login-item); only copies of this build know how, so older ones wait for cl_audit to
    /// update them. Once per copy.
    static func forgetLoginItems(defaults: UserDefaults) {
        guard let app = agentParentApp() else { return }
        let stamp = Installer.iconStamp(app)
        for (url, id) in Installer.installed() {
            let key = "loginItemForgotten.\(id)"
            guard Installer.info(url)?["UsageBuild"] as? String == stamp, defaults.string(forKey: key) == nil else { continue }
            let ok = Installer.run(url.appendingPathComponent("Contents/MacOS/\(Installer.iconProgram)").path, ["--forget-login-item"]) == 0
            if ok { defaults.set(stamp, forKey: key) }
            agentLog.log("agent: \(id, privacy: .public): old login item \(ok ? "removed" : "not removed", privacy: .public)")
        }
    }

    /// The cl_audit.app the agent runs from (…/cl_audit.app/Contents/Library/LoginItems/cl_audit Agent.app).
    static func agentParentApp() -> URL? {
        let u = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return u.pathExtension == "app" ? u : nil
    }
}
