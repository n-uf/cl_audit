// Config: the account list every icon reads, the status each icon reports back, and the installer
// that keeps one icon app per account in /Applications.
//
//   ~/Library/Application Support/usage-n-uf/accounts.json   the accounts (edited by the settings window)
//   ~/Library/Application Support/usage-n-uf/status/<id>.json what each icon last saw (no secrets)
//   ~/Library/Application Support/usage-n-uf/public-summaries/ what the widget may read of them (PublicSummaries.swift)
//   ~/Library/Application Support/usage-n-uf/icon-fingerprints/<id>.json what each icon app was made of (IconHostIntegrity.swift)
//   ~/Library/Application Support/usage-n-uf/bundles.lock     held by whoever changes the icon apps
//
// The settings app ("cl_audit") has no account of its own. Each icon app is a copy of it whose
// Info.plist carries UsageAccountID, so it knows which entry of accounts.json it shows.

import AppKit
import audit_ui
import ClaudeAuth
import CryptoKit
import ProfileCore
import Runs
import SafeFS

/// When a profile's Dock icon app runs (Dock icon ▸ Dock app runs): the Dock icon's own app, not Claude. The agent starts
/// and quits it by this. The raw values are the agent's and the files': never renamed.
enum DockRuns: String, Codable, CaseIterable, Identifiable {
    case atLogin, withWindow, whenStarted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .atLogin: return "At login"
        case .withWindow: return "With Claude"
        case .whenStarted: return "When you start it"
        }
    }
    /// The choices offered: With Claude only while the profile's Claude window is on.
    static func offered(claudeWindow: Bool) -> [DockRuns] { claudeWindow ? allCases : [.atLogin, .whenStarted] }
}

/// The opening settings before "Dock icon runs" (decoded once to migrate them; never written).
private enum LegacyLifecycle: String, Decodable {
    case independent, usageFollows, windowFollows, lockstep
    var dockFollowsWindow: Bool { self == .usageFollows || self == .lockstep }
}

/// Which Claude window a profile opens. Every profile has one: the usual Claude app (the one from the Dock or
/// Applications, data in ~/Library/Application Support/Claude), or its own Claude window (own sign-in, chats and
/// settings in its own data folder, opened by cl_audit).
///
/// The kind is profile data (AccountEntry.desktop): decided once, when the profile is made, and stored. Nothing works it
/// out from the profile's Claude Code folder afterwards, so a folder that is renamed or moved doesn't change which window
/// the profile opens, and only a move on the default-profile page (DefaultProfile.swift) changes it.
enum DesktopMode: String, Codable, Identifiable {
    case standard, separate
    var id: String { rawValue }

    /// The window a NEW profile gets: the usual Claude app when it uses ~/.claude (Claude Code's default folder, the one the
    /// usual app shares) and no profile has the usual app yet; its own window otherwise. Called only when a profile is made.
    static func forNew(configDir: String, standardTaken: Bool) -> DesktopMode {
        !standardTaken && Account.isDefault(configDir: configDir) ? .standard : .separate
    }

    /// Whether a profile's Claude window has anything kept for turning it back on: always for the usual Claude app; for an
    /// own window only when its data folder is named and exists. A profile made with the window off never had a folder or
    /// a sign-in, so nothing is kept for it.
    static func hasKept(_ m: DesktopMode, dataDir: String) -> Bool {
        switch m {
        case .standard: return true
        case .separate: return !dataDir.isEmpty && FileManager.default.fileExists(atPath: expand(dataDir))
        }
    }

    /// What "off" means for the window, in a sentence's tail: what is kept (or not) and what turning it on does.
    static func offKeptWords(kept: Bool) -> String {
        kept ? "its folder and sign-in are kept, so turning it back on needs no new sign-in"
             : "it has no folder and no sign-in yet; turned on, it gets its own folder and asks for a sign-in on its first start"
    }

    /// The Claude window row's help on the profile's Settings card.
    static func switchInfo(name: String, mode: DesktopMode, dataDir: String, windowOn: Bool) -> String {
        let kept = hasKept(mode, dataDir: dataDir)
        // on with its folder gone (deleted outside cl_audit): say so, never "none yet"; on with no folder named (an older
        // profile): "none named yet", never "made when the window is turned on" (it is on)
        let folder = mode == .standard ? FolderKey.standardDataDir
            : kept ? dataDir
            : windowOn && !dataDir.isEmpty ? "\(dataDir), missing (deleted outside cl_audit?)"
            : windowOn ? "none named yet"
            : "none yet (made when the window is turned on)"
        return "On: a Claude window signed in to \(name)'s account; open it from the dashboard, the Dock icon or the menu bar icon. Off: none, and nothing opens one; \(offKeptWords(kept: kept)). Its data folder: \(folder)."
    }

    /// One plain line on the profile's Claude window card, under its switch.
    static func opensWords(_ m: DesktopMode) -> String {
        switch m {
        case .standard: return "Opens as the usual Claude app, the one you get from the Dock or Applications."
        case .separate: return "Opens as its own window, from this profile's Dock icon or menu. Claude opened from the Dock or Applications is a different window, with other sessions."
        }
    }

    /// The small mark a profile on its own window gets on the dashboard card and its tile; the usual app has none.
    static let ownMark = "own window"

    /// The words for the window, in a sentence ("Import writes into …").
    static let usualWords = "the usual Claude app"
    static func ownWords(_ profile: String) -> String { "\(profile)'s own window, opened from its Dock icon" }
}

struct AccountEntry: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var label: String
    var configDir: String
    var desktop: DesktopMode = .standard
    var desktopDataDir: String = ""
    var style: IconStyle = .bars
    var pollMinutes: Int = 5
    var notify: Bool = true
    var notifyPercent: Int = 90
    var notifyBack: Bool = true      // one alert when a full limit resets ("Work is back")
    var autoRenew: Bool = false
    var color: TileColor = .orange
    var frame: TileColor? = nil      // nil = no frame (the default)
    var accent: TileColor? = nil     // the account's own colour; nil = see accentColor
    /// Dock icon ▸ Open Claude: a Dock click shows the usage (for peekSeconds), then opens the Claude window; starting the
    /// Dock icon opens the window and quitting it quits the window (not at login). Off: a click shows the usage only.
    var dockOpensClaude: Bool = true
    var peekSeconds: Double = 3
    var longPressDetails: Bool = true    // press-and-hold shows the details panel
    var panelDesign: PanelDesign = .glow
    /// Dock icon ▸ Time gone (the Pace bars icon): the tick across the bar, or a thin bar above it. Mark by default: the icon is tiny.
    var timeGone: TimeGone = .mark
    var windowDot: Bool = true           // the icon shows a dot while this account's Claude window is open
    var iconHidden: Bool = false         // Usage in the Dock off: no Dock icon (the agent still reads the usage)
    var dockRuns: DockRuns = .atLogin         // when its Dock icon runs
    var seat: Seat? = nil                     // the Claude account seat this profile is linked to (nil: not yet)
    var claudeWindow: Bool = true             // the profile has a Claude window (off: none; its folder and sign-in are kept)
    var showFable: Bool = true                // Fable's own weekly limit shown (and alerted) for this profile
    var menuBar: Bool = false                 // its own icon in the menu bar, drawn by the agent (MenuBarItems.swift)
    var menuBarLook = MenuBarLook()           // how that icon looks
    /// The profile's other accounts (Accounts.swift): it works on one at a time, the one `seat` and `configDir` are
    /// signed in to; these wait. Older files have none: the profile's one account is the one in use.
    var standby: [StandbyAccount] = []
    /// Claude Code folders 26.11.13 and earlier made for this profile's accounts (a standby account's own sign-in, and the
    /// account in use's kept one: `keptFolder` and each standby account's `configDir` in older files). cl_audit no longer
    /// uses them; Settings ▸ the profile ▸ Accounts lists each one that is still there with Move to Trash… and Keep it
    /// (Leftovers.swift). Never deleted silently, and their Keychain items are never touched.
    var leftoverFolders: [String] = []
    /// An account that moved between this profile and another (FolderRules.noteAccounts), said on its Accounts card until
    /// dismissed. nil: nothing to say.
    var accountNote: AccountNote? = nil
    /// Accounts Forget… took off this profile ("<account id>/<organisation id>"): the accounts found on this Mac
    /// (AccountList) don't bring them back. One that signs in to the folder is the account in use all the same.
    var forgotten: [String] = []
    /// Waiting on you (Waiting.swift): on with its notifications and sound; nil: off. The helper in the profile's Claude Code
    /// settings is added and removed with it, after the person's Allow.
    var waiting: WaitingChoice? = nil
    /// cl_audit works for this profile (Settings ▸ the profile ▸ Profile ▸ Enabled). Off: it isn't read, shown or alerted about,
    /// and has no Dock or menu bar icon; it stays in Settings, and everything set or saved for it is kept (ActiveProfiles.swift).
    /// This file alone says it: nothing in the profile's own folders and no reading shared with other programs does.
    var enabled: Bool { get { enabledChoice ?? true } set { enabledChoice = newValue ? nil : false } }
    /// `enabled` as the file has it: written only while the profile is disabled, so an enabled one's record (here, and in a move's receipts)
    /// is byte for byte what it was before there was a switch. nil: enabled.
    private var enabledChoice: Bool? = nil

    init(id: String, name: String, label: String, configDir: String) {
        self.id = id; self.name = name; self.label = label; self.configDir = configDir
    }

    enum CodingKeys: String, CodingKey {
        case id, name, label, configDir, desktop, desktopDataDir, style, pollMinutes, notify, notifyPercent, notifyBack, autoRenew, color, frame, accent, dockOpensClaude, peekSeconds, longPressDetails, panelDesign, timeGone, windowDot, iconHidden, dockRuns, seat, claudeWindow, showFable, menuBar, menuBarLook, standby, leftoverFolders, accountNote, forgotten, waiting
        case enabledChoice = "enabled"
    }
    private enum LegacyKeys: String, CodingKey { case clickShowsDetails, clickAction, opensFromDock, openAtLogin, lifecycle, keptFolder }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? String(id.uppercased().prefix(6))
        configDir = try c.decodeIfPresent(String.self, forKey: .configDir) ?? "~/.claude"
        desktopDataDir = try c.decodeIfPresent(String.self, forKey: .desktopDataDir) ?? ""
        // "none" (Terminal only) is gone: such a profile gets its own Claude window
        switch try c.decodeIfPresent(String.self, forKey: .desktop) {
        case "separate"?: desktop = .separate
        case "none"?:
            desktop = .separate
            if desktopDataDir.isEmpty { desktopDataDir = "~/Library/Application Support/Claude-\(id)" }
        default: desktop = .standard
        }
        // (the choices with a fixed set of values: one a newer cl_audit wrote, or a hand edit, is its default here, never a profile lost)
        style = (try? c.decodeIfPresent(IconStyle.self, forKey: .style)) ?? .bars
        // 1 to 60 minutes, as a move carries it (SessionsMove.fieldOK): a hand-edited or hostile value can't overflow the
        // readers' seconds (Reader's poll, Store.heldLifetime) or poll faster than once a minute
        pollMinutes = min(max(try c.decodeIfPresent(Int.self, forKey: .pollMinutes) ?? 5, 1), 60)
        notify = try c.decodeIfPresent(Bool.self, forKey: .notify) ?? true
        notifyPercent = try c.decodeIfPresent(Int.self, forKey: .notifyPercent) ?? 90
        notifyBack = try c.decodeIfPresent(Bool.self, forKey: .notifyBack) ?? true
        autoRenew = try c.decodeIfPresent(Bool.self, forKey: .autoRenew) ?? false
        color = (try? c.decodeIfPresent(TileColor.self, forKey: .color)) ?? .orange
        frame = (try? c.decodeIfPresent(TileColor.self, forKey: .frame)) ?? nil
        accent = (try? c.decodeIfPresent(TileColor.self, forKey: .accent)) ?? nil
        peekSeconds = try c.decodeIfPresent(Double.self, forKey: .peekSeconds) ?? 3
        longPressDetails = try c.decodeIfPresent(Bool.self, forKey: .longPressDetails) ?? true
        panelDesign = (try? c.decodeIfPresent(PanelDesign.self, forKey: .panelDesign)) ?? .glow
        timeGone = (try? c.decodeIfPresent(TimeGone.self, forKey: .timeGone)) ?? .mark
        windowDot = try c.decodeIfPresent(Bool.self, forKey: .windowDot) ?? true
        iconHidden = try c.decodeIfPresent(Bool.self, forKey: .iconHidden) ?? false
        // Before "Dock icon runs": Open at login on → At login; "start or quit the Dock icon too" → With Claude
        // (withWindow); both off → When you start it (whenStarted). ("open or quit the Claude window too", later With Dock icon, is part of Open Claude.)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let oldLogin = try legacy.decodeIfPresent(Bool.self, forKey: .openAtLogin) ?? true
        let oldLife = (try? legacy.decodeIfPresent(LegacyLifecycle.self, forKey: .lifecycle)) ?? .independent
        dockRuns = (try? c.decodeIfPresent(DockRuns.self, forKey: .dockRuns))
            ?? (oldLogin ? .atLogin : oldLife.dockFollowsWindow ? .withWindow : .whenStarted)
        seat = try c.decodeIfPresent(Seat.self, forKey: .seat)
        claudeWindow = try c.decodeIfPresent(Bool.self, forKey: .claudeWindow) ?? true
        if let opens = (try? c.decodeIfPresent(Bool.self, forKey: .dockOpensClaude)).flatMap({ $0 }) {
            dockOpensClaude = opens
        } else {
            // a file before Open Claude: the old click and Opens from decide it; Click ▸ Open Claude (straight away) is
            // Open Claude with Usage shows for ▸ none
            dockOpensClaude = Self.oldOpensClaude(legacy)
            if dockOpensClaude, Self.oldOpensAtOnce(legacy) { peekSeconds = PeekDuration.none }
        }
        // (Dock app runs ▸ With Claude kept as saved without a Claude window: it shows and runs as When you start it there,
        // Settings' runsShown and `runs`, and is With Claude again once the window is back on)
        showFable = try c.decodeIfPresent(Bool.self, forKey: .showFable) ?? true
        menuBar = try c.decodeIfPresent(Bool.self, forKey: .menuBar) ?? false
        menuBarLook = (try? c.decodeIfPresent(MenuBarLook.self, forKey: .menuBarLook)) ?? MenuBarLook()
        // one by one: an entry that can't be read is left out (and logged), the others stay
        let raw = (try? c.decodeIfPresent([Lossy<StandbyAccount>].self, forKey: .standby)) ?? []
        standby = raw.compactMap(\.value)
        if raw.count != standby.count {
            let profile = id, dropped = raw.count - standby.count
            agentLog.error("profile \(profile, privacy: .public): \(dropped) standby account(s) couldn't be read and were left out")
        }
        // the folders older files kept sign-ins in: left over now, listed once each (never the profile's own folder)
        leftoverFolders = (try? c.decodeIfPresent([String].self, forKey: .leftoverFolders)) ?? []
        let kept = (try? legacy.decodeIfPresent(String.self, forKey: .keptFolder)) ?? nil
        let standbyDirs = ((try? c.decodeIfPresent([Lossy<LegacyStandbyFolder>].self, forKey: .standby)) ?? []).compactMap { $0.value?.configDir }
        for d in [kept].compactMap({ $0 }) + standbyDirs where !d.isEmpty && !FolderKey.overlaps(d, configDir)
            && !leftoverFolders.contains(where: { FolderKey.canonical($0) == FolderKey.canonical(d) }) {
            leftoverFolders.append(d)
        }
        accountNote = try? c.decodeIfPresent(AccountNote.self, forKey: .accountNote)
        forgotten = ((try? c.decodeIfPresent([String].self, forKey: .forgotten)) ?? nil) ?? []
        waiting = (try? c.decodeIfPresent(WaitingChoice.self, forKey: .waiting)) ?? nil
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabledChoice) ?? true     // (a file from before it: every profile is on)
    }

    /// Open Claude from a file before it (26.12.x and earlier), read once: Opens from ▸ Only when asked → off, whatever the
    /// click was; otherwise the click: Usage, then Claude and Open Claude → on, Details panel → off; older still, "click
    /// shows details" → off, its other answer (Open Claude) → on. With Dock icon isn't read: Open Claude on now opens and
    /// quits the window with the Dock icon too. Nothing stored: on (the default).
    private static func oldOpensClaude(_ legacy: KeyedDecodingContainer<LegacyKeys>) -> Bool {
        func get<T: Decodable>(_ k: LegacyKeys) -> T? { (try? legacy.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } }
        return PluginProfile.opensClaudeBefore(opensFrom: get(.opensFromDock), click: get(.clickAction), clickShowsDetails: get(.clickShowsDetails))
    }

    /// The old click opened Claude straight away (Click ▸ Open Claude; older still, "click shows details" off).
    private static func oldOpensAtOnce(_ legacy: KeyedDecodingContainer<LegacyKeys>) -> Bool {
        func get<T: Decodable>(_ k: LegacyKeys) -> T? { (try? legacy.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } }
        return PluginProfile.opensAtOnceBefore(click: get(.clickAction), clickShowsDetails: get(.clickShowsDetails))
    }

    /// What runs for this profile: the one place that works it out from its switches (see ProfileRuns). The agent
    /// reads its usage whatever this says, while the profile is enabled. Saved choices stay stored while a switch makes them not
    /// apply; for a disabled profile none does.
    var runs: ProfileRuns {
        let dock = enabled && !iconHidden, win = enabled && claudeWindow
        return ProfileRuns(dockIcon: dock, window: win, atLogin: dock && dockRuns == .atLogin,
                           withWindow: dock && win && dockRuns == .withWindow,
                           windowFollowsDock: dock && win && dockOpensClaude)
    }

    /// A click on the Dock icon opens the Claude window after the usage: it has one and Dock icon ▸ Open Claude is on.
    var dockClickOpensWindow: Bool { claudeWindow && dockOpensClaude }
    /// Usage shows for as a click uses it: none (Claude at once) only while a click opens Claude, else at least the shortest
    /// step (the stored none comes back with Open Claude).
    var peekShown: Double { PeekDuration.shown(peekSeconds, none: dockClickOpensWindow) }
    /// A click opens Claude with no usage first (Usage shows for ▸ none).
    var dockClickOpensAtOnce: Bool { dockClickOpensWindow && peekShown == PeekDuration.none }
    /// Open Claude's words while on: "at once" with Usage shows for ▸ none, else "after the usage".
    var openClaudeOnWords: String { PeekDuration.shown(peekSeconds, none: true) == PeekDuration.none ? "at once" : "after the usage" }
    /// Usage in the Dock off and no Claude window: its usage shows on the dashboard, in the launcher and in alerts.
    var usageOnly: Bool { enabled && runs.usageOnly }

    /// The profile's own colour, or nil when it has none: no colour picked and its Dock icon coloured by usage or graphite
    /// (a neutral, not a colour of its own). Its light (ProfileLED) is unlit then.
    var ownColor: TileColor? { PluginProfile.ownColor(accent: accent, color: color) }     // (the plug-in's rule too)
    /// A colour that must be one even for a profile with none of its own (orange then): only the menu bar icon's "Profile
    /// colour" style, which has to draw some colour, and the colour picker's selected swatch. Everything that names or
    /// stands for a profile uses ownColor instead (ProfileLED, its tint and series).
    var accentColor: TileColor { ownColor ?? .orange }
    var accentNSColor: NSColor { accentColor.color(fiveHour: nil, stale: false) }

    /// What's wrong with this entry, if anything, in words for the settings window.
    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the profile a name." }
        if name.contains("/") || name.contains(":") { return "The name can't contain / or :." }
        if label.isEmpty { return "Give the icon a label." }
        if configDir.isEmpty { return "Pick a Claude Code settings folder." }
        if desktop == .separate && desktopDataDir.isEmpty { return "This profile's Claude window has no folder yet." }
        return nil
    }
}

/// What runs for a profile, from its two switches and its opening choices. Worked out only in AccountEntry.runs, and
/// asked by every process (the agent, the Dock icons, the cl_audit window), so a special case is handled once.
struct ProfileRuns: Equatable {
    var dockIcon: Bool            // Usage in the Dock: its Dock icon app is installed and in the Dock
    var window: Bool              // it has a Claude window
    var atLogin: Bool             // the agent starts the Dock icon when you log in
    var withWindow: Bool          // the agent starts and quits the Dock icon with its Claude window
    var windowFollowsDock: Bool   // Open Claude: the agent opens and quits the Claude window with the Dock icon (not at login)
    var usageOnly: Bool { !dockIcon && !window }
}

/// The compact panel's duration: quarter seconds up to 3 s, whole seconds above.
enum PeekDuration {
    static let range: ClosedRange<Double> = 0.25...15
    /// Usage shows for ▸ none: no usage first, Claude at once. Offered only while a click opens Claude (`none`).
    static let none: Double = 0
    /// A stored value as it applies: 0 is none, only where offered; anything else within the range (0.1 is 0.25 s).
    static func shown(_ v: Double, none offered: Bool) -> Double {
        offered && v == none ? none : min(range.upperBound, max(range.lowerBound, v))
    }
    static func up(_ v: Double) -> Double {
        v < range.lowerBound ? range.lowerBound : min(range.upperBound, v < 3 ? v + 0.25 : v.rounded(.down) + 1)
    }
    static func down(_ v: Double, none offered: Bool) -> Double {
        v <= range.lowerBound ? (offered ? none : range.lowerBound) : max(range.lowerBound, v > 3 ? v.rounded(.up) - 1 : v - 0.25)
    }
    /// Every duration the stepper steps through, shortest first (none before them where offered).
    static func all(none offered: Bool) -> [Double] {
        var out = [range.lowerBound]
        while let v = out.last, v < range.upperBound { out.append(up(v)) }
        return offered ? [none] + out : out
    }
    /// "0.75 s", "2 s", "1.5 s"; "none".
    static func text(_ v: Double) -> String {
        if v == none { return "none" }
        let s = v == v.rounded() ? "\(Int(v))" : String(format: "%g", v)
        return s + " s"
    }
}

/// The profiles file. Each entry is read on its own: one this version can't read (a newer cl_audit's, a hand edit) is set aside as the file
/// has it and written back in its place, so it neither hides the other profiles nor is lost when one of them is saved. A file none of whose
/// entries can be read is one that can't be read.
struct ConfigFile: Codable {
    var accounts: [AccountEntry]
    /// An entry that can't be read, and its place in the file's list.
    struct Unread: Equatable {
        var entry: JSONValue
        var at: Int
        var id: String? { entry["id"]?.string }
    }
    var unread: [Unread] = []

    init(accounts: [AccountEntry], unread: [Unread] = []) { self.accounts = accounts; self.unread = unread }

    private enum CodingKeys: String, CodingKey { case accounts }
    private enum Item: Codable {
        case profile(AccountEntry), other(JSONValue)
        init(from decoder: Decoder) throws {
            if let e = try? AccountEntry(from: decoder) { self = .profile(e) } else { self = .other(try JSONValue(from: decoder)) }
        }
        func encode(to encoder: Encoder) throws {
            switch self {
            case .profile(let e): try e.encode(to: encoder)
            case .other(let v): try v.encode(to: encoder)
            }
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = []
        for (i, item) in try c.decode([Item].self, forKey: .accounts).enumerated() {
            switch item {
            case .profile(let e): accounts.append(e)
            case .other(let v): unread.append(Unread(entry: v, at: i))
            }
        }
        if accounts.isEmpty, !unread.isEmpty {
            throw DecodingError.dataCorruptedError(forKey: .accounts, in: c, debugDescription: "no profile in it can be read")
        }
    }

    func encode(to encoder: Encoder) throws {
        var items = accounts.map(Item.profile)
        for u in unread { items.insert(.other(u.entry), at: min(u.at, items.count)) }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .accounts)
    }
}

/// An exclusive lock on a file of cl_audit's own (a flock: one holder at a time, in this process or another), or an error: whoever can't have
/// it does without the change, never without the lock.
final class FileLock {
    enum Refused: Error, Equatable, CustomStringConvertible {
        case unopenable                     // the lock file can't be made or opened, is a link, or isn't a plain file
        case held                           // someone else had it all the while
        var description: String {
            switch self {
            case .unopenable: return "its lock file can't be opened, so nothing was written"
            case .held: return "another cl_audit is still writing it, so nothing was written; try again"
            }
        }
    }

    private var fd: Int32

    /// Waits up to `wait` seconds for it, looking `every` so often.
    init(_ url: URL, wait: TimeInterval, every: TimeInterval) throws {
        fd = Darwin.open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Refused.unopenable }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { release(); throw Refused.unopenable }
        let deadline = Date().addingTimeInterval(wait)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let why = errno
            guard why == EWOULDBLOCK || why == EINTR else { release(); throw Refused.unopenable }
            guard Date() < deadline else { release(); throw Refused.held }
            Thread.sleep(forTimeInterval: every)
        }
    }

    func release() { if fd >= 0 { flock(fd, LOCK_UN); Darwin.close(fd); fd = -1 } }
    deinit { release() }
}

// (the status record and its codec: cl_kit's ProfileCore, StatusRecord and StatusCodec)

// MARK: - Renewing an expired login through Claude Code

/// The icon never refreshes a login itself. When asked to, it runs Claude Code once with a one-line
/// prompt; Claude Code renews its own login as part of that call and stores it as usual.
enum ClaudeCLI {
    /// Where `claude` is: the usual install places, the login shell, then the Claude app's own copy (ClaudeLocator).
    /// Blocks while the shell answers (at most a few seconds): the window asks through SettingsModel instead.
    static func find() -> String? { ClaudeLocator.find()?.path }

    /// Opens Terminal on `claude auth login` for the account's settings folder, with the e-mail the folder
    /// is set up for filled in. The person signs in in the browser; nothing here sees the password.
    /// `creating`: only for a brand-new folder the person just chose (New profile, first run, the default profile's offer),
    /// which is made (owner only) first. Any other sign-in needs its folder there: a folder the person deleted never comes back.
    /// `marker`: a file the script makes when `claude auth login` ends well (exit 0), for a sign-in again on the account
    /// already in use, where the folder's account doesn't change and so says nothing (SwitchRunner.swift).
    @discardableResult
    static func openLogin(_ claude: String, account: Account, email: String?, marker: URL? = nil, creating: Bool = false,
                          returnTo start: AuthReturn.Start? = nil) -> Bool {
        startLogin(claude, account: account, email: email, marker: marker, creating: creating, returnTo: start) == .opened
    }

    /// How a start of Claude Code's sign-in in Terminal went: opened, or why nothing was opened.
    enum LoginStart: Equatable {
        case opened
        case alreadyOpen            // a sign-in is open on the folder already (this app's sign-in window, or any `claude auth login`)
        case cantTell               // the processes couldn't be read, so whether one is open can't be told (fail closed)
        case folderNotReady         // the folder isn't there as a plain folder (FolderGuard)
        case terminalFailed         // the script couldn't be written, or Terminal didn't open it
    }

    /// Why Claude Code's sign-in didn't open, for any page that starts one (the switch, the default profile, first run);
    /// the folder by its short path. "" for opened.
    static func loginWords(_ s: LoginStart, folder: String) -> String {
        switch s {
        case .opened: return ""
        case .alreadyOpen: return "A sign-in is already open for \(tilde(folder)): finish or close that sign-in first."
        case .cantTell: return "cl_audit couldn't tell whether a sign-in is already open for \(tilde(folder)), so it didn't open another."
        case .folderNotReady: return goneLine(folder) ?? "Its Claude Code folder (\(tilde(folder))) isn't ready: nothing was signed in."
        case .terminalFailed: return "Terminal didn't open."
        }
    }

    /// openLogin, saying why when nothing was opened.
    /// `start`: where cl_audit lands when the person comes back (AuthReturn), made by the caller on its own thread; none: the page of
    /// the settings window, which is where every flow that doesn't say otherwise starts from. Every sign-in goes through here or
    /// SignInWindow.start, and both leave the pending return (AuthReturn.begin).
    static func startLogin(_ claude: String, account: Account, email: String?, marker: URL? = nil, creating: Bool = false,
                           returnTo start: AuthReturn.Start? = nil) -> LoginStart {
        let from = start ?? AuthReturn.start(folder: account.configDir, origin: .window)
        // one sign-in at a time on a folder: refused while this app's sign-in window (SignInWindow) runs there, or the
        // kernel shows a `claude auth login` on it (any starter's), or the processes can't be read: nothing opened
        switch loginState(on: account.configDir) {
        case .runs: return .alreadyOpen
        case .unknown: return .cantTell
        case .none: break
        }
        // never through a link; a brand-new folder is made here (FolderGuard), never by ClaudeAuth
        guard FolderGuard.mayLaunch("login", account.configDir, creating: creating) else { return .folderNotReady }
        // ClaudeAuth writes the script (owner only from the start, never through a link) and opens it; the guard above
        // already said yes
        var tools = authTools
        tools.mayLaunch = { _, _ in true }
        tools.openTerminal = { openTerminal($0) }
        let opened = Authenticator(account.authFolder, tools: tools)
            .startSignIn(claude: claude, email: email, script: loginScript(account.configDir), marker: marker,
                         shown: tilde(account.configDir), done: doneWords, failed: failedWords) == .done
        if opened { AuthReturn.begin(from) }          // the person leaves for the browser: where they come back to
        return opened ? .opened : .terminalFailed
    }

    /// A sign-in is already open on this folder: this app's sign-in window (SignInWindow) or a `claude auth login` the kernel
    /// shows on it; also true when the processes can't be read (fail closed).
    static func loginRuns(on configDir: String) -> Bool { loginState(on: configDir) != .none }

    enum LoginState: Equatable { case none, runs, unknown }

    /// Whether a sign-in is open on this folder (loginRuns), with "can't tell" apart: the processes couldn't be read.
    static func loginState(on configDir: String) -> LoginState {
        if SignInWindow.runs(on: configDir) { return .runs }
        guard let table = loginTable() else { return .unknown }
        return loginOn(table, folder: configDir) ? .runs : .none
    }

    #if CL_AUDIT_TESTING
    /// The processes loginState looks through, for a check (a hand-made table, or none: can't be read). A seam only a test
    /// build has (-D CL_AUDIT_TESTING): the shipped app always reads the kernel's table.
    nonisolated(unsafe) static var loginTableSeam: (() -> [ProcessTable.Entry]?)?
    // (a seam that returns nil stays nil, the table that can't be read; only a missing seam reads the kernel's)
    private static func loginTable() -> [ProcessTable.Entry]? {
        if let seam = loginTableSeam { return seam() }
        return ProcessTable.table()
    }
    #else
    private static func loginTable() -> [ProcessTable.Entry]? { ProcessTable.table() }
    #endif

    /// A `claude auth login` of the table that is on this folder: by its CLAUDE_CONFIG_DIR where the kernel gave the
    /// environment (unset: the default folder; an absolute path: compared as a folder). One whose folder can't be told (no
    /// environment, a relative or empty value) isn't taken for this one here; ClaudeSignIn refuses the other way round.
    static func loginOn(_ table: [ProcessTable.Entry], folder configDir: String, me: uid_t = getuid()) -> Bool {
        let here = FolderKey.canonical(configDir), standard = FolderKey.canonical("~/.claude")
        return table.contains { e in
            guard e.uid == me, let l = e.launch, l.environmentRead, ProcessTable.isClaudeCode(l),
                  zip(l.args, l.args.dropFirst()).contains(where: { $0 == "auth" && $1 == "login" }) else { return false }
            if let dir = l.configDir { return dir.hasPrefix("/") && FolderKey.canonical(dir) == here }
            return here == standard
        }
    }

    /// Log in… in the agent's surfaces (the menu bar): Claude Code's own sign-in in Terminal for the profile's
    /// one folder, with the record's address filled in.
    static func logIn(profile e: AccountEntry) {
        // the Claude app on another account than Claude Code (the split): Claude Code logs in to the app's account, and
        // only ever with the app's own address (none when it isn't known, never Claude Code's): the one value's
        logIn(Account(e), email: ProfileShow.load(e).loginAddress)
    }

    /// Log in… in the agent's surfaces (the menu bar, the Dock icon's menu, the launcher): an alert when the folder is gone,
    /// else Claude Code's sign-in in Terminal. `origin`: where the key was (AuthReturn.Origin): the profile's Accounts card by
    /// default, the Dashboard for a key on a Dashboard card.
    static func logIn(_ account: Account, email: String?, from origin: AuthReturn.Origin = .outside) {
        if let why = goneLine(account.configDir) { tellGone(why); return }
        // (made here, on the caller's thread: the window's state is the main thread's)
        let start = AuthReturn.start(folder: account.configDir, origin: origin)
        DispatchQueue.global(qos: .userInitiated).async {           // the look for claude can take a few seconds
            guard let claude = find() else { DispatchQueue.main.async { ClaudeInstall.showAlert() }; return }
            openLogin(claude, account: account, email: email, returnTo: start)
        }
    }

    /// The one line a sign-in key shows when the folder isn't there as a folder (deleted, or a link): nothing is started
    /// and nothing is made. nil when the sign-in may go on. `nothing`: what didn't happen, for a key that isn't a sign-in
    /// (the Claude window, Terminal).
    static func goneLine(_ configDir: String, nothing: String = "nothing was signed in") -> String? {
        guard !FolderGuard.folderReady(configDir) else { return nil }
        var st = stat()
        let there = lstat((configDir as NSString).expandingTildeInPath, &st) == 0
        return there ? "Its Claude Code folder (\(tilde(configDir))) isn't a plain folder (a link?): \(nothing)."
                     : "Its Claude Code folder is gone (\(tilde(configDir))): \(nothing)."
    }

    /// The check's seam: replaces the alert of the agent's surfaces (a check records the line).
    nonisolated(unsafe) static var goneSeam: ((String) -> Void)?

    /// The agent's surfaces have no line of their own: an alert, like the one for a missing Claude Code.
    static func tellGone(_ line: String) {
        if let seam = goneSeam { seam(line); return }
        guard Thread.isMainThread else { DispatchQueue.main.async { tellGone(line) }; return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = line
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    /// The Terminal script of a login, line by line. The default folder (~/.claude) is signed in with CLAUDE_CONFIG_DIR
    /// UNSET (also against one the login shell exports): set to ~/.claude, Claude Code takes it for a custom folder and
    /// writes ~/.claude/.claude.json and a Keychain item "Claude Code-credentials-<hash>" instead of the default folder's
    /// ~/.claude.json and "Claude Code-credentials" that cl_audit and the usual Claude app read. Any other folder sets it.
    /// A key, another provider, a base URL or extra headers from the login shell's own settings would sign it in some
    /// other way: those are unset first (as cl_quick's sign-in does). ClaudeAuth's SignInScript, with cl_audit's words.
    static func loginLines(_ claude: String, account: Account, email: String?, marker: URL? = nil) -> [String] {
        SignInScript.lines(claude: claude, folder: account.authFolder, email: email, marker: marker,
                           shown: tilde(account.configDir), done: doneWords, failed: failedWords)
    }

    /// The sign-in script's last line, cl_audit's words.
    static let doneWords = "Done. cl_audit picks up the new sign-in by itself within seconds."
    static let failedWords = "The sign-in did not finish. Close this window and try again from cl_audit."

    /// The variables that would make Claude Code use a key or another provider instead of the claude.ai sign-in
    /// (ClaudeAuth's AuthFolder.providerVariables).
    static var providerVariables: [String] { AuthFolder.providerVariables }

    /// ClaudeAuth's tools with cl_audit's own guard: every run asks FolderGuard first (its log, its seam); the folder's
    /// record read through the app's one folder reader (Account.records, fed by ClaudeFiles), not a second one.
    static var authTools: AuthTools {
        var t = AuthTools.systemWithKeychain   // the Keychain reader cl_audit always had (ClaudeAuth's StoredSignInReader)
        t.mayLaunch = { what, folder in FolderGuard.mayLaunch(what, folder.path) }
        t.reader = Account.records
        return t
    }

    /// The check's seam: opens a login script in Terminal (a check records the script and never opens one).
    nonisolated(unsafe) static var openTerminal: (URL) -> Bool = { Installer.run("/usr/bin/open", ["-a", "Terminal", $0.path]) == 0 }

    /// The check's seam: replaces running `claude auth logout` (a check records the call and signs nothing out).
    nonisolated(unsafe) static var logoutSeam: ((_ claude: String, _ configDir: String) -> Bool)?

    /// Signs out the Claude Code login of a settings folder (`claude auth logout`, ClaudeAuth's signOut), which also
    /// removes its Keychain item. The default folder runs with CLAUDE_CONFIG_DIR unset (AuthFolder.environment). Blocks
    /// (at most 2 minutes); call off the main thread.
    @discardableResult
    static func logout(_ claude: String, configDir: String) -> Bool {
        if let seam = logoutSeam { return seam(claude, configDir) }
        let folder = AuthFolder(path: expand(configDir), isDefault: Account.isDefault(configDir: configDir))
        return Authenticator(folder, tools: authTools).signOut(claude: claude) == .done
    }

    /// The Terminal script `openLogin` writes for a folder.
    static func loginScript(_ configDir: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("usage-n-uf-login-\(Account.sha8(configDir)).command")
    }

    /// Runs `claude -p` for the account's settings folder (Haiku, nothing saved: ClaudeAuth's renew). `expecting`: the
    /// profile's seat; when the folder's record names another (or nobody), nothing runs. Blocks (at most 2 minutes); call
    /// off the main thread.
    static func renew(_ claude: String, account: Account, expecting seat: Seat? = nil) -> Bool {
        renewOutcome(claude, account: account, expecting: seat) == .done
    }

    /// The same, saying how it ended: done, never started (the folder not ready, or signed in to another account), or ran
    /// and failed.
    static func renewOutcome(_ claude: String, account: Account, expecting seat: Seat? = nil) -> Authenticator.Outcome {
        Authenticator(account.authFolder, tools: authTools).renew(claude: claude, expecting: seat.map(SignedInAccount.init))
    }
}

enum Store {
    // (the places and notices are AppPlaces', which the Dock tile plug-in compiles too: one spelling of each)
    static var folder: URL { AppPlaces.folder }
    static var configURL: URL { AppPlaces.configURL }
    static var statusFolder: URL { AppPlaces.statusFolder }
    static let changed = AppPlaces.configChanged
    /// Posted by the agent after it saved a profile's status (object: the profile id).
    static let statusChanged = AppPlaces.statusChanged

    static var exists: Bool { FileManager.default.fileExists(atPath: configURL.path) }

    static func load() -> [AccountEntry] { loadChecked() ?? [] }

    /// The profiles, or nil when the file is missing or can't be read (so a reader never takes a bad read for
    /// "every profile was removed").
    static func loadChecked() -> [AccountEntry]? {
        guard let raw = loadRaw() else { return nil }
        // the standby lists tidied (one entry per seat, an account and organisation): saved once, the first time a list needs it (StandbyTidy)
        let t = StandbyTidy.apply(raw, recordOrgs: { AccountList.recordOrgs(raw) })
        guard t.changed else { return raw }
        tidyLock.lock(); let busy = tidying; tidying = true; tidyLock.unlock()
        if !busy {
            _ = try? edit { $0 }                               // edit tidies what it reads, and saves it (with its pre-copy)
            tidyLock.lock(); tidying = false; tidyLock.unlock()
        }
        return t.accounts
    }

    nonisolated(unsafe) private static var tidying = false
    private static let tidyLock = NSLock()

    /// The profiles exactly as the file has them (nothing tidied), or nil when it can't be read.
    static func loadRaw() -> [AccountEntry]? { loadFile()?.accounts }

    private static func loadFile() -> ConfigFile? {
        guard let data = try? Data(contentsOf: configURL) else { return nil }
        return try? JSONDecoder().decode(ConfigFile.self, from: data)
    }

    /// The profiles, only when every entry of the file could be read; nil otherwise. For whoever takes away what belongs to no profile: a
    /// profile that can't be read (ConfigFile.unread) isn't a removed one.
    static func loadWhole() -> [AccountEntry]? { loadFile().flatMap { $0.unread.isEmpty ? $0.accounts : nil } }

    /// The file says that there is no such profile (any more): every entry in it was read, and none is `id`'s; or there is no file.
    static func isGone(_ id: String) -> Bool { !exists || loadWhole().map { all in !all.contains { $0.id == id } } ?? false }

    /// The ids of the entries that couldn't be read: taken, for a new profile.
    static func unreadIDs() -> [String] { loadFile()?.unread.compactMap(\.id) ?? [] }

    // MARK: a copy before a new shape

    /// The version written into a pre-copy's name: the app's own, else "dev" (checks).
    nonisolated(unsafe) static var version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    /// The file was written by an older shape: kept folders, standby folders or the old sessions setting still in it.
    static func oldShape(_ data: Data) -> Bool {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = j["accounts"] as? [[String: Any]] else { return false }
        return list.contains { a in
            a["keptFolder"] != nil || a["sessionsFollow"] != nil
                || ((a["standby"] as? [[String: Any]]) ?? []).contains { $0["configDir"] != nil }
        }
    }

    /// Before the profiles file is rewritten in a new shape (the one-time migration of old fields, the standby tidy-up):
    /// the file as it was, kept as accounts.json.pre-<version> beside it, owner only, once per version. A copy counts as
    /// done only when it's a plain file of the source's size. The name taken by anything else (a link, a cut-off copy,
    /// another file) is never touched: the copy goes under the next name (…-2, …-3), and a failed write is tried once more
    /// there. True when a complete copy is kept. Never blocks the write it comes before. Under the profiles file's lock.
    @discardableResult
    static func preCopy(_ old: Data) -> Bool {
        let base = "accounts.json.pre-\(version.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" })"
        var tries = 0
        for i in 1...20 {
            let path = folder.appendingPathComponent(i == 1 ? base : "\(base)-\(i)").path
            var st = stat()
            if lstat(path, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFREG, Int(st.st_size) == old.count { return true }     // kept already
                continue                                                                              // a link or a cut-off copy: left as it is
            }
            tries += 1
            if writeCopy(old, to: path) { return true }
            if tries >= 2 { return false }
        }
        return false
    }

    /// The copy written to a private temporary name in the same folder (never through a link, owner only), flushed to disk,
    /// then put in place only if `path` still doesn't exist (link: never over anything), and checked by its size.
    private static func writeCopy(_ data: Data, to path: String) -> Bool {
        guard let temp = try? CreateOnly.Temp(folder.appendingPathComponent(".accounts.json.pre-\(UUID().uuidString).tmp").path) else { return false }
        defer { temp.discard() }
        let whole = CreateOnly.writeAll(temp.fd, data)
        let synced = fsync(temp.fd) == 0
        guard whole, synced, temp.place(as: path) == .created else { return false }
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG && Int(st.st_size) == data.count
    }

    /// How long a change waits for another cl_audit's to end, in seconds. A check's seam.
    nonisolated(unsafe) static var lockWait: TimeInterval = 10

    /// A change that isn't made, in words.
    enum Refused: Error, Equatable, CustomStringConvertible {
        /// A new profile's id is that of an entry this version can't read: two profiles would have one id.
        case idTaken(String)
        var description: String {
            switch self { case .idTaken(let id): return "a profile this version of cl_audit can't read has the id “\(id)”, so nothing was written" }
        }
    }

    /// The one way the profiles file is written: under a lock shared by every cl_audit process, the file read fresh,
    /// `change` applied to it, and saved, so no process writes an older copy over another one's change. Without the lock (its file
    /// can't be opened, or another held it for `lockWait`) nothing is read, changed or written: it throws (FileLock.Refused).
    @discardableResult
    static func edit(_ change: ([AccountEntry]) -> [AccountEntry]) throws -> [AccountEntry] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock: FileLock
        do { lock = try FileLock(folder.appendingPathComponent("accounts.lock"), wait: lockWait, every: 0.02) }
        catch {
            agentLog.error("the profiles file wasn't changed: \(PlainWords.why(error), privacy: .public)")
            throw error
        }
        defer { lock.release() }
        // a file that's there but can't be read is never written over (that would lose every profile in it)
        guard let file = exists ? loadFile() : ConfigFile(accounts: []) else { throw CocoaError(.fileReadCorruptFile) }
        let before = file.accounts
        // the standby lists tidied before any change (one entry per seat)
        let tidy = StandbyTidy.apply(before, recordOrgs: { AccountList.recordOrgs(before) })
        var after = change(tidy.accounts)
        guard after != before || !exists else { return after }
        let known = Set(before.map(\.id)), unread = Set(file.unread.compactMap(\.id))
        if let id = after.map(\.id).first(where: { !known.contains($0) && unread.contains($0) }) { throw Refused.idTaken(id) }
        // a new shape (the old fields go, or the lists were tidied): the file as it was, copied first. A copy that can't be
        // kept never stops the write: each Accounts card then says so, once
        if exists, let old = try? Data(contentsOf: configURL), tidy.changed || oldShape(old), !preCopy(old) {
            for i in after.indices { after[i].accountNote = AccountNote(kind: .noCopy, email: "", profile: after[i].name, at: Date()) }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(ConfigFile(accounts: after, unread: file.unread)).write(to: configURL, options: .atomic)
        PublicSummariesWriter.sync()                                 // (the widget's side of it, there before anyone is told)
        announce()
        return after
    }

    /// Tells every cl_audit process the profiles file changed. A check's seam: a suite in a throwaway home sets it to do nothing,
    /// so the cl_audit and agent running on the Mac (which read the real file) aren't woken by a file they never see.
#if CL_AUDIT_CHECKS
    // a check build (Checks/run.sh's compile): a distributed notice isn't scoped to a home, so the real one would reach the
    // operator's running cl_audit and agent from a suite's throwaway home. Left unsilenced, the first post stops the suite here.
    nonisolated(unsafe) static var announce: () -> Void = {
        fatalError("a check would post the real \(Store.changed.rawValue) notice: set Store.announce in the suite")
    }
    nonisolated(unsafe) static var announceStatus: (String) -> Void = { _ in
        fatalError("a check would post the real \(Store.statusChanged.rawValue) notice: set Store.announceStatus in the suite")
    }
#else
    nonisolated(unsafe) static var announce: () -> Void = {
        DistributedNotificationCenter.default().postNotificationName(Store.changed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Tells every cl_audit process a profile's saved numbers changed (object: its id). A check's seam, as `announce`.
    nonisolated(unsafe) static var announceStatus: (String) -> Void = { id in
        DistributedNotificationCenter.default().postNotificationName(Store.statusChanged, object: id, userInfo: nil, deliverImmediately: true)
    }
#endif

    /// Replaces the whole list (the cl_audit window, after merging its changes into the file as it is).
    static func save(_ accounts: [AccountEntry]) throws { try edit { _ in accounts } }

    /// Change one entry, keeping the others as they are on disk. False: the file couldn't be changed and is as it was.
    @discardableResult
    static func update(_ id: String, _ change: @escaping (inout AccountEntry) -> Void) -> Bool {
        (try? edit { all in
            var all = all
            if let i = all.firstIndex(where: { $0.id == id }) { change(&all[i]) }
            return all
        }) != nil
    }

    /// A profile's (or a standby account's) record, as it may be shown now (StatusRecord.current): every screen reads it here.
    /// With this process's own account answer for it while that waits for the agent (`hold`), the answer in place of the
    /// record's.
    static func status(_ id: String) -> StatusRecord? {
        let url = statusFolder.appendingPathComponent("\(id).json")
        SafeFiles.ownerOnly(url.path)
        var s = (try? Data(contentsOf: url)).flatMap(StatusCodec.decode)
        if let answer = held(id, file: url) {
            var r = s ?? StatusRecord(state: "idle")
            r.resolved = answer
            s = r
        }
        return s?.current()
    }

    // MARK: the window's own answer, in memory only

    /// The cl_audit window's own account answer for a profile (SettingsModel.resolveNow, resolveWithoutAgent), kept in this
    /// process only while it waits for the agent: the agent alone writes status/<id>.json (Reader.save). `status(_:)` shows it
    /// in place of the record's answer until the agent's next record lands (the file written again, even with the same
    /// bytes: its stamp changes, a removal included), or until it expires (a lost refresh, a hung agent); then the record
    /// wins.
    nonisolated(unsafe) private static var heldAnswers: [String: (answer: ResolvedAccount, file: FileStamp?, until: Date)] = [:]
    private static let heldLock = NSLock()

    /// How long the window's answer for a profile is held at most: two of its read intervals (10 minutes by default).
    static func heldLifetime(_ e: AccountEntry) -> TimeInterval { 2 * TimeInterval(max(e.pollMinutes, 1)) * 60 }

    /// A record file as written: the agent writes it whole (a new file each time), so a write always changes this.
    struct FileStamp: Equatable {
        let number: Int
        let modified: Date
        static func of(_ file: URL) -> FileStamp? {
            guard let a = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let n = a[.systemFileNumber] as? Int, let m = a[.modificationDate] as? Date else { return nil }
            return FileStamp(number: n, modified: m)
        }
    }

    /// The stamp of profile `id`'s record file now (nil: none). Taken before the record is read for an answer, so a write
    /// that lands while the answer is worked out counts as the agent's newer record.
    static func stamp(_ id: String) -> FileStamp? { FileStamp.of(statusFolder.appendingPathComponent("\(id).json")) }

    /// Keeps `answer` for profile `id` in memory until the record changes from `file` (its stamp when the record was read
    /// for the answer, `stamp(_:)`) or `lifetime` seconds have passed.
    static func hold(_ id: String, _ answer: ResolvedAccount, file: FileStamp?, lifetime: TimeInterval, now: Date = Date()) {
        heldLock.lock(); defer { heldLock.unlock() }
        heldAnswers[id] = (answer, file, now.addingTimeInterval(lifetime))
    }

    /// Lets go of the answer held for `id`: its record was removed (a removed profile's id may be given to a new one).
    static func release(_ id: String) {
        heldLock.lock(); defer { heldLock.unlock() }
        heldAnswers[id] = nil
    }

    /// The answer held for `id`, while the record at `file` hasn't been written or removed since and it hasn't expired;
    /// else nil, and it is let go.
    private static func held(_ id: String, file: URL, now: Date = Date()) -> ResolvedAccount? {
        heldLock.lock(); defer { heldLock.unlock() }
        guard let h = heldAnswers[id] else { return nil }
        if now >= h.until || FileStamp.of(file) != h.file { heldAnswers[id] = nil; return nil }
        return h.answer
    }

    /// An answer is held for `id` at `now` (the agent hasn't written since, and it hasn't expired): for the checks.
    static func isHeld(_ id: String, now: Date = Date()) -> Bool {
        held(id, file: statusFolder.appendingPathComponent("\(id).json"), now: now) != nil
    }

    /// The profile's record as the agent wrote it: its numbers carry the account they were read for (resolved.numbersFor),
    /// so nothing here compares them with a stored account.
    /// Numbers read for another account than the one the record says they belong to (a switch, before the new read) are
    /// dropped: another account's numbers never show, not even for a moment. Only when the sign-in's own address is known:
    /// numbers from the status line (usage.json) carry none, so those are kept.
    ///
    /// Then (B8), what the profile's headline surfaces may show: the card, the Dock icon and its panel, the menu bar, the
    /// tile. In the split (the Claude app on one account, Terminal on another: SplitUsage) these surfaces name Terminal's
    /// account ("· Terminal"), so its numbers show under that name (Store.ages), and the record's one line says the split;
    /// none show while a switch waits for the Claude app, or when the record doesn't say whose they are. And numbers older than the
    /// profile's read interval (5 minutes by default) plus a minute are only last known: a limit they read as full is left
    /// out, so they never show "full", a countdown or a switch offer.
    /// `headline` false: Claude Code's own numbers in the split, for the card's labelled line and Settings' Claude Code row
    /// (the other rules still apply).
    static func status(for e: AccountEntry, now: Date = Date(), headline: Bool = true) -> StatusRecord? {
        status(e.id).map { shown($0, for: e, now: now, headline: headline) }
    }

    /// `status(for:)` over a record already read (`status(_:)`): what the profile's headline surfaces may show of it.
    static func shown(_ s: StatusRecord, for e: AccountEntry, now: Date = Date(), headline: Bool = true) -> StatusRecord {
        // ProfileCore's Headline decides: a reading that is the folder's account no more, or whose label isn't the account
        // it was read for, shows nowhere (nor when, nor the plan); the split's numbers and plan are Terminal's account's,
        // shown under its name (ages); numbers whose account couldn't be confirmed, or older than the profile's read
        // interval, are never full
        let a = s.headline(now: now, ages: ages(e, resolved: s.resolved))
        var out = s.shown(a, split: headline, now: now)
        // (the fact only: the sentence names accounts, so it is built when a surface draws it, ResolvedAccount.lineText)
        if headline, SplitUsage.words(s, a.split) != nil { out.resolved?.line = nil; out.resolved?.splitLine = true }
        // the numbers' account couldn't be confirmed: as read, with their age, but never full (no panel, countdown, red
        // or offer), and said so
        if a.unconfirmed { out.resolved?.line = Self.unconfirmedWords; out.resolved?.splitLine = nil }
        return out
    }

    /// The line for numbers whose account couldn't be confirmed.
    static let unconfirmedWords = "Usage: account not confirmed"

    /// cl_audit's thresholds for the headline and the display (StatusAges, Core/README.md): fresh for the read interval
    /// plus a minute (6 minutes by default), grey after three missed reads (30 minutes at least), never hidden by age; a
    /// last-known full limit is left out.
    /// The card, the menu bar, the Dock panel, the agent's alert gate and its full-limit offer name Terminal's account in the
    /// split ("· Terminal"), so its numbers show and act there (cl_kit 26.11.8's opt-in; the widget names no account and
    /// leaves it off). `resolved`: the record's account answer. The opt-in holds only while it names whose the numbers are
    /// (numbersFor) and no switch waits for the Claude app (the line then names the app's account, with no numbers under it).
    static func ages(_ e: AccountEntry, resolved r: ResolvedAccount? = nil) -> Headline.Ages {
        StatusAges.of(pollMinutes: e.pollMinutes, splitShowsNumbersOwner: r.map(namesNumbersOwner) ?? true)
    }

    /// The account answer says whose the numbers are and no switch waits: in the split, they show under Terminal's name.
    static func namesNumbersOwner(_ r: ResolvedAccount) -> Bool { r.namesNumbersOwner }     // (PluginProfile.swift: the plug-in's too)

    /// Writes a profile's record. The agent's alone (Reader.save): the cl_audit window never writes it, it holds its own
    /// answer in memory (`hold`) and asks the agent to read.
    /// Owner only (0600), as is the copy beside it: a record holds the accounts' addresses. (The bytes are as ever, for a script
    /// of this user that reads them: docs/contract/usage-file.md.)
    static func writeStatus(_ id: String, _ s: StatusRecord) -> Data? {
        guard let data = StatusCodec.encode(s) else { return nil }
        try? FileManager.default.createDirectory(at: statusFolder, withIntermediateDirectories: true)
        // the numbers of the account the profile was on, kept once when another account's take their place, so a switch
        // can still remember its last week (FolderRules.noteAccounts)
        if let old = status(id), let was = old.readFor, was != s.readFor, s.readFor != nil,
           let bytes = try? Data(contentsOf: statusFolder.appendingPathComponent("\(id).json")) {
            SafeFiles.replace(statusFolder.appendingPathComponent("\(id).prev").path, with: bytes)
        }
        SafeFiles.replace(statusFolder.appendingPathComponent("\(id).json").path, with: data)
        PublicSummariesWriter.sync()
        announceStatus(id)
        return data
    }

    /// Every saved record and copy there (`<id>.json`, `<id>.prev`) made owner only: once when the agent starts, for the ones an
    /// earlier version wrote readable by others and nobody has read or written since (`status(_:)` and `writeStatus` do their own).
    static func tightenStatus() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: statusFolder.path)) ?? []
        where name.hasSuffix(".json") || name.hasSuffix(".prev") {
            SafeFiles.ownerOnly(statusFolder.appendingPathComponent(name).path)
        }
    }

    /// The last numbers saved for the account a profile is linked to (`e.seat`), read before or after another account's
    /// took their place (status/<id>.json, else the copy kept then, status/<id>.prev), or nil. Only numbers read for that
    /// very account count.
    static func lastStatus(of e: AccountEntry) -> StatusRecord? {
        guard let want = e.seat?.email?.lowercased(), !want.isEmpty else { return nil }
        let copy = statusFolder.appendingPathComponent("\(e.id).prev")
        SafeFiles.ownerOnly(copy.path)
        let prev = (try? Data(contentsOf: copy)).flatMap(StatusCodec.decode)
        return [status(e.id), prev].compactMap { $0 }.first { $0.readFor == want }
    }

    static func removeStatus(_ id: String) {
        try? FileManager.default.removeItem(at: statusFolder.appendingPathComponent("\(id).prev"))
        try? FileManager.default.removeItem(at: statusFolder.appendingPathComponent("\(id).json"))
        release(id)
        PublicSummariesWriter.sync()
    }

    /// A short id for a new account, unique among `taken`.
    static func newID(from name: String, taken: [String]) -> String {
        let base = String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
            .split(separator: "-").joined(separator: "-")
        let root = base.isEmpty ? "account" : base
        var id = root, n = 2
        while taken.contains(id) { id = "\(root)-\(n)"; n += 1 }
        return id
    }
}

// MARK: - Finding folders for the settings window

struct FolderChoice: Hashable {
    var path: String       // as stored, with ~
    var detail: String?    // e.g. the account e-mail
    var title: String { detail.map { "\(path)  ·  \(AddressSettings.words($0))" } ?? path }
}

enum Detect {
    /// Claude Code settings folders: ~/.claude (always, even before it exists) plus every ~/.claude-* folder (cl_kit's
    /// AccountSources.claudeFolders: links to folders included, never claude-transplant's ~/.claude-switch), with the account
    /// each is set up for.
    static func configFolders() -> [FolderChoice] {
        let dirs = ["~/.claude"] + AccountSources.claudeFolders(home: NSHomeDirectory()).filter { $0 != "~/.claude" }
        return dirs.map { FolderChoice(path: $0, detail: Account.expectedEmail(configDir: $0)) }
    }

    /// Claude desktop data folders other than the standard one ("Claude-…" in Application Support).
    static func desktopDataFolders() -> [FolderChoice] {
        let support = expand("~/Library/Application Support")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: support)) ?? []
        return names.sorted()
            .filter { $0.hasPrefix("Claude-") && $0 != "Claude-3p" }
            .map { FolderChoice(path: "~/Library/Application Support/\($0)", detail: nil) }
    }
}

// MARK: - Installing one icon app per account

enum Installer {
    static let managerID = ManagerOpen.appID
    /// Where the Dock icon apps are kept. A check's seam.
    static var appsFolder = ManagerOpen.appsFolder
    static var oldAppsFolders: [URL] { ManagerOpen.oldAppsFolders }
    /// The program of a Dock icon app (IconHost/), as cl_audit.app carries it and as each app's own.
    static let iconProgram = "AuditIconHost"
    static func iconHost(in source: URL) -> URL { source.appendingPathComponent("Contents/Helpers/\(iconProgram)") }

    static func appURL(_ e: AccountEntry) -> URL {
        appsFolder.appendingPathComponent("cl_audit \(e.name.trimmingCharacters(in: .whitespaces)).app")
    }

    static func bundleID(_ e: AccountEntry) -> String { "\(managerID).\(e.id)" }

    static func info(_ app: URL) -> NSDictionary? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    }

    /// Dock icon apps installed (here or in an old location): provably cl_audit's, by a bundle id under
    /// local.usage-n-uf. and the profile id in their Info.plist.
    static func installed() -> [(url: URL, id: String)] {
        // (each path is its folder's as given and a name in it, as appURL makes them, so the two compare as they are)
        let urls = ([appsFolder] + oldAppsFolders).flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { folder.appendingPathComponent($0) }
        }
        return urls.compactMap { u in
            guard u.pathExtension == "app", let i = info(u), let id = i["UsageAccountID"] as? String,
                  (i["CFBundleIdentifier"] as? String)?.hasPrefix(managerID + ".") == true else { return nil }
            return (u, id)
        }
    }

    // MARK: One process at a time

    /// Held by whoever changes a Dock icon app, in any cl_audit process (BundleSwapLock). A check's seam, as the wait is.
    static var bundleLockURL = Store.folder.appendingPathComponent("bundles.lock")
    /// How long a change waits for another one's to end, in seconds.
    static var bundleLockWait = BundleSwapLock.defaultTimeout
    /// The lock AtomicBundleSwap takes for its one step. It always takes one, and a process that holds `bundleLockURL` can't take that
    /// again: so a file of its own, taken only under `bundleLockURL`, where nobody else wants it.
    private static var swapLockURL: URL {
        bundleLockURL.deletingLastPathComponent().appendingPathComponent(bundleLockURL.deletingPathExtension().lastPathComponent + "-swap.lock")
    }

    /// The right to change Dock icon apps, or an error: then nothing may be changed. Whoever holds it calls the `…Locked` functions only.
    static func lockBundles(wait: TimeInterval? = nil) throws -> BundleSwapLock {
        do { return try BundleSwapLock.acquire(at: bundleLockURL, timeout: wait ?? bundleLockWait) }
        catch {
            dockLog.error("the Dock icon apps weren't changed: \(PlainWords.why(error), privacy: .public)")
            throw error
        }
    }

    // MARK: What each app was made of

    static var fingerprintsFolder: URL { Store.folder.appendingPathComponent("icon-fingerprints") }

    /// Where the fingerprint of a profile's Dock icon app is kept; nil: its id is no plain file name.
    static func fingerprintURL(for id: String) -> URL? {
        // (by its bytes too: as characters, a "/" with a combining mark after it is no "/")
        guard DockTile.plainID(id) != nil, !id.utf8.contains(UInt8(ascii: "/")) else { return nil }
        return fingerprintsFolder.appendingPathComponent("\(id).json")
    }

    /// The fingerprint kept for it; nil: none, or one that can't be read as itself (a link, another file kind, not a fingerprint).
    static func storedFingerprint(for id: String) -> IconHostIntegrity.BundleFingerprint? {
        guard let url = fingerprintURL(for: id),
              let data = try? Folder(fingerprintsFolder.path).read(url.lastPathComponent, max: 4096) else { return nil }
        return try? JSONDecoder().decode(IconHostIntegrity.BundleFingerprint.self, from: data)
    }

    /// Whether the app at `app` still is the one cl_audit made for the profile, by the fingerprint kept for it (none: no). Only then may its
    /// program be run, or the app be signed anew. A link in the place of the app or of a part of it: no.
    static func isAsMade(_ app: URL, id: String) -> Bool {
        guard let expected = storedFingerprint(for: id) else { return false }
        return !IconHostIntegrity.needsInstall(installed: app, executableName: iconProgram, expected: expected)
    }

    /// Written whole or not at all, the owner's only; a link in the file's place is replaced, one in the folder's place refused.
    private static func store(_ fingerprint: IconHostIntegrity.BundleFingerprint, for id: String) throws {
        guard let url = fingerprintURL(for: id) else { throw CocoaError(.fileWriteInvalidFileName) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(fingerprint)
        try FileManager.default.createDirectory(at: fingerprintsFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Folder(fingerprintsFolder.path).replace(url.lastPathComponent, data)
    }

    /// The app is gone, or about to be: so is its fingerprint. Makes no folder.
    static func removeFingerprint(for id: String) {
        guard let url = fingerprintURL(for: id) else { return }
        try? Folder(fingerprintsFolder.path).remove(url.lastPathComponent)
    }

    // MARK: Making the apps match the profiles

    /// Make /Applications match the account list: add, update, rename and remove icon apps,
    /// then start the ones that aren't running. `source` is the app to copy (this one). While another process changes them,
    /// nothing is done, and the log says so.
    @discardableResult
    static func sync(_ accounts: [AccountEntry], source: URL = Bundle.main.bundleURL) -> [String] {
        busy += 1
        defer { busy -= 1 }
        let lock: BundleSwapLock
        // (inside another sync, which waits on the run loop for an app to quit: that one can't go on while this one waits)
        do { lock = try lockBundles(wait: busy > 1 ? 0 : nil) }
        catch { return ["couldn't update the Dock icon apps: \(PlainWords.why(error))"] }
        var restyled: [URL] = []
        let log = syncLocked(accounts, source: source, restyled: &restyled)
        lock.release()                      // the Dock has a lock of its own, and a restart to wait for
        // Last: the Dock's pins follow the profiles by id (a renamed app's pin moves in place, leftovers go, new looks
        // get a fresh entry), in one Dock restart at most.
        DockManager.reconcilePins(accounts, renew: restyled)
        // the agent pins and starts what this sync just installed
        DistributedNotificationCenter.default().postNotificationName(appsChangedNote, object: nil, userInfo: nil, deliverImmediately: true)
        return log
    }

    private static func syncLocked(_ accounts: [AccountEntry], source: URL, restyled: inout [URL]) -> [String] {
        var log: [String] = []
        // (compared as written, no link followed)
        let wanted = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, appURL($0)) })
        for (url, id) in installed() where wanted[id]?.path != url.path {
            if let to = wanted[id], let e = accounts.first(where: { $0.id == id }) {
                guard hasPlainName(e) else {
                    log.append("couldn't rename \(url.deletingPathExtension().lastPathComponent): the new name can't be an app's")
                    continue
                }
                // (a link where it should go is never written through nor taken away: the app stays under its old name)
                if fileKind(to) == S_IFLNK {
                    log.append("couldn't rename \(url.deletingPathExtension().lastPathComponent): a link is in the new name's place")
                    continue
                }
                // Renamed: the same app moves to its new name. Its bundle id, settings, login item and Dock place stay;
                // the change is cl_audit's, so it mustn't read "not in the Dock" as "hidden".
                DockManager.markChange(bundleID: bundleID(e))
                stop(url)
                if moveLocked(url, to: to, for: e) { log.append("renamed \(url.deletingPathExtension().lastPathComponent) → \(to.deletingPathExtension().lastPathComponent)"); continue }
                // couldn't move it: the old copy goes and a new one is installed below
                try? FileManager.default.removeItem(at: url)
                run(AccountRemoval.lsregister, ["-u", url.path])
                log.append("removed \(url.deletingPathExtension().lastPathComponent)")
            } else if Store.isGone(id) {
                // The profile is gone (one that can't be read isn't): everything macOS and the app kept for it goes too.
                stop(url)
                try? FileManager.default.removeItem(at: url)
                AccountRemoval.purgeApp(id: id, app: url)
                log.append("removed \(url.deletingPathExtension().lastPathComponent)")
            }
        }
        // Leftovers of accounts removed by earlier versions.
        let live = Set(accounts.map(\.id)).union(installed().map(\.id))
        for id in AccountRemoval.orphanIDs(keeping: live) where Store.isGone(id) {
            AccountRemoval.purgeApp(id: id, app: appsFolder.appendingPathComponent("cl_audit \(id).app"))
            log.append("cleaned up \(id)")
        }
        for e in accounts {
            let dst = appURL(e)
            // A copy is made once Usage in the Dock is on; one already made is kept (and kept up to date) when it's
            // turned off, so it comes back as it was. The agent reads the usage either way.
            let exists = FileManager.default.fileExists(atPath: dst.path)
            // A disabled profile has none: the agent takes it away as soon as the profile is disabled, and this does where the agent
            // isn't running. Everything set for it stays, its place in the Dock too, so the next sync after it is on again makes it.
            guard e.enabled else {
                AccountRemoval.removeDockAppLocked(id: e.id, app: dst)
                if exists { log.append("removed \(dst.deletingPathExtension().lastPathComponent)") }
                continue
            }
            guard e.runs.dockIcon || exists else { continue }
            if needsInstall(e, at: dst, source: source) {
                let lookChanged = lookDiffers(e, at: dst)
                let wasRunning = isRunning(e)
                // one you started stays yours after the restart (the agent quits only its own once the Dock draws the tile)
                let yours = running(e).contains { !DockTile.agentStarted(Processes.arguments(of: $0.processIdentifier)) }
                stop(dst)
                do { try installLocked(e, at: dst, source: source); log.append("installed \(dst.deletingPathExtension().lastPathComponent)") }
                catch { log.append("couldn't install \(e.name): \(PlainWords.why(error))"); continue }
                if lookChanged { restyled.append(dst) }
                // as it was: running again if it ran (in the background, its window left as it is); nothing else is
                // started here, the agent runs the opening rules
                if wasRunning && e.runs.dockIcon {
                    run("/usr/bin/open", ["-g", dst.path, "--args", "--no-follow"] + (yours ? [DockTile.startedByYou] : []))
                }
            }
        }
        return log
    }

    static func needsInstall(_ e: AccountEntry, at dst: URL, source: URL) -> Bool {
        guard let i = info(dst),
              i["UsageAccountID"] as? String == e.id,
              i["UsageLabel"] as? String == e.label,
              i["UsageColor"] as? String == e.color.rawValue,
              i["UsageFrame"] as? String == (e.frame?.rawValue ?? "none"),
              i["UsageStyle"] as? String == e.style.rawValue,
              i["CFBundleName"] as? String == dst.deletingPathExtension().lastPathComponent,
              i["CFBundleIdentifier"] as? String == bundleID(e) else { return true }
        // a copy that names a Dock tile plug-in it no longer has (a copy that couldn't get one names none: installing it
        // again on every sync wouldn't help; the next build tries again)
        if i["NSDockTilePlugIn"] != nil,
           !FileManager.default.fileExists(atPath: dst.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)").path) { return true }
        // Signing a copy changes its programs, so copies are matched by the ones they were made from.
        guard i["UsageBuild"] as? String == iconStamp(source) else { return true }
        // What the copy says of itself isn't enough: its program and Info.plist must be the ones it was made with. A copy from before
        // fingerprints were kept has none, and is made again once.
        return !isAsMade(dst, id: e.id)
    }

    /// A short fingerprint of an app's program (the agent's mark says it: Agent.swift).
    static func buildStamp(_ source: URL) -> String { stamp([source.appendingPathComponent("Contents/MacOS/UsageDock")]) }

    /// A short fingerprint of what a Dock icon app is made of (the icon host and the Dock tile plug-in), stored in its Info.plist: one
    /// made of the same two is up to date, whatever else changed in cl_audit.
    static func iconStamp(_ source: URL) -> String {
        stamp([iconHost(in: source), source.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)/Contents/MacOS/DockTile")])
    }

    private static func stamp(_ programs: [URL]) -> String {
        var hash = SHA256()
        for p in programs {
            guard let data = try? Data(contentsOf: p, options: .alwaysMapped) else { return "unknown" }
            hash.update(data: data)
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// A rename: moves the profile's app to its new name and writes that name inside it (re-signed and registered
    /// again), instead of building a new one. False when it couldn't (then sync installs a fresh copy).
    static func move(_ from: URL, to: URL, for e: AccountEntry) -> Bool {
        guard let lock = try? lockBundles() else { return false }
        defer { lock.release() }
        return moveLocked(from, to: to, for: e)
    }

    private static func moveLocked(_ from: URL, to: URL, for e: AccountEntry) -> Bool {
        let fm = FileManager.default
        // Only an app that still is what cl_audit made: a new signature and fingerprint would pass a changed one off as cl_audit's
        guard isAsMade(from, id: e.id) else { return false }
        if let kind = fileKind(to) {
            // something already at the new name: only a copy of this same profile, or a broken one, may be replaced; never a link
            guard kind == S_IFDIR, info(to).map({ $0["UsageAccountID"] as? String == e.id }) ?? true else { return false }
            try? fm.removeItem(at: to)
        }
        guard (try? fm.moveItem(at: from, to: to)) != nil else { return false }
        run(AccountRemoval.lsregister, ["-u", from.path])
        let plistURL = to.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSMutableDictionary(contentsOf: plistURL) else { return false }
        let name = to.deletingPathExtension().lastPathComponent
        plist["CFBundleName"] = name
        plist["CFBundleDisplayName"] = name
        guard (try? plist.write(to: plistURL)) != nil,
              run("/usr/bin/codesign", ["--force", "--sign", "-", to.path]) == 0 else { return false }
        do { try store(IconHostIntegrity.fingerprint(of: to, executableName: iconProgram), for: e.id) }
        catch {
            dockLog.error("\(e.id, privacy: .public): renamed, but its fingerprint wasn't kept: \(PlainWords.why(error), privacy: .public)")
            return false
        }
        forgetOldIcon(to)
        return true
    }

    /// What is at `url` itself, a link not followed; nil: nothing is.
    private static func fileKind(_ url: URL) -> mode_t? {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0 ? st.st_mode & S_IFMT : nil
    }

    static func isLink(_ url: URL) -> Bool { fileKind(url) == S_IFLNK }

    /// Nothing at all is at `url`, not even a link that leads nowhere. What can't be looked at counts as something.
    static func isAbsent(_ url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    /// Whether the profile's name can be an app's: one name in a folder, as AccountEntry.problem asks of it. The profiles file can be edited
    /// by hand. (By its bytes: as characters, a "/" with a combining mark after it is no "/".)
    private static func hasPlainName(_ e: AccountEntry) -> Bool { !e.name.utf8.contains { $0 == UInt8(ascii: "/") || $0 == 0 } }

    /// What a Dock icon app's Info.plist keeps of cl_audit's: not its address (cl-audit://, which the Capacity widget's click uses: a copy that
    /// claimed it too could be the app macOS opens the address with), nor what only cl_audit asks macOS for.
    static func stripAppOnlyKeys(_ plist: NSMutableDictionary) {
        plist.removeObject(forKey: "CFBundleURLTypes")
        plist.removeObject(forKey: "NSAppleEventsUsageDescription")
    }

    /// A new Dock icon app is made beside its place under a name that starts with this. It ends in no ".app", so neither macOS nor
    /// `installed()` takes a half-made one for an app.
    static let stagingPrefix = ".cl_audit-staging-"

    /// A profile's Dock icon app, made here: the icon host as its one program, the Dock tile plug-in, its own icon and Info.plist. Nothing
    /// else of cl_audit's is in it. It is made and signed beside `dst` and takes its place in one step: on any error before that, what was
    /// at `dst` and its fingerprint are as they were.
    static func install(_ e: AccountEntry, at dst: URL, source: URL) throws {
        let lock = try lockBundles()
        defer { lock.release() }
        try installLocked(e, at: dst, source: source)
    }

    private static func installLocked(_ e: AccountEntry, at dst: URL, source: URL) throws {
        let fm = FileManager.default, folder = dst.deletingLastPathComponent()
        guard fingerprintURL(for: e.id) != nil, hasPlainName(e) else { throw CocoaError(.fileWriteInvalidFileName) }
        guard let plist = NSMutableDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")) else { throw CocoaError(.fileReadCorruptFile) }
        guard fm.fileExists(atPath: iconHost(in: source).path) else { throw CocoaError(.fileNoSuchFile) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // (what a process that was stopped half-way left: only the lock's holder makes one, so none of these is in use)
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(stagingPrefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        let staged = folder.appendingPathComponent(stagingPrefix + UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        let contents = staged.appendingPathComponent("Contents")
        for f in ["MacOS", "Resources"] { try fm.createDirectory(at: contents.appendingPathComponent(f), withIntermediateDirectories: true) }
        try fm.copyItem(at: iconHost(in: source), to: contents.appendingPathComponent("MacOS/\(iconProgram)"))
        let tile = installTile(e, at: staged, source: source)
        // A downloaded cl_audit carries macOS's download mark, and the copy would too: every Dock icon app
        // would then ask to be allowed in Privacy & Security. The copy is made here, so it isn't a download.
        run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])

        let plistURL = contents.appendingPathComponent("Info.plist")
        let name = dst.deletingPathExtension().lastPathComponent
        plist["CFBundleExecutable"] = iconProgram
        plist["CFBundleIdentifier"] = bundleID(e)
        plist["CFBundleName"] = name
        plist["CFBundleDisplayName"] = name
        plist["UsageAccountID"] = e.id
        plist["UsageLabel"] = e.label
        plist["UsageColor"] = e.color.rawValue
        plist["UsageFrame"] = e.frame?.rawValue ?? "none"
        plist["UsageStyle"] = e.style.rawValue
        plist["UsageBuild"] = iconStamp(source)
        plist["NSDockTilePlugIn"] = tile ? DockTile.bundleName : nil
        stripAppOnlyKeys(plist)
        try plist.write(to: plistURL)

        let tmp = fm.temporaryDirectory.appendingPathComponent("usage-n-uf-\(e.id).iconset")
        try? fm.removeItem(at: tmp)
        Painter.writeIconset(label: e.label, style: e.style, tint: e.color, frame: e.frame, to: tmp)
        run("/usr/bin/iconutil", ["-c", "icns", "-o", contents.appendingPathComponent("Resources/AppIcon.icns").path, tmp.path])
        try? fm.removeItem(at: tmp)

        // The app is made here, so it is signed here (ad hoc, like the build), with no entitlement.
        if run("/usr/bin/codesign", ["--force", "--sign", "-", staged.path]) != 0 { throw CocoaError(.fileWriteUnknown) }
        let fingerprint = try IconHostIntegrity.fingerprint(of: staged, executableName: iconProgram)
        try AtomicBundleSwap.replace(destination: dst, withStaged: staged, lockURL: swapLockURL, executableName: iconProgram, expected: fingerprint)
        // (not kept: the new app is in place all the same, and the next sync makes it again)
        let kept = Result { try store(fingerprint, for: e.id) }
        forgetOldIcon(dst)
        try kept.get()
    }

    /// The Dock tile plug-in (DockTile/) from `source` into the copy's PlugIns, its Info.plist naming the copy's profile,
    /// build and class (DockTile.className), signed before the copy is. False when `source` has none (an older build) or
    /// it couldn't be placed: the copy then names no plug-in and draws its tile only while it runs.
    static func installTile(_ e: AccountEntry, at dst: URL, source: URL) -> Bool {
        let fm = FileManager.default
        let from = source.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)")
        guard fm.fileExists(atPath: from.path) else { return false }
        let plugIns = dst.appendingPathComponent("Contents/PlugIns"), to = plugIns.appendingPathComponent(DockTile.bundleName)
        let build = iconStamp(source)
        do {
            try fm.createDirectory(at: plugIns, withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: to)
            let url = to.appendingPathComponent("Contents/Info.plist")
            guard let p = NSMutableDictionary(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
            p["CFBundleIdentifier"] = bundleID(e) + ".docktile"
            p["UsageAccountID"] = e.id
            p["UsageBuild"] = build
            p["NSPrincipalClass"] = DockTile.className(e.id, build: build)
            try p.write(to: url)
            guard run("/usr/bin/codesign", ["--force", "--sign", "-", to.path]) == 0 else { throw CocoaError(.fileWriteUnknown) }
            return true
        } catch {
            try? fm.removeItem(at: plugIns)
            return false
        }
    }

    /// macOS keeps showing an app's old icon after the file changed: a new date on the bundle and registering it
    /// again with Launch Services make Cmd-Tab and Finder read the new icon file. The Dock needs `refreshDock`.
    static func forgetOldIcon(_ app: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
        run(AccountRemoval.lsregister, ["-f", app.path])
    }

    // MARK: Redrawing the icon file when a profile's look changes

    /// The Dock keeps the picture of a pinned tile with its Dock entry, even through restarts: re-registering, a new
    /// date, a renamed icon file, starting the app or restarting the Dock don't reach it. So once a pinned copy's
    /// style, colour or frame changed, its Dock entry is renewed in place and the Dock restarted (once for all of
    /// them), as for Show in the Dock. A copy only reinstalled for a new build keeps its look and leaves the Dock alone.
    static func refreshDock(_ restyled: [URL]) {
        guard !restyled.isEmpty else { return }
        DockManager.reconcilePins(Store.load(), renew: restyled)
    }

    /// Above zero while `sync` or `refreshLooks` runs (both wait on the run loop while an app quits, so a timer could
    /// otherwise start one inside the other).
    private static var busy = 0
    private static var lookWork: DispatchWorkItem?

    /// Called by cl_audit whenever the profiles were saved (Settings, or a Dock icon's own menu): a moment after the
    /// last change, redraws the icon file of each profile whose style, colour or frame changed. Waiting lets a run
    /// of clicks through the styles end in one reinstall, not one per click.
    static func lookMayHaveChanged(after delay: TimeInterval = 2.5) {
        lookWork?.cancel()
        let w = DispatchWorkItem {
            if busy > 0 { lookMayHaveChanged(after: 1); return }
            refreshLooks(Store.active())
        }
        lookWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// The installed copy shows a different style, colour or frame than its profile has now.
    static func lookDiffers(_ e: AccountEntry, at dst: URL) -> Bool {
        guard let i = info(dst), i["UsageAccountID"] as? String == e.id else { return false }
        return i["UsageStyle"] as? String != e.style.rawValue
            || i["UsageColor"] as? String != e.color.rawValue
            || i["UsageFrame"] as? String != (e.frame?.rawValue ?? "none")
    }

    /// Reinstalls the stopped copies whose look changed, so the picture shown while the app isn't running matches
    /// the live tile. A running copy draws its own tile, so it's left alone until it quits (cl_audit calls this again
    /// then): no restart of the app or the Dock while you try styles. Renames, new and removed profiles are left
    /// to `sync`.
    @discardableResult
    static func refreshLooks(_ accounts: [AccountEntry], source: URL = Bundle.main.bundleURL) -> [String] {
        // (nothing to redraw, no lock: it would make the data folder again after an uninstall)
        guard accounts.contains(where: { lookDiffers($0, at: appURL($0)) && !isRunning($0) }) else { return [] }
        busy += 1
        defer { busy -= 1 }
        let lock: BundleSwapLock
        do { lock = try lockBundles(wait: busy > 1 ? 0 : nil) }
        catch { return ["couldn't redraw the Dock icon apps: \(PlainWords.why(error))"] }
        var restyled: [URL] = []
        let log = refreshLooksLocked(accounts, source: source, restyled: &restyled)
        lock.release()
        refreshDock(restyled)
        return log
    }

    private static func refreshLooksLocked(_ accounts: [AccountEntry], source: URL, restyled: inout [URL]) -> [String] {
        var log: [String] = []
        for e in accounts {
            let dst = appURL(e)
            guard lookDiffers(e, at: dst), !isRunning(e) else { continue }
            do { try installLocked(e, at: dst, source: source); log.append("redrew \(dst.deletingPathExtension().lastPathComponent)") }
            catch { log.append("couldn't redraw \(e.name): \(PlainWords.why(error))"); continue }
            restyled.append(dst)
        }
        return log
    }

    /// A profile's Dock icon app while it runs, by its bundle id: the same before and after a rename.
    static func running(_ e: AccountEntry) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID(e))
    }

    /// The one that was clicked, for what comes forward in its place (Handover); nil: none runs.
    static func iconApp(_ e: AccountEntry) -> NSRunningApplication? { running(e).first { !$0.isTerminated } }

    /// The app at `url` while it runs: by its bundle id when it's a Dock icon app, else by its path.
    static func running(_ url: URL) -> [NSRunningApplication] {
        if let id = info(url)?["CFBundleIdentifier"] as? String, id.hasPrefix(managerID + ".") {
            return NSRunningApplication.runningApplications(withBundleIdentifier: id)
        }
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    static func isRunning(_ e: AccountEntry) -> Bool { !running(e).isEmpty }
    static func isRunning(_ url: URL) -> Bool { !running(url).isEmpty }

    static func stop(_ url: URL) {
        let apps = running(url)
        guard !apps.isEmpty else { return }
        // (off the main thread the run loop has nothing to wait for and returns at once: the wait would spin)
        func pause(_ seconds: TimeInterval) {
            if Thread.isMainThread { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) } else { Thread.sleep(forTimeInterval: seconds) }
        }
        if let id = info(url)?["UsageAccountID"] as? String {
            DistributedNotificationCenter.default().postNotificationName(quietQuitNote, object: id, userInfo: nil, deliverImmediately: true)
            pause(0.3)
        }
        apps.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(3)
        while apps.contains(where: { !$0.isTerminated }) && Date() < deadline { pause(0.1) }
        apps.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
    }

    /// Posted after cl_audit installed, renamed or removed Dock icon apps.
    static let appsChangedNote = AppPlaces.appsChanged
    static let iconQuitNote = DockTile.iconQuitNote
    static let quietQuitNote = DockTile.quietQuitNote
    /// Asks the agent to fetch every profile's numbers now, or one's (its id as the object).
    static let refreshAllNote = AppPlaces.refreshAll

    // Opening cl_audit itself, from any of its programs (ManagerOpen.swift).
    static let openSettingsNote = ManagerOpen.settingsNote
    static let sectionKey = ManagerOpen.sectionKey
    static let openDashboardNote = ManagerOpen.dashboardNote
    static let authReturnNote = ManagerOpen.authReturnNote
    static let openSwitchNote = ManagerOpen.switchNote
    static func settingsArguments(account: String?, section: String?) -> [String] { ManagerOpen.settingsArguments(account: account, section: section) }
    static func openDashboard() { ManagerOpen.dashboard() }
    static func openSettings(account: String? = nil, section: String? = nil) { ManagerOpen.settings(account: account, section: section) }
    /// Open Settings where a link points (SettingsLink): the profile's page, at its section.
    static func openSettings(_ link: SettingsLink) { openSettings(account: link.profile, section: link.section) }

    /// A check's stand-in for the open (so a check never starts or notifies the real app).
    nonisolated(unsafe) static var authReturnSeam: ((String) -> Void)?

    /// Opens cl_audit on the place a pending sign-in of this profile left (a cl_audit that isn't running starts and finds the
    /// pending return itself: AuthReturn.Event.launch).
    static func openAuthReturn(profile: String, inPlaceOf front: NSRunningApplication? = nil) {
        if let seam = authReturnSeam { seam(profile); return }
        ManagerOpen.open(authReturnNote, object: profile, inPlaceOf: front)
    }

    /// Open cl_audit on the Switch page for `key` ("<profile>~<standby account>"): from the menu bar icon's menu, or the alert's
    /// Switch button.
    static func openSwitch(_ key: String, inPlaceOf front: NSRunningApplication? = nil) {
        ManagerOpen.open(openSwitchNote, object: key, arguments: ["--switch=\(key)"], inPlaceOf: front)
    }

    /// Runs a tool and waits for it (Runs' Runner, in cl_audit's own working folder and environment, its output dropped);
    /// with `timeout`, it is asked to end after that many seconds (SIGTERM, never killed: given 0.2 s, then left to end by
    /// itself) and -1 comes back. -1 also when it couldn't start.
    @discardableResult
    static func run(_ tool: String, _ args: [String], timeout: TimeInterval? = nil) -> Int32 {
        Runs.Runner.run(Runs.Program(tool, args, folder: .inherited, timeout: timeout ?? .infinity, grace: 0.2, killAfterGrace: false))?.status ?? -1
    }
}
