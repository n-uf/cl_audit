// IconHostNotes: what a profile's Dock icon app (IconHost/, the AuditIconHost program) and the agent say to each other, and the rules both
// go by. The app draws the tile and hears the clicks; everything a click leads to is the agent's to do (DockIconPanel.swift, Rules.swift).
// Compiled into the app and, on its own, into the host (scripts/dock-programs.sh): Foundation and the tile's own files only.

import Foundation

/// What the Dock icon was asked: the object of `DockTile.iconNote` is "<ask>:<profile id>".
enum IconAsk: String, CaseIterable {
    /// A click: the usage panel for Usage shows for, then with Open Claude on the Claude window.
    case click
    /// A double-click or ⌥-click: the full details panel.
    case details
    /// Press-and-hold: the details panel beside the Dock's own short menu.
    case hold

    func object(_ id: String) -> String { "\(rawValue):\(id)" }
    static func parse(_ object: Any?) -> (ask: IconAsk, id: String)? {
        guard let s = object as? String, let colon = s.firstIndex(of: ":"), let ask = IconAsk(rawValue: String(s[..<colon])) else { return nil }
        let id = String(s[s.index(after: colon)...])
        return id.isEmpty ? nil : (ask, id)
    }

    /// The same ask as a command to the agent (DockTile.tellAgent): a click by its own name, the others as "icon:<ask>".
    func command(_ id: String) -> AuditIPCCommand {
        self == .click ? .dockIcon(profileID: id) : .dockTileMenu(profileID: id, action: Self.actionPrefix + rawValue)
    }
    private static let actionPrefix = "icon:"
    /// The ask a command's action names; nil: it names none.
    static func action(_ action: String) -> IconAsk? {
        action.hasPrefix(actionPrefix) ? IconAsk(rawValue: String(action.dropFirst(actionPrefix.count))) : nil
    }

    /// Every app the agent may bring forward for this ask, by bundle identifier: cl_audit (the sign-in the icon's profile waits for, the
    /// switch that keeps its window closed), the agent (its panel, an alert), and Claude after a click that opens it. The Dock icon app
    /// hands over to all of them, as it can't tell which it will be.
    func leadsTo(opensClaude: Bool) -> [String] {
        [ManagerOpen.appID, ManagerOpen.agentID] + (self == .click && opensClaude ? [Handover.claudeID] : [])
    }

    /// The same for the click that started the app itself (AgentRules.dockStarted): with Open Claude on it opens the window, as any click
    /// does. Nobody for a quiet start (--no-follow: the agent's own, or an update's) or with Open Claude off, as nothing opens then.
    static func startLeadsTo(_ args: [String], opensClaude: Bool) -> [String] {
        opensClaude && !args.contains("--no-follow") ? IconAsk.click.leadsTo(opensClaude: true) : []
    }

    /// What the app says of that click, once it is the app in front: it hands over first (`handOver`), and only then tells the agent
    /// (`tell`, DockTile.iconStartedNote), which opens the window in its place. Nobody to hand over to: nothing is said.
    static func started(_ id: String, args: [String], opensClaude: Bool, handOver: ([String]) -> Void, tell: (Notification.Name, String) -> Void) {
        let receivers = startLeadsTo(args, opensClaude: opensClaude)
        guard !receivers.isEmpty else { return }
        handOver(receivers)
        tell(DockTile.iconStartedNote, id)
    }

    /// …and for a row of the icon's menu that the agent answers: only "Open Claude window" brings an app forward.
    static func menuLeadsTo(_ act: DockTileMenu.Act) -> [String] {
        act == .openWindow ? IconAsk.click.leadsTo(opensClaude: true) : []
    }
}

extension DockTile {
    /// A Dock icon app asks the agent (AgentDelegate.answer), off the main thread, and goes on with `otherwise` on it when the agent has given
    /// no answer to go by (goesOn): at once when none listens, and after AuditIPCClient.defaultTimeout at the latest when one doesn't answer.
    static func tellAgent(_ command: AuditIPCCommand, by client: AuditIPCClient = AuditIPCClient(timeout: AuditIPCClient.defaultTimeout),
                          otherwise: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard goesOn(after: client.send(command)) else { return }
            DispatchQueue.main.async { otherwise() }
        }
    }

    /// The refusals that say nothing of the command itself: the agent got to it too late, is leaving, or is another version.
    private static let passingRefusals: Set<String> = ["too late", "leaving", "unsupported schema"]

    /// Whether the asker does it another way: only with no answer, or a passing refusal. Any other refusal is the agent's last word (cl_audit
    /// is in the Trash, the profile is unknown or just turned off): another way would start cl_audit from the Trash, or open it for nothing.
    static func goesOn(after outcome: AuditIPCClient.SendOutcome) -> Bool {
        switch outcome {
        case .fallbackNeeded: return true
        case .acked(let reply): return !reply.ok && (reply.reason.map(passingRefusals.contains) ?? false)
        }
    }

    /// What an earlier build's Dock icon app tells the agent its icon was asked (this build's: IconAsk.command).
    static let iconNote = NoticeNames.app("dock-icon")
    /// Posted by a Dock icon app you started (object: its profile id) once it is in front and has handed over (IconAsk.started): the
    /// agent opens the window then, never at the app's launch, when it may not have handed over yet.
    static let iconStartedNote = NoticeNames.app("icon-started")
    /// Posted by a Dock icon app quitting normally (object: its profile id), so a window that follows it can quit too.
    static let iconQuitNote = NoticeNames.app("icon-quit")
    /// Sent to a Dock icon app (object: its profile id) before cl_audit or the agent quits it (a reinstall, Usage in
    /// the Dock off, its window quit): quit without taking the Claude window along.
    static let quietQuitNote = NoticeNames.app("quiet-quit")

    // MARK: the heartbeat

    /// A heartbeat this recent (and not in the future): the Dock draws the tile (the plug-in draws at least every 30 s).
    static let beatFresh: TimeInterval = 90

    /// The Dock draws the profile's tile now: its heartbeat is fresh (Settings' Runs line asks this).
    static func drawn(_ id: String, now: Date = Date()) -> Bool { fresh(lastBeat(id), now: now) }

    /// A heartbeat within `beatFresh` and not in the future (a clock moved back): the one test, for the agent's
    /// tracker, Settings and the Dock icon app alike.
    static func fresh(_ beat: Date?, now: Date = Date()) -> Bool {
        beat.map { now.timeIntervalSince($0) }.map { $0 >= 0 && $0 < beatFresh } ?? false
    }

    /// When the Dock last drew the profile's tile through the plug-in, or nil.
    static func lastBeat(_ id: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: beatURL(id).path))?[.modificationDate] as? Date
    }

    // MARK: who started it, and when it quits by itself

    /// The argument of a Dock icon app an update restarted for you (DockIconSync.sync): it starts quietly (--no-follow) but
    /// stays yours, so the agent doesn't quit it once the Dock draws the tile.
    static let startedByYou = "--started-by-you"

    /// The agent's own start of a Dock icon app: quiet (--no-follow) and not restarted for you.
    static func agentStarted(_ args: [String]) -> Bool { args.contains("--no-follow") && !args.contains(startedByYou) }

    /// A Dock icon app you started (a click) quits by itself once it's been left for a minute while the Dock draws its
    /// icon: no window shown, not the app in front. One the agent started is the agent's to quit (TileTracker).
    static let idleQuitAfter: TimeInterval = 60
    static func quitsWhenIdle(agentStarted: Bool, drawn: Bool, inFront: Bool, windowShown: Bool, idleFor: TimeInterval) -> Bool {
        !agentStarted && drawn && !inFront && !windowShown && idleFor >= idleQuitAfter
    }
}
