// ClaudeCLI: what cl_audit does with the `claude` program itself, without a window, an alert or a page: finding it, its sign-in
// script and Terminal, the sign-ins that run on a folder, signing out and renewing.
//
// Headless: no dependency on Store, Installer, AuthReturn or the sign-in window, so the agent's reader, Removal and Launcher
// use it without the interactive flows. Starting a sign-in for the person, with where they come back to and the alerts, is
// ClaudeLogin's.

import ClaudeAuth
import Foundation
import ProfileCore
import Runs
import os

/// The icon never refreshes a login itself. When asked to, it runs Claude Code once with a one-line
/// prompt; Claude Code renews its own login as part of that call and stores it as usual.
enum ClaudeCLI {
    /// Where `claude` is: the usual install places, the login shell, then the Claude app's own copy (ClaudeLocator).
    /// Blocks while the shell answers (at most a few seconds): the window asks through SettingsModel instead.
    static func find() -> String? { ClaudeLocator.find()?.path }

    // MARK: the sign-ins that run

    enum LoginState: Equatable { case none, runs, unknown }

    /// Whether a `claude auth login` runs on this folder by the kernel's table (any starter's), with "can't tell" apart: the
    /// processes couldn't be read. This app's own sign-in window is asked apart (ClaudeLogin.loginState, AuthReturn.loginRuns).
    static func processLoginState(on configDir: String) -> LoginState {
        guard let table = loginTable() else { return .unknown }
        return loginOn(table, folder: configDir) ? .runs : .none
    }

    #if CL_AUDIT_TESTING
    /// The processes processLoginState looks through, for a check (a hand-made table, or none: can't be read). A seam only a test
    /// build has (-D CL_AUDIT_TESTING): the shipped app always reads the kernel's table.
    static var loginTableSeam: (() -> [ProcessTable.Entry]?)? {
        get { loginTableHeld.withLockUnchecked { $0 } }
        set { loginTableHeld.withLockUnchecked { $0 = newValue } }
    }
    private static let loginTableHeld = OSAllocatedUnfairLock<(() -> [ProcessTable.Entry]?)?>(uncheckedState: nil)
    // (a seam that returns nil stays nil, the table that can't be read; only a missing seam reads the kernel's)
    private static func loginTable() -> [ProcessTable.Entry]? {
        if let seam = loginTableSeam { return seam() }
        return ProcessTable.table()
    }
    #else
    private static func loginTable() -> [ProcessTable.Entry]? { ProcessTable.table() }
    #endif

    /// A `claude auth login` of the table that is on this folder: by its CLAUDE_CONFIG_DIR where the kernel gave the
    /// environment (unset: the default folder; an absolute path: compared as a folder). One whose folder can't be told (no
    /// environment, a relative or empty value) isn't taken for this one here; ClaudeSignIn refuses the other way round.
    static func loginOn(_ table: [ProcessTable.Entry], folder configDir: String, me: uid_t = getuid()) -> Bool {
        let here = FolderKey.canonical(configDir), standard = FolderKey.canonical("~/.claude")
        return table.contains { e in
            guard e.uid == me, let l = e.launch, l.environmentRead, ProcessTable.isClaudeCode(l),
                  zip(l.args, l.args.dropFirst()).contains(where: { $0 == "auth" && $1 == "login" }) else { return false }
            if let dir = l.configDir { return dir.hasPrefix("/") && FolderKey.canonical(dir) == here }
            return here == standard
        }
    }

    // MARK: the sign-in script

    /// The one line a sign-in key shows when the folder isn't there as a folder (deleted, or a link): nothing is started
    /// and nothing is made. nil when the sign-in may go on. `nothing`: what didn't happen, for a key that isn't a sign-in
    /// (the Claude window, Terminal).
    static func goneLine(_ configDir: String, nothing: String = "nothing was signed in") -> String? {
        guard !FolderGuard.folderReady(configDir) else { return nil }
        var st = stat()
        let there = lstat((configDir as NSString).expandingTildeInPath, &st) == 0
        return there ? "Its Claude Code folder (\(tilde(configDir))) isn't a plain folder (a link?): \(nothing)."
                     : "Its Claude Code folder is gone (\(tilde(configDir))): \(nothing)."
    }

    /// The Terminal script of a login, line by line. The default folder (~/.claude) is signed in with CLAUDE_CONFIG_DIR
    /// UNSET (also against one the login shell exports): set to ~/.claude, Claude Code takes it for a custom folder and
    /// writes ~/.claude/.claude.json and a Keychain item "Claude Code-credentials-<hash>" instead of the default folder's
    /// ~/.claude.json and "Claude Code-credentials" that cl_audit and the usual Claude app read. Any other folder sets it.
    /// A key, another provider, a base URL or extra headers from the login shell's own settings would sign it in some
    /// other way: those are unset first (as cl_quick's sign-in does). ClaudeAuth's SignInScript, with cl_audit's words.
    static func loginLines(_ claude: String, account: Account, email: String?, marker: URL? = nil) -> [String] {
        SignInScript.lines(claude: claude, folder: account.authFolder, email: email, marker: marker,
                           shown: tilde(account.configDir), done: doneWords, failed: failedWords)
    }

    /// The sign-in script's last line, cl_audit's words.
    static let doneWords = "Done. cl_audit picks up the new sign-in by itself within seconds."
    static let failedWords = "The sign-in did not finish. Close this window and try again from cl_audit."

    /// The Terminal script `ClaudeLogin.openLogin` writes for a folder.
    static func loginScript(_ configDir: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-login-\(Account.sha8(configDir)).command")
    }

    // MARK: running it

    /// The variables that would make Claude Code use a key or another provider instead of the claude.ai sign-in
    /// (ClaudeAuth's AuthFolder.providerVariables).
    static var providerVariables: [String] { AuthFolder.providerVariables }

    /// ClaudeAuth's tools with cl_audit's own guard: every run asks FolderGuard first (its log, its seam); the folder's
    /// record read through the app's one folder reader (Account.records, fed by ClaudeFiles), not a second one.
    static var authTools: AuthTools {
        var t = AuthTools.systemWithKeychain   // the Keychain reader cl_audit always had (ClaudeAuth's StoredSignInReader)
        t.mayLaunch = { what, folder in FolderGuard.mayLaunch(what, folder.path) }
        t.reader = Account.records
        return t
    }

    /// The check's seam: opens a login script in Terminal (a check records the script and never opens one). `open` runs in
    /// cl_audit's own working folder and environment, waited for without a limit; one that can't start is a failure too.
    /// (Like every seam here it is copied out of its lock before it runs.)
    static var openTerminal: (URL) -> Bool {
        get { openTerminalHeld.withLockUnchecked { $0 } }
        set { openTerminalHeld.withLockUnchecked { $0 = newValue } }
    }
    private static let openTerminalHeld = OSAllocatedUnfairLock<(URL) -> Bool>(uncheckedState: {
        Runs.Runner.run(Runs.Program("/usr/bin/open", ["-a", "Terminal", $0.path], folder: .inherited, timeout: .infinity,
                                     grace: 0.2, killAfterGrace: false))?.status == 0
    })

    /// The check's seam: replaces running `claude auth logout` (a check records the call and signs nothing out).
    static var logoutSeam: ((_ claude: String, _ configDir: String) -> Bool)? {
        get { logoutHeld.withLockUnchecked { $0 } }
        set { logoutHeld.withLockUnchecked { $0 = newValue } }
    }
    private static let logoutHeld = OSAllocatedUnfairLock<((_ claude: String, _ configDir: String) -> Bool)?>(uncheckedState: nil)

    /// Signs out the Claude Code login of a settings folder (`claude auth logout`, ClaudeAuth's signOut), which also
    /// removes its Keychain item. The default folder runs with CLAUDE_CONFIG_DIR unset (AuthFolder.environment). Blocks
    /// (at most 2 minutes); call off the main thread.
    @discardableResult
    static func logout(_ claude: String, configDir: String) -> Bool {
        if let seam = logoutSeam { return seam(claude, configDir) }
        let folder = AuthFolder(path: expand(configDir), isDefault: Account.isDefault(configDir: configDir))
        return Authenticator(folder, tools: authTools).signOut(claude: claude) == .done
    }

    /// Runs `claude -p` for the account's settings folder (Haiku, nothing saved: ClaudeAuth's renew). `expecting`: the
    /// profile's seat; when the folder's record names another (or nobody), nothing runs. Blocks (at most 2 minutes); call
    /// off the main thread.
    static func renew(_ claude: String, account: Account, expecting seat: Seat? = nil) -> Bool {
        renewOutcome(claude, account: account, expecting: seat) == .done
    }

    /// The same, saying how it ended: done, never started (the folder not ready, or signed in to another account), or ran
    /// and failed.
    static func renewOutcome(_ claude: String, account: Account, expecting seat: Seat? = nil) -> Authenticator.Outcome {
        Authenticator(account.authFolder, tools: authTools).renew(claude: claude, expecting: seat.map(SignedInAccount.init))
    }
}
