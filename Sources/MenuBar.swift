// Menu bar: each profile can have its own icon in the menu bar, exactly like its Dock icon: switched on and styled in
// that profile's settings (Menu bar card), drawn by the agent (it runs whatever is open, quit or hidden, so the icons
// work with no Dock icons at all), each with its own menu. They stand in the profile order, left to right, and that
// order wins over a ⌘-drag (ProfileOrder.swift: MenuBarOrder).
//
// An icon is one of six styles (two bars, a ring, a number, with or without the number), in the level colours, the
// system's own (drawn the way macOS draws its icons: white or black, dimmed on an inactive screen), the Mac's accent
// colour or the profile's colour, with its label if asked; while a limit holds it back, the countdown or just red.

import AppKit
import ClaudeAuth
import ProfileCore
import audit_ui
import CLUI
import SwiftUI

// (the look a profile keeps, MenuBarLook with its style, colours and when-full choices, is Looks.swift's)

/// The menu bar item used to be a single one, set in Settings ▸ General. When it was on, the profiles it showed get their
/// own icon in the look it had. Runs once: the old settings are removed after.
enum MenuBarLegacy {
    static let keys = ["menuBarItem", "menuBarStyle", "menuBarColours", "menuBarShows", "menuBarProfile", "menuBarLabel", "menuBarWhenFull"]

    static func carryOver() {
        guard let d = UserDefaults(suiteName: Installer.managerID), d.object(forKey: "menuBarItem") != nil else { return }
        if d.bool(forKey: "menuBarItem") {
            var look = MenuBarLook()
            if let v = d.string(forKey: "menuBarStyle").flatMap(MenuBarStyle.init) { look.style = v }
            if let v = d.string(forKey: "menuBarColours") { look.colours = v == "plain" ? .system : MenuBarColours(rawValue: v) ?? .levels }
            look.label = d.bool(forKey: "menuBarLabel")
            if let v = d.string(forKey: "menuBarWhenFull").flatMap(MenuBarWhenFull.init) { look.whenFull = v }
            let only = d.string(forKey: "menuBarShows") == "one" ? d.string(forKey: "menuBarProfile") : nil
            for e in Store.load() where only == nil || e.id == only {
                Store.update(e.id) { $0.menuBar = true; $0.menuBarLook = look }
            }
            agentLog.log("menu bar: the old single item carried over to the profiles' own icons")
        }
        keys.forEach { d.removeObject(forKey: $0) }
    }
}

/// Whether the Mac is in its dark look now (the menu bar follows it), and the notice when that changes.
enum MacAppearance {
    /// The system-wide setting (in the global domain every app's defaults read), not this app's own look: cl_audit's
    /// Silver face makes its window light whatever the Mac is.
    static var dark: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }
    static let changed = Notification.Name("AppleInterfaceThemeChangedNotification")
}

/// What a profile's menu bar icon draws. The Menu bar card draws its previews with it too.
struct MenuBarGlyph {
    struct Item {
        var label: String
        var accent: NSColor
        var five: Double?
        var week: Double?
        var countdown: String?          // set while a full limit holds the profile back ("1h 42m", or "full")
        var noFive = false              // the plan has no 5-hour limit (Ultra): the week alone
        var stale = false               // old numbers (ProfileDisplay's grey tier): drawn grey, or dimmed in the system's colours
        var waiting = 0                 // sessions that need you (Waiting on you; finished doesn't count): a count after the icon
        var oldAge: String?             // old numbers' age ("48m", OldNumbers.tiny): after the warning sign that replaces the icon
        var ended = false               // the account's plan ended: the label and "ended" in muted ink, whatever the style
        var signIn = false              // no numbers until Terminal signs in (ProfileShow.waitsForSignIn): the label and "sign in" in amber
    }

    /// After the label, in place of the icon, while the profile's numbers wait for a sign-in: "SIDE sign in".
    static let signInWord = "sign in"

    let look: MenuBarLook
    let item: Item
    static let height: CGFloat = 18

    /// System colours: macOS colours the icon itself (a template), so it's drawn in black.
    private var template: Bool { look.colours == .system }

    /// dark: nil draws for the menu bar it's shown in; true or false for a dark or light bar (previews).
    func image(dark: Bool? = nil) -> NSImage {
        let width = draw(at: 0, dark: dark, measure: true)
        let img = NSImage(size: NSSize(width: max(ceil(width), 4), height: Self.height), flipped: false) { _ in
            _ = self.draw(at: 0, dark: dark, measure: false)
            return true
        }
        img.isTemplate = template && dark == nil
        return img
    }

    // MARK: drawing

    private func ink(_ dark: Bool?) -> NSColor {
        if let dark { return dark ? .white : .black }
        return template ? .black : .labelColor
    }
    private func track(_ dark: Bool?) -> NSColor { ink(dark).withAlphaComponent(template ? 0.3 : 0.25) }

    /// A limit's colour: a full one is crimson (except in the system's colours, which macOS draws in one colour). Old
    /// numbers draw no level at all (the warning sign).
    private func colour(_ p: Double?, _ dark: Bool?) -> NSColor {
        guard p != nil else { return track(dark) }
        if template { return ink(dark) }
        if AtLimit.isFull(p) { return Painter.crimson }
        switch look.colours {
        case .levels: return Painter.color(p, stale: false)
        case .accent: return .controlAccentColor
        case .profile: return item.accent
        case .system: return ink(dark)
        }
    }

    private func text(_ s: String, size: CGFloat, weight: NSFont.Weight, colour: NSColor, tracking: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
                                                   .foregroundColor: colour, .kern: tracking])
    }

    /// Draws the icon from x (or only measures it); returns its width.
    private func draw(at x0: CGFloat, dark: Bool?, measure: Bool) -> CGFloat {
        var x = x0
        let mid = Self.height / 2
        func put(_ s: NSAttributedString, gapAfter: CGFloat = 0) {
            let size = s.size()
            if !measure { s.draw(at: NSPoint(x: x, y: mid - size.height / 2)) }
            x += ceil(size.width) + gapAfter
        }
        // (a plan that ended and a sign-in that's gone say whose they are whatever the Label setting: "SIDE ended", "SIDE sign in")
        let word = item.ended || item.signIn
        if (look.label || word) && !item.label.isEmpty { put(text(item.label, size: 9, weight: .bold, colour: ink(dark), tracking: 0.6), gapAfter: 4) }

        // the system's colours can't turn crimson, so a full limit always shows its countdown there
        let showCount = item.countdown != nil && (look.whenFull == .countdown || template)
        let fuller: Double? = [item.noFive ? nil : item.five, item.week].compactMap { $0 }.max()
        func number() { put(text(fuller.map { "\(Int($0.rounded()))%" } ?? "–", size: 12, weight: .semibold, colour: colour(fuller, dark))) }
        func bars() {
            if !measure {
                // the 5-hour bar over the week's; a plan without a 5-hour limit has the week's alone, in the middle
                let rows: [(Double?, CGFloat)] = item.noFive ? [(item.week, mid - 2)] : [(item.five, mid + 1), (item.week, mid - 5)]
                for (p, y) in rows {
                    let r = NSRect(x: x, y: y, width: 20, height: 4)
                    track(dark).setFill(); NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
                    if let p {
                        var f = r; f.size.width = max(4, 20 * CGFloat(min(max(p, 0), 100)) / 100)
                        colour(p, dark).setFill(); NSBezierPath(roundedRect: f, xRadius: 2, yRadius: 2).fill()
                    }
                }
            }
            x += 20
        }
        func ring() {
            if !measure {
                let c = NSPoint(x: x + 8, y: mid)
                for (p, r) in [(item.week, CGFloat(6.5))] + (item.noFive ? [] : [(item.five, CGFloat(3))]) {
                    let t = NSBezierPath(); t.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
                    t.lineWidth = 2; track(dark).setStroke(); t.stroke()
                    if let p, p > 0 {
                        let a = NSBezierPath()
                        a.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - 360 * CGFloat(min(p, 100)) / 100, clockwise: true)
                        a.lineWidth = 2; a.lineCapStyle = .round; colour(p, dark).setStroke(); a.stroke()
                    }
                }
            }
            x += 16
        }
        // old numbers (docs/design/stale-icon-sketch.html, option D): a warning sign and the age in place of whatever the
        // style draws, since old bars or figures read as a level; amber, or the menu bar's ink in the system's colours. The
        // age keeps a three-figure width so the bar doesn't shift as it steps; a full limit's countdown takes its place.
        func warning() {
            if !measure {
                let s: CGFloat = 14, r = NSRect(x: x, y: mid - s / 2, width: s, height: s)
                let tri = NSBezierPath()
                tri.move(to: NSPoint(x: r.midX, y: r.maxY - 0.6))
                tri.line(to: NSPoint(x: r.maxX - 0.4, y: r.minY + 1))
                tri.line(to: NSPoint(x: r.minX + 0.4, y: r.minY + 1))
                tri.close(); tri.lineJoinStyle = .round
                let bar = NSBezierPath(roundedRect: NSRect(x: r.midX - 0.8, y: r.minY + 5.2, width: 1.6, height: 4.6), xRadius: 0.8, yRadius: 0.8)
                let dot = NSBezierPath(ovalIn: NSRect(x: r.midX - 0.9, y: r.minY + 2.4, width: 1.8, height: 1.8))
                if template {
                    ink(dark).setStroke(); tri.lineWidth = 1.3; tri.stroke()
                    ink(dark).setFill(); bar.fill(); dot.fill()
                } else {
                    Painter.amber.setFill(); Painter.amber.setStroke(); tri.lineWidth = 1.2; tri.fill(); tri.stroke()
                    NSColor(red: 0x1c / 255, green: 0x1c / 255, blue: 0x1e / 255, alpha: 1).setFill(); bar.fill(); dot.fill()
                }
            }
            x += 14
        }
        if item.ended {
            // no plan: no bars, ring, numbers or warning, in every style; the word in the menu bar's muted ink
            put(text(NoPlanWords.ended, size: 11.5, weight: .semibold, colour: ink(dark).withAlphaComponent(template ? 0.6 : 0.5)))
        } else if item.signIn {
            // signed out, expired or on another account: empty bars would read as nothing used; the word asks for the one step
            // that brings the numbers back, in old numbers' amber (the menu bar's ink in the system's colours)
            put(text(Self.signInWord, size: 11.5, weight: .semibold, colour: template ? ink(dark) : Painter.amber))
        } else if item.stale && !showCount {
            warning()
            if let age = item.oldAge {
                x += 3
                let t = text(age, size: 11.5, weight: .semibold, colour: template ? ink(dark) : Painter.amber)
                let w = ceil(text("00m", size: 11.5, weight: .semibold, colour: .black).size().width)
                if !measure { t.draw(at: NSPoint(x: x, y: mid - t.size().height / 2)) }
                x += max(w, ceil(t.size().width))
            }
        } else if item.stale {
            warning()
        } else {
        switch look.style {
        case .bars: bars()
        case .barsNumber: bars(); if !showCount { x += 4; number() }
        case .ring: ring()
        case .ringNumber: ring(); if !showCount { x += 4; number() }
        case .number: if !showCount { number() }
        case .twoNumbers where item.noFive:
            if !showCount { number() }
        case .twoNumbers:
            if !showCount {
                put(text(item.five.map { "\(Int($0.rounded()))" } ?? "–", size: 11.5, weight: .semibold, colour: colour(item.five, dark)))
                put(text(" · ", size: 11.5, weight: .regular, colour: ink(dark).withAlphaComponent(0.45)))
                put(text(item.week.map { "\(Int($0.rounded()))" } ?? "–", size: 11.5, weight: .semibold, colour: colour(item.week, dark)))
            }
        }
        }
        if showCount, !word, let cd = item.countdown {
            if item.stale || (look.style != .number && look.style != .twoNumbers) { x += 4 }
            put(text(cd, size: 11.5, weight: .semibold, colour: template ? ink(dark) : Painter.crimson))
        }
        // Waiting on you's count right after the icon: amber with dark figures (in the system's colours, which macOS draws
        // in one colour, the figures cut out of an ink capsule)
        func badge(_ s: String) {
            x += 4
            let t = text(s, size: 9.5, weight: .bold, colour: NSColor(red: 0x2a / 255, green: 0x16 / 255, blue: 0, alpha: 1))
            let size = t.size()
            let w = max(ceil(size.width) + 8, 14), r = NSRect(x: x, y: mid - 7, width: w, height: 14)
            if !measure {
                let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
                let at = NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2)
                if template {
                    ink(dark).setFill(); path.fill()
                    NSGraphicsContext.current?.compositingOperation = .destinationOut
                    text(s, size: 9.5, weight: .bold, colour: .black).draw(at: at)
                    NSGraphicsContext.current?.compositingOperation = .sourceOver
                } else {
                    Painter.amber.setFill(); path.fill()
                    t.draw(at: at)
                }
            }
            x += w
        }
        if item.waiting > 0 { badge(WaitingOnYou.badge(item.waiting)) }
        return x - x0
    }
}

/// The profiles' menu bar icons, in the agent: one per profile with its switch on, each with that profile's menu.
final class MenuBarItems: NSObject, NSMenuDelegate {
    struct Profile {
        /// The profile as its headline surfaces show it (ProfileShow: ProfileCore's one value and its words): the icon, the
        /// row and the menu draw this and decide nothing.
        let show: ProfileShow

        var entry: AccountEntry { show.entry }
        var display: ProfileDisplay { show.display }
        var usage: Usage? { show.usage }
        /// The account's names (the active account under the name, the standby lists without it).
        var view: AccountView { show.view }
    }

    private var items: [String: MenuBarSlot] = [:]       // by profile id (and the Capacity item, CapacityBarItem.id)
    /// The icons macOS has shown at a place at some look since they were made (a hidden Capacity item keeps the place it had).
    private var placedIds: Set<String> = []
    /// The Capacity item and the capacity line in the profiles' menus (CapacityBarItem.swift); nil where there is none (a check).
    /// Its status item stands after every profile's, in the same rounds.
    var capacity: CapacityBarItem?
    /// The profiles whose icon is up, for the agent's mark (In the menu bar's switch waits until it's there or gone).
    var shown: [String] { items.keys.filter { $0 != CapacityBarItem.id }.sorted() }

    /// In the menu bar switched: done once the agent's mark shows the icon up (on) or gone (off). An agent from before
    /// the mark had this has nothing to wait for. Not done in 20 s: failed, with why.
    static func progress(_ id: String, _ on: Bool, since: Date) -> SwitchProgress {
        let mark = Agent.readMark()
        if let up = mark?.menuBar, up.contains(id) == on { return .done }
        if let mark, mark.menuBar == nil, Agent.isAlive(mark) { return .done }
        guard Date().timeIntervalSince(since) > 20 else { return .working }
        if case .stopped = Agent.health(mark) { return .failed("The agent isn't running") }
        return .failed(on ? "Not in the menu bar after 20 s" : "Still in the menu bar after 20 s")
    }
    private var accessory = false
    private let profiles: () -> [Profile]
    private let refresh: (String) -> Void
    /// The menu bar (a check passes its own) and the preferences the order and the rounds are kept in.
    private let host: MenuBarHost
    private let defaults: UserDefaults

    init(profiles: @escaping () -> [Profile], refresh: @escaping (String) -> Void, host: MenuBarHost = StatusBarHost(),
         defaults: UserDefaults = .standard) {
        self.profiles = profiles
        self.refresh = refresh
        self.host = host
        self.defaults = defaults
    }

    /// When the Capacity item last went up or out of sight: macOS needs a moment to place it, so the order isn't judged before.
    private var shownChangedAt = Date.distantPast
    /// The open profile menu's capacity line, to bring it up to date while the menu is open.
    private weak var lineItem: NSMenuItem?

    /// When the icons were last put up, and how many times since the list last changed they were put up again for
    /// standing out of order (at most 3 in a row, so a place macOS keeps insisting on doesn't make new names forever).
    private var placedAt = Date.distantPast
    private var straightened = 0
    /// The next look is the first since a round put the icons up (how they stand then says which side new icons go).
    private var lookAfterRound = false
    /// An icon's menu is open: nothing is put up again under it.
    private var menuOpen = false

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false; lineItem = nil }

    /// Where the icons stand now: each one's screen and left edge, for those macOS shows on a screen.
    private var places: [String: MenuBarOrder.Place] { items.compactMapValues(\.place) }

    /// The user is at the menu bar: a mouse button or ⌘ down (a ⌘-drag), or an icon's menu open.
    private var busy: Bool { NSEvent.pressedMouseButtons != 0 || NSEvent.modifierFlags.contains(.command) || menuOpen }

    /// Adds, removes and redraws the icons as the profiles say (the agent calls this every 30 s and after a change).
    func update(now: Date = Date()) {
        let all = profiles(), list = all.filter { $0.entry.menuBar }
        arrange(list.map(\.entry.id), anyProfile: !all.isEmpty, now: now)
        for p in list { draw(p, now: now) }
    }

    /// Whether there was any profile at the last look, with a menu bar icon or without (the Capacity item needs no profile's icon).
    private var anyProfile = false

    /// The Capacity item only (a new model came in): drawn again, shown or put out of sight; with no icon made or removed, and nothing of
    /// the profiles' icons read or redrawn. An open profile menu's capacity line is brought up to date. A change of what is wanted at all
    /// (the choice went Off or back, the first profile) is `update`'s.
    func capacityChanged(now: Date = Date()) {
        let wanted = (capacity.map { $0.mode != .off } ?? false) && anyProfile
        if wanted != (items[CapacityBarItem.id] != nil) { update(now: now); return }
        applyCapacity(now: now)
        if let line = lineItem { capacity?.refreshLine(line, now: now) }
    }

    /// Puts the icons up for these profile ids, in rounds and in order, and the Capacity item after them (everything but drawing the profiles).
    /// `anyProfile`: there is a profile, with an icon of its own here or without (nil: there is when an icon is asked for).
    func arrange(_ profileIDs: [String], anyProfile known: Bool? = nil, now: Date) {
        anyProfile = known ?? !profileIDs.isEmpty
        // the Capacity item stands after the profiles' icons, in the same order and the same rounds (MenuBarOrder.sequence), and alone when no
        // profile has an icon here (it has its own choice in Settings); with that choice Off, or with no profile at all, it has no status item,
        // and with Only when little is left it is up for the moment macOS places it, then out of sight (it keeps its place) until it is lit
        let order = MenuBarOrder.sequence(profiles: profileIDs, capacity: anyProfile && (capacity.map { $0.mode != .off } ?? false))
        // the icons follow the profile order (cl_audit's tile bar), which wins over a ⌘-drag: a new icon or a new
        // order puts them all up again under new names, which macOS has no place for, so they line up in the order;
        // so does an icon seen out of order on a later look (ProfileOrder.swift: MenuBarOrder). Never while the user
        // is at the menu bar: the next look does it.
        var again = false
        if !busy {
            again = MenuBarOrder.changed(order, defaults: defaults)
            if again {
                straightened = 0
            } else if !items.isEmpty, order.allSatisfy({ items[$0] != nil }), now.timeIntervalSince(max(placedAt, shownChangedAt)) > 20 {
                // The order and the side are judged only when every icon that is up has been placed by macOS: one that isn't placed yet
                // stands nowhere, and what is seen of the others says nothing about where new icons go. (An icon out of sight, the Capacity
                // item with Only when little is left, is not in the bar and is not waited for.) Else the next look does it.
                let at = places
                if order.filter({ items[$0]?.isVisible == true }).allSatisfy({ at[$0] != nil }) {
                    if !MenuBarOrder.outOfOrder(order, places: at) {
                        straightened = 0
                    } else if straightened < 3 {
                        if lookAfterRound, MenuBarOrder.reversed(order, places: at) {
                            MenuBarOrder.flipDirection(defaults)
                            agentLog.log("menu bar: a round came out the wrong way round, new icons are made the other way now")
                        }
                        straightened += 1
                        MenuBarOrder.nextRound(defaults)
                        again = true
                        agentLog.log("menu bar: icons out of the profile order, put up again")
                    }
                    lookAfterRound = false
                }
            }
        }
        if again {
            items.values.forEach { host.remove($0) }
            items = [:]
            placedIds = []
        }
        let ids = Set(order)
        for (id, it) in items where !ids.contains(id) {
            host.remove(it)
            items[id] = nil
            placedIds.remove(id)
        }
        guard !order.isEmpty else {
            // no icon left: no windows either
            if accessory { host.setAccessory(false) }
            accessory = false
            return
        }
        if !accessory { host.setAccessory(true); accessory = true }   // still no Dock icon
        // a new icon goes left of the ones already there: added from the last profile, they read in profile order
        // (the other way round on a Mac seen to put new icons rightmost)
        let adding = order.contains { items[$0] == nil }
        let plan = MenuBarOrder.plan(order, round: MenuBarOrder.round(defaults), rightmost: MenuBarOrder.newIconsRightmost(defaults))
        for p in plan where items[p.id] == nil { items[p.id] = host.make(name: p.name, id: p.id, delegate: self) }
        if adding { placedAt = now; lookAfterRound = again }
        // the older rounds' and gone profiles' places macOS kept in cl_audit's defaults (before macOS 26) go
        if again { MenuBarOrder.cleanStale(keep: plan.map(\.name), defaults: defaults) }
        applyCapacity(now: now)
        // where macOS put them, once it has (for checking a new order: log show … 'menu bar: left to right')
        if adding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                let shown = self.items.map { ($0.key, $0.value.place?.minX ?? -1) }.sorted { $0.1 < $1.1 }
                agentLog.log("menu bar: left to right \(shown.map(\.0).joined(separator: ", "), privacy: .public)")
            }
        }
    }

    /// The Capacity item's look at `now`: what it says, and whether it is up in the bar. Not shown or put out of sight under an open menu.
    private func applyCapacity(now: Date) {
        guard let cap = capacity, let slot = items[CapacityBarItem.id] else { return }
        if slot.place != nil { placedIds.insert(CapacityBarItem.id) }
        let was = slot.isVisible
        cap.apply(to: slot, now: now, canToggle: !menuOpen, placed: placedIds.contains(CapacityBarItem.id))
        if slot.isVisible != was { shownChangedAt = now }
    }

    /// What the icon draws (`now`: the countdown's clock; the value itself was made when the profile was read).
    static func item(_ p: Profile, now: Date = Date()) -> MenuBarGlyph.Item {
        let u = p.usage, d = p.display
        return MenuBarGlyph.Item(label: p.entry.label, accent: p.entry.accentNSColor, five: u?.fiveHour, week: u?.weekly,
                                 countdown: d.full(now: now).map { f in f.resets.map { TimeWords.countdown($0, now: now) } ?? "full" },
                                 noFive: u?.noFiveHour ?? false, stale: d.tier == .stale,
                                 waiting: p.show.record?.waiting?.needsYou ?? 0,
                                 oldAge: d.tier == .stale ? p.show.record?.updatedAt.map { OldNumbers.tiny($0, now: now) } : nil,
                                 ended: p.show.planEnded, signIn: p.show.waitsForSignIn)
    }

    private func draw(_ p: Profile, now: Date) {
        guard let button = items[p.entry.id]?.item?.button else { return }
        // the glyph as it was (a template in the System look: the menu bar inks it in every state)
        button.image = MenuBarGlyph(look: p.entry.menuBarLook, item: Self.item(p, now: now)).image()
        button.title = ""
        button.imagePosition = .imageOnly
        // Claude reports a problem: a small amber dot on the icon (red for an outage), on every profile's icon; a view of its
        // own on the button, so the glyph's ink isn't touched
        let notice = p.show.claudeNotice(now: now)
        ClaudeStatusIconMark.apply(to: button, tone: notice?.tone)
        let u = p.usage
        var words: String
        if p.show.planEnded {
            words = "Claude \(p.entry.name): " + NoPlanWords.menuLine(p.show.planEndedSince)
        } else if let why = MenuBarRow.signInWords(p) {
            words = "Claude \(p.entry.name): " + why
        } else if let full = p.display.full(now: now) {
            words = "Claude \(p.entry.name): \(full.title) · \(full.both(now))"
        } else {
            words = "Claude \(p.entry.name): 5-hour \(Painter.pct(u?.fiveHour)) · week \(Painter.pct(u?.weekly))"
        }
        // (the tooltip and the accessibility label say the problem too, which the dot can't say to VoiceOver)
        if let n = notice { words += ". " + n.text }
        button.toolTip = words
        button.setAccessibilityLabel(words)
    }

    // MARK: a profile's menu, like its Dock icon's

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let id = menu.title, now = Date()
        // the Capacity item's own menu (CapacityBarItem)
        if id == CapacityBarItem.id { capacity?.fill(menu, now: now); return }
        guard let p = profiles().first(where: { $0.entry.id == id }) else { return }
        // (a click on the status line opens the status page and closes the menu)
        let view = NSHostingView(rootView: MenuBarRow(profile: p, now: now, close: { [weak menu] in menu?.cancelTracking() }))
        view.frame.size = view.fittingSize
        let row = NSMenuItem(); row.view = view
        menu.addItem(row)
        // the week at 95% or full (cl_kit's threshold): Use a week reset… right after the week line (Claude Code's own, in Terminal: WeekReset)
        if WeekReset.inMenu(p.show, now: now) {
            let reset = NSMenuItem(title: WeekReset.menuWords, action: #selector(weekReset(_:)), keyEquivalent: "")
            reset.target = self; reset.representedObject = id; reset.toolTip = WeekReset.help
            menu.addItem(reset)
        }
        // Waiting on you under the Week line: at most 3 rows, then "N more" with the rest (a row's click does nothing yet)
        WaitingMenu.add(p.show.record?.waitingLines ?? [], to: menu, now: now)
        // all accounts, under the limits: the total, how many are full and the next reset (what the Capacity item says; not with it Off)
        if let line = capacity?.profileLine(now: now) {
            menu.addItem(.separator())
            menu.addItem(line)
            lineItem = line
        }
        menu.addItem(.separator())
        // under the row, DockTileMenu's rows without the profile row (the row says it): the accounts with the problem line,
        // the Claude window and the actions; this process draws the menu, so a hidden address is the kit's account row (MenuRows)
        let rows = DockTileMenu.rows(p.entry, p.show, windowOpen: DockTile.windowOpen(p.entry.id), header: false, now: now)
        DockTileMenu.add(rows, to: menu, light: ProfileLED.lamp(p.entry.ownColor).color, views: true,
                         target: self, action: #selector(picked(_:)))
        menu.addItem(.separator())
        let hide = NSMenuItem(title: "Hide from the menu bar", action: #selector(hide(_:)), keyEquivalent: "")
        hide.target = self; hide.representedObject = id
        menu.addItem(hide)
        DockTileMenu.tag(menu)
    }

    /// A row of the profile's menu (DockTileMenu.object).
    @objc private func picked(_ sender: NSMenuItem) {
        guard let (act, target) = DockTileMenu.parse(sender.representedObject),
              let e = profiles().first(where: { $0.entry.id == DockTileMenu.profile(act, target) })?.entry else { return }
        switch act {
        case .switchTo: Installer.openSwitch(target)
        case .signIn: ClaudeCLI.logIn(profile: e)
        case .addAccount: ClaudeCLI.logIn(Account(e), email: nil)  // Settings ▸ Accounts' Sign in with another account…
        case .quickChat: ClQuick.open(configDir: e.configDir)          // cl_quick, or its site (ClQuick)
        case .openWindow: Launcher.openClaude(Account(e))
        case .quitWindow: _ = ClaudeWindow.quit(Account(e))
        case .quitKeep: break                                       // (the Dock icon app's own)
        case .refresh: refresh(e.id)
        case .dashboard: Installer.openDashboard()
        case .settings: Installer.openSettings(account: e.id)
        }
    }
    /// Use a week reset…: Claude Code's /limit-reset weekly in Terminal on the profile's folder.
    @objc private func weekReset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let e = profiles().first(where: { $0.entry.id == id })?.entry else { return }
        WeekReset.open(e)
    }
    /// Its switch off, as in the profile's settings (saved to the profiles file; the agent then removes the icon).
    @objc private func hide(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        DispatchQueue.global(qos: .userInitiated).async { Store.update(id) { $0.menuBar = false } }
    }
}

/// The top of a profile's menu: its name, its limits with bars and when they reset, credits while they're spent.
struct MenuBarRow: View {
    let profile: MenuBarItems.Profile
    let now: Date
    /// Closes the menu the row sits in (a click on the status line, which opens a page).
    var close: () -> Void = {}
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    /// The row's one line of state: in the split its short form ("Can't read P's usage" over "Terminal: M": the row is about
    /// 300 pt of text, two lines), else the record's line.
    static func lineWords(_ p: MenuBarItems.Profile) -> String? { p.show.lineWords(short: true) }
    /// The split by hand: the card's one amber line in its place, the same link (UsageNotice's rule and SettingsLink), to the
    /// profile's Settings ▸ Accounts at the amber band. nil otherwise.
    static func splitLink(_ p: MenuBarItems.Profile) -> SettingsLink? { UsageNotice.of(AccountRow(entry: p.entry, show: p.show))?.link }

    /// Why there are no numbers when Terminal's sign-in is the reason: the card's own heading ("Terminal is signed out",
    /// "Terminal's sign-in has expired", "Terminal is signed in to another account", "Can't read Terminal's sign-in"), in place
    /// of "No numbers yet", and in the icon's tooltip. Never nil while the icon says "sign in" (ProfileShow.waitsForSignIn), also
    /// while a switch waits for the app (its own line says that); nil with numbers and for a plan that ended.
    static func signInWords(_ p: MenuBarItems.Profile) -> String? {
        p.usage == nil && !p.show.planEnded ? UsageNotice.signInHeading(p.show) : nil
    }

    private var limits: [Limit] {
        let u = profile.usage
        return ((u?.noFiveHour == true ? []
                : [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: u?.fiveHour, resets: u?.fiveHourResets, window: 5 * 3600)])
            + [Limit(id: "wk", title: "Week", name: "Week", p: u?.weekly, resets: u?.weeklyResets, window: 7 * 86400)]
            + (profile.entry.showFable ? u?.scoped ?? [] : []).map(\.limit)
        ).map { [some = profile.show.oldLimits()] in var l = $0; l.stale = profile.display.tier == .stale || some.contains(l.id); return l }
    }

    var body: some View {
        let u = profile.usage, d = profile.display
        let full = d.full(now: now), lit = d.lamp, stale = d.tier == .stale
        let old = u == nil ? nil : profile.show.old(now: now)
        // fresh numbers always say when they were read: beside a full limit's words when it fits, else on a line of their own
        let readAt = u != nil && old == nil ? profile.show.record?.updatedAt : nil
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                header(full, old: old, readAt: readAt)
                VStack(alignment: .leading, spacing: 2) {
                    header(full, old: old, readAt: nil)
                    if let at = readAt { HStack { Spacer(minLength: 0); readTime(at) } }
                }
            }
            // the active account, its lamp (ProfileDisplay's) and the one line of state
            // (the split by hand: Terminal's account, the one read, "· Terminal", as the card and the Dock panel name it)
            let splitCode = Self.splitLink(profile) != nil ? profile.show.splitWords?.code : nil
            if let inUse = splitCode.map(AccountNames.short) ?? profile.show.view.inUseLine {
                HStack(spacing: 6) {
                    Circle().fill(Color(nsColor: lit ? .systemGreen : .tertiaryLabelColor)).frame(width: 7, height: 7)
                        .shadow(color: Color(nsColor: .systemGreen).opacity(lit ? 0.7 : 0), radius: 2.5)
                    Text(inUse + (splitCode != nil ? " · Terminal" : "")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            let link = Self.splitLink(profile)
            let why = Self.signInWords(profile)
            // (with no numbers and the sign-in's own words below, "Numbers for another account…" would say it twice)
            if link == nil, let n = Self.lineWords(profile), why == nil || n != AccountResolver.staleWords {
                Text(n).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(2)
            }
            if let why {
                // (in old numbers' amber, the icon's; the menu's first row under it signs Terminal in, or Refresh now reads it again)
                Text(why).font(.system(size: 11, weight: .semibold)).foregroundStyle(OldLook.amber(face, scheme))
            } else if u == nil {
                // (a switch waiting says what gives the numbers; the split by hand's numbers are Terminal's account's)
                Text(profile.show.planEnded ? NoPlanWords.menuLine(profile.show.planEndedSince)
                     : link == nil ? profile.show.numbersHint ?? "No numbers yet" : "No numbers yet")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(u == nil ? [] : limits) { l in
                HStack(spacing: 8) {
                    Text(l.name).font(.system(size: 11)).frame(width: 46, alignment: .leading).lineLimit(1)
                    LevelBar(p: l.p, height: 5, glow: false, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 5).frame(width: 110)
                    Text(Painter.pct(l.p)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(l.stale ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))     // old: dimmed
                        .frame(width: 36, alignment: .trailing)
                    Text(resetWords(l)).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                        .frame(width: 92, alignment: .leading)
                }
            }
            // the third row while credits are on, in the limits' own columns: the name, the bar (an empty column without a cap),
            // then the value across the percent and reset columns ("$6.40 of $10 this month", the period dropped when it
            // doesn't fit; "$6.40 this month" or "Cap $10" alone)
            if u != nil, let bar = u?.credits?.bar {
                let creditsStale = stale || profile.show.creditsOld(now: now)
                HStack(spacing: 8) {
                    Text(CreditsBar.title).font(.system(size: 11)).frame(width: 46, alignment: .leading).lineLimit(1)
                    Group {
                        if let p = bar.percent {
                            LevelBar(p: p, height: 5, glow: false, stale: creditsStale, tint: bar.color(stale: creditsStale))
                        } else { Color.clear }
                    }
                    .frame(width: 110, height: 5)
                    ViewThatFits(in: .horizontal) {
                        if let period = bar.period { menuCredits(bar, old: creditsStale, period: period) }
                        menuCredits(bar, old: creditsStale, period: nil)
                    }
                    .frame(width: 36 + 8 + 92, alignment: .leading)
                }
            }
            // right under the bars, in place of the menu's grey status item: old numbers' amber line, or the muted "Last
            // refresh failed: …" while they're recent
            if u != nil, let l = profile.show.numbersLine(now: now) {
                // a failed read while Claude reports a problem: the same line, with the status page behind it
                if profile.show.numbersLineSaysClaude(now: now), let n = profile.show.claudeNotice(now: now) {
                    ClaudeStatusLine(text: l.text, tone: n.tone, size: 10.5, open: { ClaudeStatusSetting.openPage(); close() })
                } else {
                    NumbersLine(text: l.text, old: l.old, size: 10.5)
                }
            }
            // Claude's own problem, in plain words (ClaudeStatus.notice); a resolved one stays muted for 30 minutes
            if let n = profile.show.claudeLine(now: now) {
                ClaudeStatusLine(text: n.text, tone: n.tone, size: 10.5, open: { ClaudeStatusSetting.openPage(); close() })
            }
            if let c = u?.credits, c.inUse(fiveHour: u?.fiveHour, weekly: u?.weekly, now: now) {
                CreditsLine(credits: c)
            }
            // the split by hand: the amber link under the numbers (they are the named Terminal account's)
            if let link {
                // (opening Settings brings cl_audit forward, which closes the menu)
                LineLink(text: SplitUsage.windowLine, color: .hex(0xf5b54a), size: 11.5) {
                    Installer.openSettings(link)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(width: 330, alignment: .leading)
    }

    /// The header: the profile's light and name, then a full limit's words (crimson), old numbers' amber tag ("43 MIN OLD")
    /// and, given `readAt`, when fresh numbers were read.
    private func header(_ full: FullLimit?, old: (at: Date, line: String)?, readAt: Date?) -> some View {
        HStack(spacing: 6) {
            ProfileLED(color: profile.entry.ownColor)
            Text("Claude \(profile.entry.name)").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            if let full {
                Text(full.resets.map { "\(full.title) · in \(TimeWords.countdown($0, now: now))" } ?? full.title)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: Painter.crimson)).lineLimit(1).fixedSize()
            }
            if let old {
                Text(OldNumbers.age(old.at, now: now)).font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .tracking(0.8).textCase(.uppercase).foregroundStyle(OldLook.amber(face, scheme)).lineLimit(1).fixedSize()
            } else if let readAt {
                readTime(readAt)
            }
        }
    }

    /// When fresh numbers were read, muted: "Updated 14:02 · 12 min ago".
    private func readTime(_ at: Date) -> some View {
        Text(OldNumbers.updatedAgo(at, now: now)).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }

    /// The Credits row's value: in the percent's weight and the level's colour, the period after it in the reset words' grey.
    private func menuCredits(_ bar: CreditsBar, old: Bool, period: String?) -> some View {
        HStack(spacing: 5) {
            Text(bar.value).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(bar.textColor(face, stale: old))
            if let period { Text(period).font(.system(size: 10.5)).foregroundStyle(.secondary) }
        }
        .lineLimit(1).minimumScaleFactor(0.8).fixedSize(horizontal: period != nil, vertical: false)
    }

    private func resetWords(_ l: Limit) -> String {
        guard let r = l.resets else { return "" }
        return AtLimit.isFull(l.p) ? TimeWords.back(r, now: now) : "in \(TimeWords.countdown(r, now: now))"
    }
}

/// A profile's settings ▸ Menu bar, in the one pattern of every card: its switch first (off, the card folds to it),
/// Style and Colours as tiles drawn the way your menu bar is now, Label and When full as segments, and the preview
/// strip at the foot, from "no numbers" to "full".
struct MenuBarCard: View {
    @Binding var entry: AccountEntry
    @Environment(\.face) private var face
    @State private var dark = MacAppearance.dark
    @State private var accentTick = 0           // the Mac's accent colour changed: draw again

    /// The previews: the profile as its limits fill up.
    static let lane: [(title: String, five: Double?, week: Double?, full: String?)] =
        [("no numbers yet", nil, nil, nil), ("plenty left", 12, 20, nil), ("half used", 55, 48, nil),
         ("at limit", 88, 72, nil), ("full", 100, 64, "1h 42m")]

    private var look: MenuBarLook { entry.menuBarLook }
    private func set(_ change: (inout MenuBarLook) -> Void) {
        var l = entry.menuBarLook; change(&l)
        withAnimation(.easeOut(duration: 0.12)) { entry.menuBarLook = l }
    }

    /// The icon in a look, for this profile at these levels, on a dark or light bar.
    private func glyph(_ l: MenuBarLook, _ five: Double?, _ week: Double?, full: String? = nil, dark: Bool) -> NSImage {
        let item = MenuBarGlyph.Item(label: entry.label.isEmpty ? "?" : entry.label, accent: entry.accentNSColor,
                                     five: five, week: week, countdown: full)
        return MenuBarGlyph(look: l, item: item).image(dark: dark)
    }

    /// A piece of menu bar with the icon on it.
    /// shrink: the preview strip, five side by side, may scale the icon down (never up) to fit its column; with a label
    /// or a countdown they're wider than a column's fifth.
    private func bar(_ img: NSImage, dark: Bool, shrink: Bool = false) -> some View {
        Group {
            if shrink {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: img.size.width, maxHeight: img.size.height)
            } else {
                Image(nsImage: img).fixedSize()
            }
        }
            .padding(.horizontal, shrink ? 4 : 7).frame(maxWidth: shrink ? .infinity : nil).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(dark ? Color(white: 0.13) : Color(white: 0.93)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(dark ? Color.white.opacity(0.09) : Color.black.opacity(0.12)))
    }

    enum LabelChoice: String, Identifiable { case none, label; var id: String { rawValue } }

    /// A look with one choice changed, drawn at sample levels in your menu bar: a tile's picture.
    private func tilePicture(_ change: (inout MenuBarLook) -> Void) -> AnyView {
        var l = look; change(&l)
        return AnyView(bar(glyph(l, 55, 77, dark: dark), dark: dark, shrink: true))
    }

    var body: some View {
        let _ = accentTick
        SCard(title: "Menu bar", info: "An icon for this profile in the menu bar, like its Dock icon: drawn by the cl_audit agent, so it works with or without the Dock icon. Its menu has the limits, Open Claude window, Refresh now and Profile settings. The icons stand in the order of the profiles in Settings, left to right, and that order wins over a ⌘-drag in the menu bar.") {
            SRow(label: "In the menu bar", info: "On: an icon for this profile in the menu bar. Off: none; the usage is read either way.", first: true) {
                SSwitch(isOn: $entry.menuBar, on: "shows the usage", off: "no icon",
                        progress: { on, since in MenuBarItems.progress(entry.id, on, since: since) })
            }
            if entry.menuBar {
                SRow(label: "Style", info: "How the icon draws the usage: two bars (the 5-hour limit over the week), a ring (the week outside, the 5-hour limit inside), with or without the fuller limit as a number, or just numbers.", stacked: true) {
                    TileGrid(tiles: MenuBarStyle.allCases.map { st in
                        .init(id: st, title: st.title, help: "\(st.title): \(st.blurb)", picture: tilePicture { $0.style = st })
                    }, selected: look.style, minWidth: 96, pictureHeight: 24) { st in set { $0.style = st } }
                }
                SRow(label: "Colours", info: "Levels: green, amber, red, then crimson from 95 % as the limits fill up. System: the menu bar's own colour, like Apple's icons (a full limit shows by its countdown, as macOS doesn't colour these icons). Accent: your Mac's accent colour, following it when it changes. Profile colour: this profile's colour.", stacked: true) {
                    TileGrid(tiles: MenuBarColours.allCases.map { c in
                        .init(id: c, title: c.title, help: "\(c.title): \(c.blurb)", picture: tilePicture { $0.colours = c })
                    }, selected: look.colours, minWidth: 96, pictureHeight: 24) { c in set { $0.colours = c } }
                }
                SRow(label: "Label", info: "The profile's label before its icon (\"MAIN\"), or none.") {
                    SSegments(options: [LabelChoice.none, .label],
                              selection: Binding(get: { look.label ? .label : .none }, set: { v in set { $0.label = v == .label } }),
                              title: { $0 == .label ? "Profile label" : "None" })
                }
                SRow(label: "When full", info: "While a full limit holds the profile back: its countdown beside the icon (\"1h 42m\"), or the icon in crimson only. With the System colours it's always the countdown.") {
                    SSegments(options: MenuBarWhenFull.allCases,
                              selection: Binding(get: { look.colours == .system ? .countdown : look.whenFull }, set: { v in set { $0.whenFull = v } }),
                              enabled: { $0 == .countdown || look.colours != .system }, title: { $0.title })
                }
                if look.colours == .system { SRowLine(text: "System colours can't turn crimson: a full limit shows its countdown.") }
                PreviewStrip(caption: "your menu bar (\(dark ? "dark" : "light")), then as the limit fills up",
                             items: Self.lane.map { s in
                                 .init(title: s.title, picture: AnyView(bar(glyph(look, s.five, s.week, full: s.full, dark: dark), dark: dark, shrink: true)))
                             })
            }
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: MacAppearance.changed)) { _ in dark = MacAppearance.dark }
        .onReceive(NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)) { _ in accentTick += 1 }
    }
}
