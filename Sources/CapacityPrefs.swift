// CapacityPrefs: what only the person knows or chooses for "Capacity across accounts" (docs/design/capacity-widget-sketch.html),
// kept in UserDefaults like DashboardPrefs but as one Codable, versioned value, so a later stage's Settings
// card and the agent read the same bytes:
//
// - the compared plan (100% is one full week of it: Ultra by default);
// - per account, keyed by the account (`Capacity.key`: account id and organisation, the deduped seat), never by profile: the
//   price, whether it is cancelled, whether it counts in Capacity at all (`excluded`), and a renewal date that overrides the estimate (for a cancelled account it is the date it
//   ends). Nothing on the Mac carries a price or a cancellation. This is the single store: Settings' Billing list, the
//   Dashboard's panel and the account's own page all edit these fields (a price left unset is the plan's list price:
//   Capacity.defaultPrice, stored as nothing);
//   With their history, and where each came from, they are also in the subscription register (SubscriptionRegister.swift), which is
//   made from these fields and writes them back here (`excluded` is this Mac's policy there too, no fact about the plan);
// - where the Dashboard shows the capacity card (`Capacity.Placement`; the Dashboard stage reads it);
// - whether the launcher shows the capacity block;
// - when the menu bar item shows (always, only when little is left, off) and the level that means "little" (a percent of the
//   compared plan's week; the item lights up below it). Version 2.
//
// Foundation only (no view), so the agent can read it. The agent is another process with its own preferences: it reads the
// app's domain (`UserDefaults(suiteName: Installer.managerID)`, as ClaudeStatusSetting does), which `CapacityPrefsStore.defaults`
// picks by the process. The Capacity widget is sandboxed: it can read neither these nor Claude's files, so the agent works the
// model out and writes what the widget draws to its own folder (CapacityWidgetWriter).
//
// Versioned: `version` is written with the value and only ever gains fields (optional or defaulted); a value from an older
// build decodes with the new fields at their defaults, a value from a newer one keeps what this build knows, and a field
// holding something this build doesn't know (a placement it has no name for) is read as its default, never as a failure.

import Foundation

extension Capacity {
    /// The plan whose full week is 100%. A plan's size is its weekly multiple of Pro's week (Ultra 10×, Max 5×, Pro 1×;
    /// see `Capacity.weeklyMultiple(tierNumber:)` for the sources and the old "Max 20x" name).
    enum ComparedPlan: String, Codable, CaseIterable, Equatable {
        case ultra, max, pro

        var weeklyMultiple: Double { self == .ultra ? 10 : self == .max ? 5 : 1 }
        var title: String { self == .ultra ? "Ultra" : self == .max ? "Max" : "Pro" }
    }

    /// Where the Dashboard shows the capacity card (the next stage draws it).
    enum Placement: String, Codable, CaseIterable, Equatable {
        case top, firstCard, aboveHistory, topStrip, off

        /// As Settings ▸ General ▸ Capacity words it.
        var title: String {
            switch self {
            case .top: return "Top of the Dashboard"
            case .firstCard: return "First card"
            case .aboveHistory: return "Above usage history"
            case .topStrip: return "Top panel"
            case .off: return "Off"
            }
        }
    }

    /// When the menu bar item (the total and the next reset) shows.
    enum MenuBarItem: String, Codable, CaseIterable, Equatable {
        case always, whenLow, off

        var title: String {
            switch self {
            case .always: return "Always"
            case .whenLow: return "Only when little is left"
            case .off: return "Off"
            }
        }
    }

    /// "Ultra = 100% · Max = 50% · Pro = 10%": what each plan's full week is worth, against the compared plan.
    static func planSizesLine(compared: ComparedPlan) -> String {
        func percent(_ p: ComparedPlan) -> String { "\(Int((p.weeklyMultiple / compared.weeklyMultiple * 100).rounded()))%" }
        return "Ultra = \(percent(.ultra)) · Max = \(percent(.max)) · Pro = \(percent(.pro))"
    }
}

struct CapacityPrefs: Codable, Equatable {
    /// The shape this build writes.
    static let currentVersion = 2
    /// Posted by the app (a distributed notice) when the capacity choices are saved, so the agent follows at once.
    static let changeNote = NoticeNames.app("capacity-prefs")

    /// The menu bar item's level: a percent of the compared plan's week, from 1 to 999 (the total can pass 100%).
    static let menuBarLevels = 1...999
    static let defaultMenuBarBelow = 30

    /// What the person says about one account.
    struct AccountPrefs: Codable, Equatable {
        /// What the plan costs a month (in the credits' currency; the app makes no conversion). nil: not told.
        var price: Double?
        /// The plan was cancelled: it ends at `renewal` (or at the estimated next renewal) and leaves the totals then.
        var cancelled = false
        /// The next renewal date, where the estimate (the subscription's day each month) is off. Later months follow its day.
        /// For a cancelled account: the day it ends. For a plan the record says is not billed (billingType "none" with a plan
        /// shown: a gift or a promotion, Capacity.Payment.Kind.notBilled): the day that plan ends (its term isn't known, so
        /// it is never estimated). The same field, so the editors need no other.
        var renewal: Date?
        /// When Cancelled was switched on (set by `CapacityPrefs.setCancelled`, never typed). A cancelled plan with no typed
        /// end ends on the first renewal day after this moment, so its end stays put as time passes.
        var cancelledAt: Date?
        /// The person switched "capacity" off for this account (Settings ▸ Billing): it is left out of every Capacity total
        /// (`Capacity.Exclusion.byYou`). Money is untouched by it: the plan still counts in the month's total.
        var excluded = false

        init(price: Double? = nil, cancelled: Bool = false, renewal: Date? = nil, cancelledAt: Date? = nil, excluded: Bool = false) {
            self.price = price; self.cancelled = cancelled; self.renewal = renewal; self.cancelledAt = cancelledAt; self.excluded = excluded
        }

        private enum Keys: String, CodingKey { case price, cancelled, renewal, cancelledAt, excluded }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            price = (try? c.decodeIfPresent(Double.self, forKey: .price)).flatMap { $0 }.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            cancelled = (try? c.decodeIfPresent(Bool.self, forKey: .cancelled)).flatMap { $0 } ?? false
            renewal = (try? c.decodeIfPresent(Date.self, forKey: .renewal)).flatMap { $0 }
            cancelledAt = (try? c.decodeIfPresent(Date.self, forKey: .cancelledAt)).flatMap { $0 }
            excluded = (try? c.decodeIfPresent(Bool.self, forKey: .excluded)).flatMap { $0 } ?? false
        }

        /// The billing state as the three editors (Settings' Billing list, the Dashboard's panel, the account's page) say it:
        /// Active (the default) or Cancelled, in which case `renewal` is the end date. "Ended" is derived, never stored
        /// (Capacity.Payment.Kind.ended). Read-only: `CapacityPrefs.setCancelled` is the one way to change it.
        enum State: String, Equatable { case active, cancelled }
        var state: State { cancelled ? .cancelled : .active }

        /// Says nothing (the defaults): such an entry isn't kept.
        var isEmpty: Bool { price == nil && !cancelled && renewal == nil && !excluded }
    }

    var version = CapacityPrefs.currentVersion
    var compared: Capacity.ComparedPlan = .ultra
    /// By account key (`Capacity.key`), the accounts the person said something about.
    var accounts: [String: AccountPrefs] = [:]
    var placement: Capacity.Placement = .top
    /// The capacity block on top of the launcher.
    var launcherBlock = true
    /// When the menu bar item shows, and below which total (percent of the compared plan's week) it counts as "little left".
    var menuBar: Capacity.MenuBarItem = .always
    var menuBarBelow = CapacityPrefs.defaultMenuBarBelow

    init() {}

    private enum Keys: String, CodingKey { case version, compared, accounts, placement, launcherBlock, menuBar, menuBarBelow }
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)).flatMap { $0 } ?? Self.currentVersion
        compared = (try? c.decodeIfPresent(Capacity.ComparedPlan.self, forKey: .compared)).flatMap { $0 } ?? .ultra
        // each account on its own: an entry that isn't an object (or is garbled) is dropped, the others stay
        // (a field this build doesn't know, from a newer one, isn't kept when the prefs are saved again)
        if let nested = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: .accounts) {
            for k in nested.allKeys {
                if let p = try? nested.decode(AccountPrefs.self, forKey: k), !p.isEmpty { accounts[k.stringValue] = p }
            }
        }
        placement = (try? c.decodeIfPresent(Capacity.Placement.self, forKey: .placement)).flatMap { $0 } ?? .top
        launcherBlock = (try? c.decodeIfPresent(Bool.self, forKey: .launcherBlock)).flatMap { $0 } ?? true
        menuBar = (try? c.decodeIfPresent(Capacity.MenuBarItem.self, forKey: .menuBar)).flatMap { $0 } ?? .always
        menuBarBelow = (try? c.decodeIfPresent(Int.self, forKey: .menuBarBelow)).flatMap { $0 }.flatMap { Self.menuBarLevels.contains($0) ? $0 : nil }
            ?? Self.defaultMenuBarBelow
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

    /// Switches Cancelled on or off for an account: every editor goes through this, so `cancelledAt` is always set the same
    /// way. On (it wasn't): `cancelledAt` is `now`; switching it on again while it is on changes nothing. Off: the state and
    /// the moment are cleared; a typed `renewal` stays (it is still valid as the next renewal). It has no effect on a plan
    /// the record says is not billed (billingType "none", Capacity.Payment.Kind.notBilled): the money ignores it there, and
    /// the editors don't show the switch for it.
    mutating func setCancelled(_ on: Bool, key: String, now: Date) {
        update(key) { p in
            if on {
                if !p.cancelled || p.cancelledAt == nil { p.cancelledAt = now }
                p.cancelled = true
            } else {
                p.cancelled = false; p.cancelledAt = nil
            }
        }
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

    /// The app's own preference domain. Injectable: the checks point it at a suite of their own, so a run never touches the
    /// operator's real prefs (a suite lands in the real ~/Library/Preferences whatever the home is).
    static var domain = Installer.managerID
    /// The app's bundle identifier: the process whose bundle it is reads `.standard`.
    static let appID = Installer.managerID

    enum Source: Equatable {
        case standard
        case suite(String)
    }

    /// Which preferences a process reads (pure): the app itself its own (`.standard`), any other process (the agent, a
    /// helper) the app's domain, as ClaudeStatusSetting does.
    static func source(bundleID: String?, appID: String, domain: String) -> Source {
        bundleID == appID ? .standard : .suite(domain)
    }

    /// The preferences this process reads. (The widget is sandboxed and reads neither these nor Claude's files: a later
    /// stage has the app write a snapshot of the model for it to ~/Library/Application Support/usage-n-uf/.)
    static var defaults: UserDefaults {
        switch source(bundleID: Bundle.main.bundleIdentifier, appID: appID, domain: domain) {
        case .standard: return .standard
        case .suite(let name): return UserDefaults(suiteName: name) ?? .standard
        }
    }

    /// The prefs in `defaults`, or the defaults when none are kept or the bytes aren't ours. Read-only: the agent loads these
    /// too, and a load never writes.
    static func load(_ defaults: UserDefaults) -> CapacityPrefs {
        guard let data = defaults.data(forKey: key), let p = try? decoder().decode(CapacityPrefs.self, from: data) else { return CapacityPrefs() }
        return p
    }

    /// The prefs this process reads (`defaults`).
    static func load() -> CapacityPrefs { load(defaults) }

    /// Keeps `p` where this process reads them (`defaults`).
    static func save(_ p: CapacityPrefs) { save(p, to: defaults) }

    /// Keeps `p` (written in this build's version) in `defaults`.
    static func save(_ p: CapacityPrefs, to defaults: UserDefaults) {
        var p = p
        p.version = CapacityPrefs.currentVersion
        if let data = try? encoder().encode(p) { defaults.set(data, forKey: key) }
    }
}
