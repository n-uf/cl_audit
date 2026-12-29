// audit_ui · Settings ▸ General: Usage in the background · About | Emails · Face · Dashboard cards | App icon · Dock. The history
// period and which charts to show are set on the dashboard itself, as filters. The app hands in what each card shows and does what
// its keys ask (Sources/Dashboard.swift).
import AddressPrivacy
import AppKit
import CLUI
import SwiftUI

/// The choices the page shows as they are, all kept in the app's preferences.
public struct GeneralChoices: Equatable {
    public var history: Bool
    public var face: Face
    public var cardStyle: PanelDesign
    public var timeGone: TimeGoneLook
    public var profileBadgeStyle: IdentityBadgeStyle = .monogram

    public init(history: Bool, face: Face, cardStyle: PanelDesign, timeGone: TimeGoneLook, profileBadgeStyle: IdentityBadgeStyle = .monogram) {
        self.history = history; self.face = face; self.cardStyle = cardStyle; self.timeGone = timeGone
        self.profileBadgeStyle = profileBadgeStyle
    }
}

/// Usage in the background: is usage being read, do alerts reach you.
public struct BackgroundUsage: Equatable {
    /// The display's words and colour; `dims`: its second part, the first that fits (none: the text alone).
    public var text: String
    public var dims: [String]
    public var tone: DisplayWindow.Tone
    /// Whether macOS lets cl_audit send alerts; nil: not known yet.
    public var alerts: Bool?
    /// "4 min ago", "not yet"
    public var lastRead: String
    /// Reading stopped: a key to start it, and why it won't start (nil: not known, or not tried often enough).
    public var stopped: Bool
    public var whyNot: String?

    public init(text: String, dims: [String], tone: DisplayWindow.Tone, alerts: Bool?, lastRead: String, stopped: Bool, whyNot: String?) {
        self.text = text; self.dims = dims; self.tone = tone; self.alerts = alerts; self.lastRead = lastRead
        self.stopped = stopped; self.whyNot = whyNot
    }
}

/// Backups: where they go and how many are kept.
public struct BackupsKept: Equatable {
    /// The folder as the person reads it, and whether they picked it.
    public var place: String
    public var custom: Bool
    /// Said once per folder the person picked: what the copies hold; nil: said already.
    public var note: String?
    public var last: Int
    public var days: Int

    public init(place: String, custom: Bool, note: String?, last: Int, days: Int) {
        self.place = place; self.custom = custom; self.note = note; self.last = last; self.days = days
    }
}

/// Whether cl_audit asks if a newer one is out, and the one that is.
public struct NewerRelease: Equatable {
    public var asks: Bool
    /// "26.12.3"; nil: none that is known of.
    public var version: String?
    public init(asks: Bool, version: String?) { self.asks = asks; self.version = version }

    /// What stands in the badge's place while there is none.
    var words: String { asks ? "none seen" : "not known" }
}

/// Which build this is, whether a newer one is out, and what the agent's clean-up did.
public struct AboutValue: Equatable {
    public var version: String
    public var build: String
    public var newer: NewerRelease
    /// The clean-up's words, and the short ones for a narrow column.
    public var cleanup: String
    public var cleanupShort: String
    public var removed: [String]

    public init(version: String, build: String, newer: NewerRelease, cleanup: String, cleanupShort: String, removed: [String]) {
        self.version = version; self.build = build; self.newer = newer; self.cleanup = cleanup; self.cleanupShort = cleanupShort; self.removed = removed
    }
}

/// What the page's cards read each time they are drawn.
public struct GeneralReadings {
    let usage: () -> BackgroundUsage
    let backups: () -> BackupsKept
    let about: () -> AboutValue
    /// The Dock tile pictures of the Profile icons preview's made-up profiles.
    let sampleTiles: () -> [NSImage]
    public init(usage: @escaping () -> BackgroundUsage, backups: @escaping () -> BackupsKept, about: @escaping () -> AboutValue,
                sampleTiles: @escaping () -> [NSImage] = { [] }) {
        self.usage = usage; self.backups = backups; self.about = about; self.sampleTiles = sampleTiles
    }
}

/// What the page's keys and switches do.
public struct GeneralActions {
    /// What came of asking for a backup folder.
    public enum Place: Equatable { case same, changed, problem(String) }

    public var refreshAlerts: () -> Void
    public var allowAlerts: () -> Void
    public var startReading: () -> Void
    public var setHistory: (Bool) -> Void
    public var setStatusShown: (Bool) -> Void
    public var changePlace: () -> Place
    public var showPlace: () -> Void
    public var defaultPlace: () -> Void
    public var dismissNote: () -> Void
    public var setLast: (Int) -> Void
    public var setDays: (Int) -> Void
    public var setFace: (Face) -> Void
    public var setCardStyle: (PanelDesign) -> Void
    public var setTimeGone: (TimeGoneLook) -> Void
    public var whatsNew: () -> Void
    public var setUpdates: (Bool) -> Void
    /// The newer release's page, in the browser.
    public var openRelease: () -> Void
    public var diagnostics: () -> Void
    public var uninstall: () -> Void
    public var setProfileBadgeStyle: (IdentityBadgeStyle) -> Void = { _ in }

    public init(refreshAlerts:@escaping () -> Void, allowAlerts: @escaping () -> Void, startReading: @escaping () -> Void,
                setHistory: @escaping (Bool) -> Void, setStatusShown: @escaping (Bool) -> Void, changePlace: @escaping () -> Place,
                showPlace: @escaping () -> Void, defaultPlace: @escaping () -> Void, dismissNote: @escaping () -> Void,
                setLast: @escaping (Int) -> Void, setDays: @escaping (Int) -> Void, setFace: @escaping (Face) -> Void,
                setCardStyle: @escaping (PanelDesign) -> Void, setTimeGone: @escaping (TimeGoneLook) -> Void,
                whatsNew: @escaping () -> Void, setUpdates: @escaping (Bool) -> Void, openRelease: @escaping () -> Void,
                diagnostics: @escaping () -> Void, uninstall: @escaping () -> Void,
                setProfileBadgeStyle: @escaping (IdentityBadgeStyle) -> Void = { _ in }) {
        self.setProfileBadgeStyle = setProfileBadgeStyle
        self.refreshAlerts = refreshAlerts; self.allowAlerts = allowAlerts; self.startReading = startReading
        self.setHistory = setHistory; self.setStatusShown = setStatusShown; self.changePlace = changePlace; self.showPlace = showPlace
        self.defaultPlace = defaultPlace; self.dismissNote = dismissNote; self.setLast = setLast; self.setDays = setDays
        self.setFace = setFace; self.setCardStyle = setCardStyle; self.setTimeGone = setTimeGone; self.whatsNew = whatsNew
        self.setUpdates = setUpdates; self.openRelease = openRelease; self.diagnostics = diagnostics; self.uninstall = uninstall
    }
}

/// The page's cards that are views of their own.
public struct GeneralCards {
    /// The default-profile card, while there is something to offer.
    let defaultProfile: () -> DefaultProfileCard?
    /// (the id is where the menu bar's "Capacity settings" scrolls to)
    let capacity: CapacitySettingsCard
    let capacityID: String
    /// What the backups and the rest of cl_audit's data take, and what to do about it (StorageInspectorView.swift), under Backups.
    let storage: StorageInspectorCards
    let billing: BillingCard
    let widget: AnyView
    let appIcon: AppIconPicker
    let dock: DockCard
    let oldChats: OldQuickChatsLine

    public init<Widget: View>(defaultProfile: @escaping () -> DefaultProfileCard?, capacity: CapacitySettingsCard, capacityID: String,
                              storage: StorageInspectorCards, billing: BillingCard, widget: Widget, appIcon: AppIconPicker, dock: DockCard, oldChats: OldQuickChatsLine) {
        self.defaultProfile = defaultProfile; self.capacity = capacity; self.capacityID = capacityID; self.storage = storage; self.billing = billing
        self.widget = AnyView(widget); self.appIcon = appIcon; self.dock = dock; self.oldChats = oldChats
    }
}

public struct DashboardSettings: View {
    var width: CGFloat
    @ObservedObject var live: LiveValue<GeneralChoices>
    let read: GeneralReadings
    let actions: GeneralActions
    let cards: GeneralCards
    @ObservedObject private var privacy: AddressPrivacy
    @Environment(\.face) private var face

    @State private var tick = 0
    @State private var statusShown: Bool
    @State private var placeProblem: String?          // why the folder just picked can't be used

    /// `statusShown`: Show Claude's status problems, as it is when the page opens.
    public init(width: CGFloat, live: LiveValue<GeneralChoices>, read: GeneralReadings, actions: GeneralActions, cards: GeneralCards,
                statusShown: Bool, privacy: AddressPrivacy) {
        self.width = width; self.live = live; self.read = read; self.actions = actions; self.cards = cards
        self._statusShown = State(initialValue: statusShown); self._privacy = ObservedObject(wrappedValue: privacy)
    }

    /// The default-profile card first, in the cl_audit column, while there is something to offer.
    private var defaultCard: [AnyView] { cards.defaultProfile().map { [AnyView($0)] } ?? [] }
    private var capacityCard: AnyView { AnyView(cards.capacity.id(cards.capacityID)) }

    /// One subject per column, printed at its top: cl_audit itself (Usage in the background, Privacy, Backups, About), how
    /// usage
    /// looks (Face, Dashboard cards, Widget), and the Dock (App icon, Dock). Menu bar icons are each profile's own (its
    /// settings). In two columns the Dock goes under cl_audit; one column keeps the three-column order, top to bottom.
    public var body: some View {
        SettingsColumns(width: width,
                        groups: [[AnyView(ColumnHead(text: "cl_audit"))] + defaultCard + [AnyView(usageCard), AnyView(emailsCard), AnyView(backupsCard),
                                  AnyView(cards.storage), AnyView(cards.billing), AnyView(aboutCard)],
                                 [AnyView(ColumnHead(text: "How usage looks")), AnyView(faceCard), AnyView(cardsCard), cards.widget, capacityCard],
                                 [AnyView(ColumnHead(text: "The Dock")), AnyView(appIconCard), AnyView(cards.dock)]],
                        two: [[AnyView(ColumnHead(text: "cl_audit · the Dock"))] + defaultCard + [AnyView(usageCard), AnyView(emailsCard),
                               AnyView(backupsCard), AnyView(cards.storage), AnyView(cards.billing), AnyView(aboutCard), AnyView(appIconCard), AnyView(cards.dock)],
                              [AnyView(ColumnHead(text: "How usage looks")), AnyView(faceCard), AnyView(cardsCard),
                               cards.widget, capacityCard]])
    }

    // Usage in the background: is usage being read, do alerts reach you (the dashboard display opens this when
    // reading stops). A key only when something needs you.
    var usageCard: some View {
        let _ = tick
        let v = read.usage()
        return SCard(title: "Usage in the background", info: "cl_audit's background agent reads every profile's usage on each profile's own schedule, renews sign-ins, sends the alerts, and starts and quits Dock icons and Claude windows as each profile says. macOS starts it when you sign in and again after a crash; cl_audit starts it too when this window opens and whenever it has been silent for 90 s. Shows as “cl_audit Agent” in Activity Monitor; macOS restarts it if it's force-quit. To stop it, turn cl_audit off in System Settings ▸ General ▸ Login Items & Extensions.") {
            Group {
                if v.dims.isEmpty { DisplayWindow(text: v.text, tone: v.tone, height: 24) }
                else {
                    // on one line: the first wording that fits the column (a display never shrinks its text)
                    ViewThatFits(in: .horizontal) {
                        ForEach(v.dims, id: \.self) { DisplayWindow(text: v.text, dim: $0, tone: v.tone, height: 24) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("cl_audit reads every profile's usage and sends the alerts on its own, even with this window and the Dock icons closed. It starts when you sign in.")
                .font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 7).padding(.bottom, 4)
            SRow(label: "Alerts", info: "Alerts come from cl_audit when a limit reaches the level set for each profile. macOS asks once; you can change it in System Settings ▸ Notifications ▸ cl_audit.", first: true) {
                if v.alerts == false {
                    // one line: in a narrow column the display's printing is a size smaller
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { DisplayWindow(text: "Not allowed", tone: .amber); allowKey }
                        HStack(spacing: 6) { DisplayWindow(text: "Not allowed", tone: .amber, size: 9); allowKey }
                    }
                } else if v.alerts == true {
                    DisplayWindow(text: "Allowed", tone: .ok)
                } else {
                    Text("checking…").font(.system(size: 12)).foregroundStyle(face.muted)
                }
            }
            SRow(label: "Last read") {
                Text(v.lastRead).font(.system(size: 12)).lineLimit(1)
                    .foregroundStyle(v.stopped ? face.caution : face.soft)
            }
            if v.stopped {
                SRow(label: "Start it") {
                    Button("Start reading", action: actions.startReading).buttonStyle(PillButtonStyle(compact: true))
                }
                // any longer note goes under the rows, at the card's full width
                VStack(alignment: .leading, spacing: 4) {
                    Text("The cards show the numbers from the last read. cl_audit also retries by itself every minute.")
                    if let why = v.whyNot { Text(why) }
                }
                .font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
        }
        .onAppear { tick += 1; actions.refreshAlerts() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in actions.refreshAlerts(); tick += 1 }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in tick += 1 }
    }

    private var allowKey: some View {
        Button("Allow", action: actions.allowAlerts).buttonStyle(PillButtonStyle(compact: true))
            .help("System Settings ▸ Notifications ▸ cl_audit")
    }

    // Privacy: what cl_audit shows (Show emails, for screen sharing and screenshots) and what it reads (Usage history)
    var emailsCard: some View {
        SCard(title: "Privacy", info: "What cl_audit shows and what it reads on this Mac.") {
            SRow(label: "Show emails", info: "Off: email addresses are left out of the dashboard's account lines, the launcher and the usage panels, written as “hidden address” in menus and sentences, and drawn as one fixed blurred stand-in in Settings (click one to see it). For screen sharing and screenshots.", first: true) {
                SSwitch(isOn: Binding(get: { !privacy.blur }, set: { privacy.setBlur(!$0) }), on: "shown", off: "hidden")
            }
            SRow(label: "Usage history", info: "The dashboard's history (when you use Claude, tokens per day, where they go), the cost estimate, the CSV export and the launcher's 7-day row. Read from the session files Claude Code keeps on this Mac: only the time, model, token counts, project folder and surface of each reply, never the messages. Off: no session file is read, and those are hidden. The limits come from Anthropic either way.") {
                SSwitch(isOn: Binding(get: { live.value.history }, set: { actions.setHistory($0) }), on: "tokens, cost, CSV", off: "limits only")
            }
            SRow(label: "Show Claude's status problems", info: "While Claude Code, claude.ai or the Claude API has an open incident on status.claude.com, a small dot sits on each profile's menu bar icon and dashboard card, with one line saying what it is (a click opens the page). cl_audit's background agent reads that public page at most every 5 minutes, for all profiles at once, with nothing about you or your accounts in the request. Off: it isn't read, and nothing shows.") {
                SSwitch(isOn: Binding(get: { statusShown }, set: { statusShown = $0; actions.setStatusShown($0) }), on: "shown", off: "hidden")
            }
        }
    }

    // Backups: where the backups of a profile's sessions go and how many are kept; each profile's Sessions card lists its own
    private static let dayChoices = [0, 7, 14, 30, 60, 90, 180, 365]

    /// The Backups steppers' values, with their units: "3 backups" ("1 backup"), "30 days" ("1 day").
    static func backupsWords(_ n: Int) -> String { n == 1 ? "1 backup" : "\(n) backups" }
    static func daysWords(_ n: Int) -> String { n == 1 ? "1 day" : "\(n) days" }
    /// Every value either Backups row can show: both displays are sized by the widest, so the keys line up.
    static var keepValues: [String] { (1...50).map(backupsWords) + dayChoices.map(daysWords) }

    var backupsCard: some View {
        let v = read.backups()
        return SCard(title: "Backups", info: "A backup is a quick copy of a profile's sessions on this Mac, made by Back up now in the profile's Sessions card (and, up to 26.11.13, by each switch that moved them). It never holds a sign-in. Here: the folder they go to, and how many are kept. Backups already made stay where they were if you change the folder.") {
            SRow(label: "Where", info: "The folder backups are made in: one folder per profile, one per backup. Clones need the same volume as the Claude window's data; another volume gets full copies, which take longer and more room.", first: true, stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(v.place).font(.system(size: v.custom ? 11.5 : 12, design: v.custom ? .monospaced : .default)).foregroundStyle(face.soft)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        Button("Change") {
                            switch actions.changePlace() {
                            case .same: break
                            case .changed: placeProblem = nil
                            case .problem(let why): placeProblem = why
                            }
                        }
                        Button("Show in Finder", action: actions.showPlace)
                        if v.custom { Button("Use default") { actions.defaultPlace(); placeProblem = nil } }
                    }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    if let placeProblem {
                        Text(placeProblem).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true)
                    }
                    // once per folder the person picked (never for cl_audit's own): what the copies hold
                    if let note = v.note {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note).font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
                            Button("Got it", action: actions.dismissNote)
                                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        }
                    }
                }
            }
            SRow(label: "Keep the last", info: "The newest backups of each profile that are always kept, however old.") {
                // both rows' displays fit the widest value of either, so their keys line up
                ValueStepper(text: Self.backupsWords(v.last), values: Self.keepValues,
                             down: { actions.setLast(max(1, v.last - 1)) }, up: { actions.setLast(min(50, v.last + 1)) })
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            SRow(label: "And any under", info: "Backups made within this many days are kept too. After Back up now, the ones past both are deleted; one an old switch that stopped half way names is never deleted. 0 keeps only the last few. Backups in compact storage (below) are never deleted on their own: cl_audit asks first.") {
                ValueStepper(text: Self.daysWords(v.days), values: Self.keepValues, down: { step(v.days, -1) }, up: { step(v.days, 1) })
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            SRowLine(text: "The last \(v.last) of each profile, and any under \(v.days) days.")
            cards.oldChats
        }
    }

    private func step(_ days: Int, _ by: Int) {
        let c = Self.dayChoices
        actions.setDays(by > 0 ? (c.first { $0 > days } ?? c.last!) : (c.last { $0 < days } ?? c.first!))
    }

    // Face: the look of this window (cl_ui's)
    var faceCard: some View {
        SCard(title: "Face") {
            VStack(alignment: .leading, spacing: 8) {
                FacePicker(chosen: Binding(get: { live.value.face }, set: { actions.setFace($0) }))
                Text("The look of this window, its settings and the dashboard. Silver is a light face: the window takes the Mac's light appearance. The Dock icons keep their own designs.")
                    .font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2).padding(.bottom, 4)
        }
    }
    // App icon: the cl_audit app's own icon, unlike the profiles' Dock icons
    var appIconCard: some View {
        SCard(title: "App icon") {
            VStack(alignment: .leading, spacing: 8) {
                cards.appIcon
                Text("The cl_audit icon in the Dock and the app switcher, so it stands apart from the profile Dock icons. While cl_audit isn't running, the Dock shows the plain Front panel.")
                    .font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2).padding(.bottom, 4)
        }
    }
    // About: which build this is, and where its changes are listed
    var aboutCard: some View {
        let v = read.about()
        return SCard(title: "About") {
            SRow(label: "Version", info: "Calendar version: the year and month of the release, then a counter within that month (26.10.1 = the second release in October 2026). The build counts every change.", first: true) {
                DisplayWindow(text: v.version, dim: "· build \(v.build)").textSelection(.enabled)
            }
            SRow(label: "Changes") {
                Button("What's new", action: actions.whatsNew).buttonStyle(PillButtonStyle(compact: true))
            }
            SRow(label: "Updates", info: "While cl_audit is open it asks GitHub about once a day whether a newer cl_audit is out, with nothing about you, your accounts or this Mac in the request. It only says so, here and in the Settings display: it never downloads or installs anything. Off: it doesn't ask, and nothing shows.") {
                SSwitch(isOn: Binding(get: { v.newer.asks }, set: { actions.setUpdates($0) }), on: "checked daily", off: "not checked")
            }
            SRow(label: "Newer version") { NewerBadge(newer: v.newer, open: actions.openRelease) }
            let items = v.removed.prefix(6).joined(separator: "\n")
            SRow(label: "Clean-up", info: "The agent tidies up on its own: at login, after every change and every 6 hours. It removes only what is provably cl_audit's: Dock icon apps no profile wants, second copies, what macOS keeps for them, saved usage of removed profiles, Dock pins of apps that are gone and old Terminal scripts. Never a Claude Code folder, a Claude window's data or a sign-in." + (items.isEmpty ? "" : "\nLast removed:\n" + items)) {
                // one line: the full words, or the short ones in a narrow column
                ViewThatFits(in: .horizontal) {
                    Text(v.cleanup).fixedSize()
                    Text(v.cleanupShort).lineLimit(1)
                }
                .font(.system(size: 12)).foregroundStyle(face.soft)
            }
            SRow(label: "Something wrong?", info: "Looks at cl_audit itself, its agent, your profiles' folders, the backups and the Dock icons, and says what is fine and what isn't. It only reads. A copy of it to send to someone leaves out addresses, ids, keys, names and folders.") {
                Button("Diagnostics…", action: actions.diagnostics).buttonStyle(PillButtonStyle(compact: true))
            }
            SRow(label: "Uninstall", info: "Removes every Dock icon app and its pin, the agent, saved usage, settings and caches, then moves cl_audit to the Trash. You choose per profile whether its Claude Code folder (signed out first) and its own Claude window's data go too; ~/.claude and the standard window are never deleted.") {
                Button(action: actions.uninstall) { Text("Uninstall cl_audit").foregroundStyle(face.danger) }
                    .buttonStyle(PillButtonStyle(compact: true))
            }
        }
    }

    var cardsCard: some View {
        let v = live.value
        return SCard(title: "Dashboard cards", info: "How the 5-hour and weekly limits look on every profile's dashboard card. Each profile's own usage panel has its design in that profile's settings.") {
            SRow(label: "Card style", first: true, stacked: true) {
                SLooks(options: PanelDesign.allCases, selection: Binding(get: { v.cardStyle }, set: { actions.setCardStyle($0) }), title: { $0.shortTitle }) { d in
                    LimitsView(limits: Self.sampleLimits, design: d, large: false)
                        .environment(\.timeGone, v.timeGone)
                        .padding(12)
                        .faceWindow(radius: 5)
                }
            }
            // only while the look draws time gone
            if v.cardStyle.drawsTimeGone {
                TimeGoneRow(options: [TimeGoneLook.mark, .bar], selection: Binding(get: { v.timeGone }, set: { actions.setTimeGone($0) }),
                            title: { $0 == .mark ? "Mark" : "Bar" })
            }
            SRow(label: "Profile icons", info: "How a profile is marked at the top of its dashboard card and in its launcher row. Monogram: its letters on its colour. Ring: the letters inside a ring of its colour. Symbol: a symbol on its colour. Dock tile: the Dock icon's own picture, with its usage. A symbol picked for one profile (its settings ▸ Profile ▸ Badge icon) shows in place of Monogram or Ring; Dock tile shows the picture for every profile. The Dock icons don't change.", stacked: true) {
                ProfileIconsChoice(style: v.profileBadgeStyle, tiles: v.profileBadgeStyle == .usageTile ? read.sampleTiles() : [],
                                   pick: actions.setProfileBadgeStyle)
            }
        }
    }

    /// Sample figures for the preview: 34 % of the 5-hour limit, 61 % of the week.
    static var sampleLimits: [Limit] {
        [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: 34, resets: Date().addingTimeInterval(3 * 3600 + 12 * 60), window: 5 * 3600),
         Limit(id: "wk", title: "Week", name: "Week", p: 61, resets: Date().addingTimeInterval(3 * 86400), window: 7 * 86400)]
    }
}

/// The newer release as a key that opens its page, or that there is none to tell of. As tall either way, in a row that is always there: one
/// coming out, or the switch above it, moves nothing.
struct NewerBadge: View {
    let newer: NewerRelease
    let open: () -> Void
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .leading) {
            if let version = newer.version {
                Button("\(version) is out", action: open).buttonStyle(PillButtonStyle(tint: face.ok, compact: true, sentence: true)).fixedSize()
                    .help("Opens its page on GitHub in your browser. cl_audit downloads and installs nothing.").transition(.opacity)
            } else {
                Text(newer.words).font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(1).id(newer.words).transition(.opacity)
            }
        }
        .frame(height: 22)
        .animation(face.animation(.standard, reduceMotion: still), value: newer)
    }
}

/// The strip's tile for the dashboard settings.
struct DashboardTile: View {
    let selected: Bool
    init(selected: Bool) { self.selected = selected }
    var body: some View {
        TileKey(selected: selected) { TileText(title: "General", sub: "cl_audit · looks · widget · Dock") }
    }
}
