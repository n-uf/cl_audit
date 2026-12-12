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
    /// The item's value for a model (nil: no profile, nothing to draw). `detail`: with the compact timeline, for the item's own menu.
    static func value(_ m: Capacity.Model, prefs: CapacityPrefs, detail: Bool = false, calendar: Calendar = .autoupdatingCurrent,
                      locale: Locale = .autoupdatingCurrent, hides: (String) -> Bool = { AddressSettings.hides($0) }) -> CapacityBarValue? {
        guard !m.lines.isEmpty else { return nil }
        let t = m.totals, unit = CapacityWords.week(of: m.compared.title), level = prefs.menuBarBelow
        guard t.counted > 0 else {
            return CapacityBarValue(state: .nothing, total: "–", counted: 0, full: 0, accounts: t.accounts, fill: 0, tick: nil, unit: unit, level: level,
                                    message: CapacityCardBuilder.empty(m.lines).short)
        }
        let allFull = t.full == t.counted
        // (the number as the bar shows it: 29.6 reads "30%", which is not below 30)
        let lit = !allFull && Int(min(t.left.rounded(), 99_999)) < level
        let resets = Self.resets(m, calendar: calendar, locale: locale, hides: hides)
        let chart: CapacityChart? = detail
            ? CapacityCardBuilder.chart(m, unit: m.compared.title, total: CapacityWords.percent(t.left), calendar: calendar, locale: locale, hides: hides).map { c in
                var c = c; c.renewals = []; return c }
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
        case .always: return true
        case .whenLow: return v.state == .lit
        }
    }

    /// Whether a profile's own menu carries the capacity line: it follows the item (Settings ▸ General ▸ Capacity ▸ Menu bar item names the
    /// total and the next reset "in the menu bar": Off takes both away, and Only when little is left shows them while it is lit), and
    /// there must be a total to say (a state with no number has no line).
    static func lineShown(_ mode: Capacity.MenuBarItem, _ v: CapacityBarValue?) -> Bool {
        guard let v, v.state != .nothing else { return false }
        return shown(mode, v)
    }
}
