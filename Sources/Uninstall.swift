// Uninstall: removes cl_audit and everything it made on this Mac. Settings ▸ General ▸ Uninstall cl_audit…, the cl_audit
// menu, `UsageDock --uninstall [--yes] [--delete-folders=<profile ids>]`, and the self-clean-up when cl_audit.app was
// moved to the Trash.
//
// Always: the agent and its background item stopped and unregistered; to the Trash, where they can be put back from
// (UninstallData.swift): every Dock icon app (its pin removed), cl_audit's data folder with its settings, saved usage and
// backups, the backups it made in a folder of the person's, then cl_audit itself; removed: caches, preferences and Terminal
// scripts. Per profile, only when asked: its Claude Code folder (signed out first) and its own Claude window's data folder;
// never ~/.claude or the standard window, and a folder another profile shares items from only together with that profile's. The
// Trash self-clean-up never deletes folders, and asks only once cl_audit.app has stayed away for a while (TrashWatch.swift).

import AppKit
import AppLifecycle
import CLUI
import SwiftUI

enum Uninstall {
    /// What always goes, in words.
    static func always() -> [String] {
        let apps = Installer.installed().map { $0.url.deletingPathExtension().lastPathComponent }
        return [apps.isEmpty ? "No Dock icon apps are installed" :
                    "\(apps.count) Dock icon app\(apps.count == 1 ? "" : "s") and \(apps.count == 1 ? "its pin" : "their pins"), to the Trash: " + apps.joined(separator: ", "),
                "The cl_audit agent and its background item",
                "Settings, saved usage and backups, to the Trash (\(tilde(Store.folder.path)))",
                "Caches, preferences and the Terminal scripts cl_audit wrote"]
            + (backupsPlace() == BackupPrefs.defaultPlace ? [] : ["The backups cl_audit made in \(tilde(backupsPlace().path)), to the Trash (nothing else there)"])
            + (Store.load().contains { $0.waiting != nil } ? ["Waiting on you's helper in your profiles' Claude Code settings"] : [])
            + ["cl_audit itself, to the Trash"]
    }

    /// Claude still using a folder that's about to go (`config`: profiles whose Claude Code folder goes, `window`: whose window
    /// data goes), each once; a Claude Code whose folder is unknown uses every profile's.
    static func running(_ accounts: [AccountEntry], config: Set<String>, window: Set<String>, runs: [ClaudeRun]) -> [ClaudeRun] {
        var seen = Set<pid_t>()
        return accounts.flatMap { e -> [ClaudeRun] in
            AccountRemoval.runsUsing(e, runs).filter { ($0.kind == .desktop && window.contains(e.id)) || ($0.kind != .desktop && config.contains(e.id)) }
        }.filter { seen.insert($0.id).inserted }
    }

    /// What keeps the chosen folders from being deleted now, from what RunsMonitor saw, or nil: which Claude runs couldn't be
    /// checked (`runs` nil: never taken for "none runs"), or Claude uses one of them. Nothing chosen: nil.
    static func runsBlock(_ accounts: [AccountEntry], config: Set<String>, window: Set<String>, runs: [ClaudeRun]?) -> String? {
        guard !config.union(window).isEmpty else { return nil }
        guard let runs else { return RunsMonitor.failedWords + ", so no folder is deleted" }
        return running(accounts, config: config, window: window, runs: runs).isEmpty ? nil : "Close Claude first: it's using folders that would be deleted"
    }

    /// The folders that may go for a profile when these profiles' Claude Code folders go: (Claude Code folder, window
    /// data folder), nil for one that's never deleted or isn't there, and why its Claude Code folder can't go.
    static func options(_ e: AccountEntry, accounts: [AccountEntry], deleting: Set<String>) -> (config: String?, window: String?, block: String?) {
        let fs = AccountRemoval.folders(e)
        let config = fs.contains(e.configDir) ? e.configDir : nil
        let window = fs.first { $0 != e.configDir }
        // a folder others share items from goes only together with theirs
        let block = Account(e).isDefaultDir ? nil : AccountRemoval.folderBlock(e, among: accounts.filter { !deleting.contains($0.id) || $0.id == e.id })
        return (config, window, block)
    }

    /// Does it, in order. Blocks; call off the main thread (or from the command line). `trash`: cl_audit.app to move to
    /// the Trash at the end (nil when it's already there). Returns each thing's outcome and what was kept, in words.
    @discardableResult
    static func run(deleteConfig: Set<String>, deleteWindow: Set<String>, trash app: URL?, claude: String?,
                    log: @escaping (String) -> Void = { print($0) }) -> Report {
        nonisolated(unsafe) var report = Report()        // (written by the one step below, read after it)
        // (the removal closes the gate of this process's own writers, lets what they are writing end, and only then takes its steps, in
        // order: no late write makes the data folder again)
        let done = waited {
            await DataRemoval([
                .init("this app's own writers") {
                    log("Stopping the cl_audit agent")
                    await SharedReadings.live?.close()
                    await OtherProducts.shared.close()
                },
                .init("cl_audit and its data") {
                    report = await offMain { remove(deleteConfig: deleteConfig, deleteWindow: deleteWindow, trash: app, claude: claude, log: log) }
                },
            ]).run(gate: AppGate.writers)
        }
        for l in done.lines where l.outcome != .done { log("  \(l.name): \(l.outcome)") }
        return report
    }

    /// Blocks until `work` is done. On the main thread its run loop goes on meanwhile, as something in the work may need it: call it there
    /// from the run loop (RunLoop.perform, a timer) or a command line, never inside a block of the main queue, which holds back every other
    /// block of it and so what the work waits for.
    static func waited<T>(_ work: @escaping () async -> T) -> T {
        let ended = DispatchGroup()
        ended.enter()
        nonisolated(unsafe) var out: T?
        Task.detached { out = await work(); ended.leave() }
        if Thread.isMainThread {
            while ended.wait(timeout: .now()) == .timedOut { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        } else { ended.wait() }
        return out!
    }

    /// The steps after this process's own writers have stopped.
    private static func remove(deleteConfig: Set<String>, deleteWindow: Set<String>, trash app: URL?, claude: String?, log: (String) -> Void) -> Report {
        let fm = FileManager.default
        let accounts = Store.loadChecked() ?? []
        // (what says where the backups are goes with the preferences)
        let place = backupsPlace()
        // 1. the agent: unregistered (from cl_audit's own program; otherwise launchd is told to stop it) and stopped. The agent itself
        // (the Trash clean-up) goes on to the end and leaves by its own hand: stopping it here would cut the clean-up short
        if Bundle.main.bundleIdentifier == Installer.managerID { try? Agent.service.unregister() }
        else if !Agent.isAgent { Installer.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(Agent.bundleID)"], timeout: 10) }
        if let m = Agent.readMark(), m.pid != getpid(), kill(m.pid, 0) == 0 {
            kill(m.pid, SIGTERM)
            // (it writes its last log before it leaves: waited for, 3 s at most)
            for _ in 0..<30 where kill(m.pid, 0) == 0 { usleep(100_000) }
        }
        // 2. the Dock icon apps quit, their Claude windows left alone
        let apps = Installer.installed()
        log("Quitting \(apps.count) Dock icon app\(apps.count == 1 ? "" : "s")")
        for (url, _) in apps { Installer.stop(url) }
        // 3. every cl_audit pin and recent-app entry, in one Dock change (your other pins stay)
        let ours = Set(apps.map { DockManager.key($0.url) } + [app].compactMap { $0 }.map(DockManager.key)
                       + [DockManager.key(Installer.appsFolder.appendingPathComponent("cl_audit.app"))])
        let isOurs = { (t: [String: Any]) -> Bool in
            (DockManager.path(t).map { ours.contains($0) } ?? false)
                || (DockManager.filePath(t).map { DockManager.isIconAppPath(URL(fileURLWithPath: $0)) } ?? false)
        }
        let lists = DockWriter.backend.read()
        if lists.pinned.contains(where: isOurs) || lists.recent.contains(where: isOurs) {
            log("Taking cl_audit's icons out of the Dock")
            DockWriter.updateNow("uninstall: cl_audit's pins") { l in l.pinned.removeAll(where: isOurs); l.recent.removeAll(where: isOurs) }
        }
        // 4. what macOS keeps for the Dock icon apps (the apps themselves go to the Trash with the data, step 6)
        for (url, id) in apps {
            Installer.run(AccountRemoval.lsregister, ["-u", url.path])
            AccountRemoval.purgeFiles(id)
        }
        for id in AccountRemoval.orphanIDs(keeping: []) { AccountRemoval.purgeFiles(id) }
        // 5a. Waiting on you: cl_audit's helper taken out of each profile's Claude Code settings (before its folder may go,
        // and before cl_audit's own folder with the helper and the logs)
        let waiting = accounts.filter { $0.waiting != nil }
        if !waiting.isEmpty {
            log("Taking Waiting on you's helper out of \(waiting.count) profile\(waiting.count == 1 ? "'s" : "s'") Claude Code settings")
            for e in waiting { WaitingOnYou.cleanUp(e.id, folder: WaitingOnYou.folder(e)) }
        }
        // 5. the folders asked for: signed out first, their Claude windows quit normally
        var kept: [String] = []
        for e in accounts {
            let o = options(e, accounts: accounts, deleting: deleteConfig)
            let config = deleteConfig.contains(e.id) && o.config != nil && o.block == nil
            let window = deleteWindow.contains(e.id) && o.window != nil
            if config || window {
                log("Deleting \(e.name)'s " + [config ? "Claude Code folder" : nil, window ? "Claude window data" : nil].compactMap { $0 }.joined(separator: " and "))
                let failed = AccountRemoval.deleteFolders(e, claude: claude, config: config, window: window)
                kept += failed.map { "\($0) (couldn't be deleted)" }
            }
            if !config { kept.append("\(e.configDir), \(e.name)'s Claude Code folder and its sign-in") }
            if let w = o.window, !window { kept.append("\(w), \(e.name)'s Claude window data") }
            AccountRemoval.removeScripts(e.configDir)
        }
        // 6. the Dock icon apps, the backups and the data folder, to the Trash; then the caches, preferences and Terminal scripts
        log("Moving cl_audit's data to the Trash")
        SignInWindow.sweepNow()            // Terminal's kept profiles of cl_audit's sign-in windows go first: their folder goes next
        var report = Report(items: moveData(apps: apps.map(\.url), folder: Store.folder, places: [place]))
        for i in report.items { log("  \(i.what): \(i.failed ? "not moved" : i.outcome == .absent ? "wasn't there" : "in the Trash")") }
        // (the preferences hold choices too: they stay as long as something couldn't be moved, for the next try)
        if report.complete { removePreferences() }
        for f in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent.hasPrefix("usage-n-uf-") { try? fm.removeItem(at: f) }
        // 7. cl_audit itself, to the Trash; it stays when something couldn't be moved, so there is something to try again with
        if let app {
            if report.complete { log("Moving cl_audit to the Trash"); report.items.append(self.trash(app, "cl_audit")) }
            else { report.app = app }
        }
        kept.append("Notification settings for cl_audit in System Settings ▸ Notifications (remove them there if you like)")
        report.kept = kept
        return report
    }

    /// cl_audit's own preferences and the agent's, with the caches and window state macOS keeps for them.
    private static func removePreferences() {
        let fm = FileManager.default
        for b in [Installer.managerID, Agent.bundleID] {
            Installer.run("/usr/bin/defaults", ["delete", b])
            for u in AccountRemoval.libraryFiles(bundleID: b) where fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
        }
    }

    /// The command line: `--uninstall` lists what would go; `--yes` does it; `--delete-folders=work,starpay` adds
    /// those profiles' folders (both kinds, where allowed).
    static func commandLine(_ args: [String]) -> Int32 {
        let accounts = Store.loadChecked() ?? []
        let ids = Set(args.first { $0.hasPrefix("--delete-folders=") }.map {
            $0.dropFirst("--delete-folders=".count).split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        } ?? [])
        if let bad = ids.first(where: { id in !accounts.contains { $0.id == id } }) { print("No profile with the id “\(bad)”."); return 1 }
        print("Always removed:")
        always().forEach { print("  - \($0)") }
        for e in accounts {
            let o = options(e, accounts: accounts, deleting: ids)
            let del = ids.contains(e.id)
            print("\(e.name) (\(e.id)):")
            print("  Claude Code folder: " + (o.config == nil ? "\(e.configDir), never deleted" : del && o.block == nil ? "\(e.configDir): DELETED, signed out first" : "\(e.configDir): kept" + (del ? " (\(o.block ?? ""))" : "")))
            if let w = o.window { print("  Claude window data: \(w): " + (del ? "DELETED" : "kept")) }
            else { print("  Claude window data: " + (e.desktop == .standard ? "the standard window, never deleted" : "none of its own")) }
        }
        guard args.contains("--yes") else { print("\nNothing changed. Add --yes to uninstall" + (ids.isEmpty ? " (add --delete-folders=<ids> for folders)." : ".")); return 0 }
        NSRunningApplication.runningApplications(withBundleIdentifier: Installer.managerID)
            .filter { $0.processIdentifier != getpid() }.forEach { $0.terminate() }
        let app = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL : nil
        let report = run(deleteConfig: ids, deleteWindow: ids, trash: app, claude: ClaudeCLI.find())
        print(report.complete ? "\ncl_audit is uninstalled; its data is in the Trash. Kept:" : "\ncl_audit is only partly uninstalled. Kept:")
        report.kept.forEach { print("  - \($0)") }
        guard let problem = report.problem else { return 0 }
        print("\n\(problem)\nThe same command tries again.")
        return 1
    }

    // MARK: moved to the Trash

    /// Whether a path is inside a Trash (the user's, or a volume's).
    static func inTrash(_ path: String) -> Bool { path.contains("/.Trash/") || path.contains("/.Trashes/") }

    /// This program's real place now (macOS follows a moved app; Bundle.main keeps the place it started from).
    static func currentExecutablePath() -> String? { Processes.executable(of: getpid()) }

    /// cl_audit.app is in the Trash (`app`: seen from the agent, which runs inside it) or gone (nil: seen from a Dock icon app), and has
    /// stayed away for TrashWatch's wait: asks whether its data goes too. The question takes itself back when the app returns
    /// (`gone` says no), and only then does this return: go on as before. Either answer ends this process with 0, the agent
    /// unregistered. Folders of Claude's are never touched here. `before`: this process stops its own reads and writes.
    static func offerTrashCleanup(app: URL?, gone: @escaping () -> Bool, before: @escaping () -> Void = {}) {
        let apps = Installer.installed().count
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = app == nil ? "cl_audit isn't in Applications any more" : "cl_audit was moved to the Trash"
        a.informativeText = "Its settings, saved usage and backups\(apps == 0 ? "" : " and \(apps) Dock icon app\(apps == 1 ? "" : "s")") are still on this Mac. Move them to the Trash too? Its background agent stops either way, and every Claude Code and Claude window folder is kept.\n\nPut cl_audit back and this question goes away."
        a.addButton(withTitle: "Move Data to Trash")
        a.addButton(withTitle: "Keep Data")
        // (looked at twice a second while the question stands: Put Back or a new copy takes it away)
        let watch = Timer(timeInterval: 0.5, repeats: true) { _ in if !gone() { NSApp.abortModal() } }
        RunLoop.main.add(watch, forMode: .modalPanel)
        let said = a.runModal()
        watch.invalidate()
        a.window.orderOut(nil)
        // (and once more as it is answered: a copy that is back is never cleaned up after)
        let answer: TrashAnswer = !gone() ? .cameBack : said == .alertFirstButtonReturn ? .move : said == .alertSecondButtonReturn ? .keep : .cameBack
        agentLog.log("trash: \(answer == .move ? "moving what belongs to cl_audit to the Trash" : answer == .keep ? "the data is kept" : "cl_audit is back", privacy: .public)")
        finish(answer, move: {
            before()
            return run(deleteConfig: [], deleteWindow: [], trash: nil, claude: nil, log: { agentLog.log("trash clean-up: \($0, privacy: .public)") })
        }, tell: { sayProblems($0) }, unregister: { Agent.unregister(inside: app) }, leave: { exit($0) })
    }

    /// What couldn't be moved, with Try Again as long as something is left; returns the last try's report.
    @discardableResult
    static func sayProblems(_ r: Report) -> Report {
        var r = r
        while let problem = r.problem {
            let a = NSAlert()
            a.messageText = "Some of cl_audit's data couldn't be moved to the Trash"
            a.informativeText = problem
            a.addButton(withTitle: "Try Again")
            a.addButton(withTitle: "Done")
            guard a.runModal() == .alertFirstButtonReturn else { break }
            r = retry(r)
            if r.complete { removePreferences() }          // (they were kept for this try)
        }
        return r
    }
}

/// Shows the Uninstall sheet over the Settings page (from Settings ▸ General or the cl_audit menu).
final class UninstallUI: ObservableObject {
    static let shared = UninstallUI()
    @Published var show = false
}

/// Settings ▸ General ▸ Uninstall cl_audit…: what always goes, a choice per profile for its folders (off by default),
/// and Claude that must be closed first.
struct UninstallSheet: View {
    @ObservedObject var model: SettingsModel
    @StateObject private var monitor = RunsMonitor()
    @StateObject private var gate = ClickGate()    // the click-time look; closing the sheet calls it off
    @State private var config: Set<String> = []
    @State private var window: Set<String> = []
    @State private var sizes: [String: Int64] = [:]
    @State private var working: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.face) private var face

    private var accounts: [AccountEntry] { model.saved }
    private var deleting: Set<String> { config.union(window) }
    /// Claude still using a folder that's about to go, each once (a Claude Code whose folder is unknown uses every profile's).
    private var running: [ClaudeRun] { Uninstall.running(accounts, config: config, window: window, runs: monitor.runs) }
    /// What RunsMonitor saw: nil when it couldn't check which Claude runs.
    private var seen: [ClaudeRun]? { monitor.failed ? nil : monitor.runs }
    private var ready: Bool {
        working == nil && (deleting.isEmpty || (monitor.checked && Uninstall.runsBlock(accounts, config: config, window: window, runs: seen) == nil))
    }
    /// The Claude Code folders asked to go: a folder others share items from may go only together with theirs.
    private func opts(_ e: AccountEntry) -> (config: String?, window: String?, block: String?) {
        Uninstall.options(e, accounts: accounts, deleting: config)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Uninstall cl_audit").font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text("ALWAYS REMOVED").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                ForEach(Uninstall.always(), id: \.self) { bullet($0) }
            }
            VStack(alignment: .leading, spacing: 1) {
                ForEach(accounts) { e in profileRow(e) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .faceWindow(radius: 6)
            Text("Dock: cl_audit's pins go; your other pins stay as they are.").font(.system(size: 11)).foregroundStyle(.secondary)
            if monitor.failed, let why = Uninstall.runsBlock(accounts, config: config, window: window, runs: nil) { failedBox(why) }
            else if !running.isEmpty { runningBox }
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .disabled(working != nil)
                Spacer()
                if let w = working { ProgressView().controlSize(.small); Text(w).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                Button(deleting.isEmpty ? "Uninstall" : "Uninstall and delete folders") { confirmThenGo() }
                    .buttonStyle(.pill(.red, compact: true)).disabled(!ready)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            monitor.start(folders: accounts.map(\.configDir))
            let list = accounts.flatMap(AccountRemoval.folders)
            DispatchQueue.global(qos: .utility).async {
                let s = Dictionary(list.map { ($0, AccountRemoval.size($0)) }, uniquingKeysWith: { a, _ in a })
                DispatchQueue.main.async { sizes = s }
            }
        }
        .onDisappear { gate.cancel(); monitor.stop() }
    }

    @ViewBuilder private func profileRow(_ e: AccountEntry) -> some View {
        let o = opts(e)
        VStack(alignment: .leading, spacing: 5) {
            Text(e.name).font(.system(size: 12.5, weight: .medium))
            if let c = o.config {
                check("Delete \(c)\(size(c)), signed out first", on: config.contains(e.id), disabled: o.block != nil, note: o.block) { toggle(&config, e.id) }
            } else {
                Text("\(e.configDir) · never deleted").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let w = o.window {
                check("Delete its Claude window data\(size(w))", on: window.contains(e.id)) { toggle(&window, e.id) }
            } else {
                Text(e.desktop == .standard ? "The standard window · never deleted" : "No window data of its own").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04))
    }

    private func size(_ path: String) -> String {
        sizes[path].map { " (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))" } ?? ""
    }

    private func toggle(_ set: inout Set<String>, _ id: String) { if set.contains(id) { set.remove(id) } else { set.insert(id) } }

    private func check(_ title: String, on: Bool, disabled: Bool = false, note: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? face.danger : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5))
                    if let note { Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled || working != nil).opacity(disabled ? 0.5 : 1)
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(Color.secondary.opacity(0.6)).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0.height / 2 + 4 }
            Text(s).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Which Claude runs couldn't be checked: no folder goes until it can be.
    private func failedBox(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(why).font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
            Button("Check again") { monitor.refresh() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
        }
        .padding(10)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    /// Claude still using folders that are about to go: they must be closed first.
    private var runningBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Close Claude first: it's using folders that would be deleted").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
            ForEach(running, id: \.id) { r in
                Text(r.words)
                    .font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
            }
            Button("Check again") { monitor.refresh() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
        }
        .padding(10)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    /// Folders chosen: they go only on a look made now (couldn't check, or Claude using one, keeps them all; the box says why).
    /// The choices can't change meanwhile (`working` disables them).
    private func confirmThenGo() {
        guard !gate.busy, working == nil else { return }
        guard !deleting.isEmpty else { go(); return }
        let c = config, w = window
        working = "Checking which Claude is running…"
        // closing the sheet meanwhile drops the look, and nothing is uninstalled or deleted
        gate.look(monitor) { fresh in
            working = nil
            guard Uninstall.runsBlock(accounts, config: c, window: w, runs: fresh) == nil else { return }
            go()
        }
    }

    private func go() {
        let c = config, w = window, app = Bundle.main.bundleURL
        working = "Uninstalling…"
        AgentStarter.shared.suspended = true          // the agent is meant to stop now
        DispatchQueue.global(qos: .userInitiated).async {
            // a full look, here: the sign-outs must run with the `claude` that is really there, never with nothing
            let first = Uninstall.run(deleteConfig: c, deleteWindow: w, trash: app, claude: ClaudeCLI.find(),
                                      log: { line in DispatchQueue.main.async { working = line } })
            DispatchQueue.main.async {
                let report = Uninstall.sayProblems(first)
                let a = NSAlert()
                a.messageText = report.complete ? "cl_audit is uninstalled" : "cl_audit is only partly uninstalled"
                a.informativeText = (report.complete ? "Its data is in the Trash. " : (report.problem ?? "") + "\n\n") + "Kept: " + report.kept.joined(separator: "; ") + "."
                a.runModal()
                exit(0)                          // now: quitting normally would save its window and settings again
            }
        }
    }
}
