// CapacityBar: the app's side of Capacity in the menu bar (docs/design/capacity-widget-sketch.html, "The menu bar"): one moment's model
// (Capacity.Model, the same arithmetic as the card, the launcher and the widget) turned into the plain value the module draws
// (Modules/audit_ui/CapacityBarValue.swift), words included. No view here, no file read and no global state: a model in, a value out, the
// calendar and the locale passed in, and the app's rule for what is an address (`hides`) a seam for the checks.
//
// What it says, in order of what is true:
//   - no profile at all: nothing (no value: the item has nothing to draw);
//   - nobody to count (no plan, no reading, signed out, plans ended): the state `nothing`, the card's short words and "–" for a number,
//     never an invented one. In the bar that is the quietest honest thing: the gauge empty, a dash, and the reason in the tooltip;
//   - every account counted full: `allFull`, the total alone (a full account's reset brings nothing back, so there is no reset to say);
//   - less than the level in Settings left (the number as it is shown, so "30%" is never "below 30%"): `lit`;
//   - else `quiet`.
// The next reset is the first that brings something back (a full account's is skipped: Timeline.nextBack's own rule) and the one after it.
//
// The words go through CapacityWords (the module's: made once, on the main thread), so build a value on the main thread, from a model worked
// out anywhere.

import audit_ui
import Foundation

enum CapacityBarBuilder {
    /// The card's short reasons for which the item says nothing at all: there is nothing to wait for or to do in the bar (a plan is the
    /// profile's own business). "No reading yet" and "Signed out" keep the dash.
    /// ("All switched off" is the person's own choice, made in Billing: the bar has nothing to add to it.)
    static let silentReasons: Set<String> = ["No account with a plan", "Plans ended", "All switched off"]

    /// The item's value for a model (nil: no profile, nothing to draw). `detail`: with the compact timeline, for the item's own menu.
    static func value(_ m: Capacity.Model, prefs: CapacityPrefs, detail: Bool = false, calendar: Calendar = .autoupdatingCurrent,
                      locale: Locale = .autoupdatingCurrent, hides: (String) -> Bool = { AddressSettings.hides($0) }) -> CapacityBarValue? {
        guard !m.lines.isEmpty else { return nil }
        let t = m.totals, unit = CapacityWords.week(of: m.compared.title), level = prefs.menuBarBelow
        guard t.counted > 0 else {
            let why = CapacityCardBuilder.empty(m.lines).short
            return CapacityBarValue(state: .nothing, total: "–", counted: 0, full: 0, accounts: t.accounts, fill: 0, tick: nil, unit: unit, level: level,
                                    message: why, silent: silentReasons.contains(why))
        }
        let allFull = t.full == t.counted
        // Lit needs both: less than the level of the compared plan's week (the number as the bar shows it: 29.6 reads "30%", which is not
        // below 30), and less than the same share of what there would be with every counted account full. Else one Pro account beside an
        // Ultra comparison (a full Pro week is 10%) would be lit all week.
        let lit = !allFull && Int(min(t.left.rounded(), 99_999)) < level && t.left < t.ceiling * Double(level) / 100
        let resets = Self.resets(m, calendar: calendar, locale: locale, hides: hides)
        let chart: CapacityChart? = detail
            ? CapacityCardBuilder.chart(m, unit: m.compared.title, total: CapacityWords.percent(t.left), calendar: calendar, locale: locale, hides: hides).map { c in
                var c = c; c.renewals = []; c.nextPay = nil; return c }
            : nil
        return CapacityBarValue(state: allFull ? .allFull : lit ? .lit : .quiet, total: CapacityWords.percent(t.left), counted: t.counted, full: t.full,
                                accounts: t.accounts, fill: t.ceiling > 0 ? min(max(t.left / t.ceiling, 0), 1) : 0,
                                tick: t.ceiling > 100 ? 100 / t.ceiling : nil, oldestRead: t.anyStale ? t.oldestRead : nil, unit: unit, level: level,
                                next: allFull ? nil : resets.first, after: allFull ? nil : resets.dropFirst().first, chart: chart)
    }

    /// The resets that bring something back, by time (a full account's brings nothing and is left out; a plan's end is no reset).
    static func resets(_ m: Capacity.Model, calendar: Calendar, locale: Locale, hides: (String) -> Bool) -> [CapacityBarReset] {
        m.timeline.events.filter { $0.kind == .reset && $0.change > 0 }.map { e in
            CapacityBarReset(at: e.at, moment: CapacityWords.moment(e.at, calendar: calendar, locale: locale), amount: CapacityWords.change(e.change),
                             back: CapacityWords.percent(e.change), name: e.label, nameHides: hides(e.label))
        }
    }

    // MARK: what the setting says

    /// Whether the item is drawn: Always, or Only when little is left and it is lit; never with Off, and never with no value to draw.
    static func shown(_ mode: Capacity.MenuBarItem, _ v: CapacityBarValue?) -> Bool {
        guard let v else { return false }
        switch mode {
        case .off: return false
        case .always: return !(v.state == .nothing && v.silent)
        case .whenLow: return v.state == .lit
        }
    }

    /// Whether a profile's own menu carries the capacity line: for Always and for Only when little is left (the line is where you look
    /// for the total while the item is out of sight), hidden for Off and when there is no number to say (a state with none).
    static func lineShown(_ mode: Capacity.MenuBarItem, _ v: CapacityBarValue?) -> Bool {
        guard let v, v.state != .nothing else { return false }
        return mode != .off
    }

    // MARK: a week that has just reset

    /// An account's week has reset and its next reading isn't in: the model leaves it out (its numbers were dropped, not zero), and the
    /// total falls by what it held: lit, or a dash, only for that. Such a model is "pending". (An account switched off in Billing is left
    /// out on purpose: its reset changes nothing the item says, so it is never waited for.)
    static func resetPending(_ m: Capacity.Model) -> Bool { m.lines.contains { $0.weekReset && !$0.counted && $0.excluded != .byYou } }

    /// How long the item keeps the state it had while a reading is awaited: then it says the honest state.
    static let holdFor: TimeInterval = 30 * 60

    /// What the item remembers to hold a state across a reset: the last value made from a model with nothing pending, and when pending began.
    struct Hold: Equatable {
        var clean: CapacityBarValue?
        var pendingSince: Date?
    }

    /// The value to draw for the model's own value `v` at `now`. With nothing pending it is `v` (and is remembered). While a reset
    /// awaits its reading, for at most `holdFor`, it keeps the state it had: a total that became low only for the account that reset is not
    /// lit (it is still the model's own number); a state with nothing to add up for the same reason is the last value made before it. After
    /// that, or with no state before it (the agent has just started), the honest one. Nothing is made up: every number is a model's.
    static func settle(_ v: CapacityBarValue?, pending: Bool, hold: inout Hold, now: Date) -> CapacityBarValue? {
        guard pending else { hold = Hold(clean: v, pendingSince: nil); return v }
        let since = hold.pendingSince ?? now
        hold.pendingSince = since
        guard let v, let clean = hold.clean, now.timeIntervalSince(since) <= holdFor else { return v }
        switch (v.state, clean.state) {
        case (.lit, .quiet), (.lit, .allFull):
            var held = v; held.state = .quiet; held.next = v.next; return held
        case (.nothing, .quiet), (.nothing, .lit), (.nothing, .allFull):
            return clean
        default:
            return v
        }
    }
}
