// CodeCleanup: how long Claude Code keeps its transcripts, as the user's own settings.json says it, and the one edit cl_audit makes there.
// What the clean-up then does to a session, the organisation's settings included, is Retention.swift's.

import Foundation
import os

/// `cleanupPeriodDays` in <Claude Code folder>/settings.json (Claude Code deletes the transcripts of sessions from the
/// terminal after that many days; 30 when it isn't set; ones from the Claude window it keeps, see Retention.swift).
/// settings.json is the operator's: it is only ever changed by replacing that one number
/// (or adding the key to a file that has the usual form), and anything else is refused with the file left as it was.
enum CodeCleanup {
    static let key = SettingsFile.key, desktopKey = SettingsFile.desktopKey
    static let standard = 30
    /// A check's seam: runs just before the swap, to change the file at the worst moment.
    /// (Copied out of its lock before it runs.)
    static var beforeSwap: (() -> Void)? {
        get { beforeSwapHeld.withLockUnchecked { $0 } }
        set {
            let old = beforeSwapHeld.withLockUnchecked { held -> (() -> Void)? in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let beforeSwapHeld = OSAllocatedUnfairLock<(() -> Void)?>(uncheckedState: nil)
    static let byHand = "settings.json has a form cl_audit doesn't edit; set cleanupPeriodDays there by hand."

    static func file(_ codeDir: String) -> String { (expand(codeDir) as NSString).appendingPathComponent("settings.json") }

    /// What the file says: the days (30 when there is no file or no key), or why it isn't known (a file that can't be
    /// read or isn't a JSON object, a value that isn't a whole number).
    static func read(codeDir: String) -> (days: Int?, problem: String?) {
        let s = userState(codeDir: codeDir)
        return (s.problem == nil ? (s.days ?? standard) : nil, s.problem)
    }

    static func days(codeDir: String) -> Int? { read(codeDir: codeDir).days }

    // MARK: sessions from the Claude window (read only; the organisation's managed settings are ManagedSettings in Retention.swift)

    /// What the user's own settings.json holds about the two keys (Claude Code ignores desktopSessionCleanupPeriodDays in
    /// project and local settings). A key that is there but isn't a whole number is `…Invalid`; a file that can't be read or
    /// isn't a JSON object is `unreadable`. Claude Code skips its clean-up in both cases (Retention.swift).
    /// The file is read bounded (2 MiB), without blocking, and only when it is a plain file. One that isn't there (a link to
    /// nowhere included: Claude Code takes ENOENT as no file) and one that isn't a plain file (a folder, a FIFO) say nothing:
    /// the defaults apply.
    struct UserState: Equatable {
        var days: Int?                      // cleanupPeriodDays; nil: not there, or invalid
        var daysPresent = false, daysInvalid = false
        var desktop: Int?                   // desktopSessionCleanupPeriodDays (0: no cap); nil: not there, or invalid
        var desktopPresent = false, desktopInvalid = false
        var unreadable = false
        /// Why cleanupPeriodDays can't be told from the file (unreadable, not an object, an invalid value); nil: it can.
        var problem: String?
    }

    static let maxSettingsBytes = 2 * 1024 * 1024

    static func userState(codeDir: String) -> UserState {
        var s = UserState()
        let d: Data
        switch SettingsFile.raw(file(codeDir), max: maxSettingsBytes) {
        case .absent, .irregular: return s
        case .bad: s.unreadable = true; s.problem = "settings.json can't be read."; return s
        case .data(let x): d = x
        }
        let j: [String: Any]
        switch parse(d) {
        case .blank: return s
        case .invalid, .notObject: s.unreadable = true; s.problem = "settings.json isn't a JSON object."; return s
        case .object(let o): j = o
        }
        if let v = j[key] {
            s.daysPresent = true
            if let n = whole(v) { s.days = n } else { s.daysInvalid = true; s.problem = "cleanupPeriodDays in settings.json isn't a valid number." }
        }
        if let v = j[desktopKey] { s.desktopPresent = true; if let n = whole(v, zero: true) { s.desktop = n } else { s.desktopInvalid = true } }
        return s
    }

    // MARK: reading a settings file the way Claude Code does (SettingsFile)

    typealias Parsed = SettingsFile.Parsed
    static func whole(_ v: Any?, zero: Bool = false) -> Int? { SettingsFile.whole(v, zero: zero) }
    static func text(_ data: Data) -> String { SettingsFile.text(data) }
    static func isBlank(_ d: Data) -> Bool { SettingsFile.isBlank(d) }
    static func parse(_ data: Data) -> Parsed { SettingsFile.parse(data) }
    static func valid(_ b: [UInt8]) -> Bool { SettingsFile.valid(b) }

    // MARK: writing the days

    /// Writes the days, keeping everything else byte for byte. A settings.json that is a link is written where it points
    /// (a link to nowhere is refused). The file is replaced atomically and keeps its permissions; if it changed since it
    /// was read, nothing is written. It is made when the folder is there and it isn't (never over a file that appeared
    /// meanwhile); a folder that isn't there is never made. Throws why not, with the file left as it was.
    static func set(_ days: Int, codeDir: String) throws {
        let fm = FileManager.default
        let dir = expand(codeDir)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { throw BackupError("The Claude Code folder isn't there.") }
        let link = file(codeDir)
        var st = stat()
        var target = link
        var before: Data?
        var stamp: (ino: UInt64, sec: Int, nsec: Int, size: Int64)?
        if lstat(link, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                guard let real = realpath(link, nil) else { throw BackupError("settings.json is a link to nowhere; it is left as it is.") }
                target = String(cString: real); free(real)
            }
            var ts = stat()
            guard stat(target, &ts) == 0, (ts.st_mode & S_IFMT) == S_IFREG else { throw BackupError("settings.json isn't a plain file; it is left as it is.") }
            guard let d = fm.contents(atPath: target) else { throw BackupError("settings.json can't be read; it is left as it is.") }
            before = d
            stamp = (UInt64(ts.st_ino), ts.st_mtimespec.tv_sec, ts.st_mtimespec.tv_nsec, Int64(ts.st_size))
            st = ts
        }
        let blank = before.map(isBlank) ?? true
        let new: Data
        if blank {
            new = Data("{\n  \"\(key)\": \(days)\n}\n".utf8)                    // no file, or an empty one: the usual form
        } else {
            new = try edited(before!, days: days)
        }
        // a temp file beside it, with the permissions it had
        let tmp = (target as NSString).deletingLastPathComponent + "/.settings.json.\(UUID().uuidString).tmp"
        let mode = before == nil ? 0o600 : Int(st.st_mode & 0o7777)
        guard fm.createFile(atPath: tmp, contents: new, attributes: [.posixPermissions: NSNumber(value: mode)]) else {
            throw BackupError("settings.json can't be written in \(tilde((target as NSString).deletingLastPathComponent)).")
        }
        beforeSwap?()
        // just before the swap: still the file that was read? (Claude Code writes this file too)
        if let stamp, let before {
            var now = stat()
            let same = stat(target, &now) == 0 && UInt64(now.st_ino) == stamp.ino && now.st_mtimespec.tv_sec == stamp.sec
                && now.st_mtimespec.tv_nsec == stamp.nsec && Int64(now.st_size) == stamp.size && fm.contents(atPath: target) == before
            guard same else { unlink(tmp); throw BackupError("settings.json changed meanwhile; try again.") }
            guard rename(tmp, target) == 0 else { unlink(tmp); throw BackupError("settings.json couldn't be replaced.") }
        } else {
            // a file made meanwhile is never replaced
            guard CreateOnly.rename(tmp, to: target) else { unlink(tmp); throw BackupError("settings.json changed meanwhile; try again.") }
        }
    }

    /// The old text with only the number changed, or the key added right after the opening brace: only for a JSON object
    /// with the key once at its top level as a plain whole number (or not at all, and nowhere deeper). Anything else is
    /// refused, and so is a file Claude Code can't read (`parse`: a trailing comma, UTF-16BE…) and one that isn't valid UTF-8
    /// byte for byte (UTF-16LE, a stray byte): only UTF-8 bytes are spliced. The edit is made on the bytes: everything before
    /// and after the number (or the insertion point) is the old file's, a byte order mark and CRLF line ends included;
    /// checked, with the result read back as the old object with that one key set.
    static func edited(_ old: Data, days: Int) throws -> Data {
        guard case .object(let obj) = parse(old) else { throw BackupError("settings.json isn't a JSON object; it is left as it is.") }
        let bytes = [UInt8](old)
        let text = String(decoding: bytes, as: UTF8.self)
        guard Array(text.utf8) == bytes, !(bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) else { throw BackupError(byHand) }
        func offset(_ i: String.Index) -> Int { text.utf8.distance(from: text.utf8.startIndex, to: i) }
        var expected = obj
        expected[key] = days
        let scan = SettingsFile.scanKeys(text)
        if obj[key] != nil, scan.top.isEmpty { throw BackupError(byHand) }    // there, but not under its plain name
        if scan.members.filter({ $0.name == key }).count != scan.top.count { throw BackupError(byHand) }   // also under an escaped name
        let span: Range<Int>, fresh: [UInt8]                                // the old bytes replaced, and what replaces them
        switch (scan.top.count, scan.anywhere) {
        case (1, 1):
            let v = scan.top[0]
            guard String(text[v]).range(of: #"^-?[0-9]+$"#, options: .regularExpression) != nil else { throw BackupError(byHand) }
            span = offset(v.lowerBound)..<offset(v.upperBound)
            fresh = Array("\(days)".utf8)
        case (0, 0):
            guard let open = scan.open else { throw BackupError(byHand) }
            let at = offset(open) + 1
            let empty = text[text.index(after: open)...].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("}")
            let nl = text.contains("\r\n") ? "\r\n" : "\n"
            span = at..<at
            fresh = Array((nl + "  \"\(key)\": \(days)" + (empty ? nl : ",")).utf8)
        default:
            throw BackupError(byHand)                                    // nested too, or twice at the top level
        }
        let out = Array(bytes[..<span.lowerBound]) + fresh + Array(bytes[span.upperBound...])
        // the bytes around the edit are the old file's, exactly
        guard out.count == bytes.count - span.count + fresh.count,
              Array(out[..<span.lowerBound]) == Array(bytes[..<span.lowerBound]),
              Array(out[(span.lowerBound + fresh.count)...]) == Array(bytes[span.upperBound...]) else { throw BackupError(byHand) }
        let d = Data(out)
        guard case .object(let back) = parse(d), (back as NSDictionary).isEqual(to: expected) else { throw BackupError(byHand) }
        return d
    }

    /// The choices of Keep for: Claude Code's default, 90 days, a year.
    static let choices: [(days: Int, words: String)] = [(30, "30 days (Claude Code's default)"), (90, "90 days"), (365, "A year")]

    static func words(_ days: Int?) -> String {
        guard let days else { return "unknown" }
        return choices.first { $0.days == days }?.words ?? (days == 1 ? "1 day" : "\(days) days")
    }
}
