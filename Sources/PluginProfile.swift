// What the Dock tile plug-in (DockTile/Plugin.swift) knows of a profile and of cl_audit's files, compiled into the plug-in and
// the Dock icon host with ProfileCore and the drawing files (scripts/dock-programs.sh), and into the app with everything else.
// Nothing here may reach the app's other code: the plug-in runs in the Dock's shared process.
//
// - AppPlaces: the agent's folder, the profiles file, the records, and the notices the plug-in listens for or posts. The app
//   names them from here too (Store, Installer, ClQuick, Agent), so there is one spelling of each.
// - NoticeNames: how those notices, and every other one between cl_audit's processes, are named.
// - PluginProfile: the fields of a profile's entry in accounts.json the tile and its menu use, decoded leniently (an entry
//   the app would refuse still draws, never nothing); the app makes one from its AccountEntry (AccountEntry.pluginProfile).
// - The one face: TileModel.face(profile, display, …), from the record through ProfileCore's ProfileDisplay.of.

import AppKit
import ProfileCore

/// The names of the notices between processes (DistributedNotificationCenter): the one place that puts them together. Such a
/// notice reaches every process of this user and knows no home folder, so a check that posts one under its real name reaches
/// the cl_audit running on this Mac. A check run therefore gives its processes a prefix of its own (Checks/run.sh docktile:
/// CL_AUDIT_NOTICE_PREFIX=test.<pid>.), and everything it posts and hears stays between them. Unset, or not a plain
/// "word.word." prefix: "local.", the shipped names.
enum NoticeNames {
    static let shipped = "local."
    static let prefix = checked(ProcessInfo.processInfo.environment["CL_AUDIT_NOTICE_PREFIX"])
    /// The shared readings' notice is a contract with other programs (SharedReadings.changed), so it has a variable of its own:
    /// CL_AUDIT_NOTICE_PREFIX never moves it.
    static let exchangePrefix = checked(ProcessInfo.processInfo.environment["CL_AUDIT_EXCHANGE_NOTICE_PREFIX"])

    /// A prefix as given, when it is one: letters, digits, "-" and ".", ending in ".", at most 64 bytes; else the shipped one.
    static func checked(_ given: String?) -> String {
        guard let p = given, p.utf8.count <= 64, p.hasSuffix("."), !p.hasPrefix("."),
              p.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2D || $0 == 0x2E })
        else { return shipped }
        return p
    }

    /// cl_audit's own notices: "local.usage-n-uf.<what>".
    static func app(_ what: String) -> Notification.Name { Notification.Name(prefix + "usage-n-uf." + what) }
    /// The notices shared with other programs: "local.n-uf.<what>".
    static func exchange(_ what: String) -> Notification.Name { Notification.Name(exchangePrefix + "n-uf." + what) }
}

enum AppPlaces {
    /// The agent's folder: the profiles file, the records, the Dock tile's heartbeats.
    static let folder = URL(fileURLWithPath: ("~/Library/Application Support/usage-n-uf" as NSString).expandingTildeInPath)
    static var configURL: URL { folder.appendingPathComponent("accounts.json") }
    static var statusFolder: URL { folder.appendingPathComponent("status") }
    static func statusURL(_ id: String) -> URL { statusFolder.appendingPathComponent("\(id).json") }
    /// The agent's "alive" mark (AgentMark).
    static var agentMarkURL: URL { folder.appendingPathComponent("agent.json") }
    /// The agent writes its mark every this many seconds.
    static let agentBeatSeconds: TimeInterval = 30

    /// The profiles file changed.
    static let configChanged = NoticeNames.app("config-changed")
    /// The agent saved a profile's record (object: the profile id).
    static let statusChanged = NoticeNames.app("status-changed")
    /// cl_audit installed, renamed or removed Dock icon apps.
    static let appsChanged = NoticeNames.app("apps-changed")
    /// Every Dock icon app (or one, its id as the object) fetches its numbers now.
    static let refreshAll = NoticeNames.app("refresh-all")
    /// The agent opens cl_quick's chat for a profile (object: its id), or cl_quick's site.
    static let quickChatOpen = NoticeNames.app("quick-chat-open")
}

/// A profile as the Dock tile and its menu see it.
struct PluginProfile: Equatable {
    var id: String
    var name: String
    var label: String
    var style: IconStyle = .bars
    /// The Pace bars icon's Time gone: the tick or the thin bar.
    var timeGone: TimeGone = .mark
    var pollMinutes: Int = 5
    var color: TileColor = .orange
    var frame: TileColor? = nil
    var accent: TileColor? = nil
    var windowDot = true
    var claudeWindow = true
    /// Its Claude window opens and quits with its Dock icon (Dock icon ▸ Open Claude, ProfileRuns.windowFollowsDock): only
    /// the running app's menu says so ("Quit and keep"); the plug-in's never does, so it doesn't use this. Decoded from
    /// accounts.json by Open Claude's own rule, older files' click and Opens from too (opensClaudeBefore).
    var windowFollowsDock = false

    init(id: String, name: String, label: String) { self.id = id; self.name = name; self.label = label }

    /// The profile's own colour, nil for none: its accent, else its Dock icon's colour when that is one of its own.
    var ownColor: TileColor? { Self.ownColor(accent: accent, color: color) }
    /// The one rule (AccountEntry.ownColor asks it too).
    static func ownColor(accent: TileColor?, color: TileColor) -> TileColor? { accent ?? (color.isOwn ? color : nil) }
    /// What decides the face besides the record, in cl_kit's terms.
    var look: ProfileLook { ProfileLook(name: name, label: label, pollMinutes: pollMinutes, windowDot: windowDot) }
    /// Its label, or the start of its name when it has none.
    var shortLabel: String { Self.shortLabel(name: name, label: label) }
    /// The one rule (Account.label asks it too).
    static func shortLabel(name: String, label: String) -> String { label.isEmpty ? String(name.uppercased().prefix(6)) : label }

    /// The entry with this id in the profiles file, or nil: a capped read of a regular file (SafeRead), never a wait.
    static func load(_ id: String) -> PluginProfile? {
        guard let data = SafeRead.whole(AppPlaces.configURL.path, max: 4 << 20),
              let file = try? JSONDecoder().decode(Profiles.self, from: data) else { return nil }
        return file.accounts.lazy.compactMap(\.value).first { $0.id == id }
    }

    /// The profile's record as the agent saved it, or nil (a capped read, StatusCodec's decoding).
    static func record(_ id: String) -> StatusRecord? {
        SafeRead.whole(AppPlaces.statusURL(id).path, max: SafeRead.recordMax).flatMap(StatusCodec.decode)
    }

    private struct Profiles: Decodable { var accounts: [Lenient] }
    /// One entry: nil when even its id can't be read (the others still draw).
    private struct Lenient: Decodable {
        var value: PluginProfile?
        init(from decoder: Decoder) throws { value = try? PluginProfile(from: decoder) }
    }
}

extension PluginProfile: Decodable {
    /// AccountEntry's keys for the fields the tile and its menu use. A new field the face or the menu reads must be added
    /// here, to init(from:) and to AccountEntry.pluginProfile (DockTileApps.swift); Checks/docktile compares the two.
    private enum Keys: String, CodingKey {
        case id, name, label, style, timeGone, pollMinutes, color, frame, accent, windowDot, claudeWindow, iconHidden, dockOpensClaude, enabled
        case opensFromDock, clickAction, clickShowsDetails       // files before Open Claude (read, never written)
    }

    /// AccountEntry's defaults for these fields, but leniently: a field that can't be read takes its default (the app's
    /// decoder would refuse the whole file; a tile drawn from defaults is better than none in the Dock's process).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        func get<T: Decodable>(_ k: Keys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        name = get(.name) ?? id
        label = get(.label) ?? String(id.uppercased().prefix(6))
        style = get(.style) ?? .bars
        timeGone = get(.timeGone) ?? .mark
        pollMinutes = min(max(get(.pollMinutes) ?? 5, 1), 60)
        color = get(.color) ?? .orange
        frame = get(.frame)
        accent = get(.accent)
        windowDot = get(.windowDot) ?? true
        claudeWindow = get(.claudeWindow) ?? true
        let dock = (get(.enabled) ?? true) && !(get(.iconHidden) ?? false)
        let opens = get(.dockOpensClaude)
            ?? Self.opensClaudeBefore(opensFrom: get(.opensFromDock), click: get(.clickAction), clickShowsDetails: get(.clickShowsDetails))
        windowFollowsDock = dock && claudeWindow && opens
    }

    /// Dock icon ▸ Open Claude from a profiles file before it (26.12.x and earlier), the one rule for the app's decoding
    /// (AccountEntry) and the plug-in's: Opens from ▸ Only when asked → off, whatever the click was; else the click: Usage,
    /// then Claude ("peekThenOpen") and Open Claude ("open") → on, Details panel ("details") → off; older still, "click shows
    /// details" → off, its other answer → on. A click value not known counts as none; nothing stored: on (the default).
    static func opensClaudeBefore(opensFrom: Bool?, click: String?, clickShowsDetails: Bool?) -> Bool {
        if opensFrom == false { return false }
        switch click {
        case "peekThenOpen"?, "open"?: return true
        case "details"?: return false
        default: break
        }
        if let details = clickShowsDetails { return !details }
        return true
    }

    /// The old click opened Claude straight away, with no usage first: Open Claude ("open"); older still, "click shows
    /// details" off. With Open Claude on that is Usage shows for ▸ none (the app's decoding: AccountEntry).
    static func opensAtOnceBefore(click: String?, clickShowsDetails: Bool?) -> Bool {
        switch click {
        case "open"?: return true
        case "peekThenOpen"?, "details"?: return false
        default: return clickShowsDetails == false
        }
    }
}

extension ResolvedAccount {
    /// The account answer says whose the numbers are and no switch waits: in the split, they show under Terminal's name.
    var namesNumbersOwner: Bool { numbersFor != nil && switchWaits != true }
}

extension TileModel {
    /// A profile's Dock icon face from its one value: the Dock icon app (from ProfileShow's display) and the Dock tile
    /// plug-in (from the record, `face(_:record:)`) draw this. Grey for old numbers or none (ProfileDisplay.grey), the
    /// warning for a sign-in on another account, the countdown for the full limit that holds the profile back (none once
    /// its reset has passed).
    static func face(_ p: PluginProfile, _ display: ProfileDisplay, windowOpen: Bool, ended: Bool = false, now: Date = Date()) -> TileModel {
        // what the face shows is StatusFace's (Sources/StatusFace.swift); how it looks (style, colours, frame, countdown) is the tile's own
        let f = StatusFace.of(display, look: p.look, windowOpen: windowOpen, now: now)
        return TileModel(label: f.label, fiveHour: f.fiveHour, weekly: f.weekly,
                         stale: f.grey, style: p.style, warn: f.otherAccount,
                         tint: p.color, frame: p.frame,
                         fiveHourElapsed: f.fiveHourElapsed, weeklyElapsed: f.weeklyElapsed, timeGone: p.timeGone, windowOpen: f.windowOpen,
                         countdown: AtLimit.tileCountdown(f.full), ended: ended)
    }

    /// The face from the saved record, as the plug-in draws it: ProfileCore's display of it with the profile's ages (in the
    /// split, Terminal's numbers when the record names them: Store.ages' rule).
    static func face(_ p: PluginProfile, record: StatusRecord?, windowOpen: Bool, now: Date = Date()) -> TileModel {
        let resolved = record?.current(now: now).resolved
        let ages = StatusAges.of(pollMinutes: p.pollMinutes, splitShowsNumbersOwner: resolved.map(\.namesNumbersOwner) ?? true)
        return face(p, ProfileDisplay.of(record, ages: ages, source: "Anthropic", now: now), windowOpen: windowOpen,
                    ended: record?.noPlan == true, now: now)
    }
}
