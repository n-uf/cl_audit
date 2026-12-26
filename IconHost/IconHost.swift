// IconHost: a profile's Dock icon while its app runs. It draws the tile from what the agent saved (the profile list, this profile's own
// record, the agent's word on its Claude window), offers the same menu as the Dock tile plug-in, and tells the agent what was clicked
// (IconAsk): the panels, opening Claude and everything else are the agent's (Sources/DockIconPanel.swift, Sources/Rules.swift).
//
// It is a program of its own, not a copy of cl_audit's: built from the tile's few files (scripts/dock-programs.sh) with ProfileCore,
// CLUITokens, AppLifecycle's wait for the Trash and AppKit. So there is no SwiftUI, no sign-in, no Keychain, no program runner, no network
// and none of the agent-usage library in it, and it has no entitlement (scripts/app-report.sh looks at the built one). It never reads
// .claude.json, a session or a standby account.

import AppKit
import ProfileCore
import ServiceManagement

@MainActor final class IconHost: NSObject, NSApplicationDelegate {
    let id: String
    private var profile: PluginProfile
    private var view: TileView?
    private var timer: Timer?
    private var goodbye: Goodbye?
    private var lastClick = Date.distantPast
    /// Quit without taking the Claude window along: asked by cl_audit or the agent, at logout, or by "Quit and keep".
    private var quietQuit = false
    /// When this app was last in use: in front, clicked, the moment you left it, and after the Mac wakes.
    private var lastBusy = Date()
    /// The Dock was seen drawing its tile while this app ran (a fresh heartbeat at a tick, its start included): the Dock may stop
    /// drawing it while the app runs, so this counts as drawn too.
    private var drawnSeen = false
    /// It has been the app in front since it started.
    private var cameForward = false

    init(_ id: String) {
        self.id = id
        profile = PluginProfile.load(id) ?? PluginProfile(id: id, name: id, label: "?")
    }

    /// Two switches of the profile's the tile itself has no use for, read as leniently as PluginProfile is.
    private struct Switches: Decodable {
        var id: String, enabled: Bool, dockIcon: Bool, longPressDetails: Bool
        private enum Key: String, CodingKey { case id, enabled, iconHidden, longPressDetails }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            id = try c.decode(String.self, forKey: .id)
            enabled = ((try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil) ?? true
            dockIcon = enabled && !(((try? c.decodeIfPresent(Bool.self, forKey: .iconHidden)) ?? nil) ?? false)
            longPressDetails = ((try? c.decodeIfPresent(Bool.self, forKey: .longPressDetails)) ?? nil) ?? true
        }
        private struct List: Decodable { var accounts: [One] }
        private struct One: Decodable { var value: Switches?; init(from decoder: Decoder) throws { value = try? Switches(from: decoder) } }

        /// Every profile's; nil when the list can't be read.
        static func all() -> [Switches]? {
            SafeRead.whole(AppPlaces.configURL.path, max: 4 << 20).flatMap { try? JSONDecoder().decode(List.self, from: $0) }?.accounts.compactMap(\.value)
        }
    }

    // MARK: starting

    /// Before the agent, each Dock icon app was its own login item; macOS only lets an app remove its own, so each copy
    /// does it when it runs (and the agent runs each copy once with --forget-login-item).
    static func forgetLoginItem() {
        let item = SMAppService.mainApp
        if item.status == .enabled || item.status == .requiresApproval { try? item.unregister() }
        UserDefaults.standard.removeObject(forKey: "loginItemPath")
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        Self.forgetLoginItem()
        let v = TileView(model: face())
        view = v
        NSApp.dockTile.contentView = v
        redraw()

        let center = DistributedNotificationCenter.default()
        hear(AppPlaces.configChanged, center) { me, _ in me.profilesChanged() }
        hear(AppPlaces.statusChanged, center) { me, of in if of == me.id { me.redraw() } }
        hear(DockTile.windowNote, center) { me, of in if of == me.id { me.redraw() } }
        hear(DockTile.quietQuitNote, center) { me, of in if of == me.id { me.quietQuit = true } }
        let space = NSWorkspace.shared.notificationCenter
        // logging out or shutting down quits every app: not a reason for its window to quit (macOS reopens it)
        hear(NSWorkspace.willPowerOffNotification, space) { me, _ in me.quietQuit = true }
        hear(NSWorkspace.didWakeNotification, space) { me, _ in me.lastBusy = Date() }

        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        tick()
        // cl_audit itself is gone and its agent isn't running: offer to move what belongs to it to the Trash, after a moment
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.goodbye = Goodbye()
            self?.goodbye?.offer()
        }
        // Usage in the Dock off: no Dock icon for this profile (opened from Finder, say). Its settings say how to
        // bring it back; this copy quits, its window left alone.
        if Switches.all()?.first(where: { $0.id == id })?.dockIcon == false {
            ManagerOpen.settings(account: id)
            quitQuietly()
        }
    }

    /// Hears `name` for as long as this program runs, on the main queue; `of`: what the notice is about, when it says (a profile's id).
    private func hear(_ name: Notification.Name, _ center: NotificationCenter, _ then: @escaping @MainActor (_ me: IconHost, _ of: String?) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
            let of = n.object as? String
            MainActor.assumeIsolated { if let self { then(self, of) } }
        }
    }

    private func profilesChanged() {
        // a removed or disabled profile: quit quietly (cl_audit takes the app away), never carry on with default settings
        if let all = Switches.all(), !all.contains(where: { $0.id == id && $0.enabled }) { quitQuietly(); return }
        if let p = PluginProfile.load(id) { profile = p }
        redraw()
    }

    // MARK: the tile

    /// The face from the record, as the Dock tile plug-in draws it.
    private func face() -> TileModel { TileModel.face(profile, record: PluginProfile.record(id), windowOpen: DockTile.windowOpen(id)) }

    private func redraw() {
        view?.model = face()
        NSApp.dockTile.display()
    }

    private func tick() {
        redraw()                      // the staleness, the countdown and the agent's word change with time
        quitIfLeft()
    }

    /// Started by you (a click on its tile, or reopened by macOS) while the Dock draws the icon itself: once you've left it
    /// for a minute it quits at its next 30 s tick, its Claude window left alone, and the Dock draws the tile again (DockTile).
    private func quitIfLeft() {
        let drawn = DockTile.drawn(id), front = NSApp.isActive, shown = NSApp.windows.contains { $0.isVisible }
        if drawn { drawnSeen = true }
        if front || shown { lastBusy = Date() }
        guard DockTile.quitsWhenIdle(agentStarted: DockTile.agentStarted(CommandLine.arguments), drawn: drawnSeen, inFront: front, windowShown: shown,
                                     idleFor: Date().timeIntervalSince(lastBusy)) else { return }
        quitQuietly()
    }

    /// The click that started this app opens the Claude window too (AgentRules.dockStarted): as soon as it is the app in front, once, it
    /// hands over and then tells the agent, which opens the window.
    func applicationDidBecomeActive(_ note: Notification) {
        guard !cameForward else { return }
        cameForward = true
        IconAsk.started(id, args: CommandLine.arguments, opensClaude: profile.windowFollowsDock, handOver: Handover.yield(to:), tell: post)
    }

    func applicationDidResignActive(_ note: Notification) { lastBusy = Date() }

    // MARK: clicks

    /// Click: the usage panel, then with Open Claude on the Claude window. Double-click or ⌥-click: the full details panel.
    /// (Press-and-hold and right-click open the Dock menu; macOS doesn't pass those on.)
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let now = Date(), again = now.timeIntervalSince(lastClick) < 0.45
        lastClick = now; lastBusy = now
        ask(again || NSEvent.modifierFlags.contains(.option) ? .details : .click)
        return false
    }

    /// The agent shows and opens what the click is for, and says so. With no such word in time, cl_audit is opened: it starts the agent.
    private func ask(_ what: IconAsk) {
        // the click made this the app in front, so only it can hand over, and before the agent hears of it: to every app the agent may
        // answer with (it knows of a pending sign-in or a switch, this program doesn't). The agent then opens it in this one's place
        Handover.yield(to: what.leadsTo(opensClaude: profile.windowFollowsDock))
        DockTile.tellAgent(what.command(id)) { ManagerOpen.dashboard() }
    }

    private func post(_ name: Notification.Name, _ object: String) {
        DistributedNotificationCenter.default().postNotificationName(name, object: object, userInfo: nil, deliverImmediately: true)
    }

    // MARK: the menu

    /// The Dock asks for this menu both on right-click and on press-and-hold. With the left button still down (and no Control key), it's
    /// a long press: the details panel shows and the Dock's menu is kept short.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let held = NSEvent.pressedMouseButtons & 1 != 0 && !NSEvent.modifierFlags.contains(.control)
        if held, Switches.all()?.first(where: { $0.id == id })?.longPressDetails ?? true {
            DispatchQueue.main.async { self.ask(.hold) }
            return menu([.action("Profile settings…", .settings, id)])
        }
        // one design with the Dock tile's (DockTileMenu.dockRows): the Dock draws this menu itself, so its rows are plain titles
        return menu(DockTileMenu.dockRows(profile, windowOpen: DockTile.windowOpen(id), agentRuns: DockTile.agentRuns(), appRunning: true))
    }

    private func menu(_ rows: [DockTileMenu.Row]) -> NSMenu {
        DockTileMenu.menu(rows, light: TileColor.lamp(profile.ownColor).color, target: self, action: #selector(picked(_:)))
    }

    /// A row of the menu for the agent. With no word from it in time, the row's notice (the Dock tile's own way, which an agent that is only
    /// busy still hears), or cl_audit when none runs.
    private func ask(_ act: DockTileMenu.Act, orPost name: Notification.Name, _ object: String) {
        DockTile.tellAgent(.dockTileMenu(profileID: id, action: act.rawValue)) { [weak self] in
            if DockTile.agentRuns() { self?.post(name, object) } else { ManagerOpen.dashboard() }
        }
    }

    /// A row of the menu: the agent does it, but for what needs none.
    @objc func picked(_ sender: NSMenuItem) {
        guard let (act, target) = DockTileMenu.parse(sender.representedObject), DockTileMenu.profile(act, target) == id else { return }
        switch act {
        case .quickChat: ask(act, orPost: AppPlaces.quickChatOpen, id)
        case .refresh: ask(act, orPost: AppPlaces.refreshAll, id)
        case .quitKeep: quitQuietly()
        // (these two need no agent)
        case .settings: ManagerOpen.settings(account: id)
        case .dashboard: ManagerOpen.dashboard()
        default:
            // (before the agent hears of it, as for a click)
            Handover.yield(to: IconAsk.menuLeadsTo(act))
            ask(act, orPost: DockTile.menuNote, DockTileMenu.object(act, target))
        }
    }

    // MARK: quitting

    private func quitQuietly() {
        quietQuit = true
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    /// A normal quit tells the agent, which quits the Claude window too when it follows the Dock icon (Claude can ask
    /// about unsent work). Not when cl_audit or the agent asked for it (a reinstall, Usage in the Dock off, its window
    /// quit), with "Quit and keep", or for a profile that is gone.
    func applicationWillTerminate(_ note: Notification) {
        guard !quietQuit, Switches.all()?.contains(where: { $0.id == id }) == true else { return }
        post(DockTile.iconQuitNote, id)
    }
}
