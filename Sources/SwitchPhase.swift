// SwitchPhase: how far a switch has got, as plain values: SwitchRunner drives them, the Switch page and the waiting alert
// (SwitchWaiting.swift) read them. And how long a sign-in's own line stays, which Settings and a switch keep alike.

import Foundation
import os

/// SwitchRunner.Phase.
enum SwitchPhase: Equatable, Sendable {
    case ready
    case closing                    // the profile's Claude window was asked to quit; waiting for it (at most 45 s)
    case moving                     // the backup, then the window's sessions and tasks move to the account wanted
    case waiting                    // Terminal shows Claude Code's sign-in; the folder is looked at every 2 s
    case reached                    // the folder is on the account wanted
    case other(String)              // the folder is on another account: its address
    case timedOut                   // no sign-in came in 10 minutes
    case failed(String)             // it couldn't start or the move stopped: why
    case undone                     // Undo put the moved sessions back
}

enum SignInLine {
    private static let seconds = OSAllocatedUnfairLock<(signedIn: TimeInterval, other: TimeInterval)>(initialState: (10, 90))

    /// How long a sign-in window's line stays in the in-use box (seconds): "Signed in." and any other (a check shortens them).
    static var life: (signedIn: TimeInterval, other: TimeInterval) {
        get { seconds.withLock { $0 } }
        set { seconds.withLock { $0 = newValue } }
    }
}
