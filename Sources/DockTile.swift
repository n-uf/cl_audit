import AppKit
import ProfileCore

// The Dock tile plug-in's shared parts (DockTile/Plugin.swift is the plug-in): its name in an app, the class name each
// profile's copy registers, and its heartbeat and log in the agent's folder (docktile/<id>.beat, docktile/<id>.log).
// The heartbeat is the file the plug-in writes each time the Dock draws a profile's tile through it.

enum DockTile {
    /// The plug-in bundle in cl_audit.app's PlugIns (unused there: cl_audit.app names no Dock tile plug-in) and in each
    /// Dock icon app's, which does (Installer.install).
    static let bundleName = "Dock Tile.docktileplugin"
    /// The plug-in's own class, which every copy carries; macOS creates the subclass the copy registers (className).
    static let baseClass = "ClAuditDockTileBase"

    /// The class a profile's copy registers and its Info.plist names: one per profile and build, so copies loaded into one
    /// Dock process never answer for each other (and a new build's copy is never the old one's class).
    static func className(_ id: String, build: String) -> String {
        "ClAuditDockTile_" + Data(id.utf8).map { String(format: "%02x", $0) }.joined() + "_" + build
    }

    /// A profile id as a file name may carry it, else nil: the plug-in reads it from a copy's Info.plist and names its
    /// heartbeat and log by it. Any letters (Store.newID keeps a name's own, "café" included); never a folder step, a
    /// hidden name, a control character or more than 200 bytes.
    static func plainID(_ id: String) -> String? {
        !id.isEmpty && id.utf8.count <= 200 && !id.hasPrefix(".") && !id.contains("/")
            && !id.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) ? id : nil
    }

    static var folder: URL { Store.folder.appendingPathComponent("docktile") }
    static func beatURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).beat") }
    static func logURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).log") }

    /// A profile's heartbeat, log and window word go with its Dock icon app (or the profile): an old heartbeat would
    /// otherwise read as the Dock drawing a new copy's tile.
    static func forget(_ id: String) {
        guard plainID(id) != nil else { return }
        for u in [beatURL(id), logURL(id), logURL(id).appendingPathExtension("1"), windowURL(id)] { try? FileManager.default.removeItem(at: u) }
    }

    /// The Dock draws the profile's tile now: its heartbeat is fresh (Settings' Runs line asks this).
    static func drawn(_ id: String, now: Date = Date()) -> Bool { fresh(lastBeat(id), now: now) }

    /// A heartbeat within TileTracker.fresh and not in the future (a clock moved back): the one test, for the agent's
    /// tracker and Settings alike.
    static func fresh(_ beat: Date?, now: Date = Date()) -> Bool {
        beat.map { now.timeIntervalSince($0) }.map { $0 >= 0 && $0 < TileTracker.fresh } ?? false
    }

    /// When the Dock last drew the profile's tile through the plug-in, or nil.
    static func lastBeat(_ id: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: beatURL(id).path))?[.modificationDate] as? Date
    }

    /// The argument of a Dock icon app an update restarted for you (Installer.sync): it starts quietly (--no-follow) but
    /// stays yours, so the agent doesn't quit it once the Dock draws the tile.
    static let startedByYou = "--started-by-you"

    /// The agent's own start of a Dock icon app: quiet (--no-follow) and not restarted for you.
    static func agentStarted(_ args: [String]) -> Bool { args.contains("--no-follow") && !args.contains(startedByYou) }

    // MARK: the window dot

    /// Whether the profile's Claude window runs, as the agent last saw it ("1" or "0" in docktile/<id>.window): the
    /// plug-in draws the open dot from it (the agent reads; the plug-in only draws). The agent posts `windowNote` (the
    /// profile's id) when it changes.
    static func windowURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).window") }
    static let windowNote = Notification.Name("local.usage-n-uf.docktile-window")

    /// The agent's word on the window (a capped read: the plug-in reads it in the Dock's process). No word: closed.
    static func windowOpen(_ id: String) -> Bool {
        SafeRead.whole(windowURL(id).path, max: 16).map { String(decoding: $0, as: UTF8.self).hasPrefix("1") } ?? false
    }

    /// The agent's write, only when it changed, with the notice.
    static func setWindowOpen(_ id: String, _ open: Bool) {
        guard windowOpen(id) != open || !FileManager.default.fileExists(atPath: windowURL(id).path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data((open ? "1" : "0").utf8).write(to: windowURL(id), options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(windowNote, object: id, userInfo: nil, deliverImmediately: true)
    }
}

// MARK: - the Dock tile's own right-click menu

/// The right-click menu of a profile's Dock icon, one small menu whether its app runs (IconApp.profileMenu, under the rows
/// macOS adds: Options, Show All Windows, Hide, Quit) or not (the Dock tile plug-in's, macOS adding Options and Open), and
/// the menu bar icon's below its row (`header` false). The words are cl_quick's where both apps say the same thing
/// ("Claude Main", "5-hour", "Week", "5-hour full · in 1h 42m", "No usage yet", "Signed out", "The sign-in stopped
/// working", "Switch Main to …"). The plug-in starts nothing itself: Quick chat and Refresh now post the notices the Dock
/// icon app posts; the rest ask the agent (DockTile.menuNote). Short names only, one row of at most 40 characters each
/// (MenuRows).
enum DockTileMenu {
    enum Act: String, CaseIterable {
        case signIn, switchTo, quickChat, openWindow, quitWindow, quitKeep, refresh, dashboard, settings
    }
    indirect enum Row: Equatable {
        case title(String, lamp: Bool)  // the profile and its account in use (the lamp: in use, its numbers may show)
        case info(String)
        case full(String)               // a full limit, drawn in crimson
        case separator
        case action(String, Act, String) // the profile's id, or for a switch the Switch page's key ("<profile>~<standby>")
        case submenu(String, [Row])     // "Claude window ▸"
    }

    /// The longest row, in characters.
    static let rowCharacters = 40

    /// The menu's rows for a profile and its value now:
    ///   Claude Main · ann                    the profile and its account in use, the lamp while in use
    ///   5-hour 34% · Week 12%                one status line: the numbers, a full limit, or the short reason
    ///   Sign Terminal in to ann…             the way back: in a split both (and the switch to Terminal's account),
    ///   Switch Main to bob…                  else at most one (Sign in…, or the account with room while a limit is full)
    ///   ———
    ///   Claude window ▸                      Open while it's closed; Show, Quit (and Quit and keep, the app running)
    ///   Quick chat · Refresh now
    ///   ———
    ///   Dashboard · Profile settings…
    /// `windowOpen`: the Claude window runs; `appRunning`: the Dock icon app's own menu; `header` false: the menu bar's (its
    /// row says the profile and its state). Without the agent (`agentRuns` false, the Dock tile's) the actions, the agent's
    /// to do, are left out and the menu says so.
    static func rows(_ e: AccountEntry, _ show: ProfileShow, windowOpen: Bool, agentRuns: Bool = true, appRunning: Bool = false,
                     header: Bool = true, now: Date = Date()) -> [Row] {
        let d = show.display
        let name = e.name.isEmpty ? Account.label(e) : e.name
        var rows: [Row] = []
        if header {
            rows.append(.title(SwitchMenu.dockTitle(name: name, show.named, plan: show.plan.map(Account.planWords)),
                               lamp: d.lamp && SwitchMenu.inUseShort(show.named) != nil))
            rows.append(status(show, now: now))
        }
        guard agentRuns else {
            rows.append(.separator)
            rows.append(.info("cl_audit's agent isn't running"))
            return rows
        }
        rows += wayBack(e, show, name: name, now: now)
        if !rows.isEmpty { rows.append(.separator) }
        if e.claudeWindow {
            let inside: [Row] = windowOpen
                ? [.action("Show", .openWindow, e.id), .action("Quit", .quitWindow, e.id)]
                    + (appRunning && e.runs.windowFollowsDock ? [.action("Quit and keep", .quitKeep, e.id)] : [])
                : [.action("Open", .openWindow, e.id)]
            rows.append(.submenu("Claude window", inside))
        }
        rows.append(.action("Quick chat", .quickChat, e.id))
        rows.append(.action("Refresh now", .refresh, e.id))
        rows.append(.separator)
        rows.append(.action("Dashboard", .dashboard, e.id))
        rows.append(.action("Profile settings…", .settings, e.id))
        return rows
    }

    /// The one status line: a full limit (crimson), the split or another line of the record's, the other account, the
    /// numbers, or why there are none.
    static func status(_ show: ProfileShow, now: Date = Date()) -> Row {
        let d = show.display
        if let full = d.full(now: now) {
            return .full(full.title + (full.resets.map { " · in \(TimeWords.countdown($0, now: now))" } ?? ""))
        }
        if d.split != nil, let w = show.splitWords {
            return .info(w.switched ? SplitUsage.switchingHead(w.code) : "Usage hidden: Terminal on \(w.code)")
        }
        if let line = show.lineWords(short: true) { return .info(line) }
        if d.otherAccount { return .info("Terminal is on another account") }
        if let u = d.usage, u.fiveHour != nil || u.weekly != nil {
            return .info([u.noFiveHour ? nil : "5-hour \(Painter.pct(u.fiveHour))", "Week \(Painter.pct(u.weekly))"]
                .compactMap { $0 }.joined(separator: " · "))
        }
        if let clash = d.clash { return .info("Terminal is on \(clash.name)'s account") }
        switch d.sign {
        case .expired: return .info("The sign-in stopped working")
        case .signedOut: return .info("Signed out")
        case .unreadable: return .info("Can't read Terminal's sign-in")
        default: return .info(show.record == nil ? "No usage yet" : show.noNumbersWords ?? "No usage yet")
        }
    }

    /// The way back, right under the state: in the split both Terminal's sign-in to the app's account and the switch to
    /// Terminal's account; otherwise at most one, the sign-in the card's key makes, or the account with room while a limit
    /// is full.
    static func wayBack(_ e: AccountEntry, _ show: ProfileShow, name: String, now: Date = Date()) -> [Row] {
        let d = show.display
        func signIn() -> Row? {
            guard d.key != nil else { return nil }
            return .action(show.loginAddress.map { "Sign Terminal in to \($0)…" } ?? "Sign in…", .signIn, e.id)
        }
        if d.split != nil, show.splitWords?.switched != true {
            var out: [Row] = signIn().map { [$0] } ?? []
            if let code = e.listed(by: show.view).standby.first(where: {
                show.view.isCodeRow(id: $0.seat?.account, email: $0.seat?.email ?? $0.email) }) {
                let o = SwitchOffer(profile: e.id, standby: code)
                out.append(.action("Switch \(name) to \(o.short)…", .switchTo, o.key))
            }
            return out
        }
        if let key = signIn() { return [key] }
        if d.full(now: now) != nil,
           let best = SwitchMenu.best(SwitchMenu.lines(e.listed(by: show.view), now: now, own: show.ownStandbyID)) {
            return [.action(best.own ? SwitchOffer.moveBackTitle(best.short) : "Switch \(name) to \(best.short)…", .switchTo, best.key)]
        }
        return []
    }

    /// The rows as an NSMenu: each row short (MenuRows, at most `rowCharacters`), the title with its lamp, a full limit in
    /// crimson, the Claude window's submenu, each action sent to `target`'s `action` with "<action>:<target>"
    /// (DockTileMenu.object) as the item's representedObject.
    static func menu(_ rows: [Row], target: AnyObject, action: Selector) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        add(rows, to: m, target: target, action: action)
        var next = 1
        tag(m, from: &next)
        return m
    }

    /// Every item its own tag, the submenus' too: the Dock hands a click on a Dock tile's menu back by the item's tag
    /// (_sendDockMenuCommand:withTag:), and with one tag for all every click went to the first item (seen live).
    static func tag(_ m: NSMenu, from next: inout Int) {
        for i in m.items {
            i.tag = next; next += 1
            if let sub = i.submenu { tag(sub, from: &next) }
        }
    }

    /// The rows' items added to `m` (the menu bar's menu adds them under its own row).
    static func add(_ rows: [Row], to m: NSMenu, target: AnyObject, action: Selector) {
        for row in rows {
            switch row {
            case .separator: m.addItem(.separator())
            case .title(let s, let lamp):
                let i = MenuRows.info(s, max: rowCharacters)
                if lamp { i.image = SwitchMenu.lamp() }
                m.addItem(i)
            case .info(let s): m.addItem(MenuRows.info(s, max: rowCharacters))
            case .full(let s):
                let i = MenuRows.info(s, max: rowCharacters)
                i.attributedTitle = NSAttributedString(string: i.title, attributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), .foregroundColor: Painter.crimson])
                m.addItem(i)
            case .action(let s, let act, let what):
                let i = MenuRows.action(s, action, target: target, max: rowCharacters)
                i.representedObject = object(act, what)
                m.addItem(i)
            case .submenu(let s, let inside):
                let i = NSMenuItem(title: MenuRows.text(s, max: rowCharacters), action: nil, keyEquivalent: "")
                let sub = NSMenu(); sub.autoenablesItems = false
                add(inside, to: sub, target: target, action: action)
                i.submenu = sub
                m.addItem(i)
            }
        }
    }

    static func ago(_ d: Date, now: Date) -> String {
        let m = max(0, Int(now.timeIntervalSince(d) / 60))
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) h \(m % 60) min ago"
    }

    /// The agent's notice for an action (object "<action>:<profile id>": a distributed notice carries a string only).
    static func object(_ a: Act, _ id: String) -> String { "\(a.rawValue):\(id)" }
    static func parse(_ object: Any?) -> (Act, String)? {
        guard let s = object as? String, let colon = s.firstIndex(of: ":"),
              let a = Act(rawValue: String(s[..<colon])) else { return nil }
        let id = String(s[s.index(after: colon)...])
        return id.isEmpty ? nil : (a, id)
    }
}

extension DockTile {
    /// The Dock tile plug-in's menu asks the agent (DockTileMenu.object).
    static let menuNote = Notification.Name("local.usage-n-uf.docktile-menu")

    /// The agent's mark says it runs and listens: written within three of its beats (a few seconds' clock step allowed),
    /// not paused after crashes (it hears nothing then). A capped read: the plug-in asks it in the Dock's process, where it
    /// can't look at other processes.
    static func agentRuns(now: Date = Date()) -> Bool {
        guard let data = SafeRead.whole(Agent.markURL.path, max: SafeRead.recordMax) else { return false }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        guard let m = try? dec.decode(AgentMark.self, from: data) else { return false }
        let age = now.timeIntervalSince(m.beat)
        return age >= -5 && age < Agent.beatSeconds * 3 && (m.pausedUntil.map { $0 <= now } ?? true)
    }

    /// A Dock icon app you started (a click) quits by itself once it's been left for a minute while the Dock draws its
    /// icon: no window shown, not the app in front. One the agent started is the agent's to quit (TileTracker).
    static let idleQuitAfter: TimeInterval = 60
    static func quitsWhenIdle(agentStarted: Bool, drawn: Bool, inFront: Bool, windowShown: Bool, idleFor: TimeInterval) -> Bool {
        !agentStarted && drawn && !inFront && !windowShown && idleFor >= idleQuitAfter
    }
}

// MARK: - the agent's rule for a Dock icon app while the Dock draws its tile

/// Whether a profile's Dock icon app should run, now that the Dock draws its tile through the plug-in (its heartbeat says
/// it does), across the agent's 30 s ticks (Rules.swift). The app no longer runs to show the usage, only when you start it:
/// one the agent started quits once the tile is drawn (never while it's the app in front). Without a heartbeat for a
/// minute (and two ticks in a row) the copy is opened once in the agent's run (macOS lets the Dock use a copy's plug-in once
/// the copy has run); still none (Dock Tiles turned off in System Settings ▸ Login Items & Extensions, an older macOS, a
/// plug-in that fails), its Dock icon app runs as before, until a heartbeat comes back. After sleep, or a tick that came
/// late, every heartbeat is old: everyone gets a minute's patience again rather than being opened at once.
struct TileTracker {
    /// A heartbeat this recent (and not in the future): the Dock draws the tile (the plug-in draws at least every 30 s).
    static let fresh: TimeInterval = 90
    /// No heartbeat this long after the copy was ready (the agent started or woke, it was pinned, opened or quit).
    static let patience: TimeInterval = 60
    /// A tick this long after the one before: the Mac slept or the agent stalled (ticks come every 30 s).
    static let gap: TimeInterval = 45

    struct Facts: Equatable {
        var pinned: Bool                // in the Dock
        var running: Bool
        var ours: Bool                  // running because the agent started it (its --no-follow), not a click
        var inFront: Bool               // it's the app in front: you're using it
        var lastBeat: Date?
    }
    enum Act: Equatable {
        case none
        case quit           // the Dock draws the tile: the app the agent started quits (its window left alone)
        case openOnce       // no tile yet: opened once (in the background, its window left alone) so the Dock may use it
        case asBefore       // still no tile: the Dock icon app runs as it did before tiles, until a heartbeat comes back
    }

    /// `quitOnce`: the agent quit its app once for a tile in this run; `sticky`: and then the Dock drew none again, so its
    /// tile beats only while the app runs: the app keeps running (no quit and restart every few minutes).
    private struct State { var readyAt: Date; var stale = 0; var tried = false; var failed = false; var quitOnce = false; var sticky = false }
    private var states: [String: State] = [:]
    private var baseline: Date
    private var lastTick: Date?

    init(now: Date = Date()) { baseline = now }

    /// The Dock drew no tile for it lately: its Dock icon app runs by the rules, as before.
    func asBefore(_ id: String) -> Bool { (states[id]?.failed ?? false) || (states[id]?.sticky ?? false) }

    /// A new copy (another build, removed, or turned off and on): it starts over, its one open included.
    mutating func forget(_ id: String) { states[id] = nil }

    /// The copy is ready to be drawn from `now` (pinned, quit): a minute's patience again.
    mutating func ready(_ id: String, now: Date = Date()) {
        var s = states[id] ?? State(readyAt: now); s.readyAt = now; s.stale = 0; states[id] = s
    }

    /// The Mac woke (or ticks stalled): every heartbeat is old, so everyone's patience starts again.
    mutating func woke(now: Date = Date()) {
        baseline = now
        for id in states.keys { states[id]?.readyAt = now; states[id]?.stale = 0 }
    }

    /// Call once per tick, before `step`: a late tick counts as a wake.
    mutating func tick(now: Date = Date()) {
        if let last = lastTick, now.timeIntervalSince(last) > Self.gap { woke(now: now) }
        lastTick = now
    }

    /// A profile's Dock icon app at this tick.
    mutating func step(_ id: String, _ f: Facts, now: Date = Date()) -> Act {
        var s = states[id] ?? State(readyAt: baseline)
        defer { states[id] = s }
        guard f.pinned else { s.stale = 0; return .none }
        if DockTile.fresh(f.lastBeat, now: now) {
            s.stale = 0
            guard !s.sticky else { return .none }       // drawn only while it runs: it keeps running, as before
            s.failed = false
            guard f.running && f.ours && !f.inFront else { return .none }
            s.quitOnce = true
            return .quit
        }
        guard !s.failed else { return .none }
        s.stale += 1
        guard now.timeIntervalSince(s.readyAt) >= Self.patience, s.stale >= 2 else { return .none }
        if f.running {
            guard f.ours else { return .none }          // one you started: left alone
            s.failed = true; if s.quitOnce { s.sticky = true }
            return .asBefore
        }
        if s.tried { s.failed = true; if s.quitOnce { s.sticky = true }; return .asBefore }
        s.tried = true; s.readyAt = now; s.stale = 0
        return .openOnce
    }
}

extension TileModel {
    /// A profile's Dock icon face from its one value (ProfileShow): the Dock icon app and the Dock tile plug-in draw this.
    /// Grey for old numbers or none (ProfileDisplay.grey), the warning for a sign-in on another account, the countdown
    /// for the full limit that holds the profile back (none once its reset has passed).
    static func face(_ e: AccountEntry, _ show: ProfileShow, windowOpen: Bool, now: Date = Date()) -> TileModel {
        let d = show.display, u = show.usage
        return TileModel(label: Account.label(e), fiveHour: u?.fiveHour, weekly: u?.weekly,
                         stale: d.grey, style: e.style, warn: d.otherAccount,
                         tint: e.color, frame: e.frame,
                         fiveHourElapsed: windowElapsed(u?.fiveHourResets, 5 * 3600),
                         weeklyElapsed: windowElapsed(u?.weeklyResets, 7 * 86400), windowOpen: windowOpen && e.windowDot,
                         countdown: AtLimit.tileCountdown(d.full(now: now)))
    }
}
