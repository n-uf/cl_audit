// Menu bar: the app's side of a profile's row at the top of its menu, and of its settings ▸ Menu bar card: what they show, and what a
// choice does. The views are audit_ui's (MenuBarRow.swift, MenuBarCard.swift); the icons and their menus are MenuBarItems.swift's.

import AppKit
import audit_ui
import Combine
import ProfileCore

extension MenuBarRow {
    /// `close`: closes the menu the row sits in (a click on the status line, which opens a page).
    init(profile p: MenuBarItems.Profile, now: Date, close: @escaping () -> Void = {}) {
        self.init(value: MenuBarRowValue(p, now: now), openStatus: { ClaudeStatusSetting.openPage(); close() },
                  // (opening Settings brings cl_audit forward, which closes the menu)
                  openLink: { if let link = Self.splitLink(p) { Installer.openSettings(link) } })
    }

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
}

extension MenuBarRowValue {
    @preconcurrency @MainActor init(_ p: MenuBarItems.Profile, now: Date) {
        self.init()
        let u = p.usage, d = p.display, show = p.show
        let link = MenuBarRow.splitLink(p), why = MenuBarRow.signInWords(p)
        name = p.entry.name; light = ProfileLED.lamp(p.entry.ownColor).color
        full = d.full(now: now).map { f in f.resets.map { "\(f.title) · in \(TimeWords.countdown($0, now: now))" } ?? f.title }
        let old = u == nil ? nil : show.old(now: now)
        oldAge = old.map { OldNumbers.age($0.at, now: now) }
        // fresh numbers always say when they were read: beside a full limit's words when it fits, else on a line of their own
        if u != nil, old == nil { readAt = show.record?.updatedAt.map { OldNumbers.updatedAgo($0, now: now) } }
        // (the split by hand: Terminal's account, the one read, "· Terminal", as the card and the Dock panel name it)
        let splitCode = link != nil ? show.splitWords?.code : nil
        account = (splitCode.map(AccountNames.short) ?? show.view.inUseLine).map { $0 + (splitCode != nil ? " · Terminal" : "") }
        lit = d.lamp
        // (with no numbers and the sign-in's own words below, "Numbers for another account…" would say it twice)
        if link == nil, let n = MenuBarRow.lineWords(p), why == nil || n != AccountResolver.staleWords { line = n }
        signIn = why
        // (a switch waiting says what gives the numbers; the split by hand's numbers are Terminal's account's)
        if u == nil {
            noNumbers = show.planEnded ? NoPlanWords.menuLine(show.planEndedSince) : link == nil ? show.numbersHint ?? "No numbers yet" : "No numbers yet"
        }
        if let u {
            let some = show.oldLimits()
            limits = Limit.card(fiveHour: u.fiveHour, fiveHourResets: u.fiveHourResets, weekly: u.weekly, weeklyResets: u.weeklyResets, scoped: u.scoped,
                                noFiveHour: u.noFiveHour, fable: p.entry.showFable).map { var l = $0; l.stale = d.tier == .stale || some.contains(l.id); return l }
            for l in limits { if let r = l.resets { resets[l.id] = AtLimit.isFull(l.p) ? TimeWords.back(r, now: now) : "in \(TimeWords.countdown(r, now: now))" } }
            credits = u.credits?.bar; creditsOld = d.tier == .stale || show.creditsOld(now: now)
            if let c = u.credits, c.inUse(fiveHour: u.fiveHour, weekly: u.weekly, now: now) { creditsInUse = c }
            if let l = show.numbersLine(now: now) {
                numbers = Numbers(text: l.text, old: l.old, claude: show.numbersLineSaysClaude(now: now) ? show.claudeNotice(now: now)?.tone : nil)
            }
        }
        claude = show.claudeLine(now: now).map { Claude(text: $0.text, tone: $0.tone) }
        if link != nil { self.link = SplitUsage.windowLine }
    }
}

// MARK: - The settings card

/// The Mac's look as the card's previews follow it: dark or light, drawn again when it or the accent colour changes.
@preconcurrency @MainActor
final class MenuBarLookWatch: ObservableObject {
    @Published private(set) var dark = MacAppearance.dark
    private var watching: [AnyCancellable] = []

    init() {
        watching = [DistributedNotificationCenter.default().publisher(for: MacAppearance.changed).sink { [weak self] _ in self?.dark = MacAppearance.dark },
                    NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification).sink { [weak self] _ in self?.objectWillChange.send() }]
    }
}

extension MenuBarCard {
    init(entry: AccountEntry, edit: @escaping EntryEdit) {
        self.init(icon: entry.id, on: entry.menuBar, look: entry.menuBarLook, label: entry.label, accent: entry.accentNSColor,
                  setOn: { on in edit { $0.menuBar = on } }, choose: { look in edit { $0.menuBarLook = look } })
    }

    /// The card of any profile's icon. `icon`: its key among the menu bar's icons.
    init(icon: String, on: Bool, look: MenuBarLook, label: String, accent: NSColor, info: String = MenuBarCardValue.claudeInfo,
         setOn: @escaping (Bool) -> Void, choose: @escaping (MenuBarLook) -> Void) {
        self.init(
            owner: LiveOwner(MenuBarLookWatch()),
            value: MenuBarCardValue(
                on: on, look: MenuBarChoices(look),
                styles: MenuBarStyle.allCases.map { LookOption(id: $0.rawValue, title: $0.title, help: "\($0.title): \($0.blurb)") },
                colours: MenuBarColours.allCases.map { LookOption(id: $0.rawValue, title: $0.title, help: "\($0.title): \($0.blurb)") },
                whenFulls: MenuBarWhenFull.allCases.map { LookOption(id: $0.rawValue, title: $0.title) },
                countdownOnly: look.colours == .system ? MenuBarWhenFull.countdown.rawValue : nil, info: info),
            dark: { ($0.object as! MenuBarLookWatch).dark },
            glyph: { choices, five, week, full, dark in
                MenuBarGlyph(look: MenuBarLook(choices), item: MenuBarGlyph.Item(label: label.isEmpty ? "?" : label, accent: accent,
                                                                                 five: five, week: week, countdown: full)).image(dark: dark)
            },
            setOn: setOn,
            progress: { on, since in MenuBarItems.progress(icon, on, since: since) },
            choose: { choose(MenuBarLook($0)) })
    }
}

extension MenuBarChoices {
    init(_ l: MenuBarLook) { self.init(style: l.style.rawValue, colours: l.colours.rawValue, whenFull: l.whenFull.rawValue, label: l.label) }
}

extension MenuBarLook {
    init(_ c: MenuBarChoices) {
        self.init()
        style = MenuBarStyle(rawValue: c.style) ?? style
        colours = MenuBarColours(rawValue: c.colours) ?? colours
        whenFull = MenuBarWhenFull(rawValue: c.whenFull) ?? whenFull
        label = c.label
    }
}
