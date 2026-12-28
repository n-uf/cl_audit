// ClaudeLogin: Claude Code's sign-in in Terminal, started for the person: one at a time on a folder, the place they come back to
// (AuthReturn), and the words or the alert when nothing was opened. The program itself (finding it, the script, the runs without a
// window) is ClaudeCLI's; the followed sign-in window is SignInWindow's.

import AppKit
import ClaudeAuth
import os
import ProfileCore

enum ClaudeLogin {
    /// Opens Terminal on `claude auth login` for the account's settings folder, with the e-mail the folder
    /// is set up for filled in. The person signs in in the browser; nothing here sees the password.
    /// `creating`: only for a brand-new folder the person just chose (New profile, first run, the default profile's offer),
    /// which is made (owner only) first. Any other sign-in needs its folder there: a folder the person deleted never comes back.
    /// `marker`: a file the script makes when `claude auth login` ends well (exit 0), for a sign-in again on the account
    /// already in use, where the folder's account doesn't change and so says nothing (SwitchRunner.swift).
    @discardableResult
    static func openLogin(_ claude: String, account: Account, email: String?, marker: URL? = nil, creating: Bool = false,
                          returnTo start: AuthReturn.Start? = nil) -> Bool {
        startLogin(claude, account: account, email: email, marker: marker, creating: creating, returnTo: start) == .opened
    }

    /// How a start of Claude Code's sign-in in Terminal went: opened, or why nothing was opened.
    enum LoginStart: Equatable {
        case opened
        case alreadyOpen            // a sign-in is open on the folder already (this app's sign-in window, or any `claude auth login`)
        case cantTell               // the processes couldn't be read, so whether one is open can't be told (fail closed)
        case folderNotReady         // the folder isn't there as a plain folder (FolderGuard)
        case terminalFailed         // the script couldn't be written, or Terminal didn't open it
    }

    /// Why Claude Code's sign-in didn't open, for any page that starts one (the switch, the default profile, first run);
    /// the folder by its short path. "" for opened.
    static func loginWords(_ s: LoginStart, folder: String) -> String {
        switch s {
        case .opened: return ""
        case .alreadyOpen: return "A sign-in is already open for \(tilde(folder)): finish or close that sign-in first."
        case .cantTell: return "cl_audit couldn't tell whether a sign-in is already open for \(tilde(folder)), so it didn't open another."
        case .folderNotReady: return ClaudeCLI.goneLine(folder) ?? "Its Claude Code folder (\(tilde(folder))) isn't ready: nothing was signed in."
        case .terminalFailed: return "Terminal didn't open."
        }
    }

    /// openLogin, saying why when nothing was opened.
    /// `start`: where cl_audit lands when the person comes back (AuthReturn), made by the caller on its own thread; none: the page of
    /// the settings window, which is where every flow that doesn't say otherwise starts from. Every sign-in goes through here or
    /// SignInWindow.start, and both leave the pending return (AuthReturn.begin).
    static func startLogin(_ claude: String, account: Account, email: String?, marker: URL? = nil, creating: Bool = false,
                           returnTo start: AuthReturn.Start? = nil) -> LoginStart {
        let from = start ?? AuthReturn.start(folder: account.configDir, origin: .window)
        // one sign-in at a time on a folder: refused while this app's sign-in window (SignInWindow) runs there, or the
        // kernel shows a `claude auth login` on it (any starter's), or the processes can't be read: nothing opened
        switch loginState(on: account.configDir) {
        case .runs: return .alreadyOpen
        case .unknown: return .cantTell
        case .none: break
        }
        // never through a link; a brand-new folder is made here (FolderGuard), never by ClaudeAuth
        guard FolderGuard.mayLaunch("login", account.configDir, creating: creating) else { return .folderNotReady }
        // ClaudeAuth writes the script (owner only from the start, never through a link) and opens it; the guard above
        // already said yes
        var tools = ClaudeCLI.authTools
        tools.mayLaunch = { _, _ in true }
        tools.openTerminal = { ClaudeCLI.openTerminal($0) }
        let opened = Authenticator(account.authFolder, tools: tools)
            .startSignIn(claude: claude, email: email, script: ClaudeCLI.loginScript(account.configDir), marker: marker,
                         shown: tilde(account.configDir), done: ClaudeCLI.doneWords, failed: ClaudeCLI.failedWords) == .done
        if opened { AuthReturn.begin(from) }          // the person leaves for the browser: where they come back to
        return opened ? .opened : .terminalFailed
    }

    /// A sign-in is already open on this folder: this app's sign-in window (SignInWindow) or a `claude auth login` the kernel
    /// shows on it; also true when the processes can't be read (fail closed).
    static func loginRuns(on configDir: String) -> Bool { loginState(on: configDir) != .none }

    /// Whether a sign-in is open on this folder (loginRuns), with "can't tell" apart: the processes couldn't be read.
    static func loginState(on configDir: String) -> ClaudeCLI.LoginState {
        SignInWindow.runs(on: configDir) ? .runs : ClaudeCLI.processLoginState(on: configDir)
    }

    /// Log in… in the agent's surfaces (the menu bar): Claude Code's own sign-in in Terminal for the profile's
    /// one folder, with the record's address filled in.
    @preconcurrency @MainActor static func logIn(profile e: AccountEntry) {
        // the Claude app on another account than Claude Code (the split): Claude Code logs in to the app's account, and
        // only ever with the app's own address (none when it isn't known, never Claude Code's): the one value's
        logIn(Account(e), email: ProfileShow.load(e).loginAddress)
    }

    /// Log in… in the agent's surfaces (the menu bar, the Dock icon's menu, the launcher): an alert when the folder is gone,
    /// else Claude Code's sign-in in Terminal. `origin`: where the key was (AuthReturn.Origin): the profile's Accounts card by
    /// default, the Dashboard for a key on a Dashboard card.
    static func logIn(_ account: Account, email: String?, from origin: AuthReturn.Origin = .outside) {
        if let why = ClaudeCLI.goneLine(account.configDir) { tellGone(why); return }
        // (made here, on the caller's thread: the window's state is the main thread's)
        let start = AuthReturn.start(folder: account.configDir, origin: origin)
        DispatchQueue.global(qos: .userInitiated).async {           // the look for claude can take a few seconds
            guard let claude = ClaudeCLI.find() else { DispatchQueue.main.async { ClaudeInstall.showAlert() }; return }
            openLogin(claude, account: account, email: email, returnTo: start)
        }
    }

    /// The check's seam: replaces the alert of the agent's surfaces (a check records the line).
    static var goneSeam: ((String) -> Void)? {
        get { goneHeld.withLockUnchecked { $0 } }
        set {
            let old = goneHeld.withLockUnchecked { held -> ((String) -> Void)? in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let goneHeld = OSAllocatedUnfairLock<((String) -> Void)?>(uncheckedState: nil)

    /// The agent's surfaces have no line of their own: an alert, like the one for a missing Claude Code. From any thread.
    static func tellGone(_ line: String) {
        if let seam = goneSeam { seam(line); return }
        if Thread.isMainThread { MainActor.assumeIsolated { alert(line) } } else { DispatchQueue.main.async { alert(line) } }
    }

    @MainActor private static func alert(_ line: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = line
        a.addButton(withTitle: "OK")
        a.runModal()
    }
}
