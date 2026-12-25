// ActiveProfiles: which profiles cl_audit works for. A profile can be turned off (Settings ▸ the profile ▸ Profile ▸ Enabled,
// AccountEntry.enabled). It stays in the profiles file with everything set for it, and Settings keeps its tile and its page;
// nothing else shows it, reads it or alerts about it until it is on again.
//
// Pure: a list in, an answer out. Two lists follow from the one file, and which one a place takes is what matters here:
//   - `enabled`: every place that reads, shows, counts or alerts (the agent's readers, the menu bar, the Dock menu, the Dashboard,
//     the launcher, the history, capacity, the widget);
//   - the whole list (Store.load): every place that asks whose something on the disk is (the clean-up, the storage measurement, the
//     backups' retention, Uninstall, one folder per profile). There a disabled profile is a profile like any other, so nothing of
//     its own is ever taken for a removed profile's.
//
// Nothing outside cl_audit's own profiles file says it: the shared readings (readings/v2) other programs take stay as they are.

import Foundation

enum ActiveProfiles {
    /// The enabled profiles, in the profiles' order.
    static func enabled(_ list: [AccountEntry]) -> [AccountEntry] { list.filter(\.enabled) }

    /// There are profiles, and every one is disabled: said as that, never as "no profile yet" (the first-run page).
    static func allDisabled(_ list: [AccountEntry]) -> Bool { !list.isEmpty && !list.contains(where: \.enabled) }

    /// Which profile a place that works on one takes.
    enum Pick: Equatable {
        /// There is no profile at all (first run).
        case none
        case allDisabled
        case profile(String)
    }

    /// `wanted` while it is enabled. A disabled one gives way to the next enabled profile after it in the order, going round to the
    /// first; one that isn't there (or nil) to the first enabled one.
    static func pick(_ wanted: String?, in list: [AccountEntry]) -> Pick {
        guard !list.isEmpty else { return .none }
        let from = wanted.flatMap { w in list.firstIndex { $0.id == w } } ?? 0
        guard let e = (list[from...] + list[..<from]).first(where: \.enabled) else { return .allDisabled }
        return .profile(e.id)
    }

    // MARK: the agent's readers

    /// What the agent does with its readers when the profiles file changed.
    struct ReaderPlan: Equatable {
        /// Disabled: their readers stop, and all that is kept for them stays (the record, the alert marks, the limit history).
        var stop: [String] = []
        /// Removed from the file: what is kept for them goes too.
        var forget: [String] = []
        /// The profiles that have a reader, in order.
        var read: [String] = []
        /// The disabled ones: known, not read.
        var resting: Set<String> = []
    }

    /// `reading`: the profiles with a reader now; `resting`: the ones known to be disabled at the last look.
    static func readers(_ list: [AccountEntry], reading: Set<String>, resting: Set<String>) -> ReaderPlan {
        let ids = Set(list.map(\.id)), off = Set(list.filter { !$0.enabled }.map(\.id))
        return ReaderPlan(stop: reading.intersection(off).sorted(), forget: reading.union(resting).subtracting(ids).sorted(),
                          read: enabled(list).map(\.id), resting: off)
    }

    // MARK: the words

    static let allDisabledTitle = "All profiles disabled"
    static let allDisabledDetail = "cl_audit reads nothing and sends no alerts. Turn a profile on in Settings: everything set for it is kept."
}

extension Store {
    /// The enabled profiles, for every place that shows or reads them. ([] with none enabled as with no file: where the two are
    /// told apart, ActiveProfiles.allDisabled asks the whole list.)
    static func active() -> [AccountEntry] { ActiveProfiles.enabled(load()) }
}
