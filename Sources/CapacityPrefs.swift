// CapacityPrefs: what only the person knows or chooses for "Capacity across accounts" (docs/design/capacity-widget-sketch.html),
// kept in UserDefaults like DashboardPrefs (Dashboard.swift) but as one Codable, versioned value, so a later stage's Settings
// card and the agent read the same bytes:
//
// - the compared plan (100% is one full week of it: Ultra by default);
// - per account, keyed by the account (`Capacity.key`: account id and organisation, the deduped seat), never by profile: the
//   price, whether it is cancelled, and a renewal date that overrides the estimate (for a cancelled account it is the date it
//   ends). Nothing on the Mac carries a price or a cancellation. This is the single store: Settings' Billing list, the
//   Dashboard's panel and the account's own page all edit these fields (a price left unset shows the plan's own where it has
//   one: Capacity.defaultPrice);
// - where the Dashboard shows the capacity card (`Capacity.Placement`; the Dashboard stage reads it);
// - whether the launcher shows the capacity block.
//
// Foundation only (no view), so the agent can read it. The agent is another process with its own preferences: it reads the
// app's domain (`UserDefaults(suiteName: Installer.managerID)`, as LimitHistory.historyOn does), which `load(_:)` takes.
//
// Versioned: `version` is written with the value and only ever gains fields (optional or defaulted); a value from an older
// build decodes with the new fields at their defaults, a value from a newer one keeps what this build knows, and a field
// holding something this build doesn't know (a placement it has no name for) is read as its default, never as a failure.

import Foundation

extension Capacity {
    /// The plan whose full week is 100%. A plan's size is its usage multiple (Ultra 20×, Max 5×, Pro 1×).
    enum ComparedPlan: String, Codable, CaseIterable, Equatable {
        case ultra, max, pro

        var multiple: Double { self == .ultra ? 20 : self == .max ? 5 : 1 }
        var title: String { self == .ultra ? "Ultra" : self == .max ? "Max" : "Pro" }
    }

    /// Where the Dashboard shows the capacity card (the next stage draws it).
    enum Placement: String, Codable, CaseIterable, Equatable {
        case top, firstCard, aboveHistory, topStrip, off
    }
}

struct CapacityPrefs: Codable, Equatable {
    /// The shape this build writes.
    static let currentVersion = 1

    /// What the person says about one account.
    struct AccountPrefs: Codable, Equatable {
        /// What the plan costs a month (in the credits' currency; the app makes no conversion). nil: not told.
        var price: Double?
        /// The plan was cancelled: it ends at `renewal` (or at the estimated next renewal) and leaves the totals then.
        var cancelled = false
        /// The next renewal date, where the estimate (the subscription's day each month) is off. Later months follow its day.
        /// For a cancelled account: the day it ends.
        var renewal: Date?

        init(price: Double? = nil, cancelled: Bool = false, renewal: Date? = nil) {
            self.price = price; self.cancelled = cancelled; self.renewal = renewal
        }

        private enum Keys: String, CodingKey { case price, cancelled, renewal }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            price = (try? c.decodeIfPresent(Double.self, forKey: .price)).flatMap { $0 }.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            cancelled = (try? c.decodeIfPresent(Bool.self, forKey: .cancelled)).flatMap { $0 } ?? false
            renewal = (try? c.decodeIfPresent(Date.self, forKey: .renewal)).flatMap { $0 }
        }

        /// The billing state as the three editors (Settings' Billing list, the Dashboard's panel, the account's page) say it:
        /// Active (the default) or Cancelled, in which case `renewal` is the end date. "Ended" is derived, never stored
        /// (Capacity.Payment.Kind.ended).
        enum State: String, Equatable { case active, cancelled }
        var state: State {
            get { cancelled ? .cancelled : .active }
            set { cancelled = newValue == .cancelled }
        }

        /// Says nothing (the defaults): such an entry isn't kept.
        var isEmpty: Bool { price == nil && !cancelled && renewal == nil }
    }

    var version = CapacityPrefs.currentVersion
    var compared: Capacity.ComparedPlan = .ultra
    /// By account key (`Capacity.key`), the accounts the person said something about.
    var accounts: [String: AccountPrefs] = [:]
    var placement: Capacity.Placement = .top
    /// The capacity block on top of the launcher.
    var launcherBlock = true

    init() {}

    private enum Keys: String, CodingKey { case version, compared, accounts, placement, launcherBlock }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)).flatMap { $0 } ?? Self.currentVersion
        compared = (try? c.decodeIfPresent(Capacity.ComparedPlan.self, forKey: .compared)).flatMap { $0 } ?? .ultra
        accounts = (try? c.decodeIfPresent([String: AccountPrefs].self, forKey: .accounts)).flatMap { $0 } ?? [:]
        placement = (try? c.decodeIfPresent(Capacity.Placement.self, forKey: .placement)).flatMap { $0 } ?? .top
        launcherBlock = (try? c.decodeIfPresent(Bool.self, forKey: .launcherBlock)).flatMap { $0 } ?? true
    }

    /// What is said about an account (by `Capacity.key`), or nothing.
    func account(_ key: String) -> AccountPrefs { accounts[key] ?? AccountPrefs() }

    /// Sets one account's prefs; an entry that says nothing is dropped.
    mutating func set(_ key: String, _ p: AccountPrefs) { accounts[key] = p.isEmpty ? nil : p }

    /// Changes one account's prefs in place.
    mutating func update(_ key: String, _ change: (inout AccountPrefs) -> Void) {
        var p = account(key)
        change(&p)
        set(key, p)
    }
}

/// Where the prefs are kept: one JSON value under one key.
enum CapacityPrefsStore {
    static let key = "capacityPrefs"

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.sortedKeys]
        return e
    }
    private static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }

    /// The prefs in `defaults`, or the defaults when none are kept or the bytes aren't ours.
    static func load(_ defaults: UserDefaults = .standard) -> CapacityPrefs {
        guard let data = defaults.data(forKey: key), let p = try? decoder().decode(CapacityPrefs.self, from: data) else { return CapacityPrefs() }
        return p
    }

    /// Keeps `p` (written in this build's version).
    static func save(_ p: CapacityPrefs, to defaults: UserDefaults = .standard) {
        var p = p
        p.version = CapacityPrefs.currentVersion
        if let data = try? encoder().encode(p) { defaults.set(data, forKey: key) }
    }
}
