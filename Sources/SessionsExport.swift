// SessionsExport: a profile's sessions as one file, for another Mac or for keeping (Settings ▸ a profile ▸ Sessions ▸
// Export…; the page is ExportPage.swift). The file holds the backup format (SessionsBackup.swift) of each profile exported,
// made from a fresh backup or a chosen one, so Import (SessionsImport.swift) restores it by the same rules as Restore.
//
//   <folder named for the export>/
//     export.json                      what it is: format, version, when, the profiles in it, the size
//     profiles/p1/backup.json          a backup's manifest, ids replaced by fingerprints, no absolute path
//     profiles/p1/window/<fp>/<fp>/…   the Code-tab entries and scheduled tasks
//     profiles/p1/sidebar/…            the sidebar records (epitaxyPrefs, its sections and groups only: SessionsBackup.sidebarAllowlist)
//     profiles/p1/config/…             the window's claude_desktop_config.json, its MCP servers only (SessionsBackup.configAllowlist): the encrypted image only
//     profiles/p1/records/profile.json the profile's name and fingerprints
//     profiles/p1/transcripts/…        Claude Code's transcripts
//     profiles/p1/setup/…              Claude Code's setup, and the scheduled tasks' prompts (with their tasks)
//
// What is never in it: a sign-in (nothing a backup excludes: .claude.json, credentials, Keychain, OAuth, auth.json), the
// MCP settings or settings.json in a zip, a switch's receipt, or an address or an id of any account cl_audit knows. Those appear as a
// fingerprint: "fp-" and 8 hex characters of an HMAC under a key made for the export alone. Every file of the profile's
// structure is checked at the end for the known ids and addresses (every profile's accounts, the window's account and
// organisation folders); a hit stops the export. Any other id and any other address is content (a stranger's address in a
// title) and passes, as it does in a transcript, which is the user's own words and is copied as it is. A zip also leaves
// out each Code-tab entry's remoteMcpServersConfig and sessionSettings (connection settings and environment values the key
// scan can't recognise); the encrypted disk image keeps them.
//
// A move to another Mac (Job.move, format 4) is the one exception: it keeps the real account and organisation ids and the addresses
// (window/<account>/<organisation>/…, the records, cl_audit.json with the profiles), because the Claude window keys its Code-tab list
// and scheduled tasks by account folder, and the new Mac must put them back where the window looks after the sign-in. That is safe
// only in the encrypted disk image, so a move is refused as a zip here in the engine, and its leak check looks only for private keys.
// cl_audit.json (cl_audit's own profiles and settings, SessionsMove.swift) is carried only in an encrypted image as well.
//
// Transcripts are scanned for keys (GitHub tokens, AWS access keys, private keys, Anthropic and OpenAI API keys, Slack,
// Google, Stripe and npm tokens): a session whose files hold one is left out, or, if the user says so, kept in an
// encrypted disk image. A transcript a running Claude Code session holds, or that doesn't end on a full line, is copied
// up to its last full line. The file is made with macOS's own ditto (a zip) or hdiutil (AES-256, the password passed on
// stdin, never in an argument, never stored or logged).
//
// A session travels whole: its transcript and its own folder (<id>/: subagents, tool results, and Claude Code's archive record
// archived.json, so an archived session stays archived on the new Mac). A project's connector-downloads/ (what its connectors
// fetched; Claude Code ages it out like the transcripts) travels too, as the project's own files, each scanned for keys alone.

import audit_ui
import ClaudeAuth
import CryptoKit
import Foundation
import ProfileCore
import Runs

struct ArchiveError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

// MARK: - fingerprints

/// An id or an address as the export writes it: `fp-` and 8 hex characters of an HMAC-SHA256 under a key that is random for
/// each export and never written anywhere. So the same account is the same fingerprint everywhere in one file, and nobody can
/// confirm a guessed address or id by hashing it (an unkeyed SHA-256 of an address would be that guess's check).
struct Fingerprint {
    private let key = SymmetricKey(size: .bits256)

    func of(_ id: String) -> String {
        "fp-" + HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: key).prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    static func isValid(_ s: String) -> Bool {
        s.utf8.count == 11 && s.hasPrefix("fp-") && s.dropFirst(3).allSatisfy { "0123456789abcdef".contains($0) }
    }
}

/// Tells this Mac from another in an export: a random id made the first time and kept with cl_audit's preferences, not
/// derived from the Mac's name or anything else of it.
enum InstallID {
    static let key = "installID"
    static var current: String {
        if let s = BackupPrefs.store.string(forKey: key), s.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil { return s }
        let s = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        BackupPrefs.store.set(s, forKey: key)
        return s
    }
}

// MARK: - running macOS's own tools

enum Tool {
    struct Output {
        var status: Int32
        var out: String
        var err: String
        var cancelled: Bool
    }

    /// The tools running now (ditto, hdiutil): cl_audit quitting stops them (SIGTERM) so none goes on writing without it.
    private static let runningLock = NSLock()
    nonisolated(unsafe) private static var running = Set<pid_t>()

    static func killAll() {
        runningLock.lock(); let pids = running; runningLock.unlock()
        for p in pids { kill(p, SIGTERM) }
    }

    /// Runs a tool with a plain environment. `stdin` is written and closed (a password goes this way, never as an
    /// argument). `poll` is asked every 0.2 s and returns true to stop the tool; so does `cancel`. What the tool printed
    /// is capped, and `secret` is taken out of it before it is returned. nil: it couldn't start.
    static func run(_ exe: String, _ args: [String], stdin: Data? = nil, secret: String? = nil, extraEnv: [String: String] = [:],
                    cancel: () -> Bool = { false }, poll: () -> Bool = { false }) -> Output? {
        var env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        if let t = ProcessInfo.processInfo.environment["TMPDIR"] { env["TMPDIR"] = t }
        if let h = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] { env["CFFIXED_USER_HOME"] = h }
        env["HOME"] = NSHomeDirectory()
        for (k, v) in extraEnv { env[k] = v }
        // Runs' Runner: no time limit (an archive takes as long as it takes), stopped only when asked (SIGTERM, then waited
        // for: never killed mid-write), both its outputs kept (1 MB each) and read to their ends; while it runs it is in
        // `running`, for killAll
        var pid: pid_t = 0
        defer { if pid != 0 { runningLock.lock(); running.remove(pid); runningLock.unlock() } }
        guard let r = Runs.Runner.run(Runs.Program(exe, args, environment: env, folder: .inherited, input: stdin, timeout: .infinity,
                                                   grace: .infinity, keepOutput: true, keepErrors: true, drain: .infinity),
                                      poll: { cancel() || poll() },
                                      started: { p in pid = p; runningLock.lock(); running.insert(p); runningLock.unlock() }) else { return nil }
        func text(_ d: Data) -> String {
            var s = String(decoding: d, as: UTF8.self)
            if let secret, !secret.isEmpty { s = s.replacingOccurrences(of: secret, with: "…") }
            return s
        }
        return Output(status: r.status, out: text(r.output), err: text(r.errors), cancelled: r.stopped)
    }
}

// (the keys and tokens an export looks for: SecretScan.swift, the engines' one secret scan)

// MARK: - the format

struct ExportManifest: Codable, Equatable {
    static let format = "cl_audit-export"
    struct Part: Codable, Equatable {
        var dir: String                     // "p1": the folder under profiles/
        var name: String                    // the profile's name
        var profile: String                 // its id
        var sessions: Int                   // transcripts
        var entries: Int                    // the window's Code-tab entries
        var tasks: Int
        var bytes: Int64
    }
    var format: String = ExportManifest.format
    var version = SessionsBackup.formatVersion          // 2: setup items (Claude Code's CLAUDE.md, skills …); version 1 files have none
    var created: Date
    var app: String                         // cl_audit's version
    var machine: String                     // InstallID: a random id of this cl_audit install (another Mac or this one, nothing else)
    var container: String                   // "zip" or "image"
    var keys: String                        // "left out" or "kept"
    var keysLeftOut: Int
    var keysKept: Int
    var parts: [Part]
    var bytes: Int64
    /// A move to another Mac (format 4): the parts keep the real account and organisation ids and the addresses, never fingerprints, so
    /// an import puts each entry and task back in its own account's folder. Only ever an encrypted disk image. nil: not a move.
    var move: Bool? = nil
    /// cl_audit's own profiles and settings (SessionsMove.swift, format 4): one file beside export.json, in an encrypted image only.
    var profiles: AppFile? = nil
    /// A move's code checklist (CodeChecklist.swift, format 5): each project's clone source, branch and what wasn't pushed or committed,
    /// code.json beside export.json, in a move's encrypted image only.
    var checklist: AppFile? = nil
    /// A move's side files (SessionsSide.swift, format 6): side.json beside export.json and the files under side/<part>/, in a move's
    /// encrypted image only.
    var side: AppFile? = nil
    /// The side files' bytes in all (side.json's own aside): what an import may unpack for them, beside the parts' bytes.
    var sideBytes: Int64? = nil

    struct AppFile: Codable, Equatable {
        var path: String                    // "cl_audit.json"
        var bytes: Int64
        var sha: String                     // SHA-256, hex
    }
}

// MARK: - preferences (the last export, the last folder)

enum ExportPrefs {
    static func last(profile: String) -> (date: Date, bytes: Int64)? {
        guard let s = BackupPrefs.store.string(forKey: "exportLast.\(profile)") else { return nil }
        let p = s.split(separator: "|")
        guard p.count == 2, let t = Double(p[0]), let b = Int64(p[1]) else { return nil }
        return (Date(timeIntervalSince1970: t), b)
    }

    static func remember(profile: String, date: Date, bytes: Int64) {
        BackupPrefs.store.set("\(Int(date.timeIntervalSince1970))|\(bytes)", forKey: "exportLast.\(profile)")
    }

    static var folder: String? {
        get { BackupPrefs.store.string(forKey: "exportFolder") }
        set { BackupPrefs.store.set(newValue, forKey: "exportFolder") }
    }

    /// "Never exported. A file for another Mac or for keeping." / "Last exported 5 Nov · 5.5 GB"
    static func words(profile: String, now: Date = Date()) -> String {
        guard let l = last(profile: profile) else { return "Never exported. A file for another Mac or for keeping." }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.component(.year, from: l.date) == Calendar.current.component(.year, from: now) ? "d MMM" : "d MMM yyyy"
        return "Last exported " + SessionsBackup.tight(f.string(from: l.date)) + " · " + SessionsBackup.sizeWords(l.bytes)
    }
}

// MARK: - the identities an export must not carry

/// Every account id, organisation id and address cl_audit knows on this Mac (all profiles', not only the ones exported):
/// the only things the leak check refuses. Anything else in an entry (other ids, a stranger's address) is content, as it is
/// in a transcript. All lowercase.
struct Identities: Equatable {
    var ids = Set<String>()
    var emails = Set<String>()

    mutating func add(id: String?) {
        guard let s = id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), s.count >= 4 else { return }
        ids.insert(s)
    }
    mutating func add(email: String?) {
        guard let s = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), s.contains("@") else { return }
        emails.insert(s)
    }
    mutating func add(seat: Seat?) {
        guard let seat else { return }
        add(id: seat.account); add(id: seat.organization); add(email: seat.email); add(email: seat.was)
    }
    mutating func formUnion(_ o: Identities) {
        ids.formUnion(o.ids); emails.formUnion(o.emails)
        for p in o.unread where !unread.contains(p) { unread.append(p) }
    }

    /// The account and organisation folders a Claude window's Code tab has filed entries under: their names are ids.
    /// Every name there that is an id, whatever it is (a folder, a link, a file) and whatever is below it: this is the leak
    /// check, so it takes more than ClaudeFiles' lister does, never less.
    mutating func add(windowDir dataDir: String) {
        guard !dataDir.isEmpty else { return }
        let fm = FileManager.default
        let root = (expand(dataDir) as NSString).appendingPathComponent("claude-code-sessions")
        for a in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where ClaudeFiles.isUUID(a) {
            add(id: a)
            for o in (try? fm.contentsOfDirectory(atPath: (root as NSString).appendingPathComponent(a))) ?? [] where ClaudeFiles.isUUID(o) { add(id: o) }
        }
    }

    /// The records too large to read (over ClaudeFiles.recordMax): their ids aren't known, so an export refuses to run.
    var unread: [String] = []

    /// The account, organisation and address in one .claude.json (or a `.claude.json.backup*` of it): ids and an address only,
    /// never a token, and every record (not one per account, not only those with an address). One too large to read is
    /// noted (`unread`), never skipped.
    mutating func add(claudeJSON path: String) {
        if ClaudeFiles.tooLarge(path) { if !unread.contains(path) { unread.append(path) }; return }
        guard let r = ClaudeFiles.record(at: path) else { return }          // bounded, never blocking
        add(id: r.accountUuid); add(id: r.organizationUuid); add(email: r.emailAddress)
    }

    /// A Claude Code folder's .claude.json and the backups kept beside it (and, for the usual folder, in ~/.claude/backups).
    mutating func add(configDir dir: String) {
        guard !dir.isEmpty else { return }
        let json = Account.claudeJSON(configDir: dir)
        add(claudeJSON: json)
        let fm = FileManager.default
        for folder in [(json as NSString).deletingLastPathComponent, (NSHomeDirectory() as NSString).appendingPathComponent(".claude/backups")] {
            for n in ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted() where n.hasPrefix(".claude.json.backup") {
                add(claudeJSON: (folder as NSString).appendingPathComponent(n))
            }
        }
    }

    /// One profile: its seats (in use and standby), what Claude Code recorded in each of its folders' .claude.json and their
    /// backups, and its window's folder names.
    mutating func add(source s: SessionsBackup.Source) {
        if let e = s.entry {
            add(seat: e.seat)
            for q in e.standby { add(seat: q.seat); add(email: q.email) }
            // its folder, and those older versions made for its accounts (their records name its accounts too)
            for dir in [e.configDir] + e.leftoverFolders { add(configDir: dir) }
        }
        add(configDir: s.codeDir)
        add(windowDir: s.dataDir)
    }

    /// Every profile in cl_audit's list, and every record in the home folder with its backups: each ~/.claude* (a folder's
    /// .claude.json and the backups beside it, or the file itself: ~/.claude.old and ~/.claude_bak too, which New profile
    /// doesn't offer as folders) and claude-transplant's ~/.claude-switch records, as account discovery reads them
    /// (AccountSources.homeRecordFiles). Wider than New profile's folders (Detect.configFolders) on purpose: the scrubber
    /// must take more than any list shows, never less.
    static func of(accounts: [AccountEntry], home: String = NSHomeDirectory()) -> Identities {
        var k = Identities()
        for e in accounts { k.add(source: SessionsBackup.Source(e)) }
        for p in AccountSources.homeRecordFiles(home: home) {
            if (p as NSString).lastPathComponent == ".claude.json" { k.add(configDir: (p as NSString).deletingLastPathComponent) }
            else { k.add(claudeJSON: p) }
        }
        k.add(configDir: "~/.claude")
        return k
    }
}

/// An export's own scrubbing of the identities (case-insensitive, whole file, outside transcripts): each becomes its keyed
/// fingerprint. JSON is rewritten string by string on the decoded text, in keys and values (so an address written with
/// `@` or `\/` is found too) and nothing else in the file is touched; a file that isn't JSON is done as plain text.
struct Scrubber {
    private let ids: [String]
    private let emails: [String]
    private let fp: Fingerprint
    private let shortest: Int

    init(_ known: Identities, fp: Fingerprint) {
        ids = known.ids.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        emails = known.emails.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }      // longest first: "jbob@x" before "bob@x"
        self.fp = fp
        shortest = (ids + emails).map(\.utf8.count).min() ?? Int.max
    }

    /// A name that goes in a file or folder name or a manifest: also an address as `plainFileName` writes it ("bob-example.com").
    func name(_ s: String) -> String {
        var t = text(s)
        for e in emails {
            let plain = SessionsExport.plainFileName(e)
            if t.range(of: plain, options: Self.how) != nil { t = t.replacingOccurrences(of: plain, with: fp.of(e), options: Self.how) }
        }
        return t
    }

    /// Case-insensitive and LITERAL: compared by scalars, so a name followed by a combining mark or a joiner (bob@x.com + U+0301)
    /// is still found (a whole-character comparison would take the mark as part of the last character and miss it).
    static let how: String.CompareOptions = [.caseInsensitive, .literal]

    func text(_ s: String) -> String {
        guard s.utf8.count >= shortest else { return s }
        var t = s
        for id in ids where t.range(of: id, options: Self.how) != nil { t = t.replacingOccurrences(of: id, with: fp.of(id), options: Self.how) }
        for e in emails where t.range(of: e, options: Self.how) != nil { t = t.replacingOccurrences(of: e, with: fp.of(e), options: Self.how) }
        return t
    }

    func data(_ d: Data) -> Data {
        json(d) ?? Data(text(String(decoding: d, as: UTF8.self)).utf8)
    }

    /// nil: not JSON this can walk.
    private func json(_ d: Data) -> Data? {
        guard (try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])) != nil else { return nil }
        let b = [UInt8](d)
        var out = [UInt8]()
        out.reserveCapacity(b.count)
        var i = 0
        while i < b.count {
            guard b[i] == 0x22 else { out.append(b[i]); i += 1; continue }
            var j = i + 1, esc = false
            while j < b.count, b[j] != 0x22 { if b[j] == 0x5C { esc = true; j += 1 }; j += 1 }
            guard j < b.count else { return nil }
            let body = b[(i + 1)..<j]
            if !esc {
                let s = String(decoding: body, as: UTF8.self), t = text(s)
                out.append(0x22); out.append(contentsOf: t == s ? Array(body) : Array(t.utf8)); out.append(0x22)
            } else {
                var wrapped: [UInt8] = [0x5B]
                wrapped += b[i...j]
                wrapped.append(0x5D)
                guard let s = ((try? JSONSerialization.jsonObject(with: Data(wrapped))) as? [String])?.first else { return nil }
                let t = text(s)
                if t == s { out.append(contentsOf: b[i...j]) }
                else {
                    guard let e = try? JSONSerialization.data(withJSONObject: [t], options: [.withoutEscapingSlashes]) else { return nil }
                    out.append(contentsOf: e.dropFirst().dropLast())
                }
            }
            i = j + 1
        }
        return Data(out)
    }
}

/// The two fields of a Code-tab entry a zip leaves out: they can hold connection settings and environment values that
/// the key scan has no way to recognise. The encrypted disk image keeps them.
enum EntryConnections {
    static let fields: Set<String> = ["remoteMcpServersConfig", "sessionSettings"]

    /// `data`: the entry without the two fields, every other byte as it was. `held`: how many of the two held something
    /// (not null, {}, [], "" or false). nil: it can't be done safely (not a UTF-8 JSON object, or the result isn't JSON): a zip
    /// leaves such an entry out.
    static func without(_ d: Data) -> (data: Data, held: Int)? {
        let b = [UInt8](d)
        guard let members = top(b) else { return nil }
        if members.isEmpty { return (d, 0) }
        let drop = members.filter { fields.contains($0.key) }
        if drop.isEmpty { return (d, 0) }
        let held = drop.filter { m in
            let v = String(decoding: b[m.value..<m.end], as: UTF8.self).filter { !$0.isWhitespace }
            return !["null", "{}", "[]", "\"\"", "false"].contains(v)
        }.count
        let kept = members.filter { !fields.contains($0.key) }
        var out = Array(b[0..<members[0].start])
        let sep: [UInt8] = members.count >= 2 ? Array(b[members[0].end..<members[1].start]) : [0x2C]
        for (n, m) in kept.enumerated() { if n > 0 { out += sep }; out += b[m.start..<m.end] }
        out += b[members[members.count - 1].end...]
        let r = Data(out)
        guard (try? JSONSerialization.jsonObject(with: r)) is [String: Any] else { return nil }
        return (r, held)
    }

    /// The members of the top-level object: each one's key, where it starts, where its value starts and where it ends.
    static func top(_ b: [UInt8]) -> [(key: String, start: Int, value: Int, end: Int)]? {
        guard (try? JSONSerialization.jsonObject(with: Data(b))) is [String: Any] else { return nil }      // valid, so what follows can't run off the end
        var i = 0
        func ws() { while i < b.count, [0x20, 0x0A, 0x0D, 0x09].contains(b[i]) { i += 1 } }
        func string() -> Bool {
            var j = i + 1
            while j < b.count { if b[j] == 0x5C { j += 2; continue }; if b[j] == 0x22 { i = j + 1; return true }; j += 1 }
            return false
        }
        func value() -> Bool {
            guard i < b.count else { return false }
            if b[i] == 0x22 { return string() }
            if b[i] == 0x7B || b[i] == 0x5B {
                var depth = 0
                while i < b.count {
                    if b[i] == 0x22 { guard string() else { return false }; continue }
                    if b[i] == 0x7B || b[i] == 0x5B { depth += 1 }
                    if b[i] == 0x7D || b[i] == 0x5D { depth -= 1; if depth == 0 { i += 1; return true } }
                    i += 1
                }
                return false
            }
            while i < b.count, ![0x2C, 0x7D, 0x5D, 0x20, 0x0A, 0x0D, 0x09].contains(b[i]) { i += 1 }
            return true
        }
        var out: [(key: String, start: Int, value: Int, end: Int)] = []
        ws()
        guard i < b.count, b[i] == 0x7B else { return nil }        // (UTF-8 only: a UTF-16 file, or one with a byte-order mark, is not read)
        i += 1                                         // the {
        while true {
            ws()
            guard i < b.count else { return nil }
            if b[i] == 0x7D { break }
            if !out.isEmpty { guard b[i] == 0x2C else { return nil }; i += 1; ws() }
            let start = i
            guard i < b.count, b[i] == 0x22, string() else { return nil }
            var wrapped: [UInt8] = [0x5B]
            wrapped += b[start..<i]
            wrapped.append(0x5D)
            guard let key = ((try? JSONSerialization.jsonObject(with: Data(wrapped))) as? [String])?.first else { return nil }
            ws()
            guard i < b.count, b[i] == 0x3A else { return nil }
            i += 1; ws()
            let v = i
            guard value() else { return nil }
            out.append((key, start, v, i))
        }
        return out
    }
}

// MARK: - the engine

enum SessionsExport {
    enum Keys { case leaveOut, keep }

    /// Shortest password an encrypted export accepts. (Import stays open so older 8–11 character images still open.)
    static let minPasswordLength = 12

    // Two checks' seams. Only a test build (compiled with -D CL_AUDIT_TESTING) has them as variables; in the shipped app they
    // are constants (no hook, the system's hdiutil: the export password only ever goes to it).
    // `beforeSetupCopy`: called with each setup file's copy (in the backup the export is made from) just before it is copied
    // in, so a check can make one go missing there. `hdiutilPath`: the hdiutil an encrypted export runs, and the one
    // an import mounts it with (a stand-in that fails the first try).
    #if CL_AUDIT_TESTING
    nonisolated(unsafe) static var beforeSetupCopy: ((String) -> Void)? = nil
    nonisolated(unsafe) static var hdiutilPath = "/usr/bin/hdiutil"
    #else
    static let beforeSetupCopy: ((String) -> Void)? = nil
    static let hdiutilPath = "/usr/bin/hdiutil"
    #endif

    /// One profile to export: from where it is now (`source`), or from a backup of it.
    struct Part {
        var profile: String
        var name: String
        var source: SessionsBackup.Source?
        var backup: SessionsRestore.Backup?
        var emails: [String] = []           // addresses of its accounts: taken out of everything that is written
        var windowOpen = false              // its Claude window is open: the Code-tab list is left out of a fresh copy
        var windowClosed: () -> Bool = { true }
    }

    /// A session (a transcript with its folder) or a lone file of a project: what is left out together.
    struct Unit: Hashable {
        var project: String
        var id: String
        var isSession: Bool
    }

    static func unit(of rel: String) -> Unit? {
        let c = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard c.count >= 3, c[0] == "transcripts" else { return nil }
        // a project's memory files, and what its connectors downloaded (connector-downloads/, Claude Code 2.1.326), are not a
        // session's: each one stands alone. A session's own folder (<id>/: subagents, tool results, its archive record
        // archived.json) goes with its transcript.
        if c.count >= 4, c[2] == "memory" || c[2] == "connector-downloads" { return Unit(project: c[1], id: c[2...].joined(separator: "/"), isSession: false) }
        if c.count == 3 {
            if c[2].hasSuffix(".jsonl") { return Unit(project: c[1], id: String(c[2].dropLast(".jsonl".count)).lowercased(), isSession: true) }
            return Unit(project: c[1], id: c[2], isSession: false)
        }
        return Unit(project: c[1], id: c[2].lowercased(), isSession: true)
    }

    /// The session id in a retention marker's file name: "<id>.desktop-released.json" (lowercased), else nil.
    static func markerID(_ leaf: String) -> String? {
        let suffix = ".desktop-released.json"
        guard leaf.count > suffix.count, leaf.lowercased().hasSuffix(suffix) else { return nil }
        let id = String(leaf.dropLast(suffix.count)).lowercased()
        return id.contains("/") ? nil : id
    }

    /// A retention marker of Claude Code's directly in a project's folder: "transcripts/<project>/<session>.desktop-released.json".
    static func marker(of rel: String) -> (project: String, id: String)? {
        let c = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard c.count == 3, c[0] == "transcripts", let id = markerID(c[2]) else { return nil }
        return (c[1], id)
    }

    /// A transcript a running Claude Code session holds, or changed in the last two minutes.
    static func inUse(unit u: Unit, held: Set<String>, mtime: Date?, now: Date) -> Bool {
        guard u.isSession else { return false }
        return held.contains(u.id) || (mtime.map { now.timeIntervalSince($0) < SessionsRestore.recent } ?? false)
    }

    // MARK: the preview (read-only)

    struct Preview: Equatable {
        struct Project: Equatable {
            var name: String                // "~/projects/app"
            var cwd: String? = nil          // the folder a transcript of it says it ran in (absolute), when one does
            var sessions = 0
            var bytes: Int64 = 0
            var inUse = 0
            var keyed = 0                   // with keys
        }
        var profile: String
        var name: String
        var sessions = 0                    // transcripts (sessions) in the source
        var transcriptBytes: Int64 = 0
        var entries = 0                     // the window's Code-tab entries
        var tasks = 0
        var windowBytes: Int64 = 0
        var windowLeftOut = false           // its window is open
        var keyedSessions = 0
        var keyedBytes: Int64 = 0
        var keyedFiles = 0                  // lone files with keys (a window entry, a project's other files)
        var connections = 0                 // entries holding connection settings (a zip leaves them out)
        var imageKeyedFiles = 0             // entries whose keys sit only in those connection settings: kept in the image, not a zip
        var imageKeyedBytes: Int64 = 0
        var unreadable = 0                  // entries (and the task file) a zip or an image leaves out: not UTF-8 JSON objects it can read (a move keeps them)
        var tooBig = 0                      // entries (and the task file) of 64 MB or more: never read, so left out of every export, a move too
        /// The counts as the encrypted image would hold them: an entry whose keys sit in its connection settings counts as keyed.
        var inImage: Preview { var p = self; p.keyedFiles += imageKeyedFiles; p.keyedBytes += imageKeyedBytes; p.imageKeyedFiles = 0; p.imageKeyedBytes = 0; return p }
        var notEntries = 0                  // window files named like an entry (local_…) that aren't one (ClaudeFiles): left out
        var markersOrphan = 0               // retention markers with no transcript beside them: left out
        var markersKeyed = 0                // retention markers of a session that holds keys: left out with it unless keys are kept
        /// The retention markers an export with this choice leaves out.
        func markersLeftOut(_ keys: Keys) -> Int { markersOrphan + (keys == .leaveOut ? markersKeyed : 0) }
        var keyKinds: [Secret: Int] = [:]   // sessions that hold each kind
        var inUse = 0
        var projects: [Project] = []
        var setup = SetupPreview()
        /// The window's claude_desktop_config.json, its MCP servers only (SessionsBackup.configAllowlist): only the encrypted image
        /// carries it.
        var config = ConfigPreview()
        var tasksWithPrompt = 0             // of the tasks, those whose prompt goes with them

        /// With keys: sessions, lone files, and setup units (a skill, an agent, CLAUDE.md …).
        var keyed: Int { keyedSessions + keyedFiles + setup.keyedUnits.count }
        /// The sessions an export of these would hold.
        func sessionsIn(_ keys: Keys) -> Int { keys == .leaveOut ? sessions - keyedSessions : sessions }
        func bytesIn(_ keys: Keys) -> Int64 { transcriptBytes + windowBytes - (keys == .leaveOut ? keyedBytes : 0) }
    }

    /// The window's claude_desktop_config.json as an export would hold it: whether there is one, its MCP servers by name, or why it is
    /// left out (a link, over 8 MB, not a JSON object).
    struct ConfigPreview: Equatable {
        var present = false
        var servers: [String] = []
        var leftOut: String?
        var fromBackup = false              // made from a backup, which never keeps them (an import's staged one aside)
        mutating func add(_ o: ConfigPreview) { present = present || o.present; servers += o.servers; if leftOut == nil { leftOut = o.leftOut }; fromBackup = fromBackup || o.fromBackup }
    }

    static func configPreview(_ part: Part) -> ConfigPreview {
        var c = ConfigPreview()
        if let s = part.source {
            guard !part.windowOpen else { return c }
            switch SessionsBackup.windowConfig(dataDir: s.dataDir) {
            case .none: break
            case .leftOut(let why): c.leftOut = why
            case .data(let d): c.present = true; c.servers = SessionsBackup.mcpServers(d).map(\.name)
            }
            return c
        }
        guard let b = part.backup, let m = SessionsBackup.load(profile: b.profile, id: b.id, place: b.place) else { return c }
        if m.items.contains(where: { $0.role == .config }) {
            // what the export would carry of it: its allowlisted keys (an older import's staged backup kept the whole file)
            let j = SafeFiles.readPlain(b.dir.appendingPathComponent(SessionsBackup.configPath).path, max: SessionsBackup.maxConfigBytes).flatMap(SessionsBackup.allowlisted)
            c.present = j.map { !$0.isEmpty } ?? true
            c.servers = j.flatMap(SessionsBackup.configData).map { SessionsBackup.mcpServers($0).map(\.name) } ?? []
        } else { c.leftOut = m.configLeftOut; c.fromBackup = true }
        return c
    }

    /// Claude Code's setup as an export would hold it (SessionsSetup.swift): counted, key-scanned (not the sensitive part: that is
    /// protected by the encrypted image alone), with what is left out and why. Links and the paths they point to are shown on this
    /// Mac's page only.
    struct SetupPreview: Equatable {
        var units: [Setup.Unit] = []
        var files = 0
        var bytes: Int64 = 0
        var keyedUnits: [Setup.Unit] = []
        var keyKinds: [Secret: Int] = [:]               // units that hold each kind
        var extra = Setup.Extra()
        var linked: [Setup.Linked] = []
        var outside: [String] = []
        var leftOutBuild = 0
        var leftOutNames: [String] = []
        /// Units (a skill, an agent …) that hold a file a hook or the status line of settings.json runs: the same as settings.json's
        /// own scripts, they can hold a token no key scan recognises, so only the encrypted image carries them.
        var hookUnits: Set<Setup.Unit> = []
        /// settings.json couldn't tell what its hooks run (it can't be read, or an older backup didn't record it): `hookUnits` is then
        /// every unit that holds a file with the execute bit.
        var hooksUnknown = false
        /// Scheduled tasks' prompts (they go with their tasks, not in `units`: the setup row never shows them)
        var taskPrompts = 0
        var taskPromptIDs = Set<String>()       // whose they are (the task ids)
        /// From a plain backup: its settings.json has every env value blanked (backups don't keep them).
        var envBlanked = false
        /// From a plain backup: where its settings.json held a key and has a blank now, and what it left out for holding one (names only).
        var keysBlanked: [String] = []
        var keysLeftOut: [String] = []
        var hooksDropped: [String] = []         // hooks and permission rules of its settings.json a plain backup dropped (names only)
        var rulesDropped: [String] = []
        var counts: Setup.Counts { Setup.Counts(units) }
        func isSensitive(_ u: Setup.Unit) -> Bool { u.sensitive || hookUnits.contains(u) }
        var sensitive: Setup.Counts { Setup.Counts(units.filter(\.sensitive)) }
        /// Units that are plain by kind but hold a script a hook runs.
        var held: Setup.Counts { Setup.Counts(units.filter { !$0.sensitive && hookUnits.contains($0) }) }
        /// What a zip carries: everything but the sensitive part.
        var plain: Setup.Counts { Setup.Counts(units.filter { !isSensitive($0) }) }
        var isEmpty: Bool { units.isEmpty }
        mutating func add(_ o: SetupPreview) {
            hookUnits.formUnion(o.hookUnits); hooksUnknown = hooksUnknown || o.hooksUnknown; taskPrompts += o.taskPrompts; envBlanked = envBlanked || o.envBlanked
            keysBlanked += o.keysBlanked; keysLeftOut += o.keysLeftOut; hooksDropped += o.hooksDropped; rulesDropped += o.rulesDropped
            units += o.units; files += o.files; bytes += o.bytes; keyedUnits += o.keyedUnits
            for (k, v) in o.keyKinds { keyKinds[k, default: 0] += v }
            extra.hooks += o.extra.hooks; extra.plugins += o.extra.plugins; extra.statusLine = extra.statusLine || o.extra.statusLine
            linked += o.linked; outside += o.outside; leftOutBuild += o.leftOutBuild; leftOutNames += o.leftOutNames
        }
    }

    /// The setup of a part: from the source's Claude Code folder as it is now, or from the chosen backup's `setup` items; with the
    /// units a zip leaves out for holding what a hook runs, and whether settings.json told which those are (`known`).
    static func setupFiles(of part: Part) -> (files: [Setup.FileRec], found: Setup.Found?, held: Set<Setup.Unit>, known: Bool) {
        if let s = part.source {
            let f = Setup.scan(codeDir: s.codeDir)
            return (f.files, f, Setup.heldUnits(known: f.hookUnits, files: f.files.map { ($0.rel, $0.exec) }), f.hookUnits != nil)
        }
        guard let b = part.backup, let m = SessionsBackup.load(profile: b.profile, id: b.id, place: b.place) else { return ([], nil, [], true) }
        let dir = b.dir
        let list = m.items.filter { $0.role == .setup }.compactMap { it -> Setup.FileRec? in
            guard it.path.hasPrefix("setup/") else { return nil }
            return Setup.FileRec(rel: String(it.path.dropFirst(6)), src: dir.appendingPathComponent(it.path).path, bytes: it.bytes, exec: it.exec ?? false)
        }
        return (list, nil, hookHeld(m, dir: dir), m.setupHookUnits != nil)
    }

    /// The units of a backup's setup that a zip leaves out for holding what a hook or the status line runs: as its backup.json
    /// recorded them when it was made (from the live settings.json, a linked one too). A backup that didn't record them (an older
    /// one, or settings.json couldn't be read): every unit that holds a file with the execute bit, and any its carried settings.json
    /// names.
    static func hookHeld(_ m: SessionsBackup.Manifest, dir: URL) -> Set<Setup.Unit> {
        if let names = m.setupHookUnits { return Set(names.compactMap(Setup.unit(key:))) }
        let files = m.items.filter { $0.role == .setup && $0.path.hasPrefix("setup/") }.map { (rel: String($0.path.dropFirst(6)), exec: $0.exec ?? false) }
        var out = Setup.heldUnits(known: nil, files: files)
        if files.contains(where: { $0.rel == "settings.json" }) {
            out.formUnion(Setup.hookUnits(rels: files.map(\.rel), settings: SafeFiles.readPlain(dir.appendingPathComponent("setup/settings.json").path, max: 8 << 20)) ?? [])
        }
        return out
    }

    static func setupPreview(_ part: Part, cancel: () -> Bool, progress: ((Int64) -> Void)?) -> SetupPreview? {
        var sp = SetupPreview()
        let (files, found, held, known) = setupFiles(of: part)
        var kinds: [Setup.Unit: Set<Secret>] = [:]
        var seen = Set<Setup.Unit>()
        func data(_ rel: String) -> Data? { files.first { $0.rel == rel }.flatMap { SafeFiles.readPlain($0.src, max: 8 << 20) } }
        sp.hookUnits = held
        sp.hooksUnknown = !known
        // a plain backup's settings.json has its env values blanked: an export from it carries the blank ones (said on the page)
        if part.source == nil, let b = part.backup, let m = SessionsBackup.load(profile: b.profile, id: b.id, place: b.place) {
            if files.contains(where: { $0.rel == "settings.json" }) {
                sp.envBlanked = m.envBlanked == true; sp.keysBlanked = m.secretBlanked ?? []
                sp.hooksDropped = m.secretHooksDropped ?? []; sp.rulesDropped = m.secretRulesDropped ?? []
            }
            sp.keysLeftOut = m.secretLeftOut ?? []
        }
        for f in files {
            if cancel() { return nil }
            let u = f.unit
            if u.kind == .task {
                // a scheduled task's prompt: key-scanned like a skill (it is the person's own words), counted apart; not when the window's
                // files (its task) are left out
                if part.source != nil && part.windowOpen { continue }
                sp.taskPrompts += 1; sp.taskPromptIDs.insert(u.name)
                guard let k = SecretScan.scan(path: f.src, cancel: cancel, progress: progress) else { if cancel() { return nil }; continue }
                kinds[u, default: []].formUnion(k)
                continue
            }
            seen.insert(u)
            sp.files += 1; sp.bytes += f.bytes
            if sp.isSensitive(u) { continue }                             // (carried only in the image: not what the key scan is for)
            guard let k = SecretScan.scan(path: f.src, cancel: cancel, progress: progress) else { if cancel() { return nil }; continue }
            kinds[u, default: []].formUnion(k)
        }
        sp.units = seen.sorted()
        for (u, k) in kinds where !k.isEmpty { sp.keyedUnits.append(u); for x in k { sp.keyKinds[x, default: 0] += 1 } }
        sp.keyedUnits.sort()
        sp.extra = Setup.Extra(settings: data("settings.json"), plugins: data("plugins/installed_plugins.json"))
        if let f = found { sp.linked = f.linked; sp.outside = f.outside; sp.leftOutBuild = f.leftOutBuild; sp.leftOutNames = f.leftOutNames }
        return sp
    }

    /// A file of the source: where it is in a backup's layout, where it is now, how long.
    struct FileRef {
        var role: SessionsBackup.Item.Role
        var rel: String
        var src: String
        var bytes: Int64
    }

    static func files(of part: Part) -> (files: [FileRef], counts: SessionsBackup.Counts) {
        if let s = part.source {
            let inv = SessionsBackup.inventory(s, window: !part.windowOpen, transcripts: true)
            return (inv.files.map { FileRef(role: $0.role, rel: $0.rel, src: $0.src, bytes: $0.bytes) }, inv.counts)
        }
        guard let b = part.backup, let m = SessionsBackup.load(profile: b.profile, id: b.id, place: b.place) else { return ([], SessionsBackup.Counts()) }
        let dir = b.dir
        let list = m.items.filter { $0.role == .window || $0.role == .transcript }
            .map { FileRef(role: $0.role, rel: $0.path, src: dir.appendingPathComponent($0.path).path, bytes: $0.bytes) }
        return (list, m.counts)
    }

    /// Counts what an export would hold and scans the transcripts (and the window's entries) for keys. Nothing is written.
    /// nil: stopped. `progress` is told bytes as they are scanned.
    static func preview(_ part: Part, now: Date = Date(), cancel: () -> Bool = { false }, progress: ((Int64) -> Void)? = nil) -> Preview? {
        var pv = Preview(profile: part.profile, name: part.name)
        // (a backup in compact storage stays unpacked while its files are scanned)
        let open = try? part.backup?.unpacked()
        defer { withExtendedLifetime(open) {} }
        let (list, counts) = files(of: part)
        pv.tasks = counts.tasks                 // (the entries are counted per file below: an older backup's own count took odd names)
        pv.windowLeftOut = part.windowOpen && part.source != nil
        // (read-only: when it can't be checked which sessions run, every session of a live source counts as in use, never as idle)
        let held: Set<String>? = part.source != nil ? SessionsRestore.runningSessions() : []
        var unitKinds: [Unit: Set<Secret>] = [:]
        var unitBytes: [Unit: Int64] = [:]
        var unitUse: [Unit: Bool] = [:]
        var unitFiles: [Unit: String] = [:]
        var markerList: [(project: String, id: String)] = []
        for f in list {
            if cancel() { return nil }
            if f.role == .window {
                // the window's own folders (backlog/, waiting-input/) stay in this Mac's backups: an export never carries them
                if SessionsBackup.isFolderFile(f.rel.split(separator: "/").map(String.init)) { continue }
                let leaf = (f.rel as NSString).lastPathComponent
                // named like an entry but not one (ClaudeFiles' one rule): never exported, counted and said
                if leaf.hasPrefix("local_"), !ClaudeFiles.isEntryName(leaf) { pv.notEntries += 1; continue }
                if ClaudeFiles.isEntryName(leaf) { pv.entries += 1 }
                pv.windowBytes += f.bytes
                // an entry or the task file of 64 MB or more is never read, so an export leaves it out whichever the file (as the run does)
                if ClaudeFiles.isEntryName(leaf) || leaf == "scheduled-tasks.json", f.bytes > 64 << 20 { pv.tooBig += 1; continue }
                // an entry as a zip will hold it: without its two fields (counted), and not at all when it can't be read (counted apart);
                // what only the encrypted image would carry (keys in those two fields) is counted apart too, for when the file is one
                if ClaudeFiles.isEntryName(leaf), let d = FileManager.default.contents(atPath: f.src) {
                    progress?(Int64(d.count))
                    guard let w = EntryConnections.without(d) else { pv.unreadable += 1; continue }
                    if w.held > 0 { pv.connections += 1 }
                    if !SecretScan.scan(w.data).isEmpty { pv.keyedFiles += 1; pv.keyedBytes += f.bytes }
                    else if w.held > 0, !SecretScan.scan(d).isEmpty { pv.imageKeyedFiles += 1; pv.imageKeyedBytes += f.bytes }
                    continue
                }
                if leaf == "scheduled-tasks.json", let d = FileManager.default.contents(atPath: f.src), EntryConnections.top([UInt8](d)) == nil {
                    pv.unreadable += 1; continue                            // a task file it can't read is left out too
                }
                if ClaudeFiles.isEntryName(leaf) || leaf == "scheduled-tasks.json" {
                    guard let kinds = SecretScan.scan(path: f.src, cancel: cancel, progress: progress) else { if cancel() { return nil }; continue }
                    if !kinds.isEmpty { pv.keyedFiles += 1; pv.keyedBytes += f.bytes }
                }
                continue
            }
            if f.role == .transcript, let mk = marker(of: f.rel) { markerList.append(mk); continue }       // counted with its session, below
            guard f.role == .transcript, let u = unit(of: f.rel) else { continue }
            guard let kinds = SecretScan.scan(path: f.src, cancel: cancel, progress: progress) else { if cancel() { return nil }; continue }
            unitKinds[u, default: []].formUnion(kinds)
            unitBytes[u, default: 0] += f.bytes
            if u.isSession, f.rel.split(separator: "/").count == 3 {
                var st = stat()
                let m = lstat(f.src, &st) == 0 ? Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)) : nil
                unitUse[u] = part.source != nil && (held == nil || inUse(unit: u, held: held ?? [], mtime: m, now: now))
                if unitFiles[u] == nil { unitFiles[u] = f.src }
            }
            pv.transcriptBytes += f.bytes
        }
        for mk in markerList {
            let u = Unit(project: mk.project, id: mk.id, isSession: true)
            if unitFiles[u] == nil { pv.markersOrphan += 1 }          // (unitFiles: the sessions that have a transcript of their own)
            else if !(unitKinds[u] ?? []).isEmpty { pv.markersKeyed += 1 }
        }
        var byProject: [String: Preview.Project] = [:]
        var sampleFor: [String: String] = [:]
        for (u, bytes) in unitBytes {
            let kinds = unitKinds[u] ?? []
            var p = byProject[u.project] ?? Preview.Project(name: u.project)
            if u.isSession {
                pv.sessions += 1; p.sessions += 1; p.bytes += bytes
                if unitUse[u] == true { pv.inUse += 1; p.inUse += 1 }
                if let s = unitFiles[u], sampleFor[u.project] == nil { sampleFor[u.project] = s }
            } else { p.bytes += bytes }
            if !kinds.isEmpty {
                if u.isSession { pv.keyedSessions += 1; p.keyed += 1 } else { pv.keyedFiles += 1 }
                pv.keyedBytes += bytes
                for k in kinds { pv.keyKinds[k, default: 0] += 1 }
            }
            byProject[u.project] = p
        }
        pv.projects = byProject.map { key, value in
            var p = value
            p.name = projectWords(key, sample: sampleFor[key])
            p.cwd = sampleFor[key].flatMap { cwd(inTranscript: $0) }
            return p
        }.sorted { $0.sessions != $1.sessions ? $0.sessions > $1.sessions : $0.name < $1.name }
        guard let sp = setupPreview(part, cancel: cancel, progress: progress) else { return nil }
        pv.setup = sp
        pv.config = configPreview(part)
        // how many of the tasks have their prompt in the file (one without it can't be imported)
        var ids = Set<String>()
        for f in list where f.role == .window && (f.rel as NSString).lastPathComponent == "scheduled-tasks.json" {
            if let d = SafeFiles.readPlain(f.src, max: 64 << 20) { ids.formUnion(SessionsRestore.taskList(d).compactMap { $0["id"] as? String }) }
        }
        pv.tasksWithPrompt = ids.intersection(sp.taskPromptIDs).count
        return pv
    }

    /// "~/projects/app" for a project folder of Claude Code's (its name is the path with / and . turned into -): the folder
    /// the sessions ran in when a transcript says so, else the name read back as a path.
    static func projectWords(_ folder: String, sample: String?) -> String {
        if let s = sample, let cwd = cwd(inTranscript: s) { return tilde(cwd) }
        let guess = folder.hasPrefix("-") ? "/" + folder.dropFirst().replacingOccurrences(of: "-", with: "/") : folder
        return tilde(guess)
    }

    /// The folder a transcript's first lines say it ran in.
    static func cwd(inTranscript path: String) -> String? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: 64 << 10)
        let n = pread(fd, &buf, buf.count, 0)
        guard n > 0 else { return nil }
        let text = String(decoding: buf[0..<n], as: UTF8.self)
        guard let re = try? NSRegularExpression(pattern: #""cwd"\s*:\s*"((?:[^"\\]|\\.)*)""#),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        guard let v = try? JSONDecoder().decode(String.self, from: Data(("\"" + text[r] + "\"").utf8)), v.hasPrefix("/") else { return nil }
        return v
    }

    // MARK: making the file

    struct PartOutcome: Equatable {
        var name: String
        var sessions = 0
        var entries = 0
        var tasks = 0
        var bytes: Int64 = 0
        var keysLeftOut = 0                 // sessions left out for the keys in them
        var keysKept = 0
        var cut = 0                         // transcripts copied up to their last full line
        var connectionsLeftOut = 0          // Code-tab entries whose connection settings a zip leaves out
        var unreadableLeftOut = 0           // Code-tab entries a zip leaves out because it can't tell what they hold
        var notEntriesLeftOut = 0           // window files named like an entry that aren't one (ClaudeFiles): never exported
        var markersLeftOut = 0              // retention markers whose transcript isn't in the file (missing, or left out for keys)
        var setupUnits: [Setup.Unit] = []   // Claude Code's setup that is in the file
        var setupKeysLeftOut = 0            // setup units left out for the keys in them
        var setupKeysKept = 0
        var setupSensitiveLeftOut: [Setup.Unit] = []     // settings.json, its scripts, the marketplaces: a zip doesn't carry them
        var configCarried = false           // the window's claude_desktop_config.json (MCP settings) is in it (an image)
        var configLeftOut = false           // …left out because the file is a zip
        var taskPrompts = 0                 // scheduled tasks' prompts that go with their tasks
        var version = SessionsBackup.backupVersion          // the format its backup.json was written in
    }

    struct Job {
        var parts: [Part]
        var keys: Keys
        var setup = true                    // Claude Code's setup goes in (the Export page's "Claude Code setup" row)
        var password: String? = nil         // an encrypted disk image when set, else a zip
        var destination: URL                // the file to make (its extension is already .zip or .dmg)
        var rootName: String                // the folder inside, named for the export
        var place: URL = BackupPrefs.placeURL
        var now = Date()
        /// Every identity cl_audit knows (all profiles', not only the ones exported): scrubbed wherever it is found, and the
        /// only things the leak check refuses. What the parts themselves name (their addresses, backups, window folders) is added.
        var known = Identities()
        /// A move to another Mac: the real account and organisation ids and the addresses stay (no fingerprints, no address check), because
        /// the Claude window keys its Code-tab list and scheduled tasks by account folder. Safe only in the encrypted image: a move is
        /// refused as a zip, here in the engine.
        var move = false
        /// cl_audit's own profiles and settings (SessionsMove.make): carried in an encrypted image only (a zip leaves them out and says
        /// so). Outside a move their ids and addresses become fingerprints like everything else.
        var profiles: Data? = nil
        /// A move's code checklist (CodeChecklist.encode): written only into a move's encrypted image, as code.json (format 5).
        var checklist: Data? = nil
        /// A move's side files (SessionsSide.swift): which kinds go in; written only into a move's encrypted image, as side.json and side/
        /// (format 6), from the profiles exported as they are now. nil: none.
        var side: SideFiles.Kinds? = nil
    }

    struct Outcome: Equatable {
        var file: URL
        var bytes: Int64
        var parts: [PartOutcome]
        var sessions: Int { parts.reduce(0) { $0 + $1.sessions } }
        var keysLeftOut: Int { parts.reduce(0) { $0 + $1.keysLeftOut } }
        var keysKept: Int { parts.reduce(0) { $0 + $1.keysKept } }
        var cut: Int { parts.reduce(0) { $0 + $1.cut } }
        var connectionsLeftOut: Int { parts.reduce(0) { $0 + $1.connectionsLeftOut } }
        var unreadableLeftOut: Int { parts.reduce(0) { $0 + $1.unreadableLeftOut } }
        var notEntriesLeftOut: Int { parts.reduce(0) { $0 + $1.notEntriesLeftOut } }
        var markersLeftOut: Int { parts.reduce(0) { $0 + $1.markersLeftOut } }
        var setupUnits: [Setup.Unit] { parts.flatMap(\.setupUnits) }
        var setupKeysLeftOut: Int { parts.reduce(0) { $0 + $1.setupKeysLeftOut } }
        var setupKeysKept: Int { parts.reduce(0) { $0 + $1.setupKeysKept } }
        var setupSensitiveLeftOut: [Setup.Unit] { parts.flatMap(\.setupSensitiveLeftOut) }
        var configCarried: Bool { parts.contains(where: \.configCarried) }
        var configLeftOut: Bool { parts.contains(where: \.configLeftOut) }
        var taskPrompts: Int { parts.reduce(0) { $0 + $1.taskPrompts } }
        var move = false                    // a move: the real ids (an encrypted image)
        var profilesCarried = false         // cl_audit.json is in it
        var profilesLeftOut = false         // …left out because the file is a zip
        var checklistCarried = false        // code.json (a move's code checklist) is in it
        var side: SideFiles.Preview? = nil  // a move's side files that are in it (side.json), with the keys found in them
    }

    /// "cl_audit Main 2026-11-05"
    static func rootName(for names: [String], now: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let what = names.count == 1 ? (names[0].hasPrefix("Claude ") ? String(names[0].dropFirst(7)) : names[0]) : "all profiles"
        return plainFileName("cl_audit \(what) \(f.string(from: now))")
    }

    /// A name for a file: letters, digits, spaces and - _ . only.
    static func plainFileName(_ s: String) -> String {
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_."))
        var out = String(String.UnicodeScalarView(s.unicodeScalars.map { ok.contains($0) ? $0 : "-" }))
        while out.hasPrefix(".") { out.removeFirst() }
        return out.isEmpty ? "cl_audit export" : String(out.prefix(120))
    }

    /// Makes the file. `progress` is told what it is doing and how far (0...1); `cancel` stops it between files and kills
    /// the tool. Throws, with nothing left behind, when it can't be made whole.
    static func run(_ job: Job, cancel: @escaping () -> Bool = { false }, progress: ((String, Double) -> Void)? = nil) throws -> Outcome {
        let fm = FileManager.default
        guard !job.parts.isEmpty else { throw ArchiveError("Nothing to export.") }
        // a move keeps the real account ids and addresses: only ever in the encrypted image, whatever the page asked for
        if job.move, job.password == nil { throw ArchiveError("A move to another Mac keeps the real account ids, so it is always an encrypted disk image, never a zip.") }
        let ext = job.password == nil ? "zip" : "dmg"
        guard job.destination.pathExtension.lowercased() == ext else { throw ArchiveError("The file should be named .\(ext).") }
        if let pw = job.password, pw.count < Self.minPasswordLength { throw ArchiveError("The password needs at least \(Self.minPasswordLength) characters.") }
        guard SessionsRestore.plainName(job.rootName), !job.rootName.hasPrefix(".") else { throw ArchiveError("The export's name isn't a plain one.") }
        let destDir = job.destination.deletingLastPathComponent()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: destDir.path, isDirectory: &isDir), isDir.boolValue, access(destDir.path, W_OK) == 0 else {
            throw ArchiveError("The folder \(tilde(destDir.path)) can't be written.")
        }
        var st = stat()
        if lstat(job.destination.path, &st) == 0, (st.st_mode & S_IFMT) != S_IFREG {
            throw ArchiveError("\(job.destination.lastPathComponent) is there and isn't a plain file; nothing is written over it.")
        }
        let sources = job.parts.compactMap(\.source)
        if let why = SessionsBackup.placeProblem(job.place, for: sources) { throw ArchiveError(why) }
        // the file must not land inside what is being copied from
        for s in sources {
            var from = [(s.codeDir as NSString).appendingPathComponent("projects")]
            if !s.dataDir.isEmpty { from.append(s.dataDir) }
            // (a folder that holds them, like the home folder, is fine: only a file made inside them would be copied into itself)
            let here = FolderKey.canonical(destDir.path)
            if from.contains(where: { let f = FolderKey.canonical($0); return here == f || here.hasPrefix(f + "/") }) {
                throw ArchiveError("The file would be made inside the sessions it copies; choose another folder.")
            }
        }

        let tag = UUID().uuidString.prefix(8).lowercased()
        let work = job.place.appendingPathComponent(".export-\(tag)")
        do { try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { throw ArchiveError("The backups folder \(tilde(job.place.path)) can't be written.") }
        // who it belongs to: a later launch sweeps it if this process is gone. A folder that can't be claimed isn't used.
        guard SessionsImport.claim(work) else {
            SessionsImport.discard(work)
            throw ArchiveError("cl_audit couldn't mark its work folder in \(tilde(job.place.path)) (the disk may be full or can't be written), so nothing was exported.")
        }
        SessionsImport.register(work)
        // (a work folder that couldn't be removed is no longer this run's either: unregistered, so a later launch's sweep takes it)
        defer { SessionsImport.discard(work); SessionsImport.unregister(work) }
        let fp = Fingerprint()                             // this export's own random key: nothing else can reproduce its fingerprints
        // every identity there is to know, from the start: a part's entries may name another profile's account
        var known = job.known
        for p in job.parts { for e in p.emails { known.add(email: e) }; if let s = p.source { known.add(source: s) } }
        // an account record too large to read: its ids can't be looked for, so nothing goes out (a move keeps the real ids anyway)
        if !job.move, let big = known.unread.first {
            throw ArchiveError("Claude Code's account record \(tilde(big)) is larger than 64 MB, so cl_audit can't check the export for the ids in it; nothing was exported.")
        }
        // the names that go in the file (the folder inside, the profiles' names) are scrubbed too: a profile can be named for its address
        // (a move scrubs nothing: its ids and addresses are the real ones, in the encrypted image)
        let names = Scrubber(job.move ? Identities() : known, fp: fp)
        let rootName = names.name(job.rootName)
        let root = work.appendingPathComponent("out").appendingPathComponent(rootName)
        guard (try? fm.createDirectory(at: root.appendingPathComponent("profiles"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
            throw ArchiveError("The backups folder \(tilde(job.place.path)) can't be written.")
        }

        var outcomes: [PartOutcome] = []
        var manifestParts: [ExportManifest.Part] = []
        var rawIDs = Set<String>()
        var emails: [String] = []
        var sideParts: [SideFiles.Part] = []
        var sidePreview = SideFiles.Preview()
        sidePreview.rewindCarried = job.side?.rewind == true
        for (i, part) in job.parts.enumerated() {
            if cancel() { throw ArchiveError("Stopped.") }
            let label = job.parts.count > 1 ? "\(part.name): " : ""
            // the copy to export from: a backup made now (under the lock, in the export's own hidden place), or the chosen one
            var backup = part.backup
            if backup == nil, let src = part.source {
                progress?("\(label)copying the sessions", 0)
                let lock: FlowLock.Held
                do { lock = try Flows.takeLock() } catch { throw ArchiveError("\(error)") }
                defer { lock.release() }
                let m: SessionsBackup.Manifest
                do { m = try SessionsBackup.make(src, kind: .manual, window: !part.windowOpen, transcripts: true, setup: job.setup, place: work.appendingPathComponent("backups"), now: job.now, forExport: true) }
                catch { throw ArchiveError(PlainWords.why(error)) }
                if !part.windowOpen, !part.windowClosed() { throw ArchiveError("\(part.name)'s Claude window opened during the export; try again.") }
                backup = SessionsRestore.Backup(profile: src.profile, id: m.id, place: work.appendingPathComponent("backups"))
            }
            guard let b = backup else { throw ArchiveError("Nothing to export from.") }
            let dir = "p\(i + 1)"
            let out = root.appendingPathComponent("profiles/\(dir)")
            let (po, ids) = try buildPart(b, part: part, fp: fp, into: out, keys: job.keys, setup: job.setup, zip: job.password == nil, move: job.move, known: known, live: part.source != nil, now: job.now, cancel: cancel,
                                          progress: { f in progress?("\(label)writing the files", (Double(i) + f) / Double(job.parts.count)) })
            outcomes.append(po)
            rawIDs.formUnion(ids)
            emails += part.emails
            // a move's side files (format 6): of the sessions this part carries, read from the profile as it is now (a backup has none), into
            // the encrypted image only
            if job.move, job.password != nil, let kinds = job.side, let src = part.source {
                progress?("\(label)side files", Double(i) / Double(job.parts.count))
                var refs = SideFiles.sessions(projectsDir: out.appendingPathComponent("transcripts").path)
                let titles = SideFiles.titles(windowDir: out.appendingPathComponent("window").path)
                for k in refs.indices { refs[k].title = titles[refs[k].id] }
                // (side.json's list is one for the file: each profile gets what the ones before it left of the cap)
                let used = SideFiles.expected(SideFiles.File(parts: sideParts)).count
                guard let g = SideFiles.gather(codeDir: src.codeDir, sessions: refs, kinds: kinds, keys: job.keys, dir: dir, out: root,
                                               itemBudget: max(0, SideFiles.maxItems - used), cancel: cancel) else { throw ArchiveError("Stopped.") }
                if !g.part.sessions.isEmpty || !g.part.trust.isEmpty { sideParts.append(g.part) }
                sidePreview.add(g.preview)
            }
            manifestParts.append(ExportManifest.Part(dir: dir, name: names.name(part.name), profile: part.profile, sessions: po.sessions, entries: po.entries, tasks: po.tasks, bytes: po.bytes))
        }
        let total = outcomes.reduce(Int64(0)) { $0 + $1.bytes }
        var em = ExportManifest(created: job.now, app: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev",
                                machine: InstallID.current, container: job.password == nil ? "zip" : "image",
                                keys: job.keys == .leaveOut ? "left out" : "kept",
                                keysLeftOut: outcomes.reduce(0) { $0 + $1.keysLeftOut }, keysKept: outcomes.reduce(0) { $0 + $1.keysKept },
                                parts: manifestParts, bytes: total)
        em.version = outcomes.map(\.version).max() ?? 2                 // the highest of its parts', no higher
        // cl_audit's own profiles and settings (format 4): beside export.json, in an encrypted image only; outside a move, their ids and
        // addresses become fingerprints like everything else, and the leak check reads the file like any other
        var profilesCarried = false, profilesLeftOut = false
        if let data = job.profiles {
            if job.password == nil {
                profilesLeftOut = true
            } else {
                let body = job.move ? data : names.data(data)
                guard body.count <= SessionsMove.maxBytes else { throw ArchiveError("cl_audit's profiles and settings came to more than 1 MB; nothing was made.") }
                try write(body, to: root.appendingPathComponent(SessionsMove.fileName))
                em.profiles = ExportManifest.AppFile(path: SessionsMove.fileName, bytes: Int64(body.count), sha: SwitchEngine.sha(body))
                profilesCarried = true
            }
        }
        if job.move { em.move = true }
        if job.move || profilesCarried { em.version = max(em.version, 4) }
        // a move's code checklist (format 5): beside export.json, only in a move's encrypted image (it names the person's folders and
        // remotes); a file without it stays at the lower version, so an older cl_audit still opens it
        var checklistCarried = false
        if let data = job.checklist, job.move, job.password != nil {
            guard data.count <= CodeChecklist.maxBytes, CodeChecklist.read(data) != nil else { throw ArchiveError("The code checklist came out larger than \(CodeChecklist.maxBytes >> 10) KB or unreadable; nothing was made.") }
            try write(data, to: root.appendingPathComponent(CodeChecklist.fileName))
            em.checklist = ExportManifest.AppFile(path: CodeChecklist.fileName, bytes: Int64(data.count), sha: SwitchEngine.sha(data))
            em.version = max(em.version, 5)
            checklistCarried = true
        }
        // a move's side files (format 6): side.json beside export.json, only when there are some; a file without them stays at the lower
        // version, so 26.11.12 still opens it
        var sideCarried: SideFiles.Preview? = nil
        if !sideParts.isEmpty, job.move, job.password != nil {
            guard let data = SideFiles.encode(SideFiles.File(parts: sideParts)) else { throw ArchiveError("The side files' list came out larger than \(SideFiles.maxManifest >> 20) MB; nothing was made.") }
            try write(data, to: root.appendingPathComponent(SideFiles.fileName))
            em.side = ExportManifest.AppFile(path: SideFiles.fileName, bytes: Int64(data.count), sha: SwitchEngine.sha(data))
            em.sideBytes = SideFiles.expected(SideFiles.File(parts: sideParts)).values.reduce(Int64(0)) { $0 + $1.bytes }
            em.version = max(em.version, 6)
            sideCarried = sidePreview
        } else if let d = try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(SideFiles.dirName).path), d.allSatisfy({ !$0.hasPrefix(".") }) {
            try? fm.removeItem(at: root.appendingPathComponent(SideFiles.dirName))        // (gathered nothing: no empty folder in the file)
        }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try write(try enc.encode(em), to: root.appendingPathComponent("export.json"))

        // the structure carries no known id and no known address: checked on what is about to be packed. A move keeps them on purpose
        // (in the encrypted image only): its check still refuses a private key
        if let leak = job.move ? leak(in: root, ids: [], emails: []) : leak(in: root, ids: rawIDs.union(known.ids), emails: emails + Array(known.emails)) {
            throw ArchiveError("The export would have held \(leak); nothing was made.")
        }

        // free room for the file: about the size of what is in it
        // (a move's side files count too: Rewind's copies can be hundreds of MB)
        let need = total + (em.sideBytes ?? 0)
        var fs = statfs()
        if statfs(destDir.path, &fs) == 0, Int64(fs.f_bavail) * Int64(fs.f_bsize) < need + need / 10 + (64 << 20) {
            throw ArchiveError("\(tilde(destDir.path)) doesn't have room for the file (\(SessionsBackup.sizeWords(need)) needed).")
        }
        if cancel() { throw ArchiveError("Stopped.") }
        // (an image's temp name ends in .dmg itself: hdiutil adds that to any name without it, and the file it made would then
        // not be the one removed here)
        let tmp = destDir.appendingPathComponent(".\(job.destination.lastPathComponent).partial-\(tag)" + (job.password == nil ? "" : ".dmg"))
        defer { try? fm.removeItem(at: tmp) }
        progress?(job.password == nil ? "making the zip" : "making the encrypted disk image", 0)
        let t0 = Date()
        let watch: () -> Bool = {
            var s = stat()
            if lstat(tmp.path, &s) == 0 { progress?(job.password == nil ? "making the zip" : "making the encrypted disk image", min(0.99, Double(s.st_size) / Double(max(total, 1)))) }
            return false
        }
        if let pw = job.password {
            // hdiutil reads the password from stdin: it is never an argument, and nothing here keeps it
            // (the folder that holds the export's folder: the image's top then has that one folder, as the zip does)
            // (composed form, so the same password typed on another Mac or keyboard opens it)
            let npw = pw.precomposedStringWithCanonicalMapping
            // hdiutil mounts what it makes under the volume name for a moment: two exports of the same name at once collide there and
            // it fails, often with no reason given. Tried once more under a name of its own before giving up.
            func make(_ volname: String) throws -> (status: Int32, err: String) {
                let args = ["create", "-srcfolder", root.deletingLastPathComponent().path, "-volname", volname, "-fs", "APFS", "-format", "UDZO",
                            "-encryption", "AES-256", "-stdinpass", "-quiet", tmp.path]
                guard let r = Tool.run(SessionsExport.hdiutilPath, args, stdin: Data(npw.utf8), secret: npw, cancel: cancel, poll: watch) else { throw ArchiveError("hdiutil couldn't start.") }
                if r.cancelled { throw ArchiveError("Stopped.") }
                return (r.status, r.err.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            var r = try make(String(rootName.prefix(27)))
            if r.status != 0 {
                let first = r.err                       // (kept when the second try says nothing)
                try? fm.removeItem(at: tmp)
                if cancel() { throw ArchiveError("Stopped.") }
                r = try make(String(rootName.prefix(22)) + " " + String(tag.prefix(4)))
                if r.status != 0, r.err.isEmpty { r.err = first }
            }
            guard r.status == 0 else {
                throw ArchiveError("The disk image couldn't be made (\(r.err.isEmpty ? "hdiutil gave no reason, status \(r.status)" : String(r.err.prefix(200)))).")
            }
        } else {
            let args = ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", "--keepParent", root.path, tmp.path]
            guard let r = Tool.run("/usr/bin/ditto", args, cancel: cancel, poll: watch) else { throw ArchiveError("ditto couldn't start.") }
            if r.cancelled { throw ArchiveError("Stopped.") }
            guard r.status == 0 else { throw ArchiveError("The zip couldn't be made (\(r.err.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))).") }
        }
        _ = t0
        var made = stat()
        guard lstat(tmp.path, &made) == 0, (made.st_mode & S_IFMT) == S_IFREG, made.st_size > 0 else { throw ArchiveError("The file wasn't made.") }
        chmod(tmp.path, 0o600)
        // the Save panel has asked about a file that is there: it is replaced, in one step
        guard rename(tmp.path, job.destination.path) == 0 else { throw ArchiveError("The file couldn't be put at \(tilde(job.destination.path)).") }
        progress?("done", 1)
        return Outcome(file: job.destination, bytes: Int64(made.st_size), parts: outcomes, move: job.move, profilesCarried: profilesCarried, profilesLeftOut: profilesLeftOut,
                       checklistCarried: checklistCarried, side: sideCarried)
    }

    /// The names an export gives, one folder level at a time: each of the backup's names (a project folder, a session's file or
    /// folder, a tool result) gets the scrubbed name, unless another of the backup's names in the same folder already got that one
    /// (two names that become the same once an id or address in them is replaced): then the first free "name 2", "name 3" … The
    /// same backup name always gets the same name back, so a session's transcript, its folder and its marker stay together, and a
    /// renamed project folder takes all its files with it. Compared without case (the file system's way).
    struct Names {
        private var given: [String: String] = [:]          // "<parent given>\0<backup name, lower case>" → the name given
        private var taken: [String: Set<String>] = [:]      // parent given → the names given in it (lower case)

        /// The export's path for `original`, whose scrubbed form is `scrubbed` (the same number of parts).
        mutating func path(original: String, scrubbed: String) -> String {
            let o = original.split(separator: "/").map(String.init), s = scrubbed.split(separator: "/").map(String.init)
            guard o.count == s.count else { return scrubbed }
            var parent = ""
            for (a, b) in zip(o, s) {
                let key = parent + "\u{0}" + a.lowercased()
                let name: String
                if let g = given[key] { name = g }
                else {
                    var candidate = b, n = 1
                    let ext = (b as NSString).pathExtension, stem = (b as NSString).deletingPathExtension
                    while taken[parent, default: []].contains(candidate.lowercased()) {
                        n += 1; candidate = "\(ext.isEmpty ? b : stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)")
                    }
                    taken[parent, default: []].insert(candidate.lowercased()); given[key] = candidate
                    name = candidate
                }
                parent = parent.isEmpty ? name : parent + "/" + name
            }
            return parent
        }
    }

    private static func write(_ data: Data, to url: URL) throws {
        do { try data.write(to: url, options: .withoutOverwriting) } catch { throw ArchiveError("couldn't write \(url.lastPathComponent)") }
        chmod(url.path, 0o600)
    }

    // MARK: one profile's part

    /// Builds `out` (a backup's layout) from the backup `b`: ids and addresses replaced, keys decided, the in-use cut.
    /// Returns what it holds and the raw ids it replaced.
    private static func buildPart(_ b: SessionsRestore.Backup, part: Part, fp: Fingerprint, into out: URL, keys: Keys, setup: Bool, zip: Bool, move: Bool = false, known: Identities, live: Bool, now: Date,
                                  cancel: () -> Bool, progress: @escaping (Double) -> Void) throws -> (PartOutcome, Set<String>) {
        let fm = FileManager.default
        guard let m = SessionsBackup.load(profile: b.profile, id: b.id, place: b.place) else { throw ArchiveError("The backup isn't there any more.") }
        guard m.version >= 1, m.version <= SessionsBackup.backupVersion else { throw ArchiveError("That backup is from a newer cl_audit.") }
        // (one in compact storage stays unpacked until the part is built)
        let open: BackupCAS.Unpacked?
        do { open = try b.unpacked() } catch { throw ArchiveError("The backup couldn't be read from compact storage: \(PlainWords.why(error)).") }
        defer { withExtendedLifetime(open) {} }
        let backupDir = open?.folder ?? b.own
        try fm.createDirectory(at: out, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var po = PartOutcome(name: part.name)

        // the ids in this part: the accounts the backup names, the folders of the window, the profile's record, the sidebar's scopes
        var ids = Set<String>()
        for a in m.accounts { ids.insert(a.account.lowercased()); ids.insert(a.organization.lowercased()) }
        for it in m.items where it.role == .window {
            if let c = SessionsRestore.components(it.path), c.count == 4 { ids.insert(c[1].lowercased()); ids.insert(c[2].lowercased()) }
        }
        func recordData(_ rel: String) -> Data? {
            guard let c = SessionsRestore.components(rel), let r = SessionsRestore.Reader(path: backupDir.path), let f = r.file(c) else { return nil }
            defer { close(f.fd) }
            return SessionsRestore.read(f.fd, size: f.st.st_size)
        }
        if let d = recordData("records/profile.json"), let rec = try? JSONDecoder().decode(SessionsBackup.ProfileRecord.self, from: d) {
            if let s = rec.seat { ids.insert(s.account.lowercased()); ids.insert(s.organization.lowercased()) }
            for s in rec.standby { if let q = s.seat { ids.insert(q.account.lowercased()); ids.insert(q.organization.lowercased()) } }
        }
        var sidebarText: String?
        // the sidebar records by the sidebar allowlist only, also from a backup an older import staged (which kept the whole epitaxyPrefs)
        if let d = recordData("sidebar/epitaxyPrefs.json").flatMap(SessionsBackup.sidebarData) {
            sidebarText = String(decoding: d, as: UTF8.self)
            // a scope key is "<account>/<organisation>"
            if let re = try? NSRegularExpression(pattern: "([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})"),
               let t = sidebarText {
                for mt in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
                    for g in 1...2 { if let r = Range(mt.range(at: g), in: t) { ids.insert(String(t[r]).lowercased()) } }
                }
            }
        }
        // what is replaced: this part's own ids and addresses, and every other identity cl_audit knows (in a move: nothing, the real ids
        // and addresses stay, in the encrypted image)
        var ident = move ? Identities() : known
        if !move {
            for id in ids where !id.isEmpty { ident.ids.insert(id) }
            for e in part.emails where !e.isEmpty { ident.emails.insert(e.lowercased()) }
        }
        let ids2 = ident.ids
        let scrubber = Scrubber(ident, fp: fp)
        func map(_ s: String) -> String { ids2.contains(s.lowercased()) ? fp.of(s.lowercased()) : s }

        guard let reader = SessionsRestore.Reader(path: backupDir.path) else { throw ArchiveError("The backup's folder isn't a plain folder.") }
        var made = Set<String>()
        // the names given in the file so far: two of the backup's names that become the same one once an id or address in them is
        // replaced (a tool result named for an address beside one already named for its fingerprint) get a free name, never a
        // refusal, one folder level at a time (Names)
        var names = Names()
        func free(_ original: String) -> String { names.path(original: original, scrubbed: scrubber.name(original)) }
        func create(_ rel: String) throws -> String {
            let path = (out.path as NSString).appendingPathComponent(rel)
            let dir = (path as NSString).deletingLastPathComponent
            if made.insert(dir).inserted {
                do { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
                catch { throw ArchiveError("couldn't write in the export's folder") }
            }
            return path
        }
        var items: [SessionsBackup.Item] = []
        var counts = SessionsBackup.Counts()
        var cloned = 0
        var leftOut = m.leftOut
        var seatsOut: [SeatID] = []
        var keyedUnits = Set<Unit>()
        var unitKinds: [Unit: Set<Secret>] = [:]

        // 1. the window's files, scrubbed
        var windowFiles: [(SessionsBackup.Item, [String])] = []
        var codeFiles: [(SessionsBackup.Item, [String])] = []
        for it in m.items {
            guard let c = SessionsRestore.components(it.path) else { throw ArchiveError("The backup names a path that isn't a plain one.") }
            switch it.role {
            case .window: if c.count == 4, c[0] == "window" { windowFiles.append((it, c)) }
            case .transcript: if c.count >= 3, c[0] == "transcripts" { codeFiles.append((it, c)) }
            default: break
            }
        }
        var seen = Set<SeatID>()
        var exportedTaskIDs = Set<String>()                     // the scheduled tasks in the file: their prompts go with them
        for (_, c) in windowFiles {
            if cancel() { throw ArchiveError("Stopped.") }
            let name = c[3]
            if name.hasPrefix("deleted_") || SessionsBackup.isSignIn(name) { continue }
            // the entries by ClaudeFiles' one rule, and the task file; a name like an entry that isn't one is left out, counted
            guard ClaudeFiles.isEntryName(name) || name == "scheduled-tasks.json" else {
                if name.hasPrefix("local_") { po.notEntriesLeftOut += 1; leftOut += 1 }
                continue
            }
            guard let f = reader.file(c) else { leftOut += 1; continue }
            // (one of 64 MB or more is never read: left out and counted like one it can't read, as the preview says)
            guard let raw = SessionsRestore.read(f.fd, size: f.st.st_size) else { close(f.fd); po.unreadableLeftOut += 1; leftOut += 1; continue }
            close(f.fd)
            var body = raw
            if ClaudeFiles.isEntryName(name) {
                // a zip leaves out an entry's connection settings (the encrypted image keeps them); the keys are looked for in what stays
                if let r = EntryConnections.without(raw) {
                    if zip { body = r.data; if r.held > 0 { po.connectionsLeftOut += 1 } }
                } else if !move {
                    // an entry this can't read (UTF-16, a byte-order mark, not an object): it can't be vouched for, and in the image too
                    // its ids couldn't be replaced or its keys found (UTF-16 text hides both); a move keeps it as it is
                    po.unreadableLeftOut += 1; leftOut += 1; continue
                }
            } else if !move, name == "scheduled-tasks.json", EntryConnections.top([UInt8](raw)) == nil {
                po.unreadableLeftOut += 1; leftOut += 1; continue           // the same for a task file it can't read
            }
            if !SecretScan.scan(body).isEmpty {
                if keys == .leaveOut { po.keysLeftOut += 1; continue }
                po.keysKept += 1
            }
            let data = scrubber.data(body)
            // (a move: the account's own folder names, its real ids, so the window finds the entries again after the sign-in)
            let fa = move ? c[1].lowercased() : fp.of(c[1].lowercased()), fo = move ? c[2].lowercased() : fp.of(c[2].lowercased())
            let rel = "window/\(fa)/\(fo)/\(name)"
            try write(data, to: URL(fileURLWithPath: create(rel)))
            items.append(SessionsBackup.Item(role: .window, original: rel, path: rel, bytes: Int64(data.count)))
            cloned += 1
            if seen.insert(SeatID(account: fa, organization: fo)).inserted { seatsOut.append(SeatID(account: fa, organization: fo)) }
            if ClaudeFiles.isEntryName(name) {
                po.entries += 1; counts.sessions += 1
                if !SidebarPlan.flag("isArchived", in: raw) { counts.sidebar += 1 }
            } else if name == "scheduled-tasks.json", let j = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
                let n = (j["scheduledTasks"] as? [Any])?.count ?? 0
                po.tasks += n; counts.tasks += n
                for t in (j["scheduledTasks"] as? [Any]) ?? [] { if let id = (t as? [String: Any])?["id"] as? String { exportedTaskIDs.insert(id) } }
            }
        }
        // 2. the sidebar records and the profile's record
        var hasSidebar = false
        if !windowFiles.isEmpty || m.items.contains(where: { $0.role == .sidebar }), let t = sidebarText {
            let data = scrubber.data(Data(t.utf8))
            if keys == .leaveOut, !SecretScan.scan(data).isEmpty {
                po.keysLeftOut += 1
            } else {
                try write(data, to: URL(fileURLWithPath: create("sidebar/epitaxyPrefs.json")))
                items.append(SessionsBackup.Item(role: .sidebar, original: "sidebar/epitaxyPrefs.json", path: "sidebar/epitaxyPrefs.json", bytes: Int64(data.count),
                                                 part: "preferences.epitaxyPrefs"))
                hasSidebar = true
            }
        }
        // 2b. the window's claude_desktop_config.json, its MCP servers only: filtered by the allowlist again here, so an image made from
        // a backup an older import staged (which kept the whole file) carries nothing else either. Their env values, headers and
        // arguments can hold tokens no key scan recognises, so only the encrypted image carries them; a zip leaves them out and says
        // so. In the image the file is scrubbed like the window's other files (a known address or id becomes its fingerprint) and the
        // leak check reads it like any of them.
        var configLeftOut = m.configLeftOut
        if m.items.contains(where: { $0.role == .config }) {
            let allowed = recordData(SessionsBackup.configPath).flatMap { $0.count <= SessionsBackup.maxConfigBytes ? SessionsBackup.allowlisted($0) : nil }
            if let j = allowed, j.isEmpty {
                configLeftOut = nil                 // nothing on the allowlist: no config item, as for a window with none
            } else if allowed == nil {
                configLeftOut = "it can't be read"; leftOut += 1    // over the cap or not a JSON object: so whichever the container
            } else if zip {
                configLeftOut = "needs the encrypted disk image"; po.configLeftOut = true; leftOut += 1
            } else if let j = allowed, let d = SessionsBackup.configData(j) {
                let data = scrubber.data(d)
                try write(data, to: URL(fileURLWithPath: create(SessionsBackup.configPath)))
                items.append(SessionsBackup.Item(role: .config, original: SessionsBackup.configPath, path: SessionsBackup.configPath, bytes: Int64(data.count), part: SessionsBackup.configPart))
                po.configCarried = true; configLeftOut = nil
            } else {
                configLeftOut = "it can't be read"; leftOut += 1
            }
        }
        if let d = recordData("records/profile.json"), let rec = try? JSONDecoder().decode(SessionsBackup.ProfileRecord.self, from: d) {
            var r = rec
            r.id = "profile"
            r.name = scrubber.name(rec.name)
            r.seat = rec.seat.map { SeatID(account: map($0.account), organization: map($0.organization)) }
            r.standby = rec.standby.enumerated().map { i, s in
                SessionsBackup.ProfileRecord.Standby(id: "standby-\(i + 1)", seat: s.seat.map { SeatID(account: map($0.account), organization: map($0.organization)) })
            }
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let data = try? enc.encode(r) {
                try write(data, to: URL(fileURLWithPath: create("records/profile.json")))
                items.append(SessionsBackup.Item(role: .record, original: "records/profile.json", path: "records/profile.json", bytes: Int64(data.count)))
            }
        }

        // 3. the transcripts: keys decided per session, then copied (the in-use cut up to a full line)
        var unitMembers: [Unit: [(SessionsBackup.Item, [String])]] = [:]
        var markers: [(SessionsBackup.Item, [String])] = []
        var exportedSessions = Set<String>()                          // "<project>/<session>" of every transcript put in the file (by its source name)
        for (it, c) in codeFiles {
            if SessionsBackup.isSignIn((c.last ?? "")) { continue }
            if marker(of: it.path) != nil { markers.append((it, c)); continue }       // decided with its session, below
            if let u = unit(of: it.path) { unitMembers[u, default: []].append((it, c)) }
        }
        var scanned: Int64 = 0
        let totalBytes = max(1, codeFiles.reduce(Int64(0)) { $0 + $1.0.bytes })
        for (u, members) in unitMembers.sorted(by: { ($0.key.project, $0.key.id) < ($1.key.project, $1.key.id) }) {
            if cancel() { throw ArchiveError("Stopped.") }
            var kinds = Set<Secret>()
            for (it, _) in members {
                let path = backupDir.appendingPathComponent(it.path).path
                guard let k = SecretScan.scan(path: path, cancel: cancel, progress: { n in scanned += n; progress(Double(scanned) / Double(totalBytes) * 0.5) }) else {
                    if cancel() { throw ArchiveError("Stopped.") }
                    throw ArchiveError("A transcript couldn't be read to check it for keys (\((it.path as NSString).lastPathComponent)); nothing was made.")
                }
                kinds.formUnion(k)
            }
            if !kinds.isEmpty {
                unitKinds[u] = kinds
                if keys == .leaveOut { keyedUnits.insert(u); if u.isSession { po.keysLeftOut += 1 }; leftOut += members.count; continue }
                if u.isSession { po.keysKept += 1 }
            }
            var counted = false
            for (it, _) in members {
                let src = backupDir.appendingPathComponent(it.path).path
                // the name it gets in the file: a known account id or address in a path (a tool result named for it, a project
                // folder named for an address) becomes its fingerprint, so the file's own names carry nothing known either
                let rel = free(it.path)
                let dst = try create(rel)
                var bytes = it.bytes
                if rel.hasSuffix(".jsonl"), !endsOnLine(src) {
                    // a session still writing: up to its last full line
                    switch copyThroughLastLine(src, dst) {
                    case .some(let n) where n > 0: bytes = n; po.cut += 1
                    default: leftOut += 1; continue
                    }
                } else {
                    switch SessionsBackup.copyOne(src, dst, single: true) {
                    case .cloned, .copied: break
                    case .gone: leftOut += 1; continue
                    case .failed(let why): throw ArchiveError("couldn't copy \((src as NSString).lastPathComponent) (\(why))")
                    }
                }
                items.append(SessionsBackup.Item(role: .transcript, original: rel, path: rel, bytes: bytes))
                cloned += 1; po.bytes += bytes
                let parts = it.path.split(separator: "/").map(String.init)
                if parts.count == 3, parts[2].hasSuffix(".jsonl") { exportedSessions.insert(parts[1] + "/" + String(parts[2].dropLast(".jsonl".count)).lowercased()) }
                if u.isSession, !counted, rel.split(separator: "/").count == 3 { po.sessions += 1; counts.transcripts += 1; counted = true }
            }
        }
        // 3b. Claude Code's retention markers (<session>.desktop-released.json): each travels with its exported transcript and
        // is otherwise left out and counted, never refused (a marker can outlive its transcript)
        for (it, c) in markers {
            if cancel() { throw ArchiveError("Stopped.") }
            guard let mk = marker(of: it.path), exportedSessions.contains(mk.project + "/" + mk.id) else { po.markersLeftOut += 1; leftOut += 1; continue }
            guard let f = reader.file(c) else { po.markersLeftOut += 1; leftOut += 1; continue }
            guard f.st.st_size <= 1 << 20, let raw = SessionsRestore.read(f.fd, size: f.st.st_size) else { close(f.fd); po.markersLeftOut += 1; leftOut += 1; continue }
            close(f.fd)
            if !SecretScan.scan(raw).isEmpty, keys == .leaveOut { po.markersLeftOut += 1; leftOut += 1; continue }
            let data = scrubber.data(raw)
            let mrel = free(it.path)
            try write(data, to: URL(fileURLWithPath: create(mrel)))
            items.append(SessionsBackup.Item(role: .transcript, original: mrel, path: mrel, bytes: Int64(data.count)))
            cloned += 1; po.bytes += Int64(data.count)
        }

        // 3b. Claude Code's setup, one unit at a time (a skill is its whole folder; CLAUDE.md, an included file, an agent, a command … each
        // alone). The key scan decides the plain units; the encrypted image decides the sensitive ones (settings.json, the scripts it
        // points to, the marketplaces), which a zip never carries. No address check and no fingerprint rewriting: it is the operator's
        // own words, like a transcript. Each file is recorded with its size, SHA-256 and whether its owner-execute bit was set.
        var setupNames: [String] = m.setupLeftOut ?? []
        // (a scheduled task's prompt goes with its task whatever the setup row says, and only when its task is in the file)
        let tasksOnly = !setup
        do {
            var members: [Setup.Unit: [SessionsBackup.Item]] = [:]
            for it in m.items where it.role == .setup {
                guard let c = SessionsRestore.components(it.path), c.first == "setup", Setup.pathProblem(Array(c.dropFirst())) == nil else { continue }
                let u = Setup.unit(of: String(it.path.dropFirst(6)))
                if tasksOnly, u.kind != .task { continue }
                if u.kind == .task, !exportedTaskIDs.contains(u.name) { setupNames.append("\(SetupRow.title(u)) (left out with its task)"); leftOut += 1; continue }
                members[u, default: []].append(it)
            }
            // a skill (an agent, a command …) that holds a file a hook or the status line runs is sensitive like the script itself: as
            // the backup recorded them from the live settings.json (a linked one too, which is never carried), else every unit with an
            // executable file
            let holders = hookHeld(m, dir: backupDir)
            var carry: [(Setup.Unit, [SessionsBackup.Item])] = []
            // the units counted in setupKeysKept: one that doesn't go after all (gone while copied, an include left out with what
            // includes it) is taken out of that count again
            var keysKept = Set<Setup.Unit>()
            func notKept(_ u: Setup.Unit) { if keysKept.remove(u) != nil { po.setupKeysKept -= 1 } }
            for (u, list) in members.sorted(by: { $0.key < $1.key }) {
                if cancel() { throw ArchiveError("Stopped.") }
                let sensitive = u.sensitive || holders.contains(u)
                if sensitive, zip { po.setupSensitiveLeftOut.append(u); setupNames.append("\(SetupRow.title(u)) (needs the encrypted disk image)"); leftOut += list.count; continue }
                if !sensitive {
                    var kinds = Set<Secret>()
                    for it in list {
                        guard let k = SecretScan.scan(path: backupDir.appendingPathComponent(it.path).path, cancel: cancel) else {
                            if cancel() { throw ArchiveError("Stopped.") }
                            throw ArchiveError("A setup file couldn't be read to check it for keys (\((it.path as NSString).lastPathComponent)); nothing was made.")
                        }
                        kinds.formUnion(k)
                    }
                    if !kinds.isEmpty {
                        if keys == .leaveOut { po.setupKeysLeftOut += 1; setupNames.append("\(SetupRow.title(u)) (held a key)"); leftOut += list.count; continue }
                        po.setupKeysKept += 1; keysKept.insert(u)
                    }
                }
                carry.append((u, list))
            }
            // an included file goes only with the chain that includes it (CLAUDE.md, or an include or a skill's file that goes too): one
            // whose CLAUDE.md, include or skill was left out (a key, the image) would be an include nothing names, which an import
            // refuses, the whole file with it. The import's own closure decides, over what really landed.
            var landed = Set<String>()
            var gone = false                    // a file went missing while it was copied
            // the folders a file's going left empty go too (an import refuses a folder no manifest names), up to setup/; a folder
            // that still holds something stays (rmdir refuses it)
            func dropEmptyFolders(of path: String) {
                var dir = (path as NSString).deletingLastPathComponent
                let setupDir = (out.path as NSString).appendingPathComponent("setup")
                while dir.hasPrefix(setupDir + "/"), rmdir(dir) == 0 { made.remove(dir); dir = (dir as NSString).deletingLastPathComponent }
            }
            func copyUnit(_ u: Setup.Unit, _ list: [SessionsBackup.Item]) throws {
                var any = false                 // a file of it landed
                for it in list {
                    let src = backupDir.appendingPathComponent(it.path).path
                    let dst = try create(it.path)
                    SessionsExport.beforeSetupCopy?(src)
                    switch SessionsBackup.copyOne(src, dst, single: true) {
                    case .cloned, .copied: break
                    case .gone: leftOut += 1; gone = true; dropEmptyFolders(of: dst); continue
                    case .failed(let why): throw ArchiveError("couldn't copy \((src as NSString).lastPathComponent) (\(why))")
                    }
                    chmod(dst, 0o600)
                    var st = stat()
                    guard lstat(dst, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, let h = Setup.sha(path: dst) else { throw ArchiveError("A setup file couldn't be read back (\((it.path as NSString).lastPathComponent)); nothing was made.") }
                    let rel = String(it.path.dropFirst(6))
                    items.append(SessionsBackup.Item(role: .setup, original: it.path, path: it.path, bytes: Int64(st.st_size), sha: h, exec: (it.exec ?? false) && Setup.execAllowed(rel)))
                    cloned += 1; po.bytes += Int64(st.st_size)
                    landed.insert(rel)
                    any = true
                }
                // every file of it gone while it was copied: not carried, and said so (its files are counted as left out)
                guard any else { setupNames.append("\(SetupRow.title(u)) (gone while it was copied)"); notKept(u); return }
                if u.kind == .task { po.taskPrompts += 1 } else { po.setupUnits.append(u) }
            }
            for (u, list) in carry where u.kind != .include { if cancel() { throw ArchiveError("Stopped.") }; try copyUnit(u, list) }
            let includes = carry.filter { $0.0.kind == .include }
            if !includes.isEmpty {
                let candidates = landed.union(includes.flatMap { $0.1.map { String($0.path.dropFirst(6)) } })
                let reached = Setup.includeClosure(carried: candidates) { rel in
                    SafeFiles.readPlain(backupDir.appendingPathComponent("setup/" + rel).path, max: 4 << 20)
                }
                for (u, list) in includes {
                    if cancel() { throw ArchiveError("Stopped.") }
                    guard reached.contains(u.name) else { setupNames.append("\(SetupRow.title(u)) (left out with what includes it)"); leftOut += list.count; notKept(u); continue }
                    try copyUnit(u, list)
                }
                // a file that went missing while it was copied names nothing in the file: an include only it reached would be one
                // nothing names, which an import refuses, the whole file with it. The closure again, over what really landed, and
                // what it no longer reaches is taken out again.
                if gone {
                    let still = Setup.includeClosure(carried: landed) { rel in
                        SafeFiles.readPlain(backupDir.appendingPathComponent("setup/" + rel).path, max: 4 << 20)
                    }
                    for (u, list) in includes where landed.contains(u.name) && !still.contains(u.name) {
                        for it in list {
                            let path = (out.path as NSString).appendingPathComponent(it.path)
                            if let i = items.firstIndex(where: { $0.role == .setup && $0.path == it.path }) {
                                po.bytes -= items[i].bytes; cloned -= 1; items.remove(at: i)
                            }
                            unlink(path)
                            landed.remove(String(it.path.dropFirst(6)))
                            dropEmptyFolders(of: path)          // its folders, emptied now, go too
                        }
                        po.setupUnits.removeAll { $0 == u }; notKept(u)
                        setupNames.append("\(SetupRow.title(u)) (left out with what includes it)"); leftOut += list.count
                    }
                }
            }
        }

        // 4. the manifest of this part
        let windowBytes = items.filter { $0.role == .window }.reduce(Int64(0)) { $0 + $1.bytes }
        po.bytes += windowBytes + items.filter { $0.role == .sidebar || $0.role == .record || $0.role == .config }.reduce(Int64(0)) { $0 + $1.bytes }
        var mm = SessionsBackup.Manifest(id: m.id, profile: part.profile, kind: .manual, created: m.created, seconds: 0,
                                         accounts: seatsOut.sorted { ($0.account, $0.organization) < ($1.account, $1.organization) }, counts: counts,
                                         window: !items.filter { $0.role == .window }.isEmpty || hasSidebar, transcripts: m.transcripts,
                                         bytes: items.reduce(0) { $0 + $1.bytes }, cloned: cloned, copied: 0, copiedBytes: 0, leftOut: leftOut,
                                         dataDir: "", codeDir: "", items: items, setupLeftOut: setupNames.isEmpty ? nil : Array(Set(setupNames)).sorted(),
                                         configLeftOut: configLeftOut, envBlanked: items.contains { $0.path == "setup/settings.json" } ? m.envBlanked : nil,
                                         secretBlanked: items.contains { $0.path == "setup/settings.json" } ? m.secretBlanked : nil,
                                         secretLeftOut: setup && !zip ? m.secretLeftOut : nil,
                                         secretHooksDropped: items.contains { $0.path == "setup/settings.json" } ? m.secretHooksDropped : nil,
                                         secretRulesDropped: items.contains { $0.path == "setup/settings.json" } ? m.secretRulesDropped : nil)
        mm.version = SessionsBackup.neededVersion(items, move: move)    // the lowest that holds it: 26.11.8 imports a file without format-3 parts
        if move { mm.move = true }
        po.version = mm.version
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try write(try enc.encode(mm), to: URL(fileURLWithPath: create("backup.json")))
        progress(1)
        return (po, ids2)
    }

    /// Whether the file's last byte is a newline (or it is empty).
    static func endsOnLine(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return true }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_size > 0 else { return true }
        var c: UInt8 = 0
        return pread(fd, &c, 1, st.st_size - 1) == 1 && c == 0x0A
    }

    /// A copy of a file up to and including its last newline, made new (never over a file). Returns its length; nil: none
    /// could be made, or the file has no complete line yet (0).
    static func copyThroughLastLine(_ src: String, _ dst: String) -> Int64? {
        let fd = open(src, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_nlink == 1 else { return nil }
        let size = Int64(st.st_size)
        // the last newline, looking back from the end
        var end: Int64 = 0
        var pos = size
        var buf = [UInt8](repeating: 0, count: 64 << 10)
        search: while pos > 0 {
            let n = Int(min(Int64(buf.count), pos))
            pos -= Int64(n)
            guard pread(fd, &buf, n, off_t(pos)) == n else { return nil }
            for i in stride(from: n - 1, through: 0, by: -1) where buf[i] == 0x0A { end = pos + Int64(i) + 1; break search }
        }
        guard end > 0 else { return 0 }
        let out = CreateOnly.open(dst)
        guard out >= 0 else { return nil }
        defer { close(out) }
        var big = [UInt8](repeating: 0, count: 1 << 20)
        var off: Int64 = 0
        while off < end {
            let want = Int(min(Int64(big.count), end - off))
            let n = pread(fd, &big, want, off_t(off))
            guard n > 0 else { unlink(dst); return nil }
            var done = 0
            while done < n {
                let w = big.withUnsafeBytes { Darwin.write(out, $0.baseAddress! + done, n - done) }
                guard w > 0 else { unlink(dst); return nil }
                done += w
            }
            off += Int64(n)
        }
        var times = [st.st_atimespec, st.st_mtimespec]
        futimens(out, &times)
        return end
    }

    /// The first thing in a file under `root` (other than transcripts) that a made export must not hold, else nil: an id or an
    /// address cl_audit knows (`ids`, `emails`: every profile's accounts and the window's folder names; the scrub replaced
    /// them, so any left is a bug), or a private key. Any other id, and any other address, is content, as in a transcript.
    /// A name is looked for as written, with the text's own line breaks and spaces taken out (one broken across lines), and, in
    /// JSON, in each decoded key and string (one written with `@` or `\/`).
    /// It stops the export with a message; nothing is stripped silently.
    static func leak(in root: URL, ids: Set<String>, emails: [String]) -> String? {
        let fm = FileManager.default
        guard let walk = fm.enumerator(atPath: root.path) else { return nil }
        var files: [String] = []
        var inTranscripts: [String] = []                              // their contents are the user's words; their NAMES are looked at
        // Claude Code's setup (profiles/pN/setup/…, and only there) is the operator's own words too, copied as they are: no address or id
        // check on it, and that includes the NAMES of its files and folders (a skill called for an id isn't looked at, unlike a transcript's
        // name); nothing else is written under that path: a window or sidebar file there would be looked at like any other
        let setupRoot = try! NSRegularExpression(pattern: "^profiles/p[0-9]+/setup/")
        for case let rel as String in walk {
            // (a move's side files are the user's words like a transcript: their names are looked at, their contents were key-scanned)
            if rel.contains("transcripts/") || rel == SideFiles.dirName || rel.hasPrefix(SideFiles.dirName + "/") { inTranscripts.append(rel) }
            else if setupRoot.firstMatch(in: rel, range: NSRange(rel.startIndex..., in: rel)) != nil { continue }
            else { files.append(rel) }
        }
        let wantedIDs = ids.map { $0.lowercased() }.filter { !$0.isEmpty }
        let wantedMails = emails.map { $0.lowercased() }.filter { !$0.isEmpty }
        func joined(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !$0.properties.isWhitespace })) }
        /// by scalars (literal), not by characters: a combining mark or joiner right after a name doesn't hide it
        func has(_ t: String, _ n: String) -> Bool { (t as NSString).range(of: n, options: .literal).location != NSNotFound }
        /// "an account id" / "an address" when the text holds one of the known, else nil
        func held(_ s: String) -> String? {
            let low = s.lowercased()
            for pass in 0..<2 {
                let t = pass == 0 ? low : joined(low)
                if wantedIDs.contains(where: { has(t, $0) }) { return "an account id" }
                if wantedMails.contains(where: { has(t, $0) }) { return "an address" }
            }
            return nil
        }
        // the folder the archive holds everything in: its name can carry an address as a file name writes it ("bob-example.com")
        let topLow = root.lastPathComponent.lowercased()
        if wantedIDs.contains(where: { has(topLow, $0) }) { return "an account id in the name of the export's folder" }
        if wantedMails.contains(where: { has(topLow, $0) || has(topLow, plainFileName($0).lowercased()) }) { return "an address in the name of the export's folder" }
        for rel in inTranscripts {
            let low = rel.lowercased()
            if wantedIDs.contains(where: { has(low, $0) }) { return "an account id in the name of \((rel as NSString).lastPathComponent)" }
            if wantedMails.contains(where: { has(low, $0) || has(low, plainFileName($0).lowercased()) }) { return "an address in the name of \((rel as NSString).lastPathComponent)" }
        }
        for rel in files {
            let path = (root.path as NSString).appendingPathComponent(rel)
            let name = (rel as NSString).lastPathComponent
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            // a file too big to look through can't be vouched for: refused, not skipped
            guard st.st_size < 64 << 20, let d = fm.contents(atPath: path) else { return "\(name), which is too big (or unreadable) to be checked" }
            if let what = held(rel) { return "\(what) in the name of \(name)" }
            let text = String(decoding: d, as: UTF8.self)
            if let what = held(text) { return "\(what) in \(name)" }
            if SecretScan.privateKeyMention(text) { return "a private key in \(name)" }
            if let j = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) {
                var found: String?
                func visit(_ v: Any) {
                    if found != nil { return }
                    if let o = v as? [String: Any] {
                        for (k, x) in o { if let what = held(k) { found = what; return }; visit(x) }
                    } else if let a = v as? [Any] {
                        for x in a { visit(x) }
                    } else if let s = v as? String, let what = held(s) { found = what }
                }
                visit(j)
                if let what = found { return "\(what) (written in a form the scrub didn't take out) in \(name)" }
            } else if let what = held(unescaped(text)) {
                // not JSON the parser takes (an unpaired surrogate, say): the escapes are read here by hand
                return "\(what) (written in a form the scrub didn't take out) in \(name)"
            }
        }
        return nil
    }

    /// A text with its JSON escapes read: `\uXXXX` (a surrogate pair as one character, an unpaired one as nothing), `\/`, `\n` and the like.
    static func unescaped(_ s: String) -> String {
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        func hex4(_ at: Int) -> UInt32? {
            guard at + 4 <= u.count else { return nil }
            var v: UInt32 = 0
            for k in 0..<4 { guard let h = Character(u[at + k]).hexDigitValue else { return nil }; v = v * 16 + UInt32(h) }
            return v
        }
        while i < u.count {
            guard u[i] == "\\", i + 1 < u.count else { out.append(u[i]); i += 1; continue }
            let c = u[i + 1]
            switch c {
            case "u":
                guard let v = hex4(i + 2) else { out.append(u[i]); i += 1; continue }
                i += 6
                if (0xD800...0xDBFF).contains(v), i + 6 <= u.count, u[i] == "\\", u[i + 1] == "u", let lo = hex4(i + 2), (0xDC00...0xDFFF).contains(lo) {
                    i += 6
                    if let sc = Unicode.Scalar(0x10000 + ((v - 0xD800) << 10) + (lo - 0xDC00)) { out.append(sc) }
                } else if let sc = Unicode.Scalar(v) { out.append(sc) }          // (an unpaired surrogate is none)
            case "n", "t", "r", "b", "f": out.append(" "); i += 2
            case "/", "\"", "\\": out.append(c); i += 2
            default: out.append(u[i]); i += 1
            }
        }
        return String(out)
    }
}
