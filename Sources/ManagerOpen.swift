// ManagerOpen: how another program of cl_audit's opens cl_audit itself: a running one is told by a notice, one that isn't is started with the
// same as arguments. Compiled into the app and, on its own, into the Dock icon host (IconHost/, scripts/dock-programs.sh), so it reaches none
// of the app's other code. (Installer has the app's names for these.)

import AppKit
#if CL_AUDIT_CHECKS
import os
#endif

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
    // (on the main actor, as handing over is, here and in Handover. `@preconcurrency`: the app itself is still built in the Swift 5 mode, and
    // says so nowhere)
    @preconcurrency @MainActor static func dashboard() { open(dashboardNote) }

    /// Open the settings window on `account`'s page, scrolled to `section` on it when given.
    @preconcurrency @MainActor static func settings(account: String? = nil, section: String? = nil) {
        open(settingsNote, object: account, info: section.map { [sectionKey: $0] }, arguments: settingsArguments(account: account, section: section))
    }

    /// What a cl_audit that isn't running is started with to open Settings: the profile's page and the section, when given
    /// (none: Settings ▸ General, which is where the Capacity card's "Capacity settings" lands).
    static func settingsArguments(account: String?, section: String?) -> [String] {
        ["--settings"] + (account.map { ["--account=\($0)"] } ?? []) + (section.map { ["--section=\($0)"] } ?? [])
    }

#if CL_AUDIT_CHECKS
    /// A check's stand-in for the open: the note, its object, and the app in whose place cl_audit would come (nil: this one's).
    /// (a copy is handed out, so it runs outside the lock, and the one replaced is let go outside it too)
    static var openSeam: ((Notification.Name, String?, NSRunningApplication?) -> Void)? {
        get { openSeamLock.withLockUnchecked { $0 } }
        set {
            var old = newValue
            openSeamLock.withLockUnchecked { swap(&$0, &old) }
            withExtendedLifetime(old) {}
        }
    }
    private static let openSeamLock = OSAllocatedUnfairLock<((Notification.Name, String?, NSRunningApplication?) -> Void)?>(uncheckedState: nil)
#endif

    /// `front`: the app in front, when it isn't this one: it has handed over to cl_audit already (Handover).
    @preconcurrency @MainActor
    static func open(_ note: Notification.Name, object: String? = nil, info: [String: String]? = nil, arguments: [String] = [], inPlaceOf front: NSRunningApplication? = nil) {
#if CL_AUDIT_CHECKS
        if let openSeam { openSeam(note, object, front); return }
#endif
        if front == nil { Handover.yield(to: [appID]) }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first {
            DistributedNotificationCenter.default().postNotificationName(note, object: object, userInfo: info, deliverImmediately: true)
            if let front { Handover.bring(app, inPlaceOf: front) } else { app.activate(options: []) }
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
            let c = NSWorkspace.OpenConfiguration()
            c.arguments = arguments
            NSWorkspace.shared.openApplication(at: url, configuration: c) { _, _ in }
        } else {
            NSSound.beep()
        }
    }
}

/// Who comes forward after a click. macOS 14+ lets an app come forward only when the one in front hands over to it, and only the one in front
/// can. After a click on a profile's Dock icon that is the icon's own app (IconHost), while the agent decides what opens: so the icon's app
/// hands over to whatever the agent may answer with (IconAsk.leadsTo), and the agent opens it in that app's place, never in its own.
enum Handover {
    /// The Claude app's bundle identifier.
    static let claudeID = "com.anthropic.claudefordesktop"

    /// Whom to hand over to: each running copy of an app by itself (Claude runs once per profile, and by the identifier macOS picks one of
    /// them), and by its identifier one that is still to start: an app that isn't running, and Claude always, as a profile's window may be
    /// started beside the other profiles' that run already.
    enum Receiver<App> { case running(App), starting(String) }
    static func receivers<App>(_ ids: [String], running: (String) -> [App]) -> [Receiver<App>] {
        ids.flatMap { id -> [Receiver<App>] in
            let apps = running(id)
            return apps.map { .running($0) } + (apps.isEmpty || id == claudeID ? [.starting(id)] : [])
        }
    }

    /// Hands over to these apps: only while this app is in front does it do anything.
    @preconcurrency @MainActor static func yield(to ids: [String]) {
        guard #available(macOS 14, *) else { return }
        for r in receivers(ids, running: { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }) {
            switch r {
            case .running(let app): NSApp.yieldActivation(to: app)
            case .starting(let id): NSApp.yieldActivation(toApplicationWithBundleIdentifier: id)
            }
        }
    }

#if CL_AUDIT_CHECKS
    /// A check's stand-in for bringing an app forward: the app, and the one in whose place (nil: this one's, which hands over first).
    /// (called and let go outside the lock, as ManagerOpen.openSeam)
    static var bringSeam: ((NSRunningApplication, NSRunningApplication?) -> Void)? {
        get { bringSeamLock.withLockUnchecked { $0 } }
        set {
            var old = newValue
            bringSeamLock.withLockUnchecked { swap(&$0, &old) }
            withExtendedLifetime(old) {}
        }
    }
    private static let bringSeamLock = OSAllocatedUnfairLock<((NSRunningApplication, NSRunningApplication?) -> Void)?>(uncheckedState: nil)
#endif

    /// Brings `app` forward in the place of `front`, which has handed over to it already; nil: in this app's, which does so now.
    @preconcurrency @MainActor static func bring(_ app: NSRunningApplication, inPlaceOf front: NSRunningApplication?, options: NSApplication.ActivationOptions = []) {
#if CL_AUDIT_CHECKS
        if let bringSeam { bringSeam(app, front); return }
#endif
        guard #available(macOS 14, *) else { app.activate(options: options); return }
        if front == nil { NSApp.yieldActivation(to: app) }
        app.activate(from: front ?? .current, options: options)
    }
}
