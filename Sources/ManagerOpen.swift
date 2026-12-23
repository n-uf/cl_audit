// ManagerOpen: how another program of cl_audit's opens cl_audit itself: a running one is told by a notice, one that isn't is started with the
// same as arguments. Compiled into the app and, on its own, into the Dock icon host (IconHost/, scripts/dock-programs.sh), so it reaches none
// of the app's other code. (Installer has the app's names for these.)

import AppKit

enum ManagerOpen {
    /// cl_audit.app's bundle identifier; its Dock icon apps' start with it and a dot.
    static let appID = "local.usage-n-uf"
    /// The agent's.
    static let agentID = "local.usage-n-uf-agent"

    /// Where cl_audit.app and the Dock icon apps stand. /Applications, so Spotlight finds the apps (it skips ~/Applications on some Macs).
    static var appsFolder: URL { URL(fileURLWithPath: "/Applications") }
    /// Where earlier versions installed; copies found there are removed on the next sync.
    static var oldAppsFolders: [URL] { [URL(fileURLWithPath: ("~/Applications" as NSString).expandingTildeInPath)] }

    static let settingsNote = NoticeNames.app("open-settings")
    /// The open-settings note's section to scroll to (SettingsLink.section), in its user info.
    static let sectionKey = "section"
    static let dashboardNote = NoticeNames.app("open-dashboard")
    /// A profile's Dock icon was clicked while its sign-in is pending (AuthReturn): cl_audit lands on the page and card the sign-in
    /// was started from (object: the profile's id).
    static let authReturnNote = NoticeNames.app("auth-return")
    /// Asks cl_audit to show the Switch page (Switch.swift) for "<profile>~<standby account>".
    static let switchNote = NoticeNames.app("open-switch")

    /// Open the dashboard (cl_audit opens on it when it starts).
    static func dashboard() { open(dashboardNote) }

    /// Open the settings window on `account`'s page, scrolled to `section` on it when given.
    static func settings(account: String? = nil, section: String? = nil) {
        open(settingsNote, object: account, info: section.map { [sectionKey: $0] }, arguments: settingsArguments(account: account, section: section))
    }

    /// What a cl_audit that isn't running is started with to open Settings: the profile's page and the section, when given
    /// (none: Settings ▸ General, which is where the Capacity card's "Capacity settings" lands).
    static func settingsArguments(account: String?, section: String?) -> [String] {
        ["--settings"] + (account.map { ["--account=\($0)"] } ?? []) + (section.map { ["--section=\($0)"] } ?? [])
    }

    static func open(_ note: Notification.Name, object: String? = nil, info: [String: String]? = nil, arguments: [String] = []) {
        // macOS 14+ lets an app come forward only when the active one hands over.
        if #available(macOS 14, *) { NSApp.yieldActivation(toApplicationWithBundleIdentifier: appID) }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first {
            DistributedNotificationCenter.default().postNotificationName(note, object: object, userInfo: info, deliverImmediately: true)
            app.activate(options: [])
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
            let c = NSWorkspace.OpenConfiguration()
            c.arguments = arguments
            NSWorkspace.shared.openApplication(at: url, configuration: c) { _, _ in }
        } else {
            NSSound.beep()
        }
    }
}
