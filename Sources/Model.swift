// Model: which account an icon shows, how its Claude Code login is found, and the usage numbers.
//
// Numbers come from Anthropic's usage endpoint, called with the account's existing Claude Code
// login, read-only from the Keychain. The login is never refreshed, written, logged or sent
// anywhere else. If the login is expired the icon greys out until Claude Code renews it.
// The status line file (<config dir>/usage.json) is used as a fallback when the call fails, only while it is fresh.

import AppKit
import audit_ui
import ClaudeAuth
import CryptoKit
import ProfileCore
import Security
import ServiceManagement
import UserNotifications

// (Paths as they are spelled and compared: FolderKey.swift. What went wrong, in words: PlainWords.swift)

// MARK: - Account

// (Seat and its one comparison are ProfileCore's: Core/Identity.swift)

extension SignedInAccount {
    /// A seat as ClaudeAuth names an account (from a record: guessed). Its ids and address only.
    init(_ s: Seat) { self.init(accountID: s.account, email: s.email, organizationID: s.organization, origin: .record) }
}

struct Account {
    let label: String
    let name: String
    let configDir: String          // expanded
    let isDefaultDir: Bool         // plain ~/.claude, used without CLAUDE_CONFIG_DIR
    let claudeUserDataDir: String? // separate desktop window's data folder (expanded); nil = standard window
    let hasWindow: Bool            // the profile has a Claude window (off: nothing opens one)

    /// The profile's label as its icons show it: its own, else its name's first six letters. Reads nothing (the Dock tile
    /// plug-in draws with it; `init` looks at the folder too).
    static func label(_ e: AccountEntry) -> String { PluginProfile.shortLabel(name: e.name, label: e.label) }   // (the plug-in's rule too)

    init(_ e: AccountEntry) {
        label = Self.label(e)
        name = e.name
        configDir = expand(e.configDir.isEmpty ? "~/.claude" : e.configDir)
        isDefaultDir = Self.isDefault(configDir: configDir)
        claudeUserDataDir = e.desktop == .separate && !e.desktopDataDir.isEmpty ? expand(e.desktopDataDir) : nil
        hasWindow = e.claudeWindow
    }

    /// The folder is Claude Code's default one (~/.claude, however it is spelled: a trailing slash, a link): used with
    /// CLAUDE_CONFIG_DIR unset. Claude Code takes the variable's being set at all for a custom folder, even when it
    /// names ~/.claude: its record then moves into the folder and its Keychain item gets a hash suffix.
    static func isDefault(configDir: String) -> Bool {
        FolderKey.canonical(configDir) == FolderKey.canonical("~/.claude")
    }

    /// The folder as ClaudeAuth (Auth/) knows it: the one place its sign-in is named and read.
    var authFolder: AuthFolder { AuthFolder(path: configDir, isDefault: isDefaultDir) }

    /// The one folder reader of Claude Code's account (ClaudeAuth's FolderRecordReader), one for the whole app: the account a
    /// folder's .claude.json names (a guess), signed in by an account id or an address (the kit's rule, A1). It parses through
    /// ClaudeFiles' own bounded, cached reader (never a FIFO, through a link named by the path) and only after a write; its
    /// `generation` counts each time the record names someone else (another account or seat, a sign-in, a sign-out).
    static let records = FolderRecordReader(parse: { ClaudeFiles.oauthBlock(at: $0) }, stamp: { Account.recordStamp($0) })

    /// The folder's record now, through the one folder reader: Claude Code's account as the file names it (guessed; the kit's
    /// FolderSignIn.answer puts a verified word over it) and the reader's generation.
    static func codeRecord(configDir: String) -> FolderRecordReader.Look { records.look(path: claudeJSON(configDir: configDir)) }

    /// A record's stamp for the one folder reader: through a link named by the path itself (~/.claude.json may be one, and the
    /// file behind it is what changes), with the status-change time in its date, so an edit in place that keeps the size and
    /// puts the date back still moves it (as ClaudeFiles' own cache key does).
    static func recordStamp(_ path: String) -> RecordStamp {
        var st = stat()
        guard stat(path, &st) == 0 else { return .none }
        func seconds(_ t: timespec) -> TimeInterval { TimeInterval(t.tv_sec) + TimeInterval(t.tv_nsec) / 1e9 }
        return RecordStamp(modified: Date(timeIntervalSince1970: max(seconds(st.st_mtimespec), seconds(st.st_ctimespec))),
                           size: UInt64(st.st_size), file: UInt64(st.st_ino))
    }

    /// Claude Code names the Keychain item after the config folder: the plain name for the
    /// default folder, otherwise the name plus the first 8 hex chars of SHA-256 of the path (AuthFolder.keychainItems).
    var keychainServices: [String] { authFolder.keychainItems }

    /// The account Claude Code says this folder is logged in to (oauthAccount in its .claude.json).
    /// The default folder keeps that file in the home folder, not inside ~/.claude.
    func expectedEmail() -> String? { Self.expectedEmail(configDir: configDir) }

    /// The file where Claude Code records which account a folder is signed in to: the default folder keeps it in the
    /// home folder (~/.claude.json), any other inside the folder.
    static func claudeJSON(configDir: String) -> String {
        let dir = expand(configDir)
        return ClaudeFiles.recordPath(folder: dir, isDefault: isDefault(configDir: dir))
    }

    /// The seat Claude Code says the folder is signed in to now (its .claude.json), or nil when it isn't.
    static func signedInSeat(configDir: String) -> Seat? { record(configDir: configDir)?.seat }

    /// The folder's record (ClaudeFiles: bounded, never blocking, parsed again only when the file changed).
    static func record(configDir: String) -> ClaudeFiles.Record? { ClaudeFiles.record(at: claudeJSON(configDir: configDir)) }

    /// The folder's .claude.json is too large to read (ClaudeFiles.recordMax): its account isn't known, which the screens
    /// say as such, never as "signed out".
    static func recordTooLarge(configDir: String) -> Bool { ClaudeFiles.tooLarge(claudeJSON(configDir: configDir)) }

    static func expectedEmail(configDir: String) -> String? { record(configDir: configDir)?.emailAddress }

    /// Claude's own name for the folder's plan ("Ultra"), as Claude Code recorded it (oauthAccount.planDisplayName in
    /// .claude.json), or nil. The sign-in's subscriptionType can be coarser: an Ultra account's says "max".
    static func planName(configDir: String) -> String? { record(configDir: configDir)?.plan }

    /// The plan as words: Claude's own name as it is ("Ultra"), the sign-in's lower-case one capitalised ("Max").
    static func planWords(_ plan: String) -> String { plan == plan.lowercased() ? plan.capitalized : plan }

    /// The claude.ai account id Claude Code recorded for the folder (to compare with the desktop app's).
    static func expectedAccountUuid(configDir: String) -> String? { record(configDir: configDir)?.accountUuid }

    static func sha8(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(8).description
    }
}

// MARK: - Usage data

// (Usage, Freshness, ScopedLimit, AtLimit and Credits are ProfileCore's: Core/Limits.swift)

extension Usage {
    /// The numbers a saved record carries (the agent's status/<id>.json), for the screens that draw a Usage: nil when it
    /// has none. The record is the one answer: the menu bar and the Dock icon take their numbers from it.
    static func of(_ s: StatusRecord?) -> Usage? {
        guard let s, let at = s.updatedAt, s.fiveHour != nil || s.weekly != nil else { return nil }
        return Usage(fiveHour: s.fiveHour, fiveHourResets: s.fiveHourResets, weekly: s.weekly, weeklyResets: s.weeklyResets,
                     fetchedAt: at, source: s.source ?? "Anthropic", scoped: s.scoped ?? [], credits: s.credits,
                     noFiveHour: s.noFiveHour == true)
    }
}

extension ScopedLimit {
    /// Its row in the panels.
    var limit: Limit {
        Limit(id: key, title: "\(name) · week", name: name, p: percent, resets: resets, window: 7 * 86400)
    }
}

// (FetchState's cases are in Sources/Reading.swift. Its words are here.)
extension FetchState {
    /// Said when a refused read is the problem (the Settings row, the menus, the saved status).
    static let deniedWords = "Signed in, but cl_audit can't read this sign-in yet: allow cl_audit Agent when macOS asks (Always Allow), then Refresh now."
    /// Said when the Keychain item is there but isn't a sign-in in the form cl_audit knows.
    static let unreadableWords = "Signed in, but the sign-in isn't in a form cl_audit knows: Refresh now, or sign in again from Terminal."

    var menuText: String? {
        switch self {
        case .idle, .ok, .noPlan: return nil        // (no plan: its words are the surfaces' own, NoPlanWords)
        case .noLogin: return "No Terminal sign-in for this profile"
        case .expired: return "Sign-in expired: Sign in…, or use Claude Code once to renew it"
        case .denied: return Self.deniedWords
        case .unreadable: return Self.unreadableWords
        case .rateLimited: return "Usage service busy, retrying later"
        case .failed(let why): return "Couldn't update: \(why)"
        }
    }
}

// (Reading a profile's sign-in is Sources/Keychain.swift's. The usage and profile replies are read by the agent-usage library, through
// Sources/UsageReplies.swift, where the status line file is read too.)

extension Process {
    /// Waits for the process to end without running the run loop. `waitUntilExit` runs it, and on the main
    /// thread that can redraw a SwiftUI window in the middle of an update, which crashes.
    func waitQuietly() { while isRunning { usleep(5_000) } }
}
