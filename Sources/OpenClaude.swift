// OpenClaude: opening Claude for an account, its desktop window or Claude Code in Terminal, whoever asks (the launcher, the menu bar, the
// Dock icons, the agent's rules). Apart from what shows the profiles (Launcher.swift), so none of those needs the screens for it.

import AppKit
import ClaudeAuth
import ProfileCore

enum Launcher {
    static let claudeBundleID = Handover.claudeID

    /// The key of the window an account opens (Processes.dataDirKey, which tells the running ones apart by it).
    static func dataDirKey(of account: Account) -> String { Processes.dataDirKey(of: account) }

    /// Brings the account's Claude window to the front, or starts it. activate: false starts it behind the window in
    /// front (the agent reopening windows after a Claude update). `front`: the app in front, when it isn't this one (the Dock icon
    /// clicked): whatever opens comes in its place (Handover).
    @preconcurrency @MainActor static func openClaude(_ account: Account, activate: Bool = true, inPlaceOf front: NSRunningApplication? = nil) {
        guard account.hasWindow else { return }        // a profile without a Claude window never opens one
        // a restore (or an import's re-point, the default-profile move) is writing its files: the window stays closed
        // meanwhile; asked for by a click, cl_audit shows that run's page
        if let m = SwitchMarker.blocking(account) {
            if activate { Installer.openSwitch(AccountEntry.switchKey(m.profile, m.standby), inPlaceOf: front) }
            return
        }
        // a switch moved its sessions and closed the window, and isn't settled yet (Undo, the sign-in, Leave it as it is): the
        // Claude app must not run on sessions that aren't linked; asked for by a click, cl_audit shows that switch's page
        let windowKey = dataDirKey(of: account)
        if let r = SwitchLedger.keepsClosed(matchingDataDir: { FolderKey.canonical($0) == windowKey }) {
            if activate { Installer.openSwitch(AccountEntry.switchKey(r.profile, r.standby), inPlaceOf: front) }
            return
        }
        let running = Processes.claudeApps()
        if let app = running.first(where: { Processes.isWindow(of: account, $0) }) {
            app.unhide()
            Handover.bring(app, inPlaceOf: front, options: [.activateAllWindows])
            return
        }
        // its Claude Code folder gone: not started with it (the app's own claude would make it again); asked for by a click,
        // the alert says why, in the sign-in keys' words
        guard FolderGuard.mayLaunch("window", account.configDir) else {
            if activate, let why = ClaudeCLI.goneLine(account.configDir, nothing: "the Claude window wasn't opened") { ClaudeLogin.tellGone(why) }
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = activate
        cfg.createsNewApplicationInstance = !running.isEmpty || account.claudeUserDataDir != nil
        if let dir = account.claudeUserDataDir { cfg.arguments = ["--user-data-dir=\(dir)"] }
        if !account.isDefaultDir {
            var env = ProcessInfo.processInfo.environment
            env["CLAUDE_CONFIG_DIR"] = account.configDir
            cfg.environment = env
        }
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { @Sendable _, _ in }      // (called on a queue of its own)
    }

    /// Whether the account's Claude desktop window is running (matched by its data folder).
    struct Activity {
        var desktopOpen = false
    }

    static func activity(for accounts: [Account]) -> [String: Activity] {
        let running = Processes.claudeApps()
        let keys = Set(running.map { Processes.dataDirKey(of: $0.processIdentifier) })
        var result: [String: Activity] = [:]
        for a in accounts { result[a.configDir] = Activity(desktopOpen: keys.contains(dataDirKey(of: a))) }
        return result
    }

    /// Opens Terminal running Claude Code with the account's settings folder.
    static func openTerminal(_ account: Account) {
        openTerminal(account, what: "terminal", script: terminalScript(account)) { claude, file in
            SignInScript.write(Data((terminalLines(account, claude: claude).joined(separator: "\n") + "\n").utf8), to: file)
        }
    }

    /// The one way cl_audit opens Terminal on a profile's folder for Claude Code itself (the Terminal key, Use a week reset…:
    /// WeekReset): the folder gone, the alert says why (as the sign-in keys do); `claude` looked for off the main thread (a
    /// login shell can take seconds); the folder guard asked as `what`; then `write` makes the script at `file` (made new,
    /// owner only, never through a link; false: nothing opens) and Terminal opens it. `launched` runs (off the main thread)
    /// only once Terminal was opened.
    @preconcurrency
    static func openTerminal(_ account: Account, what: String, script file: URL, write: @escaping @Sendable (_ claude: String, _ file: URL) -> Bool,
                             launched: (@Sendable () -> Void)? = nil) {
        if let why = ClaudeCLI.goneLine(account.configDir, nothing: "nothing was started") { ClaudeLogin.tellGone(why); return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let claude = ClaudeCLI.find() else { ClaudeInstall.showAlert(); return }
            guard FolderGuard.mayLaunch(what, account.configDir), write(claude, file) else { return }
            if ClaudeCLI.openTerminal(file) { launched?() }
        }
    }

    /// A Codex card's Terminal key, on a person's click alone: Codex in Terminal with CODEX_HOME set to the profile's folder. The folder
    /// is checked and single-quoted in an owner-only script (ToolTerminalLaunch); it is on no command line. Off the main thread.
    static func openCodex(_ tool: ToolProfileEntry, scripts: String = ToolTerminalLaunch.defaultScriptDirectory()) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let launch = try? ToolTerminalLaunch.prepareAndWrite(for: tool, scriptDirectory: scripts) else {
                ClaudeLogin.tellGone("Codex wasn't started: its folder isn't there, or isn't safe to use.")
                return
            }
            if !ClaudeCLI.openTerminal(URL(fileURLWithPath: launch.scriptPath)) { ClaudeLogin.tellGone("Terminal didn't open.") }
        }
    }

    /// The Terminal key's script, line by line: plain `claude` in the shell's place, on the folder.
    static func terminalLines(_ account: Account, claude: String) -> [String] {
        let q = SignInScript.q
        // the script runs when Terminal opens it (a stale one may stay in TMPDIR): it checks the folder again itself
        let recheck = "[ -d \"$CLAUDE_CONFIG_DIR\" ] && [ ! -L \"$CLAUDE_CONFIG_DIR\" ] || { echo \(q("\(tilde(account.configDir)) isn't there any more; nothing started.")); exit 1; }"
        return ["#!/bin/zsh -l", "cd ~"]
            + (account.isDefaultDir ? ["unset CLAUDE_CONFIG_DIR"] : ["export CLAUDE_CONFIG_DIR=\(q(account.configDir))", recheck])
            + ["exec \(q(claude))"]
    }

    /// The Terminal key's script file for a folder: TMPDIR and the folder's short hash.
    static func terminalScript(_ account: Account) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-claude-\(Account.sha8(account.configDir)).command")
    }
}
