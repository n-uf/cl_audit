// audit_ui · Settings: the Settings page of the cl_audit window. The profiles across the top; the chosen one's settings under them (or
// General, New profile, or the page of a flow). Changes are saved as you make them; what is saved, which page is open and what each
// holds is the app's (Sources/Settings.swift, SettingsModel.swift).
import AddressPrivacy
import AppKit
import CLUI
import SwiftUI

/// The page under the tile bar.
public enum SettingsDetail {
    case general(DashboardSettings)
    case defaultProfile(DefaultProfilePage)
    /// `id`: one page per pick: nothing of another pick's state carries over.
    case switching(SwitchPage, id: String?)
    case restore(RestorePage)
    case export(ExportPage)
    case importing(ImportPage)
    /// `id`: one identity per profile: switching tabs starts with fresh view state (a half-typed name, the Dock restart pulse, an open
    /// (i)), so nothing from one profile shows up, or is saved, on another.
    case profile(AccountSettings, id: String)
    /// A Codex or Antigravity profile's page, one identity per profile as `profile`'s.
    case toolProfile(ToolProfileSettings, id: String)
}

public struct SettingsPageValue: Equatable {
    /// No profile yet: only the first-run page, no tiles to pick from.
    public var firstRun = false
    public var generalChosen = false
    /// A new profile is being set up, and its page is open.
    public var hasNew = false, newChosen = false
    /// Why something wasn't saved, or what the last save did.
    public var problem: String?, message = ""
    /// A section of the page to scroll to once it is drawn (a link's).
    public var scrollTo: String?
    /// The sheets: the profile waiting for Remove to be confirmed, Uninstall, the help to install Claude Code, Diagnostics.
    public var removing: String?, uninstalls = false, installHelp = false, diagnostics = false
    /// The tool profile waiting for Remove to be confirmed.
    public var removingTool: String?
    public init() {}
}

public struct SettingsPageActions {
    public var openGeneral: () -> Void = {}, openNew: () -> Void = {}, addProfile: () -> Void = {}
    /// The section was scrolled to, or the page left before it was.
    public var scrolled: () -> Void = {}
    public var closeRemoval: () -> Void = {}, setUninstall: (Bool) -> Void = { _ in }, setInstallHelp: (Bool) -> Void = { _ in }, setDiagnostics: (Bool) -> Void = { _ in }
    public var closeToolRemoval: () -> Void = {}
    public init() {}
}

public struct SettingsPageParts {
    let firstRun: (_ width: CGFloat) -> FirstRunPage
    let tiles: () -> ProfileTiles
    let detail: (_ width: CGFloat) -> SettingsDetail?
    let newProfile: () -> NewProfileView
    let removal: () -> RemoveAccountSheet?
    let toolRemoval: () -> RemoveToolSheet?
    let uninstall: () -> UninstallSheet
    let install: () -> ClaudeInstallSheet
    let diagnostics: () -> DoctorView
    public init(firstRun: @escaping (_ width: CGFloat) -> FirstRunPage, tiles: @escaping () -> ProfileTiles, detail: @escaping (_ width: CGFloat) -> SettingsDetail?,
                newProfile: @escaping () -> NewProfileView, removal: @escaping () -> RemoveAccountSheet?, toolRemoval: @escaping () -> RemoveToolSheet?,
                uninstall: @escaping () -> UninstallSheet, install: @escaping () -> ClaudeInstallSheet, diagnostics: @escaping () -> DoctorView) {
        self.firstRun = firstRun; self.tiles = tiles; self.detail = detail; self.newProfile = newProfile; self.removal = removal
        self.toolRemoval = toolRemoval; self.uninstall = uninstall; self.install = install; self.diagnostics = diagnostics
    }
}

public struct SettingsPage: View {
    @ObservedObject var live: LiveValue<SettingsPageValue>
    let actions: SettingsPageActions
    let parts: SettingsPageParts
    @Environment(\.face) private var face

    public init(live: LiveValue<SettingsPageValue>, actions: SettingsPageActions, parts: SettingsPageParts) { self.live = live; self.actions = actions; self.parts = parts }

    /// The sheet of a removal, kept as it was asked for while it closes.
    private struct Removal: Identifiable { let id: String, sheet: RemoveAccountSheet }
    private struct ToolRemoval: Identifiable { let id: String, sheet: RemoveToolSheet }

    public var body: some View {
        let v = live.value
        Group {
            if v.firstRun {
                GeometryReader { geo in
                    ScrollView { parts.firstRun(geo.size.width).padding(.horizontal, 16).padding(.vertical, 14) }
                }
            } else { page(v) }
        }
        .sheet(item: Binding(get: { v.removing.flatMap { id in parts.removal().map { Removal(id: id, sheet: $0) } } }, set: { if $0 == nil { actions.closeRemoval() } })) { $0.sheet }
        .sheet(item: Binding(get: { v.removingTool.flatMap { id in parts.toolRemoval().map { ToolRemoval(id: id, sheet: $0) } } }, set: { if $0 == nil { actions.closeToolRemoval() } })) { $0.sheet }
        .sheet(isPresented: Binding(get: { v.uninstalls }, set: { actions.setUninstall($0) })) { parts.uninstall() }
        .sheet(isPresented: Binding(get: { v.installHelp }, set: { actions.setInstallHelp($0) })) { parts.install() }
        .sheet(isPresented: Binding(get: { v.diagnostics }, set: { actions.setDiagnostics($0) })) { parts.diagnostics() }
    }

    private func page(_ v: SettingsPageValue) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        DashboardTile(selected: v.generalChosen).onTapGesture(perform: actions.openGeneral)
                        parts.tiles()       // drag one to change the order
                        if v.hasNew { NewTile(selected: v.newChosen).onTapGesture(perform: actions.openNew) }
                        Button(action: actions.addProfile) { addKey }.buttonStyle(PressableKey()).help("Add a profile")
                        ProfileOrderInfo()
                    }
                    .padding(.vertical, 3).padding(.horizontal, 2)
                }
                saved(v)
            }
            .padding(8)
            .background(SurfaceShape(surface: face.strip, radius: 7))
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
            if v.newChosen {
                // The add-account page scrolls itself, so its action bar can stay pinned at the bottom.
                parts.newProfile()
            } else { GeometryReader { geo in ScrollViewReader { proxy in ScrollView {
                if let d = parts.detail(geo.size.width - 32) {
                    detail(d).padding(.horizontal, 16).padding(.vertical, 14)
                } else {
                    Text("Add a profile with ＋").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(40)
                }
            }
            // a link's section (SettingsLink): scrolled to once the profile's page is drawn, then forgotten
            .task(id: v.scrollTo) {
                guard let id = v.scrollTo else { return }
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                actions.scrolled()
            }
            // (a page left before its scroll ran: the link's section isn't kept for a later visit)
            .onDisappear(perform: actions.scrolled)
            } }
            } // the setting note floats over the whole window (MainWindowView), so the Emails key shows it on the dashboard too
        }
    }

    @ViewBuilder private func detail(_ d: SettingsDetail) -> some View {
        switch d {
        case .general(let p): p
        case .defaultProfile(let p): p
        case .switching(let p, let id): p.id(id)
        case .restore(let p): p
        case .export(let p): p
        case .importing(let p): p
        case .profile(let p, let id): p.id(id)
        case .toolProfile(let p, let id): p.id(id)
        }
    }

    private var addKey: some View {
        TileKey(selected: false, leading: 0, trailing: 0) { Image(systemName: "plus").font(.system(size: 15, weight: .light)).frame(width: 42) }
    }

    /// Why a name or label wasn't saved, or what the last save did.
    private func saved(_ v: SettingsPageValue) -> some View {
        HStack(spacing: 8) {
            if let p = v.problem {
                Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(face.danger).font(.caption).lineLimit(2)
            } else if !v.message.isEmpty {
                Text(v.message).font(.caption).foregroundStyle(face.muted).lineLimit(1)
            }
        }
        .fixedSize()
    }

    /// The page as a picture, without its scroll views, which image rendering skips (`--render-launcher`).
    @MainActor public func picture() -> Data? {
        let v = live.value
        return WindowPicture.png(VStack(spacing: 0) {
            HStack(spacing: 8) {
                DashboardTile(selected: v.generalChosen)
                parts.tiles()
                addKey
                ProfileOrderInfo()
                Spacer()
                saved(v)
            }
            .padding(8)
            .background(SurfaceShape(surface: face.strip, radius: 7))
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
            if let d = parts.detail(1280) { detail(d).padding(14) }
        }.frame(width: 980))
    }
}

/// "What this does now": the setting note after a change, floating at the bottom of the window on every page. It slides in and out.
public struct SettingNoteOverlay: View {
    @ObservedObject var live: LiveValue<SettingNote?>
    let hover: (Bool) -> Void
    let close: () -> Void

    public init(live: LiveValue<SettingNote?>, hover: @escaping (Bool) -> Void, close: @escaping () -> Void) { self.live = live; self.hover = hover; self.close = close }

    public var body: some View {
        let note = live.value
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if let n = note {
                SettingNoteBanner(note: n, hover: hover, close: close)
                    .id(n.id)
                    .padding(.horizontal, 16).padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(note == nil ? .easeIn(duration: 0.15) : .easeOut(duration: 0.18), value: note?.id)
    }
}

/// The main display in the window's top strip: a change in progress (saving, the Dock restarting, what
/// was just saved), then a problem, then what the selected profile is doing now.
public struct SettingsStatus: View {
    public struct Value: Equatable {
        public var text: String, dim: String?
        public var tone: DisplayWindow.Tone, dimTone: DisplayWindow.Tone?
        /// The words can be copied (the version and build).
        public var copies = false
        public var help = ""
        public init(text: String, dim: String? = nil, tone: DisplayWindow.Tone = .normal, dimTone: DisplayWindow.Tone? = nil, copies: Bool = false) {
            self.text = text; self.dim = dim; self.tone = tone; self.dimTone = dimTone; self.copies = copies
        }
    }
    @ObservedObject var live: LiveValue<Value>
    public init(live: LiveValue<Value>) { self.live = live }

    public var body: some View {
        let v = live.value
        let display = DisplayWindow(text: v.text, dim: v.dim, tone: v.tone, height: TopStrip.height, width: 246, dimTone: v.dimTone)
        Group {
            if v.copies { display.textSelection(.enabled) } else { display }
        }
        .help(v.help)
    }
}

/// The strip's tile for an account being set up.
struct NewTile: View {
    let selected: Bool
    var body: some View {
        // a wide key like the other tiles, text only
        TileKey(selected: selected) { TileText(title: "New profile", sub: "not added yet") }
    }
}

/// A profile's tile in the tile bar: its Dock icon, its name and its folder.
public struct AccountTile: View {
    public struct Value {
        public let icon: NSImage, name: String, sub: String, light: NSColor?, selected: Bool
        /// Settings alone still shows it: dimmed, with a badge, and a click opens its page, where it is turned on.
        public let disabled: Bool
        public init(icon: NSImage, name: String, sub: String, light: NSColor?, selected: Bool, disabled: Bool = false) {
            self.icon = icon; self.name = name; self.sub = sub; self.light = light; self.selected = selected; self.disabled = disabled
        }
    }
    @ObservedObject var live: LiveValue<Value>
    let choose: () -> Void
    let remove: () -> Void
    /// What stands beside it while its Switch page is open, or a switch of it is unfinished.
    let display: () -> SwitchTileDisplay
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    public init(live: LiveValue<Value>, choose: @escaping () -> Void, remove: @escaping () -> Void, display: @escaping () -> SwitchTileDisplay) {
        self.live = live; self.choose = choose; self.remove = remove; self.display = display
    }

    public var body: some View {
        let v = live.value
        HStack(spacing: 0) {
            TileKey(selected: v.selected, leading: 5) {
                HStack(spacing: 9) {
                    Image(nsImage: v.icon).resizable().frame(width: 32, height: 32)
                        .opacity(v.disabled ? RestingLook.strength(face) : 1)
                        .animation(face.animation(.standard, reduceMotion: still), value: v.disabled)
                    ProfileTileText(name: v.name.isEmpty ? "New profile" : v.name, sub: v.sub, light: v.light, disabled: v.disabled)
                }
            }
            .help(v.disabled ? "\(v.name) is disabled (\(v.sub)): turn it on in Profile ▸ Enabled" : "")
            .onTapGesture(perform: choose)
            .contextMenu { Button("Remove \(v.name)…", role: .destructive, action: remove) }
            // flush on its right
            display()
        }
    }
}

/// A Codex or Antigravity profile's tile: its badge, its name and its program's folder.
public struct ToolTile: View {
    public struct Value {
        public let name: String, sub: String
        /// The longest the second line can get while the page is used: the tile keeps its width.
        public let widest: String
        public let light: NSColor?, selected: Bool, disabled: Bool
        public let badge: IdentityBadgeSpec
        public init(name: String, sub: String, widest: String, light: NSColor?, selected: Bool, disabled: Bool, badge: IdentityBadgeSpec) {
            self.name = name; self.sub = sub; self.widest = widest; self.light = light; self.selected = selected; self.disabled = disabled; self.badge = badge
        }
    }
    @ObservedObject var live: LiveValue<Value>
    let choose: () -> Void
    let remove: () -> Void

    public init(live: LiveValue<Value>, choose: @escaping () -> Void, remove: @escaping () -> Void) {
        self.live = live; self.choose = choose; self.remove = remove
    }

    public var body: some View {
        let v = live.value
        TileKey(selected: v.selected, leading: 5) {
            HStack(spacing: 9) {
                BadgeSlot(spec: v.badge)
                ZStack(alignment: .leading) {
                    TileText(title: v.name, sub: v.widest, lamp: AnyView(ProfileLED(light: v.light))).hidden().accessibilityHidden(true)
                    ProfileTileText(name: v.name, sub: v.sub, light: v.light, disabled: v.disabled)
                }
            }
        }
        .help(v.disabled ? "\(v.name) is disabled (\(v.sub)): turn it on in Profile ▸ Enabled" : "")
        .onTapGesture(perform: choose)
        .contextMenu { Button("Remove \(v.name)…", role: .destructive, action: remove) }
    }
}
