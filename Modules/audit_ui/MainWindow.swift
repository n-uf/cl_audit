// audit_ui · the one cl_audit window: a top bar to switch between Dashboard and Settings, and the page; and the Dashboard itself: the profiles'
// cards, the capacity card where it was put, the other AI tools and the usage history. What shows and what the keys do is the app's
// (Sources/Launcher.swift, ManagerUI.swift).
import AppKit
import CLUI
import SwiftUI

public enum MainPage: Hashable { case dashboard, settings }

// MARK: - The Dashboard

public struct MainScreenValue: Equatable {
    /// Where the capacity card sits.
    public enum Place: Equatable { case off, topStrip, top, firstCard, aboveHistory }
    public var place: Place
    /// The capacity card has something to say.
    public var capacityPresent: Bool
    /// There is no profile yet; or none is chosen in the strip.
    public var noProfiles: Bool, noneShown: Bool
    /// There are profiles, and every one is disabled: the title and the sentence that say so (nil: not so).
    public var allDisabled: DisabledNote.Words?
    /// Usage history is on.
    public var history: Bool
    public init(place: Place, capacityPresent: Bool, noProfiles: Bool, noneShown: Bool, allDisabled: DisabledNote.Words? = nil, history: Bool) {
        self.place = place; self.capacityPresent = capacityPresent; self.noProfiles = noProfiles; self.noneShown = noneShown
        self.allDisabled = allDisabled; self.history = history
    }
}

public struct MainScreenActions {
    public var settings: () -> Void = {}
    /// The Dashboard shows a place for the capacity card, or not any more; and the same for the other tools' card.
    public var capacityShown: () -> Void = {}, capacityHidden: () -> Void = {}
    public var othersShown: () -> Void = {}, othersHidden: () -> Void = {}
    /// The request to scroll to the capacity card is taken.
    public var jumped: () -> Void = {}
    public init() {}
}

public struct MainScreenParts {
    let cards: () -> ProfileCards
    let capacity: (CapacityCard.Form) -> CapacityCard
    let others: () -> OtherProductsCard
    let stats: (() -> StatsSection)?
    public init(cards: @escaping () -> ProfileCards, capacity: @escaping (CapacityCard.Form) -> CapacityCard, others: @escaping () -> OtherProductsCard,
                stats: (() -> StatsSection)?) {
        self.cards = cards; self.capacity = capacity; self.others = others; self.stats = stats
    }
}

public struct MainScreenView: View {
    @ObservedObject var live: LiveValue<MainScreenValue>
    /// The launcher's capacity block was clicked: scroll to where the card sits, then take the request back.
    @ObservedObject var jump: LiveValue<Bool>
    let actions: MainScreenActions
    let parts: MainScreenParts
    @Environment(\.face) private var face

    /// Where a click on the launcher's capacity block scrolls to: the card, where it sits below the profile cards; else the top of the
    /// page (the card is the first thing on it, or the top panel in the header, or there is none).
    private static let cardID = "capacity-card", topID = "dashboard-top"

    public init(live: LiveValue<MainScreenValue>, jump: LiveValue<Bool>, actions: MainScreenActions, parts: MainScreenParts) {
        self.live = live; self.jump = jump; self.actions = actions; self.parts = parts
    }

    /// The page as a picture, without its scroll view (`--render-launcher`).
    @MainActor public func picture() -> Data? { WindowPicture.png(content.frame(width: 880)) }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content }
                .onChange(of: jump.value) { if $0 { scrollToCapacity(proxy) } }
                .onAppear { if jump.value { scrollToCapacity(proxy) } }
        }
        .frame(minWidth: 600, minHeight: 360)
        // Capacity reads the profiles' files while the Dashboard shows a place for it (any but Off), whether or not it has a card to draw
        // at the moment: with no profile the card is gone, and the first one added must bring it back with no relaunch
        .background {
            if live.value.place != .off {
                Color.clear.onAppear(perform: actions.capacityShown).onDisappear(perform: actions.capacityHidden)
            }
        }
        .background { Color.clear.onAppear(perform: actions.othersShown).onDisappear(perform: actions.othersHidden) }
    }

    private func scrollToCapacity(_ proxy: ScrollViewProxy) {
        actions.jumped()
        let target = live.value.place == .aboveHistory ? Self.cardID : Self.topID
        // (a moment later: a window that has just opened has not laid its cards out yet)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(target, anchor: .top) }
    }

    var content: some View {
        let v = live.value, place = v.place
            return VStack(alignment: .leading, spacing: 14) {
                if place == .top { parts.capacity(.full) }
                // (drag a card to change the order)
                parts.cards().leading(place == .firstCard && v.capacityPresent ? AnyView(parts.capacity(.short)) : nil)
                if v.noProfiles {
                    HStack(spacing: 10) {
                        Text("No profiles yet.").foregroundStyle(face.muted)
                        Button("Set up cl_audit", action: actions.settings).buttonStyle(PillButtonStyle(tint: nil, compact: true))
                    }
                }
                if let off = v.allDisabled { DisabledNote(words: off, open: actions.settings).transition(.opacity) }
                if v.noneShown {
                    Text("No profile selected: pick one or more above.").foregroundStyle(face.muted)
                }
                if place == .aboveHistory { parts.capacity(.full).id(Self.cardID) }
                // other AI tools signed in on this Mac (Modules/audit_ui/OtherProductsCard.swift): nothing at all with none
                parts.others()
                if !v.noneShown, v.allDisabled == nil, let stats = parts.stats, v.history { stats().padding(.top, 6) }
            }
            .padding(16)
            .id(Self.topID)
    }
}

// MARK: - The window

public struct MainWindowValue: Equatable {
    public var page: MainPage, face: Face
    /// The capacity card's compact form sits in the header: chosen, on the Dashboard, and there is something to say.
    public var capacityPanel: Bool
    public init(page: MainPage, face: Face, capacityPanel: Bool) { self.page = page; self.face = face; self.capacityPanel = capacityPanel }
}

public struct MainWindowActions {
    public var setPage: (MainPage) -> Void = { _ in }
    /// The page changed, whoever changed it.
    public var pageChanged: (MainPage) -> Void = { _ in }
    public init() {}
}

public struct MainWindowParts {
    /// The strip, for the Dashboard or for Settings; `fill`: it has a row of its own.
    let strip: (_ dashboard: Bool, _ fill: Bool) -> TopStrip
    let capacity: () -> CapacityTopPanel
    let dashboard: () -> MainScreenView
    let settings: () -> SettingsPage
    let note: () -> SettingNoteOverlay
    public init(strip: @escaping (_ dashboard: Bool, _ fill: Bool) -> TopStrip, capacity: @escaping () -> CapacityTopPanel,
                dashboard: @escaping () -> MainScreenView, settings: @escaping () -> SettingsPage, note: @escaping () -> SettingNoteOverlay) {
        self.strip = strip; self.capacity = capacity; self.dashboard = dashboard; self.settings = settings; self.note = note
    }
}

/// The one cl_audit window: a top bar to switch between Dashboard and Settings, and the page.
public struct MainWindowView: View {
    @ObservedObject var live: LiveValue<MainWindowValue>
    let actions: MainWindowActions
    let parts: MainWindowParts

    public init(live: LiveValue<MainWindowValue>, actions: MainWindowActions, parts: MainWindowParts) { self.live = live; self.actions = actions; self.parts = parts }

    public var body: some View { MainWindowBody(v: live.value, actions: actions, parts: parts) }

    /// What the app's window holds.
    public func controller() -> NSViewController { NSHostingController(rootView: self) }
}

private struct MainWindowBody: View {
    let v: MainWindowValue
    let actions: MainWindowActions
    let parts: MainWindowParts

    private var brand: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("cl_audit").font(.system(size: 17, weight: .bold)).foregroundStyle(v.face.theme.text)
            Printed(text: "Usage audit for Claude profiles", size: 8)
        }
        .fixedSize()
    }

    private var pageKeys: some View {
        PageKeys(options: [MainPage.dashboard, .settings], selection: Binding(get: { v.page }, set: { actions.setPage($0) }), height: TopStrip.height) { $0 == .dashboard ? "Dashboard" : "Settings" }
            .fixedSize()
    }

    /// On the dashboard: profile keys and Updated. In Settings: whether everything is saved.
    private var strip: some View { parts.strip(v.page == .dashboard, false) }

    var body: some View {
        VStack(spacing: 0) {
            // the front panel's top strip: the name, the page's own controls, the page keys
            // one row: the name, one sunken strip (profile keys | Updated and refresh), the page keys;
            // when the window is narrow the strip takes its own row under them
            Group {
                if v.capacityPanel {
                    // the top panel: the capacity card's compact form fills the header's empty space between the title and the keys,
                    // and the strip takes its own row below it, its whole room
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            brand
                            Spacer(minLength: 8)
                            parts.capacity()
                            Spacer(minLength: 8)
                            pageKeys
                        }
                        parts.strip(true, true)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            brand
                            strip                       // the same place on every page
                            Spacer(minLength: 8)
                            pageKeys
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) { brand; Spacer(minLength: 8); pageKeys }
                            parts.strip(v.page == .dashboard, true)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 11)
            EngravedRule(dark: .black(v.face.isLight ? 0.3 : 0.6))
            Group {
                if v.page == .dashboard {
                    parts.dashboard()
                } else {
                    parts.settings()
                }
            }
            .overlay(alignment: .bottom) { parts.note() }
        }
        .background(ChassisBackground())
        .face(v.face)
        .frame(minWidth: 940, minHeight: 600)
        .onChange(of: v.page, perform: actions.pageChanged)
    }
}

/// A change the app makes to what a view shows, animated as the view's own are; at once with Reduce motion (`still`, the app's to say).
public enum Animated {
    public static func change(still: Bool = false, _ body: () -> Void) { withAnimation(still ? nil : .default) { body() } }
}

/// A page of the window as a picture, for checking the designs.
enum WindowPicture {
    @MainActor static func png(_ view: some View) -> Data? {
        let r = ImageRenderer(content: view.padding(16).background(Color(white: 0.13)).environment(\.colorScheme, .dark))
        r.scale = 2
        guard let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
