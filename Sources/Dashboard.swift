// Dashboard settings (app-wide, in the settings app's preferences): one card style for every account card,
// the history period (the dashboard's 24 h / 7 d / 30 d switch is the same setting), and which history
// charts to show, and the Dock (Dock.swift). Edited on Settings ▸ Dashboard.

import AddressPrivacy
import audit_ui
import cl_ui
import SwiftUI
import UserNotifications

final class DashboardPrefs: ObservableObject {
    static let shared = DashboardPrefs()
    private let d = UserDefaults.standard

    @Published var cardStyle: PanelDesign { didSet { d.set(cardStyle.rawValue, forKey: "dashboardCardStyle") } }
    /// How the cards draw time gone, for the looks that show it (Pace, Segments): Mark unless Bar was picked. Only the picker (and an
    /// import of a picked choice) writes `timeGoneKey`, so a Bar stored by an older version under the key before it ("dashboardTimeGone",
    /// which the older version wrote whatever was picked) counts as not chosen and reads as Mark.
    @Published var timeGone: TimeGone { didSet { d.set(timeGone.rawValue, forKey: Self.timeGoneKey) } }
    static let timeGoneKey = "dashboardTimeGoneChoice"
    /// The choice stored in `defaults` (nothing stored: Mark).
    static func storedTimeGone(_ defaults: UserDefaults) -> TimeGone { TimeGone(rawValue: defaults.string(forKey: timeGoneKey) ?? "") ?? .mark }
    @Published var range: StatsRange { didSet { d.set(range.rawValue, forKey: "dashboardRange") } }
    @Published var showOverview: Bool { didSet { d.set(showOverview, forKey: "dashboardShowOverview") } }
    @Published var showHeatmap: Bool { didSet { d.set(showHeatmap, forKey: "dashboardShowHeatmap") } }
    @Published var showTokens: Bool { didSet { d.set(showTokens, forKey: "dashboardShowTokens") } }
    @Published var showShares: Bool { didSet { d.set(showShares, forKey: "dashboardShowShares") } }
    /// The Limit card (the week's jumps and what likely ran): off until a card's jump line asks for it, or its key is pressed.
    @Published var showLimit: Bool { didSet { d.set(showLimit, forKey: "dashboardShowLimit") } }
    /// Settings ▸ General ▸ Privacy ▸ Usage history: whether cl_audit reads Claude Code's session files at all (on by
    /// default). Off, what was read is let go (StatsScanner.forget).
    @Published var history: Bool {
        didSet { d.set(history, forKey: Self.historyKey); if !history { StatsScanner.forget() } }
    }
    static let historyKey = "usageHistory"

    private init() {
        cardStyle = PanelDesign(rawValue: d.string(forKey: "dashboardCardStyle") ?? "") ?? .segments
        timeGone = Self.storedTimeGone(d)
        range = StatsRange(rawValue: d.string(forKey: "dashboardRange") ?? "") ?? .week
        showOverview = d.object(forKey: "dashboardShowOverview") as? Bool ?? true
        showHeatmap = d.object(forKey: "dashboardShowHeatmap") as? Bool ?? true
        showTokens = d.object(forKey: "dashboardShowTokens") as? Bool ?? true
        showShares = d.object(forKey: "dashboardShowShares") as? Bool ?? true
        showLimit = d.object(forKey: "dashboardShowLimit") as? Bool ?? false
        history = d.object(forKey: Self.historyKey) as? Bool ?? true
    }
}

/// Settings ▸ General: Usage in the background · About | Emails · Face · Dashboard cards | App icon · Dock. The history
/// period and which charts to show are set on the dashboard itself, as filters.
struct DashboardSettings: View {
    @ObservedObject private var prefs = DashboardPrefs.shared
    var width: CGFloat = 1280
    /// The window's model: the default-profile card (DefaultProfilePage.swift) needs the profiles. nil in renders of the rest.
    var model: SettingsModel? = nil

    /// The default-profile card first, in the cl_audit column, while there is something to offer.
    private var defaultCard: [AnyView] {
        guard let m = model, DefaultProfile.situation(m.accounts) != nil || DefaultProfile.unfinished() != nil else { return [] }
        return [AnyView(DefaultProfileCard(model: m))]
    }

    /// Capacity's display choices and the Billing list: the module's cards (Modules/audit_ui), fed by CapacityBilling.
    private var capacityCard: AnyView {
        let c = CapacityBilling.shared
        // (the id is where the menu bar's "Capacity settings" scrolls to: SettingsModel.scrollTo)
        return AnyView(CapacitySettingsCard(feed: c.choices, options: CapacityBilling.options, change: c.setChoices, appear: { c.reloadPrefs() })
            .id(CapacityBarItem.settingsSection))
    }
    private var billingCard: AnyView {
        let c = CapacityBilling.shared
        return AnyView(BillingCard(source: c.source, appear: { c.shown() }, disappear: { c.hidden() }))
    }

    /// One subject per column, printed at its top: cl_audit itself (Usage in the background, Privacy, Backups, About), how
    /// usage
    /// looks (Face, Dashboard cards, Widget), and the Dock (App icon, Dock). Menu bar icons are each profile's own (its
    /// settings). In two columns the Dock goes under cl_audit; one column keeps the three-column order, top to bottom.
    var body: some View {
        SettingsColumns(width: width,
                        groups: [[AnyView(ColumnHead(text: "cl_audit"))] + defaultCard + [AnyView(usageCard), AnyView(emailsCard), AnyView(backupsCard),
                                  billingCard, AnyView(aboutCard)],
                                 [AnyView(ColumnHead(text: "How usage looks")), AnyView(faceCard), AnyView(cardsCard), AnyView(WidgetCard()), capacityCard],
                                 [AnyView(ColumnHead(text: "The Dock")), AnyView(appIconCard), AnyView(DockCard())]],
                        two: [[AnyView(ColumnHead(text: "cl_audit · the Dock"))] + defaultCard + [AnyView(usageCard), AnyView(emailsCard),
                               AnyView(backupsCard), billingCard, AnyView(aboutCard), AnyView(appIconCard), AnyView(DockCard())],
                              [AnyView(ColumnHead(text: "How usage looks")), AnyView(faceCard), AnyView(cardsCard),
                               AnyView(WidgetCard()), capacityCard]])
    }

    @Environment(\.face) private var face
    @ObservedObject private var privacy = AddressPrivacy.shared

    // Usage in the background: is usage being read, do alerts reach you (the dashboard display opens this when
    // reading stops). A key only when something needs you.
    @ObservedObject private var starter = AgentStarter.shared
    @ObservedObject private var alerts = AlertsPermission.shared
    @State private var tick = 0
    /// Offscreen renders only: a made-up state for the card (the real agent is never touched).
    struct UsagePreview { var health: Agent.Health; var allowed: Bool; var newest: Date?; var stoppedSince: Date? }
    static var usagePreview: UsagePreview? = nil
    static var cleanupPreview: CleanupRecord? = nil
    /// Offscreen renders only: a made-up version and build (a render has no Info.plist).
    static var versionPreview: (version: String, build: String)? = nil
    /// The app's version and build, as About's Version row shows them; the Settings display reads the same when idle.
    static var appVersion: (version: String, build: String) {
        if let p = versionPreview { return p }
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "?", info?["CFBundleVersion"] as? String ?? "?")
    }

    var usageCard: some View {
        let _ = tick
        let p = Self.usagePreview
        let mark = p == nil ? Agent.readMark() : nil
        let health = p?.health ?? Agent.health(mark)
        let newest = p.map { $0.newest } ?? Store.load().compactMap { Store.status($0.id)?.updatedAt }.max()
        let stoppedSince = p.map { $0.stoppedSince } ?? mark?.beat
        let allowed = p.map { Optional($0.allowed) } ?? alerts.allowed
        let stopped: Bool = { if case .stopped = health { return !starter.starting }; return false }()
        return SCard(title: "Usage in the background", info: "cl_audit's background agent reads every profile's usage on each profile's own schedule, renews sign-ins, sends the alerts, and starts and quits Dock icons and Claude windows as each profile says. macOS starts it when you sign in and again after a crash; cl_audit starts it too when this window opens and whenever it has been silent for 90 s. Shows as “cl_audit Agent” in Activity Monitor; macOS restarts it if it's force-quit. To stop it, turn cl_audit off in System Settings ▸ General ▸ Login Items & Extensions.") {
            Group {
                switch health {
                case let .reading(n, lo, hi):
                    let profiles = "· \(n) profile\(n == 1 ? "" : "s")", every = "\(lo == hi ? "\(lo)" : "\(lo)–\(hi)") min"
                    usageDisplay("Reading usage", [profiles + " · every " + every, profiles + " · " + every, profiles], .ok)
                case .failing(let n):
                    let profiles = "\(n) profile\(n == 1 ? "" : "s")"
                    usageDisplay("Reading usage", ["· Anthropic didn't answer for " + profiles, "· no answer for " + profiles, "· no answer"], .amber)
                case .paused(let until):
                    DisplayWindow(text: "Not reading", dim: "· paused until \(StripState.time(until))", tone: .amber, height: 24)
                case .stopped:
                    if starter.starting { DisplayWindow(text: "Starting the agent…", tone: .amber, height: 24) }
                    else { DisplayWindow(text: "Not reading", dim: stoppedSince.map { "· stopped \(DetailsFormat.ago($0))" } ?? "· not started yet", tone: .warn, height: 24) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("cl_audit reads every profile's usage and sends the alerts on its own, even with this window and the Dock icons closed. It starts when you sign in.")
                .font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 7).padding(.bottom, 4)
            SRow(label: "Alerts", info: "Alerts come from cl_audit when a limit reaches the level set for each profile. macOS asks once; you can change it in System Settings ▸ Notifications ▸ cl_audit.", first: true) {
                if allowed == false {
                    // one line: in a narrow column the display's printing is a size smaller
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { DisplayWindow(text: "Not allowed", tone: .amber); allowKey }
                        HStack(spacing: 6) { DisplayWindow(text: "Not allowed", tone: .amber, size: 9); allowKey }
                    }
                } else if allowed == true {
                    DisplayWindow(text: "Allowed", tone: .ok)
                } else {
                    Text("checking…").font(.system(size: 12)).foregroundStyle(face.muted)
                }
            }
            SRow(label: "Last read") {
                Text(newest.map { DetailsFormat.ago($0) } ?? "not yet").font(.system(size: 12)).lineLimit(1)
                    .foregroundStyle(stopped ? face.caution : face.soft)
            }
            if stopped {
                SRow(label: "Start it") {
                    Button("Start reading") { starter.start(reason: "Settings") }.buttonStyle(PillButtonStyle(compact: true))
                }
                // any longer note goes under the rows, at the card's full width
                VStack(alignment: .leading, spacing: 4) {
                    Text("The cards show the numbers from the last read. cl_audit also retries by itself every minute.")
                    if starter.failures >= 3 { Text(Self.reason()) }
                }
                .font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
        }
        .onAppear { tick += 1; alerts.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in alerts.refresh(); tick += 1 }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in tick += 1 }
    }

    private var allowKey: some View {
        Button("Allow") { AlertsPermission.openSettings() }.buttonStyle(PillButtonStyle(compact: true))
            .help("System Settings ▸ Notifications ▸ cl_audit")
    }

    /// The card's display on one line: the first wording that fits the column (a display never shrinks its text).
    private func usageDisplay(_ text: String, _ dims: [String], _ tone: DisplayWindow.Tone) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(dims, id: \.self) { DisplayWindow(text: text, dim: $0, tone: tone, height: 24) }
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

    // Privacy: what cl_audit shows (Show emails, for screen sharing and screenshots) and what it reads (Usage history)
    var emailsCard: some View {
        SCard(title: "Privacy", info: "What cl_audit shows and what it reads on this Mac.") {
            SRow(label: "Show emails", info: "Off: email addresses are left out of the dashboard's account lines, the launcher and the usage panels, written as “hidden address” in menus and sentences, and drawn as one fixed blurred stand-in in Settings (click one to see it). For screen sharing and screenshots.", first: true) {
                SSwitch(isOn: Binding(get: { !privacy.blur }, set: { privacy.setBlur(!$0) }), on: "shown", off: "hidden")
            }
            SRow(label: "Usage history", info: "The dashboard's history (when you use Claude, tokens per day, where they go), the cost estimate, the CSV export and the launcher's 7-day row. Read from the session files Claude Code keeps on this Mac: only the time, model, token counts, project folder and surface of each reply, never the messages. Off: no session file is read, and those are hidden. The limits come from Anthropic either way.") {
                SSwitch(isOn: $prefs.history, on: "tokens, cost, CSV", off: "limits only")
            }
            SRow(label: "Show Claude's status problems", info: "While Claude Code, claude.ai or the Claude API has an open incident on status.claude.com, a small dot sits on each profile's menu bar icon and dashboard card, with one line saying what it is (a click opens the page). cl_audit's background agent reads that public page at most every 5 minutes, for all profiles at once, with nothing about you or your accounts in the request. Off: it isn't read, and nothing shows.") {
                SSwitch(isOn: Binding(get: { statusShown }, set: { statusShown = $0; ClaudeStatusSetting.set($0) }), on: "shown", off: "hidden")
            }
        }
    }
    @State private var statusShown = ClaudeStatusSetting.on

    // Backups: where the backups of a profile's sessions go and how many are kept (SessionsBackup.swift); each profile's
    // Sessions card lists its own
    @ObservedObject private var backups = BackupPrefs.shared
    @State private var placeProblem: String?          // why the folder just picked can't be used
    private static let dayChoices = [0, 7, 14, 30, 60, 90, 180, 365]

    /// The Backups steppers' values, with their units: "3 backups" ("1 backup"), "30 days" ("1 day").
    static func backupsWords(_ n: Int) -> String { n == 1 ? "1 backup" : "\(n) backups" }
    static func daysWords(_ n: Int) -> String { n == 1 ? "1 day" : "\(n) days" }
    /// Every value either Backups row can show: both displays are sized by the widest, so the keys line up.
    static var keepValues: [String] { (1...50).map(backupsWords) + dayChoices.map(daysWords) }

    var backupsCard: some View {
        let place = BackupPrefs.placeURL
        let custom = !backups.place.isEmpty
        return SCard(title: "Backups", info: "A backup is a quick copy of a profile's sessions on this Mac, made by Back up now in the profile's Sessions card (and, up to 26.11.13, by each switch that moved them). It never holds a sign-in. Here: the folder they go to, and how many are kept. Backups already made stay where they were if you change the folder.") {
            SRow(label: "Where", info: "The folder backups are made in: one folder per profile, one per backup. Clones need the same volume as the Claude window's data; another volume gets full copies, which take longer and more room.", first: true, stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(backups.placeWords).font(.system(size: custom ? 11.5 : 12, design: custom ? .monospaced : .default)).foregroundStyle(face.soft)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        Button("Change") {
                            guard let p = pickFolder() else { return }
                            // never a folder that is, or holds, what is copied from (the same rule a backup applies)
                            let sources = Store.load().map { SessionsBackup.Source($0) }
                                + [SessionsBackup.Source(profile: "usual", dataDir: FolderKey.standardDataDir, codeDir: "~/.claude")]
                            if let why = SessionsBackup.placeProblem(URL(fileURLWithPath: expand(p)), for: sources) { placeProblem = why.prefix(1).uppercased() + why.dropFirst() + "."; return }
                            placeProblem = nil
                            backups.place = FolderKey.canonical(p) == FolderKey.canonical(tilde(BackupPrefs.defaultPlace.path)) ? "" : p
                        }
                        Button("Show in Finder") { Self.reveal(place) }
                        if custom { Button("Use default") { backups.place = ""; placeProblem = nil } }
                    }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    if let placeProblem {
                        Text(placeProblem).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true)
                    }
                    // once per folder the person picked (never for cl_audit's own): what the copies hold (BackupPrefs.pickedNote)
                    if custom, BackupPrefs.noteDue(place: backups.place) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(BackupPrefs.pickedNote).font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
                            Button("Got it") { backups.dismissNote(place: backups.place) }
                                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        }
                    }
                }
            }
            SRow(label: "Keep the last", info: "The newest backups of each profile that are always kept, however old.") {
                // both rows' displays fit the widest value of either, so their keys line up
                ValueStepper(text: Self.backupsWords(backups.last), values: Self.keepValues,
                             down: { backups.last = max(1, backups.last - 1) }, up: { backups.last = min(50, backups.last + 1) })
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            SRow(label: "And any under", info: "Backups made within this many days are kept too. After Back up now, the ones past both are deleted; one an old switch that stopped half way names is never deleted. 0 keeps only the last few.") {
                ValueStepper(text: Self.daysWords(backups.days), values: Self.keepValues, down: { step(-1) }, up: { step(1) })
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            SRowLine(text: "The last \(backups.last) of each profile, and any under \(backups.days) days.")
            OldQuickChatsLine()
        }
    }

    private func step(_ by: Int) {
        let c = Self.dayChoices
        backups.days = by > 0 ? (c.first { $0 > backups.days } ?? c.last!) : (c.last { $0 < backups.days } ?? c.first!)
    }

    /// Shows the folder in Finder, or the nearest folder above it that exists (it is made by the first backup).
    private static func reveal(_ url: URL) {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path), u.path != "/" { u = u.deletingLastPathComponent() }
        NSWorkspace.shared.open(u)
    }

    // Face: the look of this window (Faces.swift)
    var faceCard: some View {
        SCard(title: "Face") {
            VStack(alignment: .leading, spacing: 8) {
                FacePrefsPicker()
                Text("The look of this window, its settings and the dashboard. Silver is a light face: the window takes the Mac's light appearance. The Dock icons keep their own designs.")
                    .font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2).padding(.bottom, 4)
        }
    }
    // App icon: the cl_audit app's own icon (AppIcon.swift), unlike the profiles' Dock icons
    var appIconCard: some View {
        SCard(title: "App icon") {
            VStack(alignment: .leading, spacing: 8) {
                AppIconPicker()
                Text("The cl_audit icon in the Dock and the app switcher, so it stands apart from the profile Dock icons. While cl_audit isn't running, the Dock shows the plain Front panel.")
                    .font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2).padding(.bottom, 4)
        }
    }
    // About: which build this is, and where its changes are listed
    var aboutCard: some View {
        let (version, build) = Self.appVersion
        return SCard(title: "About") {
            SRow(label: "Version", info: "Calendar version: the year and month of the release, then a counter within that month (26.10.1 = the second release in October 2026). The build counts every change.", first: true) {
                DisplayWindow(text: version, dim: "· build \(build)").textSelection(.enabled)
            }
            SRow(label: "Changes") {
                Button("What's new") { NSWorkspace.shared.open(URL(string: "https://github.com/n-uf/cl_audit/blob/main/CHANGELOG.md")!) }
                    .buttonStyle(PillButtonStyle(compact: true))
            }
            let r = Self.cleanupPreview ?? Cleanup.lastRecord()
            let items = (r?.removed ?? []).prefix(6).joined(separator: "\n")
            SRow(label: "Clean-up", info: "The agent tidies up on its own: at login, after every change and every 6 hours. It removes only what is provably cl_audit's: Dock icon apps no profile wants, second copies, what macOS keeps for them, saved usage of removed profiles, Dock pins of apps that are gone and old Terminal scripts. Never a Claude Code folder, a Claude window's data or a sign-in." + (items.isEmpty ? "" : "\nLast removed:\n" + items)) {
                // one line: the full words, or the short ones in a narrow column
                ViewThatFits(in: .horizontal) {
                    Text(Cleanup.summary(r)).fixedSize()
                    Text(Cleanup.summary(r, short: true)).lineLimit(1)
                }
                .font(.system(size: 12)).foregroundStyle(face.soft)
            }
            SRow(label: "Uninstall", info: "Removes every Dock icon app and its pin, the agent, saved usage, settings and caches, then moves cl_audit to the Trash. You choose per profile whether its Claude Code folder (signed out first) and its own Claude window's data go too; ~/.claude and the standard window are never deleted.") {
                Button { UninstallUI.shared.show = true } label: { Text("Uninstall cl_audit").foregroundStyle(face.danger) }
                    .buttonStyle(PillButtonStyle(compact: true))
            }
        }
    }

    var cardsCard: some View {
        SCard(title: "Dashboard cards", info: "How the 5-hour and weekly limits look on every profile's dashboard card. Each profile's own usage panel has its design in that profile's settings.") {
            SRow(label: "Card style", first: true, stacked: true) {
                SLooks(options: PanelDesign.allCases, selection: $prefs.cardStyle, title: Self.short) { d in
                    LimitsView(limits: Self.sampleLimits, design: d, large: false)
                        .environment(\.timeGone, prefs.timeGone)
                        .padding(12)
                        .faceWindow(radius: 5)
                }
            }
            // only while the look draws time gone
            if TimeGoneSetting.shows(prefs.cardStyle) {
                TimeGoneSetting.row(options: TimeGone.allCases, selection: $prefs.timeGone, title: \.title)
            }
        }
    }

    static func short(_ d: PanelDesign) -> String {
        switch d { case .glow: return "Glow"; case .rings: return "Rings"; case .numbers: return "Numbers"; case .segments: return "Segments"; case .pace: return "Pace" }
    }

    /// Sample figures for the preview: 34 % of the 5-hour limit, 61 % of the week.
    static var sampleLimits: [Limit] {
        [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: 34, resets: Date().addingTimeInterval(3 * 3600 + 12 * 60), window: 5 * 3600),
         Limit(id: "wk", title: "Week", name: "Week", p: 61, resets: Date().addingTimeInterval(3 * 86400), window: 7 * 86400)]
    }
}

/// The "Time gone" row of a surface's look settings (cards, widget, Dock icon): Mark or Bar, in the look picker's own
/// pill picker, right under the picker and only while the look draws time gone.
enum TimeGoneSetting {
    static let label = "Time gone"
    /// The looks of the cards and the widget that draw time gone: Pace and Segments.
    static func shows(_ d: PanelDesign) -> Bool { d == .pace || d == .segments }

    @ViewBuilder static func row<V: Hashable>(options: [V], selection: Binding<V>, title: @escaping (V) -> String) -> some View {
        SRow(label: label, info: "How much of a limit's window has gone, as the look draws it: Mark is a white tick across the usage bar, Bar a thin bar above it.") {
            PillPicker(options: options, selection: selection, compact: true, fill: true, title: title)
        }
    }
}

/// The strip's tile for the dashboard settings.
struct DashboardTile: View {
    let selected: Bool
    var body: some View {
        TileKey(selected: selected) { TileText(title: "General", sub: "cl_audit · looks · widget · Dock") }
    }
}

/// Whether macOS lets cl_audit send alerts (asked by the cl_audit window; see IconApp), for Usage in the background.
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
