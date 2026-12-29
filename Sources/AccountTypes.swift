// AccountTypes: a profile as the profiles file has it (AccountEntry), the choices it is made of, and the file itself (ConfigFile). Values
// only: reading and saving the file is Store's (Config.swift), so whatever asks only what a profile is reaches none of that.

import AppKit
import audit_ui
import os
import ProfileCore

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
        !standardTaken && FolderKey.canonical(configDir) == FolderKey.canonical("~/.claude") ? .standard : .separate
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

/// Changes the profile a page is of, from how it is now (never from an older copy of it).
typealias EntryEdit = (_ change: (inout AccountEntry) -> Void) -> Void

struct AccountEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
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
    /// The symbol picked for this profile's badge (Settings ▸ the profile ▸ Profile ▸ Badge icon); nil: Auto. Only a curated one is
    /// kept (BadgeSymbolAllowlist): anything else is nil.
    var badgeSymbol: String? { get { badgeChoice } set { badgeChoice = BadgeSymbolAllowlist.validated(newValue) } }
    /// `badgeSymbol` as the file has it: written only while one is picked, as `enabledChoice`.
    private var badgeChoice: String? = nil

    init(id: String, name: String, label: String, configDir: String) {
        self.id = id; self.name = name; self.label = label; self.configDir = configDir
    }

    enum CodingKeys: String, CodingKey {
        case id, name, label, configDir, desktop, desktopDataDir, style, pollMinutes, notify, notifyPercent, notifyBack, autoRenew, color, frame, accent, dockOpensClaude, peekSeconds, longPressDetails, panelDesign, timeGone, windowDot, iconHidden, dockRuns, seat, claudeWindow, showFable, menuBar, menuBarLook, standby, leftoverFolders, accountNote, forgotten, waiting
        case enabledChoice = "enabled"
        case badgeChoice = "badgeSymbol"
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
        badgeSymbol = (try? c.decodeIfPresent(String.self, forKey: .badgeChoice)) ?? nil     // (a symbol this version doesn't know: Auto)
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
struct ConfigFile: Codable, Sendable {
    var accounts: [AccountEntry]
    /// An entry that can't be read, and its place in the file's list.
    struct Unread: Equatable, Sendable {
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

struct FolderChoice: Hashable, Sendable {
    var path: String       // as stored, with ~
    var detail: String?    // e.g. the account e-mail
    @preconcurrency @MainActor var title: String { detail.map { "\(path)  ·  \(AddressSettings.words($0))" } ?? path }
}
