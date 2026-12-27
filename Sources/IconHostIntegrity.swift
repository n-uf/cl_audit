// IconHostIntegrity: whether a profile's Dock icon app still is what cl_audit made, and how a new one takes its place.
//
// - `IconHostIntegrity` fingerprints a bundle: the SHA-256 of its program and of its Info.plist's content (not of the file's bytes, so
//   the order of keys and XML or binary make no difference). Every step from the bundle's folder down is an `openat` on the folder
//   before it that follows no symbolic link. What can't be read that way counts as not installed.
// - `BundleSwapLock` lets one process at a time change bundles. Without the lock nothing is changed.
// - `AtomicBundleSwap` puts a staged bundle in place in one step: there is a whole bundle at the destination at any moment, the old
//   one or the new one.
//
// Foundation, Darwin and CryptoKit only: no views, no network, no shared state.

import CryptoKit
import Darwin
import Foundation

// MARK: - Paths and descriptors

/// A file path split into its folder and its own name, so the last step can be made without following a link there.
private struct BundlePlace {
    let parent: String, leaf: String
    var path: String { parent == "/" ? "/" + leaf : parent + "/" + leaf }

    /// nil: no absolute file path, or one whose last part isn't a plain name ("/", "a/..", "a/.").
    init?(_ url: URL) {
        guard url.isFileURL else { return nil }
        var bytes = Array(url.path.utf8)
        let slash = UInt8(ascii: "/")
        guard bytes.first == slash, !bytes.contains(0) else { return nil }
        while bytes.count > 1, bytes.last == slash { bytes.removeLast() }
        guard let cut = bytes.lastIndex(of: slash) else { return nil }
        let name = String(decoding: bytes[(cut + 1)...], as: UTF8.self)
        guard Self.isComponent(name) else { return nil }
        leaf = name
        // ("way//leaf" and "way/./leaf" are in "way": with a "/" or "/." left at its end, O_NOFOLLOW and lstat would follow a link there)
        var folder = bytes[..<cut]
        while folder.last == slash || folder.suffix(2) == [slash, UInt8(ascii: ".")] { folder.removeLast() }
        parent = folder.isEmpty ? "/" : String(decoding: folder, as: UTF8.self)
    }

    /// One name in a folder. Judged by its bytes: as characters, a "/" with a combining mark after it is no "/".
    static func isComponent(_ name: String) -> Bool {
        let bytes = name.utf8
        return !bytes.isEmpty && bytes.count <= Int(NAME_MAX) && name != "." && name != ".."
            && !bytes.contains(0) && !bytes.contains(UInt8(ascii: "/"))
    }
}

/// Which file it is, whatever its path.
private struct FileIdentity: Equatable {
    let device: dev_t, inode: ino_t
    init(_ st: stat) { device = st.st_dev; inode = st.st_ino }
}

private enum Descriptors {
    static func retrying(_ call: () -> Int32) -> Int32 {
        while true {
            let r = call()
            if r >= 0 || errno != EINTR { return r }
        }
    }

    static func kind(_ st: stat) -> mode_t { st.st_mode & S_IFMT }

    /// What is at `path` itself, a link not followed; nil: nothing is.
    static func look(_ path: String) throws -> stat? {
        var st = stat()
        if lstat(path, &st) == 0 { return st }
        let code = errno
        if code == ENOENT { return nil }
        throw BundleSwapError.ioFailed("lstat", code)
    }
}

// MARK: - Fingerprint

/// Why a bundle has no fingerprint. The texts name the part of the bundle ("Contents/MacOS"), never a whole path. (A type of its own, which
/// names no other: the errors of the swap and the property list's form have it too, without reaching back to who reads the bundle.)
enum IconHostReadError: Error, Equatable, CustomStringConvertible {
    case invalidExecutableName
    case invalidBundlePath
    case missing(String)
    case symlinkRefused(String)
    case notDirectory(String)
    case notRegularFile(String)
    case tooLarge(String, limit: Int)
    case unreadable(String, Int32)
    case malformedPlist(String)

    var description: String {
        switch self {
        case .invalidExecutableName: return "the program's name isn't a plain file name"
        case .invalidBundlePath: return "the bundle's path isn't an absolute file path"
        case .missing(let part): return "\(part) is missing"
        case .symlinkRefused(let part): return "\(part) is a symbolic link"
        case .notDirectory(let part): return "\(part) isn't a folder"
        case .notRegularFile(let part): return "\(part) isn't a regular file"
        case .tooLarge(let part, let limit): return "\(part) is over \(limit) bytes"
        case .unreadable(let part, let code): return "\(part) can't be read: \(String(cString: strerror(code)))"
        case .malformedPlist(let why): return "Info.plist: \(why)"
        }
    }
}

enum IconHostIntegrity {
    /// What a bundle is made of, as lowercase hex SHA-256. (Not `Fingerprint`: that is an export's, ExportCommon.swift.)
    struct BundleFingerprint: Equatable, Codable, Sendable {
        /// Of the program's bytes.
        let executableSHA256: String
        /// Of the Info.plist's content in one fixed form (`plistSHA256(of:)`).
        let plistSHA256: String
    }

    typealias ReadError = IconHostReadError

    static let maxExecutableBytes = 16 * 1024 * 1024
    static let maxPlistBytes = 256 * 1024

    /// Whether `installed` has to be made again: it is missing, can't be read without following a link, is too large, or isn't `expected`.
    static func needsInstall(installed: URL, executableName: String, expected: BundleFingerprint) -> Bool {
        guard let found = try? fingerprint(of: installed, executableName: executableName) else { return true }
        return found != expected
    }

    static func fingerprint(of bundle: URL, executableName: String) throws -> BundleFingerprint {
        let fd = try openBundle(bundle)
        defer { close(fd) }
        return try fingerprint(ofDirectory: fd, executableName: executableName)
    }

    /// The same for a bundle whose folder is open already (it stays the caller's to close).
    fileprivate static func fingerprint(ofDirectory bundle: Int32, executableName: String) throws -> BundleFingerprint {
        guard BundlePlace.isComponent(executableName) else { throw ReadError.invalidExecutableName }
        let contents = try openDirectory("Contents", in: bundle, part: "Contents")
        defer { close(contents) }
        let programs = try openDirectory("MacOS", in: contents, part: "Contents/MacOS")
        defer { close(programs) }

        var program = SHA256()
        try readFile(executableName, in: programs, part: "the program", limit: maxExecutableBytes) { program.update(bufferPointer: $0) }
        var plist: [UInt8] = []
        try readFile("Info.plist", in: contents, part: "Contents/Info.plist", limit: maxPlistBytes) { plist.append(contentsOf: $0) }
        return BundleFingerprint(executableSHA256: hex(program.finalize()), plistSHA256: try plistSHA256(of: plist))
    }

    /// The bundle's own folder. The folders above it may be reached through links (/tmp is one); the bundle itself may not be one.
    fileprivate static func openBundle(_ bundle: URL) throws -> Int32 {
        guard let place = BundlePlace(bundle) else { throw ReadError.invalidBundlePath }
        let parent = Descriptors.retrying { open(place.parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
        guard parent >= 0 else {
            let code = errno
            throw code == ENOENT ? ReadError.missing("the bundle's folder") : ReadError.unreadable("the bundle's folder", code)
        }
        defer { close(parent) }
        return try openDirectory(place.leaf, in: parent, part: "the bundle")
    }

    private static func openDirectory(_ name: String, in dir: Int32, part: String) throws -> Int32 {
        let fd = Descriptors.retrying { openat(dir, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { throw refusal(name, in: dir, part: part, wanted: S_IFDIR, code: errno) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { let code = errno; close(fd); throw ReadError.unreadable(part, code) }
        guard Descriptors.kind(st) == S_IFDIR else { close(fd); throw ReadError.notDirectory(part) }
        return fd
    }

    /// Hands the file's bytes to `take`, a piece at a time. (O_NONBLOCK: opening a pipe put in the file's place mustn't wait for its writer.)
    private static func readFile(_ name: String, in dir: Int32, part: String, limit: Int, take: (UnsafeRawBufferPointer) -> Void) throws {
        let fd = Descriptors.retrying { openat(dir, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        guard fd >= 0 else { throw refusal(name, in: dir, part: part, wanted: S_IFREG, code: errno) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw ReadError.unreadable(part, errno) }
        guard Descriptors.kind(st) == S_IFREG else { throw ReadError.notRegularFile(part) }
        guard st.st_size <= off_t(limit) else { throw ReadError.tooLarge(part, limit: limit) }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024), total = 0
        while true {
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n == 0 { return }
            if n < 0 {
                let code = errno
                if code == EINTR { continue }
                throw ReadError.unreadable(part, code)
            }
            // (counted again: the file may have grown since its size was read)
            total += n
            guard total <= limit else { throw ReadError.tooLarge(part, limit: limit) }
            buffer.withUnsafeBytes { take(UnsafeRawBufferPointer(rebasing: $0[..<n])) }
        }
    }

    /// Names why an `openat` failed. The open has failed already, so this look decides only the words.
    private static func refusal(_ name: String, in dir: Int32, part: String, wanted: mode_t, code: Int32) -> ReadError {
        if code == ENOENT { return .missing(part) }
        var st = stat()
        guard fstatat(dir, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return .unreadable(part, code) }
        let kind = Descriptors.kind(st)
        if kind == S_IFLNK { return .symlinkRefused(part) }
        if kind != wanted { return wanted == S_IFDIR ? .notDirectory(part) : .notRegularFile(part) }
        return .unreadable(part, code)
    }

    fileprivate static func hex(_ digest: SHA256.Digest) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(SHA256.byteCount * 2)
        for byte in digest { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: Info.plist

    /// The SHA-256 of what a property list says. Two files that say the same (keys in another order, XML or binary) have the same one;
    /// another key, value or type of a value (1, 1.0 and true are three) has another.
    static func plistSHA256(of file: [UInt8]) throws -> String {
        let root: Any
        do {
            root = try PropertyListSerialization.propertyList(from: Data(file), options: [], format: nil)
        } catch {
            throw ReadError.malformedPlist("not a property list")
        }
        guard CFGetTypeID(root as AnyObject) == CFDictionaryGetTypeID() else { throw ReadError.malformedPlist("its root isn't a dictionary") }
        var canonical = CanonicalPlist()
        try canonical.add(root as AnyObject, depth: 0)
        var hash = SHA256()
        canonical.bytes.withUnsafeBytes { hash.update(bufferPointer: $0) }
        return hex(hash.finalize())
    }
}

/// A property list in one fixed form: each value is a letter for its type, a length or count (8 bytes, big-endian) and its content, so no
/// two lists share a form. A dictionary's keys are in the order of their UTF-16 units.
private struct CanonicalPlist {
    private(set) var bytes = Array("plist/1\0".utf8)

    static let maxDepth = 64
    /// A small binary list can name one value many times over, each level doubling the last: what it unfolds to is bounded too.
    static let maxBytes = 8 * 1024 * 1024

    mutating func add(_ value: AnyObject, depth: Int) throws {
        guard depth < Self.maxDepth else { throw IconHostReadError.malformedPlist("nested too deep") }
        switch CFGetTypeID(value) {
        case CFDictionaryGetTypeID():
            guard let dict = value as? NSDictionary else { throw unsupported }
            // (not as [String: Any]: Swift takes two spellings of an accented letter for one key, a property list for two)
            var entries: [(key: [unichar], value: AnyObject)] = []
            entries.reserveCapacity(dict.count)
            for (key, value) in dict {
                guard let key = key as? NSString else { throw unsupported }
                entries.append((units(key), value as AnyObject))
            }
            entries.sort { $0.key.lexicographicallyPrecedes($1.key) }
            try head("d", entries.count)
            for entry in entries {
                try string(entry.key)
                try add(entry.value, depth: depth + 1)
            }
        case CFArrayGetTypeID():
            guard let array = value as? NSArray else { throw unsupported }
            try head("a", array.count)
            for item in array { try add(item as AnyObject, depth: depth + 1) }
        case CFStringGetTypeID():
            guard let text = value as? NSString else { throw unsupported }
            try string(units(text))
        case CFBooleanGetTypeID():
            guard let flag = value as? NSNumber else { throw unsupported }
            try head(flag.boolValue ? "t" : "f", 0)
        case CFNumberGetTypeID():
            guard let number = value as? NSNumber else { throw unsupported }
            if CFNumberIsFloatType(number) {
                try head("r", 8)
                word(Self.bits(number.doubleValue))
            } else {
                // (in decimal: a list's integers go from Int64.min to UInt64.max, which no one integer type of 8 bytes holds)
                let digits = Array(number.stringValue.utf8)
                try head("i", digits.count)
                bytes.append(contentsOf: digits)
            }
        case CFDateGetTypeID():
            guard let date = value as? NSDate else { throw unsupported }
            // (Foundation can give a date of -0.0 back as some microseconds below zero: whatever it makes of -0.0 is zero here)
            let time = date.timeIntervalSinceReferenceDate, minusZero = NSDate(timeIntervalSinceReferenceDate: -0.0).timeIntervalSinceReferenceDate
            try head("m", 8)
            word(Self.bits(time == minusZero ? 0 : time))
        case CFDataGetTypeID():
            guard let blob = value as? NSData else { throw unsupported }
            try head("b", blob.length)
            bytes.append(contentsOf: UnsafeRawBufferPointer(start: blob.bytes, count: blob.length))
        default:
            throw unsupported
        }
    }

    private var unsupported: IconHostReadError { .malformedPlist("a value of a type no Info.plist has") }

    /// A number's bits, the same for -0.0 and 0.0 (Foundation writes both as 0.0 in XML, but not in binary) and for every NaN.
    private static func bits(_ value: Double) -> UInt64 { (value.isNaN ? Double.nan : (value + 0.0)).bitPattern }

    /// A text's UTF-16 units as they are: a half of a surrogate pair, which UTF-8 can't hold, stays told from another.
    private func units(_ text: NSString) -> [unichar] {
        var out = [unichar](repeating: 0, count: text.length)
        text.getCharacters(&out, range: NSRange(location: 0, length: out.count))
        return out
    }

    private mutating func string(_ units: [unichar]) throws {
        try head("s", units.count * 2)
        for unit in units { bytes.append(UInt8(unit >> 8)); bytes.append(UInt8(unit & 0xff)) }
    }

    /// `length`: the content's bytes, or how many values follow. Refused before anything is copied when it would go over the bound.
    private mutating func head(_ type: Unicode.Scalar, _ length: Int) throws {
        guard bytes.count + 9 + length <= Self.maxBytes else { throw IconHostReadError.malformedPlist("too large when unfolded") }
        bytes.append(UInt8(ascii: type))
        word(UInt64(length))
    }

    private mutating func word(_ value: UInt64) {
        for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: value >> UInt64(shift))) }
    }
}

// MARK: - Errors

enum BundleSwapError: Error, Equatable, CustomStringConvertible {
    /// Another process held the lock for the whole time given.
    case lockTimeout
    case lockSymlinkRefused
    case lockNotRegularFile
    case lockFailed(Int32)
    case invalidPath
    /// The staged bundle and the destination are one, or one is inside the other.
    case overlappingPaths
    case stagedUnreadable(IconHostReadError)
    /// The staged bundle isn't the one expected.
    case stagedMismatch
    /// `verify` said no.
    case verifyFailed
    /// Something else took the staged bundle's place while it was looked at.
    case stagedReplaced
    case destinationSymlinkRefused
    case destinationNotDirectory
    case renameFailed(Int32)
    case ioFailed(String, Int32)

    var description: String {
        func words(_ code: Int32) -> String { String(cString: strerror(code)) }
        switch self {
        case .lockTimeout: return "another process is changing bundles"
        case .lockSymlinkRefused: return "the bundle lock is a symbolic link"
        case .lockNotRegularFile: return "the bundle lock isn't a regular file"
        case .lockFailed(let code): return "the bundle lock can't be taken: \(words(code))"
        case .invalidPath: return "not an absolute file path"
        case .overlappingPaths: return "the staged bundle and the destination overlap"
        case .stagedUnreadable(let why): return "the staged bundle: \(why)"
        case .stagedMismatch: return "the staged bundle isn't the one expected"
        case .verifyFailed: return "the staged bundle wasn't accepted"
        case .stagedReplaced: return "the staged bundle was replaced while it was checked"
        case .destinationSymlinkRefused: return "the destination is a symbolic link"
        case .destinationNotDirectory: return "the destination isn't a folder"
        case .renameFailed(let code): return "the bundle can't be put in place: \(words(code))"
        case .ioFailed(let call, let code): return "\(call) failed: \(words(code))"
        }
    }
}

// MARK: - Lock

/// The right to change bundles: an exclusive `flock` on a file (`bundles.lock`), one holder at a time in this process or another. There
/// is an object only while the lock is held; whoever can't have it gets an error. Let go by `release()`, or with the object.
final class BundleSwapLock {
    static let defaultTimeout: TimeInterval = 5
    /// However long a caller asks to wait, no longer than this.
    static let longestTimeout: TimeInterval = 60

    private var fd: Int32

    private init(fd: Int32) { self.fd = fd }

    deinit { release() }

    func release() {
        guard fd >= 0 else { return }
        _ = flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    /// Takes the lock at `url`, waiting up to `timeout` seconds. The file is made (0600) when missing, and so is the folder it is in
    /// (0700; not the folders above). A link in the place of either is refused.
    static func acquire(at url: URL, timeout: TimeInterval = defaultTimeout) throws -> BundleSwapLock {
        guard let place = BundlePlace(url) else { throw BundleSwapError.invalidPath }
        // (NaN waits no time at all)
        let deadline = ProcessInfo.processInfo.systemUptime + (timeout > 0 ? min(timeout, longestTimeout) : 0)
        if Darwin.mkdir(place.parent, 0o700) != 0 {
            let code = errno
            guard code == EEXIST || code == EISDIR else { throw BundleSwapError.lockFailed(code) }
        }
        let dir = Descriptors.retrying { open(place.parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard dir >= 0 else {
            let code = errno
            var st = stat()
            if lstat(place.parent, &st) == 0, Descriptors.kind(st) == S_IFLNK { throw BundleSwapError.lockSymlinkRefused }
            throw BundleSwapError.lockFailed(code)
        }
        defer { close(dir) }

        while true {
            let fd = try openFile(place.leaf, in: dir)
            var held = false
            defer { if !held { close(fd) } }
            while flock(fd, LOCK_EX | LOCK_NB) != 0 {
                let code = errno
                if code == EINTR { continue }
                guard code == EWOULDBLOCK else { throw BundleSwapError.lockFailed(code) }
                try pause(until: deadline)
            }
            // The file may have been removed or replaced while this waited: a lock on a file that no longer is the lock keeps nobody out
            var mine = stat(), there = stat()
            guard fstat(fd, &mine) == 0 else { throw BundleSwapError.lockFailed(errno) }
            if fstatat(dir, place.leaf, &there, AT_SYMLINK_NOFOLLOW) == 0, FileIdentity(mine) == FileIdentity(there) {
                held = true
                return BundleSwapLock(fd: fd)
            }
            try pause(until: deadline)
        }
    }

    private static func pause(until deadline: TimeInterval) throws {
        let left = deadline - ProcessInfo.processInfo.systemUptime
        guard left > 0 else { throw BundleSwapError.lockTimeout }
        usleep(useconds_t(min(left, 0.01) * 1_000_000))
    }

    private static func openFile(_ name: String, in dir: Int32) throws -> Int32 {
        var tries = 0
        while true {
            let fd = Descriptors.retrying { openat(dir, name, O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, mode_t(0o600)) }
            guard fd >= 0 else {
                let code = errno
                // (APFS can say either for a moment when several make the file at once)
                if code == ENOENT || code == EEXIST, tries < 8 { tries += 1; usleep(5_000); continue }
                if code == ELOOP { throw BundleSwapError.lockSymlinkRefused }
                if code == EISDIR { throw BundleSwapError.lockNotRegularFile }
                throw BundleSwapError.lockFailed(code)
            }
            var st = stat()
            guard fstat(fd, &st) == 0 else { let code = errno; close(fd); throw BundleSwapError.lockFailed(code) }
            guard Descriptors.kind(st) == S_IFREG else { close(fd); throw BundleSwapError.lockNotRegularFile }
            guard fchmod(fd, 0o600) == 0 else { let code = errno; close(fd); throw BundleSwapError.lockFailed(code) }
            return fd
        }
    }
}

// MARK: - Swap

enum AtomicBundleSwap {
    enum Outcome: Equatable, Sendable {
        /// There was no bundle at the destination.
        case installed
        /// The new bundle took the old one's place. `leftover`: where the old one still is, when it couldn't be removed.
        case replaced(leftover: URL?)
    }

    /// Puts the bundle at `staged` in the place of `destination`, on the same volume, under the lock at `lockURL`.
    ///
    /// Before the destination is touched the staged bundle must have the `expected` fingerprint and pass `verify` (false or an error
    /// refuses it). Then one rename puts it in place, or swaps it with the bundle there, so the destination is never without one.
    ///
    /// `staged` is this call's to use up, so its path must be this call's own: on any error the destination is as it was and the staged
    /// bundle is removed. It is left alone in one case: when it can't be told apart from the destination (`overlappingPaths`).
    @discardableResult
    static func replace(
        destination: URL,
        withStaged staged: URL,
        lockURL: URL,
        executableName: String,
        expected: IconHostIntegrity.BundleFingerprint,
        timeout: TimeInterval = BundleSwapLock.defaultTimeout,
        verify: ((URL) throws -> Bool)? = nil
    ) throws -> Outcome {
        guard let from = BundlePlace(staged), let to = BundlePlace(destination) else { throw BundleSwapError.invalidPath }
        let stagedID = try identityApart(staged: from, destination: to)

        let lock: BundleSwapLock
        do {
            lock = try BundleSwapLock.acquire(at: lockURL, timeout: timeout)
        } catch {
            remove(from, ifStill: stagedID)
            throw error
        }
        defer { lock.release() }

        let old: FileIdentity?
        do {
            try check(staged, at: from, is: stagedID, executableName: executableName, expected: expected, verify: verify)
            old = try rename(from, to: to)
        } catch {
            remove(from, ifStill: stagedID)
            throw error
        }
        // From here on the new bundle is in place, and nothing is an error
        guard let old else { return .installed }
        return .replaced(leftover: remove(from, ifStill: old) ? nil : staged)
    }

    /// Which file the staged bundle is (nil: there is none), once it is sure that removing it takes nothing of the destination's.
    private static func identityApart(staged: BundlePlace, destination: BundlePlace) throws -> FileIdentity? {
        guard let from = try Descriptors.look(staged.path) else { return nil }
        let fromID = FileIdentity(from)
        if let to = try Descriptors.look(destination.path) {
            let toID = FileIdentity(to)
            guard fromID != toID, try !isInside(staged.parent, toID) else { throw BundleSwapError.overlappingPaths }
        }
        guard try !isInside(destination.parent, fromID) else { throw BundleSwapError.overlappingPaths }
        return fromID
    }

    /// Whether `folder` is the folder `id` or anywhere inside it: by the files themselves, whatever the path's case or links. A folder that
    /// isn't there is where the nearest one above it is.
    private static func isInside(_ folder: String, _ id: FileIdentity) throws -> Bool {
        var path = folder
        while true {
            if let real = realpath(path, nil) {
                path = String(cString: real)
                free(real)
                break
            }
            let code = errno
            guard code == ENOENT, path != "/" else { throw BundleSwapError.ioFailed("realpath", code) }
            path = (path as NSString).deletingLastPathComponent
        }
        while true {
            if let st = try Descriptors.look(path), FileIdentity(st) == id { return true }
            if path == "/" { return false }
            path = (path as NSString).deletingLastPathComponent
        }
    }

    private static func check(
        _ staged: URL, at place: BundlePlace, is id: FileIdentity?, executableName: String,
        expected: IconHostIntegrity.BundleFingerprint, verify: ((URL) throws -> Bool)?
    ) throws {
        do {
            let fd = try IconHostIntegrity.openBundle(staged)
            defer { close(fd) }
            // Still the bundle seen before the wait for the lock: `verify` is never given another one
            var read = stat()
            guard fstat(fd, &read) == 0 else { throw BundleSwapError.ioFailed("fstat", errno) }
            guard FileIdentity(read) == id else { throw BundleSwapError.stagedReplaced }
            func matches() throws -> Bool {
                try IconHostIntegrity.fingerprint(ofDirectory: fd, executableName: executableName) == expected
            }
            guard try matches() else { throw BundleSwapError.stagedMismatch }
            if let verify {
                guard try verify(staged) else { throw BundleSwapError.verifyFailed }
                // (what `verify` ran may have changed the bundle, a new signature say)
                guard try matches() else { throw BundleSwapError.stagedMismatch }
            }
            // What was read is what is about to be renamed
            guard let now = try Descriptors.look(place.path), FileIdentity(now) == id else { throw BundleSwapError.stagedReplaced }
        } catch let error as IconHostIntegrity.ReadError {
            throw BundleSwapError.stagedUnreadable(error)
        }
    }

    /// The one step that changes the destination. Which bundle was there before, and is at `staged` now; nil: none was.
    private static func rename(_ staged: BundlePlace, to destination: BundlePlace) throws -> FileIdentity? {
        guard let there = try Descriptors.look(destination.path) else {
            // (RENAME_EXCL: never over something that appeared since the look)
            guard renamex_np(staged.path, destination.path, UInt32(RENAME_EXCL)) == 0 else { throw BundleSwapError.renameFailed(errno) }
            return nil
        }
        switch Descriptors.kind(there) {
        case S_IFDIR: break
        case S_IFLNK: throw BundleSwapError.destinationSymlinkRefused
        default: throw BundleSwapError.destinationNotDirectory
        }
        guard renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0 else { throw BundleSwapError.renameFailed(errno) }
        return FileIdentity(there)
    }

    /// Removes what is at `place`, but only the file it is meant to be (a link itself, never what it leads to). Whether it is gone.
    @discardableResult
    private static func remove(_ place: BundlePlace, ifStill id: FileIdentity?) -> Bool {
        guard let id, let st = try? Descriptors.look(place.path), FileIdentity(st) == id else { return false }
        return (try? FileManager.default.removeItem(atPath: place.path)) != nil
    }
}
