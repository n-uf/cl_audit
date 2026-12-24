// MenuBarSlots: what MenuBarItems (MenuBarItems.swift) asks of the menu bar, as a seam: one status item (a slot), and the place that makes and removes
// them. The agent's is the real one (NSStatusBar); a check passes its own, so the logic that puts the icons up, in rounds and in order, runs
// without putting anything in the person's menu bar (Checks/capacity). No SwiftUI here.

import AppKit

/// One status item, as MenuBarItems and the Capacity item see it.
protocol MenuBarSlot: AnyObject {
    /// Shown in the bar or not (NSStatusItem.isVisible): a hidden item keeps its place in the order.
    var isVisible: Bool { get set }
    /// The status item to draw on; nil where nothing is drawn (a check).
    var item: NSStatusItem? { get }
    /// Where macOS shows it now (its screen and left edge); nil: not placed (hidden, or macOS hasn't put it up yet).
    var place: MenuBarOrder.Place? { get }
}

protocol MenuBarHost {
    /// A new status item under this autosave name, with `id`'s menu (its delegate is `delegate`). New icons go to one end of the bar
    /// (MenuBarOrder.newIconsRightmost says which); macOS places it a moment after it is made.
    func make(name: String, id: String, delegate: NSMenuDelegate) -> MenuBarSlot
    func remove(_ slot: MenuBarSlot)
    /// The agent shows no Dock icon while it has a menu bar icon up (`accessory`), and no window at all with none.
    func setAccessory(_ on: Bool)
}

/// The real menu bar.
struct StatusBarHost: MenuBarHost {
    final class Slot: MenuBarSlot {
        let statusItem: NSStatusItem
        init(_ i: NSStatusItem) { statusItem = i }
        var isVisible: Bool { get { statusItem.isVisible } set { statusItem.isVisible = newValue } }
        var item: NSStatusItem? { statusItem }
        var place: MenuBarOrder.Place? {
            let screens = NSScreen.screens
            guard let w = statusItem.button?.window, w.isVisible, let s = w.screen, let i = screens.firstIndex(of: s), s.frame.intersects(w.frame) else { return nil }
            return MenuBarOrder.Place(screen: i, minX: w.frame.minX)
        }
    }

    func make(name: String, id: String, delegate: NSMenuDelegate) -> MenuBarSlot {
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        it.autosaveName = name
        let menu = NSMenu(title: id)
        menu.delegate = delegate
        menu.autoenablesItems = false
        it.menu = menu
        return Slot(it)
    }

    func remove(_ slot: MenuBarSlot) { if let i = slot.item { NSStatusBar.system.removeStatusItem(i) } }

    func setAccessory(_ on: Bool) { NSApp.setActivationPolicy(on ? .accessory : .prohibited) }
}
