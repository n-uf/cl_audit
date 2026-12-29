// AgentTrash: the agent's question once cl_audit.app has stayed in the Trash (TrashWatch.swift), and what either answer does. The agent's
// program has none of Uninstall, which can tell a profile's backups and so reaches everything that reads them. So "Move Data to Trash" is
// done by cl_audit's own program, where it lies in the Trash (`UsageDock --uninstall-trash`, main.swift), while the agent waits. Only when
// that program is gone too (the Trash was emptied) does the agent move what it knows by itself: the Dock icon apps, the data folder
// with the backups in it, caches, preferences and Terminal scripts. Backups in a folder the person chose then stay where they are: whose
// they are is Uninstall's to tell.
//
// Folders of Claude's are never touched here. Nothing starts while sessions are being moved or copied (FlowGate).
//
// The questions and the steps' order are the main actor's; the work itself (a program run, files moved) is done off it.

import AppKit
import AppLifecycle
import Foundation
import Runs

enum AgentTrash {
    enum Answer: Equatable {
        /// Move Data to Trash.
        case move
        /// Keep Data.
        case keep
        /// The app came back while a question stood.
        case cameBack
    }

    /// cl_audit.app is in the Trash (`app`) or gone (nil), and has stayed away for TrashWatch's wait: asks whether its data goes too. The
    /// question takes itself back when the app returns (`gone` says no), and only then does this return: go on as before. Either answer
    /// ends this process with 0, the agent unregistered. `before`: this process stops its own reads and writes.
    @MainActor static func offerTrashCleanup(app: URL?, gone: @escaping @MainActor () -> Bool, before: @MainActor () -> Void) {
        var answer = ask(app: app, gone: gone)
        agentLog.log("trash: \(answer == .move ? "moving what belongs to cl_audit to the Trash" : answer == .keep ? "the data is kept" : "cl_audit is back", privacy: .public)")
        var stopped = false
        cleaning: while answer == .move {
            guard gone() else { answer = .cameBack; break }
            let lock: FlowLock.Held?
            // (sessions being moved or copied: the data stays until that is done)
            do { lock = try takeFlowLockIfNeeded() } catch { answer = refused(refusal(error), gone: gone); continue }
            // (only now that nothing holds the clean-up back, and before a file goes: no late write makes the data folder again)
            if !stopped { stopped = true; before(); closeWriters() }
            guard let program = program(in: app) else {
                // (the lock is kept until this process ends: no flow starts while its folder goes, nor after)
                moveOwn()
                break
            }
            lock?.release()                      // (that program takes it for itself)
            switch outcome(of: AppTrash.waited { await offMain { uninstall(program) } }) {
            case .done: break cleaning
            case .refused(let why): answer = refused(why, gone: gone)
            case .failed(let why):
                // (the Trash was emptied meanwhile: the next time round goes without that program)
                guard self.program(in: app) != nil else { continue }
                if !sayProblem(why) { break cleaning }
            }
        }
        if answer == .cameBack {
            guard stopped else { return }
            // nothing here reads any more: launchd starts the agent again after any exit but 0, from the copy that is back
            agentLog.log("trash: cl_audit is back; starting the agent again")
            UserDefaults.standard.set(Date(), forKey: "plannedRestart")        // (no crash: AgentDelegate.crashBackoff)
            exit(1)
        }
        Agent.unregister(inside: app)
        exit(0)
    }

    /// The flows' lock for the clean-up, or nil when nothing is at `folder`, the data folder: the lock's file lies in it, and taking
    /// the lock would make the folder again (another try, after the folder went to the Trash).
    static func takeFlowLockIfNeeded(folder: URL = Store.folder, take: () throws -> FlowLock.Held = FlowGate.takeLock) throws -> FlowLock.Held? {
        Installer.isAbsent(folder) ? nil : try take()
    }

    // MARK: the questions

    @MainActor private static func ask(app: URL?, gone: @escaping @MainActor () -> Bool) -> Answer {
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
        return !gone() ? .cameBack : said == .alertFirstButtonReturn ? .move : said == .alertSecondButtonReturn ? .keep : .cameBack
    }

    /// The first button of a note: true.
    @MainActor private static func say(_ title: String, _ text: String, _ buttons: String...) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal() == .alertFirstButtonReturn
    }

    @MainActor private static func refused(_ why: String, gone: @MainActor () -> Bool) -> Answer {
        let again = say("cl_audit can't be uninstalled right now", why, "Try Again", "Keep Data")
        return !gone() ? .cameBack : again ? .move : .keep
    }

    /// What couldn't be moved. True: try again.
    @MainActor private static func sayProblem(_ why: String) -> Bool {
        say("Some of cl_audit's data couldn't be moved to the Trash", why, "Try Again", "Done")
    }

    /// Why nothing starts now, in Uninstall's words.
    static func refusal(_ error: Error) -> String { PlainWords.why(error) + " Nothing was uninstalled." }

    // MARK: by cl_audit's own program

    /// The program of the cl_audit.app at `app`, or nil when there is none any more.
    static func program(in app: URL?) -> URL? {
        guard let p = app?.appendingPathComponent("Contents/MacOS/UsageDock"), FileManager.default.fileExists(atPath: p.path) else { return nil }
        return p
    }

    /// How `UsageDock --uninstall-trash` ended.
    enum Outcome: Equatable {
        case done
        /// A flow on the sessions was under way: nothing was touched.
        case refused(String)
        case failed(String)
    }

    /// Blocks until it is over, however long the clean-up takes.
    private static func uninstall(_ program: URL) -> Runs.Ran? {
        Runs.Runner.run(Runs.Program(program.path, ["--uninstall-trash"], folder: .inherited, timeout: .infinity, keepOutput: true))
    }

    /// Its exit code (0 all gone, 2 refused, else something is left) with what it printed: why. nil: it couldn't start.
    static func outcome(of ran: Runs.Ran?) -> Outcome {
        let cut = "cl_audit's own program stopped before everything was in the Trash."
        guard let ran, !ran.signaled else { return .failed(cut) }
        let said = String(decoding: ran.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch ran.status {
        case 0: return .done
        case 2: return .refused(said.isEmpty ? "Sessions are being moved or copied. Nothing was uninstalled." : said)
        default: return .failed(said.isEmpty ? cut : said)
        }
    }

    /// What this process still writes in the data folder ends, and nothing new begins.
    private static func closeWriters() {
        _ = AppTrash.waited {
            await DataRemoval([.init("the agent's own writers") {
                await SharedReadings.live?.close()
                await OtherProducts.shared.close()
                await ToolService.shared.close()
            }]).run(gate: AppGate.writers)
        }
    }

    // MARK: by the agent itself

    /// Something still where it was, and why.
    struct Left: Equatable, Sendable {
        var what: String
        var url: URL
        var why: String
        var words: String { "\(what) (\(tilde(url.path))): \(why)" }
    }

    static func problem(_ left: [Left]) -> String {
        "Couldn't be moved to the Trash: " + left.map(\.words).joined(separator: "; ") + ". Try again, or move them to the Trash yourself."
    }

    /// Everything, with another try as long as something is left and the person asks for it.
    @MainActor private static func moveOwn() {
        agentLog.log("trash clean-up: cl_audit's own program is gone too; the agent moves the data itself")
        var left = AppTrash.waited { await offMain { () -> [Left] in
            let apps = prepare()
            return move(apps: apps, folder: Store.folder)
        } }
        while !left.isEmpty {
            left.forEach { agentLog.error("trash clean-up: \($0.what, privacy: .public): not moved") }
            guard sayProblem(problem(left)) else { return }        // (the preferences hold choices too: they stay with what is left)
            left = move(left.map { ($0.url, $0.what) })
        }
        AppTrash.waited { await offMain { movePreferences() } }
    }

    /// What holds on to the things that go is let go of first, in Uninstall's order: the Dock icon apps quit, their pins leave the Dock, macOS
    /// forgets them, and Waiting on you's helper leaves the profiles' Claude Code settings. The Dock icon apps there are.
    private static func prepare() -> [URL] {
        let accounts = Store.loadChecked() ?? [], apps = Installer.installed()
        for (url, _) in apps { Installer.stop(url) }
        let ours = Set(apps.map { DockManager.key($0.url) } + [DockManager.key(Installer.appsFolder.appendingPathComponent("cl_audit.app"))])
        let isOurs = { (t: [String: Any]) -> Bool in
            (DockManager.path(t).map { ours.contains($0) } ?? false)
                || (DockManager.filePath(t).map { DockManager.isIconAppPath(URL(fileURLWithPath: $0)) } ?? false)
        }
        if let lists = DockWriter.backend.read(), lists.pinned.contains(where: isOurs) || lists.recent.contains(where: isOurs) {
            _ = DockWriter.updateNow("uninstall: cl_audit's pins") { l in l.pinned.removeAll(where: isOurs); l.recent.removeAll(where: isOurs) }
        }
        for (url, id) in apps {
            Installer.run(Installer.lsregister, ["-u", url.path])
            AccountRemoval.purgeFiles(id)
        }
        for id in AccountRemoval.orphanIDs(keeping: []) { AccountRemoval.purgeFiles(id) }
        for e in accounts where e.waiting != nil { WaitingOnYou.cleanUp(e.id, folder: WaitingOnYou.folder(e)) }
        for e in accounts { AccountRemoval.removeScripts(e.configDir) }
        SignInWindow.sweepNow()            // (Terminal's kept profiles of cl_audit's sign-in windows: their folder goes next)
        return apps.map(\.url)
    }

    /// The Dock icon apps and the data folder, with its backups, to the Trash, each on its own: what is still there.
    static func move(apps: [URL], folder: URL, trash: (URL) throws -> Void = toTrash) -> [Left] {
        move(apps.map { ($0, $0.deletingPathExtension().lastPathComponent) } + [(folder, "cl_audit's data folder, with its backups")], trash: trash)
    }

    /// (looked at again afterwards: "moved" means it is gone from here. Nothing is deleted in its place)
    private static func move(_ things: [(url: URL, what: String)], trash: (URL) throws -> Void = toTrash) -> [Left] {
        things.compactMap { url, what in
            guard !Installer.isAbsent(url) else { return nil }
            do { try trash(url) } catch { return Left(what: what, url: url, why: PlainWords.why(error)) }
            return Installer.isAbsent(url) ? nil : Left(what: what, url: url, why: "it is still there")
        }
    }

    static func toTrash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

    /// cl_audit's own preferences and the agent's, the caches and window state macOS keeps for them, and the Terminal scripts. As far as they go.
    private static func movePreferences() {
        let fm = FileManager.default
        for b in [Installer.managerID, Agent.bundleID] {
            for u in AccountRemoval.libraryFiles(bundleID: b) where fm.fileExists(atPath: u.path) { try? toTrash(u) }
            Installer.run("/usr/bin/defaults", ["delete", b])         // (macOS keeps them in memory too, and would write them again)
        }
        for f in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent.hasPrefix("usage-n-uf-") { try? toTrash(f) }
    }
}
