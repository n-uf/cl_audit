// SessionsSupport: what the flows that copy, move or write a profile's sessions share (SessionsBackup, SessionsSide, SessionsRepoint,
// SessionsRestore, Setup, DefaultProfile): their errors and the preference store, a page's words, reading and copying one file without
// following a link, a folder tree opened by descriptors, the names of receipts, and what a Code-tab entry and a transcript say. It names
// none of those flows, so each of them can stand on it without reaching the others.

import CryptoKit
import Foundation
import os
import ProfileCore

struct RestoreError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

struct BackupError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

/// Where the preferences live: the app's (UserDefaults), or, in a check, a dictionary (UserDefaults writes to the real
/// ~/Library/Preferences whatever the throwaway home is).
protocol PrefStore: AnyObject {
    func string(forKey: String) -> String?
    func int(forKey: String) -> Int?
    func set(_ value: Any?, forKey: String)
    /// The value as stored (a Bool, a number, a string), nil when none is.
    func object(forKey: String) -> Any?
}
extension UserDefaults: PrefStore {
    func int(forKey key: String) -> Int? { object(forKey: key) as? Int }
}

/// The profile a backup goes to: its window's data folder, its Claude Code folder and the account its window works on.
struct SessionsTarget: Equatable {
    var profile: String
    var dataDir: String                 // expanded; "" when the profile has no window of its own
    var codeDir: String                 // expanded
    var inUse: SeatID?                  // the account whose folder missing entries go to; nil: none known
    /// Every account of the profile (in use and standing by): a move's entries and task files go back into their own account's
    /// folder when it is one of these (SessionsMove.swift).
    var seats: [SeatID] = []

    init(profile: String, dataDir: String, codeDir: String, inUse: SeatID?, seats: [SeatID] = []) {
        self.profile = profile
        self.dataDir = dataDir.isEmpty ? "" : expand(dataDir)
        self.codeDir = expand(codeDir)
        func valid(_ s: SeatID) -> Bool { ClaudeFiles.isUUID(s.account) && ClaudeFiles.isUUID(s.organization) }
        self.inUse = inUse.flatMap { valid($0) ? $0 : nil }
        self.seats = seats.filter(valid)
    }

    /// The folder a move's entry (or task file) from account folder `from` goes to: its own, when that account is the profile's;
    /// else the account in use's, as for any import.
    func folder(for from: SeatID, move: Bool) -> SeatID? {
        if move, seats.contains(where: { $0.sameIgnoringCase(from) }) { return from }
        return inUse
    }
}

/// One backup: a profile's folder under a place (General ▸ Backups, or the place a receipt recorded). What reads it and where it is on
/// the disk is SessionsBackup's (SessionsBackupStore.swift).
struct SessionsBackupRef: Equatable {
    var profile: String
    var id: String
    var place: URL
}

/// What a restore would write, as far as a re-point asks: each file's path inside the backup, as its names (SessionsRestore.Plan).
protocol StagedFiles {
    var stagedEntries: [[String]] { get }
    var stagedTranscripts: [[String]] { get }
}

enum SessionsSupport {
    // MARK: words

    /// Text from a file shown on a page as one plain line: no control characters (a newline would fake another line), no bidi or
    /// direction marks (they would turn a line around), no line or paragraph separators; cut to `max` characters.
    static func oneLine(_ s: String, max: Int) -> String {
        // (also zero-width characters and tag characters: they show nothing and only pad or disguise a name)
        let bidi: Set<UInt32> = [0x061C, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2060, 0x2066, 0x2067, 0x2068, 0x2069, 0x2028, 0x2029, 0xFEFF]
        let kept = s.unicodeScalars.filter { u in !(u.value < 32 || (0x7F...0x9F).contains(u.value) || bidi.contains(u.value) || (0xE0000...0xE007F).contains(u.value)) }
        return String(String.UnicodeScalarView(kept.prefix(max)))
    }

    /// A number and its unit never split over two lines.
    static func tight(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "\u{00A0}") }

    static func sizeWords(_ bytes: Int64) -> String { tight(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }

    /// "5 Nov 18:40" (with the year when it isn't this one); day, month and time stay together.
    static func dateWords(_ d: Date, now: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.component(.year, from: d) == Calendar.current.component(.year, from: now) ? "d MMM HH:mm" : "d MMM yyyy HH:mm"
        return tight(f.string(from: d))
    }

    // MARK: names

    static func plainName(_ s: String) -> Bool {
        !s.isEmpty && s != "." && s != ".." && !s.contains("/") && !s.contains("\0") && s.utf8.count <= 255
    }

    /// The names of `path` under `base`, each a plain one (no ".", "..", empty).
    static func relative(_ path: String, under base: String) -> [String]? {
        guard path.hasPrefix(base + "/") else { return nil }
        let c = path.dropFirst(base.count + 1).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return !c.isEmpty && c.allSatisfy(plainName) ? c : nil
    }

    /// A receipt's id: when, a short random part, whose (SwitchLedger's form).
    static func receiptID(_ d: Date, _ profile: String) -> String { SwitchLedger.receiptID(d, profile) }
    @Sendable static func validReceiptID(_ s: String) -> Bool { plainName(s) && !s.hasPrefix(".") && s.range(of: #"^[0-9]{8}-[0-9]{6}-[0-9a-f]{4}-.+$"#, options: .regularExpression) != nil }

    // MARK: the sessions that run

    /// A check's seam: the session ids Claude Code processes were started with (nil: it couldn't be told). Limits: a session
    /// resumed from its own picker, or with --continue, isn't named there; the transcript's age covers it (`recent`).
    static var runningSessions: () -> Set<String>? {
        get { runningHeld.withLockUnchecked { $0 } }
        set {
            let old = runningHeld.withLockUnchecked { held -> () -> Set<String>? in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let runningHeld = OSAllocatedUnfairLock<() -> Set<String>?>(uncheckedState: { Processes.sessionsOnCommandLines() })
    /// A transcript changed in the last two minutes counts as held (a session resumed without its id on the command line).
    static let recent: TimeInterval = 120

    // MARK: one file

    enum Copied { case cloned, copied, gone, failed(String) }

    /// One file: cloned, else (another volume, or a file system without clones) copied for real. It is opened without
    /// following links and looked at through that open file (a plain file; with `single`, one with no other hard link),
    /// then cloned or copied from that file itself, so a link swapped in after it was looked at is never followed: the
    /// file is left out (.gone). Never over a file.
    static func copyOne(_ src: String, _ dst: String, single: Bool) -> Copied {
        let fd = open(src, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return .gone }                              // gone, or a link now
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, !(single && st.st_nlink > 1) else { return .gone }
        if fclonefileat(fd, AT_FDCWD, dst, 0) == 0 { return .cloned }
        var e = errno
        if e == ENOTSUP || e == EXDEV || e == EINVAL {
            let out = CreateOnly.open(dst)
            guard out >= 0 else { return .failed(String(cString: strerror(errno))) }
            defer { close(out) }
            if fcopyfile(fd, out, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 { return .copied }
            e = errno
            unlink(dst)
        }
        return .failed(String(cString: strerror(e)))
    }

    /// `.differs`: something is there under the name that isn't the backup's file (or isn't plainly ours): left as it is.
    enum Cloned { case created(String), exists, differs, failed(String) }

    /// A transcript (or other file of Claude Code's) brought back as a clone of the backup's file, or a real copy when the
    /// backup is on another volume; the name must be free. What landed is looked at through its own descriptor (a plain
    /// file, one link, the backup's size, the hash the caller expects); only then does it get the backup's modification
    /// time, through that descriptor. If it isn't what it should be, it is NEVER deleted by name: a running Claude Code
    /// session may have appended to it since the clone was made. `.differs` says so.
    static func cloneNew(from src: Int32, st: stat, expected: String?, _ dir: Int32, _ name: String, mode: mode_t? = nil) -> Cloned {
        var landed: Int32
        // CLONE_NOFOLLOW matters: without it a link standing at the name (even one to nowhere) is followed and the clone is
        // made where it points (found by a check with a dangling link); with it the name counts as taken (EEXIST)
        if fclonefileat(src, dir, name, UInt32(CLONE_NOFOLLOW)) == 0 {
            landed = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard landed >= 0 else { return .differs }
        } else {
            let e = errno
            if e == EEXIST { return .exists }
            guard e == ENOTSUP || e == EXDEV || e == EINVAL else { return .failed(String(cString: strerror(e))) }
            landed = CreateOnly.open(name, in: dir, readable: true)
            guard landed >= 0 else { return errno == EEXIST ? .exists : .failed(String(cString: strerror(errno))) }
            if fcopyfile(src, landed, nil, copyfile_flags_t(COPYFILE_ALL)) != 0 {
                // our own, made a moment ago by this descriptor and nothing else: taken away only if the name is still that file
                var a = stat(), b = stat()
                if fstat(landed, &a) == 0, fstatat(dir, name, &b, AT_SYMLINK_NOFOLLOW) == 0, a.st_ino == b.st_ino, a.st_dev == b.st_dev { unlinkat(dir, name, 0) }
                close(landed)
                return .failed("couldn't copy it")
            }
        }
        defer { close(landed) }
        if mode != nil, fchmod(landed, 0o600) != 0 { return .differs }       // (setup: nothing for group or other from the first moment; the execute bit only after the look below)
        var now = stat()
        guard fstat(landed, &now) == 0, (now.st_mode & S_IFMT) == S_IFREG, now.st_nlink == 1, now.st_size == st.st_size,
              let hash = sha(fd: landed), expected == nil || hash == expected else { return .differs }
        // an explicit mode (setup: 0600 or 0700, never setuid/setgid/sticky, nothing for group or other) set on the descriptor of what
        // this call just made and has now looked at (a plain file, one link, the backup's size and hash), never by name and never
        // before that look
        if let mode, mode == 0o600 || mode == 0o700, fchmod(landed, mode) != 0 { return .differs }
        var times = [st.st_atimespec, st.st_mtimespec]
        futimens(landed, &times)
        return .created(hash)
    }

    /// Whether two JSON objects hold the same keys and values (the bytes may differ: a dictionary writes its keys in any order).
    static func sameJSON(_ a: Data, _ b: Data) -> Bool {
        guard let x = try? JSONSerialization.jsonObject(with: a) as? NSDictionary, let y = try? JSONSerialization.jsonObject(with: b) as? NSDictionary else { return false }
        return x.isEqual(to: y)
    }

    static func read(_ fd: Int32, size: off_t) -> Data? {
        guard size >= 0, size <= 64 << 20 else { return nil }            // an entry or a records file: never huge
        var data = Data(count: Int(size))
        let n = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress, Int(size), 0) }
        return n == Int(size) ? data : nil
    }

    static func sha(fd: Int32) -> String? {
        var h = SHA256()
        var buf = [UInt8](repeating: 0, count: 1 << 20)
        var off: off_t = 0
        while true {
            let n = pread(fd, &buf, buf.count, off)
            if n < 0 { return nil }
            if n == 0 { break }
            h.update(data: buf[0..<n])
            off += off_t(n)
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: folders

    /// A folder tree's directories, opened one name at a time without following a link (made when asked to).
    final class Tree {
        /// `.dir`: the folder's descriptor, which the caller closes.
        enum Dir { case dir(Int32), absent, blocked }
        let path: String
        private let base: Int32
        private(set) var made: [String] = []        // folders this run made, absolute, in order
        /// Told the folder's path just before it is made (so a crash leaves it written down) and again if it then wasn't.
        var willMake: ((String) -> Void)?
        var madeFailed: ((String) -> Void)?

        /// The top folder itself is opened as given (it is where the user keeps it); nothing below it may be a link.
        init?(path: String) {
            let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY)
            guard fd >= 0 else { return nil }
            self.path = path; base = fd
        }
        deinit { close(base) }

        /// Opened afresh each time (a few openat calls): a long list of projects never holds descriptors open.
        func dir(_ comps: [String], create: Bool) -> Dir {
            var cur = dup(base)
            guard cur >= 0 else { return .blocked }
            for (i, c) in comps.enumerated() {
                var f = openat(cur, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                if f < 0 {
                    let why = errno
                    guard why == ENOENT else { close(cur); return .blocked }              // a link, a file, or no access
                    guard create else { close(cur); return .absent }
                    let abs = (path as NSString).appendingPathComponent(comps[0...i].joined(separator: "/"))
                    willMake?(abs)
                    if mkdirat(cur, c, 0o700) == 0 { made.append(abs) }
                    else {
                        let e = errno                                                                   // before the callback can change it
                        madeFailed?(abs)
                        if e != EEXIST { close(cur); return .blocked }                                  // made meanwhile by someone else: not ours
                    }
                    f = openat(cur, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                    guard f >= 0 else { close(cur); return .blocked }
                }
                close(cur); cur = f
            }
            return .dir(cur)
        }
    }

    /// The window's Code-tab list as it is now: entries by name across every account folder, deleted markers by session
    /// id, which accounts have a task file. Links are never followed.
    struct WindowNow {
        var entries: [String: [String]] = [:]       // "local_<id>.json" → the paths (one per account folder that has it)
        var deleted = Set<String>()                 // session ids (lower case) with a deleted_ marker in any folder
        var hasTasks = Set<SeatID>()

        static func read(_ dataDir: String) -> WindowNow {
            var w = WindowNow()
            let fm = FileManager.default
            // the account/organisation folders and their entries by ClaudeFiles' rule; the deleted_ markers and the task list beside
            for s in ClaudeFiles.sessionScopes(dataDir: dataDir) {
                // names are compared case-insensitively (the Mac's disks ignore case)
                for e in ClaudeFiles.sessionEntries(in: s.path) { w.entries[e.name.lowercased(), default: []].append((s.path as NSString).appendingPathComponent(e.name)) }
                for name in ((try? fm.contentsOfDirectory(atPath: s.path)) ?? []).sorted() {
                    var st = stat()
                    guard lstat((s.path as NSString).appendingPathComponent(name), &st) == 0 else { continue }
                    if name.hasPrefix("deleted_") { w.deleted.insert(String(name.dropFirst("deleted_".count)).lowercased()); continue }
                    if (st.st_mode & S_IFMT) == S_IFREG, name == "scheduled-tasks.json" { w.hasTasks.insert(SeatID(account: s.account, organization: s.organization)) }
                }
            }
            return w
        }
    }

    // MARK: what a transcript and a Code-tab entry say

    static let maxTranscript: Int64 = 2 << 30
    static let maxEntry = 1 << 20
    static let maxPath = 4096

    /// A path that can be used as a folder: absolute, no control characters, no ".", ".." or empty parts, at most 4096 characters.
    static func clean(_ p: String) -> Bool {
        guard p.hasPrefix("/"), p.utf8.count <= maxPath, !p.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || (0x80...0x9F).contains($0.value) }) else { return false }
        if p == "/" { return true }
        let parts = p.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// The project folder a recorded cwd belongs to: a Claude Code worktree (<project>/.claude/worktrees/<name>) is cut to its project.
    static func projectFolder(of cwd: String) -> String {
        if let r = cwd.range(of: "/.claude/worktrees/") {
            let base = String(cwd[..<r.lowerBound])
            if !base.isEmpty { return base }
        }
        return cwd
    }

    /// One Code-tab entry, read and checked (1 MB cap, a JSON object).
    struct EntryFacts {
        var cli: String
        var title: String?
        var cwd: String?
        var originCwd: String?
        var worktreePath: String?
    }

    static func entryFacts(_ d: Data) -> EntryFacts? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let cli = j["cliSessionId"] as? String, ClaudeFiles.isUUID(cli) else { return nil }
        func path(_ k: String) -> String? { (j[k] as? String).flatMap { clean($0) ? $0 : nil } }
        let title = (j["title"] as? String).map { oneLine($0, max: 80) }.flatMap { $0.isEmpty ? nil : $0 }
        return EntryFacts(cli: cli.lowercased(), title: title, cwd: path("cwd"), originCwd: path("originCwd"), worktreePath: path("worktreePath"))
    }

    /// The first cwd a transcript names (its first 64 KB), when it is a clean path.
    static func recordedCwd(_ transcript: String) -> String? {
        guard let c = ExportCommon.cwd(inTranscript: transcript), clean(c) else { return nil }
        return c
    }
}
