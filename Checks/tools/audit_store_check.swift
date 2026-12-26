// Standalone checks of Sources/AuditStore.swift, on throwaway folders in TMPDIR (or /tmp when unset) only. Foundation and Darwin, nothing else of the app:
//   swiftc -swift-version 6 -target arm64-apple-macos13.0 Sources/AuditStore.swift Checks/tools/audit_store_check.swift -o <out> && <out>
// Exit 1 when anything fails. Called again with "hold-lock <file>", it is the other process that holds a lock.

import Darwin
import Foundation

@main
@MainActor
enum AuditStoreCheck {
    static var passed = 0
    static var failed = 0

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if condition { passed += 1; return }
        failed += 1
        fputs("FAIL (line \(line)): \(message)\n", stderr)
    }

    static func same<T: Equatable>(_ got: T, _ want: T, _ message: String, line: Int = #line) {
        check(got == want, "\(message): got \(got), want \(want)", line: line)
    }

    /// The store's error `body` ends in, or nil (and a failed check) when it ends in none.
    @discardableResult
    static func refused(_ message: String, line: Int = #line, _ body: () async throws -> Void) async -> AuditStoreError? {
        do {
            try await body()
            check(false, "\(message): nothing was thrown", line: line)
        } catch let error as AuditStoreError {
            check(true, message, line: line)
            return error
        } catch {
            check(false, "\(message): \(error)", line: line)
        }
        return nil
    }

    static func main() async {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "hold-lock" { holdLock(CommandLine.arguments[2]) }
        let tempBase: String = {
            if let env = ProcessInfo.processInfo.environment["TMPDIR"], !env.isEmpty {
                var trimmed = env
                while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
                if !trimmed.isEmpty { return trimmed }
            }
            return "/tmp"
        }()
        var template = Array("\(tempBase)/cl-audit-store-check.XXXXXX".utf8CString)
        guard mkdtemp(&template) != nil else { fputs("no folder in \(tempBase)\n", stderr); exit(2) }
        let root = URL(fileURLWithPath: String(decoding: template.dropLast().map(UInt8.init(bitPattern:)), as: UTF8.self), isDirectory: true)

        let suites: [(String, (URL) async throws -> Void)] = [
            ("json", json), ("jsonRefusals", jsonRefusals), ("codable", codable), ("document", document), ("records", records),
            ("mode", mode), ("mergeFields", mergeFields), ("mergeAccounts", mergeAccounts), ("mergeOrder", mergeOrder),
            ("cache", cache), ("pureRead", pureRead), ("editing", editing), ("patching", patching), ("lock", lock), ("links", links),
            ("refusals", refusals), ("writers", writers), ("outsideWriter", outsideWriter),
        ]
        for (name, suite) in suites {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                try await suite(folder)
            } catch {
                check(false, "\(name) stopped: \(error)")
            }
        }
        do { try FileManager.default.removeItem(at: root) } catch { check(false, "\(root.path) couldn't be removed: \(error)") }
        print("audit_store_check: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: Helpers

    static func put(_ text: String, _ url: URL) throws { try Data(text.utf8).write(to: url) }
    static func text(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
    static func names(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    static func status(_ url: URL) -> stat { var st = stat(); _ = lstat(url.path, &st); return st }
    static func permissions(_ url: URL) -> mode_t { status(url).st_mode & 0o777 }
    static func parse(_ text: String) throws -> AuditJSONValue { try AuditJSONValue(parsing: Data(text.utf8)) }
    static func doc(_ text: String) throws -> AuditStoreDocument { try AuditStoreDocument(parsing: Data(text.utf8)) }
    /// JSON text without the spaces and line ends between its parts (none of the strings compared so has any).
    static func packed(_ data: Data) -> String { String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace } }

    static func setTime(_ url: URL, _ seconds: Int, _ nanoseconds: Int) {
        var times = [timespec(tv_sec: seconds, tv_nsec: nanoseconds), timespec(tv_sec: seconds, tv_nsec: nanoseconds)]
        check(utimensat(AT_FDCWD, url.path, &times, 0) == 0, "the file's time is set")
    }

    static let sample = """
    {"schemaVersion": 1, "futureTop": {"deep": [1, 2.5, true, null, {"x": []}]}, "accounts": [
      {"id": "a", "name": "Ann", "accent": "blue", "enabled": true, "pollMinutes": 7, "seatEmail": "ann@example.com", "plan": "max",
       "configDir": "~/.claude", "futureField": {"list": [1, "two", false, null], "n": 1.0}},
      {"id": "b", "name": "Bo", "mode": "separate"},
      {"id": "c", "name": "Cy", "mode": "quantum", "enabled": false}
    ]}
    """

    // MARK: JSON

    static func json(_: URL) throws {
        // each of these must come back as the very same text
        for literal in ["null", "true", "false", "0", "1", "-1", "9223372036854775807", "-9223372036854775808", "18446744073709551615",
                        "123456789012345678901234567890", "1.0", "0.1", "-0", "-0.0", "1.50", "1e400", "1E5", "2.5e-3",
                        "0.1000000000000000055511151231257827", "\"\"", "\"a/b\"", "\"\\\"\\\\\"", "[]", "{}", "[1,[2,[3]]]",
                        "{\"a\":{\"b\":[null,true,1,1.0]}}"] {
            same(packed(try parse(literal).serialized()), literal, "round trip")
        }
        same(try parse("1"), .int(1), "a whole number")
        same(try parse("1.0"), .double(1), "a number with a fraction part")
        check(try parse("1") != parse("1.0"), "1 and 1.0 stay apart")
        check(try parse("1") != parse("true"), "1 and true stay apart")
        check(try parse("0") != parse("false"), "0 and false stay apart")
        same(try parse("18446744073709551615"), .numberText("18446744073709551615"), "a number past Int keeps its text")
        same(try parse(" [ 1 , 2 ] \n"), .array([.int(1), .int(2)]), "spaces between the parts")
        same(try parse(#""\u00e9\ud83d\ude00\n\t\/\b\f\r\u0000""#), .string("é😀\n\t/\u{8}\u{C}\r\u{0}"), "escapes")
        let odd = AuditJSONValue.object(["k\u{1}\n\"\\": .string("\u{0}\u{1F}\u{7F}\u{2028}é😀\r\n")])
        same(try AuditJSONValue(parsing: odd.serialized()), odd, "odd characters in keys and strings")
        same(AuditJSONValue.double(5).intValue, 5, "5.0 is a whole number")
        same(AuditJSONValue.bool(true).intValue, nil, "a boolean is no number")
        same(AuditJSONValue.string("5").intValue, nil, "a string is no number")
        let zeros = String(repeating: "0", count: 400)
        let whole: [(String, Int?)] = [
            ("1e1", 10), ("1E+1", 10), ("1e0", 1), ("5.00", 5), ("-5.00", -5), ("-0", 0), ("-0.0", 0), ("0.00e5", 0), ("100e-2", 1), ("1.50e1", 15),
            ("0.05e2", 5), ("1e-1", nil), ("1.50", nil), ("0.5", nil), ("105e-2", nil), ("1e18", 1_000_000_000_000_000_000), ("1e19", nil),
            // past 2^53, where a double would say a neighbour
            ("9007199254740993.0", 9_007_199_254_740_993), ("9007199254740993.5", nil), ("9.223372036854775e+18", 9_223_372_036_854_775_000),
            ("9223372036854775807.0", .max), ("9223372036854775807.5", nil), ("9.223372036854775807e18", .max), ("922337203685477580700e-2", .max),
            ("9223372036854775808", nil), ("9223372036854775808.0", nil), ("9.223372036854775808e18", nil),
            ("-9223372036854775808.0", .min), ("-9.223372036854775808e18", .min), ("-9223372036854775809", nil), ("-9.223372036854776e+18", nil),
            ("18446744073709551615", nil),
            // exponents and digits without end
            ("1" + zeros + "e-400", 1), ("0." + zeros + "1e401", 1), ("1e0000000000000000000000001", 10), ("1e400", nil), ("1e-400", nil),
            ("0e99999999999999999999", 0), ("1e99999999999999999999", nil), ("1e-99999999999999999999", nil),
            ("1.5e9223372036854775807", nil), ("1.5e-9223372036854775808", nil),
        ]
        for (text, want) in whole { same(try parse(text).intValue, want, "\(text.prefix(40)) as a whole number") }
        for x in [Double.nan, .infinity, -.infinity, 1e300, 0.5] { same(AuditJSONValue.double(x).intValue, nil, "\(x) is no whole number") }
        for text in ["", "x", "+1", " 10.0", "10.0 ", "1e1 ", "1,0", "true"] { same(AuditJSONValue.numberText(text).intValue, nil, "no number's text: \(text)") }
        // what the store writes, Foundation reads
        let read = try JSONSerialization.jsonObject(with: try parse(sample).serialized()) as? [String: Any]
        same((read?["accounts"] as? [Any])?.count, 3, "Foundation reads the text")
    }

    static func jsonRefusals(_: URL) async throws {
        for bad in ["", " ", "{", "[1,]", "{\"a\":1,}", "{\"a\" 1}", "{a:1}", "01", "1.", ".5", "+1", "1e", "-", "tru", "nul", "NaN", "\"a",
                    "\"\\x\"", "\"\\u12g4\"", "\"\\ud800\"", "\"\\udc00\"", "\"\\ud800\\u0041\"", "\"a\nb\"", "1 2", "[1 2]",
                    "{\"a\":1,\"a\":2}", "\u{FEFF}{}"] {
            await refused("no JSON: \(bad)") { _ = try parse(bad) }
        }
        await refused("not UTF-8") { _ = try AuditJSONValue(parsing: Data([0x22, 0xFF, 0x22])) }
        let depth = AuditJSONValue.maxDepth
        func nested(_ n: Int) -> String { String(repeating: "[", count: n) + String(repeating: "]", count: n) }
        let deepest = try parse(nested(depth))
        same(packed(try deepest.serialized()), nested(depth), "the deepest allowed nesting")
        await refused("one deeper isn't read") { _ = try parse(nested(depth + 1)) }
        await refused("nor written") { _ = try AuditJSONValue.array([deepest]).serialized() }
        await refused("a million brackets") { _ = try parse(String(repeating: "[", count: 1_000_000)) }
        for bad in [AuditJSONValue.double(.nan), .double(.infinity), .numberText("1,\"x\":2"), .numberText("1"), .numberText(" 1.50"), .numberText("")] {
            await refused("\(bad) isn't written") { _ = try bad.serialized() }
        }
    }

    static func codable(_: URL) throws {
        let value = AuditJSONValue.object(["n": .null, "b": .bool(true), "i": .int(-3), "d": .double(2.5), "s": .string("x"),
                                           "a": .array([.int(1), .bool(false), .null]), "o": .object(["k": .array([])]),
                                           "u": .numberText("18446744073709551615")])
        same(try JSONDecoder().decode(AuditJSONValue.self, from: try JSONEncoder().encode(value)), value, "through Foundation's coders")
    }

    // MARK: Document and records

    static func document(_: URL) throws {
        let d = try doc(sample)
        same(d.accounts.map(\.id), ["a", "b", "c"], "the accounts in order")
        same(d.schemaVersion, 1, "the schema version")
        same(Set(d.unknownTopLevel.keys), ["futureTop"], "only unknown keys are unknown")
        same(d.unknownTopLevel["futureTop"], try parse(#"{"deep":[1,2.5,true,null,{"x":[]}]}"#), "an unknown key at the top, whole")
        same(try AuditJSONValue(parsing: d.serialized()), try parse(sample), "the whole file comes back the same")
        same(try AuditStoreDocument(parsing: d.serialized()), d, "and reads as the same document")
        same(try d.serialized(), try AuditStoreDocument(parsing: d.serialized()).serialized(), "written twice, the same bytes")

        let bare = try doc(#"{"accounts":[]}"#)
        same(bare.schemaVersion, 1, "no schema version reads as 1")
        same(packed(try bare.serialized()), #"{"accounts":[]}"#, "and isn't added")
        same(try doc("{}").accounts.count, 0, "no accounts reads as none")
        var changed = bare
        changed.schemaVersion = 1
        same(changed, bare, "the version it already reads as changes nothing")
        changed.schemaVersion = 2
        same(packed(try changed.serialized()), #"{"accounts":[],"schemaVersion":2}"#, "a new version is written")
        changed.unknownTopLevel = ["accounts": .null, "schemaVersion": .int(9), "x": .int(1)]
        same(changed.schemaVersion, 2, "the unknown keys can't change the version")
        same(changed.unknownTopLevel, ["x": .int(1)], "nor the accounts")
        same(AuditStoreDocument(unknownTopLevel: ["x": .null]).unknownTopLevel, ["x": .null], "a new document with an unknown key")
    }

    static func records(_: URL) throws {
        let d = try doc(sample)
        let a = d.accounts[0], b = d.accounts[1]
        same([a.name, a.accent, a.seatEmail, a.plan], ["Ann", "blue", "ann@example.com", "max"], "the text fields")
        same(a.pollMinutes, 7, "pollMinutes")
        same(a.unknownFields["configDir"], .string("~/.claude"), "an unknown field")
        same(a.unknownFields["futureField"], try parse(#"{"list":[1,"two",false,null],"n":1.0}"#), "a nested one, whole")
        same(a.unknownFields.count, 2, "only unknown fields are unknown")
        same([b.enabled, b.iconHidden, b.showFable], [true, false, true], "the defaults of absent switches")
        same(b.pollMinutes, 5, "the default pollMinutes")
        same([b.accent, b.seatEmail, b.plan], [nil, nil, nil], "absent text fields")
        same(d.accounts[2].enabled, false, "enabled off")

        // a form that hands back what it showed changes nothing
        var echo = b
        echo.name = b.name; echo.accent = b.accent; echo.enabled = b.enabled; echo.pollMinutes = b.pollMinutes; echo.iconHidden = b.iconHidden
        echo.showFable = b.showFable; echo.seatEmail = b.seatEmail; echo.plan = b.plan; echo.mode = b.mode; echo.unknownFields = b.unknownFields
        same(echo, b, "every field given back as it was")

        let malformed = try doc(#"{"accounts":[{"id":"m","name":3,"enabled":"yes","pollMinutes":"5","accent":{"r":1},"mode":4,"plan":null}]}"#)
        var m = malformed.accounts[0]
        check(m.name == "" && m.enabled && m.pollMinutes == 5 && m.accent == nil && m.mode == .standard && m.plan == nil,
              "fields of another type read as their defaults")
        same(try AuditStoreDocument(parsing: malformed.serialized()), malformed, "and stay as they are")
        m.enabled = false
        same(m.json.objectValue?["enabled"], .bool(false), "a changed one is replaced")
        same(m.json.objectValue?["accent"], .object(["r": .int(1)]), "its neighbour isn't")

        var full = AuditStoreRecord(id: "n", name: "New", accent: "red", enabled: false, pollMinutes: 9, iconHidden: true, showFable: false,
                                    seatEmail: "n@example.com", plan: "pro", mode: .separate, unknownFields: ["id": .null, "z": .int(1)])
        same(full.id, "n", "an unknown field can't be the id")
        same(try AuditStoreRecord(json: full.json), full, "a new record comes back the same")
        same(full.json.objectValue?.count, 11, "with every field")
        full.accent = nil
        same(full.json.objectValue?["accent"], nil, "nil takes the field out")
        full.unknownFields = ["name": .string("no"), "y": .bool(true)]
        same(full.name, "New", "an unknown field can't be a known one")
        same(full.unknownFields, ["y": .bool(true)], "the unknown fields are replaced")
        same(AuditStoreRecord(id: "s", name: "S").json, .object(["id": .string("s"), "name": .string("S")]), "a small record says only what it was given")
    }

    static func mode(_: URL) throws {
        let d = try doc(sample)
        same(d.accounts.map(\.mode), [.standard, .separate, .standard], "absent, known, unknown")
        var c = d.accounts[2]
        same(c.modeText, "quantum", "the unknown word is kept")
        c.name = "Cyd"; c.enabled = true; c.mode = c.mode
        same(c.json.objectValue?["mode"], .string("quantum"), "also when other fields change")
        c.mode = .separate
        same(c.modeText, "separate", "a choice replaces it")
        c = d.accounts[2]
        c.modeText = AuditRecordMode.standard.rawValue
        same(c.json.objectValue?["mode"], .string("standard"), "the default one can be written too")
        c.modeText = nil
        same(c.json.objectValue?["mode"], nil, "or the word taken out")
    }

    // MARK: Merge

    static func merge(_ base: AuditStoreDocument, _ local: AuditStoreDocument, _ disk: AuditStoreDocument) -> AuditStoreDocument {
        AuditStoreDocument.mergeThreeWay(base: base, local: local, disk: disk)
    }

    static func mergeFields(_: URL) throws {
        let base = try doc(sample)
        var local = base, disk = base
        local.accounts[0].name = "Anna"; local.accounts[0].accent = nil; local.accounts[0].enabled = false
        disk.accounts[0].seatEmail = "new@example.com"; disk.accounts[0].plan = "pro"
        disk.accounts[0].unknownFields["added"] = .array([.int(1)])
        var merged = merge(base, local, disk)
        same([merged.accounts[0].name, merged.accounts[0].accent], ["Anna", nil], "local's fields are in")
        same(merged.accounts[0].enabled, false, "its switch too")
        same([merged.accounts[0].seatEmail, merged.accounts[0].plan], ["new@example.com", "pro"], "disk's stay")
        same(merged.accounts[0].unknownFields["added"], .array([.int(1)]), "also one nobody knows")
        same(merged.accounts[0].unknownFields["futureField"], base.accounts[0].unknownFields["futureField"], "the untouched ones stay")
        same(Array(merged.accounts[1...]), Array(base.accounts[1...]), "the other accounts too")

        disk = base; disk.accounts[0].name = "Disk"; disk.accounts[0].plan = "team"
        merged = merge(base, local, disk)
        same(merged.accounts[0].name, "Anna", "both changed one field: local's")
        same(merge(base, local, disk), merged, "the same every time")
        same(merge(base, base, disk), disk, "nothing changed locally: disk")
        same(merge(base, local, base), local, "nothing changed on disk: local")
        same(merge(base, local, local), local, "the same change on both sides")

        local = base; disk = base
        local.accounts[0].plan = nil; disk.accounts[0].plan = "team"
        same(merge(base, local, disk).accounts[0].plan, nil, "taking a field out is a change, and wins")
        local = base; disk.accounts[0].plan = nil
        same(merge(base, local, disk).accounts[0].plan, nil, "disk's stays taken out")

        local = base; disk = base
        local.unknownTopLevel["mine"] = .int(1); disk.unknownTopLevel["theirs"] = .int(2); local.schemaVersion = 2
        merged = merge(base, local, disk)
        same([merged.unknownTopLevel["mine"], merged.unknownTopLevel["theirs"]], [.int(1), .int(2)], "keys at the top from both sides")
        same(merged.schemaVersion, 2, "the version is a key like any other")
        local = base; local.unknownTopLevel["futureTop"] = nil
        same(merge(base, local, disk).unknownTopLevel, ["theirs": .int(2)], "one taken out at the top")

        local = base; disk = base
        local.accounts[2].name = "Cyd"; disk.accounts[2].modeText = "warp"
        merged = merge(base, local, disk)
        same([merged.accounts[2].name, merged.accounts[2].modeText], ["Cyd", "warp"], "an unknown mode changed on disk is kept")
        local.accounts[2].mode = .separate
        same(merge(base, local, disk).accounts[2].mode, .separate, "a chosen one wins over it")
        local = base; disk = base
        local.accounts[0].unknownFields["n"] = .null
        same(merge(base, local, disk).accounts[0].unknownFields["n"], .null, "null is a value, not an absence")
    }

    static func mergeAccounts(_: URL) throws {
        let base = try doc(sample)
        var local = base, disk = base
        local.accounts.append(AuditStoreRecord(id: "l", name: "L"))
        disk.accounts.append(AuditStoreRecord(id: "d", name: "D"))
        same(merge(base, local, disk).accounts.map(\.id), ["a", "b", "c", "l", "d"], "one added on each side")

        local = base; disk = base
        local.accounts.append(AuditStoreRecord(id: "n", name: "Mine", accent: "red"))
        disk.accounts.append(AuditStoreRecord(id: "n", name: "Theirs", plan: "pro"))
        let both = merge(base, local, disk)
        same(both.accounts.map(\.id), ["a", "b", "c", "n"], "one id added on both sides is one account")
        same([both[id: "n"]?.name, both[id: "n"]?.accent, both[id: "n"]?.plan], ["Mine", "red", "pro"], "with both sides' fields")

        local = base; disk = base
        local.accounts.remove(at: 1); disk.accounts.append(AuditStoreRecord(id: "d", name: "D"))
        same(merge(base, local, disk).accounts.map(\.id), ["a", "c", "d"], "removed here, added there")
        disk = base; disk.accounts[1].plan = "pro"
        same(merge(base, local, disk).accounts.map(\.id), ["a", "c"], "removed here, changed there: gone")
        local = base; disk = base
        disk.accounts.remove(at: 1); local.accounts[1].name = "Bob"; local.accounts[0].name = "Anna"
        let gone = merge(base, local, disk)
        same(gone.accounts.map(\.name), ["Anna", "Cy"], "removed there, changed here: gone, and the other change is in")
        local = base; local.accounts.remove(at: 2)
        same(merge(base, local, disk).accounts.map(\.id), ["a"], "a removal on each side")
        same(merge(base, AuditStoreDocument(), base).accounts.count, 0, "all removed")
        same(merge(AuditStoreDocument(), AuditStoreDocument(), base), base, "nothing here, all there")
    }

    static func mergeOrder(_: URL) throws {
        func list(_ ids: String) -> AuditStoreDocument { AuditStoreDocument(accounts: ids.map { AuditStoreRecord(id: String($0), name: "") }) }
        func order(_ base: String, _ local: String, _ disk: String) -> String { merge(list(base), list(local), list(disk)).accounts.map(\.id).joined() }
        same(order("abc", "cab", "abc"), "cab", "moved here")
        same(order("abc", "abc", "cab"), "cab", "moved there")
        same(order("abc", "bca", "cab"), "bca", "moved on both sides: local's")
        same(order("abc", "cba", "abxc"), "cbxa", "moved here, added there: after the one it followed")
        same(order("abc", "abxc", "cab"), "cabx", "added here, moved there")
        same(order("abc", "xabc", "abc"), "xabc", "added first")
        same(order("abc", "axybc", "abc"), "axybc", "two added in a row")
        same(order("abc", "cb", "abcd"), "cdb", "moved and removed here, added there")
        same(order("", "xy", "z"), "xyz", "both lists new")
        same(order("ab", "ax", "ya"), "yax", "added and removed on both sides")
    }

    // MARK: Store

    static func cache(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("accounts.json")
        let store = AuditFileStore(fileURL: url)
        same(try await store.load(), AuditStoreDocument(), "no file reads as an empty document")
        same(await store.decodeCount, 0, "with nothing decoded")
        try put(sample, url)
        let want = try doc(sample)
        var right = 0
        for _ in 0..<100 where try await store.load() == want { right += 1 }
        same(right, 100, "100 reads")
        same(await store.decodeCount, 1, "of an unchanged file decode it once")
        same(await store.writeCount, 0, "and write nothing")

        // in place: another size
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0); try handle.write(contentsOf: Data(#"{"accounts":[{"id":"x","name":"One"}]}"#.utf8)); try handle.close()
        same(try await store.load().accounts.map(\.name), ["One"], "changed in place")
        same(await store.decodeCount, 2, "decodes again")

        // another inode with the same size and time
        setTime(url, 1_700_000_000, 5)
        _ = try await store.load()
        same(await store.decodeCount, 3, "another time decodes again")
        let other = folder.appendingPathComponent("other")
        try put(#"{"accounts":[{"id":"x","name":"Two"}]}"#, other)
        setTime(other, 1_700_000_000, 5)
        same(status(other).st_size, status(url).st_size, "the new file has the same size")
        check(rename(other.path, url.path) == 0, "the new file is in place")
        same(try await store.load().accounts.map(\.name), ["Two"], "another inode")
        same(await store.decodeCount, 4, "decodes again")
        setTime(url, 1_700_000_000, 6)
        _ = try await store.load()
        same(await store.decodeCount, 5, "one nanosecond counts")
        _ = try await store.load()
        same(await store.decodeCount, 5, "and then it is known")

        try await store.edit { $0.accounts[0].name = "Three" }
        same(try await store.load().accounts.map(\.name), ["Three"], "its own write")
        same(await store.decodeCount, 5, "needs no decoding")
        same(try await AuditFileStore(fileURL: url).load(), try await store.load(), "another store reads the same")
        try FileManager.default.removeItem(at: url)
        same(try await store.load(), AuditStoreDocument(), "a file that is gone isn't remembered")
    }

    static func pureRead(_ folder: URL) async throws {
        let inner = folder.appendingPathComponent("ro", isDirectory: true), url = inner.appendingPathComponent("accounts.json")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
        try put(sample, url)
        check(chmod(url.path, 0o400) == 0 && chmod(inner.path, 0o500) == 0, "a folder and a file nobody may write")
        defer { _ = chmod(inner.path, 0o700) }
        let before = status(inner), file = status(url)
        let store = AuditFileStore(fileURL: url)
        for _ in 0..<100 { _ = try await store.load() }
        same(try await store.load().accounts.count, 3, "it is read all the same")
        same(await store.decodeCount, 1, "once")
        same(await store.writeCount, 0, "nothing written")
        same(try names(inner), ["accounts.json"], "no lock file, no temporary one")
        let after = status(inner), fileAfter = status(url)
        check(after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec && after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec, "the folder's time stays")
        check(fileAfter.st_ino == file.st_ino && fileAfter.st_ctimespec.tv_nsec == file.st_ctimespec.tv_nsec, "the file is untouched")
        await refused("a change there fails") { try await store.edit { $0.accounts = [] } }
        same(try await store.load().accounts.count, 3, "and changes nothing")

        let missing = folder.appendingPathComponent("none/accounts.json")
        same(try await AuditFileStore(fileURL: missing).load(), AuditStoreDocument(), "no folder reads as an empty document")
        check(access(folder.appendingPathComponent("none").path, F_OK) != 0, "and isn't made")
    }

    static func editing(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("new/accounts.json"), inner = url.deletingLastPathComponent()
        let store = AuditFileStore(fileURL: url)
        same(try await store.edit { _ in }, AuditStoreDocument(), "an edit that changes nothing")
        check(access(url.path, F_OK) != 0, "makes no file")
        let old = umask(0)
        try await store.edit { $0.accounts.append(AuditStoreRecord(id: "a", name: "Ann")) }
        _ = umask(old)
        same(try names(inner), ["accounts.json", "accounts.lock"], "the file, its lock, nothing else")
        same([permissions(url), permissions(inner.appendingPathComponent("accounts.lock"))], [0o600, 0o600], "both the owner's only")
        same(permissions(inner), 0o700, "the new folder too")
        _ = chmod(url.path, 0o644)
        try await store.edit { $0.accounts[0].name = "Anna" }
        same(permissions(url), 0o600, "a file others could read is the owner's only after a write")
        same(await store.writeCount, 2, "two writes")
        let inode = status(url).st_ino
        try await store.edit { $0.accounts[0].name = "Anna" }
        same(status(url).st_ino, inode, "the same name again writes nothing")
        same(await store.writeCount, 2, "still two")
        try await store.edit { document in
            document.accounts[0].plan = "pro"
            guard pthread_main_np() == 0 else { throw AuditStoreError.malformed("on the main thread") }
        }
        check(status(url).st_ino != inode, "a change is a new file in the old one's place, made off the main thread")

        struct Stop: Error {}
        let bytes = try text(url)
        do { try await store.edit { $0.accounts = []; throw Stop() }; check(false, "the change's own error comes out") }
        catch { check(error is Stop, "the change's own error comes out") }
        same(try text(url), bytes, "and nothing was written")
        try await store.edit { $0.accounts[0].plan = "max" }
        same(try await store.load().accounts[0].plan, "max", "the lock is free again after it")

        try put(sample, url)
        try await store.edit { $0.accounts[0].name = "Anna" }
        var want = try doc(sample)
        want.accounts[0].name = "Anna"
        same(try doc(text(url)), want, "everything unknown is still in the file after an edit")
        check(try text(url).contains("\"n\" : 1.0"), "a number as it was written")
        same(try doc(text(url)).accounts[2].modeText, "quantum", "an unknown mode too")
    }

    static func patching(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("accounts.json")
        try put(sample, url)
        let window = AuditFileStore(fileURL: url), agent = AuditFileStore(fileURL: url)
        let base = try await window.load()
        var local = base
        local.accounts[0].name = "Anna"; local.accounts[0].enabled = false
        try await agent.edit { $0.accounts[0].seatEmail = "new@example.com"; $0.accounts[0].plan = "pro"; $0.unknownTopLevel["agent"] = .int(1) }
        let result = try await window.patch(base: base, local: local)
        let a = result.accounts[0]
        same([a.name, a.seatEmail, a.plan], ["Anna", "new@example.com", "pro"], "both sides' changes")
        same(a.enabled, false, "the switch too")
        same(result.unknownTopLevel["agent"], .int(1), "and the key at the top")
        same(try doc(text(url)), result, "are what the file holds")
        same(try await agent.load(), result, "and what the other store reads")
        let writes = await window.writeCount
        same(try await window.patch(base: base, local: local), result, "the same patch again")
        same(await window.writeCount, writes, "writes nothing")
        var twice = base
        twice.accounts.append(base.accounts[0])
        await refused("two accounts with one id aren't merged") { try await window.patch(base: base, local: twice) }
        same(try doc(text(url)), result, "and the file stays")
    }

    // MARK: Lock

    /// The other process: takes the lock, says so, and holds it until its input ends.
    static func holdLock(_ path: String) -> Never {
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600 as mode_t)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { exit(3) }
        print("held"); fflush(stdout)
        _ = readLine()
        exit(0)
    }

    static func lock(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("accounts.json"), lockFile = folder.appendingPathComponent("accounts.lock")
        try put(sample, url)
        let bytes = try text(url)
        let holder = Process(), input = Pipe(), output = Pipe()
        holder.executableURL = Bundle.main.executableURL
        holder.arguments = ["hold-lock", lockFile.path]
        holder.standardInput = input; holder.standardOutput = output
        try holder.run()
        same(String(decoding: output.fileHandleForReading.availableData, as: UTF8.self), "held\n", "another process has the lock")

        let store = AuditFileStore(fileURL: url, lockTimeout: 0.2)
        let clock = ContinuousClock(), start = clock.now
        same(await refused("an edit without the lock") { try await store.edit { $0.accounts = [] } }, .lockTimeout(0.2), "ends in a timeout")
        let waited = clock.now - start
        check(waited >= .milliseconds(200) && waited < .seconds(5), "after about its time (\(waited))")
        let base = try await store.load()
        same(base.accounts.count, 3, "a read needs no lock")
        same(await refused("a patch without the lock") { try await store.patch(base: base, local: AuditStoreDocument()) }, .lockTimeout(0.2), "ends the same way")
        same(await refused("no wait at all") { try await AuditFileStore(fileURL: url, lockTimeout: 0).edit { $0.accounts = [] } }, .lockTimeout(0), "one try")
        same(try text(url), bytes, "nothing was written")
        same(await store.writeCount, 0, "not once")
        same(try names(folder), ["accounts.json", "accounts.lock"], "and nothing left behind")

        let patient = AuditFileStore(fileURL: url, lockTimeout: 30)
        let waiting = Task { try await patient.edit { $0.accounts[0].name = "Later" } }
        try await Task.sleep(for: .milliseconds(50))
        same(try await patient.load().accounts[0].name, "Ann", "a store that waits for the lock still reads")
        let cancelled = Task { try await patient.edit { $0.accounts = [] } }
        cancelled.cancel()
        do { _ = try await cancelled.value; check(false, "a cancelled wait ends") } catch { check(error is CancellationError, "a cancelled wait ends") }
        try input.fileHandleForWriting.close()
        same(try await waiting.value.accounts[0].name, "Later", "the one that waited gets the lock")
        holder.waitUntilExit()
        same(holder.terminationStatus, 0, "the other process is done")
        same(try await store.edit { $0.accounts[1].name = "Free" }.accounts.map(\.name), ["Later", "Free", "Cy"], "then the first store too")
        same([AuditFileStore(fileURL: url, lockTimeout: .infinity).lockTimeout, AuditFileStore(fileURL: url, lockTimeout: 1e9).lockTimeout], [5, 60],
             "no wait is endless")
    }

    // MARK: Refusals

    static func links(_ folder: URL) async throws {
        let real = folder.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        let target = real.appendingPathComponent("target.json")
        try put(sample, target)
        let bytes = try text(target)

        let linked = real.appendingPathComponent("accounts.json")
        check(symlink(target.path, linked.path) == 0, "a link in the file's place")
        let store = AuditFileStore(fileURL: linked)
        same(await refused("isn't read") { _ = try await store.load() }, .symlinkRefused("accounts.json"), "for being a link")
        same(await refused("isn't written") { try await store.edit { $0.accounts = [] } }, .symlinkRefused("accounts.json"), "for being a link")
        check(status(linked).st_mode & S_IFMT == S_IFLNK, "and isn't replaced")
        same(await store.decodeCount, 0, "nothing decoded")
        check(unlink(linked.path) == 0 && symlink("nowhere", linked.path) == 0, "a link to nothing")
        same(await refused("isn't no file") { _ = try await store.load() }, .symlinkRefused("accounts.json"), "but a link")

        let lockLink = real.appendingPathComponent("target.lock")
        check(symlink(folder.appendingPathComponent("elsewhere").path, lockLink.path) == 0, "a link in the lock's place")
        same(await refused("isn't locked") { try await AuditFileStore(fileURL: target).edit { $0.accounts = [] } }, .symlinkRefused("target.lock"), "for being a link")
        check(access(folder.appendingPathComponent("elsewhere").path, F_OK) != 0, "and nothing is made where it points")

        let through = folder.appendingPathComponent("through", isDirectory: true)
        check(symlink(real.path, through.path) == 0, "a link in the folder's place")
        let inLinked = AuditFileStore(fileURL: through.appendingPathComponent("target.json"))
        same(await refused("isn't read through") { _ = try await inLinked.load() }, .symlinkRefused("the folder"), "for being a link")
        same(await refused("nor written through") { try await inLinked.edit { $0.accounts = [] } }, .symlinkRefused("the folder"), "for being a link")
        // the same link, spelled so that the path's last part isn't the link itself
        try FileManager.default.createDirectory(at: real.appendingPathComponent("sub"), withIntermediateDirectories: false)
        let before = try names(real)
        for tail in ["/", "//", "///", "/.", "/./", "/.//.", "/sub/..", "/sub/../", "/sub/../.", "/./sub//.././"] {
            for url in [URL(fileURLWithPath: through.path + tail + "/target.json"), URL(string: "file://" + through.path + tail + "/target.json")!] {
                let spelled = AuditFileStore(fileURL: url)
                same(await refused("isn't read through link\(tail)") { _ = try await spelled.load() }, .symlinkRefused("the folder"), "for being a link")
                same(await refused("nor written through link\(tail)") { try await spelled.edit { $0.accounts = [] } }, .symlinkRefused("the folder"), "for being a link")
                same(await spelled.decodeCount, 0, "nothing decoded")
            }
            let plain = AuditFileStore(fileURL: URL(fileURLWithPath: real.path + tail + "/target.json"))
            same(try await plain.load().accounts.count, 3, "a folder that is none is read as real\(tail)")
        }
        same(try names(real), before, "no lock file made there")
        same(try text(target), bytes, "the target stays as it was")
        let above = AuditFileStore(fileURL: through.appendingPathComponent("sub/accounts.json"))
        same(try await above.load(), AuditStoreDocument(), "a link further up is followed")
        for (path, want) in [("/", "/"), ("//", "/"), ("/.", "/"), ("/..", "/"), ("/../a", "/a"), ("/a", "/a"), ("/a//", "/a"), ("/a/./", "/a"),
                             ("/a/b/..", "/a"), ("/a/b/../../..", "/"), ("/a/.b/..c/", "/a/.b/..c"), ("/a/\u{301}b/", "/a/\u{301}b"),
                             ("", "."), (".", "."), ("a/..", "."), ("./a/", "a"), ("../a", "../a"), ("a/../../b", "../b"), ("../..", "../..")] {
            same(AuditFileStore.plainPath(path), want, "the plain path of \(path)")
        }

        // planted between the read and the write
        let planted = folder.appendingPathComponent("planted.json"), path = planted.path, aim = target.path
        try put(sample, planted)
        await refused("a link put there during an edit") {
            try await AuditFileStore(fileURL: planted).edit { $0.accounts = []; _ = unlink(path); _ = symlink(aim, path) }
        }
        same(try text(target), bytes, "leaves its target alone")
    }

    static func refusals(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("accounts.json"), store = AuditFileStore(fileURL: url)
        for bad in ["", "not json", "{\"accounts\":[", "[]", "3", #"{"accounts":{}}"#, #"{"accounts":null}"#, #"{"accounts":[1]}"#,
                    #"{"accounts":[{"name":"no id"}]}"#, #"{"accounts":[{"id":""}]}"#, #"{"accounts":[{"id":7}]}"#,
                    #"{"accounts":[{"id":"a"},{"id":"a"}]}"#, #"{"schemaVersion":"1"}"#, #"{"schemaVersion":0}"#, #"{"schemaVersion":null}"#,
                    #"{"schemaVersion":-1}"#, #"{"schemaVersion":-0}"#, #"{"schemaVersion":1.5}"#, #"{"schemaVersion":1e-1}"#] {
            try put(bad, url)
            let read = await refused("isn't read: \(bad)") { _ = try await store.load() }
            if case .malformed = read { check(true, "") } else { check(false, "as malformed: \(bad)") }
            await refused("isn't changed: \(bad)") { try await store.edit { $0 = AuditStoreDocument() } }
            same(try text(url), bad, "stays as it was")
        }
        same(await store.writeCount, 0, "nothing written over any of them")

        try put(sample, url)
        _ = try await store.load()
        try put("broken", url)
        await refused("a file that broke isn't answered from memory") { _ = try await store.load() }

        try put(#"{"schemaVersion":2,"accounts":[]}"#, url)
        same(try await store.load().schemaVersion, 2, "a later version's file is read")
        same(await refused("but not changed") { try await store.edit { $0.unknownTopLevel["x"] = .null } }, .futureSchemaVersion(found: 2, supported: 1), "for its version")
        try put(sample, url)
        await refused("nor is one made") { try await store.edit { $0.schemaVersion = 2 } }
        let known = try await store.load()
        for version in [0, -1] {
            var local = known
            local.schemaVersion = version
            let wrong = local
            let results = [await refused("version \(version) isn't written") { try await store.edit { $0.schemaVersion = version } },
                           await refused("nor merged in") { try await store.patch(base: known, local: wrong) },
                           await refused("nor made into text") { _ = try wrong.serialized() }]
            for result in results { if case .malformed = result { check(true, "") } else { check(false, "as malformed: version \(version)") } }
        }
        await refused("two accounts with one id aren't written") { try await store.edit { $0.accounts.append($0.accounts[0]) } }
        await refused("nor a number JSON doesn't have") { try await store.edit { $0.unknownTopLevel["x"] = .double(.nan) } }
        same(try text(url), sample, "the file stays")

        let limit = AuditFileStore.maxBytes, small = #"{"accounts":[]}"#
        try put(small + String(repeating: " ", count: limit - small.utf8.count), url)
        same(try await store.load(), AuditStoreDocument(), "a file of the largest size is read")
        let decodes = await store.decodeCount
        try put(small + String(repeating: " ", count: limit + 1 - small.utf8.count), url)
        same(await refused("one byte more isn't") { _ = try await store.load() }, .fileTooLarge(limit + 1), "for its size")
        await refused("nor changed") { try await store.edit { $0.unknownTopLevel["x"] = .null } }
        same(await store.decodeCount, decodes, "and never decoded")
        try put(sample, url)
        await refused("nor written that large") { try await store.edit { $0.unknownTopLevel["x"] = .string(String(repeating: "x", count: AuditFileStore.maxBytes)) } }
        same(try text(url), sample, "the file stays")
        same(try names(folder), ["accounts.json", "accounts.lock"], "nothing left behind")

        // the deepest nesting on the store's own, smaller stack
        let levels = AuditJSONValue.maxDepth - 1
        try put(#"{"x":"# + String(repeating: #"{"k":"#, count: levels) + "1" + String(repeating: "}", count: levels) + "}", url)
        let deep = try await store.load()
        same(try await store.edit { $0.accounts.append(AuditStoreRecord(id: "a", name: "Ann")) }.unknownTopLevel, deep.unknownTopLevel, "a deep file is changed")
        same(try await AuditFileStore(fileURL: url).load().unknownTopLevel, deep.unknownTopLevel, "and read again")

        let asFolder = folder.appendingPathComponent("folder.json")
        try FileManager.default.createDirectory(at: asFolder, withIntermediateDirectories: false)
        same(await refused("a folder in the file's place") { _ = try await AuditFileStore(fileURL: asFolder).load() }, .notRegularFile("folder.json"), "is no file")
        let pipe = folder.appendingPathComponent("pipe.json")
        check(mkfifo(pipe.path, 0o600) == 0, "a named pipe")
        same(await refused("is refused, not waited for") { _ = try await AuditFileStore(fileURL: pipe).load() }, .notRegularFile("pipe.json"), "as no file")
        let locked = folder.appendingPathComponent("odd.json")
        check(mkfifo(folder.appendingPathComponent("odd.lock").path, 0o600) == 0, "a named pipe in the lock's place")
        same(await refused("isn't a lock") { try await AuditFileStore(fileURL: locked).edit { $0.unknownTopLevel["x"] = .null } }, .notRegularFile("odd.lock"), "as no file")
        check(access(locked.path, F_OK) != 0, "and nothing was written")
        let barred = folder.appendingPathComponent("barred.json")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("barred.lock"), withIntermediateDirectories: false)
        same(await refused("nor is a folder") { try await AuditFileStore(fileURL: barred).edit { $0.unknownTopLevel["x"] = .null } }, .notRegularFile("barred.lock"), "as no file")
        check(access(barred.path, F_OK) != 0, "and nothing was written there either")
        let file = folder.appendingPathComponent("accounts.json/x.json")
        await refused("a file in the folder's place") { _ = try await AuditFileStore(fileURL: file).load() }
    }

    // MARK: Several writers

    static func writers(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("accounts.json"), count = 8, rounds = 5
        try put(sample, url)
        let stores = (0..<count).map { _ in AuditFileStore(fileURL: url, lockTimeout: 60) }
        let base = try doc(sample)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (i, store) in stores.enumerated() {
                group.addTask {
                    for round in 1...rounds {
                        try await store.edit { document in
                            document.unknownTopLevel["total"] = .int((document.unknownTopLevel["total"]?.intValue ?? 0) + 1)
                            document.accounts[0].unknownFields["w\(i)"] = .int(round)
                        }
                    }
                    var local = base
                    local.accounts.append(AuditStoreRecord(id: "n\(i)", name: "N"))
                    try await store.patch(base: base, local: local)
                }
            }
            try await group.waitForAll()
        }
        let end = try await stores[0].load()
        same(end.unknownTopLevel["total"], .int(count * rounds), "no edit is lost")
        same((0..<count).filter { end.accounts[0].unknownFields["w\($0)"] == .int(rounds) }.count, count, "nor any writer's own field")
        same(Set(end.accounts.map(\.id)), Set(["a", "b", "c"] + (0..<count).map { "n\($0)" }), "nor any account added")
        same(try names(folder), ["accounts.json", "accounts.lock"], "nothing left behind")
    }

    static func outsideWriter(_ folder: URL) async throws {
        let url = folder.appendingPathComponent("accounts.json"), store = AuditFileStore(fileURL: url)
        let theirs = #"{"accounts":[{"id":"z","name":"Zed"}]}"#
        try put(sample, url)
        same(await refused("a file written without the lock during an edit") {
            try await store.edit { $0.accounts = []; try Data(theirs.utf8).write(to: url) }
        }, .changedMeanwhile, "is noticed")
        same(try text(url), theirs, "and kept")
        try FileManager.default.removeItem(at: url)
        same(await refused("one that appears") {
            try await store.edit { $0.unknownTopLevel["x"] = .null; try Data(theirs.utf8).write(to: url) }
        }, .changedMeanwhile, "is noticed")
        same(try text(url), theirs, "and kept")
        same(await refused("one that goes") {
            try await store.edit { $0.accounts = []; try FileManager.default.removeItem(at: url) }
        }, .changedMeanwhile, "is noticed")
        check(access(url.path, F_OK) != 0, "and stays gone")
        same(try names(folder), ["accounts.lock"], "nothing left behind")
    }
}
