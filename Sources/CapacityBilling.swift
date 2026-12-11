// CapacityBilling: the app's side of Settings ▸ General ▸ Capacity and Billing, and of the account page's billing line. No view: it
// holds what the module's views (Modules/audit_ui/Billing*.swift, CapacitySettingsCard.swift) draw and says what their edits do.
//
// The one store is CapacityPrefs (CapacityPrefsStore, one value under one key). This object keeps one copy of it, one gathering of the
// profiles' values (`Capacity.inputs`, files: read when a card shows and when the profiles change, never in a body) and the model worked
// out from the two. It pushes the result into two things the views observe:
//   - `source`, the Billing rows, shared by every place that edits an account's billing (the Billing card, the account's own page and,
//     in the next stage, the Dashboard's panel): they all observe this one source, so an edit in one shows in the others at once;
//   - `choices`, the display choices of the Capacity card.
// An edit writes the prefs through CapacityPrefsStore at once and pushes the rows again. A change made elsewhere (another window, the
// agent, `defaults write`) comes in through UserDefaults' change notice and is pushed the same way; a push of rows equal to the ones
// held publishes nothing.
//
// Foundation and the module's values only (no view).

import audit_ui
import Foundation
import ProfileCore

final class CapacityBilling {
    #if CL_AUDIT_CHECKS
    /// A check build never touches the app's own preferences or the Mac's profiles: its own per-process domain and nothing gathered.
    static let shared: CapacityBilling = {
        CapacityPrefsStore.domain = "cl-audit-capacity-test-\(getpid())"
        return CapacityBilling(gather: { [] })
    }()
    #else
    static let shared: CapacityBilling = { let c = CapacityBilling(); c.watch(); return c }()
    #endif

    let source: BillingSource
    let choices: Feed<CapacityChoices>

    private let defaults: UserDefaults
    private let gather: () -> [Capacity.ProfileInput]
    private let clock: () -> Date
    private let calendar: Calendar
    private(set) var prefs: CapacityPrefs
    private var inputs: [Capacity.ProfileInput] = []
    private var gathered: Date?
    private var model: Capacity.Model
    private var observer: NSObjectProtocol?

    /// `defaults`: where the prefs live (the app's own domain). `gather`, `clock` and `calendar` are seams for the checks.
    init(defaults: UserDefaults = CapacityPrefsStore.defaults, calendar: Calendar = .current, clock: @escaping () -> Date = { Date() },
         gather: @escaping () -> [Capacity.ProfileInput] = { Capacity.inputs(Store.load()) }) {
        self.defaults = defaults; self.calendar = calendar; self.clock = clock; self.gather = gather
        let p = CapacityPrefsStore.load(defaults)
        prefs = p
        model = Capacity.model([], prefs: p, now: clock(), calendar: calendar)
        var holder: CapacityBilling?
        source = BillingSource(edit: { key, e in holder?.apply(key, e) })
        choices = Feed(Self.choices(p))
        holder = self
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            self?.reloadPrefs()
        }
    }

    deinit {
        observer.map { NotificationCenter.default.removeObserver($0) }
        watchers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }

    // MARK: what goes in, what comes out

    /// Reads the profiles' values again (files) and pushes. Asked when a card shows and when the profiles change; at most once a
    /// few seconds (a status written by every read doesn't make it read again each time).
    func refresh(force: Bool = false) {
        let now = clock()
        if !force, let g = gathered, now.timeIntervalSince(g) < 5 { return }
        inputs = gather()
        gathered = now
        push()
    }

    /// The prefs as they are stored now; pushes when they differ from the copy held.
    func reloadPrefs() {
        let p = CapacityPrefsStore.load(defaults)
        guard p != prefs else { return }
        prefs = p
        push()
    }

    /// Watches the profiles' files: a change of the profiles (a name, an account) or a new read asks for a fresh gathering. The app's
    /// one object does it; a check's own doesn't.
    func watch() {
        let dn = DistributedNotificationCenter.default()
        watchers.append(dn.addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in self?.refresh(force: true) })
        watchers.append(dn.addObserver(forName: Store.statusChanged, object: nil, queue: .main) { [weak self] _ in self?.refresh() })
    }
    private var watchers: [NSObjectProtocol] = []

    private func push() {
        model = Capacity.model(inputs, prefs: prefs, now: clock(), calendar: calendar)
        let rows = Self.rows(model, prefs: prefs)
        source.set(accounts: rows, total: Self.total(model, rows: rows))
        choices.value = Self.choices(prefs)
    }

    // MARK: what an edit does

    private func save(_ p: CapacityPrefs) {
        prefs = p
        CapacityPrefsStore.save(p, to: defaults)
        push()
    }

    func apply(_ key: String, _ e: BillingEdit) {
        var p = prefs
        switch e {
        case .date(let d): p.update(key) { $0.renewal = d }
        case .price(let v): p.update(key) { $0.price = v }
        // every editor goes through setCancelled: it records when it was cancelled, and Active again clears the typed end
        case .cancelled(let c): p.setCancelled(c, key: key, now: clock())
        }
        save(p)
    }

    /// A change in the Capacity card.
    func setChoices(_ c: CapacityChoices) {
        var p = prefs
        if let v = Capacity.ComparedPlan(rawValue: c.compared) { p.compared = v }
        if let v = Capacity.Placement(rawValue: c.placement) { p.placement = v }
        if let v = Capacity.MenuBarItem(rawValue: c.menuBar) { p.menuBar = v }
        if CapacityPrefs.menuBarLevels.contains(c.menuBarBelow) { p.menuBarBelow = c.menuBarBelow }
        p.launcherBlock = c.launcher
        save(p)
    }

    // MARK: pure: values for the views

    static func choices(_ p: CapacityPrefs) -> CapacityChoices {
        CapacityChoices(compared: p.compared.rawValue, placement: p.placement.rawValue, menuBar: p.menuBar.rawValue,
                        menuBarBelow: p.menuBarBelow, launcher: p.launcherBlock, planSizes: Capacity.planSizesLine(compared: p.compared))
    }

    static var options: CapacityOptions {
        CapacityOptions(compare: Capacity.ComparedPlan.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                        placement: Capacity.Placement.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                        menuBar: Capacity.MenuBarItem.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                        menuBarOff: Capacity.MenuBarItem.off.rawValue, levels: CapacityPrefs.menuBarLevels)
    }

    /// One row per paid account, and per plan that is not billed on its account (a gift, a promotion, with a plan shown). An
    /// account billed "none" with no plan shown isn't listed, nor one that shows no plan and has nothing to say. An account whose
    /// end has passed (`Exclusion.endPassed`), or whose record shows no paid plan any more, is an Ended row, dimmed, with no choice.
    static func rows(_ m: Capacity.Model, prefs: CapacityPrefs) -> [BillingAccount] {
        m.lines.compactMap { l in
            let pay = l.payment
            var kind: BillingKind
            var date = pay.date
            switch pay.kind {
            case .noBilling: return nil
            case .organisation: kind = .organisation
            case .renews: kind = .renews
            case .ends: kind = .ends
            case .notBilled: kind = .notBilled
            case .ended: kind = .ended
            case .unknown:
                // no start date and none typed: a plan the record shows is listed (its date waits to be typed); no plan is no row
                guard l.plan?.isShown == true else { return nil }
                kind = .unknown
            }
            if case .endPassed(let end)? = l.excluded { kind = .ended; date = end }
            // plan words: its name, and "size unknown" when the usage tier doesn't say (never a guess)
            var words: [String] = []
            if kind == .organisation { words = ["Team"] }
            else {
                if let n = l.plan?.name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { words.append(n) }
                if l.plan != nil, l.multiple == nil, kind != .ended { words.append("size unknown") }
            }
            return BillingAccount(key: l.key, name: l.label, plan: words.joined(separator: " · "), kind: kind, date: date,
                                  estimated: kind == .ended ? false : pay.estimated, price: pay.price, priceIsDefault: pay.priceIsDefault,
                                  cancelled: prefs.account(l.key).cancelled, profiles: l.profiles, since: l.plan?.startedAt)
        }
    }

    /// The month's line: the plans paying this month and the extra credits, with the paying accounts that have no price told and
    /// those whose credits aren't known this month (the last reading with credits is older: never $0).
    static func total(_ m: Capacity.Model, rows: [BillingAccount]) -> BillingTotal? {
        guard !rows.isEmpty else { return nil }
        func names(_ keys: [String]) -> [String] { keys.compactMap { k in m.lines.first { $0.key == k }?.label } }
        // the middle of the month: any moment of it names it, whatever zone the words are said in
        return BillingTotal(month: m.spend.month.start.addingTimeInterval(m.spend.month.duration / 2), plans: m.spend.plans, credits: m.spend.credits,
                            unpriced: names(m.spend.unpriced), creditsUnknown: names(m.spend.creditsUnknown))
    }
}
