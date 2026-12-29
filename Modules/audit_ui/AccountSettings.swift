// audit_ui · the pieces of a saved profile's page (Settings ▸ a profile): its name and look, its accounts and folder, its Claude window,
// Dock icon and alerts. Waiting on you, Sessions and the menu bar have cards of their own, which the app hands in. Everything it shows is
// worked out by the app (Sources/AccountSettings.swift), and every choice goes back to it.
import AddressPrivacy
import AppKit
import CLUI
import ProfileCore
import SwiftUI

/// The plain choices of a profile's page, by themselves: a change of one hands back all of them.
public struct ProfileChoices: Equatable {
    /// cl_audit works for the profile. Off, the cards about what it does for it are dimmed where they stand, their choices kept.
    public var enabled = true
    public var showFable = false, dockOpensClaude = false, longPressDetails = false, windowDot = false
    public var notify = false, notifyBack = false
    public var notifyPercent = 80, pollMinutes = 5
    public var panelDesign: PanelDesign = .segments
    public var timeGone: TimeGoneLook = .mark
    /// The Dock icon's colours by their ids (`frame` nil: none), its style and when its app runs.
    public var colour = "", frame: String?
    public var style = "", runs = ""
    public init() {}
}

/// A profile's accounts, as Settings ▸ a profile ▸ Claude Code ▸ Accounts lists them.
public struct AccountsValue {
    /// The numbers of an account, or the line that says why there are none.
    public struct Numbers {
        public var limits: [Limit] = [], credits: Credits?, creditsOld = false
        public var design: PanelDesign = .segments, timeGone: TimeGoneLook = .mark
        public var none = ""
        public init() {}
    }
    public enum TitleTone { case plain, danger, caution }
    /// The one key a sign-in needs.
    public enum Key: Equatable { case none, signIn, refresh }

    public struct InUse {
        public var title = "", tone: TitleTone = .plain, hides = false
        public var plan: String?
        /// Its lamp: its numbers read fine.
        public var lit = false
        /// Its sign-in is on another account or gone: the card's heading and sentence, and whether Sign in… can fix it.
        public var problem: (heading: String, line: String)?
        public var problemKey = false
        /// A switch waits for the Claude app: this account stays in use until it is signed in there.
        public var switching: String?
        public var numbers = Numbers()
        public var line: String?
        public var key: Key = .none
        /// Which other profiles have the account too.
        public var others: BoxNote?
        public init() {}
    }

    /// Claude Code's own account while the Claude app is still on another one.
    public struct CodeRow {
        public var address = "", plan: String?
        /// The standby account a click selects and Switch account opens; nil: none.
        public var pick: String?
        /// A switch to it waits for the Claude app.
        public var switching = false
        public var numbers = Numbers()
        public var line: String?
        /// A switch that went for another account didn't finish.
        public var unfinished: String?
        public var key: Key = .none
        /// What its switch is read again for.
        public var loadKey = ""
        public init() {}
    }

    /// The Claude app and Terminal on different accounts, by hand: both rows in one amber band.
    public struct Band {
        public var head = "", why = "", fix = "", appKey = "", terminalKey = ""
        public var terminal = "", terminalPlan: String?, numbers = Numbers()
        /// The account the Switch page opens for; nil: none.
        public var pick: String?
        public var app = "", appHides = false, appPlan: String?
        /// Terminal can be signed in to the app's account; else the line that says why not.
        public var canSignIn = false, unknown = ""
        public init() {}
    }

    public struct Standby: Identifiable, Equatable {
        public let id: String, address: String, hides: Bool, plan: String?, line: String
        public init(id: String, address: String, hides: Bool, plan: String?, line: String) {
            self.id = id; self.address = address; self.hides = hides; self.plan = plan; self.line = line
        }
    }

    /// One line of the pop-up of the account in use.
    public struct MenuItem: Identifiable, Equatable {
        public enum Kind: Equatable { case item, divider, toggle(Bool) }
        public var id: String, title: String, checked: Bool, enabled: Bool, kind: Kind
        public init(id: String, title: String = "", checked: Bool = false, enabled: Bool = true, kind: Kind = .item) {
            self.id = id; self.title = title; self.checked = checked; self.enabled = enabled; self.kind = kind
        }
    }

    /// What a sign-in again is doing, or how it ended.
    public enum SignIn { case none, waiting, waitingAgain, ended, said(BoxNote) }

    /// A folder an earlier cl_audit made for one of the accounts; `trashable`: it holds no sessions.
    public struct Leftover: Identifiable, Equatable {
        public let id: String, line: String, trashable: Bool
        public init(id: String, line: String, trashable: Bool) { self.id = id; self.line = line; self.trashable = trashable }
    }

    public struct Line {
        public let text: AttributedString, caution: Bool
        public init(_ text: AttributedString, caution: Bool = false) { self.text = text; self.caution = caution }
    }

    public var info = ""
    /// An account that moved between this profile and another one.
    public var moved: String?
    public var band: Band?
    public var inUse = InUse()
    public var code: CodeRow?
    public var standby: [Standby] = []
    /// The standby accounts' ids in the order a full limit offers them (held while one is selected).
    public var offerOrder: [String] = []
    public var menu: [MenuItem] = []
    public var signIn: SignIn = .none
    /// This profile's sign-in window is open: the other sign-in keys wait for it.
    public var signingIn = false
    public var signInHelp = ""
    /// The account is also what the usual Claude app uses, while the profile opens its own window.
    public var usualApp: String?
    public var leftovers: [Leftover] = [], leftoversKey = ""
    public var line: Line?
    public init() {}
}

public struct AccountSettingsValue {
    /// A style of the Dock icon, drawn at the profile's numbers.
    public struct IconTile {
        public let option: LookOption, image: NSImage
        public init(option: LookOption, image: NSImage) { self.option = option; self.image = image }
    }
    public struct Picture {
        public let title: String, image: NSImage
        public init(title: String, image: NSImage) { self.title = title; self.image = image }
    }
    public struct Dock {
        public var on = false
        /// Another profile's change of the Dock is under way: clicks wait.
        public var waits = false
        public var clickOpensWindow = false, openClaudeInfo = "", openClaudeWords = ""
        public var peek = "", peeks: [String] = []
        public var sample: [Limit] = [], sampleCredits: Credits?
        public var styles: [IconTile] = [], drawsTimeGone = false
        public var colours: [ColourOption] = []
        public var runs: [ChoiceOption] = [], runsInfo = ""
        public var preview: [Picture] = []
        public init() {}
    }
    public struct Window {
        public var on = false, usual = false, waits = false
        public var info = "", opens = ""
        /// It could be the one Claude opens directly.
        public var offersDefault = false
        public init() {}
    }
    /// A Claude Code folder of the Folder pop-up: another profile's, this one's, or free.
    public struct Folder: Identifiable, Equatable {
        public enum Kind: Equatable { case taken, current, free }
        public var id: String { path }
        public let path: String, title: String, kind: Kind
        public init(path: String, title: String, kind: Kind) { self.path = path; self.title = title; self.kind = kind }
    }

    public var name = "", label = ""
    /// The name, or "this profile".
    public var shownName = ""
    public var choices = ProfileChoices()
    /// Its colour inside cl_audit, and the ones to pick from.
    public var accent = "", accents: [ColourOption] = []
    /// The symbol picked for its badge (nil: Auto), the badge as it shows (nil: no preview), and the Dock icon's picture, shown in
    /// its place with Profile icons ▸ Dock tile.
    public var badgeSymbol: String? = nil, badgePreview: IdentityBadgeSpec? = nil, badgeTile: NSImage? = nil
    public var accounts = AccountsValue()
    /// The view id a sign-in's way back scrolls to (the Accounts card), and a link's (the split's band).
    public var accountsID = "", bandID = ""
    public var folder = ""
    /// The folders some items are linked from, and those items; nil: the default folder, which shares from none.
    public var sharedFrom: [String]?, sharedItems: [String] = []
    public var dock = Dock()
    public var window = Window()
    public init() {}
}

public struct AccountSettingsActions {
    /// Saves a name or label; why it can't, or nil. `dropEdit`: the edit was put back.
    public var rename: (String) -> String? = { _ in nil }, relabel: (String) -> String? = { _ in nil }, dropEdit: () -> Void = {}
    public var choose: (_ now: ProfileChoices, _ was: ProfileChoices) -> Void = { _, _ in }
    public var pickAccent: (String) -> Void = { _ in }
    public var pickBadgeSymbol: (String?) -> Void = { _ in }
    public var remove: () -> Void = {}
    public var useFolder: (String) -> Void = { _ in }, chooseFolder: () -> Void = {}
    // accounts
    public var putNoteAway: () -> Void = {}
    public var menu: (_ item: String) -> Void = { _ in }
    /// Signs in to the account in use, or to Claude Code's own.
    public var signIn: () -> Void = {}, signInCode: () -> Void = {}, refresh: () -> Void = {}
    public var cancelSignIn: () -> Void = {}, cancelSignInAgain: () -> Void = {}
    public var signInAnother: () -> Void = {}
    /// Opens the Switch page for a standby account; asks, then takes it off the profile (whether it did).
    public var switchTo: (_ standby: String) -> Void = { _ in }, forget: (_ standby: String) -> Bool = { _ in false }
    /// Reads Claude Code's own newest switch again.
    public var loadSwitch: () async -> Void = {}
    public var showDefaultProfile: () -> Void = {}
    public var keepLeftover: (String) -> Void = { _ in }, trashLeftover: (String) -> Void = { _ in }, revealLeftover: (String) -> Void = { _ in }
    public var recountLeftovers: () -> Void = {}, refreshLeftovers: () -> Void = {}
    // the Dock icon and the window
    public var setInDock: (Bool) -> Void = { _ in }, dockProgress: (_ on: Bool, _ since: Date) -> SwitchProgress = { _, _ in .done }
    public var peekDown: () -> Void = {}, peekUp: () -> Void = {}
    public var setWindow: (Bool) -> Void = { _ in }
    public init() {}
}

/// What the page holds that has a value of its own.
public struct AccountSettingsParts {
    let waiting: () -> WaitingCard
    let sessions: () -> SessionsCard
    let menuBar: () -> MenuBarCard
    let claudeMissing: () -> ClaudeMissingLine
    /// A switch of the profile under way, and how its sign-in again ended.
    let strip: () -> SwitchStripLine
    let ended: () -> AgainEndedLine
    let billing: () -> AccountBilling
    /// The folders to pick from, and what runs of the Dock icon now: looked at when they show.
    let folders: () -> [AccountSettingsValue.Folder]
    let runsWords: () -> String

    public init(waiting: @escaping () -> WaitingCard, sessions: @escaping () -> SessionsCard, menuBar: @escaping () -> MenuBarCard,
                claudeMissing: @escaping () -> ClaudeMissingLine, strip: @escaping () -> SwitchStripLine, ended: @escaping () -> AgainEndedLine,
                billing: @escaping () -> AccountBilling, folders: @escaping () -> [AccountSettingsValue.Folder], runsWords: @escaping () -> String) {
        self.waiting = waiting; self.sessions = sessions; self.menuBar = menuBar; self.claudeMissing = claudeMissing; self.strip = strip; self.ended = ended
        self.billing = billing; self.folders = folders; self.runsWords = runsWords
    }
}

/// The standby selection in Settings ▸ Accounts: what a click does to it. A standby row's click selects it, or deselects
/// it when it is the one selected; a click on the in-use box clears it, and does nothing while nothing is selected.
enum StandbyPick {
    static let clearName = "Clear selection"
    static let clearHelp = "Click to clear the selection"

    /// The selection after a click on the standby row `row`.
    static func afterRowClick(_ picked: String?, row: String) -> String? { picked == row ? nil : row }

    /// Whether the in-use box takes a click: only while a standby is selected (the click then clears it).
    static func inUseTakesClick(_ picked: String?) -> Bool { picked != nil }

    /// The in-use box's click (the normal one, and both split boxes): `clear` while a standby is selected, else none.
    static func inUseTap(_ picked: String?, clear: @escaping () -> Void) -> (() -> Void)? { inUseTakesClick(picked) ? clear : nil }
}

public struct AccountSettings: View {
    @ObservedObject var live: LiveValue<AccountSettingsValue>
    let actions: AccountSettingsActions
    let parts: AccountSettingsParts
    let privacy: AddressPrivacy
    let width: CGFloat
    let picked: String?

    /// `picked`: a standby account selected from the start (renders only).
    public init(live: LiveValue<AccountSettingsValue>, actions: AccountSettingsActions, parts: AccountSettingsParts, privacy: AddressPrivacy, width: CGFloat,
                picked: String? = nil) {
        self.live = live; self.actions = actions; self.parts = parts; self.privacy = privacy; self.width = width; self.picked = picked
    }

    public var body: some View { page }

    /// The page as it is now (the checks read its boxes).
    var page: AccountSettingsPage { AccountSettingsPage(v: live.value, actions: actions, parts: parts, privacy: privacy, width: width, picked: picked) }
}

struct AccountSettingsPage: View {
    let v: AccountSettingsValue
    let actions: AccountSettingsActions
    let parts: AccountSettingsParts
    let privacy: AddressPrivacy
    let width: CGFloat
    /// The standby account clicked in Accounts: its row lights and its Switch account key opens the Switch page.
    @State private var picked: String?
    @State private var heldOrder: [String] = []
    @Environment(\.face) private var face

    init(v: AccountSettingsValue, actions: AccountSettingsActions, parts: AccountSettingsParts, privacy: AddressPrivacy, width: CGFloat, picked: String?) {
        self.v = v; self.actions = actions; self.parts = parts; self.privacy = privacy; self.width = width
        _picked = State(initialValue: picked)
    }

    /// Layout A: each part is one card, its switch first, one title per card. Left: Profile, Claude Code, Claude window,
    /// Waiting on you, Alerts, Sessions (its backups); middle: the Dock icon (when it runs, a click, the usage panel, its look, a preview); right: the menu bar
    /// icon. A part that's off folds its card to the switch row. Two columns: the left cards with the menu bar under
    /// them, the Dock icon beside; one column: everything in that order. What the profile is doing now is in the main
    /// display at the top.
    var body: some View {
        // the left column: Profile, Claude Code, Claude window, Waiting on you, Alerts, then Sessions (operator, 2026-11-15)
        // Waiting on you right after Claude window, its own card and shown with the window off too: it watches every
        // Claude Code session on the profile's folder, Terminal's included (operator, 2026-12-02)
        // (a disabled profile: the cards about what cl_audit does for it rest in their places, codeCard its Accounts alone; the Profile
        // card with its switch, the folder and the sessions with their backups stay in use)
        let off = !v.choices.enabled
        let window = AnyView(windowCard.resting(off)), waiting = AnyView(parts.waiting().resting(off)), alerts = AnyView(updatesCard.resting(off))
        let dock = AnyView(dockIconCard.resting(off)), menuBar = AnyView(parts.menuBar().resting(off))
        let left = [AnyView(accountCard), AnyView(codeCard), window, waiting, alerts, AnyView(parts.sessions())]
        return SettingsColumns(width: width, groups: [left, [dock], [menuBar]], two: [left + [menuBar], [dock]])
    }

    private func bind<T>(_ key: WritableKeyPath<ProfileChoices, T>) -> Binding<T> {
        Binding(get: { v.choices[keyPath: key] }, set: { choose(key, $0) })
    }
    private func choose<T>(_ key: WritableKeyPath<ProfileChoices, T>, _ value: T) {
        var c = v.choices
        c[keyPath: key] = value
        actions.choose(c, v.choices)
    }

    // MARK: Profile

    var accountCard: some View {
        SCard(title: "Profile", info: "Who this profile is in cl_audit: its name, the label on its icons, its colour, whether Fable's own weekly limit shows, and whether cl_audit works for it at all.") {
            SRow(label: "Name", info: "What cl_audit calls this profile; its Dock icon app is “cl_audit \(v.name.isEmpty ? "…" : v.name)”. Saved when you press Return or click elsewhere (Esc puts it back); saving restarts that Dock icon.", first: true) {
                SField(placeholder: "name", text: .constant(v.name), width: nil,
                       commit: actions.rename, cancel: actions.dropEdit)
            }
            SRow(label: "Icon label", info: "Up to 6 letters printed on this profile's Dock icon, like MAIN or WORK, so you can tell the icons apart. Saved when you press Return or click elsewhere (Esc puts it back).") {
                SField(placeholder: "LABEL", text: .constant(v.label), width: nil, mono: true,
                       transform: { String($0.uppercased().filter { !$0.isWhitespace }.prefix(6)) },
                       commit: actions.relabel, cancel: actions.dropEdit)
            }
            // the ten swatches stay one row, as on New profile: in a narrower column the row stacks
            InSettingsColumn { columnWidth in
                SRow(label: "Colour", info: "This profile's colour inside cl_audit: the dot by its name on the dashboard and in the launcher, its Show key, its share of the history charts and the dot on its usage panel. The Dock icon's own colour is under Icon.", stacked: columnWidth < NewAccountView.swatchesInline) {
                    SwatchRow(options: v.accents, selected: v.accent) { if let c = $0 { actions.pickAccent(c) } }
                }
            }
            SRow(label: "Badge icon", info: "The symbol on this profile's badge, on its dashboard card and in the launcher. Auto: as General ▸ Dashboard cards ▸ Profile icons says. A symbol picked here takes the place of Monogram or Ring too; with Dock tile the Dock icon's picture shows instead. The Dock icon itself doesn't change.", stacked: true) {
                HStack(alignment: .top, spacing: 10) {
                    if let badge = v.badgePreview { BadgeSlot(spec: badge, tile: v.badgeTile) }
                    BadgeSymbolPicker(selected: v.badgeSymbol, pick: actions.pickBadgeSymbol)
                        .padding(.top, 3)                                // (its first line level with the preview's middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 4)
            }
            SRow(label: "Fable's limit", info: "Fable's own weekly limit (Max and Ultra plans, premium Team and Enterprise seats): shown on this profile's dashboard card, usage panels, Dock and menu bar menus and the widget, with its alerts. Off: left out everywhere; it still counts in Anthropic's limits.") {
                SSwitch(isOn: bind(\.showFable), on: "shown and alerted", off: "left out")
            }
            SRow(label: "Enabled", info: "On: cl_audit reads this profile's usage and shows it. Off: it isn't read, refreshed or alerted about, its Dock and menu bar icons go, and the dashboard, the launcher, the capacity totals, the usage history and the widget leave it out; only Settings still lists it. Nothing is deleted: its folder, sign-in, history, backups and settings stay, and turning it on brings everything back as it was. Claude itself and your other programs (cl_quick) don't change.") {
                SSwitch(isOn: bind(\.enabled), on: "active in cl_audit", off: "disabled", onShort: "active")      // (short in a narrow column)
            }
            Button("Remove profile") { actions.remove() }
                .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(face.danger)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .overlay(alignment: .top) { EngravedRule() }
        }
    }

    // MARK: Claude Code: its accounts, then its folder

    /// Claude Code, like New profile's card: Account first (the account Claude Code in the folder is signed in to, and
    /// everything about it), then the Folder it lives in, then what that folder shares from another one. Rows stack
    /// (label above, the control the card's full width) when the card is narrow, so accounts and paths show whole.
    var codeCard: some View {
        InSettingsColumn { columnWidth in codeCard(stacked: columnWidth < SRow<EmptyView>.stackBelow) }
    }

    /// Claude Code's card in two sections: ACCOUNTS (the accounts this profile has; in the split by hand the amber band
    /// from the card's top edge, the header inside it) and FOLDER (the Claude Code folder, with Share from and Shared).
    /// Each section header's hairline is its one line: no separator right under it.
    private func codeCard(stacked: Bool) -> some View {
        VStack(spacing: SettingsColumns.spacing) {
          SCard(title: "Accounts", info: v.accounts.info,
                // the split by hand: the amber band from the card's top edge, the ACCOUNTS header inside it
                top: v.accounts.band.map { AnyView(splitBandRows($0)) }) {
            accountRows(v.accounts)
          }
          .resting(!v.choices.enabled)
          .id(v.accountsID)                      // where a sign-in's way back lands
          // FOLDER, a card of its own: its header's hairline is the one line, so its first row has no separator of its own
          SCard(title: "Folder", info: "The Claude Code folder for this profile, like ~/.claude: its sign-in, settings and history live there. One profile per folder; folders are used where they are (Claude Code names a folder's Keychain sign-in after its path). Its Claude window comes with it: the usual Claude app for the profile using ~/.claude, its own Claude window (own sign-in, chats and settings) for any other.") {
            SRow(label: "Folder", first: true, stacked: stacked) {
                // the folder key beside the pop-up while the whole path fits; in a narrow column the pop-up alone (its
                // menu has "Choose another folder…" too)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        folderMenu
                        Button { actions.chooseFolder() } label: { Image(systemName: "folder").font(.system(size: 10.5)) }
                            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).help("Choose another folder…")
                            .fixedSize()                              // the key stays at the row's end
                    }
                    folderMenu
                }
            }
            shareRows(stacked: stacked)
          }
        }
    }

    /// The Folder pop-up, worded like New profile's: each folder with who is signed in there, the one in use ticked,
    /// other profiles' dimmed with their name, then "Choose another folder…".
    private var folderMenu: some View {
        Menu {
            ForEach(parts.folders()) { f in
                switch f.kind {
                case .taken: Button(f.title) {}.disabled(true)
                case .current: Toggle(f.title, isOn: .constant(true))         // the menu's own tick
                case .free: Button(f.title) { actions.useFolder(f.path) }
                }
            }
            Divider()
            Button("Choose another folder…") { actions.chooseFolder() }
        } label: { MenuWell(text: v.folder.isEmpty ? "Choose…" : v.folder, mono: true, fill: true) }
        .faceMenuFill()
        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }

    /// Share from and Shared, as New profile shows them for a new folder, here read from the folder as it is: which
    /// items are links into another Claude Code folder. Only for a folder that shares from another (not ~/.claude, the
    /// usual source). Read only in this release: cl_audit can't tell its own links from ones made by hand, and it
    /// never deletes or moves anything in a Claude Code folder, so the line under them says how to change them.
    @ViewBuilder private func shareRows(stacked: Bool) -> some View {
        if let sources = v.sharedFrom {
            SRow(label: "Share from", info: "The Claude Code folder this profile's folder links some items from (instructions, agents, skills, commands, memory & history), so edits there show up here too. Sign-in, plugins and usage stay separate.", stacked: stacked) {
                Text(sources.isEmpty ? "nothing: every item is its own" : sources.joined(separator: ", "))
                    .font(sources.isEmpty ? .system(size: 12) : .system(size: 11.5, design: .monospaced))
                    .foregroundStyle(sources.isEmpty ? face.muted : face.soft)
                    .fixedSize(horizontal: false, vertical: true)       // wraps (a long path, a list of folders), never cut
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            if !v.sharedItems.isEmpty {
                SRow(label: "Shared", info: "The items that are links into the folder above; the rest are this folder's own. cl_audit makes these links when it creates a folder (New profile) and doesn't change them afterwards.", stacked: stacked) {
                    Text(v.sharedItems.joined(separator: ", "))
                        .font(.system(size: 12)).foregroundStyle(face.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
                }
            }
            if !sources.isEmpty {
                rowLine("To change them, add or remove the links in \(v.folder) in Finder.")
            }
        }
    }

    // Dock icon: when it runs (the agent starts and quits it, whether or not cl_audit is open) and what a click on it
    // does. One card for everything about the Dock icon but its look (Icon, below it).
    var dockIconCard: some View {
        let name = v.shownName, d = v.dock
        return SCard(title: "Dock icon", info: "Everything about \(name)'s Dock icon: whether it's there, when it runs, what a click on it does, its usage panel and its look. The cl_audit agent starts and quits it, whether or not cl_audit is open; starting or quitting it never stops the usage, which cl_audit reads for every profile, always. Press and hold, a double-click or ⌥-click opens the large panel.") {
            SRow(label: "Usage in the Dock", info: "On: a Dock icon shows \(name)'s usage; click it for details. Off: no Dock icon: it quits, is unpinned and its app is removed; the usage still shows on the dashboard, in the launcher and in alerts, and turning it back on brings the icon back to its place, with the same look and click settings. Changing it restarts the Dock once.", first: true) {
                // pulses until the Dock really has the icon or hasn't (dockProgress); another profile's change under
                // way: clicks wait, but the key isn't dimmed
                SSwitch(isOn: Binding(get: { d.on }, set: { actions.setInDock($0) }),
                        on: "shows the usage", off: "no Dock icon",
                        progress: actions.dockProgress)
                    .allowsHitTesting(!d.waits)
            }
            if d.on {
                // when the Dock icon's own app runs, then the rows in a click's order: how long the usage shows, whether
                // Claude opens after it; Press and hold, the other gesture, last
                runsRows()
                let opens = d.clickOpensWindow                  // none (Claude at once) is a step only then
                SRow(label: "Usage shows for", info: "How long the usage panel stays up after a click" + (opens ? ", before the Claude window opens. None: the Claude window at once, with no usage first." : ".")) {
                    ValueStepper(text: d.peek, values: d.peeks, down: actions.peekDown, up: actions.peekUp)
                }
                // only with a Claude window set up and on: nothing about the window shows otherwise
                if v.window.on {
                    SRow(label: "Open Claude", info: d.openClaudeInfo) {
                        SSwitch(isOn: bind(\.dockOpensClaude), on: d.openClaudeWords, off: "usage only")
                    }
                }
                SRow(label: "Press and hold", info: "Press and hold the icon for its details panel and a short menu. Double-click or ⌥-click also opens the panel; right-click shows the full menu.") {
                    SSwitch(isOn: bind(\.longPressDetails), on: "details and menu", off: "off")
                }
                SRow(label: "Usage panel", info: "How the usage panel looks when you click or press and hold this Dock icon. The dashboard's cards have one style for all profiles, in General.", stacked: true) {
                    // a large thing: Card style's control, with the panel's limits as Card style shows them (this
                    // profile's numbers once read)
                    SLooks(options: PanelDesign.allCases, selection: bind(\.panelDesign), title: { $0.shortTitle }) { d in
                        CardLimits(limits: v.dock.sample, design: d, credits: v.dock.sampleCredits, look: nil)
                            .padding(12)
                            .faceWindow(radius: 5)
                    }
                }
                SRow(label: "Icon", info: "How \(name)'s Dock icon draws the usage: numbers, rings, the panels' looks, or tiles in the level colours.", stacked: true) {
                    TileGrid(tiles: d.styles.map { st in
                        .init(id: st.option.id, title: st.option.title, help: st.option.help,
                              picture: AnyView(Image(nsImage: st.image).resizable().frame(width: 34, height: 34)))
                    }, selected: v.choices.style, minWidth: 70) { st in withAnimation(.easeOut(duration: 0.12)) { choose(\.style, st) } }
                }
                // right under the icon picker, only while the icon draws time gone (Pace bars)
                if d.drawsTimeGone {
                    TimeGoneRow(options: [TimeGoneLook.mark, .bar], selection: bind(\.timeGone)) { $0 == .mark ? "Mark" : "Bar" }
                }
                SRow(label: "Colour", info: "The colour of this profile's Dock icon: its label and tiles. By usage (the last swatch): it follows the 5-hour level, green to crimson. The profile's colour inside cl_audit is under Profile.") {
                    SwatchRow(options: d.colours, selected: v.choices.colour) { if let c = $0 { choose(\.colour, c) } }
                }
                SRow(label: "Frame", info: "A thin ring in this colour round the Dock icon, to spot it quickly among the others. The crossed circle: no ring.") {
                    SwatchRow(options: d.colours, selected: v.choices.frame, none: "No frame") { choose(\.frame, $0) }
                }
                if v.window.on {
                    SRow(label: "Claude open dot", info: "An orange dot at the Dock icon's top-left corner while this profile's Claude window is open.") {
                        SSwitch(isOn: bind(\.windowDot), on: "while its window is open", off: "none", onShort: "window open")
                    }
                }
                PreviewStrip(caption: "not running, then as the limit fills up", items: d.preview.map { p in
                    PreviewStrip.Item(title: p.title, picture: AnyView(Image(nsImage: p.image).resizable().frame(width: 38, height: 38)))
                })
            }
        }
    }

    /// Dock app runs and the grey line under it: what runs now. While the Dock draws the icon (its tile's heartbeat is fresh)
    /// no app needs to run, whatever the choice; otherwise the choice applies, in its own words. Read again every 15 s, so
    /// the line follows the heartbeat.
    private func runsRows() -> some View {
        VStack(spacing: 0) {
            SRow(label: "Dock app runs", info: v.dock.runsInfo) {
                FlowMenu(text: v.dock.runs.first { $0.id == v.choices.runs }?.title ?? "") {
                    Picker("", selection: bind(\.runs)) { ForEach(v.dock.runs) { Text($0.title).tag($0.id) } }
                        .pickerStyle(.inline).labelsHidden()
                }
            }
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                SRowLine(text: parts.runsWords())
            }
        }
    }

    // Claude window: its switch first, then whether it goes with the Dock icon and what may open it (the agent runs
    // this, whether or not cl_audit is open). Off, the card folds to the switch row.
    var windowCard: some View {
        SCard(title: "Claude window", info: "\(v.shownName)'s Claude window: the usual Claude app, or its own (own sign-in, chats and settings). Whether a Dock click opens it, and whether it opens and quits with the Dock icon, is the Dock icon card's Open Claude.") {
            SRow(label: "Claude window", info: v.window.info, first: true) {
                SSwitch(isOn: Binding(get: { v.window.on }, set: { actions.setWindow($0) }),
                        on: v.window.usual ? "the usual Claude app" : "its own window", off: "none",
                        onShort: v.window.usual ? "the usual app" : nil)
                    .allowsHitTesting(!v.window.waits)      // waits for a Dock change, without dimming
            }
            if v.window.on { SRowLine(text: v.window.opens) }
            if v.window.offersDefault {
                let key = Button("Default profile", action: actions.showDefaultProfile).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Make the default profile")
                let why = Text("Then Claude opens with these sessions.").font(.system(size: 10.5)).foregroundStyle(face.muted)
                // one line when it fits, else the words under the key (never cut off)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { key; why.lineLimit(1).fixedSize() }
                    VStack(alignment: .leading, spacing: 4) { key; why.fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3)
            }
        }
    }

    // Alerts: how often the usage is read and when a notification comes
    var updatesCard: some View {
        SCard(title: "Alerts", info: "How often this profile's usage is read, and its Mac notifications: for the 5-hour, weekly and Fable limits, and for usage credits when they start and run out.") {
            SRow(label: "Refresh every", info: "How often cl_audit asks Anthropic for this profile's usage, with or without its Dock icon. Shorter is fresher; each check is one small request.", first: true) {
                FlowMenu(text: "\(v.choices.pollMinutes) min") {
                    Picker("", selection: bind(\.pollMinutes)) { ForEach([2, 5, 10, 15], id: \.self) { Text("\($0) min").tag($0) } }
                        .pickerStyle(.inline).labelsHidden()
                }
            }
            SRow(label: "Notify at", info: "A Mac notification when this profile's 5-hour, weekly or Fable limit reaches this level, when one is full (with when it's back), and when the profile starts spending usage credits or runs out of them. Off: no notifications.") {
                HStack(spacing: 8) {
                    SSwitch(isOn: bind(\.notify), on: "", off: "off")        // on: the level beside it says the rest
                    if v.choices.notify {
                        ValueStepper(text: "\(v.choices.notifyPercent)%", values: stride(from: 50, through: 100, by: 5).map { "\($0)%" },
                                     down: { choose(\.notifyPercent, max(50, v.choices.notifyPercent - 5)) },
                                     up: { choose(\.notifyPercent, min(100, v.choices.notifyPercent + 5)) })
                    }
                }
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            SRow(label: "Notify when back", info: "One Mac notification when this profile's full 5-hour or weekly limit resets, so you know it works again (\"Claude \(v.name.isEmpty ? "…" : v.name) is back\"). Only for a limit that was full; while the other limit is still full, it waits for that one.") {
                SSwitch(isOn: bind(\.notifyBack), on: "when a limit resets", off: "off")
            }
        }
    }

    // MARK: Accounts: the one in use, the standby ones found on this Mac

    /// Account: one row for everything about this folder's sign-in, first in the card (as on New profile). Its value is
    /// the pop-up, drawn like the Folder one; only when something needs a choice, the keys for it sit under the pop-up
    /// in the same row (wrapping in a narrow column), with one grey line under the row. Renew sign-in is a pop-up item.
    @ViewBuilder func accountRows(_ a: AccountsValue) -> some View {
        // the accounts: the boxes take the card's width, under the card's own ACCOUNTS header (no label of their own)
            VStack(alignment: .leading, spacing: 8) {
                parts.claudeMissing()          // every sign-in key below needs Claude Code: say so when it isn't there
                // a switch of this profile running, or refused before anything: one line, the Switch page's strip words
                parts.strip()
                if let n = a.moved { movedRow(n) }
                // the split by hand: Terminal's account and the Claude app's are in the amber band at the card's top (codeCard)
                if a.band == nil {
                    inUseBox(a)
                        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.top] }
                    // Claude Code's account while the Claude app is still on another (right after a switch): its own row
                    if let code = a.code { codeBox(code) }
                }
                // the account's billing (renewal or end, price, the billing and capacity switches): the same fields as Settings ▸ General ▸ Billing
                parts.billing()
                // the others, the one a full limit offers first on top (held still while one is selected); click one to
                // select it, again to deselect
                ForEach(standbyOrder(a)) { s in standbyBox(s) }
                if !a.standby.isEmpty, picked == nil {
                    Text("Click a standby account to select it, then Switch account.")
                        .font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                }
                addAccountRow(a)
                usualAppNote(a)
                leftoverRows(a)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        // one grey line, worded like New profile's and short enough for one line in a 460 pt column
        if let l = a.line {
            Text(l.text).font(.system(size: 10.5)).foregroundStyle(l.caution ? face.caution : face.muted)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 2)
        }
        // (the account in use being another profile's too is said in its IN USE box: AccountsValue.InUse.shared)
        // the Claude app on another account than Claude Code: the in-use box shows the app's account and says whose the
        // numbers are ("Usage: Claude Code on b…"), no red, nothing to choose
    }

    /// The account in use: its address as the pop-up it always was (the account Claude Code in the folder is signed in
    /// to, ticked; logging back in to the profile's own; Renew sign-in), its plan, IN USE, its limits as bars, and the one
    /// key a problem needs.
    func inUseBox(_ a: AccountsValue) -> some View {
        let u = a.inUse, red = u.problem != nil
        let (tint, icon): (Color?, String?) = u.tone == .danger ? (face.danger, "exclamationmark.triangle.fill")
            : u.tone == .caution ? (face.caution, "clock.badge.exclamationmark") : (nil, nil)
        return AccountBox(lamp: u.lit ? FaceTheme.ledOn : nil, badge: "In use", badgeTone: red ? .warn : u.lit ? .ok : .warn,
                          detail: u.plan ?? "", inUse: true,
                          rest: picked != nil && !red, alert: red,
                          // while a standby is selected, a click anywhere on it (not its address pop-up or keys) clears
                          // the selection, as a second click on the selected row does; with nothing selected, nothing
                          tap: StandbyPick.inUseTap(picked) { clearPick() },
                          tapHelp: StandbyPick.clearHelp, tapName: StandbyPick.clearName) {
            loginPopUp(a.menu, u.title, hides: u.hides, tint: tint, icon: icon)
        } content: {
            if let problem = u.problem {
                // the sign-in is on another account or gone: the card's heading and sentence, and the reddish Sign in…
                VStack(alignment: .leading, spacing: 3) {
                    Text(problem.heading).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.danger)
                    BoxNote(text: problem.line, size: 12, tone: .danger).fixedSize(horizontal: false, vertical: true)
                }
                // the value's key, as the card's (none in the split with the app's account known by its id only: the line
                // says what to do)
                if u.problemKey { signInKey(a, actions.signIn) }
            } else if let to = u.switching {
                // a switch waits for the Claude app: this account stays in use until then (Claude Code's row is lit below)
                BoxNote(text: "In use until the switch to \(to) finishes.", size: 11.5)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // signed out or expired: that one line, in the box only, with Log in… (never "no numbers yet")
                numbers(u.numbers)
                // signed out or expired: that line alone says it (no "Claude Code's account shows" beside it)
                if let n = u.line { BoxNote(text: n, size: 10.5).fixedSize(horizontal: false, vertical: true) }
            }
            if !red { key(u.key, a, actions.signIn) }
            signInAgainLine(a)
            // another profile has this account too (shared seats): a fact, the box's last line in the info cyan, the way a
            // standby box ends with "Last used on …"; nothing under the list
            if let others = u.others { others.fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// The in-use account's address as the pop-up it always was (the account Claude Code in the folder is signed in to,
    /// ticked; logging back in to the profile's own; Renew sign-in): the in-use box's title, and the Claude app's row's in
    /// the split's band.
    /// While the title is a hidden address it is clickable (a click shows it) and only the ⌃⌄ open the pop-up (AddressPopUp);
    /// otherwise the whole title opens it.
    private func loginPopUp(_ items: [AccountsValue.MenuItem], _ shown: String, hides: Bool, tint: Color? = nil, icon: String? = nil) -> some View {
        AddressPopUp(privacy: privacy, hides: hides,
                     head: { AccountBoxTitle(text: shown, tint: tint, icon: icon, arrows: false, privacy: privacy) },
                     whole: { AccountBoxTitle(text: shown, tint: tint, icon: icon, clickable: false, privacy: privacy) }) {
            ForEach(items) { it in
                switch it.kind {
                case .divider: Divider()
                case .toggle(let on):
                    Toggle(it.title, isOn: Binding(get: { on }, set: { _ in actions.menu(it.id) })).disabled(!it.enabled)
                case .item:
                    if it.checked { Toggle(it.title, isOn: .constant(true)) }      // drawn with the menu's own tick
                    else { Button(it.title) { actions.menu(it.id) }.disabled(!it.enabled) }
                }
            }
        }
    }

    // MARK: the split by hand (the Claude app and Terminal on different accounts): both rows in one amber band

    /// The band: the amber headline and the two lines under it once, then Terminal's account, then the Claude app's. At the very
    /// top of the Claude Code panel (SCard's `top`: the fill from the panel's top edge, inside its rounded corners, edge to
    /// edge), no bar on its left; the boxes inside stay the normal dark. A link to the profile's Settings ▸ Accounts lands
    /// here (bandID). Each account has the key for the sign-in it is missing.
    private func splitBandRows(_ b: AccountsValue.Band) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(b.head).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(SplitAmber.headline(face))
                Text(b.why).font(.system(size: 11.5)).foregroundStyle(SplitAmber.sub(face))
                Text(b.fix).font(.system(size: 11.5)).foregroundStyle(SplitAmber.sub(face))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 2)
            splitTerminalBox(b)
            splitAppBox(b)
        }
        .id(v.bandID)
    }

    /// One of the band's two keys: the metal compact key with an amber dot, its label centred in the width both labels
    /// share: both labels laid in one place, hidden, under the shown one, so the two keys are one width (the wider label's,
    /// in the key's own font on every face) and still sized to their labels.
    private func splitKey(_ b: AccountsValue.Band, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(b.appKey).hidden()
                Text(b.terminalKey).hidden()
                Text(title)
            }
        }
        .buttonStyle(PillButtonStyle(tint: FaceTheme.ledAmber, compact: true)).fixedSize()
    }

    /// Terminal's account in the band: amber lamp, TERMINAL lit green and APP red, its numbers (read through Terminal's
    /// sign-in), and "Sign the Claude app in", which opens the Switch page for it (always offered; the page says what's
    /// missing). Not selectable: while a standby is selected, a click on it (not its key) clears that,
    /// as on the normal in-use box; otherwise a click does nothing.
    func splitTerminalBox(_ b: AccountsValue.Band) -> some View {
        AccountBox(lamp: FaceTheme.ledAmber, badge: "", detail: b.terminalPlan, inUse: true, split: .terminal,
                   tap: StandbyPick.inUseTap(picked) { clearPick() },
                   tapHelp: StandbyPick.clearHelp, tapName: StandbyPick.clearName) {
            AccountBoxTitle(text: b.terminal, arrows: false, privacy: privacy)          // no menu here
        } content: {
            numbers(b.numbers)
            splitKey(b, b.appKey) { if let p = b.pick { actions.switchTo(p) } }
                .disabled(b.pick == nil)
                .help("Opens the Switch page. The Claude window closes, its sessions move to Terminal's account, and you sign the app in there.")
        }
    }

    /// The Claude app's account in the band: amber lamp, TERMINAL bright red and APP lit green, no numbers (cl_audit reads
    /// only through Terminal), its address as the in-use pop-up, and "Sign Terminal in": Terminal's own sign-in with the
    /// app's address filled in; while the app's account is known by its id only, one line instead.
    func splitAppBox(_ b: AccountsValue.Band) -> some View {
        let a = v.accounts
        // while a standby is selected, a click on it (not its key or address pop-up) clears that; otherwise nothing
        return AccountBox(lamp: FaceTheme.ledAmber, badge: "", detail: b.appPlan, inUse: true, split: .app,
                          tap: StandbyPick.inUseTap(picked) { clearPick() },
                          tapHelp: StandbyPick.clearHelp, tapName: StandbyPick.clearName) {
            loginPopUp(a.menu, b.app, hides: b.appHides)
        } content: {
            if b.canSignIn {
                splitKey(b, b.terminalKey, action: actions.signIn)
                    .disabled(a.signingIn)
                    .help("Sign Terminal in to this account.")
            } else {
                // the app's account known by its id only: a sign-in can't be filled in, so one line instead of the key
                BoxNote(text: b.unknown).fixedSize(horizontal: false, vertical: true)
            }
            signInAgainLine(a)
        }
    }

    /// The one key Claude Code's sign-in needs, under the box of the account it is on: Sign in… (another address, signed
    /// out, expired), or Refresh now (the Keychain's read denied, or not readable: the sign-in is there, so a fresh read).
    @ViewBuilder private func key(_ k: AccountsValue.Key, _ a: AccountsValue, _ signIn: @escaping () -> Void) -> some View {
        switch k {
        case .none: EmptyView()
        case .signIn: signInKey(a, signIn)
        case .refresh: Button("Refresh now", action: actions.refresh).buttonStyle(PillButtonStyle(tint: nil, compact: true))
        }
    }

    /// "Sign in…" (the one key for a lost, expired or signed-out sign-in, as everywhere): Claude Code's own sign-in in
    /// Terminal on the profile's folder, watched like a switch.
    private func signInKey(_ a: AccountsValue, _ signIn: @escaping () -> Void) -> some View {
        Button("Sign in", action: signIn)
            .buttonStyle(FaceKeyStyle(tint: .red))
            .disabled(a.signingIn)
    }

    /// Sign in… on the account in use (its box's key, its pop-up's item), said here while it runs and when it ended.
    @ViewBuilder private func signInAgainLine(_ a: AccountsValue) -> some View {
        switch a.signIn {
        case .none: EmptyView()
        // this profile's sign-in window is open: its line and Cancel come first, whatever an earlier switch's line says
        case .waiting: waitingLine(cancel: actions.cancelSignIn)
        case .waitingAgain: waitingLine(cancel: actions.cancelSignInAgain)
        // ended: the account it had or the Claude app's (asked for) muted and for a while, another account amber with its
        // address, no sign-in and a failure as they were; a sign-in again moves nothing
        case .ended: parts.ended()
        // a sign-in window of Settings' own keys, in the same words and tones; a signed-in result is the one asked for: muted,
        // whoever else has the account (said once, in the IN USE box)
        case .said(let note): note.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func waitingLine(cancel: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            BoxNote(text: "Signing in: finish it in Terminal and the browser.", tone: .caution)
                .fixedSize(horizontal: false, vertical: true)       // wraps, never cut
            Spacer(minLength: 6)
            Button("Cancel", action: cancel)
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
        }
    }

    /// A standby account: its address (a pop-up with Switch to it… and Forget…), its plan, STANDBY, and when it was last
    /// in use. No limits: it is remembered signed out, so nothing reads it.
    private func standbyBox(_ s: AccountsValue.Standby) -> some View {
        // unlit; clicked, its row lights and the Switch account key takes the place of "Standby"
        let selected = picked == s.id
        return AccountBox(lamp: nil, badge: "Standby", detail: s.plan,
                          unlit: !selected, selected: selected, litBadge: "Switch account",
                          litAction: { actions.switchTo(s.id) },
                          // a click anywhere on the row selects it (again: deselects); the address pop-up, a click on a
                          // hidden address (it shows it) and the lit key are their own controls and never select or deselect
                          tap: { toggle(s.id) }, tapHelp: selected ? "Click to deselect" : "Click to select, then Switch account") {
            // hugs the address (a long one shortens with "…" rather than pushing the badge out)
            AddressPopUp(privacy: privacy, hides: s.hides,
                         head: { AccountBoxTitle(text: s.address, arrows: false, privacy: privacy) },
                         whole: { AccountBoxTitle(text: s.address, clickable: false, privacy: privacy) }) {
                Button("Switch to it…") { actions.switchTo(s.id) }
                Divider()
                Button("Forget…") { if actions.forget(s.id), picked == s.id { picked = nil } }
            }
        } content: {
            BoxNote(text: s.line).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Selects a standby account, or deselects it on a second click (the order is held still while one is selected).
    private func toggle(_ id: String) {
        let next = StandbyPick.afterRowClick(picked, row: id)
        if next == nil { clearPick(); return }
        if picked == nil { heldOrder = v.accounts.offerOrder }
        picked = next
    }

    /// Back to nothing selected (the in-use box's click, or a second click on the selected row).
    private func clearPick() { picked = nil; heldOrder = [] }

    /// Claude Code's account while the Claude app is still on another one: its address, its plan, the
    /// numbers (they are its, read through Claude Code's sign-in) and what's left to do. Unlit: the active account is the
    /// app's (the in-use box above).
    func codeBox(_ c: AccountsValue.CodeRow) -> some View {
        // a switch to it waiting for the Claude app: lit SWITCHING TO, whose key opens the Switch page (which says what's
        // left); the row itself takes no click. A split by hand: a standby account signed in to Claude Code in Terminal,
        // so it shows its numbers. Like every standby row: a click anywhere selects it (again: deselects)
        let chosen = !c.switching && c.pick.map { picked == $0 } == true
        return AccountBox(lamp: nil, badge: "Standby", detail: c.plan, unlit: !(c.switching || chosen),
                          selected: c.switching || chosen, litBadge: c.switching ? "Switching to" : "Switch account",
                          litAction: c.pick.map { p in { actions.switchTo(p) } },
                          tap: c.switching ? nil : c.pick.map { p in { toggle(p) } },
                          tapHelp: c.switching || c.pick == nil ? nil : chosen ? "Click to deselect" : "Click to select, then Switch account") {
            AccountBoxTitle(text: c.address, arrows: false, privacy: privacy)          // no menu here
        } content: {
            // its sign-in signed out or expired: that one line (A3), with its key; else the numbers (they are its)
            numbers(c.numbers)
            if let n = c.line { BoxNote(text: n, size: 10.5).fixedSize(horizontal: false, vertical: true) }
            // only a switch that didn't finish says more here (the Switch page has the rest)
            if let u = c.unfinished { BoxNote(text: u, size: 10.5, tone: .caution).fixedSize(horizontal: false, vertical: true) }
            key(c.key, v.accounts, actions.signInCode)
        }
        // the profile's newest switch, read off the main thread, again as things change
        .task(id: c.loadKey) { await actions.loadSwitch() }
    }

    /// In the order a full limit offers them; while one is selected, the order it had then, so the boxes don't move under the pointer.
    private func standbyOrder(_ a: AccountsValue) -> [AccountsValue.Standby] {
        guard picked != nil, !heldOrder.isEmpty else { return a.standby }
        let at = Dictionary(heldOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return a.standby.enumerated().sorted { (at[$0.element.id] ?? Int.max, $0.offset) < (at[$1.element.id] ?? Int.max, $1.offset) }.map(\.element)
    }

    /// The limits as the dashboard draws them, or one line why there are none yet.
    @ViewBuilder private func numbers(_ n: AccountsValue.Numbers) -> some View {
        if n.limits.contains(where: { $0.p != nil }) {
            CardLimits(limits: n.limits, design: n.design, credits: n.credits, creditsOld: n.creditsOld, look: n.timeGone)
        } else {
            BoxNote(text: n.none).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// No Add account: the accounts found on this Mac are listed by themselves. A brand-new account: Claude
    /// Code's own sign-in on the profile's folder with no address filled in; what signs in is the account in use (the one
    /// before goes on standby).
    private func addAccountRow(_ a: AccountsValue) -> some View {
        // a link, not a big key (approved sketch); one sign-in at a time on a folder
        let key = Button("+ Sign in with another account…", action: actions.signInAnother)
            .buttonStyle(.link).font(.system(size: 12)).fixedSize().disabled(a.signingIn).help(a.signInHelp)
        let found = Text("Accounts found on this Mac are listed here by themselves.").font(.system(size: 11)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { key; found }
            VStack(alignment: .leading, spacing: 5) { key; found }
        }
    }

    /// The account in use is also the one the usual Claude app is signed in to (~/.claude holds it), but this profile opens its
    /// own window: said once on the Accounts card, with the way to the default-profile offer. Gone once the offer is dismissed.
    @ViewBuilder private func usualAppNote(_ a: AccountsValue) -> some View {
        if let words = a.usualApp {
            VStack(alignment: .leading, spacing: 5) {
                Text(words).font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
                Button("Default profile", action: actions.showDefaultProfile).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Make the default profile")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
        }
    }

    /// The folders an earlier cl_audit made for this profile's accounts, each still there: Move to
    /// Trash… (asks first, says what is in it, names its Keychain item), or Show in Finder for one that holds sessions
    /// (never offered for the Trash); Keep it (cl_audit stops asking).
    @ViewBuilder private func leftoverRows(_ a: AccountsValue) -> some View {
        if !a.leftovers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Folders from before").font(.system(size: 9, weight: .semibold)).tracking(1.4).textCase(.uppercase)
                    .foregroundStyle(face.muted)
                ForEach(a.leftovers) { f in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(f.line).font(.system(size: 11.5)).foregroundStyle(face.soft)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            Button("Keep it") { actions.keepLeftover(f.id) }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize()
                                .help("Keeps the folder and stops this list asking about it")
                            if f.trashable {
                                Button("Move to Trash") { actions.trashLeftover(f.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            } else {
                                Button("Show in Finder") { actions.revealLeftover(f.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(face.text.opacity(0.05)))
                }
            }
            .padding(.top, 4)
            .onAppear(perform: actions.recountLeftovers)
            .task(id: a.leftoversKey) { actions.refreshLeftovers() }
        }
    }

    /// An account that moved between this profile and another one: the line and OK, which takes it away.
    private func movedRow(_ words: String) -> some View {
        let note = BoxNote(text: words, tone: .caution)
        let ok = Button("OK", action: actions.putNoteAway).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { note.fixedSize(); Spacer(minLength: 6); ok }      // one line when it fits; else the stacked form below
            VStack(alignment: .leading, spacing: 6) { note.fixedSize(horizontal: false, vertical: true); ok }
        }
    }

    /// One grey line under a row, the card's width.
    private func rowLine(_ s: String) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 2)
    }
}
