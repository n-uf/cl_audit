// CapacityBarItem: the agent's Capacity item in the menu bar and the capacity line in each profile's own menu (docs/design/capacity-widget-sketch.html,
// "The menu bar"; MenuBar.swift's MenuBarItems puts it up, in the order of the icons, and asks it to draw). No view here (the module's, through
// CapacityBarHost); what it holds is when and what to draw, from three things it takes without reading a file:
//   - the model in force at its own moment (CapacityGathering: the one the Capacity widget's writer works out, at now and at the moments
//     ahead, so a countdown, a reset that passed and a reading that turned old need no new reading and no new sum);
//   - the person's choices (Settings ▸ General ▸ Capacity ▸ Menu bar item: Always, Only when little is left, Off, and the level it lights up
//     below), read from the app's own preferences domain each time it draws, as the widget's writer reads the capacity choices: a change made
//     in the app works at once (the app posts `changeNote`; without it the next look, within 30 s, takes it), no restart;
//   - Show emails (AddressPrivacy): in the bar there is no account name at all; in the menu a name is a blurred stand-in a click reads.
//
// What it draws and says never reads the clock for anything but `now`, which MenuBarItems hands it on its own 30 s look (and after a change):
// the picture is made again only when what it draws is different (a minute's countdown, a weekday), never each second.
//
// The item follows Settings' words: "Menu bar item: the total and the next reset, in the menu bar". Off takes it, and the line in the
// profiles' menus, away; Only when little is left shows both while the total is below the level.
//
// No SwiftUI import: the views are the module's (Modules/audit_ui/CapacityBarMenu.swift).

import AddressPrivacy
import AppKit
import audit_ui
import Foundation

final class CapacityBarItem: NSObject {
    /// Its place in the order of the icons: after every profile's. (A profile's id is made of lower-case letters, digits and "-"
    /// (Store.newID): this is none of them, so it never names a profile.)
    static let id = "~capacity"
    /// Posted by the app (a distributed notice) when the capacity choices are saved, so the agent follows at once.
    static let changeNote = Notification.Name("local.usage-n-uf.capacity-prefs")
    /// Where "Capacity settings" lands in Settings ▸ General: the Capacity card (SettingsModel.scrollTo's id).
    static let settingsSection = "capacity-card"

    /// What there is to draw now.
    struct Presentation: Equatable {
        var mode: Capacity.MenuBarItem
        /// nil: no profile, or nothing made yet.
        var value: CapacityBarValue?
        /// The item is up in the bar (the mode says so, and, with Only when little is left, it is lit).
        var shown: Bool
    }

    private let gathering: CapacityGathering
    private let defaults: UserDefaults
    private let clock: () -> Date
    private let calendar: Calendar
    private let locale: Locale
    private let hides: (String) -> Bool
    /// What the bar last drew and said (so a look that finds the same draws nothing again).
    private var lastDrawn: CapacityBarValue.Drawn?
    private var lastSaid: String?
    private weak var lastItem: NSStatusItem?
    /// How many times the picture was made (a seam for the checks).
    private(set) var pictures = 0

    init(gathering: CapacityGathering, defaults: UserDefaults = CapacityPrefsStore.defaults, clock: @escaping () -> Date = { Date() },
         calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent,
         hides: @escaping (String) -> Bool = { AddressSettings.hides($0) }) {
        self.gathering = gathering; self.defaults = defaults; self.clock = clock; self.calendar = calendar; self.locale = locale; self.hides = hides
    }

    /// The person's choice for the item, as stored now.
    var mode: Capacity.MenuBarItem { CapacityPrefsStore.load(defaults).menuBar }

    /// The item at `now`: the choices as stored now, the model in force at `now`.
    func present(now: Date, detail: Bool = false) -> Presentation {
        let prefs = CapacityPrefsStore.load(defaults)
        let value = gathering.model(at: now).flatMap {
            CapacityBarBuilder.value($0, prefs: prefs, detail: detail, calendar: calendar, locale: locale, hides: hides)
        }
        return Presentation(mode: prefs.menuBar, value: value, shown: CapacityBarBuilder.shown(prefs.menuBar, value))
    }

    // MARK: the bar

    /// Puts the item up or takes it out of sight, and draws it when what it draws is not what it drew. (The status item stays: it keeps its
    /// place in the order of the icons while it is out of sight.)
    func apply(to item: NSStatusItem, now: Date) {
        guard let button = item.button else { return }
        // (a status item made again, as a round puts the icons up again, is blank: nothing is held as drawn on it)
        if item !== lastItem { lastItem = item; lastDrawn = nil; lastSaid = nil }
        let p = present(now: now)
        if item.isVisible != p.shown { item.isVisible = p.shown }
        guard p.shown, let v = p.value else { lastDrawn = nil; lastSaid = nil; return }
        let said = v.spoken(now: now)
        let drawn = v.drawn(now: now)
        if drawn != lastDrawn {
            button.image = CapacityBarGlyph.image(v, now: now)
            button.title = ""
            button.imagePosition = .imageOnly
            lastDrawn = drawn
            pictures += 1
        }
        // (the words are one plain sentence, with no name, for VoiceOver and the tooltip alike)
        if said != lastSaid {
            button.toolTip = said
            button.setAccessibilityLabel(said)
            lastSaid = said
        }
    }

    // MARK: its menu

    /// The item's menu: the numbers and the timeline, then Open the Dashboard and Capacity settings.
    func fill(_ menu: NSMenu, now: Date) {
        menu.removeAllItems()
        let p = present(now: now, detail: true)
        if let v = p.value {
            let row = NSMenuItem(); row.view = CapacityBarHost.menu(v, privacy: AddressPrivacy.shared, now: now)
            menu.addItem(row)
        }
        menu.addItem(.separator())
        let dash = NSMenuItem(title: "Open the Dashboard", action: #selector(openDashboard), keyEquivalent: ""); dash.target = self
        let set = NSMenuItem(title: "Capacity settings", action: #selector(openSettings), keyEquivalent: ""); set.target = self
        menu.addItem(dash)
        menu.addItem(set)
    }

    @objc private func openDashboard() { Installer.openDashboard() }

    /// Settings ▸ General, scrolled to the Capacity card: through the way the agent already asks the app to open a page (a note to a running
    /// app, a launch argument to one that isn't running), with the section named. The cl-audit:// address stays the one it was.
    @objc private func openSettings() { Installer.openSettings(account: nil, section: Self.settingsSection) }

    // MARK: a profile's own menu

    /// The one block under a profile's limits, or nil: with the item Off, or Only when little is left while it is not lit, or no total to say.
    func profileLine(now: Date) -> NSMenuItem? {
        let p = present(now: now)
        guard CapacityBarBuilder.lineShown(p.mode, p.value), let v = p.value else { return nil }
        let item = NSMenuItem()
        item.view = CapacityBarHost.line(v, privacy: AddressPrivacy.shared, now: now)
        return item
    }
}
