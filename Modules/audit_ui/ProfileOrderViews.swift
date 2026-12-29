// audit_ui · the profiles in their order, to drag into another: the Settings tile bar's tiles and the dashboard's cards, over the one
// drag engine (ProfileDrag.swift). Each tile and card is the app's view, handed in by its profile's id.
import CLUI
import SwiftUI

/// The profiles' tiles in the tile bar, in their order. Drag one left or right: the others move aside, a lit socket
/// shows where it lands, and the drop saves the new order. A click still selects; right-click still offers Remove.
public struct ProfileTiles: View {
    /// The profiles' ids, in order.
    @ObservedObject var live: LiveValue<[String]>
    let tile: (_ id: String) -> AnyView
    /// Dropped at a place among the profiles; and one place left or right (VoiceOver's Move left / Move right).
    let move: (_ id: String, _ to: Int) -> Void
    let step: (_ id: String, _ by: Int) -> Void
    @GestureState(resetTransaction: ProfileDragGesture.reset) private var drag: ProfileDrag? = nil
    @State private var landing = ProfileDragLanding()
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still
    /// Offscreen renders only: a tile shown mid-drag (never saved).
    @MainActor static var renderDrag: ProfileDrag?

    public init<Tile: View>(live: LiveValue<[String]>, move: @escaping (_ id: String, _ to: Int) -> Void, step: @escaping (_ id: String, _ by: Int) -> Void,
                            @ViewBuilder tile: @escaping (_ id: String) -> Tile) {
        self.live = live; self.move = move; self.step = step; self.tile = { AnyView(tile($0)) }
    }

    public var body: some View {
        let ids = live.value
        let d = drag ?? Self.renderDrag
        let dragged = d.flatMap { d in ids.firstIndex(of: d.id) }
        ProfileTilesLayout(spacing: 8, dragged: dragged, offset: d?.offset ?? .zero, landing: landing) {
            if dragged != nil { DropSocket().layoutValue(key: ProfileDragSocket.self, value: true).zIndex(-1) }
            ForEach(ids, id: \.self) { id in
                // lifted: a touch bigger, with a short shadow (the bar's scroll view leaves 3 pt above and below)
                tile(id)
                    .profileDragItem(lifted: d?.id == id, live: drag != nil, scale: 1.03, shadow: 2.5,
                                     gesture: ProfileDragGesture.make(id, state: $drag, enabled: ids.count > 1, landing: landing, drop: move),
                                     overOwnClicks: true) { step(id, $0) }
                    .transition(.opacity)
            }
        }
        // a profile added or removed: its tile fades and the others move over
        .animation(face.animation(.standard, reduceMotion: still), value: ids)
        .animation(.easeOut(duration: 0.16), value: d)
    }
}

/// The dashboard's profile cards, in the profiles' order. Drag a card by its body or header (never by one of its keys)
/// left, right, up or down: the others move aside, a lit socket shows where it lands, and the drop saves the new order
/// with the tile bar's own save, so everything follows the same way and the display says "Saved · order".
/// Hidden profiles keep their places: the card lands just before the shown card it's dropped in front of.
public struct ProfileCards: View {
    /// The shown cards in order, each with the slots it would have of its own (CardSlots.card: its profile's id).
    @ObservedObject var live: LiveValue<[CardSlots]>
    let card: (_ id: String) -> AnyView
    /// A card dropped at a place among the shown ones.
    let move: (_ id: String, _ to: Int, _ shown: [String]) -> Void
    /// The capacity card in the grid's first place (On the Dashboard ▸ First card): a card of the grid that is no profile's.
    var lead: AnyView? = nil
    @GestureState(resetTransaction: ProfileDragGesture.reset) private var drag: ProfileDrag? = nil
    @State private var landing = ProfileDragLanding()
    /// The grid's width, for how many cards a row holds and so each row's slots (CardSlots): the last one measured until
    /// this grid is measured; none yet, no slots (rather than guessed ones that change a frame later).
    @State private var width: CGFloat? = ProfileCards.lastWidth
    @MainActor private static var lastWidth: CGFloat?
    /// Each card's head as drawn, so a row's strips start level (CardSlots.header).
    @State private var headers: [String: CGFloat] = ProfileCards.lastHeaders
    @MainActor private static var lastHeaders: [String: CGFloat] = [:]       // the last ones measured, for a grid made again
    @Environment(\.face) private var face
    /// Offscreen renders only: a card shown mid-drag (never saved).
    @MainActor static var renderDrag: ProfileDrag?
    public static let minWidth: CGFloat = 352, spacing: CGFloat = 12

    public init<Card: View>(live: LiveValue<[CardSlots]>, move: @escaping (_ id: String, _ to: Int, _ shown: [String]) -> Void,
                            @ViewBuilder card: @escaping (_ id: String) -> Card) {
        self.live = live; self.move = move; self.card = { AnyView(card($0)) }
    }

    /// The same cards with `first` in the grid's first place; nil: none.
    func leading(_ first: AnyView?) -> ProfileCards { var c = self; c.lead = first; return c }

    public var body: some View {
        let cards = live.value, shown = cards.map(\.card)
        let d = drag ?? Self.renderDrag
        let dragged = d.flatMap { d in shown.firstIndex(of: d.id) }
        // each card, its visual row's slots: the rows as the grid lays them out at this width, and while a card is dragged
        // in the order it would land in (the grid's last plan)
        let cols = CardGrid.columns(width, count: cards.count + (lead == nil ? 0 : 1), minWidth: Self.minWidth, spacing: Self.spacing)
        let own = Self.order(cards, dragged: dragged, landing: landing.index).map { c in var s = c; s.header = headers[c.card] ?? 0; return s }
        let slots = width == nil ? [:]
            : Dictionary(CardSlots.rows(own, cols: cols, lead: lead != nil).map { ($0.card, $0) }, uniquingKeysWith: { a, _ in a })
        CardGrid(minWidth: Self.minWidth, spacing: Self.spacing, dragged: dragged, offset: d?.offset ?? .zero, landing: landing) {
            if let lead { lead.layoutValue(key: CapacityLead.self, value: true) }
            if dragged != nil {
                DropSocket(radius: face.moduleRadius).layoutValue(key: ProfileDragSocket.self, value: true).zIndex(-1)
            }
            ForEach(shown, id: \.self) { id in
                card(id)
                    .environment(\.cardSlots, slots[id])
                    .profileDragItem(lifted: d?.id == id, live: drag != nil, scale: 1.015, shadow: 9,
                                     gesture: ProfileDragGesture.make(id, state: $drag, enabled: shown.count > 1,
                                                                      landing: landing) { id, to in move(id, to, shown) },
                                     overOwnClicks: false)
            }
        }
        .onPreferenceChange(CardHeaderHeights.self) { headers = $0; Self.lastHeaders = $0 }
        .coordinateSpace(name: CardSlots.space)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0; Self.lastWidth = $0 }
        .animation(.easeOut(duration: 0.16), value: d)
    }

    /// The cards in the order they're drawn: while one is dragged, moved to where it would land.
    static func order<T>(_ items: [T], dragged: Int?, landing: Int?) -> [T] {
        guard let i = dragged, let t = landing, items.indices.contains(i), items.indices.contains(t) else { return items }
        var out = items
        out.insert(out.remove(at: i), at: t)
        return out
    }
}

/// The dashboard's display after a card was dropped: "Saved · order" for a moment (the tile bar's own words, from the
/// same save), else what `content` says.
struct SavedOrderDisplay<Content: View>: View {
    /// The new order was saved just now.
    @ObservedObject var saved: LiveValue<Bool>
    let height: CGFloat
    let content: Content

    init(saved: LiveValue<Bool>, height: CGFloat, @ViewBuilder content: () -> Content) {
        self.saved = saved; self.height = height; self.content = content()
    }

    var body: some View {
        if saved.value {
            DisplayWindow(text: "Saved", dim: "· order", tone: .ok, height: height, fill: true)
                .frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity)
        } else { content }
    }
}

/// The tile bar's ⓘ: what the order does, and what it leaves alone.
struct ProfileOrderInfo: View {
    var body: some View {
        InfoDot(text: "Drag a profile's tile left or right to change the order. On the dashboard, drag a profile's card, or its key in the top strip: it's the same order. The dashboard, the launcher (⌘1, ⌘2…), the menu bar icons, the widget, the usage history and the Dock menu follow it. It's saved when you let go.\nThe menu bar icons line up in the new order; ⌘-drag still moves them after.\nThe Dock icons stay where they are: the Dock is macOS's, so move them there. (With General ▸ Dock ▸ Keep in order on, cl_audit puts them in this order the next time it arranges the Dock: Arrange Dock, or adding, renaming or removing a profile.)")
    }
}
