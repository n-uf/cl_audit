// Profile order: the order of the profiles in accounts.json is the one order every list of profiles follows: the
// dashboard's cards and its profile keys, the launcher and its ⌘1, ⌘2…, the menu bar icons, the widget, the usage
// history (charts, legend, CSV), cl_audit's Dock menu and the agent. It changes by dragging a profile's tile in the
// Settings tile bar (General stays first, ＋ last), or its card or its key on the dashboard, and is saved as it's dropped.
// No separate setting: a
// profile file from before keeps its order. The Dock icons stay where they are in the Dock; the Dock is macOS's, and
// they're moved there by hand. (The dragging itself and the lists are audit_ui's: ProfileDrag.swift, ProfileOrderViews.swift.)

import AppKit
import audit_ui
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
    /// The profiles file changed: a new order, or a profile disabled or enabled, shows on the dashboard (cards, profile keys,
    /// history) and in the launcher right away, not at the next 10-second look.
    func followOrder() {
        let list = Store.load(), ids = list.map(\.id)
        // (nothing to follow while neither was ever shown: they read the file as they open)
        if !model.order.isEmpty, Set(ActiveProfiles.enabled(list).map(\.id)) != Set(model.rows.map(\.id)) {
            Animated.change(still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { model.reload() }
            stats.reload()
            if paletteShown { week.reload(hidden: model.hidden) }
            return
        }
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

// MARK: - The lists that are dragged (audit_ui's), on the app's profiles

extension ProfileTiles {
    /// The tile bar's tiles.
    init(model: SettingsModel) {
        self.init(live: LiveValue([model]) { model.accounts.map(\.id) }, move: { model.moveProfile($0, to: $1) }, step: { model.stepProfile($0, by: $1) }) { id in
            if let a = model.accounts.first(where: { $0.id == id }) { AccountTile(entry: a, selected: a.id == model.selection, model: model) }
        }
    }
}

extension LauncherModel {
    /// A profile dropped on the dashboard (a card among the shown cards, a key among the strip's keys): `to` is its place
    /// among `shown`, and the others, hidden and disabled ones included, keep their places. The rows take the new order at once (no
    /// wait for the file) and `save` saves it with the tile bar's own save. The new order, or nil when nothing moved.
    @discardableResult
    func move(_ id: String, to: Int, among shown: [String], save: ([String]) -> Void) -> [String]? {
        // (every profile in order, the disabled ones too, as the last look had them)
        let all = Set(order).isSuperset(of: rows.map(\.id)) ? order : rows.map(\.id)
        let ids = ProfileOrder.moving(id, to: to, among: shown, in: all)
        guard ids != all else { return nil }
        order = ids
        rows = ProfileOrder.apply(ids, to: rows, id: \.id)
        save(ids)
        return ids
    }
}
