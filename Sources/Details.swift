// Panels next to the Dock icon: the compact one a click shows for a few seconds, and the large one
// (double-click, ⌥-click, long press) with both limits, reset times, the login and buttons. The large
// one closes on Escape, on a click elsewhere, or on a second click. Here: what they say, from the profile's one value, and where and
// how long they show. The views are audit_ui's (DetailsViews.swift, PanelDesigns.swift).

import AddressPrivacy
import AppKit
import audit_ui
import ClaudeAuth
import ProfileCore

struct DetailsInfo {
    var name: String
    var icon: NSImage
    var login: String?
    var expected: String?
    var mismatch: Bool
    var plan: String?
    var fiveHour: Double?
    var fiveHourResets: Date?
    var weekly: Double?
    var weeklyResets: Date?
    var updated: Date?
    var source: String?
    var problem: String?
    var renewNote: String?
    var needsLogin: Bool
    var design: PanelDesign = .glow
    /// The profile's own colour for its light before the name (ProfileLED); nil: none of its own, the light unlit.
    var ownColor: TileColor? = nil
    var refreshing = false
    var scoped: [ScopedLimit] = []
    var credits: Credits? = nil
    /// The credits read past the bars' grey threshold (ProfileShow.creditsOld): their bar in grey.
    var creditsOld = false
    var noFiveHour = false              // the plan has no 5-hour limit (Ultra): no 5-hour row
    /// Why there are no numbers when the sign-in is the reason ("Sign-in expired", "Signed out"): the age line says it.
    var noNumbers: String? = nil
    /// Old numbers (ProfileDisplay's grey tier): the bars hatched and the numbers dimmed, as on the card and the menu.
    var stale = false
    /// Single limits past that threshold while others were seen since (ProfileShow.oldLimits), by the limits' ids.
    var oldLimits: Set<String> = []
    /// The line under the bars (ProfileShow.numbersLine): old numbers' amber "Numbers from 14:02 · why", or the muted "Last
    /// refresh failed: …"; it says the problem then.
    var numbersLine: (text: String, old: Bool)? = nil
    /// The plan ended (ProfileShow.planEnded): the one muted line (NoPlanWords.limitsLine) in place of the limits.
    var planEndedLine: String? = nil

    /// The active account (AccountResolver, from the profile's record): green lamp and "in use"; nil: the sign-in line.
    var active: String? = nil
    var activeLit = true
    /// "Usage: Claude Code on b…" when the numbers are another account's, or why Claude Code's account is shown.
    var activeNote: String? = nil
    /// The split by hand (SplitUsage): its compact key, "Sign in" (Terminal's sign-in to the window's account), in the keys
    /// row beside the others; nil otherwise.
    var splitKey: String? = nil
    /// The split by hand: the amber line "Claude window on another account ›", a link to the profile's Settings ▸ Accounts
    /// at the band (the card's), the window key amber, and the TERMINAL | APP badge beside the name.
    var splitLink: SettingsLink? = nil
    /// The profile's Claude window is open (the window key's lamp, its words: Show window or Open window).
    var windowOpen = false
    /// After the account line's address, muted: "· Terminal" in the split (the address is Terminal's account).
    var activeWho: String? = nil
    /// The week full, a sign-in that reads, and the folder's Claude Code offering week resets as the status record says
    /// (offersWeekResets, written by the agent's reader; the icon never reads .claude.json): the green Use reset key.
    var weekReset = false
}

extension DetailsInfo {
    /// The account line's address as the panel draws it: the account in use (with its lamp); else the sign-in's, or "No
    /// Claude Code sign-in" (`lamp` false).
    var accountLine: (text: String, lamp: Bool) {
        if let a = active { return (a, true) }
        return (login ?? "No Claude Code sign-in", false)
    }

    var limits: [Limit] {
        ((noFiveHour ? [] : [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: fiveHour, resets: fiveHourResets, window: 5 * 3600)])
            + [Limit(id: "wk", title: "Week", name: "Week", p: weekly, resets: weeklyResets, window: 7 * 86400)]
            + scoped.map(\.limit)).map { var l = $0; l.stale = stale || oldLimits.contains(l.id); return l }
    }

    /// The Dock icon's panel for a profile, all from its one value (ProfileShow): the numbers and their grey, the lamp, the
    /// line and the key in the panel's fixed width (the split's short line and short key), the age line: when the numbers
    /// were read (the split's too, though none show), else the words for none.
    @preconcurrency @MainActor static func of(_ s: ProfileShow, name: String, icon: NSImage, problem: String?, refreshing: Bool = false) -> DetailsInfo {
        let u = s.usage, d = s.display, e = s.entry
        var info = DetailsInfo(
            name: name, icon: icon, login: s.record?.loginEmail, expected: s.record?.expectedEmail, mismatch: d.otherAccount,
            plan: s.plan, fiveHour: u?.fiveHour, fiveHourResets: u?.fiveHourResets, weekly: u?.weekly,
            weeklyResets: u?.weeklyResets, updated: d.readAt, source: u?.source, problem: problem, renewNote: s.record?.renewNote,
            needsLogin: d.needsLogin, design: e.panelDesign, ownColor: e.ownColor, refreshing: refreshing,
            scoped: e.showFable ? u?.scoped ?? [] : [], credits: u?.credits, noFiveHour: s.record?.noFiveHour == true,
            noNumbers: s.noNumbersWords, stale: d.tier == .stale)
        info.active = s.view.label
        info.activeLit = d.lamp; info.activeNote = s.lineWords(short: true)
        // the split by hand: the card's amber line and its link in place of the old two lines, and the compact Sign in
        if let link = UsageNotice.of(AccountRow(entry: e, show: s))?.link {
            info.splitLink = link; info.activeNote = nil
            // the account line names Terminal's account (the one read), with "· Terminal" and the amber lamp
            if let code = s.splitWords?.code { info.active = code; info.activeWho = "· Terminal" }
            if case .logInCode = d.key { info.splitKey = SplitUsage.panelSignInKey }
        }
        info.windowOpen = e.claudeWindow && DockTile.windowOpen(e.id)
        // the week full: Use reset, by the card's rule with the gate's answer from the record (the icon never reads .claude.json)
        info.weekReset = WeekReset.asKey(s, offered: s.record?.offersWeekResets == true, now: Date())
        info.creditsOld = s.creditsOld(); info.oldLimits = s.oldLimits()
        info.numbersLine = s.numbersLine()
        if s.planEnded, d.sign == .ok { info.planEndedLine = NoPlanWords.limitsLine(s.planEndedSince) }
        return info
    }

    /// What the panel's views show for it.
    var value: DetailsValue {
        let line = accountLine
        return DetailsValue(
            name: name, icon: icon, light: ProfileLED.lamp(ownColor).color, plan: plan.map(Account.planWords), limits: limits, design: design,
            credits: credits, creditsOld: creditsOld, planEndedLine: planEndedLine,
            numbersLine: numbersLine.map { DetailsValue.NumbersWords(text: $0.text, old: $0.old) },
            account: line.text, accountLamp: line.lamp, accountLit: activeLit, accountWho: activeWho, accountNote: activeNote,
            split: splitLink.map { DetailsValue.SplitLine(words: SplitUsage.windowLine, link: $0) }, splitKey: splitKey, windowOpen: windowOpen,
            mismatch: mismatch, expected: expected, problem: problem, renewNote: renewNote, needsLogin: needsLogin,
            weekReset: weekReset ? DetailsValue.KeyWords(words: WeekReset.keyWords, help: WeekReset.help) : nil,
            updated: updated, source: source, refreshing: refreshing, noNumbers: noNumbers)
    }
}

extension AgeWords {
    /// How old numbers are, in the words every surface uses (OldNumbers).
    static func of(_ at: Date, now: Date) -> AgeWords {
        AgeWords(updated: OldNumbers.updated(at, now: now), time: OldNumbers.time(at, now: now), ago: OldNumbers.ago(at, now: now),
                 old: OldNumbers.age(at, now: now))
    }
}

extension DetailsActions {
    /// The amber line's link goes through cl_audit's open-settings.
    @preconcurrency @MainActor init(openClaude: @escaping () -> Void, refresh: @escaping () -> Void, settings: @escaping () -> Void, logIn: @escaping () -> Void,
         close: @escaping () -> Void = {}, dashboard: @escaping () -> Void = {}, weekReset: @escaping () -> Void = {}) {
        self.init(openClaude: openClaude, refresh: refresh, settings: settings, logIn: logIn, close: close, dashboard: dashboard,
                  openLink: { Installer.openSettings($0) }, weekReset: weekReset)
    }
}

extension DetailsView {
    init(info: DetailsInfo, actions: DetailsActions) {
        self.init(value: info.value, privacy: AddressPrivacy.shared, age: AgeWords.of, actions: actions)
    }
}

extension CompactView {
    init(info: DetailsInfo, onClose: (() -> Void)? = nil) { self.init(value: info.value, onClose: onClose) }
}

extension TimeGone {
    /// As the views draw it.
    var look: TimeGoneLook { self == .bar ? .bar : .mark }
}

extension CardLimits {
    init(limits: [Limit], design: PanelDesign, large: Bool = false, credits: Credits? = nil, fullBox: Bool = true, creditsOld: Bool = false,
         timeGone: TimeGone? = nil) {
        self.init(limits: limits, design: design, large: large, credits: credits, fullBox: fullBox, creditsOld: creditsOld, look: timeGone?.look)
    }
}

extension DetailsController {
    /// A sample panel as a PNG, for checking the designs (`--render-panel`).
    static func renderSample(to path: String, design: PanelDesign, large: Bool) {
        let m = TileModel(label: "MAIN", fiveHour: 24, weekly: 58, stale: false, style: .bars)
        let info = DetailsInfo(name: "main", icon: Painter.image(m, pixels: 128), login: "you@example.com", expected: nil,
                               mismatch: false, plan: "max", fiveHour: 24,
                               fiveHourResets: Date().addingTimeInterval(3 * 3600 + 57 * 60),
                               weekly: 58, weeklyResets: Date().addingTimeInterval(2 * 3600 + 7 * 60), updated: Date(),
                               source: "Anthropic", problem: nil, renewNote: nil, needsLogin: false,
                               design: design, ownColor: .orange)
        let actions = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
        let png = large ? DetailsPicture.png(DetailsView(info: info, actions: actions)) : DetailsPicture.png(CompactView(info: info))
        try? png?.write(to: URL(fileURLWithPath: path))
    }
}

@preconcurrency @MainActor
final class DetailsController {
    /// Posted (to every icon app) when one of them opens a panel, so the others close theirs.
    static let panelOpened = NoticeNames.app("panel-opened")
    private let me = Bundle.main.bundleIdentifier ?? "usage"
    private var othersObserver: NSObjectProtocol?

    init() {
        othersObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.panelOpened, object: nil, queue: .main) { [weak self] note in
            let who = note.object as? String
            MainActor.assumeIsolated {
                guard let self, who != self.me else { return }
                self.endPeek()
                if self.isShown { self.close() }
            }
        }
    }

    private func announce() {
        DistributedNotificationCenter.default().postNotificationName(Self.panelOpened, object: me, userInfo: nil,
                                                                     deliverImmediately: true)
    }

    private var panel: DetailsPanel?
    private var closedAt = Date.distantPast
    private var observer: NSObjectProtocol?

    var isShown: Bool { panel?.isVisible == true }

    /// Opens the panel if it isn't showing (a double-click must not close it again).
    func open(_ info: DetailsInfo, _ actions: DetailsActions) {
        if !isShown { show(info, actions) }
    }

    func toggle(_ info: DetailsInfo, _ actions: DetailsActions) {
        if isShown { close(); return }
        // The click on the icon that closed the panel (by taking focus) shouldn't reopen it.
        if Date().timeIntervalSince(closedAt) < 0.4 { return }
        show(info, actions)
    }

    func close() {
        panel?.orderOut(nil)
        closedAt = Date()
        stopClickWatch()
    }

    /// For a long press: the Dock is showing its menu, so the panel comes up without taking focus
    /// (the menu has it) and closes on the next click outside it.
    func openBesideDockMenu(_ info: DetailsInfo, _ actions: DetailsActions) {
        endPeek()
        if !isShown { show(info, actions, takeFocus: false) }
    }

    // Clicks outside the panel close it, also while another app (the Dock) has focus.
    private var globalClicks: Any?
    private var localClicks: Any?

    private func startClickWatch() {
        stopClickWatch()
        let shownAt = Date()
        let outside: (NSPoint) -> Bool = { [weak self] point in
            guard let f = self?.panel?.frame else { return false }
            return !f.contains(point) && Date().timeIntervalSince(shownAt) > 0.3
        }
        globalClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if outside(NSEvent.mouseLocation) { self?.close() }
        }
        localClicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if e.window !== self?.panel, outside(NSEvent.mouseLocation) { self?.close() }
            return e
        }
    }

    private func stopClickWatch() {
        if let g = globalClicks { NSEvent.removeMonitor(g); globalClicks = nil }
        if let l = localClicks { NSEvent.removeMonitor(l); localClicks = nil }
    }

    // MARK: compact peek

    private var peekPanel: PeekPanel?
    private var peekTimer: Timer?

    func peek(_ info: DetailsInfo, seconds: Double) {
        let host = PanelHostingView(rootView: CompactView(info: info, onClose: { [weak self] in self?.endPeek(animated: true) }))
        let size = host.fittingSize
        let p = peekPanel ?? PeekPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = false          // stays up while Claude comes to the front
        p.ignoresMouseEvents = false        // its ✕ can be clicked
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.setFrame(Self.frame(for: size), display: true)
        p.alphaValue = 1
        announce()
        p.orderFrontRegardless()
        peekPanel = p
        peekTimer?.invalidate()
        peekTimer = Timer.scheduledTimer(withTimeInterval: max(seconds, PeekDuration.range.lowerBound), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.endPeek(animated: true) }
        }
    }

    func endPeek(animated: Bool = false) {
        peekTimer?.invalidate(); peekTimer = nil
        guard let p = peekPanel, p.isVisible else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 },
                                                 completionHandler: { MainActor.assumeIsolated { self.peekPanel?.orderOut(nil); self.peekPanel?.alphaValue = 1 } })
        } else {
            p.orderOut(nil)
        }
    }

    /// Refresh keeps the panel open; the other actions close it first.
    private func wrap(_ actions: DetailsActions) -> DetailsActions {
        DetailsActions(
            openClaude: { [weak self] in self?.close(); actions.openClaude() },
            refresh: actions.refresh,
            settings: { [weak self] in self?.close(); actions.settings() },
            logIn: { [weak self] in self?.close(); actions.logIn() },
            close: { [weak self] in self?.close() },
            dashboard: { [weak self] in self?.close(); actions.dashboard() },
            weekReset: { [weak self] in self?.close(); actions.weekReset() })
    }

    /// New numbers for a panel that's open (after a refresh), without closing it. A panel that changes width (a limit
    /// filled up or reset) keeps its middle and its edge nearest the Dock.
    func update(_ info: DetailsInfo, _ actions: DetailsActions) {
        guard isShown, let p = panel, let host = p.contentView as? PanelHostingView<DetailsView> else { return }
        host.rootView = DetailsView(info: info, actions: wrap(actions))
        let size = host.fittingSize, old = p.frame
        guard abs(size.width - old.width) > 0.5 || abs(size.height - old.height) > 0.5 else { return }
        p.setFrame(NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height), display: true)
    }

    private func show(_ info: DetailsInfo, _ actions: DetailsActions, takeFocus: Bool = true) {
        let wrapped = wrap(actions)
        let host = PanelHostingView(rootView: DetailsView(info: info, actions: wrapped))
        let size = host.fittingSize

        let p = panel ?? DetailsPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.setFrame(Self.frame(for: size), display: true)
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p,
                                                              queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        }
        panel = p
        p.hidesOnDeactivate = false
        announce()
        startClickWatch()
        if takeFocus {
            NSApp.activate(ignoringOtherApps: true)
            p.makeKeyAndOrderFront(nil)
        } else {
            p.orderFrontRegardless()
        }
    }

    /// Next to the Dock icon that was clicked, on whichever side the Dock is.
    static func frame(for size: NSSize) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let full = screen.frame, visible = screen.visibleFrame, gap: CGFloat = 8
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, visible.minX + gap), visible.maxX - size.width - gap) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, visible.minY + gap), visible.maxY - size.height - gap) }
        var origin: NSPoint
        if visible.minX > full.minX + 4 {            // Dock on the left
            origin = NSPoint(x: visible.minX + gap, y: clampY(mouse.y - size.height / 2))
        } else if visible.maxX < full.maxX - 4 {     // Dock on the right
            origin = NSPoint(x: visible.maxX - size.width - gap, y: clampY(mouse.y - size.height / 2))
        } else if visible.minY > full.minY + 4 {     // Dock at the bottom
            origin = NSPoint(x: clampX(mouse.x - size.width / 2), y: visible.minY + gap)
        } else {                                     // Dock hidden: just above the pointer
            origin = NSPoint(x: clampX(mouse.x - size.width / 2), y: min(mouse.y + 70, visible.maxY - size.height - gap))
        }
        return NSRect(origin: origin, size: size)
    }
}
