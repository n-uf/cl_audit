// WeekReset: Claude's week resets, used through Claude Code itself. "Use a week reset…" opens Terminal in the profile's
// own folder running `claude "/limit-reset weekly"`: Claude Code shows the resets left, asks, and uses one. cl_audit never
// reads, counts or claims a reset itself (Claude offers them to Claude Code's own surface only), so there is no count
// anywhere, nothing on the menu bar icon or the Dock icon, and the alerts are as they were.
// Where: the menu bar menu's item after the week line, from the week at 95% and while it is full; the card's and the Dock
// panel's USE RESET key while the week is full (the panel by the status record's offersWeekResets: the icon never reads
// .claude.json). Only with a Claude Code sign-in on the folder that reads, and Claude Code offering week resets there.
// The gate, the threshold, the command and the script are cl_kit's (ClaudeAuth's WeekReset, shared with cl_quick); the
// words, the item and keys, the Terminal launch and the read after it are cl_audit's, here.

import ClaudeAuth
import Foundation
import os
import ProfileCore

extension WeekReset {
    /// The menu item (a menu item keeps its "…").
    static let menuWords = "Use a week reset…"
    /// The key (never an ellipsis on a key).
    static let keyWords = "Use reset"
    /// The key's and the item's help.
    static let help = "Opens Terminal: Claude Code shows the resets left and asks before using one."

    /// The week is full at `now` (on its own, or with the 5-hour).
    static func weekFull(_ d: ProfileDisplay, now: Date) -> Bool {
        guard let f = d.full(now: now) else { return false }
        return f.kind == .week || f.alsoFull == .week
    }

    /// The kit's gate, one per process: the folder's record read again only when it changes.
    static let gate = Gate()

    /// The last sign-in this process saw land on the record at `path` (AuthFolder.recordPath, the same path ClaudeFiles'
    /// readers use: Account.claudeJSON), read now: ClaudeFiles' one read of the record notes its seat changing. It is when
    /// cl_audit saw the change, kept in memory only (a relaunch starts with none, and then only the stamp's age counts).
    /// The kit keeps none; until Claude Code fetches its features again, the cache is the account's from before.
    static func lastSignIn(_ path: String) -> Date? {
        _ = ClaudeFiles.record(at: path)                     // (memoised by the file's stamp: parsed only when it changed)
        return ClaudeFiles.signInSeen(path)
    }

    /// Claude Code offers week resets on the profile's folder now: the kit's gate, with cl_audit's last sign-in seen.
    static func offered(_ account: Account, now: Date = Date()) -> Bool {
        offered(account, now: now, seen: lastSignIn(account.authFolder.recordPath))
    }

    private static func offered(_ account: Account, now: Date, seen: Date?) -> Bool {
        gate.offered(account.authFolder, now: now, notBefore: seen)
    }

    /// The menu bar menu's item: the kit's threshold (the week at 95% as shown, or the week holding the profile back; a
    /// sign-in that reads), and the folder offering resets. The record is looked at on every look, the week low or not, so
    /// the sign-in baseline starts at the first one, not when the week first calls for a reset.
    static func inMenu(_ s: ProfileShow, now: Date) -> Bool {
        let account = Account(s.entry), seen = lastSignIn(account.authFolder.recordPath)
        return wanted(s.display, now: now) && offered(account, now: now, seen: seen)
    }

    /// The card's key: while the week is full, the folder offering resets (the record looked at on every look, as above).
    static func asKey(_ s: ProfileShow, now: Date) -> Bool {
        let account = Account(s.entry), seen = lastSignIn(account.authFolder.recordPath)
        return asKey(s, offered: offered(account, now: now, seen: seen), now: now)
    }

    /// The key's rule with the gate's answer given (the Dock panel's: the status record's offersWeekResets).
    static func asKey(_ s: ProfileShow, offered: @autoclosure () -> Bool, now: Date) -> Bool {
        wanted(s.display, now: now) && weekFull(s.display, now: now) && offered()
    }

    /// The script's file for a folder (TMPDIR, the folder's short hash).
    static func script(_ account: Account) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-limit-reset-\(Account.sha8(account.configDir)).command")
    }

    /// Made by the script when Claude Code ends (TMPDIR, the folder's short hash).
    static func endMark(_ account: Account) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-limit-reset-\(Account.sha8(account.configDir)).done")
    }

    /// The check's seam: what asks the agent to read a profile's usage now (object: its id).
    /// (a copy is handed out, so it runs outside the lock, and the one replaced is let go outside it too)
    static var askRead: (String) -> Void {
        get { askReadLock.withLockUnchecked { $0 } }
        set {
            var old = newValue
            askReadLock.withLockUnchecked { swap(&$0, &old) }
            withExtendedLifetime(old) {}
        }
    }
    private static let askReadLock = OSAllocatedUnfairLock<(String) -> Void>(uncheckedState: { id in
        DistributedNotificationCenter.default().postNotificationName(Installer.refreshAllNote, object: id, userInfo: nil,
                                                                     deliverImmediately: true)
    })

    /// How often the end mark is looked for, and for how long (a run left open longer is read on the usual schedule).
    static var lookEvery: TimeInterval {
        get { lookEveryLock.withLock { $0 } }
        set { lookEveryLock.withLock { $0 = newValue } }
    }
    private static let lookEveryLock = OSAllocatedUnfairLock<TimeInterval>(initialState: 3)
    static let lookFor: TimeInterval = 30 * 60

    /// Opens it for the profile, from any of cl_audit's processes (the app, a Dock icon app, the agent): Terminal on the
    /// profile's folder (Launcher.openTerminal) with the kit's script, and once Claude Code ends there, the profile's usage
    /// read at once. The end is waited for only once Terminal was opened (not for a folder that's gone, no claude, a refused
    /// guard or a script that couldn't be written).
    static func open(_ e: AccountEntry) {
        let account = Account(e), mark = endMark(account)
        try? FileManager.default.removeItem(at: mark)          // (a mark left from an earlier run never counts)
        Launcher.openTerminal(account, what: "limit-reset", script: script(account),
                              write: { claude, file in
                                  writeScript(claude: claude, folder: account.authFolder, to: file, endMark: mark, shown: tilde(account.configDir))
                              },
                              launched: { watch(e.id, mark: mark) })
    }

    /// The marks waited for, by profile id: one wait per profile (a second open starts it again).
    private static let waits = OSAllocatedUnfairLock<[String: Timer]>(uncheckedState: [:])

    /// Puts `timer` in the profile's place (nil: none is left there) and stops the one it had, outside the lock.
    private static func setWait(_ id: String, _ timer: Timer?) {
        let old = waits.withLockUnchecked { all -> Timer? in
            let was = all[id]
            all[id] = timer
            return was
        }
        withExtendedLifetime(old) { old?.invalidate() }
    }

    /// Waits for the end mark on the main run loop: found, it goes and the profile's usage is read now.
    static func watch(_ id: String, mark: URL, now: Date = Date()) {
        let until = now.addingTimeInterval(lookFor)
        let look: @Sendable (Timer) -> Void = { t in
            if FileManager.default.fileExists(atPath: mark.path) {
                try? FileManager.default.removeItem(at: mark)
                t.invalidate(); setWait(id, nil)
                askRead(id)
            } else if Date() > until {
                t.invalidate(); setWait(id, nil)
            }
        }
        let start: @Sendable () -> Void = { setWait(id, Timer.scheduledTimer(withTimeInterval: lookEvery, repeats: true, block: look)) }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async { start() } }
    }

    /// A profile's end mark is waited for now (for checking).
    static func waiting(_ id: String) -> Bool { waits.withLockUnchecked { $0[id] != nil } }
}
