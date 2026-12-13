// Profile order: the order of the profiles in accounts.json is the one order every list of profiles follows: the
// dashboard's cards and its profile keys, the launcher and its ⌘1, ⌘2…, the menu bar icons, the widget, the usage
// history (charts, legend, CSV), cl_audit's Dock menu and the agent. It changes by dragging a profile's tile in the
// Settings tile bar (General stays first, ＋ last), or its card or its key on the dashboard, and is saved as it's dropped.
// No separate setting: a
// profile file from before keeps its order. The Dock icons stay where they are in the Dock; the Dock is macOS's, and
// they're moved there by hand.

import cl_ui
import SwiftUI
import WidgetKit

enum ProfileOrder {
    /// `list` in the order of `ids`; profiles `ids` doesn't name keep their own order after them.
    static func apply<T>(_ ids: [String], to list: [T], id: (T) -> String) -> [T] {
        let rank = ranks(ids)
        return list.enumerated().sorted { a, b in
            let ra = rank[id(a.element)] ?? Int.max, rb = rank[id(b.element)] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    static func apply(_ ids: [String], to list: [AccountEntry]) -> [AccountEntry] { apply(ids, to: list, id: \.id) }

    /// A move made in a list that leaves some profiles out (the dashboard's shown cards), as a new order of `all`:
    /// the profile goes just before the shown one it now stands in front of (after the one before it, at the end);
    /// the others, hidden ones included, keep their places.
    static func moving(_ id: String, to index: Int, among shown: [String], in all: [String]) -> [String] {
        let now = moving(id, to: index, in: shown)
        // put back where it was: no new order (a hidden profile before it mustn't make one)
        guard now != shown, let k = now.firstIndex(of: id) else { return all }
        var out = all.filter { $0 != id }
        if k + 1 < now.count, let j = out.firstIndex(of: now[k + 1]) { out.insert(id, at: j) }
        else if k > 0, let j = out.firstIndex(of: now[k - 1]) { out.insert(id, at: j + 1) }
        else { return all }
        return out
    }

    /// `ids` with `id` moved to `index`, counted in the list without it.
    static func moving(_ id: String, to index: Int, in ids: [String]) -> [String] {
        guard let from = ids.firstIndex(of: id) else { return ids }
        var out = ids
        out.remove(at: from)
        out.insert(id, at: min(max(index, 0), out.count))
        return out
    }

    /// Each id's place, for putting other things (chart bars, CSV rows) in profile order.
    static func ranks(_ ids: [String]) -> [String: Int] {
        Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Whether the ids both lists have are in another order in `now` than in `before` (a profile added or removed
    /// alone isn't a new order).
    static func reordered(from before: [String], to now: [String]) -> Bool {
        let a = Set(before), b = Set(now)
        return before.filter(b.contains) != now.filter(a.contains)
    }
}

// MARK: - Saving a new order

extension SettingsModel {
    /// Moves a profile to `index` among the profiles and saves the order at once: the file is read fresh and only its
    /// order changes, so nothing saved elsewhere meanwhile is lost. Everything that lists the profiles follows; the
    /// Dock is left alone.
    func moveProfile(_ id: String, to index: Int) {
        setOrder(ProfileOrder.moving(id, to: index, in: accounts.map(\.id)))
    }

    /// The one save behind every move (the tile bar's, the dashboard's cards'): the profiles in the order of `wanted`
    /// (any it doesn't name after them, as they are). False when that order isn't what's saved now.
    @discardableResult
    func setOrder(_ wanted: [String]) -> Bool {
        let before = accounts.map(\.id)
        let ids = ProfileOrder.apply(wanted, to: accounts).map(\.id)
        guard ids != before else { return true }
        // nothing saved yet (the first setup, before Apply): the order goes with the rest when Apply saves
        guard !saved.isEmpty else { accounts = ProfileOrder.apply(ids, to: accounts); return false }
        do { try Store.edit { ProfileOrder.apply(ids, to: $0) } }
        catch { message = "Couldn't save: \(PlainWords.why(error))"; return false }
        takeInOutsideChanges()                       // the file as saved, with any change made here kept on top
        accounts = ProfileOrder.apply(ids, to: accounts)
        showSaved("order")
        WidgetCenter.shared.reloadAllTimelines()     // placed widgets redraw now, not at their next look in 5 min
        return true
    }

    /// One place left or right (VoiceOver's Move left / Move right).
    func stepProfile(_ id: String, by step: Int) {
        guard let i = accounts.firstIndex(where: { $0.id == id }), accounts.indices.contains(i + step) else { return }
        moveProfile(id, to: i + step)
    }
}

// MARK: - The others follow it at once

extension ManagerUI {
    /// The profiles file changed: a new order shows on the dashboard (cards, profile keys, history) and in the
    /// launcher right away, not at the next 10-second look.
    func followOrder() {
        let ids = Store.load().map(\.id)
        guard ProfileOrder.reordered(from: model.rows.map(\.id), to: ids)
                || ProfileOrder.reordered(from: stats.accounts.map(\.id), to: ids) else { return }
        model.reload()
        // a scan under way would bring back the order it started with: start it again instead
        if stats.loading { stats.reload() } else { stats.follow(ids) }
    }
}

extension StatsModel {
    /// The same profiles in a new order (the charts' colours, the legend, the CSV), without reading the session files
    /// again.
    func follow(_ ids: [String]) {
        let sorted = ProfileOrder.apply(ids, to: accounts)
        guard sorted.map(\.id) != accounts.map(\.id) else { return }
        objectWillChange.send()
        accounts = sorted
    }
}

/// The agent's menu bar icons stand in the profile order, left to right (the Settings tile bar's), and that order wins
/// over a ⌘-drag in the menu bar. macOS places an icon by its autosave name: it puts it back where it was, whatever
/// order the icons are created in, and an icon it has no place for goes leftmost. On macOS 26 and later the system's
/// MenuBarAgent keeps those places itself, out of the app's reach (nothing in the app's defaults, so writing the
/// "NSStatusItem Preferred Position <name>" defaults places nothing there; seen on 27.2). So the icons are put up again,
/// under a new round's names (which macOS has no place for), from the last profile to the first, whenever they would
/// stand out of order: a new icon (it would land leftmost), a new order, or an icon seen elsewhere on a later look (a
/// ⌘-drag, or a place macOS remembered from before). An icon going away leaves the others in order. Never while a
/// mouse button or ⌘ is down or an icon's menu is open (MenuBarItems), and at most 3 rounds in a row for icons seen out
/// of order: after that a ⌘-drag stays until the list changes. The Capacity item is the last of them (`sequence`), so it is put up first
/// where new icons go leftmost and last where they go rightmost, and stands right of the profiles' icons either way.
enum MenuBarOrder {
    private static let key = "menuBarProfileOrder"
    private static let roundKey = "menuBarProfileOrderRound"
    private static let rightmostKey = "menuBarNewIconsRightmost"

    /// Where an icon stands: its screen (an index into NSScreen.screens) and its left edge.
    struct Place: Equatable {
        var screen: Int
        var minX: CGFloat
    }

    /// The order the icons are put up in: the profiles with a menu bar icon, in profile order, then the Capacity item (CapacityBarItem.id)
    /// when it is on. It always stands after the last profile's icon, whenever the icons are put up again, and it takes no place among the
    /// profiles: the order the person made by dragging profile tiles is the profiles' own and is never changed here. With no profile icon
    /// the item stands alone; with no profile at all the caller asks for none (an empty list is never stored as the order).
    static func sequence(profiles ids: [String], capacity: Bool) -> [String] { capacity ? ids + [CapacityBarItem.id] : ids }

    /// Whether the icons need putting up again for `ids` (the profiles with a menu bar icon, in profile order), given the
    /// ones put up `before`: one added, or a new order. One only gone, or the first time (nothing kept), is not.
    static func needsRound(before: [String]?, now ids: [String]) -> Bool {
        guard let before, !before.isEmpty else { return false }
        return before.filter(ids.contains) != ids
    }

    /// Remembers `ids` and says whether they need a new round (needsRound), counting it when they do. An empty list (no
    /// icon on, or the profiles not read yet) is never kept, so the list read afterwards isn't taken for new icons.
    static func changed(_ ids: [String], defaults: UserDefaults = .standard) -> Bool {
        guard !ids.isEmpty else { return false }
        let before = defaults.stringArray(forKey: key)
        if before != ids { defaults.set(ids, forKey: key) }
        guard needsRound(before: before, now: ids) else { return false }
        nextRound(defaults)
        return true
    }

    /// The names' round: 0 until the icons are first put up again, then one more each time.
    static func round(_ defaults: UserDefaults = .standard) -> Int { defaults.integer(forKey: roundKey) }
    static func nextRound(_ defaults: UserDefaults = .standard) { defaults.set(round(defaults) + 1, forKey: roundKey) }

    /// Whether this Mac puts a new icon rightmost rather than leftmost (learnt by `flipDirection`; false until then).
    static func newIconsRightmost(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: rightmostKey) }
    static func flipDirection(_ defaults: UserDefaults = .standard) { defaults.set(!newIconsRightmost(defaults), forKey: rightmostKey) }

    /// The icons to put up, in the order they are made, each with its autosave name: the last profile first, since each
    /// new icon goes leftmost, so they read in profile order (the first first when new icons go rightmost). Names:
    /// "cl_audit <id>" in round 0, then "cl_audit <round>.<place> <id>" (place: its index among the icons, two digits, so
    /// the names sort in the order too).
    static func plan(_ ids: [String], round: Int, rightmost: Bool = false) -> [(id: String, name: String)] {
        let made = Array(ids.enumerated())
        return (rightmost ? made : made.reversed()).map { ($0.element, name($0.element, place: $0.offset, round: round)) }
    }

    static func name(_ id: String, place: Int, round: Int) -> String {
        round == 0 ? "cl_audit \(id)" : "cl_audit \(round).\(String(format: "%02d", place)) \(id)"
    }

    /// The icons on each screen, left to right, each screen's in the profile order's terms (only icons with a place).
    private static func rows(_ ids: [String], _ places: [String: Place]) -> [(here: [String], shown: [String])] {
        Set(places.values.map(\.screen)).sorted().map { s in
            let here = ids.filter { places[$0]?.screen == s }
            return (here, here.sorted { (places[$0]?.minX ?? 0) < (places[$1]?.minX ?? 0) })
        }
    }

    /// Whether the icons stand out of the profile order: on any screen, the icons placed there don't read left to right
    /// in it. Icons on different screens aren't compared; one with no place (not shown, off every screen) is left out.
    static func outOfOrder(_ ids: [String], places: [String: Place]) -> Bool {
        rows(ids, places).contains { $0.shown != $0.here }
    }

    /// Whether the icons stand exactly the wrong way round: every screen with two or more of them reads in the reverse
    /// order, and there is one. Seen right after a round, new icons go rightmost on this Mac.
    static func reversed(_ ids: [String], places: [String: Place]) -> Bool {
        let rows = rows(ids, places).filter { $0.here.count >= 2 }
        return !rows.isEmpty && rows.allSatisfy { $0.shown == $0.here.reversed() }
    }

    /// The defaults macOS keeps (before macOS 26) for an icon by its autosave name.
    static let keyPrefixes = ["NSStatusItem Preferred Position ", "NSStatusItem Visible "]

    /// Of `keys`, cl_audit's own icons' keys whose name isn't in `keep` (older rounds, profiles gone).
    static func staleKeys(_ keys: [String], keep: [String]) -> [String] {
        let kept = Set(keep)
        return keys.filter { k in
            guard let p = keyPrefixes.first(where: { k.hasPrefix($0) }) else { return false }
            let name = String(k.dropFirst(p.count))
            return name.hasPrefix("cl_audit ") && !kept.contains(name)
        }
    }

    /// Removes the stale keys from this app's own defaults domain (never the global one), after a round.
    static func cleanStale(keep: [String], defaults: UserDefaults = .standard) {
        guard let domain = Bundle.main.bundleIdentifier, let own = defaults.persistentDomain(forName: domain) else { return }
        for k in staleKeys(Array(own.keys), keep: keep) { defaults.removeObject(forKey: k) }
    }
}

// MARK: - Dragging a profile: one engine for the tile bar's tiles and the dashboard's cards

/// A profile being dragged: which one, and how far the pointer has moved since it was picked up.
struct ProfileDrag: Equatable {
    var id: String
    var offset: CGSize
}

/// Where the dragged profile lands, as the last layout worked it out (read at the drop).
final class ProfileDragLanding { var index: Int? }

/// Marks the socket among a layout's subviews.
struct ProfileDragSocket: LayoutValueKey { static let defaultValue = false }

/// The drag itself, the same for a tile and a card: picked up after 4 pt (a click stays a click), measured in the
/// window's coordinates as the profile moves under the pointer, and on release moved to where the layout says it lands.
/// `state` is cleared by itself when the drag ends or is cut short (a menu opening, the window losing focus), so
/// nothing is left lifted, and only a drag that ends moves anything.
enum ProfileDragGesture {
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
    static let reset = Transaction(animation: .easeOut(duration: 0.18))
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
    var body: some View {
        WellShape(well: face.track, radius: radius)
            .overlay(LampStrip(color: FaceTheme.led.opacity(0.5)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The profiles' tiles in the tile bar, in their order. Drag one left or right: the others move aside, a lit socket
/// shows where it lands, and the drop saves the new order. A click still selects; right-click still offers Remove.
struct ProfileTiles: View {
    @ObservedObject var model: SettingsModel
    @GestureState(resetTransaction: ProfileDragGesture.reset) private var drag: ProfileDrag? = nil
    @State private var landing = ProfileDragLanding()
    /// Offscreen renders only: a tile shown mid-drag (never saved).
    static var renderDrag: ProfileDrag?

    var body: some View {
        let d = drag ?? Self.renderDrag
        let dragged = d.flatMap { d in model.accounts.firstIndex { $0.id == d.id } }
        ProfileTilesLayout(spacing: 8, dragged: dragged, offset: d?.offset ?? .zero, landing: landing) {
            if dragged != nil { DropSocket().layoutValue(key: ProfileDragSocket.self, value: true).zIndex(-1) }
            ForEach(model.accounts) { a in
                // lifted: a touch bigger, with a short shadow (the bar's scroll view leaves 3 pt above and below)
                AccountTile(entry: a, selected: a.id == model.selection, model: model)
                    .profileDragItem(lifted: d?.id == a.id, live: drag != nil, scale: 1.03, shadow: 2.5,
                                     gesture: ProfileDragGesture.make(a.id, state: $drag, enabled: model.accounts.count > 1,
                                                                      landing: landing) { id, to in model.moveProfile(id, to: to) },
                                     overOwnClicks: true) { model.stepProfile(a.id, by: $0) }
            }
        }
        .animation(.easeOut(duration: 0.16), value: d)
    }
}

/// The dashboard's profile cards, in the profiles' order. Drag a card by its body or header (never by one of its keys)
/// left, right, up or down: the others move aside, a lit socket shows where it lands, and the drop saves the new order
/// with the tile bar's own save, so everything follows the same way and the display says "Saved · order".
/// Hidden profiles keep their places: the card lands just before the shown card it's dropped in front of.
struct ProfileCards: View {
    @ObservedObject var model: LauncherModel
    let actions: LauncherActions
    /// The capacity card in the grid's first place (On the Dashboard ▸ First card): a card of the grid that is no profile's.
    var lead: AnyView? = nil
    @GestureState(resetTransaction: ProfileDragGesture.reset) private var drag: ProfileDrag? = nil
    @State private var landing = ProfileDragLanding()
    /// The grid's width, for how many cards a row holds and so each row's slots (CardSlots): the last one measured until
    /// this grid is measured; none yet, no slots (rather than guessed ones that change a frame later).
    @State private var width: CGFloat? = ProfileCards.lastWidth
    private static var lastWidth: CGFloat?
    /// Each card's head as drawn, so a row's strips start level (CardSlots.header).
    @State private var headers: [String: CGFloat] = ProfileCards.lastHeaders
    private static var lastHeaders: [String: CGFloat] = [:]       // the last ones measured, for a grid made again
    @Environment(\.face) private var face
    /// Offscreen renders only: a card shown mid-drag (never saved).
    static var renderDrag: ProfileDrag?
    static let minWidth: CGFloat = 352, spacing: CGFloat = 12

    var body: some View {
        let rows = model.shownRows, shown = rows.map(\.id)
        let d = drag ?? Self.renderDrag
        let dragged = d.flatMap { d in rows.firstIndex { $0.id == d.id } }
        // each card, its visual row's slots: the rows as the grid lays them out at this width, and while a card is dragged
        // in the order it would land in (the grid's last plan)
        let cols = CardGrid.columns(width, count: rows.count + (lead == nil ? 0 : 1), minWidth: Self.minWidth, spacing: Self.spacing)
        let own = Self.order(rows, dragged: dragged, landing: landing.index).map { r in var s = AccountCard.slots(r); s.header = headers[r.id] ?? 0; return s }
        let slots = width == nil ? [:]
            : Dictionary(CardSlots.rows(own, cols: cols, lead: lead != nil).map { ($0.card, $0) }, uniquingKeysWith: { a, _ in a })
        CardGrid(minWidth: Self.minWidth, spacing: Self.spacing, dragged: dragged, offset: d?.offset ?? .zero, landing: landing) {
            if let lead { lead.layoutValue(key: CapacityLead.self, value: true) }
            if dragged != nil {
                DropSocket(radius: face.moduleRadius).layoutValue(key: ProfileDragSocket.self, value: true).zIndex(-1)
            }
            ForEach(rows) { row in
                AccountCard(row: row, actions: actions)
                    .environment(\.cardSlots, slots[row.id])
                    .profileDragItem(lifted: d?.id == row.id, live: drag != nil, scale: 1.015, shadow: 9,
                                     gesture: ProfileDragGesture.make(row.id, state: $drag, enabled: rows.count > 1,
                                                                      landing: landing) { id, to in move(id, to: to, shown: shown) },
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

    /// `to`: the card's place among the shown cards.
    private func move(_ id: String, to: Int, shown: [String]) {
        model.move(id, to: to, among: shown, save: actions.moveProfile)
    }
}

extension LauncherModel {
    /// A profile dropped on the dashboard (a card among the shown cards, a key among the strip's keys): `to` is its place
    /// among `shown`, and the others, hidden ones included, keep their places. The rows take the new order at once (no
    /// wait for the file) and `save` saves it with the tile bar's own save. The new order, or nil when nothing moved.
    @discardableResult
    func move(_ id: String, to: Int, among shown: [String], save: ([String]) -> Void) -> [String]? {
        let all = rows.map(\.id)
        let ids = ProfileOrder.moving(id, to: to, among: shown, in: all)
        guard ids != all else { return nil }
        rows = ProfileOrder.apply(ids, to: rows, id: \.id)
        save(ids)
        return ids
    }
}

/// The dashboard's display after a card was dropped: "Saved · order" for a moment (the tile bar's own words, from the
/// same save), else what `content` says.
struct SavedOrderDisplay<Content: View>: View {
    let settings: SettingsModel?
    @ViewBuilder let content: Content
    var body: some View {
        if let settings { Watch(settings: settings, content: content) } else { content }
    }
    private struct Watch: View {
        @ObservedObject var settings: SettingsModel
        let content: Content
        var body: some View {
            if settings.savedNote == "order" {
                DisplayWindow(text: "Saved", dim: "· order", tone: .ok, height: TopStrip.height, fill: true)
                    .frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity)
            } else { content }
        }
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

/// The tile bar's ⓘ: what the order does, and what it leaves alone.
struct ProfileOrderInfo: View {
    var body: some View {
        InfoDot(text: "Drag a profile's tile left or right to change the order. On the dashboard, drag a profile's card, or its key in the top strip: it's the same order. The dashboard, the launcher (⌘1, ⌘2…), the menu bar icons, the widget, the usage history and the Dock menu follow it. It's saved when you let go.\nThe menu bar icons line up in the new order; ⌘-drag still moves them after.\nThe Dock icons stay where they are: the Dock is macOS's, so move them there. (With General ▸ Dock ▸ Keep in order on, cl_audit puts them in this order the next time it arranges the Dock: Arrange Dock, or adding, renaming or removing a profile.)")
    }
}
