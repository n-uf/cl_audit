// MenuBarOrder: the order the agent's menu bar icons stand in, and the names they are put up under (MenuBarItems.swift does the putting up).
// The order itself is the profiles' own (ProfileOrder.swift).

import Foundation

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

    /// Where an icon stands (MenuBarSlots.swift).
    typealias Place = MenuBarPlace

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
