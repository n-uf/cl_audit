// Standalone checks for Sources/IconHostIntegrity.swift: the bundle fingerprint, the bundle lock and the atomic swap.
// Foundation + Darwin + CryptoKit only. Everything happens in one throwaway folder under TMPDIR (or /tmp when unset), removed at the end:
//   swiftc -swift-version 6 -target arm64-apple-macos13.0 Sources/IconHostIntegrity.swift Checks/tools/icon_host_integrity_check.swift \
//     -o /tmp/icon_host_integrity_check && /tmp/icon_host_integrity_check

import CryptoKit
import Darwin
import Foundation

@main
@MainActor
enum IconHostIntegrityCheckMain {
    typealias Fingerprint = IconHostIntegrity.BundleFingerprint
    typealias ReadError = IconHostIntegrity.ReadError

    static var passed = 0, failed = 0, made = 0
    static var root = URL(fileURLWithPath: "/tmp", isDirectory: true)
    static let program = "AuditIconHost"
    static let fm = FileManager.default

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if condition { passed += 1 } else {
            failed += 1
            fputs("FAIL (line \(line)): \(message)\n", stderr)
        }
    }

    static func main() async {
        let tempBase: String = {
            if let env = ProcessInfo.processInfo.environment["TMPDIR"], !env.isEmpty {
                var trimmed = env
                while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
                if !trimmed.isEmpty { return trimmed }
            }
            return "/tmp"
        }()
        var template = Array("\(tempBase)/icon-host-integrity-check.XXXXXX".utf8CString)
        guard let folder = mkdtemp(&template) else { fputs("no temporary folder\n", stderr); exit(2) }
        root = URL(fileURLWithPath: String(cString: folder), isDirectory: true)

        do {
            try fingerprints()
            try canonicalPlists()
            try brokenPlists()
            try links()
            try oddFiles()
            try names()
            try locks()
            try lockHeldByAnotherProcess()
            try freshInstall()
            try replacement()
            try refusals()
            try await replacedBeforeTheLock()
            try refusedDestinations()
            try overlaps()
            try await neverMissing()
        } catch {
            check(false, "unexpected error: \(error)")
        }

        _ = chmodAll(root)
        try? fm.removeItem(at: root)
        check(!fm.fileExists(atPath: root.path), "the temporary folder is gone")
        print("icon_host_integrity_check: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: Helpers

    static func folder(_ name: String = "case") throws -> URL {
        made += 1
        let url = root.appendingPathComponent("\(name)-\(made)", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    static let info: [String: Any] = [
        "CFBundleIdentifier": "org.example.icon", "CFBundleExecutable": program, "CFBundleVersion": "42", "LSUIElement": true, "Count": 1,
        "Ratio": 1.5, "Made": Date(timeIntervalSinceReferenceDate: 1000), "Blob": Data([1, 2, 3]),
        "Types": [["Name": "one", "Role": "Viewer"], ["Name": "two", "Role": "Editor"]],
    ]

    static func plist(_ value: Any, _ format: PropertyListSerialization.PropertyListFormat = .xml) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: format, options: 0)
    }

    @discardableResult
    static func bundle(_ url: URL, program bytes: Data = Data("program one".utf8), info: Data? = nil) throws -> URL {
        let macOS = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try bytes.write(to: macOS.appendingPathComponent(program))
        try (info ?? plist(Self.info)).write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }

    static func fingerprint(_ url: URL) throws -> Fingerprint { try IconHostIntegrity.fingerprint(of: url, executableName: program) }

    static func stale(_ url: URL, _ expected: Fingerprint) -> Bool {
        IconHostIntegrity.needsInstall(installed: url, executableName: program, expected: expected)
    }

    static func digest(_ xml: String) throws -> String {
        let text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\">\(xml)</plist>"
        return try IconHostIntegrity.plistSHA256(of: Array(text.utf8))
    }

    static func digest(_ data: Data) throws -> String { try IconHostIntegrity.plistSHA256(of: Array(data)) }

    static func readError(_ body: () throws -> Void) -> ReadError? {
        do { try body(); return nil } catch { return error as? ReadError }
    }

    static func swapError(_ body: () throws -> Void) -> BundleSwapError? {
        do { try body(); return nil } catch { return error as? BundleSwapError }
    }

    static func exists(_ url: URL) -> Bool { var st = stat(); return lstat(url.path, &st) == 0 }
    static func inode(_ url: URL) -> ino_t? { var st = stat(); return lstat(url.path, &st) == 0 ? st.st_ino : nil }
    static func mode(_ url: URL) -> mode_t? { var st = stat(); return lstat(url.path, &st) == 0 ? st.st_mode & 0o777 : nil }

    /// Every file under `url` with its bytes, and the inode of each item: equal only when nothing was touched.
    static func snapshot(_ url: URL) -> [String: Data] {
        var out: [String: Data] = [".": Data("\(inode(url) ?? 0)".utf8)]
        for name in fm.enumerator(atPath: url.path)?.compactMap({ $0 as? String }) ?? [] {
            let item = url.appendingPathComponent(name)
            out[name] = Data("\(inode(item) ?? 0):".utf8) + (fm.contents(atPath: item.path) ?? Data())
        }
        return out
    }

    static func chmodAll(_ url: URL) -> Bool {
        chmod(url.path, 0o700)
        for name in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] {
            let item = url.appendingPathComponent(name)
            var st = stat()
            if lstat(item.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR { _ = chmodAll(item) }
        }
        return true
    }

    // MARK: Fingerprint

    static func fingerprints() throws {
        let dir = try folder(), app = try bundle(dir.appendingPathComponent("A.app"))
        let whole = try fingerprint(app)
        check(whole == (try fingerprint(app)), "the same bundle has the same fingerprint twice")
        check(!stale(app, whole), "an intact bundle needs no install")
        check(!stale(URL(fileURLWithPath: app.path + "/"), whole), "nor with a slash after its path")

        let abc = try bundle(dir.appendingPathComponent("Abc.app"), program: Data("abc".utf8))
        check(try fingerprint(abc).executableSHA256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
              "the program's digest is SHA-256 in lowercase hex (the standard's own example)")
        check(try fingerprint(abc).plistSHA256 == whole.plistSHA256, "another program leaves the plist's digest alone")
        check(whole.plistSHA256.count == 64 && whole.plistSHA256.allSatisfy { "0123456789abcdef".contains($0) }, "the plist's digest is lowercase hex")

        let json = try JSONEncoder().encode(whole)
        check(try JSONDecoder().decode(Fingerprint.self, from: json) == whole, "a fingerprint survives being saved")
        check((try JSONSerialization.jsonObject(with: json) as? [String: String])?.keys.sorted() == ["executableSHA256", "plistSHA256"],
              "it is saved under its two names")

        // a program of several reads, and one changed byte of it at the start, in the middle, at the end
        var big = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let large = try bundle(dir.appendingPathComponent("Large.app"), program: big), before = try fingerprint(large)
        var hash = SHA256()
        big.withUnsafeBytes { hash.update(bufferPointer: $0) }
        check(before.executableSHA256 == hash.finalize().map { String(format: "%02x", $0) }.joined(), "a program of several reads is hashed whole")
        for at in [0, 100_000, 199_999] {
            big[at] ^= 1
            try bundle(large, program: big)
            check(stale(large, before), "byte \(at) of the program changed: install again")
            check(try fingerprint(large).plistSHA256 == before.plistSHA256, "and only the program's digest differs (byte \(at))")
            big[at] ^= 1
        }
        try bundle(large, program: big)
        check(!stale(large, before), "the byte put back: no install")
        try bundle(large, program: big + Data([0]))
        check(stale(large, before), "one byte more: install again")
        try bundle(large, program: big.dropLast())
        check(stale(large, before), "one byte less: install again")

        // one byte of the plist
        var text = try plist(info)
        let version = try start(text, "42")
        text[version] = UInt8(ascii: "5")
        try bundle(app, info: text)
        check(stale(app, whole), "one byte of Info.plist changed: install again")
        check(try fingerprint(app).executableSHA256 == whole.executableSHA256, "and only the plist's digest differs")

        // one hex digit of what is expected
        try bundle(app)
        check(!stale(app, whole), "Info.plist put back: no install")
        check(stale(app, Fingerprint(executableSHA256: whole.executableSHA256, plistSHA256: whole.executableSHA256)), "another plist expected")
        check(stale(app, Fingerprint(executableSHA256: whole.plistSHA256, plistSHA256: whole.plistSHA256)), "another program expected")
        check(stale(app, Fingerprint(executableSHA256: "", plistSHA256: "")), "an empty expectation matches nothing")

        // missing parts
        check(stale(dir.appendingPathComponent("None.app"), whole), "no bundle: install")
        check(readError { _ = try fingerprint(dir.appendingPathComponent("None.app")) } == .missing("the bundle"), "a missing bundle is named")
        check(stale(dir.appendingPathComponent("no/None.app"), whole), "no folder of the bundle: install")
        for (part, name) in [("Contents/Info.plist", "Contents/Info.plist"), ("Contents/MacOS/\(program)", "the program"), ("Contents/MacOS", "Contents/MacOS"),
                             ("Contents", "Contents")] {
            let broken = try bundle(try folder().appendingPathComponent("A.app"))
            try fm.removeItem(at: broken.appendingPathComponent(part))
            check(stale(broken, whole), "no \(part): install")
            check(readError { _ = try fingerprint(broken) } == .missing(name), "no \(part): it is named")
        }
    }

    /// Where `text` starts in `data`.
    static func start(_ data: Data, _ text: String) throws -> Data.Index {
        guard let range = data.range(of: Data(text.utf8)) else { throw CocoaError(.formatting) }
        return range.lowerBound
    }

    // MARK: Info.plist

    static func canonicalPlists() throws {
        let xml = try plist(info), binary = try plist(info, .binary)
        check(xml != binary, "XML and binary are other bytes")
        check(try digest(xml) == digest(binary), "XML and binary have one digest")

        let dir = try folder(), app = try bundle(dir.appendingPathComponent("A.app"), info: xml), whole = try fingerprint(app)
        try bundle(app, info: binary)
        check(!stale(app, whole), "a bundle whose Info.plist became binary needs no install")

        let ab = "<dict><key>a</key><integer>1</integer><key>b</key><dict><key>x</key><true/><key>y</key><false/></dict></dict>"
        let ba = "<dict>\n  <key>b</key>\n  <dict><key>y</key><false/><key>x</key><true/></dict>\n  <!-- a note --><key>a</key><integer>1</integer>\n</dict>"
        check(try digest(ab) == digest(ba), "the order of keys, at any depth, and white space make no difference")

        // each pair says two things
        let pairs: [(String, String, String)] = [
            ("another value", "<string>1</string>", "<string>2</string>"),
            ("1 and \"1\"", "<integer>1</integer>", "<string>1</string>"),
            ("1 and 1.0", "<integer>1</integer>", "<real>1</real>"),
            ("1 and true", "<integer>1</integer>", "<true/>"),
            ("0 and false", "<integer>0</integer>", "<false/>"),
            ("1.0 and true", "<real>1</real>", "<true/>"),
            ("true and false", "<true/>", "<false/>"),
            ("true and \"true\"", "<true/>", "<string>true</string>"),
            ("1.5 and the next number", "<real>1.5</real>", "<real>1.5000000000000002</real>"),
            ("-1 and the largest integer", "<integer>-1</integer>", "<integer>18446744073709551615</integer>"),
            ("two large integers", "<integer>9007199254740993</integer>", "<integer>9007199254740992</integer>"),
            ("two dates a second apart", "<date>2020-01-01T00:00:00Z</date>", "<date>2020-01-01T00:00:01Z</date>"),
            ("a date and its text", "<date>2020-01-01T00:00:00Z</date>", "<string>2020-01-01T00:00:00Z</string>"),
            ("data and text", "<data>YWI=</data>", "<string>ab</string>"),
            ("two data", "<data>YWI=</data>", "<data>YWM=</data>"),
            ("no data and no text", "<data></data>", "<string></string>"),
            ("an empty list and an empty dictionary", "<array/>", "<dict/>"),
            ("the order of a list", "<array><string>a</string><string>b</string></array>", "<array><string>b</string><string>a</string></array>"),
            ("where a list's texts end", "<array><string>ab</string><string>c</string></array>", "<array><string>a</string><string>bc</string></array>"),
            ("where a list ends", "<array><array><true/></array><true/></array>", "<array><array><true/><true/></array></array>"),
            ("a space after a text", "<string>a</string>", "<string>a </string>"),
            ("a letter's case", "<string>a</string>", "<string>A</string>"),
            ("two spellings of an accented letter", "<string>\u{e9}</string>", "<string>e\u{301}</string>"),
        ]
        for (what, one, two) in pairs {
            check(try digest("<dict><key>k</key>\(one)</dict>") != digest("<dict><key>k</key>\(two)</dict>"), "told apart: \(what)")
        }
        check(try digest("<dict><key>k</key><true/></dict>") != digest("<dict><key>K</key><true/></dict>"), "told apart: a key's name")
        check(try digest("<dict><key>k</key><true/></dict>") != digest("<dict><key>k</key><true/><key>l</key><true/></dict>"), "told apart: a key more")
        check(try digest("<dict><key>a</key><string>b</string></dict>") != digest("<dict><key>b</key><string>a</string></dict>"),
              "told apart: a key and its value the other way round")
        check(try digest("<dict><key>\u{e9}</key><true/><key>e\u{301}</key><false/></dict>")
                != digest("<dict><key>\u{e9}</key><false/><key>e\u{301}</key><true/></dict>"), "two spellings of a key are two keys")

        // values of every type and the ends of their ranges, both ways
        let ends: [String: Any] = ["min": Int64.min, "max": UInt64.max, "zero": 0, "minus": -1, "tiny": 5e-324, "huge": 1.7976931348623157e308,
                                   "text": "a\u{1F600}\u{e9}", "empty": "", "none": [Any](), "date": Date(timeIntervalSinceReferenceDate: -86400), "data": Data()]
        check(try digest(plist(ends)) == digest(plist(ends, .binary)), "the ends of every type's range: XML and binary have one digest")
        check(try digest("<dict/>") == digest(plist([String: Any](), .binary)), "an empty dictionary: XML and binary have one digest")

        // numbers with more than one form: XML writes one zero and one NaN, a binary list has any
        func said(_ value: String) throws -> String { try digest("<dict><key>k</key>\(value)</dict>") }
        let real: UInt8 = 0x23, date: UInt8 = 0x33
        let zero = try said("<real>0.0</real>"), nan = try said("<real>nan</real>"), start = try said("<date>2001-01-01T00:00:00Z</date>")
        check(binaryPlist(real, -0.0) != binaryPlist(real, 0.0), "-0.0 and 0.0 are other bytes in a binary list")
        check(try said("<real>-0.0</real>") == zero, "-0.0 and 0.0 have one digest in XML")
        for minus in [false, true] {
            let value = minus ? -0.0 : 0.0
            check(try digest(binaryPlist(real, value)) == zero, "\(value): XML and hand-made binary have one digest")
            check(try digest(plist(["k": value], .binary)) == zero, "\(value): XML and Foundation's binary have one digest")
            check(try digest(plist(["k": value])) == zero, "\(value): so has Foundation's XML")
            check(try digest(binaryPlist(date, value)) == start, "a date of \(value): XML and hand-made binary have one digest")
            check(try digest(plist(["k": Date(timeIntervalSinceReferenceDate: value)], .binary)) == start, "a date of \(value): so has Foundation's binary")
        }
        check(try digest(plist(["k": Double.nan])) == nan && digest(plist(["k": Double.nan], .binary)) == nan, "NaN: XML and binary have one digest")
        let dateNaN = try digest(binaryPlist(date, .nan))
        for (what, value) in [("NaN", Double.nan), ("NaN with a sign", -Double.nan), ("NaN with a payload", Double(nan: 5, signaling: false)),
                              ("a signaling NaN", Double(nan: 5, signaling: true))] {
            check(try digest(binaryPlist(real, value)) == nan, "\(what): XML and binary have one digest")
            check(try digest(binaryPlist(date, value)) == dateNaN, "a date of \(what): every NaN has one digest")
        }
        check(Set([zero, nan, start, dateNaN]).count == 4, "told apart: zero, NaN, the date zero and a date that is NaN")
        check(try digest(binaryPlist(real, -5e-324)) != zero && said("<integer>0</integer>") != zero, "told apart: 0.0, the number just below it and the integer 0")
        check(try digest(binaryPlist(date, -1)) != start && digest(binaryPlist(date, 0.001)) != start, "told apart: the date zero and those next to it")
    }

    /// A binary property list written by hand, {"k": value}, `value` with these very bits. `marker`: 0x23 a real, 0x33 a date.
    static func binaryPlist(_ marker: UInt8, _ value: Double) -> Data {
        func word(_ bits: UInt64) -> [UInt8] { (0..<8).reversed().map { UInt8(truncatingIfNeeded: bits >> (UInt64($0) * 8)) } }
        var file = Array("bplist00".utf8) + [0xd1, 1, 2, 0x51, UInt8(ascii: "k"), marker] + word(value.bitPattern)
        let table = UInt64(file.count)
        file += [8, 11, 13, 0, 0, 0, 0, 0, 0, 1, 1]
        for number in [3, 0, table] { file += word(number) }
        return Data(file)
    }

    static func brokenPlists() throws {
        let whole = try fingerprint(try bundle(try folder().appendingPathComponent("A.app")))
        for (what, bytes) in [("no bytes", Data()), ("no property list", Data([0xff, 0, 1])), ("half of one", try plist(info).prefix(200)),
                              ("a list at the root", try plist(["a"])), ("a text at the root", try plist("a"))] {
            let app = try bundle(try folder().appendingPathComponent("A.app"), info: bytes)
            check(stale(app, whole), "Info.plist is \(what): install")
            if case .malformedPlist? = readError({ _ = try fingerprint(app) }) { check(true, "") } else { check(false, "Info.plist is \(what): said so") }
        }
        func nested(_ depth: Int) -> String {
            "<dict><key>k</key>" + String(repeating: "<array>", count: depth) + String(repeating: "</array>", count: depth) + "</dict>"
        }
        check((try? digest(nested(20))) != nil, "20 lists in one another are read")
        check(readError { _ = try digest(nested(200)) } == .malformedPlist("nested too deep"), "200 are refused")

        // a binary list of 40 lists, each naming the next one twice: some 200 bytes that unfold to 2^40 values
        let levels = 40
        var objects: [[UInt8]] = [[0xd1, 1, 2], [0x51, UInt8(ascii: "k")]]
        for i in 0..<levels { objects.append([0xa2, UInt8(i + 3), UInt8(i + 3)]) }
        objects.append([0x09])
        var bomb = Array("bplist00".utf8), offsets: [UInt8] = []
        for object in objects { offsets.append(UInt8(bomb.count)); bomb += object }
        let table = bomb.count
        bomb += offsets + [0, 0, 0, 0, 0, 0, 1, 1]
        for number in [objects.count, 0, table] { bomb += (0..<8).reversed().map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) } }
        check((try? PropertyListSerialization.propertyList(from: Data(bomb), options: [], format: nil)) != nil, "the list that unfolds is a property list")
        check(readError { _ = try IconHostIntegrity.plistSHA256(of: bomb) } == .malformedPlist("too large when unfolded"), "and it is refused, soon")
    }

    // MARK: Links and odd files

    static func links() throws {
        let parts: [(String, String)] = [("", "the bundle"), ("Contents", "Contents"), ("Contents/MacOS", "Contents/MacOS"),
                                         ("Contents/MacOS/\(program)", "the program"), ("Contents/Info.plist", "Contents/Info.plist")]
        for (part, name) in parts {
            let dir = try folder("link"), app = try bundle(dir.appendingPathComponent("A.app")), whole = try fingerprint(app)
            let item = part.isEmpty ? app : app.appendingPathComponent(part), moved = dir.appendingPathComponent("moved")
            try fm.moveItem(at: item, to: moved)
            try fm.createSymbolicLink(at: item, withDestinationURL: moved)
            check(fm.contents(atPath: app.appendingPathComponent("Contents/Info.plist").path) != nil, "the link in place of \(name) leads to the same bytes")
            check(stale(app, whole), "a link in place of \(name): install")
            check(readError { _ = try fingerprint(app) } == .symlinkRefused(name), "a link in place of \(name): refused as one")
            try fm.removeItem(at: item)
            try fm.createSymbolicLink(atPath: item.path, withDestinationPath: "nowhere")
            check(stale(app, whole), "a link to nothing in place of \(name): install")
        }
        let dir = try folder("link"), app = try bundle(dir.appendingPathComponent("A.app")), whole = try fingerprint(app)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("L.app"), withDestinationURL: app)
        check(stale(URL(fileURLWithPath: dir.path + "/L.app/"), whole), "a slash after a link's name doesn't follow it")
        check(stale(URL(fileURLWithPath: dir.path + "/L.app/."), whole), "nor does a dot after it")
    }

    static func oddFiles() throws {
        let dir = try folder(), app = try bundle(dir.appendingPathComponent("A.app")), whole = try fingerprint(app)
        let exe = app.appendingPathComponent("Contents/MacOS/\(program)"), plistFile = app.appendingPathComponent("Contents/Info.plist")

        // sizes: at the bound, and one byte over
        check(truncate(exe.path, off_t(IconHostIntegrity.maxExecutableBytes)) == 0 && (try? fingerprint(app)) != nil, "a program at the bound is read")
        check(truncate(exe.path, off_t(IconHostIntegrity.maxExecutableBytes) + 1) == 0 && stale(app, whole), "a program over the bound: install")
        check(readError { _ = try fingerprint(app) } == .tooLarge("the program", limit: IconHostIntegrity.maxExecutableBytes), "and it is refused for its size")
        try bundle(app)
        let full = try plist(info), pad = IconHostIntegrity.maxPlistBytes - full.count
        try bundle(app, info: full + Data(repeating: UInt8(ascii: "\n"), count: pad))
        check(!stale(app, whole), "an Info.plist padded to the bound is read, and says the same")
        try bundle(app, info: full + Data(repeating: UInt8(ascii: "\n"), count: pad + 1))
        check(stale(app, whole), "an Info.plist over the bound: install")
        check(readError { _ = try fingerprint(app) } == .tooLarge("Contents/Info.plist", limit: IconHostIntegrity.maxPlistBytes), "and it is refused for its size")
        try bundle(app)

        // no regular file, no folder
        for (item, name) in [(exe, "the program"), (plistFile, "Contents/Info.plist")] {
            let bytes = fm.contents(atPath: item.path) ?? Data()
            try fm.removeItem(at: item)
            check(mkfifo(item.path, 0o600) == 0 && readError { _ = try fingerprint(app) } == .notRegularFile(name), "a pipe in place of \(name): refused, not waited for")
            try fm.removeItem(at: item)
            try fm.createDirectory(at: item, withIntermediateDirectories: false)
            check(readError { _ = try fingerprint(app) } == .notRegularFile(name), "a folder in place of \(name): refused")
            try fm.removeItem(at: item)
            try bytes.write(to: item)
        }
        check(!stale(app, whole), "all put back: no install")
        check(chmod(exe.path, 0) == 0 && stale(app, whole), "a program that can't be read: install")
        check(readError { _ = try fingerprint(app) } == .unreadable("the program", EACCES), "and it says why")
        let file = dir.appendingPathComponent("File.app")
        try Data("x".utf8).write(to: file)
        check(readError { _ = try fingerprint(file) } == .notDirectory("the bundle"), "a file in place of the bundle: refused")
    }

    static func names() throws {
        let app = try bundle(try folder().appendingPathComponent("A.app")), whole = try fingerprint(app)
        for name in ["", ".", "..", "/", "a/b", "../Info.plist", "/\(program)", "\(program)/", "\(program)\0", "\0", "/\u{301}", String(repeating: "a", count: 256)] {
            check(readError { _ = try IconHostIntegrity.fingerprint(of: app, executableName: name) } == .invalidExecutableName,
                  "no program's name: \(name.prefix(20).debugDescription)")
            check(IconHostIntegrity.needsInstall(installed: app, executableName: name, expected: whole), "and it needs an install")
        }
        try Data("dots".utf8).write(to: app.appendingPathComponent("Contents/MacOS/..a.b"))
        check((try? IconHostIntegrity.fingerprint(of: app, executableName: "..a.b")) != nil, "a name with dots in it is a name")
        guard let web = URL(string: "https://example.com/A.app") else { throw CocoaError(.formatting) }
        check(readError { _ = try fingerprint(web) } == .invalidBundlePath, "an address of the web is no bundle")
        check(readError { _ = try fingerprint(URL(fileURLWithPath: "/")) } == .invalidBundlePath, "nor is the root folder")
    }

    // MARK: Lock

    static func locks() throws {
        let dir = try folder("lock"), file = dir.appendingPathComponent("bundles.lock")
        let first = try BundleSwapLock.acquire(at: file, timeout: 0)
        check(mode(file) == 0o600, "the lock file is 0600")
        check(swapError { _ = try BundleSwapLock.acquire(at: file, timeout: 0) } == .lockTimeout, "held: no second one, at once")
        check(swapError { _ = try BundleSwapLock.acquire(at: file, timeout: .nan) } == .lockTimeout, "nor with a timeout that is no number")
        check(swapError { _ = try BundleSwapLock.acquire(at: file, timeout: -1) } == .lockTimeout, "nor with one below zero")
        let start = ProcessInfo.processInfo.systemUptime
        check(swapError { _ = try BundleSwapLock.acquire(at: file, timeout: 0.2) } == .lockTimeout, "nor after a wait")
        let waited = ProcessInfo.processInfo.systemUptime - start
        check(waited >= 0.2 && waited < 5, "which is as long as asked")
        first.release()
        first.release()
        var second: BundleSwapLock? = try BundleSwapLock.acquire(at: file, timeout: 0)
        check(second != nil, "let go: the next one has it")
        first.release()
        check(swapError { _ = try BundleSwapLock.acquire(at: file, timeout: 0) } == .lockTimeout, "letting go twice takes nothing from the next one")
        second = nil
        check((try? BundleSwapLock.acquire(at: file, timeout: 0)) != nil, "a lock nobody keeps is let go")

        chmod(file.path, 0o644)
        try BundleSwapLock.acquire(at: file, timeout: 0).release()
        check(mode(file) == 0o600, "a lock file others could read is made 0600 again")

        // in place of the file or its folder
        let target = dir.appendingPathComponent("target"), link = dir.appendingPathComponent("link.lock")
        try Data("mine".utf8).write(to: target)
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        check(swapError { _ = try BundleSwapLock.acquire(at: link, timeout: 0) } == .lockSymlinkRefused, "a link is no lock")
        check(fm.contents(atPath: target.path) == Data("mine".utf8), "and what it leads to is left alone")
        let dangling = dir.appendingPathComponent("dangling.lock")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: "made")
        check(swapError { _ = try BundleSwapLock.acquire(at: dangling, timeout: 0) } == .lockSymlinkRefused && !exists(dir.appendingPathComponent("made")),
              "a link to nothing makes no file")
        let place = dir.appendingPathComponent("folder.lock"), pipe = dir.appendingPathComponent("pipe.lock")
        try fm.createDirectory(at: place, withIntermediateDirectories: false)
        check(swapError { _ = try BundleSwapLock.acquire(at: place, timeout: 0) } == .lockNotRegularFile, "a folder is no lock")
        check(mkfifo(pipe.path, 0o600) == 0 && swapError { _ = try BundleSwapLock.acquire(at: pipe, timeout: 0) } == .lockNotRegularFile, "a pipe is no lock")
        let linkedFolder = dir.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: linkedFolder, withDestinationURL: place)
        check(swapError { _ = try BundleSwapLock.acquire(at: linkedFolder.appendingPathComponent("bundles.lock"), timeout: 0) } == .lockSymlinkRefused,
              "a folder that is a link holds no lock")
        for way in ["linked//bundles.lock", "linked///bundles.lock", "linked/./bundles.lock", "linked/.//./bundles.lock"] {
            check(swapError { _ = try BundleSwapLock.acquire(at: URL(fileURLWithPath: dir.path + "/" + way), timeout: 0) } == .lockSymlinkRefused,
                  "nor does it as \(way)")
        }
        check(try fm.contentsOfDirectory(atPath: place.path).isEmpty, "and no lock file is made where it leads to")
        let plain = try BundleSwapLock.acquire(at: place.appendingPathComponent("bundles.lock"), timeout: 0)
        check(swapError { _ = try BundleSwapLock.acquire(at: URL(fileURLWithPath: place.path + "//bundles.lock"), timeout: 0) } == .lockTimeout,
              "a real folder with two slashes after it holds the same lock")
        plain.release()
        for way in ["/tmp", "//tmp", "/./tmp"] {
            check(readError { _ = try fingerprint(URL(fileURLWithPath: way)) } == .symlinkRefused("the bundle"), "\(way) is looked for in the root folder")
        }

        let fresh = dir.appendingPathComponent("new/bundles.lock")
        check((try? BundleSwapLock.acquire(at: fresh, timeout: 0)) != nil && mode(fresh.deletingLastPathComponent()) == 0o700, "the lock's folder is made, 0700")
        check(swapError { _ = try BundleSwapLock.acquire(at: dir.appendingPathComponent("no/no/bundles.lock"), timeout: 0) } == .lockFailed(ENOENT),
              "but not the folders above it")
        let shut = dir.appendingPathComponent("shut")
        try fm.createDirectory(at: shut, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        check(swapError { _ = try BundleSwapLock.acquire(at: shut.appendingPathComponent("bundles.lock"), timeout: 0) } == .lockFailed(EACCES),
              "a lock file that can't be made is an error, not a pass")
    }

    static func lockHeldByAnotherProcess() throws {
        let dir = try folder("lock"), file = dir.appendingPathComponent("bundles.lock")
        let live = try bundle(dir.appendingPathComponent("Live.app"))
        let staged = try bundle(dir.appendingPathComponent("Staged.app"), program: Data("program two".utf8)), next = try fingerprint(staged)
        let before = snapshot(live)

        // lockf holds the file (a flock) for as long as cat runs: until its input ends
        let other = Process(), input = Pipe(), output = Pipe()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        other.arguments = ["-k", file.path, "/bin/cat"]
        other.standardInput = input
        other.standardOutput = output
        try other.run()
        // (cat says the byte back once it runs, and it runs once the lock is held)
        try input.fileHandleForWriting.write(contentsOf: Data([1]))
        check(output.fileHandleForReading.readData(ofLength: 1).count == 1, "another process holds the lock")

        check(swapError { _ = try BundleSwapLock.acquire(at: file, timeout: 0.05) } == .lockTimeout, "held by another process: no lock")
        var asked = false
        check(swapError {
            try AtomicBundleSwap.replace(destination: live, withStaged: staged, lockURL: file, executableName: program, expected: next, timeout: 0.05,
                                         verify: { _ in asked = true; return true })
        } == .lockTimeout, "and no swap")
        check(snapshot(live) == before, "the live bundle is untouched without the lock")
        check(!asked, "nothing is verified without the lock")
        check(!exists(staged), "the staged bundle is cleaned up")

        let absent = dir.appendingPathComponent("Absent.app"), again = try bundle(dir.appendingPathComponent("Again.app"))
        check(swapError {
            try AtomicBundleSwap.replace(destination: absent, withStaged: again, lockURL: file, executableName: program, expected: try fingerprint(again), timeout: 0)
        } == .lockTimeout && !exists(absent), "no first install without the lock either")

        try input.fileHandleForWriting.close()
        other.waitUntilExit()
        let last = try bundle(dir.appendingPathComponent("Last.app"), program: Data("program two".utf8))
        check(try AtomicBundleSwap.replace(destination: live, withStaged: last, lockURL: file, executableName: program, expected: next) == .replaced(leftover: nil)
                && !stale(live, next), "the other process gone: the swap goes through")
    }

    // MARK: Swap

    struct Place {
        let dir: URL, live: URL, staged: URL, lock: URL
        let next: Fingerprint
        @MainActor func replace(expected: Fingerprint? = nil, verify: ((URL) throws -> Bool)? = nil) throws -> AtomicBundleSwap.Outcome {
            try AtomicBundleSwap.replace(destination: live, withStaged: staged, lockURL: lock, executableName: program, expected: expected ?? next, timeout: 0, verify: verify)
        }
    }

    /// A staged bundle, and a live one of another program unless `live` is false.
    static func place(live: Bool = true) throws -> Place {
        let dir = try folder("swap"), staged = try bundle(dir.appendingPathComponent(".staged.app"), program: Data("program two".utf8))
        let at = dir.appendingPathComponent("Live.app")
        if live { try bundle(at) }
        return Place(dir: dir, live: at, staged: staged, lock: dir.appendingPathComponent("bundles.lock"), next: try fingerprint(staged))
    }

    static func unlocked(_ p: Place) -> Bool { (try? BundleSwapLock.acquire(at: p.lock, timeout: 0)) != nil }

    static func freshInstall() throws {
        let p = try place(live: false), id = inode(p.staged)
        check(stale(p.live, p.next), "nothing installed: install")
        check(try p.replace() == .installed, "a first install says so")
        check(!stale(p.live, p.next), "and is the bundle expected")
        check(inode(p.live) == id && !exists(p.staged), "by one rename of the staged bundle")
        check(unlocked(p), "the lock is let go")

        let q = try place(live: false)
        var seen: URL?, held = false
        _ = try q.replace(verify: { seen = $0; held = !unlocked(q); return !exists(q.live) })
        check(seen == q.staged, "verify is given the staged bundle, before anything is at the destination")
        check(held, "and is asked under the lock")

        let r = try place(live: false)
        check(swapError { _ = try r.replace(verify: { _ in false }) } == .verifyFailed && !exists(r.live) && !exists(r.staged),
              "a first install that isn't accepted leaves nothing")
        let s = try place(live: false), nowhere = s.dir.appendingPathComponent("no/Live.app")
        check(swapError {
            try AtomicBundleSwap.replace(destination: nowhere, withStaged: s.staged, lockURL: s.lock, executableName: program, expected: s.next, timeout: 0)
        } == .renameFailed(ENOENT) && !exists(s.staged), "no folder to install into: an error, and the staged bundle is cleaned up")
    }

    static func replacement() throws {
        let p = try place(), id = inode(p.staged)
        try Data("old only".utf8).write(to: p.live.appendingPathComponent("Contents/old"))
        check(stale(p.live, p.next), "another program is installed: install")
        check(try p.replace(verify: { _ in true }) == .replaced(leftover: nil), "a replacement says so")
        check(!stale(p.live, p.next) && inode(p.live) == id, "the staged bundle itself is in place")
        check(!exists(p.live.appendingPathComponent("Contents/old")), "nothing of the old one is mixed in")
        check(!exists(p.staged), "the old one is removed")
        check(try fm.contentsOfDirectory(atPath: p.dir.path).sorted() == ["Live.app", "bundles.lock"], "and nothing else is left")
        check(unlocked(p), "the lock is let go")

        // a live bundle that is damaged is still replaced
        let q = try place()
        try fm.removeItem(at: q.live.appendingPathComponent("Contents"))
        check(try q.replace() == .replaced(leftover: nil) && !stale(q.live, q.next), "an empty folder in place of the bundle is replaced")

        // an old bundle that can't be removed: the new one is in place, and the caller hears of the rest
        let r = try place()
        chmod(r.live.appendingPathComponent("Contents").path, 0o500)
        check(try r.replace() == .replaced(leftover: r.staged) && exists(r.staged), "an old bundle that can't be removed is told of")
        check(!stale(r.live, r.next), "and the new one is in place")

        // a link inside the old bundle: what it leads to isn't removed with it
        let s = try place(), kept = s.dir.appendingPathComponent("kept")
        try fm.createDirectory(at: kept, withIntermediateDirectories: false)
        try Data("kept".utf8).write(to: kept.appendingPathComponent("file"))
        try fm.createSymbolicLink(at: s.live.appendingPathComponent("Contents/link"), withDestinationURL: kept)
        _ = try s.replace()
        check(fm.contents(atPath: kept.appendingPathComponent("file").path) == Data("kept".utf8), "removing the old bundle follows no link in it")
    }

    static func refusals() throws {
        struct No: Error {}
        func untouched(_ what: String, _ wanted: BundleSwapError?, _ p: Place, expected: Fingerprint? = nil, verify: ((URL) throws -> Bool)? = nil) {
            let before = snapshot(p.live)
            var error: Error?
            do { _ = try p.replace(expected: expected, verify: verify) } catch let e { error = e }
            check(error != nil && (wanted == nil || error as? BundleSwapError == wanted), "\(what): refused (\(error.map { "\($0)" } ?? "it went through"))")
            check(before.count > 3 && snapshot(p.live) == before, "\(what): the live bundle is byte for byte what it was")
            check(!exists(p.staged), "\(what): the staged bundle is cleaned up")
            check(unlocked(p), "\(what): the lock is let go")
        }
        untouched("verify says no", .verifyFailed, try place(), verify: { _ in false })
        untouched("verify fails", nil, try place(), verify: { _ in throw No() })
        let old = try place()
        untouched("another bundle expected", .stagedMismatch, old, expected: try fingerprint(old.live))

        let changed = try place()
        untouched("verify changes the bundle", .stagedMismatch, changed, verify: {
            try Data("program three".utf8).write(to: $0.appendingPathComponent("Contents/MacOS/\(program)")); return true
        })
        let linked = try place(), real = linked.dir.appendingPathComponent("real")
        try fm.moveItem(at: linked.staged, to: real)
        try fm.createSymbolicLink(at: linked.staged, withDestinationURL: real)
        untouched("the staged bundle is a link", .stagedUnreadable(.symlinkRefused("the bundle")), linked)
        check((try? fingerprint(real)) == linked.next, "and what it leads to is left alone")
        let none = try place()
        try fm.removeItem(at: none.staged)
        untouched("there is no staged bundle", .stagedUnreadable(.missing("the bundle")), none)

        // exchanged while it was verified: neither the live bundle nor the stranger is touched
        let traded = try place(), before = snapshot(traded.live), away = traded.dir.appendingPathComponent("away")
        check(swapError {
            _ = try traded.replace(verify: { url in
                try fm.moveItem(at: url, to: away)
                try bundle(url, program: Data("a stranger".utf8))
                return true
            })
        } == .stagedReplaced && snapshot(traded.live) == before, "the staged bundle was exchanged: refused")
        check(exists(traded.staged) && (try? fingerprint(away)) == traded.next, "and what isn't this call's is left alone")

        let badName = try place(), was = snapshot(badName.live)
        check(swapError {
            try AtomicBundleSwap.replace(destination: badName.live, withStaged: badName.staged, lockURL: badName.lock, executableName: "../x", expected: badName.next)
        } == .stagedUnreadable(.invalidExecutableName) && snapshot(badName.live) == was, "a program's name that is a path: refused")

        let badLock = try place(), still = snapshot(badLock.live), other = badLock.dir.appendingPathComponent("other")
        try Data().write(to: other)
        try fm.createSymbolicLink(at: badLock.lock, withDestinationURL: other)
        check(swapError { _ = try badLock.replace() } == .lockSymlinkRefused && snapshot(badLock.live) == still, "a lock that is a link: no swap")
    }

    /// The staged bundle is exchanged for another one, the same byte for byte, while the swap waits for the lock.
    static func replacedBeforeTheLock() async throws {
        let p = try place(), before = snapshot(p.live), away = p.dir.appendingPathComponent("away")
        let lock = try BundleSwapLock.acquire(at: p.lock, timeout: 0)
        // (whoever waits for the lock makes its file 0600 first, and has looked at the staged bundle before that)
        chmod(p.lock.path, 0o644)
        let name = program
        let swap = Task.detached { () -> (error: BundleSwapError?, asked: Bool) in
            var asked = false
            do {
                try AtomicBundleSwap.replace(destination: p.live, withStaged: p.staged, lockURL: p.lock, executableName: name, expected: p.next, timeout: 30,
                                             verify: { _ in asked = true; return true })
                return (nil, asked)
            } catch { return (error as? BundleSwapError, asked) }
        }
        for _ in 0..<1000 where mode(p.lock) != 0o600 { try await Task.sleep(nanoseconds: 5_000_000) }
        check(mode(p.lock) == 0o600, "the swap waits for the lock")
        try fm.moveItem(at: p.staged, to: away)
        try bundle(p.staged, program: Data("program two".utf8))
        check(try fingerprint(p.staged) == p.next, "another bundle that says the same is in the staged one's place")
        let stranger = snapshot(p.staged)
        lock.release()
        let end = await swap.value
        check(end.error == .stagedReplaced, "the staged bundle was exchanged before the lock was had: refused")
        check(!end.asked, "and verify is never given the other one")
        check(snapshot(p.live) == before && snapshot(p.staged) == stranger && (try? fingerprint(away)) == p.next, "nothing is touched")
        check(unlocked(p), "the lock is let go")
    }

    static func refusedDestinations() throws {
        let p = try place(), real = p.dir.appendingPathComponent("Real.app")
        try fm.moveItem(at: p.live, to: real)
        try fm.createSymbolicLink(at: p.live, withDestinationURL: real)
        let before = snapshot(real), link = inode(p.live)
        check(swapError { _ = try p.replace() } == .destinationSymlinkRefused, "a destination that is a link: refused")
        check(inode(p.live) == link && (try? fm.destinationOfSymbolicLink(atPath: p.live.path)) == real.path, "the link is as it was")
        check(snapshot(real) == before, "and so is the bundle it leads to")
        check(!exists(p.staged), "the staged bundle is cleaned up")

        let q = try place(live: false)
        try fm.createSymbolicLink(atPath: q.live.path, withDestinationPath: "nowhere")
        check(swapError { _ = try q.replace() } == .destinationSymlinkRefused && inode(q.live) != nil, "a link to nothing: refused, not taken for a free place")

        let r = try place(live: false)
        try Data("a file".utf8).write(to: r.live)
        check(swapError { _ = try r.replace() } == .destinationNotDirectory && fm.contents(atPath: r.live.path) == Data("a file".utf8), "a file: refused and kept")
    }

    static func overlaps() throws {
        func refused(_ what: String, destination: URL, staged: URL, whole: URL, lock: URL, line: Int = #line) throws {
            let before = snapshot(whole), expected = try fingerprint(whole)
            check(swapError {
                try AtomicBundleSwap.replace(destination: destination, withStaged: staged, lockURL: lock, executableName: program, expected: expected, timeout: 0)
            } == .overlappingPaths, "\(what): refused", line: line)
            check(before.count > 3 && snapshot(whole) == before, "\(what): nothing is removed", line: line)
        }
        let dir = try folder("overlap"), lock = dir.appendingPathComponent("bundles.lock")
        let app = try bundle(dir.appendingPathComponent("A.app"))
        try refused("a bundle in place of itself", destination: app, staged: app, whole: app, lock: lock)
        try bundle(app.appendingPathComponent("Contents/B.app"))
        try refused("staged inside the destination", destination: app, staged: app.appendingPathComponent("Contents/B.app"), whole: app, lock: lock)
        try refused("the destination inside the staged one", destination: app.appendingPathComponent("Contents/C.app"), staged: app, whole: app, lock: lock)
        let link = dir.appendingPathComponent("way")
        try fm.createSymbolicLink(at: link, withDestinationURL: dir)
        try refused("itself by another way", destination: app, staged: link.appendingPathComponent("A.app"), whole: app, lock: lock)
        for way in ["missing/D.app", "missing/sub/D.app", "missing//sub/./deeper/D.app", "Contents/missing/sub/D.app"] {
            for (from, name) in [(app, "the staged one"), (link.appendingPathComponent("A.app"), "it by another way")] {
                try refused("\(way) inside \(name)", destination: URL(fileURLWithPath: from.path + "/" + way), staged: app, whole: app, lock: lock)
            }
        }
        try refused("inside it by another way", destination: app, staged: link.appendingPathComponent("A.app/Contents/B.app"), whole: app, lock: lock)
        check(swapError {
            try AtomicBundleSwap.replace(destination: URL(fileURLWithPath: "/"), withStaged: app, lockURL: lock, executableName: program, expected: try fingerprint(app))
        } == .invalidPath && exists(app), "the root folder is no destination")
    }

    /// While bundles are swapped again and again, another thread that keeps looking always finds a whole one.
    ///
    /// Every old bundle is kept here (its Contents can't be emptied). Removed right after its swap, it can fail a look that had reached it
    /// just before: `lstat` then says ENOENT once or twice under load, though the name was never without a bundle. The swap alone never
    /// does, so no miss is forgiven or tried again.
    static func neverMissing() async throws {
        let dir = try folder("busy"), live = try bundle(dir.appendingPathComponent("Live.app")), lock = dir.appendingPathComponent("bundles.lock")
        let livePath = live.path, stop = dir.appendingPathComponent("stop").path, ready = dir.appendingPathComponent("ready").path
        func keep(_ app: URL) -> Bool { chmod(app.appendingPathComponent("Contents").path, 0o500) == 0 }
        check(keep(live), "the first bundle is kept")
        let watcher = Task.detached { () -> (looks: Int, missing: [Int32: Int]) in
            var looks = 0, missing: [Int32: Int] = [:], st = stat()
            while lstat(stop, &st) != 0 {
                looks += 1
                if lstat(livePath, &st) != 0 { missing[errno, default: 0] += 1 }
                if looks == 1 { _ = FileManager.default.createFile(atPath: ready, contents: nil) }
            }
            return (looks, missing)
        }
        for _ in 0..<1000 where !fm.fileExists(atPath: ready) { try await Task.sleep(nanoseconds: 5_000_000) }
        var swaps = 0
        for i in 0..<100 {
            let staged = try bundle(dir.appendingPathComponent("staged-\(i)"), program: Data("program \(i)".utf8)), next = try fingerprint(staged)
            let kept = keep(staged)
            let outcome = try AtomicBundleSwap.replace(destination: live, withStaged: staged, lockURL: lock, executableName: program, expected: next)
            if kept, outcome == .replaced(leftover: staged), !stale(live, next) { swaps += 1 }
        }
        check(fm.createFile(atPath: stop, contents: nil), "the watcher is told to stop")
        let seen = await watcher.value
        check(swaps == 100, "100 swaps in a row, each the bundle expected, the old one kept")
        let why = seen.missing.sorted { $0.key < $1.key }.map { "\($0.value) with errno \($0.key), \(String(cString: strerror($0.key)))" }
        check(seen.looks > 100 && why.isEmpty,
              "the destination was there at each of \(seen.looks) looks meanwhile (missing at \(seen.missing.values.reduce(0, +)): \(why.joined(separator: "; ")))")
    }
}
