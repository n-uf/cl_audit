// SwitchLink: how a switch is settled once Claude Code is on the account it went for: its receipt marked linked, and whoever opens the
// profile's Claude window again told. Apart from SwitchEngine, which moves the sessions, so that the agent, which only sees the sign-in,
// has none of what moves, backs up or restores them. It stands on the receipts (SwitchLedger) and on what a window's folder is
// (Processes, FolderKey) alone. SwitchEngine keeps the same names for its own callers.

import Foundation
import os
import ProfileCore

enum SwitchLink {
    /// Called once a switch is settled (linked, undone, or left as it is), with its receipt: the app and the agent open the
    /// profile's Claude window again here when the switch closed it (ClaudeWindow.afterSwitch). Nothing by default (the checks).
    /// The lock guards only which reopening is used; it runs outside it.
    static var settled: (SwitchReceipt) -> Void {
        get { onSettled.withLockUnchecked { $0 } }
        set {
            let old = onSettled.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}                    // (let go of once the lock is free)
        }
    }
    private static let onSettled = OSAllocatedUnfairLock<(SwitchReceipt) -> Void>(uncheckedState: { _ in })

    /// The unsettled switch that closed this window, if any: it moved sessions that aren't linked yet, so the Claude app must
    /// not run on them; the window stays closed until the switch is settled (Launcher.openClaude asks the same of SwitchLedger).
    static func keepsClosed(_ account: Account) -> SwitchReceipt? {
        let key = Processes.dataDirKey(of: account)
        return SwitchLedger.keepsClosed { FolderKey.canonical($0) == key }
    }

    /// Claude Code signed in as the new account: the profile works on it, and the way back is a switch.
    /// Every unfinished switch whose profile reached the account it went for, by the profile's record or by what its
    /// folder's .claude.json names, is linked, also when the Switch page didn't see it (cl_audit quit during the sign-in,
    /// or the person signed in by hand): its sessions are where they belong, Undo no longer applies, and it no longer
    /// holds up the next switch. Called with the profiles' noting (FolderRules.noteAccounts). The ids linked.
    @discardableResult
    static func linkReached(_ accounts: [AccountEntry], signedIn: (String) -> Seat? = Account.signedInSeat, now: Date = Date()) -> [String] {
        let open = SwitchLedger.receipts().filter(\.unfinished)
        guard !open.isEmpty else { return [] }
        func reached(_ want: SeatID, _ s: Seat?) -> Bool { want.sameIgnoringCase(s) }      // (case doesn't count here, as before)
        var linked: [String] = []
        for r in open {
            // a finish line's folder was on `to` from the start: linked only once its move finished (a stop keeps Undo)
            if r.finishLine == true, r.finished == nil { continue }
            guard let e = accounts.first(where: { $0.id == r.profile }),
                  reached(r.to, e.seat) || reached(r.to, signedIn(e.configDir)) else { continue }
            markLinked(r.id, now: now)
            linked.append(r.id)
        }
        return linked
    }

    static func markLinked(_ id: String, now: Date = Date()) {
        if let r = SwitchLedger.markLinked(id, now: now) { settled(r) }
    }
}
