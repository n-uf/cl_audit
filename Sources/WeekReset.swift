// WeekReset: Claude's week resets, used through Claude Code itself. "Use a week reset…" opens Terminal in the profile's
// own folder running `claude "/limit-reset weekly"`: Claude Code shows the resets left, asks, and uses one. cl_audit never
// reads, counts or claims a reset itself (Claude offers them to Claude Code's own surface only), so there is no count
// anywhere, nothing on the menu bar icon or the Dock icon, and the alerts are as they were.
// Where: the menu bar menu's item after the week line, from the week's red level (80%) up and while it is full; the card's
// USE RESET key while the week is full (the Dock panel's once the status record carries the flag: the icon never reads
// .claude.json). Only with a Claude Code sign-in on the folder that reads, and Claude Code offering week resets there.

import Foundation
import ProfileCore

enum WeekReset {
    /// The menu item (a menu item keeps its "…").
    static let menuWords = "Use a week reset…"
    /// The key (never an ellipsis on a key).
    static let keyWords = "Use reset"
    /// The key's and the item's help.
    static let help = "Opens Terminal: Claude Code shows the resets left and asks before using one."
    /// Claude Code's command, as its first prompt.
    static let arguments = ["/limit-reset weekly"]

    /// The folder has a Claude Code sign-in that reads (not signed out, expired or unreadable, no Sign in waiting).
    static func signedIn(_ d: ProfileDisplay) -> Bool { d.sign == .ok && !d.needsLogin }

    /// The week is full at `now` (on its own, or with the 5-hour).
    static func weekFull(_ d: ProfileDisplay, now: Date) -> Bool {
        guard let f = d.full(now: now) else { return false }
        return f.kind == .week || f.alsoFull == .week
    }

    /// Claude Code offers week resets on the folder: its .claude.json's cached feature `tengu_cedar_ember` is enabled
    /// (ClaudeFiles' one read of the record, bounded, parsed again only when the file changes). Off, `/limit-reset` isn't
    /// the week's (with only `tengu_nifty_lemur` on it uses a 5-hour reset without asking), so nothing is offered.
    static func offered(configDir: String) -> Bool { offeredSeam?(configDir) ?? ClaudeFiles.record(at: Account.claudeJSON(configDir: configDir))?.weekResets == true }
    /// The check's seam (nil: the folder's record).
    nonisolated(unsafe) static var offeredSeam: ((String) -> Bool)?

    /// The menu bar menu's item: from the week's red level (80%, numbers not old) up, or while it is full.
    static func inMenu(_ s: ProfileShow, now: Date) -> Bool {
        let d = s.display
        guard signedIn(d) else { return false }
        let level = d.level(d.usage?.weekly)
        guard weekFull(d, now: now) || level == .red || level == .crimson else { return false }
        return offered(configDir: s.entry.configDir)
    }

    /// The card's and the Dock panel's key: while the week is full.
    static func asKey(_ s: ProfileShow, now: Date) -> Bool {
        signedIn(s.display) && weekFull(s.display, now: now) && offered(configDir: s.entry.configDir)
    }

    /// The run in Terminal for a folder: Claude Code with the command, and an end mark the opener waits for.
    static func run(_ account: Account) -> Launcher.TerminalRun {
        Launcher.TerminalRun(what: "limit-reset", arguments: arguments, endMark: endMark(account), scriptName: "limit-reset")
    }

    /// Made by the script when Claude Code ends (TMPDIR, the folder's short hash).
    static func endMark(_ account: Account) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-limit-reset-\(Account.sha8(account.configDir)).done")
    }

    /// The check's seam: what asks the agent to read a profile's usage now (object: its id).
    nonisolated(unsafe) static var askRead: (String) -> Void = { id in
        DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: id, userInfo: nil,
                                                                     deliverImmediately: true)
    }

    /// How often the end mark is looked for, and for how long (a run left open longer is read on the usual schedule).
    nonisolated(unsafe) static var lookEvery: TimeInterval = 3
    static let lookFor: TimeInterval = 30 * 60

    /// Opens it for the profile, from any of cl_audit's processes (the app, a Dock icon app, the agent): Terminal on the
    /// profile's folder (Launcher.openTerminal), and once Claude Code ends there, the profile's usage read at once.
    static func open(_ e: AccountEntry) {
        let account = Account(e), mark = endMark(account)
        try? FileManager.default.removeItem(at: mark)          // (a mark left from an earlier run never counts)
        Launcher.openTerminal(account, run(account))
        watch(e.id, mark: mark)
    }

    /// The marks waited for, by profile id: one wait per profile (a second open starts it again).
    nonisolated(unsafe) private static var waits: [String: Timer] = [:]

    /// Waits for the end mark on the main run loop: found, it goes and the profile's usage is read now.
    static func watch(_ id: String, mark: URL, now: Date = Date()) {
        let until = now.addingTimeInterval(lookFor)
        let look = { (t: Timer) in
            if FileManager.default.fileExists(atPath: mark.path) {
                try? FileManager.default.removeItem(at: mark)
                t.invalidate(); waits[id] = nil
                askRead(id)
            } else if Date() > until {
                t.invalidate(); waits[id] = nil
            }
        }
        let start = {
            waits[id]?.invalidate()
            waits[id] = Timer.scheduledTimer(withTimeInterval: lookEvery, repeats: true, block: look)
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async(execute: start) }
    }

    /// A profile's end mark is waited for now (for checking).
    static func waiting(_ id: String) -> Bool { waits[id] != nil }
}
