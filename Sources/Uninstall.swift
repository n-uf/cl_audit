// Uninstall: removes cl_audit and everything it made on this Mac. Settings ▸ General ▸ Uninstall cl_audit…, the cl_audit
// menu, `UsageDock --uninstall [--yes] [--delete-folders=<profile ids>]`, and the self-clean-up when cl_audit.app was
// moved to the Trash, which the agent asks about and runs this program for (`--uninstall-trash`, AgentTrash.swift).
//
// Always: the agent and its background item stopped and unregistered; to the Trash, where they can be put back from
// (UninstallData.swift): every Dock icon app (its pin removed), cl_audit's data folder with its settings, saved usage and
// backups, the backups it made in a folder of the person's, then cl_audit itself; removed: caches, preferences and Terminal
// scripts. Per profile, only when asked: its Claude Code folder (signed out first) and its own Claude window's data folder;
// never ~/.claude or the standard window, and a folder another profile shares items from only together with that profile's. The
// Trash self-clean-up never deletes folders, and asks only once cl_audit.app has stayed away for a while (TrashWatch.swift).

import AppKit
import AppLifecycle
import audit_ui
import Combine
import os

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
    /// the Trash at the end (nil when it's already there). Returns each thing's outcome and what was kept, in words. While sessions are
    /// being moved or copied it does nothing and says so (Report.refused).
    /// `agentWaits`: the agent runs this and waits for its end (--uninstall-trash), so it is neither stopped nor unregistered here; it has
    /// stopped its own writes before, and leaves by its own hand after.
    /// `log`: told each step, on whichever thread takes it.
    @discardableResult
    @preconcurrency
    static func run(deleteConfig: Set<String>, deleteWindow: Set<String>, trash app: URL?, claude: String?, agentWaits: Bool = false,
                    log: @escaping @Sendable (String) -> Void = { print($0) }) -> Report {
        // (before anything stops, closes or goes)
        if let why = holdFlows(deleteConfig: deleteConfig, deleteWindow: deleteWindow) { log(why); return Report(refused: why) }
        let report = OSAllocatedUnfairLock<Report>(uncheckedState: Report())        // (written by the one step below, read after it)
        // (the removal closes the gate of this process's own writers, lets what they are writing end, and only then takes its steps, in
        // order: no late write makes the data folder again)
        let done = waited {
            await DataRemoval([
                .init("this app's own writers") {
                    if !agentWaits { log("Stopping the cl_audit agent") }
                    await SharedReadings.live?.close()
                    await OtherProducts.shared.close()
                    // (tools.json and tool-status/ go with the data folder; the tools' own folders are never touched)
                    await ToolService.shared.close()
                },
                .init("cl_audit and its data") {
                    let made = await offMain { remove(deleteConfig: deleteConfig, deleteWindow: deleteWindow, trash: app, claude: claude, agentWaits: agentWaits, log: log) }
                    let old = report.withLockUnchecked { state in let was = state; state = made; return was }
                    withExtendedLifetime(old) {}
                },
            ]).run(gate: AppGate.writers)
        }
        for l in done.lines where l.outcome != .done { log("  \(l.name): \(l.outcome)") }
        return report.withLockUnchecked { $0 }
    }

    /// Blocks until `work` is done; on the main thread from the run loop only (AppTrash.waited).
    @preconcurrency static func waited<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T { AppTrash.waited(work) }

    /// The steps after this process's own writers have stopped.
    private static func remove(deleteConfig: Set<String>, deleteWindow: Set<String>, trash app: URL?, claude: String?, agentWaits: Bool, log: (String) -> Void) -> Report {
        let fm = FileManager.default
        let accounts = Store.loadChecked() ?? []
        // (what says where the backups are goes with the preferences)
        let place = backupsPlace()
        // 1. the agent: unregistered (from cl_audit's own program; otherwise launchd is told to stop it) and stopped. The agent itself
        // (the Trash clean-up), or the one that waits for this program, goes on to the end and leaves by its own hand: stopping it here
        // would cut the clean-up short (launchd ends what a job started with the job)
        if !agentWaits {
            if Bundle.main.bundleIdentifier == Installer.managerID { try? Agent.service.unregister() }
            else if !Agent.isAgent { Installer.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(Agent.bundleID)"], timeout: 10) }
            if let m = Agent.readMark(), m.pid != getpid(), kill(m.pid, 0) == 0 {
                kill(m.pid, SIGTERM)
                // (it writes its last log before it leaves: waited for, 3 s at most)
                for _ in 0..<30 where kill(m.pid, 0) == 0 { usleep(100_000) }
            }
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
        var pinsGone = false
        if let lists = DockWriter.backend.read() {
            pinsGone = !(lists.pinned.contains(where: isOurs) || lists.recent.contains(where: isOurs))
            if !pinsGone {
                log("Taking cl_audit's icons out of the Dock")
                pinsGone = DockWriter.updateNow("uninstall: cl_audit's pins") { l in l.pinned.removeAll(where: isOurs); l.recent.removeAll(where: isOurs) }
            }
        }
        // 4. what macOS keeps for the Dock icon apps (the apps themselves go to the Trash with the data, step 6)
        for (url, id) in apps {
            Installer.run(Installer.lsregister, ["-u", url.path])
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
        var kept: [String] = pinsGone ? [] : ["cl_audit's icons in the Dock, which couldn't be changed (drag them out)"]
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
        // (asked before cl_audit is quit: what is under way may be its own)
        if let why = holdFlows(deleteConfig: ids, deleteWindow: ids) { print("\n\(why)"); return 1 }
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

    static func inTrash(_ path: String) -> Bool { AppTrash.inTrash(path) }
    static func currentExecutablePath() -> String? { AppTrash.currentExecutablePath() }

    /// cl_audit.app is in the Trash (`app`: seen from the agent, which runs inside it) or gone (nil: seen from a Dock icon app), and has
    /// stayed away for TrashWatch's wait: asks whether its data goes too. The question takes itself back when the app returns
    /// (`gone` says no), and only then does this return: go on as before. Either answer ends this process with 0, the agent
    /// unregistered. Folders of Claude's are never touched here. `before`: this process stops its own reads and writes.
    @preconcurrency @MainActor
    static func offerTrashCleanup(app: URL?, gone: @escaping @MainActor @Sendable () -> Bool, before: @escaping @MainActor () -> Void = {}) {
        let apps = Installer.installed().count
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = app == nil ? "cl_audit isn't in Applications any more" : "cl_audit was moved to the Trash"
        a.informativeText = "Its settings, saved usage and backups\(apps == 0 ? "" : " and \(apps) Dock icon app\(apps == 1 ? "" : "s")") are still on this Mac. Move them to the Trash too? Its background agent stops either way, and every Claude Code and Claude window folder is kept.\n\nPut cl_audit back and this question goes away."
        a.addButton(withTitle: "Move Data to Trash")
        a.addButton(withTitle: "Keep Data")
        // (looked at twice a second while the question stands: Put Back or a new copy takes it away)
        let watch = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { if !gone() { NSApp.abortModal() } } }
        RunLoop.main.add(watch, forMode: .modalPanel)
        let said = a.runModal()
        watch.invalidate()
        a.window.orderOut(nil)
        // (and once more as it is answered: a copy that is back is never cleaned up after)
        var answer: TrashAnswer = !gone() ? .cameBack : said == .alertFirstButtonReturn ? .move : said == .alertSecondButtonReturn ? .keep : .cameBack
        // (sessions being moved or copied: the data stays until that is done, and this process goes on as it was meanwhile)
        while answer == .move, let why = holdFlows() {
            let again = sayRefused(why, "Try Again", "Keep Data")
            answer = !gone() ? .cameBack : again ? .move : .keep
        }
        agentLog.log("trash: \(answer == .move ? "moving what belongs to cl_audit to the Trash" : answer == .keep ? "the data is kept" : "cl_audit is back", privacy: .public)")
        finish(answer, move: {
            before()
            return run(deleteConfig: [], deleteWindow: [], trash: nil, claude: nil, log: { agentLog.log("trash clean-up: \($0, privacy: .public)") })
        }, tell: { sayProblems($0) }, unregister: { Agent.unregister(inside: app) }, leave: { exit($0) })
    }

    /// Why nothing is uninstalled now (holdFlows). True: the first button.
    @discardableResult
    @preconcurrency @MainActor static func sayRefused(_ why: String, _ buttons: String...) -> Bool {
        let a = NSAlert()
        a.messageText = "cl_audit can't be uninstalled right now"
        a.informativeText = why
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal() == .alertFirstButtonReturn
    }

    /// What couldn't be moved, with Try Again as long as something is left; returns the last try's report.
    @discardableResult
    @preconcurrency @MainActor static func sayProblems(_ r: Report) -> Report {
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
@preconcurrency @MainActor
final class UninstallUI: ObservableObject {
    static let shared = UninstallUI()
    @Published var show = false
}

/// Settings ▸ General ▸ Uninstall cl_audit…: audit_ui's sheet (RemovalSheets.swift) over every profile.
extension UninstallSheet {
    init(model: SettingsModel) {
        func watch(_ o: LiveOwner) -> RemovalWatch { o.object as! RemovalWatch }
        self.init(owner: LiveOwner(RemovalWatch()), value: { Self.value(watch($0), model.saved, $1) }, actions: { o in
            let w = watch(o)
            return UninstallActions(
                opened: { w.open(model.saved, folders: model.saved.flatMap(AccountRemoval.folders)) }, closed: { w.close() },
                checkAgain: { w.monitor.refresh() }, uninstall: { Self.confirmThenGo(w, model.saved, $0) })
        })
    }

    private static func value(_ w: RemovalWatch, _ accounts: [AccountEntry], _ choice: UninstallChoice) -> UninstallValue {
        // what keeps the chosen folders, from what RunsMonitor saw (nil when it couldn't check)
        func block(_ runs: [ClaudeRun]?) -> String? { Uninstall.runsBlock(accounts, config: choice.config, window: choice.window, runs: runs) }
        return UninstallValue(
            always: Uninstall.always(),
            profiles: accounts.map { e in
                // (a folder others share items from may go only together with theirs)
                let o = Uninstall.options(e, accounts: accounts, deleting: choice.config)
                return .init(id: e.id, name: e.name, config: o.config.map { "Delete \($0)\(w.size($0)), signed out first" }, configLine: "\(e.configDir) · never deleted",
                             configBlock: o.config == nil ? nil : o.block, window: o.window.map { "Delete its Claude window data\(w.size($0))" },
                             windowLine: e.desktop == .standard ? "The standard window · never deleted" : "No window data of its own")
            },
            unchecked: w.monitor.failed ? block(nil) : nil,
            running: Uninstall.running(accounts, config: choice.config, window: choice.window, runs: w.monitor.runs).map(\.words),
            ready: w.working == nil && (choice.isEmpty || (w.monitor.checked && block(w.seen) == nil)), working: w.working)
    }

    /// Folders chosen: they go only on a look made now (couldn't check, or Claude using one, keeps them all; the box says why).
    /// The choices can't change meanwhile (`working` disables them).
    private static func confirmThenGo(_ watch: RemovalWatch, _ accounts: [AccountEntry], _ choice: UninstallChoice) {
        guard !watch.gate.busy, watch.working == nil else { return }
        guard !choice.isEmpty else { go(watch, choice); return }
        watch.working = "Checking which Claude is running…"
        // closing the sheet meanwhile drops the look, and nothing is uninstalled or deleted
        watch.gate.look(watch.monitor) { fresh in
            watch.working = nil
            guard Uninstall.runsBlock(accounts, config: choice.config, window: choice.window, runs: fresh) == nil else { return }
            go(watch, choice)
        }
    }

    private static func go(_ watch: RemovalWatch, _ choice: UninstallChoice) {
        let app = Bundle.main.bundleURL
        watch.working = "Uninstalling…"
        AgentStarter.shared.suspended = true          // the agent is meant to stop now
        DispatchQueue.global(qos: .userInitiated).async {
            // a full look, here: the sign-outs must run with the `claude` that is really there, never with nothing
            let first = Uninstall.run(deleteConfig: choice.config, deleteWindow: choice.window, trash: app, claude: ClaudeCLI.find(),
                                      log: { line in DispatchQueue.main.async { watch.working = line } })
            DispatchQueue.main.async {
                if let why = first.refused {         // nothing was touched: cl_audit goes on
                    watch.working = nil
                    AgentStarter.shared.suspended = false
                    Uninstall.sayRefused(why, "OK")
                    return
                }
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
