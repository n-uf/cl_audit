// SwitchAlert: the alerts about switching accounts: their categories, their buttons and what a click on one asks for. The alerts themselves
// are the agent's (the full limit) and SwitchWaiting.swift's.

import Foundation
import os
@preconcurrency import UserNotifications

/// An alert with a Switch account… button: one category for every alert (its words name no account), and the target
/// rides along in the alert's userInfo.
enum SwitchAlert {
    static let category = "switch"
    static let action = "switch"
    static let later = "later"
    /// "the other account is back"'s Stay (26.11.13 and earlier): an old alert's button still needs no window.
    static let stay = "stay"
    /// Categories older builds registered: taken away when the categories are set again.
    static let retired: Set<String> = ["switchBack", "switchWaitingLinked"]
    static let keyField = "switch"
    /// "the switch is waiting for you" (SwitchWaiting.swift): Show switch (the `action` above) and Cancel switch.
    static let waitingCategory = "switchWaiting"
    static let cancelSwitch = "cancelSwitch"
    /// …and the words on those two.
    static let showButton = "Show switch"
    static let cancelButton = "Cancel switch"

    /// A response that opens the Switch page: the Show/Switch button of any alert, or a plain click on "the switch is waiting
    /// for you" (the other alerts' plain click only brings cl_audit forward, as before).
    static func opensPage(action: String, category: String) -> Bool {
        action == self.action || (action == UNNotificationDefaultActionIdentifier && category == waitingCategory)
    }

    /// A button that needs no window: Stay, Later, Cancel switch.
    static func isQuiet(_ action: String?) -> Bool { action == stay || action == later || action == cancelSwitch }
}

/// What the settings app shows when it starts. An alert's Stay or Later can start it in the background (macOS hands
/// the button to cl_audit): then it does that, shows nothing and quits, instead of opening the Dashboard.
enum LaunchPlan: Equatable {
    case quiet              // started only for Stay or Later
    case waitForAlert       // started by an alert: its button may still be on its way; shown after a moment unless quiet
    case show

    static func decide(launchAction: String?, launchIsDefault: Bool?) -> LaunchPlan {
        if SwitchAlert.isQuiet(launchAction) { return .quiet }
        if launchAction != nil || launchIsDefault == false { return .waitForAlert }
        return .show
    }
}

extension SwitchAlert {

    /// The alerts' categories: Switch account… and Later; Show switch and Cancel switch.
    static func categories() -> [UNNotificationCategory] {
        [UNNotificationCategory(identifier: category,
                                actions: [UNNotificationAction(identifier: action, title: SwitchWords.button, options: [.foreground]),
                                          UNNotificationAction(identifier: later, title: "Later", options: [])],
                                intentIdentifiers: [], options: []),
         UNNotificationCategory(identifier: waitingCategory,
                                actions: [UNNotificationAction(identifier: action, title: showButton, options: [.foreground]),
                                          UNNotificationAction(identifier: cancelSwitch, title: cancelButton, options: [])],
                                intentIdentifiers: [], options: [])]
    }

    /// Registers the alerts' categories (`categories()`), kept with any others but the per-account ones older builds made
    /// ("switch.<key>"), and waits until macOS has the one asked for (up to 2 s): setting categories doesn't say when it's
    /// done, and an alert added before would show without its buttons. The target rides in each alert's userInfo. Never on
    /// the main thread.
    @discardableResult
    static func register(center: UNUserNotificationCenter = .current(), wanting: String? = nil) -> String {
        func current() -> Set<UNNotificationCategory> {
            // (the answer comes on a thread of the center's own, maybe after the wait is over: behind a lock)
            let got = OSAllocatedUnfairLock<Set<UNNotificationCategory>>(uncheckedState: [])
            let done = DispatchSemaphore(value: 0)
            center.getNotificationCategories { got.replace(with: $0); done.signal() }
            _ = done.wait(timeout: .now() + 2)
            return got.withLockUnchecked { $0 }
        }
        let ours = Set(categories().map(\.identifier))
        var set = current().filter { !$0.identifier.hasPrefix("switch.") && !ours.contains($0.identifier) && !retired.contains($0.identifier) }
        categories().forEach { set.insert($0) }
        center.setNotificationCategories(set)
        let wanted = wanting ?? category
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !current().contains(where: { $0.identifier == wanted }) { Darwin.usleep(100_000) }
        return wanted
    }
}
