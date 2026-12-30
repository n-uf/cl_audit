// Menu bar: each profile can have its own icon in the menu bar, exactly like its Dock icon: switched on and styled in
// that profile's settings (Menu bar card), drawn by the agent (it runs whatever is open, quit or hidden, so the icons
// work with no Dock icons at all), each with its own menu. They stand in the profile order, left to right, and that
// order wins over a ⌘-drag (MenuBarOrder.swift).
//
// An icon is one of six styles (two bars, a ring, a number, with or without the number), in the level colours, the
// system's own (drawn the way macOS draws its icons: white or black, dimmed on an inactive screen), the Mac's accent
// colour or the profile's colour, with its label if asked; while a limit holds it back, the countdown or just red.

import AppKit
import audit_ui
import ClaudeAuth
import CLUI
import ProfileCore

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
@preconcurrency @MainActor
final class MenuBarItems: NSObject, NSMenuDelegate {
    /// An icon that isn't a Claude profile's (a Codex or Antigravity profile's, ToolMenuBar.swift), as it is put up beside them.
    struct Extra {
        var id: String                  // its key among the icons, never a Claude profile's id
        var look: MenuBarLook
        var item: MenuBarGlyph.Item
        var words: String               // the tooltip and the accessibility label
    }

    /// Where those icons come from.
    struct Extras {
        var icons: @MainActor (_ now: Date) -> [Extra]
        /// Every profile's key, Claude's and theirs, in the one order.
        var order: @MainActor () -> [String]
        /// Fills the menu of the icon `id`; false: none of theirs.
        var fill: @MainActor (_ id: String, _ menu: NSMenu, _ now: Date) -> Bool
    }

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
    /// The other AI tools' icons; nil: there are none (a check).
    var extras: Extras?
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
        let others = extras?.icons(now) ?? []
        var ids = list.map(\.entry.id) + others.map(\.id)
        if !others.isEmpty, let order = extras?.order() {
            // the one order of all profiles; one it doesn't name stays where it is, after those it does
            let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            ids = ids.enumerated().sorted { (rank[$0.element] ?? Int.max, $0.offset) < (rank[$1.element] ?? Int.max, $1.offset) }.map(\.element)
        }
        arrange(ids, anyProfile: !all.isEmpty, now: now)       // (Capacity counts Claude's profiles alone)
        for p in list { draw(p, now: now) }
        for e in others { draw(e) }
    }

    private func draw(_ e: Extra) {
        guard let button = items[e.id]?.item?.button else { return }
        button.image = MenuBarGlyph(look: e.look, item: e.item).image()
        button.title = ""
        button.imagePosition = .imageOnly
        button.toolTip = e.words
        button.setAccessibilityLabel(e.words)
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
        // so does an icon seen out of order on a later look (MenuBarOrder.swift). Never while the user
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
        if extras?.fill(id, menu, now) == true { return }
        guard let p = profiles().first(where: { $0.entry.id == id }) else { return }
        // (a click on the status line opens the status page and closes the menu)
        let row = NSMenuItem(); row.view = MenuBarRow(profile: p, now: now, close: { [weak menu] in menu?.cancelTracking() }).menuView()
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
        case .signIn: ClaudeLogin.logIn(profile: e)
        case .addAccount: ClaudeLogin.logIn(Account(e), email: nil)  // Settings ▸ Accounts' Sign in with another account…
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
