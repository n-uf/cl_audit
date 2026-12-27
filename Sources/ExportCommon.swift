// ExportCommon: what an export and an import share and neither owns: the error both throw, fingerprints, the running of
// macOS's own tools (ditto, hdiutil), a Code-tab entry's connection settings, and the small readers of names and transcripts.
// A leaf: it names no engine (backup, restore, export, import) and none of their preferences, so each of them can use it without a
// cycle.

import CryptoKit
import Foundation
import os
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

// MARK: - running macOS's own tools

enum Tool {
    struct Output {
        var status: Int32
        var out: String
        var err: String
        var cancelled: Bool
    }

    /// The tools running now (ditto, hdiutil): cl_audit quitting stops them (SIGTERM) so none goes on writing without it.
    private static let running = OSAllocatedUnfairLock<Set<pid_t>>(initialState: [])

    static func killAll() {
        for p in running.withLock({ $0 }) { kill(p, SIGTERM) }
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
        defer { if pid != 0 { running.withLock { [pid] in _ = $0.remove(pid) } } }
        guard let r = Runs.Runner.run(Runs.Program(exe, args, environment: env, folder: .inherited, input: stdin, timeout: .infinity,
                                                   grace: .infinity, keepOutput: true, keepErrors: true, drain: .infinity),
                                      poll: { cancel() || poll() },
                                      started: { p in pid = p; running.withLock { _ = $0.insert(p) } }) else { return nil }
        func text(_ d: Data) -> String {
            var s = String(decoding: d, as: UTF8.self)
            if let secret, !secret.isEmpty { s = s.replacingOccurrences(of: secret, with: "…") }
            return s
        }
        return Output(status: r.status, out: text(r.output), err: text(r.errors), cancelled: r.stopped)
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

// MARK: - what the engines share

/// Whether an export keeps the sessions and files that hold a key.
enum ExportKeys { case leaveOut, keep }

enum ExportCommon {
    // The hdiutil an encrypted export runs, and the one an import mounts it with. Only a test build (compiled with
    // -D CL_AUDIT_TESTING) can put a stand-in there (one that fails the first try); in the shipped app it is a constant, so
    // the export password only ever goes to the system's.
    #if CL_AUDIT_TESTING
    private static let hdiutil = OSAllocatedUnfairLock<String>(initialState: "/usr/bin/hdiutil")
    static var hdiutilPath: String {
        get { hdiutil.withLock { $0 } }
        set { hdiutil.withLock { $0 = newValue } }
    }
    #else
    static let hdiutilPath = "/usr/bin/hdiutil"
    #endif

    /// The session id in a retention marker's file name: "<id>.desktop-released.json" (lowercased), else nil.
    static func markerID(_ leaf: String) -> String? {
        let suffix = ".desktop-released.json"
        guard leaf.count > suffix.count, leaf.lowercased().hasSuffix(suffix) else { return nil }
        let id = String(leaf.dropLast(suffix.count)).lowercased()
        return id.contains("/") ? nil : id
    }

    /// The folder a transcript's first lines say it ran in.
    static func cwd(inTranscript path: String) -> String? {
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var buf = [UInt8](repeating: 0, count: 64 << 10)
        let n = Darwin.pread(fd, &buf, buf.count, 0)
        guard n > 0 else { return nil }
        let text = String(decoding: buf[0..<n], as: UTF8.self)
        guard let re = try? NSRegularExpression(pattern: #""cwd"\s*:\s*"((?:[^"\\]|\\.)*)""#),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        guard let v = try? JSONDecoder().decode(String.self, from: Data(("\"" + text[r] + "\"").utf8)), v.hasPrefix("/") else { return nil }
        return v
    }

    /// A name for a file: letters, digits, spaces and - _ . only.
    static func plainFileName(_ s: String) -> String {
        let ok = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_."))
        var out = String(String.UnicodeScalarView(s.unicodeScalars.map { ok.contains($0) ? $0 : "-" }))
        while out.hasPrefix(".") { out.removeFirst() }
        return out.isEmpty ? "cl_audit export" : String(out.prefix(120))
    }
}
