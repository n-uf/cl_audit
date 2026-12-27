// SettingsFile: a settings file read as Claude Code reads it: the user's settings.json (CodeCleanup.swift) and an organisation's
// managed documents (ManagedSettings in Retention.swift) alike. Its bytes (bounded, never blocking), its text, whether that is JSON,
// and the two clean-up keys' names and values. Nothing here writes, and it reaches none of the app's other code.

import Foundation

enum SettingsFile {
    // MARK: the two clean-up keys

    static let key = "cleanupPeriodDays"
    static let desktopKey = "desktopSessionCleanupPeriodDays"

    /// A JSON value that is a whole number of days, 1 or more (not true, not a string, not a fraction: 30 and 30.0 are the
    /// same to Claude Code, whose zod `int()` takes both); with `zero`, 0 too (desktopSessionCleanupPeriodDays: 0 is no cap).
    /// Any size up to 2^53−1 (zod's safe integers): a huge number is valid to Claude Code, so it must be here too.
    static let maxWhole = 9_007_199_254_740_991.0
    static func whole(_ v: Any?, zero: Bool = false) -> Int? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d == d.rounded(), d >= (zero ? 0 : 1), d <= maxWhole else { return nil }
        return Int(d)
    }

    // MARK: the bytes

    /// A file's bytes: missing (ENOENT, a missing parent, a link to nowhere), not a plain file (a folder, a FIFO, a device:
    /// never read, so it can't block), bad (can't be opened or read, or larger than `max`), or its data.
    enum Raw { case absent, irregular, bad, data(Data) }

    /// Reads a file whole, bounded, without blocking: a link is followed, O_NONBLOCK, plain files only, at most `max` bytes.
    static func raw(_ path: String, max: Int) -> Raw {
        let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return errno == ENOENT || errno == ENOTDIR ? .absent : .bad }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return .bad }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return .irregular }
        guard st.st_size <= Int64(max) else { return .bad }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 { return .bad }
            if n == 0 { break }
            data.append(buf, count: n)
            if data.count > max { return .bad }
        }
        return .data(data)
    }

    // MARK: reading a settings file the way Claude Code does

    /// The text Claude Code reads from a settings file's bytes (2.1.326, the same for settings.json, managed-settings.json,
    /// managed-settings.d/*.json and remote-settings.json): UTF-16LE when the file starts with FF FE, else UTF-8, nothing
    /// else detected (`Buffer.toString`). Decoded as Bun does, never refused: a bad UTF-8 sequence is U+FFFD, a trailing odd
    /// byte of UTF-16LE is dropped, a byte order mark is kept (U+FEFF; `parse` drops one). A bad UTF-16 pair is U+FFFD here
    /// where JavaScript keeps the lone half: the same to JSON.parse (valid in a string, invalid outside one).
    static func text(_ data: Data) -> String {
        let b = [UInt8](data)
        guard b.count >= 2, b[0] == 0xFF, b[1] == 0xFE else { return String(decoding: b, as: UTF8.self) }
        let units = stride(from: 0, to: b.count / 2 * 2, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }
        return String(decoding: units, as: UTF16.self)
    }

    /// JavaScript's `trim()` whitespace: blank text is an empty settings document to Claude Code (`e.trim()===""`).
    /// U+FEFF is in it, U+0085 isn't.
    private static func jsSpace(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }

    static func isBlank(_ d: Data) -> Bool { text(d).unicodeScalars.allSatisfy(jsSpace) }

    /// A settings document as Claude Code reads it: blank, not JSON to JSON.parse, JSON but not an object, or the object.
    enum Parsed { case blank, invalid, notObject, object([String: Any]) }

    /// `text`, blank as above, then one leading U+FEFF dropped and `JSON.parse` (Claude Code's `JSON.parse(Ss(e))`).
    /// Foundation's parser isn't asked whether the text is JSON: it differs from JSON.parse (it takes a trailing comma and
    /// guesses UTF-16 and UTF-32; it refuses a \ud800 escape, a number too big for a double, more than 512 levels). `valid`
    /// decides, and the object is its top-level members as JSON.parse keeps them: a name written twice holds its LAST value,
    /// names compared with their escapes decoded. A value Foundation can't read (a lone surrogate, 1e400, deep nesting)
    /// stands as a string, which is invalid for the day counts and, for a policy helper, names one (the safe side).
    static func parse(_ data: Data) -> Parsed {
        let t = text(data)
        if t.unicodeScalars.allSatisfy(jsSpace) { return .blank }
        var scalars = t.unicodeScalars[...]
        if scalars.first == "\u{FEFF}" { scalars = scalars.dropFirst() }
        let body = String(String.UnicodeScalarView(scalars))
        let b = Array(body.utf8)
        guard valid(b) else { return .invalid }
        guard b.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == 0x7B else { return .notObject }
        var out: [String: Any] = [:]
        for m in scanKeys(body).members {
            out[m.name] = (try? JSONSerialization.jsonObject(with: Data(body[m.value].utf8), options: .fragmentsAllowed)) ?? "unreadable"
        }
        return .object(out)
    }

    /// Whether JSON.parse takes these bytes (UTF-8 text) as one JSON value: ECMA-404's grammar, whitespace only space, tab,
    /// LF and CR, no trailing comma, no comment, no depth limit. Outside strings JSON is ASCII, so any other byte there is
    /// refused; in a string any character from U+0020 on is taken except " and \ (an escape: \" \\ \/ \b \f \n \r \t or
    /// \u and four hex digits, a lone surrogate included).
    /// No depth limit, as JavaScriptCore's JSON.parse: macOS 27.3's JSC (22626.1.12.11.4, its jsc) takes arrays and objects
    /// nested 2^26 levels deep, far past the deepest file the size caps let through (8 MiB: about 4 million levels).
    /// Claude Code 2.1.326 runs Bun 1.4.4 on oven-sh's fork of the same engine; that build itself wasn't asked. A bound here
    /// would be the unsafe side: a settings.json called unreadable is counted with 30 days while Claude Code uses its own.
    static func valid(_ b: [UInt8]) -> Bool {
        var i = 0
        var open: [UInt8] = []                                   // the containers around i: { or [
        func space() { while i < b.count, [0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 } }
        func hex(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) || (0x41...0x46).contains(c) || (0x61...0x66).contains(c) }
        func digits() -> Bool {
            let s = i
            while i < b.count, (0x30...0x39).contains(b[i]) { i += 1 }
            return i > s
        }
        func string() -> Bool {                                  // at "
            i += 1
            while i < b.count {
                let c = b[i]
                if c == 0x22 { i += 1; return true }
                if c < 0x20 { return false }
                if c == 0x5C {
                    guard i + 1 < b.count else { return false }
                    let e = b[i + 1]
                    if e == 0x75 {
                        guard i + 5 < b.count, (i + 2...i + 5).allSatisfy({ hex(b[$0]) }) else { return false }
                        i += 6
                    } else if [0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74].contains(e) {
                        i += 2
                    } else { return false }
                } else { i += 1 }
            }
            return false
        }
        func number() -> Bool {
            if b[i] == 0x2D { i += 1 }
            guard i < b.count else { return false }
            if b[i] == 0x30 { i += 1 } else if (0x31...0x39).contains(b[i]) { _ = digits() } else { return false }
            if i < b.count, b[i] == 0x2E { i += 1; guard digits() else { return false } }
            if i < b.count, b[i] == 0x65 || b[i] == 0x45 {
                i += 1
                if i < b.count, b[i] == 0x2B || b[i] == 0x2D { i += 1 }
                guard digits() else { return false }
            }
            return true
        }
        func word(_ w: String) -> Bool {
            let u = Array(w.utf8)
            guard i + u.count <= b.count, Array(b[i..<i + u.count]) == u else { return false }
            i += u.count
            return true
        }
        func member() -> Bool {                                  // "name" : , ready for the value
            space()
            guard i < b.count, b[i] == 0x22, string() else { return false }
            space()
            guard i < b.count, b[i] == 0x3A else { return false }
            i += 1
            return true
        }
        var wantValue = true
        while true {
            space()
            if wantValue {
                guard i < b.count else { return false }
                switch b[i] {
                case 0x7B:
                    i += 1; space()
                    if i < b.count, b[i] == 0x7D { i += 1; wantValue = false; continue }
                    open.append(0x7B)
                    guard member() else { return false }
                case 0x5B:
                    i += 1; space()
                    if i < b.count, b[i] == 0x5D { i += 1; wantValue = false; continue }
                    open.append(0x5B)
                case 0x22: guard string() else { return false }; wantValue = false
                case 0x2D, 0x30...0x39: guard number() else { return false }; wantValue = false
                case 0x74: guard word("true") else { return false }; wantValue = false
                case 0x66: guard word("false") else { return false }; wantValue = false
                case 0x6E: guard word("null") else { return false }; wantValue = false
                default: return false
                }
            } else {
                guard let top = open.last else { return i == b.count }
                guard i < b.count else { return false }
                if b[i] == 0x2C {
                    i += 1
                    if top == 0x7B { guard member() else { return false } }
                    wantValue = true
                } else if b[i] == (top == 0x7B ? 0x7D : 0x5D) {
                    i += 1
                    open.removeLast()
                } else { return false }
            }
        }
    }

    /// Looks through JSON text: the value ranges of the top-level keys named `key`, how many strings anywhere equal the
    /// key, and where the top-level object opens. Works on the text's bytes (the structure is ASCII).
    /// `members` is every member of the top-level object, in order: its name as JSON.parse reads it (escapes decoded) and
    /// the range of its value. `top` is the value ranges of the members written with the plain name.
    static func scanKeys(_ text: String) -> (top: [Range<String.Index>], anywhere: Int, open: String.Index?, members: [(name: String, value: Range<String.Index>)]) {
        let b = Array(text.utf8)
        func at(_ n: Int) -> String.Index { text.utf8.index(text.utf8.startIndex, offsetBy: n) }
        func space(_ i: inout Int) { while i < b.count, [0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 } }
        /// A string starting at b[i] == '"': its raw content, and i after the closing quote.
        func string(_ i: inout Int) -> [UInt8] {
            var out: [UInt8] = []
            i += 1
            while i < b.count, b[i] != 0x22 {
                if b[i] == 0x5C { out.append(b[i]); i += 1 }
                if i < b.count { out.append(b[i]); i += 1 }
            }
            i += 1
            return out
        }
        let k = Array(key.utf8)
        var anywhere = 0
        /// Skips one value; counts the strings in it that equal the key. Not recursive: JSON.parse (and `parse`) take any
        /// depth, so a nested value is skipped by counting its brackets.
        func value(_ i: inout Int) {
            var depth = 0
            repeat {
                space(&i)
                guard i < b.count else { return }
                switch b[i] {
                case 0x22: if string(&i) == k { anywhere += 1 }
                case 0x7B, 0x5B: depth += 1; i += 1
                case 0x7D, 0x5D:
                    if depth == 0 { return }                         // the end of the object around it: not this value's
                    depth -= 1; i += 1
                case 0x2C where depth > 0, 0x3A where depth > 0: i += 1
                default:
                    let s = i
                    while i < b.count, ![0x2C, 0x7D, 0x5D, 0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 }
                    if i == s { return }                             // a stray , or : at the top: nothing to skip
                }
            } while depth > 0
        }
        /// A member name as JSON.parse reads it: the raw bytes between the quotes, escapes decoded.
        func decoded(_ raw: [UInt8]) -> String {
            guard raw.contains(0x5C) else { return String(decoding: raw, as: UTF8.self) }
            let quoted = Data([0x22] + raw + [0x22])
            return ((try? JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed)) as? String) ?? "\u{0}"
        }
        var top: [Range<String.Index>] = []
        var members: [(name: String, value: Range<String.Index>)] = []
        var i = 0
        space(&i)
        if i < b.count, b[i] == 0xEF { i += 3 }                           // a byte order mark
        space(&i)
        guard i < b.count, b[i] == 0x7B else { return ([], 0, nil, []) }
        let open = at(i)
        i += 1
        while i < b.count {
            space(&i)
            if i >= b.count || b[i] == 0x7D { break }
            if b[i] == 0x2C { i += 1; continue }
            guard b[i] == 0x22 else { break }
            let name = string(&i)
            if name == k { anywhere += 1 }
            space(&i)
            guard i < b.count, b[i] == 0x3A else { break }
            i += 1
            space(&i)
            let start = i
            value(&i)
            var end = i
            while end > start, [0x20, 0x09, 0x0A, 0x0D].contains(b[end - 1]) { end -= 1 }
            if name == k { top.append(at(start)..<at(end)) }
            members.append((decoded(name), at(start)..<at(end)))
        }
        return (top, anywhere, open, members)
    }
}
