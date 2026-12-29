// Dashboard settings (app-wide, in the settings app's preferences: DashboardPrefs.swift): one card style for every account card,
// the history period (the dashboard's 24 h / 7 d / 30 d switch is the same setting), and which history
// charts to show, and the Dock (Dock.swift). Edited on Settings ▸ General, audit_ui's page (DashboardSettings.swift): here is what its
// cards show and what its keys do.

import AddressPrivacy
import AppKit
import audit_ui
import CLUI
import Combine
import os
import UserNotifications

// MARK: - Settings ▸ General

extension DashboardSettings {
    /// `model`: the window's: the default-profile card (DefaultProfilePage.swift) needs the profiles. nil in renders of the rest.
    init(width: CGFloat = 1280, model: SettingsModel? = nil) {
        let prefs = DashboardPrefs.shared, facePrefs = FacePrefs.shared, backups = BackupPrefs.shared
        let starter = AgentStarter.shared, alerts = AlertsPermission.shared, capacity = CapacityBilling.shared
        self.init(
            width: width,
            live: LiveValue([prefs, facePrefs, backups, starter, alerts, AppUpdates.shared]) {
                GeneralChoices(history: prefs.history, face: facePrefs.face, cardStyle: prefs.cardStyle, timeGone: prefs.timeGone.look,
                               profileBadgeStyle: prefs.profileBadgeStyle)
            },
            read: GeneralReadings(usage: Self.usage, backups: {
                BackupsKept(place: backups.placeWords, custom: !backups.place.isEmpty,
                            note: !backups.place.isEmpty && BackupPrefs.noteDue(place: backups.place) ? BackupPrefs.pickedNote : nil,
                            last: backups.last, days: backups.days)
            }, about: Self.about, sampleTiles: Self.sampleTiles),
            actions: GeneralActions(
                refreshAlerts: { alerts.refresh() }, allowAlerts: { AlertsPermission.openSettings() },
                startReading: { starter.start(reason: "Settings") },
                setHistory: { prefs.history = $0 }, setStatusShown: { ClaudeStatusSetting.set($0) },
                changePlace: Self.changePlace, showPlace: { Self.reveal(BackupPrefs.placeURL) }, defaultPlace: { backups.place = "" },
                dismissNote: { backups.dismissNote(place: backups.place) }, setLast: { backups.last = $0 }, setDays: { backups.days = $0 },
                setFace: { facePrefs.face = $0 }, setCardStyle: { prefs.cardStyle = $0 }, setTimeGone: { prefs.timeGone = $0 == .bar ? .bar : .mark },
                whatsNew: { NSWorkspace.shared.open(URL(string: "https://github.com/n-uf/cl_audit/blob/main/CHANGELOG.md")!) },
                setUpdates: { AppUpdates.shared.isOn = $0 }, openRelease: { AppUpdates.shared.openPage() },
                diagnostics: { DiagnosticsUI.shared.show = true },
                uninstall: { UninstallUI.shared.show = true },
                setProfileBadgeStyle: { prefs.profileBadgeStyle = $0 }),
            cards: GeneralCards(
                defaultProfile: {
                    guard let m = model, DefaultProfile.situation(m.accounts) != nil || DefaultProfile.unfinished() != nil else { return nil }
                    return DefaultProfileCard(model: m)
                },
                // Capacity's display choices and the Billing list, fed by CapacityBilling
                capacity: CapacitySettingsCard(feed: capacity.choices, options: CapacityBilling.options, change: capacity.setChoices, appear: { capacity.reloadPrefs() }),
                capacityID: CapacityBarItem.settingsSection,
                storage: StorageInspectorCards(keeper: .shared),
                billing: BillingCard(source: capacity.source, appear: { capacity.shown() }, disappear: { capacity.hidden() }),
                widget: WidgetCard(), appIcon: AppIconPicker(), dock: DockCard(), oldChats: OldQuickChatsLine()),
            statusShown: ClaudeStatusSetting.on, privacy: AddressPrivacy.shared)
    }

    /// The Dock tiles of the Profile icons preview's made-up profiles (their colours, at made-up numbers).
    private static func sampleTiles() -> [NSImage] {
        zip(["WORK", "HOME", "SIDE"], [TileColor.orange, .blue, .purple]).map { label, tint in
            Painter.image(TileModel(label: label, fiveHour: 34, weekly: 61, stale: false, style: .bars, tint: tint), pixels: 96)
        }
    }

    /// Offscreen renders only: a made-up state for the card (the real agent is never touched).
    struct UsagePreview { var health: Agent.Health; var allowed: Bool; var newest: Date?; var stoppedSince: Date? }
    static var usagePreview: UsagePreview? {
        get { usagePreviewHeld.withLockUnchecked { $0 } }
        set { usagePreviewHeld.replace(with: newValue) }
    }
    private static let usagePreviewHeld = OSAllocatedUnfairLock<UsagePreview?>(uncheckedState: nil)
    static var cleanupPreview: CleanupRecord? {
        get { cleanupPreviewHeld.withLockUnchecked { $0 } }
        set { cleanupPreviewHeld.replace(with: newValue) }
    }
    private static let cleanupPreviewHeld = OSAllocatedUnfairLock<CleanupRecord?>(uncheckedState: nil)
    /// Offscreen renders only: a made-up version and build (a render has no Info.plist).
    static var versionPreview: (version: String, build: String)? {
        get { versionPreviewHeld.withLock { $0 } }
        set { versionPreviewHeld.replace(with: newValue) }
    }
    private static let versionPreviewHeld = OSAllocatedUnfairLock<(version: String, build: String)?>(initialState: nil)
    /// The app's version and build, as About's Version row shows them; the Settings display reads the same when idle.
    static var appVersion: (version: String, build: String) { versionPreview ?? bundleVersion }
    /// The same, from the bundle's Info.plist alone ("?" for what it lacks).
    nonisolated static var bundleVersion: (version: String, build: String) {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "?", info?["CFBundleVersion"] as? String ?? "?")
    }

    /// Usage in the background, as the agent's mark and the profiles' records say it now.
    private static func usage() -> BackgroundUsage {
        let starter = AgentStarter.shared
        let p = usagePreview
        let mark = p == nil ? Agent.readMark() : nil
        let health = p?.health ?? Agent.health(mark)
        let newest = p.map { $0.newest } ?? Store.active().compactMap { Store.status($0.id)?.updatedAt }.max()
        let stoppedSince = p.map { $0.stoppedSince } ?? mark?.beat
        let allowed = p.map { Optional($0.allowed) } ?? AlertsPermission.shared.allowed
        let stopped: Bool = { if case .stopped = health { return !starter.starting }; return false }()
        func value(_ text: String, _ dims: [String], _ tone: DisplayWindow.Tone) -> BackgroundUsage {
            BackgroundUsage(text: text, dims: dims, tone: tone, alerts: allowed, lastRead: newest.map { DetailsFormat.ago($0) } ?? "not yet",
                            stopped: stopped, whyNot: stopped && starter.failures >= 3 ? reason() : nil)
        }
        switch health {
        case .reading where p == nil && ActiveProfiles.allDisabled(Store.load()):
            return value("Nothing to read", ["· all profiles disabled", "· all disabled"], .normal)
        case let .reading(n, lo, hi):
            let profiles = "· \(n) profile\(n == 1 ? "" : "s")", every = "\(lo == hi ? "\(lo)" : "\(lo)–\(hi)") min"
            return value("Reading usage", [profiles + " · every " + every, profiles + " · " + every, profiles], .ok)
        case .failing(let n):
            let profiles = "\(n) profile\(n == 1 ? "" : "s")"
            return value("Reading usage", ["· Anthropic didn't answer for " + profiles, "· no answer for " + profiles, "· no answer"], .amber)
        case .paused(let until):
            return value("Not reading", ["· paused until \(StripState.time(until))"], .amber)
        case .stopped:
            if starter.starting { return value("Starting the agent…", [], .amber) }
            return value("Not reading", [stoppedSince.map { "· stopped \(DetailsFormat.ago($0))" } ?? "· not started yet"], .warn)
        }
    }

    /// Why the agent won't start, and the fix, in words.
    static func reason() -> String {
        switch Agent.service.status {
        case .requiresApproval:
            return "macOS needs you to allow cl_audit to run in the background: System Settings ▸ General ▸ Login Items & Extensions ▸ Allow in the Background ▸ cl_audit."
        case .notRegistered, .notFound:
            return "cl_audit's background item isn't registered. Quit and reopen cl_audit, or reinstall it."
        default:
            return "macOS didn't start it. Make sure cl_audit is in /Applications (not in the Trash or a download folder). If it still won't start, restart the Mac or reinstall cl_audit."
        }
    }

    private static func about() -> AboutValue {
        let (version, build) = appVersion
        let r = cleanupPreview ?? Cleanup.lastRecord()
        let updates = AppUpdates.shared
        return AboutValue(version: version, build: build, newer: NewerRelease(asks: updates.isOn, version: updates.available?.version), cleanup: Cleanup.summary(r), cleanupShort: Cleanup.summary(r, short: true), removed: r?.removed ?? [])
    }

    /// Asks for the folder the backups go to, and takes it unless it can't be used.
    private static func changePlace() -> GeneralActions.Place {
        guard let p = pickFolder() else { return .same }
        // never a folder that is, or holds, what is copied from (the same rule a backup applies)
        let sources = Store.load().map { SessionsBackup.Source($0) }
            + [SessionsBackup.Source(profile: "usual", dataDir: FolderKey.standardDataDir, codeDir: "~/.claude")]
        if let why = SessionsBackup.placeProblem(URL(fileURLWithPath: expand(p)), for: sources) { return .problem(why.prefix(1).uppercased() + why.dropFirst() + ".") }
        BackupPrefs.shared.place = FolderKey.canonical(p) == FolderKey.canonical(tilde(BackupPrefs.defaultPlace.path)) ? "" : p
        return .changed
    }

    /// Shows the folder in Finder, or the nearest folder above it that exists (it is made by the first backup).
    private static func reveal(_ url: URL) {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.path != "/" { u = u.deletingLastPathComponent() }
        NSWorkspace.shared.open(u)
    }
}

/// Whether macOS lets cl_audit send alerts (asked by the cl_audit window; see IconApp), for Usage in the background.
@preconcurrency @MainActor
final class AlertsPermission: ObservableObject {
    static let shared = AlertsPermission()
    @Published private(set) var allowed: Bool?

    func refresh() {
        guard Bundle.main.bundleIdentifier != nil else { return }      // offscreen renders run outside an app bundle
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let ok = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            DispatchQueue.main.async { if self.allowed != ok { self.allowed = ok } }
        }
    }

    /// System Settings ▸ Notifications, at cl_audit.
    static func openSettings() {
        let deep = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Installer.managerID)")!
        if !NSWorkspace.shared.open(deep) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        }
    }
}
