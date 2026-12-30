// audit_ui · a Codex or Antigravity profile's page (Settings ▸ a tool's tile): who it is, where its program keeps its
// files, its alerts and where it may show. It has the cards its program can do and no other: none of Claude's. What each
// says is the app's (Sources/ToolSettings.swift), and every choice goes back to it.
import CLUI
import SwiftUI

public struct ToolProfileSettingsValue: Equatable {
    /// The program's own card: where it reads from.
    public struct Source: Equatable {
        public enum Kind: Equatable { case codex, antigravity, unsupported }
        public struct Group: Equatable, Identifiable {
            public let id: String, title: String, shown: Bool
            public init(id: String, title: String, shown: Bool) { self.id = id; self.title = title; self.shown = shown }
        }
        public var kind: Kind
        /// The card's title, and the program's name.
        public var title = "", provider = ""
        public var folder = ""
        /// Antigravity: cl_audit may run `agy`.
        public var consent = false
        /// The `agy` that would be run; nil: none found.
        public var program: String?, programPicked = false
        public var groups: [Group] = []
        public var canRefresh = false, reading = false
        /// How the last reading went.
        public var status = "", statusWarns = false
        /// Why a folder or a program picked here was refused.
        public var problem: String?
        public init(kind: Kind) { self.kind = kind }
    }

    public struct Alerts: Equatable {
        public var pollMinutes = 5, pollChoices: [Int] = []
        public var notify = true, notifyPercent = 90, notifyBack = true
        /// Nothing is read (disabled, or not allowed yet): the card is at rest.
        public var resting = false
        public init() {}
    }

    public struct Surfaces: Equatable {
        /// What a compact place shows, for a program with more than one limit group; nil: it has one.
        public var compact: String?, compactChoices: [ChoiceOption] = []
        public var dockIcon = false
        public init() {}
    }

    public var name = "", label = "", shownName = ""
    public var accent = "", accents: [ColourOption] = []
    /// The symbol picked for its badge (nil: Auto), and the badge as it shows.
    public var badgeSymbol: String?, badge: IdentityBadgeSpec?
    public var enabled = true
    public var source: Source?
    public var alerts: Alerts?
    public var surfaces: Surfaces?
    /// The program's profiles may have a menu bar icon: the page ends with the Menu bar card.
    public var menuBar = false
    public init() {}

    /// The titles of the cards the page has, in order.
    public var cardTitles: [String] {
        [ToolProfileSettingsPage.profileTitle, source?.title, alerts.map { _ in ToolProfileSettingsPage.alertsTitle },
         surfaces.map { ToolProfileSettingsPage.surfacesTitle($0) }, menuBar ? MenuBarCard.title : nil].compactMap { $0 }
    }
}

public struct ToolProfileSettingsActions {
    /// Saves a name or label; why it can't, or nil.
    public var rename: (String) -> String? = { _ in nil }, relabel: (String) -> String? = { _ in nil }
    public var pickAccent: (String) -> Void = { _ in }
    public var pickBadgeSymbol: (String?) -> Void = { _ in }
    public var setEnabled: (Bool) -> Void = { _ in }, remove: () -> Void = {}
    public var chooseFolder: () -> Void = {}, revealFolder: () -> Void = {}
    public var setConsent: (Bool) -> Void = { _ in }
    public var chooseProgram: () -> Void = {}, autoProgram: () -> Void = {}
    public var setGroup: (_ id: String, _ shown: Bool) -> Void = { _, _ in }
    public var refresh: () -> Void = {}
    public var setPollMinutes: (Int) -> Void = { _ in }
    public var setNotify: (Bool) -> Void = { _ in }, setNotifyPercent: (Int) -> Void = { _ in }, setNotifyBack: (Bool) -> Void = { _ in }
    public var setCompact: (String) -> Void = { _ in }
    public var setDockIcon: (Bool) -> Void = { _ in }, setMenuBar: (Bool) -> Void = { _ in }
    public var setMenuBarLook: (MenuBarChoices) -> Void = { _ in }
    public init() {}
}

public struct ToolProfileSettings: View {
    @ObservedObject var live: LiveValue<ToolProfileSettingsValue>
    let actions: ToolProfileSettingsActions
    let width: CGFloat
    /// The Menu bar card as the profile is now; nil: none.
    let menuBar: () -> MenuBarCard?

    public init(live: LiveValue<ToolProfileSettingsValue>, actions: ToolProfileSettingsActions, width: CGFloat,
                menuBar: @escaping () -> MenuBarCard? = { nil }) {
        self.live = live; self.actions = actions; self.width = width; self.menuBar = menuBar
    }

    public var body: some View {
        let v = live.value
        return ToolProfileSettingsPage(v: v, actions: actions, width: width, menuBar: v.menuBar ? menuBar() : nil)
    }
}

/// The 48 pt preview of a badge: the badge itself, larger, with room for the corner marker.
struct LargeBadge: View {
    let spec: IdentityBadgeSpec
    static let side: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var hundred: CGFloat = 100

    var body: some View {
        IdentityBadgeView(spec)
            .scaleEffect(Self.side / spec.size.scaled(by: hundred / 100))
            .frame(width: Self.side, height: Self.side)
            .padding(.trailing, 10).padding(.bottom, 10)     // (the marker hangs over the corner)
    }
}

/// A folder or a program as a path, whole: it wraps rather than being cut.
struct PathText: View {
    let path: String
    var none = "Not found"
    @Environment(\.face) private var face

    var body: some View {
        Text(path.isEmpty ? none : path)
            .font(path.isEmpty ? .system(size: 12) : .system(size: 11.5, design: .monospaced))
            .foregroundStyle(path.isEmpty ? face.muted : face.soft)
            .fixedSize(horizontal: false, vertical: true)
            // (the two fonts differ by a point: a line is as tall either way, so nothing under it moves once there is a path)
            .frame(maxWidth: .infinity, minHeight: 15, alignment: .leading)
    }
}

/// A key whose title changes while it works, as wide either way.
struct SteadyTitle: View {
    let title: String, other: String

    var body: some View {
        ZStack {
            Text(other).hidden().accessibilityHidden(true)
            Text(title)
        }
    }
}

struct ToolProfileSettingsPage: View {
    let v: ToolProfileSettingsValue
    let actions: ToolProfileSettingsActions
    let width: CGFloat
    var menuBar: MenuBarCard? = nil
    @Environment(\.face) private var face

    nonisolated static let profileTitle = "Profile", alertsTitle = "Alerts"
    nonisolated static func surfacesTitle(_ s: ToolProfileSettingsValue.Surfaces) -> String { s.compact == nil ? "Surfaces" : "Compact display" }
    static let compactLabel = "Compact surfaces show"
    static let consentLabel = "Allow reading via agy"
    static let autoProgramLabel = "Find agy automatically"
    static let refreshTitle = "Refresh now", readingTitle = "Reading…"

    var body: some View {
        var first = [AnyView(profileCard)]
        if let s = v.source { first.append(AnyView(sourceCard(s))) }
        let alerts = v.alerts.map { AnyView(alertsCard($0).resting($0.resting)) }
        let surfaces = v.surfaces.map { AnyView(surfacesCard($0).resting(!v.enabled)) }
        // (last: what it unfolds when switched on is below its switch, so nothing above it moves)
        let icon = menuBar.map { card in AnyView(card.resting(!v.enabled).modifier(SmoothChange(value: card.value.on))) }
        let rest = [alerts, surfaces, icon].compactMap { $0 }
        let groups = [first] + rest.map { [$0] }
        return SettingsColumns(width: width, groups: groups, two: rest.isEmpty ? groups : [first, rest])
    }

    // MARK: Profile

    var profileCard: some View {
        SCard(title: Self.profileTitle, info: "Who this profile is in cl_audit: its name, the label on its icons, its colour and badge, and whether cl_audit works for it at all.") {
            SRow(label: "Name", info: "What cl_audit calls this profile. Saved when you press Return or click elsewhere (Esc puts it back).", first: true) {
                SField(placeholder: "name", text: .constant(v.name), width: nil, commit: actions.rename)
            }
            SRow(label: "Icon label", info: "Up to 6 letters for this profile's icons and badge. Saved when you press Return or click elsewhere (Esc puts it back).") {
                SField(placeholder: "LABEL", text: .constant(v.label), width: nil, mono: true,
                       transform: { String($0.uppercased().filter { !$0.isWhitespace }.prefix(6)) }, commit: actions.relabel)
            }
            InSettingsColumn { columnWidth in
                SRow(label: "Colour", info: "This profile's colour inside cl_audit.", stacked: columnWidth < NewAccountView.swatchesInline) {
                    SwatchRow(options: v.accents, selected: v.accent) { if let c = $0 { actions.pickAccent(c) } }
                }
            }
            SRow(label: "Badge icon", info: "The symbol on this profile's badge. Auto: as General ▸ Dashboard cards ▸ Profile icons says.", stacked: true) {
                VStack(alignment: .leading, spacing: 4) {
                    if let badge = v.badge { LargeBadge(spec: badge) }
                    TileGrid(tiles: symbolTiles, selected: v.badgeSymbol ?? "", minWidth: 66, pictureHeight: 18) { actions.pickBadgeSymbol($0.isEmpty ? nil : $0) }
                }
                .padding(.top, 4)
            }
            SRow(label: "Enabled", info: "On: cl_audit reads this profile's limits and shows it. Off: it isn't read or alerted about. Nothing is deleted: its folder and settings stay, and turning it on brings everything back as it was.") {
                SSwitch(isOn: Binding(get: { v.enabled }, set: { actions.setEnabled($0) }), on: "active in cl_audit", off: "disabled", onShort: "active")
            }
            Button("Remove profile") { actions.remove() }
                .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(face.danger)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .overlay(alignment: .top) { EngravedRule() }
        }
    }

    private var symbolTiles: [TileGrid<String>.Tile] {
        let auto = TileGrid<String>.Tile(id: "", title: BadgeSymbolPicker.autoTitle, picture: AnyView(Image(systemName: "circle.dashed").font(.system(size: 14, weight: .semibold))))
        return [auto] + IdentityBadgeSymbols.all.map { s in
            .init(id: s, title: BadgeSymbolPicker.title(s), picture: AnyView(Image(systemName: s).font(.system(size: 14, weight: .semibold))))
        }
    }

    // MARK: the program's own card

    @ViewBuilder func sourceCard(_ s: ToolProfileSettingsValue.Source) -> some View {
        switch s.kind {
        case .codex:
            SCard(title: s.title, info: "Codex writes its limits into the session logs under its folder (CODEX_HOME, ~/.codex by itself). cl_audit reads them there; nothing is started.") {
                SRow(label: "CODEX_HOME", first: true, stacked: true) { folderKeys(s) }
                SRowLine(text: "Reads session logs only; never opens auth.json.")
                SRowLine(text: "This Mac only: what Codex wrote here, not what it used elsewhere.")
                refresh(s)
            }
        case .antigravity:
            SCard(title: s.title, info: "Antigravity's limits come only from its own command, agy usage --json, run for this home. cl_audit runs it only while you allow it.") {
                SRow(label: Self.consentLabel, first: true, stacked: true) {
                    SSwitch(isOn: Binding(get: { s.consent }, set: { actions.setConsent($0) }), on: "cl_audit may run agy", off: "agy is not run")
                }
                SRow(label: "Home folder", info: "The home agy is run with.", stacked: true) { folderKeys(s) }
                SRow(label: "agy", info: "Antigravity's command. Found by itself where it installs; Choose… picks another, Auto goes back. cl_audit only looks at the file here.", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        PathText(path: s.program.map { "Found · \($0)" } ?? "")
                        HStack(spacing: 6) {
                            Button("Choose…") { actions.chooseProgram() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
                            Button("Auto") { actions.autoProgram() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(!s.programPicked)
                                .accessibilityLabel(Self.autoProgramLabel)     // (the badge's Auto is another key)
                        }
                    }
                }
                SRow(label: "Visible groups", info: "The limit groups shown and alerted about. One always stays.", stacked: true) {
                    WrapChips(items: s.groups.map { ($0.title, $0.shown) }) { actions.setGroup(s.groups[$0].id, !s.groups[$0].shown) }
                }
                SRowLine(text: "This Mac only: what agy says on this Mac.")
                refresh(s)
            }
        case .unsupported:
            SCard(title: s.title) {
                Text("This version of cl_audit can't read \(s.provider). The profile is kept as it is.")
                    .font(.system(size: 12)).foregroundStyle(face.muted)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
        }
    }

    private func folderKeys(_ s: ToolProfileSettingsValue.Source) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PathText(path: s.folder)
            HStack(spacing: 6) {
                Button("Change…") { actions.chooseFolder() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
                Button("Reveal in Finder") { actions.revealFolder() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            }
        }
    }

    /// Refresh now and how the last reading went; a refused pick is said under them, so nothing above moves.
    private func refresh(_ s: ToolProfileSettingsValue.Source) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { actions.refresh() } label: {
                SteadyTitle(title: s.reading ? Self.readingTitle : Self.refreshTitle, other: Self.refreshTitle)
            }
            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(!s.canRefresh || s.reading)
            SRowLine(text: s.status, color: s.statusWarns ? face.caution : nil)
            if let p = s.problem { SRowLine(text: p, color: face.danger).transition(.opacity) }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { EngravedRule() }
        .modifier(SmoothChange(value: s.problem))
    }

    // MARK: Alerts

    func alertsCard(_ a: ToolProfileSettingsValue.Alerts) -> some View {
        let antigravity = v.source?.kind == .antigravity
        return SCard(title: Self.alertsTitle, info: "How often this profile's limits are read, and its Mac notifications for the 5-hour and weekly limits.") {
            SRow(label: antigravity ? "Check every" : "Scan every",
                 info: antigravity ? "How often agy is asked. At least 5 minutes." : "How often Codex's session logs are read.", first: true) {
                ValueStepper(text: "\(a.pollMinutes) min", values: a.pollChoices.map { "\($0) min" },
                             down: { if let m = a.pollChoices.last(where: { $0 < a.pollMinutes }) { actions.setPollMinutes(m) } },
                             up: { if let m = a.pollChoices.first(where: { $0 > a.pollMinutes }) { actions.setPollMinutes(m) } })
            }
            SRow(label: "Alert", info: "A Mac notification when a limit reaches the level below. Off: no notifications.") {
                SSwitch(isOn: Binding(get: { a.notify }, set: { actions.setNotify($0) }), on: "notifies", off: "off")
            }
            SRow(label: "Alert at", info: "How full a limit is when you are told.") {
                ValueStepper(text: "\(a.notifyPercent)%", values: stride(from: 10, through: 100, by: 5).map { "\($0)%" },
                             down: { actions.setNotifyPercent(a.notifyPercent - 5) }, up: { actions.setNotifyPercent(a.notifyPercent + 5) })
            }
            .resting(!a.notify)
            SRow(label: "Notify when back", info: "One notification when a limit that reached the level has room again.") {
                SSwitch(isOn: Binding(get: { a.notifyBack }, set: { actions.setNotifyBack($0) }), on: "on reset", off: "off")
            }
            .resting(!a.notify)
        }
    }

    // MARK: where it may show

    func surfacesCard(_ s: ToolProfileSettingsValue.Surfaces) -> some View {
        SCard(title: Self.surfacesTitle(s), info: "Where this profile's limits may show on this Mac.") {
            if let compact = s.compact {
                SRow(label: Self.compactLabel, info: "A place with room for one 5-hour and one weekly number shows the fullest of the visible groups, or one group's own.", first: true, stacked: true) {
                    FlowMenu(text: s.compactChoices.first { $0.id == compact }?.title ?? compact) {
                        Picker("", selection: Binding(get: { compact }, set: { actions.setCompact($0) })) {
                            ForEach(s.compactChoices) { Text($0.title).tag($0.id) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                }
            }
            SRow(label: "Dock icon", info: "A Dock icon showing this profile's usage.", first: s.compact == nil) {
                SSwitch(isOn: Binding(get: { s.dockIcon }, set: { actions.setDockIcon($0) }), on: "shows the usage", off: "no Dock icon")
            }
            SRowLine(text: "Dock icon: saved for this profile; tool profiles have no Dock icons yet.")
        }
    }
}

/// A change of `value` moves smoothly to its place (at once with Reduce motion).
struct SmoothChange<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View { content.animation(face.animation(.standard, reduceMotion: still), value: value) }
}

/// Removing a tool profile: what goes is cl_audit's own record of it, never the program's folder.
public struct RemoveToolSheet: View {
    let name: String, folder: String
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    public init(name: String, folder: String, remove: @escaping () -> Void) { self.name = name; self.folder = folder; self.remove = remove }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Remove “\(name)”").font(.system(size: 15, weight: .semibold))
            Text("Removes this profile from \(mono("cl_audit")) only; your \(mono(folder)) files are untouched.")
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Remove") { remove(); dismiss() }.buttonStyle(.pill(.red, compact: true))
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func mono(_ s: String) -> Text { Text(s).font(.system(size: 11.5, design: .monospaced)) }
}
