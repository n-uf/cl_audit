// Profile order: the order of the profiles in accounts.json is the one order every list of profiles follows: the
// dashboard's cards and its profile keys, the launcher and its ⌘1, ⌘2…, the menu bar icons, the widget, the usage
// history (charts, legend, CSV), cl_audit's Dock menu and the agent. It changes by dragging a profile's tile in the
// Settings tile bar (General stays first, ＋ last), or its card or its key on the dashboard, and is saved as it's dropped.
// No separate setting: a
// profile file from before keeps its order. The Dock icons stay where they are in the Dock; the Dock is macOS's, and
// they're moved there by hand. (The dragging itself and the lists are audit_ui's: ProfileDrag.swift, ProfileOrderViews.swift;
// how the menu bar icons are kept in it: MenuBarOrder.swift.)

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
    /// Moves a tile (a profile's id, or a tool's key) to `index` among all the tiles and saves the order at once: each
    /// file is read fresh and only what says the order changes, so nothing saved elsewhere meanwhile is lost. Everything
    /// that lists the profiles follows; the Dock is left alone.
    func moveProfile(_ id: String, to index: Int) {
        setStripOrder(ProfileOrder.moving(id, to: index, in: stripIDs))
    }

    /// The one save behind every move of a Claude profile (the tile bar's, the dashboard's cards'): the profiles in the order of `wanted`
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
        let ids = stripIDs
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + step) else { return }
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

// MARK: - The lists that are dragged (audit_ui's), on the app's profiles

extension ProfileTiles {
    /// The tile bar's tiles: every profile, Claude's and the tools', in their one order.
    init(model: SettingsModel) {
        self.init(live: LiveValue([model]) { model.stripIDs }, move: { model.moveProfile($0, to: $1) }, step: { model.stepProfile($0, by: $1) }) { id in
            if let a = model.accounts.first(where: { $0.id == id }) { AccountTile(entry: a, selected: a.id == model.selection, model: model) }
            else if let t = ToolKeys.id(id).flatMap({ model.tool($0) }) { ToolTile(entry: t, model: model) }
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
        let current = listed.map(\.id)
        let all = Set(order).isSuperset(of: current) ? order : current
        let ids = ProfileOrder.moving(id, to: to, among: shown, in: all)
        guard ids != all else { return nil }
        order = ids
        rows = ProfileOrder.apply(ids, to: rows, id: \.id)
        tools = ProfileOrder.apply(ids, to: tools, id: \.id)
        save(ids)
        return ids
    }
}
