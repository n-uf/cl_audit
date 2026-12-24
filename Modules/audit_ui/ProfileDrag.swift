// audit_ui · dragging a profile: one engine for the Settings tile bar's tiles, the dashboard's cards and its profile keys. Drag one: the
// others move aside, a lit socket shows where it lands, and the drop says the new place. What the order means and where it is saved is
// the app's (Sources/ProfileOrder.swift).
import CLUI
import SwiftUI

/// A profile being dragged: which one, and how far the pointer has moved since it was picked up.
struct ProfileDrag: Equatable {
    var id: String
    var offset: CGSize
    init(id: String, offset: CGSize) { self.id = id; self.offset = offset }
}

/// Where the dragged profile lands, as the last layout worked it out (read at the drop).
/// (Behind a lock: SwiftUI may lay out off the main thread, and the drop reads it on it.)
final class ProfileDragLanding: @unchecked Sendable {
    private let lock = NSLock()
    private var at: Int?
    var index: Int? {
        get { lock.lock(); defer { lock.unlock() }; return at }
        set { lock.lock(); defer { lock.unlock() }; at = newValue }
    }
}

/// Marks the socket among a layout's subviews.
struct ProfileDragSocket: LayoutValueKey { static let defaultValue = false }

/// Marks the capacity card the grid holds in its first place (CardGrid).
struct CapacityLead: LayoutValueKey { static let defaultValue = false }

/// The drag itself, the same for a tile and a card: picked up after 4 pt (a click stays a click), measured in the
/// window's coordinates as the profile moves under the pointer, and on release moved to where the layout says it lands.
/// `state` is cleared by itself when the drag ends or is cut short (a menu opening, the window losing focus), so
/// nothing is left lifted, and only a drag that ends moves anything.
@MainActor enum ProfileDragGesture {
    static func make(_ id: String, state: GestureState<ProfileDrag?>, enabled: Bool, landing: ProfileDragLanding,
                     drop: @escaping (String, Int) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating(state) { v, drag, _ in if enabled { drag = ProfileDrag(id: id, offset: v.translation) } }
            .onEnded { _ in
                guard let to = landing.index else { return }
                withAnimation(.easeOut(duration: 0.18)) { drop(id, to) }
            }
    }

    /// How long the others take to move aside, and the dropped one to settle.
    static var reset: Transaction { Transaction(animation: .easeOut(duration: 0.18)) }
}

extension View {
    /// One profile's part in a drag: lifted (a touch bigger, with a shadow, over the others) and glued to the pointer
    /// while it's the one in hand, and the drag gesture. `overOwnClicks`: the drag goes before the view's own click
    /// (a tile); otherwise the view's keys go first, so a drag never starts from one (a card's Show window, Terminal…).
    /// `step`: VoiceOver's Move left / Move right, for a view that is one element (a tile; a card's keys are each
    /// their own, and would all get them).
    func profileDragItem<G: Gesture>(lifted: Bool, live: Bool, scale: CGFloat, shadow: CGFloat, gesture: G,
                                     overOwnClicks: Bool, step: ((Int) -> Void)? = nil) -> some View {
        self
            .scaleEffect(lifted ? scale : 1)
            .shadow(color: .black.opacity(lifted ? 0.5 : 0), radius: lifted ? shadow : 0, y: lifted ? shadow * 0.7 : 0)
            .contentShape(Rectangle())
            .zIndex(lifted ? 1 : 0)
            .transaction { t in if lifted && live { t.animation = nil } }
            .modifier(ProfileDragAttach(gesture: gesture, first: overOwnClicks, step: step))
    }
}

private struct ProfileDragAttach<G: Gesture>: ViewModifier {
    let gesture: G
    let first: Bool
    let step: ((Int) -> Void)?
    @ViewBuilder func body(content: Content) -> some View {
        if let step {
            attached(content)
                .accessibilityHint("Drag to change the order")
                .accessibilityAction(named: "Move left") { withAnimation(.easeOut(duration: 0.18)) { step(-1) } }
                .accessibilityAction(named: "Move right") { withAnimation(.easeOut(duration: 0.18)) { step(1) } }
        } else {
            attached(content)
        }
    }
    @ViewBuilder private func attached(_ content: Content) -> some View {
        if first { content.highPriorityGesture(gesture) } else { content.gesture(gesture) }
    }
}

/// Where a dragged profile would land: the space it leaves, sunk in, with a dim lamp strip.
struct DropSocket: View {
    var radius: CGFloat = 4
    @Environment(\.face) private var face
    init(radius: CGFloat = 4) { self.radius = radius }
    var body: some View {
        WellShape(well: face.track, radius: radius)
            .overlay(LampStrip(color: FaceTheme.led.opacity(0.5)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The tiles in a row; while one is dragged, the others packed around a gap its width where it would land (the
/// socket there), and the dragged one where the pointer has it, kept between the first and the last tile.
/// Given less room than the tiles' own widths (the dashboard's strip in a narrow window), tiles that can get narrower
/// do, rather than the row running past its strip.
struct ProfileTilesLayout: Layout {
    var spacing: CGFloat
    var dragged: Int?                 // the dragged tile's index
    var offset: CGSize
    let landing: ProfileDragLanding

    init(spacing: CGFloat, dragged: Int? = nil, offset: CGSize, landing: ProfileDragLanding) {
        self.spacing = spacing; self.dragged = dragged; self.offset = offset; self.landing = landing
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let tiles = subviews.filter { !$0[ProfileDragSocket.self] }
        let widths = self.widths(tiles, room: proposal.width)
        return CGSize(width: widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0)),
                      height: tiles.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    /// Each tile's width in `room` (nil: no limit, as in the Settings tile bar's scroll view).
    private func widths(_ tiles: [LayoutSubview], room: CGFloat?) -> [CGFloat] {
        Self.widths(ideal: tiles.map { $0.sizeThatFits(.unspecified).width },
                    least: tiles.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width },
                    room: room, spacing: spacing)
    }

    /// The tiles' widths: each its own while they fit in `room`; else each gives up part of what it could, in proportion
    /// (a long name more than a short one), never below its least. Tiles that can't get narrower keep their widths.
    static func widths(ideal: [CGFloat], least: [CGFloat], room: CGFloat?, spacing: CGFloat) -> [CGFloat] {
        let gaps = spacing * CGFloat(max(ideal.count - 1, 0))
        let least = zip(ideal, least).map { min($0, $1) }
        guard let room, room.isFinite, ideal.reduce(0, +) + gaps > room else { return ideal }
        let give = zip(ideal, least).map { $0 - $1 }, can = give.reduce(0, +)
        guard can > 0 else { return ideal }
        let short = min(ideal.reduce(0, +) + gaps - room, can)
        return zip(ideal, give).map { $0 - $1 * short / can }
    }

    /// The tiles side by side, in `order`, from the bar's left edge.
    static func row(_ widths: [CGFloat], spacing: CGFloat, in bounds: CGRect) -> ([Int]) -> [CGRect] {
        { order in
            var x = bounds.minX
            return order.map { i in
                defer { x += widths[i] + spacing }
                return CGRect(x: x, y: bounds.minY, width: widths[i], height: bounds.height)
            }
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let tiles = subviews.filter { !$0[ProfileDragSocket.self] }
        let widths = self.widths(tiles, room: bounds.width)
        let plan = ProfileDragPlan(count: tiles.count, dragged: dragged, offset: offset,
                                   arrange: Self.row(widths, spacing: spacing, in: bounds))
        plan.place(tiles, socket: subviews.first { $0[ProfileDragSocket.self] }, landing: landing)
    }
}

/// The arithmetic of a drag, apart from the views, for a row or a grid alike. `arrange` lays the items out in a given
/// order (frame k for the k-th of the order). The dragged one follows the pointer, kept inside the area the items take
/// (so a tile never passes General or ＋, a card never leaves the cards), and lands in the place whose middle is
/// nearest its own; the others are laid out around that place, where the socket goes.
struct ProfileDragPlan {
    var frames: [CGRect]              // each item's frame, by its index in the list
    var target: Int?                  // the dragged one's index once moved
    var socket: CGRect?

    init(count: Int, dragged: Int?, offset: CGSize, arrange: ([Int]) -> [CGRect]) {
        let ids = Array(0..<count)
        let home = arrange(ids)
        frames = home
        guard let d = dragged, ids.contains(d), count > 1 else { return }
        let area = home.dropFirst().reduce(home[0]) { $0.union($1) }
        var held = home[d].offsetBy(dx: offset.width, dy: offset.height)
        held.origin.x = min(max(held.minX, area.minX), area.maxX - held.width)
        held.origin.y = min(max(held.minY, area.minY), area.maxY - held.height)
        func order(_ t: Int) -> [Int] { var o = ids.filter { $0 != d }; o.insert(d, at: t); return o }
        var best: (t: Int, distance: CGFloat, frames: [CGRect])?
        for t in 0..<count {
            let f = arrange(order(t))
            let distance = hypot(f[t].midX - held.midX, f[t].midY - held.midY)
            if best == nil || distance < best!.distance { best = (t, distance, f) }
        }
        let b = best!
        for (k, i) in order(b.t).enumerated() { frames[i] = b.frames[k] }
        frames[d] = held
        target = b.t
        socket = b.frames[b.t]
    }

    /// Puts the items (and the socket, while there's a drag) where the plan says; notes where the dragged one lands.
    func place(_ items: [LayoutSubview], socket view: LayoutSubview?, landing: ProfileDragLanding?) {
        landing?.index = target
        for (i, v) in items.enumerated() { v.place(at: frames[i].origin, proposal: ProposedViewSize(frames[i].size)) }
        if let view { let s = socket ?? .zero; view.place(at: s.origin, proposal: ProposedViewSize(s.size)) }
    }
}

/// Cards in columns of at least `minWidth`; every card in a row gets the row's tallest height, so the
/// cards line up whatever panel design each account uses.
struct CardGrid: Layout {
    var minWidth: CGFloat = 270
    var spacing: CGFloat = 12
    /// While a card is dragged (ProfileCards): which one, how far, and where it lands.
    var dragged: Int? = nil
    var offset: CGSize = .zero
    var landing: ProfileDragLanding? = nil

    /// A usable width: SwiftUI also asks with no width or an infinite one (e.g. inside a scroll view while it
    /// measures), which can't be turned into a number of columns; then it's the width of up to three cards.
    private func usable(_ width: CGFloat?, count: Int) -> CGFloat {
        Self.usable(width, count: count, minWidth: minWidth, spacing: spacing)
    }
    static func usable(_ width: CGFloat?, count: Int, minWidth: CGFloat, spacing: CGFloat) -> CGFloat {
        guard let width, width.isFinite, width > 0 else {
            let n = CGFloat(max(1, min(count, 3)))
            return n * minWidth + (n - 1) * spacing
        }
        return width
    }

    /// How many cards a row holds at `width` (the dashboard's rows, and so its slots: ProfileCards, CardSlots).
    static func columns(_ width: CGFloat?, count: Int, minWidth: CGFloat, spacing: CGFloat) -> Int {
        let width = usable(width, count: count, minWidth: minWidth, spacing: spacing)
        let fit = ((width + spacing) / (minWidth + spacing)).rounded(.down)
        // empty columns stay empty, so a single card keeps a column's width instead of filling the window
        return max(1, fit.isFinite ? Int(min(fit, 1000)) : 1)
    }

    /// `lead`: the capacity card in the first place (Settings ▸ General ▸ Capacity ▸ On the Dashboard ▸ First card). It is a card of the grid
    /// without being one of the profiles' cards: it takes the first column's place and the cards follow it, it can't be dragged, and it
    /// never counts among the cards a drag moves.
    private func grid(_ subviews: [LayoutSubview], lead: LayoutSubview?, width rawWidth: CGFloat) -> (cols: Int, colWidth: CGFloat, heights: [CGFloat]) {
        let all = (lead.map { [$0] } ?? []) + subviews
        let width = usable(rawWidth, count: all.count)
        let cols = Self.columns(width, count: all.count, minWidth: minWidth, spacing: spacing)
        let colWidth = (width - CGFloat(cols - 1) * spacing) / CGFloat(cols)
        let heights = stride(from: 0, to: all.count, by: cols).map { start in
            all[start..<min(start + cols, all.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: colWidth, height: nil)).height }.max() ?? 0
        }
        return (cols, colWidth, heights)
    }

    /// The cards, not the drop socket shown while one is dragged, and not the capacity card in the first place.
    private func cards(_ subviews: Subviews) -> [LayoutSubview] { subviews.filter { !$0[ProfileDragSocket.self] && !$0[CapacityLead.self] } }
    private func lead(_ subviews: Subviews) -> LayoutSubview? { subviews.first { $0[CapacityLead.self] } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let cards = cards(subviews), lead = lead(subviews)
        let width = usable(proposal.width, count: cards.count + (lead == nil ? 0 : 1))
        let g = grid(cards, lead: lead, width: width)
        var height = g.heights.reduce(0, +) + CGFloat(max(0, g.heights.count - 1)) * spacing
        if dragged != nil {     // the rows around where a dragged card lands can stand taller: room for them
            let heights = cards.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
            let leadHeight = lead.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
            let plan = ProfileDragPlan(count: cards.count, dragged: dragged, offset: offset,
                                       arrange: Self.arrange(heights, lead: leadHeight, cols: g.cols, colWidth: g.colWidth, spacing: spacing,
                                                             in: CGRect(x: 0, y: 0, width: width, height: height)))
            height = max(height, (plan.frames + [plan.socket ?? .zero]).map(\.maxY).max() ?? 0)
        }
        return CGSize(width: width, height: height)
    }

    /// The cards in `order`, with the capacity card (its height, if there is one) before them in the first place.
    static func arrange(_ heights: [CGFloat], lead: CGFloat?, cols: Int, colWidth: CGFloat, spacing: CGFloat, in bounds: CGRect) -> ([Int]) -> [CGRect] {
        guard let lead else { return arrange(heights, cols: cols, colWidth: colWidth, spacing: spacing, in: bounds) }
        let all = arrange([lead] + heights, cols: cols, colWidth: colWidth, spacing: spacing, in: bounds)
        return { order in Array(all([0] + order.map { $0 + 1 }).dropFirst()) }
    }

    /// The cards in `order`, row by row: a column's width each, every card in a row the row's tallest height.
    static func arrange(_ heights: [CGFloat], cols: Int, colWidth: CGFloat, spacing: CGFloat, in bounds: CGRect) -> ([Int]) -> [CGRect] {
        { order in
            var out: [CGRect] = [], y = bounds.minY
            for start in stride(from: 0, to: order.count, by: cols) {
                let row = order[start..<min(start + cols, order.count)]
                let h = row.map { heights[$0] }.max() ?? 0
                for (c, _) in row.enumerated() {
                    out.append(CGRect(x: bounds.minX + CGFloat(c) * (colWidth + spacing), y: y, width: colWidth, height: h))
                }
                y += h + spacing
            }
            return out
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cards = cards(subviews), lead = lead(subviews)
        let g = grid(cards, lead: lead, width: bounds.width)
        let heights = cards.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
        let leadHeight = lead.map { $0.sizeThatFits(ProposedViewSize(width: g.colWidth, height: nil)).height }
        // without a drag, the cards in their order; while one is dragged, the others around where it lands
        let plan = ProfileDragPlan(count: cards.count, dragged: dragged, offset: offset,
                                   arrange: Self.arrange(heights, lead: leadHeight, cols: g.cols, colWidth: g.colWidth, spacing: spacing, in: bounds))
        plan.place(cards, socket: subviews.first { $0[ProfileDragSocket.self] }, landing: landing)
        // the capacity card keeps the first place: as tall as the first row's tallest card
        if let lead, let leadHeight {
            let first = Self.arrange([leadHeight] + heights, cols: g.cols, colWidth: g.colWidth, spacing: spacing, in: bounds)(Array(0...heights.count))[0]
            lead.place(at: first.origin, proposal: ProposedViewSize(first.size))
        }
    }
}
