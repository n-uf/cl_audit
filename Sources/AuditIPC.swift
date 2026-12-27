// AuditIPC: how the agent, the app and the Dock tiles find and talk to each other on this Mac, with nothing left running for it.
//
// - `AuditAgentLease`: "is the agent alive?" answered by an advisory lock the agent holds for as long as it runs. No heartbeat:
//   nothing is written after the lock is taken, and the kernel drops the lock with the process, however it ends.
//   `isHeld(at:)` opens no socket and writes nothing, so a Dock tile may ask it inside the Dock's own process.
// - `AuditIPCServer` / `AuditIPCClient`: one command per connection over a UNIX domain socket, answered by an ACK.
//
// Invariants:
// - Same user only: the socket is `0600` in a `0700` folder, and both ends compare the peer's effective uid before a byte is
//   read or written. Whatever can't be verified is refused.
// - No symbolic link is followed at the folder, the socket or the lease file.
// - A line on the wire is one JSON object and its newline, 4 KiB at most; every wait has a deadline.
// - Delivery is at least once, not exactly once: a client that timed out falls back, and the handler may still finish. A command
//   therefore says what to show, never "toggle" or "add one".
// - Foundation + Darwin only, no view types.

import Darwin
import Foundation

// MARK: - Limits

/// The two lengths a message or a socket's path is held to: the calls that check them and the errors that name them read them here.
private enum AuditIPCLimits {
    /// `sun_path` holds the path and its NUL.
    static let pathBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1
    /// A line's length with its newline.
    static let lineBytes = 4096
}

// MARK: - Errors

enum AuditIPCError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Not an absolute, plain path (empty, relative, `.` or `..` in it, or a NUL byte).
    case invalidPath
    /// The path's UTF-8 length doesn't fit `sockaddr_un.sun_path`.
    case pathTooLong(Int)
    case symlinkRefused(String)
    /// The folder, the socket or the lease file belongs to another user.
    case notOwned(String)
    /// Others may write in the folder.
    case insecureDirectory(String)
    /// Something that isn't what belongs there (a plain file at the socket's path, say): it is never removed.
    case unexpectedFileType(String)
    /// Another process (or another lease in this one) holds the lease.
    case leaseHeld
    /// Another server answers at this path.
    case alreadyRunning
    /// Another server is starting or stopping at this path and didn't finish in time.
    case startupContended
    case payloadTooLarge(Int)
    case unsupportedSchema(Int)
    case system(String, Int32)

    var description: String {
        switch self {
        case .invalidPath: return "not an absolute plain path"
        case .pathTooLong(let bytes): return "socket path is too long (\(bytes) bytes, \(AuditIPCLimits.pathBytes) at most)"
        case .symlinkRefused(let what): return "\(what) is a symbolic link"
        case .notOwned(let what): return "\(what) belongs to another user"
        case .insecureDirectory(let what): return "\(what) can be written by others"
        case .unexpectedFileType(let what): return "\(what) is of an unexpected type"
        case .leaseHeld: return "the lease is held"
        case .alreadyRunning: return "another server answers here"
        case .startupContended: return "another server is starting or stopping here"
        case .payloadTooLarge(let bytes): return "payload is too large (\(bytes) bytes, \(AuditIPCLimits.lineBytes) at most)"
        case .unsupportedSchema(let version): return "unsupported schemaVersion \(version)"
        case .system(let call, let code): return "\(call) failed: \(String(cString: strerror(code)))"
        }
    }
}

// MARK: - Folders and paths

/// What a file is, whatever its name says now.
struct AuditIPCFileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t

    init(_ st: stat) {
        device = st.st_dev
        inode = st.st_ino
    }
}

/// An open folder of this user's, reached without following a link at its last component. Closed with the object.
final class AuditIPCDirectory: Sendable {
    enum Access: Sendable {
        /// Must exist; nothing is changed.
        case existing
        /// Created `0700`, with any missing parents, when it isn't there; an existing one keeps its mode.
        case create
        /// As `create`, and an existing one is brought to `0700`: for a folder that is the socket's alone.
        case createPrivate
    }

    let fd: Int32
    let path: String

    init(path: String, access: Access) throws {
        if access != .existing { try Self.make(path) }
        let opened = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard opened >= 0 else {
            let code = errno
            var st = stat()
            if lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFLNK { throw AuditIPCError.symlinkRefused("folder") }
            throw AuditIPCError.system("open folder", code)
        }
        do {
            var st = stat()
            guard fstat(opened, &st) == 0 else { throw AuditIPCError.system("fstat folder", errno) }
            guard st.st_uid == geteuid() else { throw AuditIPCError.notOwned("folder") }
            if access == .createPrivate, st.st_mode & 0o777 != 0o700 {
                guard fchmod(opened, 0o700) == 0 else { throw AuditIPCError.system("fchmod folder", errno) }
            } else if st.st_mode & 0o022 != 0 {
                throw AuditIPCError.insecureDirectory("folder")
            }
        } catch {
            _ = Darwin.close(opened)
            throw error
        }
        fd = opened
        self.path = path
    }

    deinit { _ = Darwin.close(fd) }

    /// The entry itself, never what a link points to; nil when there is none.
    func entry(_ name: String) throws -> stat? {
        var st = stat()
        if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 { return st }
        let code = errno
        if code == ENOENT { return nil }
        throw AuditIPCError.system("fstatat", code)
    }

    /// Runs `body` while no other server starts or stops in this folder. The lock is on the folder itself: no lock file.
    func exclusively<T>(wait seconds: TimeInterval, _ body: () throws -> T) throws -> T {
        let deadline = AuditIPCDeadline(after: seconds)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            guard code == EWOULDBLOCK || code == EINTR else { throw AuditIPCError.system("flock folder", code) }
            guard !deadline.expired else { throw AuditIPCError.startupContended }
            usleep(5_000)
        }
        defer { _ = flock(fd, LOCK_UN) }
        return try body()
    }

    private static func make(_ path: String) throws {
        if Darwin.mkdir(path, 0o700) == 0 { return }
        let code = errno
        if code == EEXIST || path == "/" { return }
        guard code == ENOENT else { throw AuditIPCError.system("mkdir", code) }
        try make(try AuditIPCPath(path).directory)
        guard Darwin.mkdir(path, 0o700) == 0 || errno == EEXIST else { throw AuditIPCError.system("mkdir", errno) }
    }
}

/// An absolute path split into its folder and its last name. `.`, `..` and a trailing slash are refused: each of them would make
/// `O_NOFOLLOW` look at something other than the last component.
struct AuditIPCPath: Equatable, Sendable {
    let directory: String
    let name: String
    var full: String { directory == "/" ? "/" + name : directory + "/" + name }

    init(_ path: String) throws {
        guard path.hasPrefix("/"), !path.hasSuffix("/"), !path.utf8.contains(0) else { throw AuditIPCError.invalidPath }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let last = parts.last, !parts.contains("."), !parts.contains("..") else { throw AuditIPCError.invalidPath }
        name = last
        directory = "/" + parts.dropLast().joined(separator: "/")
    }

    /// `n-uf-au/audit-ipc.sock` in this user's own temporary folder (`_CS_DARWIN_USER_TEMP_DIR`, whatever `TMPDIR` says).
    static func defaultSocket() -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let length = buffer.withUnsafeMutableBytes { raw in
            confstr(_CS_DARWIN_USER_TEMP_DIR, raw.baseAddress?.assumingMemoryBound(to: CChar.self), raw.count)
        }
        guard length > 1, length <= buffer.count else { return nil }
        var folder = String(decoding: buffer[..<(length - 1)], as: UTF8.self)
        while folder.hasSuffix("/") { folder.removeLast() }
        return folder.isEmpty ? nil : folder + "/n-uf-au/audit-ipc.sock"
    }
}

// MARK: - Liveness

/// The agent's sign of life: an exclusive `flock` on a file, held from `acquire(at:)` until `release()`, the object's end or the
/// process's end. The file stays where it is afterwards, empty: removing it could leave two agents each holding "the" lease.
///
/// Unchecked: `fd` is only touched on `queue`, and in `deinit`, when no one else can.
final class AuditAgentLease: @unchecked Sendable {
    private let queue = DispatchQueue(label: "audit-ipc.lease")
    private var fd: Int32

    private init(fd: Int32) { self.fd = fd }

    deinit { Self.letGo(fd) }

    var isActive: Bool { queue.sync { fd >= 0 } }

    /// Takes the lease or throws, `leaseHeld` when an agent has it. Never waits for that agent; the few milliseconds of retry are
    /// for a tile that is looking at this very moment.
    static func acquire(at url: URL) throws -> AuditAgentLease {
        guard url.isFileURL else { throw AuditIPCError.invalidPath }
        let path = try AuditIPCPath(url.path)
        let folder = try AuditIPCDirectory(path: path.directory, access: .create)
        var attempt = 0
        while true {
            attempt += 1
            let fd = openat(folder.fd, path.name, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            guard fd >= 0 else {
                let code = errno
                if code == ELOOP { throw AuditIPCError.symlinkRefused("lease file") }
                // APFS can answer ENOENT or EEXIST for a moment when several threads create the same file.
                if [EINTR, ENOENT, EEXIST].contains(code), attempt < 8 { usleep(2_000); continue }
                throw AuditIPCError.system("open lease", code)
            }
            do {
                var st = stat()
                guard fstat(fd, &st) == 0 else { throw AuditIPCError.system("fstat lease", errno) }
                guard st.st_mode & S_IFMT == S_IFREG else { throw AuditIPCError.unexpectedFileType("lease file") }
                guard st.st_uid == geteuid() else { throw AuditIPCError.notOwned("lease file") }
                if st.st_mode & 0o777 != 0o600, fchmod(fd, 0o600) != 0 { throw AuditIPCError.system("fchmod lease", errno) }
                guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                    let code = errno
                    throw code == EWOULDBLOCK ? AuditIPCError.leaseHeld : AuditIPCError.system("flock lease", code)
                }
                // A lock on a file that has lost its name is seen by nobody.
                guard let now = try folder.entry(path.name), AuditIPCFileIdentity(now) == AuditIPCFileIdentity(st) else {
                    throw AuditIPCError.system("lease file replaced", ESTALE)
                }
                return AuditAgentLease(fd: fd)
            } catch {
                _ = Darwin.close(fd)
                let passing = error as? AuditIPCError == .leaseHeld || error as? AuditIPCError == .system("lease file replaced", ESTALE)
                guard passing, attempt < 8 else { throw error }
                usleep(2_000)
            }
        }
    }

    /// Whether a live process holds the lease. No waiting, no writing, no socket; false for anything that isn't a lease file of this
    /// user's.
    ///
    /// The probe is the shared lock, not the exclusive one: an agent's exclusive lock refuses both, but two tiles that ask at the
    /// same moment with exclusive probes would refuse each other, and each would report a dead agent as alive.
    static func isHeld(at url: URL) -> Bool {
        guard url.isFileURL, let path = try? AuditIPCPath(url.path),
              let folder = try? AuditIPCDirectory(path: path.directory, access: .existing) else { return false }
        let fd = openat(folder.fd, path.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { _ = Darwin.close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == geteuid() else { return false }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 {
            _ = flock(fd, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    /// Gives the lease back; a second call does nothing.
    func release() {
        queue.sync {
            Self.letGo(fd)
            fd = -1
        }
    }

    private static func letGo(_ fd: Int32) {
        guard fd >= 0 else { return }
        _ = flock(fd, LOCK_UN)
        _ = Darwin.close(fd)
    }
}

// MARK: - Messages

enum AuditIPCWire {
    static let schemaVersion = 1
    /// A line's length with its newline.
    static let maxLineBytes = AuditIPCLimits.lineBytes
    /// One text field's UTF-8 length.
    static let maxFieldBytes = 512

    static func line<T: Encodable>(_ value: T) throws -> [UInt8] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var bytes = [UInt8](try encoder.encode(value))
        bytes.append(0x0A)
        guard bytes.count <= maxLineBytes else { throw AuditIPCError.payloadTooLarge(bytes.count) }
        return bytes
    }

    static func decode<T: Decodable>(_ type: T.Type, from line: [UInt8]) throws -> T {
        try JSONDecoder().decode(type, from: Data(line))
    }

    /// An id, a section or an action: some text, of a bounded length, with no control characters.
    static func isPlain(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= maxFieldBytes
            && !text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}

/// What one process of the app may ask another to show.
enum AuditIPCCommand: Codable, Equatable, Sendable {
    /// A click on a profile's Dock icon.
    case dockIcon(profileID: String)
    /// A choice in a Dock tile's menu.
    case dockTileMenu(profileID: String, action: String)
    /// Settings, at a profile and a section when they are given.
    case openSettings(profileID: String?, section: String?)
    case openDashboard
    case openSwitch(key: String)
    case ping

    private enum Name: String, Codable {
        case dockIcon, dockTileMenu, openSettings, openDashboard, openSwitch, ping
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, command, profileID, action, section, key
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .schemaVersion)
        guard version == AuditIPCWire.schemaVersion else { throw AuditIPCError.unsupportedSchema(version) }

        func optional(_ key: CodingKeys) throws -> String? {
            guard let text = try c.decodeIfPresent(String.self, forKey: key) else { return nil }
            guard AuditIPCWire.isPlain(text) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "empty, too long or not plain text")
            }
            return text
        }
        func required(_ key: CodingKeys) throws -> String {
            guard let text = try optional(key) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "missing")
            }
            return text
        }

        switch try c.decode(Name.self, forKey: .command) {
        case .dockIcon: self = .dockIcon(profileID: try required(.profileID))
        case .dockTileMenu: self = .dockTileMenu(profileID: try required(.profileID), action: try required(.action))
        case .openSettings: self = .openSettings(profileID: try optional(.profileID), section: try optional(.section))
        case .openDashboard: self = .openDashboard
        case .openSwitch: self = .openSwitch(key: try required(.key))
        case .ping: self = .ping
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(AuditIPCWire.schemaVersion, forKey: .schemaVersion)

        func put(_ text: String?, _ key: CodingKeys) throws {
            guard let text else { return }
            guard AuditIPCWire.isPlain(text) else {
                throw EncodingError.invalidValue(text, .init(codingPath: c.codingPath + [key], debugDescription: "empty, too long or not plain text"))
            }
            try c.encode(text, forKey: key)
        }

        switch self {
        case .dockIcon(let profileID):
            try c.encode(Name.dockIcon, forKey: .command)
            try put(profileID, .profileID)
        case .dockTileMenu(let profileID, let action):
            try c.encode(Name.dockTileMenu, forKey: .command)
            try put(profileID, .profileID)
            try put(action, .action)
        case .openSettings(let profileID, let section):
            try c.encode(Name.openSettings, forKey: .command)
            try put(profileID, .profileID)
            try put(section, .section)
        case .openDashboard:
            try c.encode(Name.openDashboard, forKey: .command)
        case .openSwitch(let key):
            try c.encode(Name.openSwitch, forKey: .command)
            try put(key, .key)
        case .ping:
            try c.encode(Name.ping, forKey: .command)
        }
    }
}

/// The ACK. `ok` false: the command arrived and was refused, for `reason`.
struct AuditIPCReply: Codable, Equatable, Sendable {
    let ok: Bool
    let reason: String?

    init(ok: Bool, reason: String? = nil) {
        self.ok = ok
        self.reason = reason
    }
}

// MARK: - Sockets

/// A point on the monotonic clock: a changed wall clock moves no deadline.
struct AuditIPCDeadline: Sendable {
    private let end: UInt64

    init(after seconds: TimeInterval) {
        let bounded = seconds.isFinite ? min(max(seconds, 0), 60) : 0
        end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + UInt64(bounded * 1_000_000_000)
    }

    var remainingMilliseconds: Int32 {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return now >= end ? 0 : Int32((end - now + 999_999) / 1_000_000)
    }

    var expired: Bool { remainingMilliseconds == 0 }
}

/// The few socket calls both ends share. Descriptors are non-blocking; every wait is a `poll` with what is left of a deadline.
enum AuditIPCSocket {
    /// `sun_path` holds the path and its NUL.
    static let maxPathBytes = AuditIPCLimits.pathBytes

    enum Line: Equatable, Sendable {
        case line([UInt8])
        /// The peer closed without sending anything.
        case closed
        /// The peer closed before the newline, or sent something after it.
        case malformed
        case tooLarge
        case timedOut
        case failed(Int32)
    }

    enum Wait: Equatable, Sendable { case ready, timedOut, failed(Int32) }

    static func open() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AuditIPCError.system("socket", errno) }
        do { try configure(fd) } catch {
            _ = Darwin.close(fd)
            throw error
        }
        return fd
    }

    /// Non-blocking, closed on exec, and an error instead of a SIGPIPE when the peer is gone.
    static func configure(_ fd: Int32) throws {
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw AuditIPCError.system("fcntl", errno) }
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw AuditIPCError.system("fcntl", errno) }
        var on: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw AuditIPCError.system("setsockopt", errno)
        }
    }

    static func checkLength(_ path: String) throws {
        let bytes = path.utf8.count
        guard bytes <= maxPathBytes else { throw AuditIPCError.pathTooLong(bytes) }
    }

    /// Calls `body` with the path's address; `path` has passed `checkLength`.
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        try checkLength(path)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// 0, or the errno the connection failed with (`ETIMEDOUT` past the deadline).
    static func connect(_ fd: Int32, to path: String, deadline: AuditIPCDeadline) throws -> Int32 {
        let code = try withAddress(path) { Darwin.connect(fd, $0, $1) == 0 ? 0 : errno }
        guard code == EINPROGRESS || code == EINTR else { return code }
        switch wait(fd, for: Int16(POLLOUT), deadline: deadline) {
        case .timedOut: return ETIMEDOUT
        case .failed(let code): return code
        case .ready:
            var pending: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            return getsockopt(fd, SOL_SOCKET, SO_ERROR, &pending, &size) == 0 ? pending : errno
        }
    }

    /// Whether the peer is this user. `extra` can only refuse more, never admit another user.
    static func peerIsTrusted(_ fd: Int32, extra: (uid_t) -> Bool) -> Bool {
        var euid = uid_t.max
        var egid = gid_t.max
        guard getpeereid(fd, &euid, &egid) == 0, euid == geteuid() else { return false }
        return extra(euid)
    }

    static func wait(_ fd: Int32, for events: Int16, deadline: AuditIPCDeadline) -> Wait {
        while true {
            let left = deadline.remainingMilliseconds
            guard left > 0 else { return .timedOut }
            var item = pollfd(fd: fd, events: events, revents: 0)
            let count = Darwin.poll(&item, 1, left)
            if count > 0 { return item.revents & Int16(POLLNVAL) != 0 ? .failed(EBADF) : .ready }
            if count < 0, errno != EINTR, errno != EAGAIN { return .failed(errno) }
        }
    }

    static func readLine(_ fd: Int32, deadline: AuditIPCDeadline) -> Line {
        var line: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: AuditIPCWire.maxLineBytes)
        while line.count < AuditIPCWire.maxLineBytes {
            switch wait(fd, for: Int16(POLLIN), deadline: deadline) {
            case .timedOut: return .timedOut
            case .failed(let code): return .failed(code)
            case .ready: break
            }
            let count = Darwin.read(fd, &chunk, AuditIPCWire.maxLineBytes - line.count)
            if count < 0 {
                let code = errno
                if code == EINTR || code == EAGAIN { continue }
                return .failed(code)
            }
            if count == 0 { return line.isEmpty ? .closed : .malformed }
            if let newline = chunk[..<count].firstIndex(of: 0x0A) {
                guard newline == count - 1 else { return .malformed }
                line.append(contentsOf: chunk[..<newline])
                return .line(line)
            }
            line.append(contentsOf: chunk[..<count])
        }
        return .tooLarge
    }

    /// nil when all of it was written, else the errno (`ETIMEDOUT` past the deadline).
    static func write(_ bytes: [UInt8], to fd: Int32, deadline: AuditIPCDeadline) -> Int32? {
        var sent = 0
        while sent < bytes.count {
            switch wait(fd, for: Int16(POLLOUT), deadline: deadline) {
            case .timedOut: return ETIMEDOUT
            case .failed(let code): return code
            case .ready: break
            }
            let count = bytes[sent...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count < 0 {
                let code = errno
                if code == EINTR || code == EAGAIN { continue }
                return code
            }
            sent += count
        }
        return nil
    }
}

// MARK: - Server

/// Answers one command per connection at a socket only this user can reach. Idle, it costs nothing: the kernel wakes it for a
/// connection and there is no timer.
///
/// Unchecked: `listening` and `inFlight` are only touched on `queue`, and in `deinit`, when no one else can.
final class AuditIPCServer: @unchecked Sendable {
    /// Runs off the main thread, several at a time; await the main actor for anything that shows a window. A plain closure fits too,
    /// if it doesn't block. The client waits 150 ms by default, so answer first and do slow work after. One that never returns
    /// keeps its place among `maxInFlight`.
    typealias Handler = @Sendable (AuditIPCCommand) async -> AuditIPCReply

    /// The most a client may take to send its command, and the most the answer may take to leave.
    static let maxIOTimeout: TimeInterval = 0.15
    /// Connections served at once; one more is closed without an answer, and its client falls back.
    static let maxInFlight = 32

    private struct Listening {
        let source: DispatchSourceRead
        let folder: AuditIPCDirectory
        let name: String
        let identity: AuditIPCFileIdentity
        /// Empty once this listener's descriptor is closed. Its own, not the server's: whoever waits for this listener must not
        /// wait for one that `start()` has opened since.
        let closed: DispatchGroup

        var ownsPath: Bool {
            guard let entry = try? folder.entry(name) else { return false }
            return entry.st_mode & S_IFMT == S_IFSOCK && AuditIPCFileIdentity(entry) == identity
        }
    }

    /// nil only when the system names no temporary folder; `start()` then throws.
    let socketPath: String?
    private let ioTimeout: TimeInterval
    private let peerPolicy: @Sendable (uid_t) -> Bool
    private let handler: Handler
    private let queue = DispatchQueue(label: "audit-ipc.server", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "audit-ipc.server.io", qos: .userInitiated, attributes: .concurrent)
    private var listening: Listening?
    private var inFlight = 0

    /// - Parameters:
    ///   - socketPath: nil for the default place. The socket's folder is made `0700`, so it must be the socket's alone.
    ///   - peerPolicy: a further condition on a peer that already passed the same-user check.
    init(socketPath: String? = nil, ioTimeout: TimeInterval = AuditIPCServer.maxIOTimeout,
         peerPolicy: @escaping @Sendable (uid_t) -> Bool = { _ in true }, handler: @escaping Handler) {
        self.socketPath = socketPath ?? AuditIPCPath.defaultSocket()
        self.ioTimeout = ioTimeout.isFinite ? min(max(ioTimeout, 0), Self.maxIOTimeout) : Self.maxIOTimeout
        self.peerPolicy = peerPolicy
        self.handler = handler
    }

    deinit { if let listening { Self.close(listening) } }

    /// Whether it listens and its socket is still the one at the path (macOS clears old files out of the temporary folder).
    var isReachable: Bool { queue.sync { listening?.ownsPath ?? false } }

    /// Starts listening. Already reachable: does nothing; listening at a path that was taken away: binds it again.
    func start() throws {
        guard let socketPath else { throw AuditIPCError.invalidPath }
        let path = try AuditIPCPath(socketPath)
        try AuditIPCSocket.checkLength(path.full)
        var replaced: Listening?
        // Outside `queue`, where the cancel handler runs; also when binding again fails.
        defer { replaced?.closed.wait() }
        try queue.sync {
            if let current = listening {
                if current.ownsPath { return }
                listening = nil
                Self.close(current)
                replaced = current
            }
            let folder = try AuditIPCDirectory(path: path.directory, access: .createPrivate)
            listening = try folder.exclusively(wait: 0.5) { try listen(at: path, in: folder) }
        }
    }

    /// Stops listening and removes its own socket, not one that has replaced it. Commands already being handled finish; none
    /// starts after this returns, unless `start()` is called again. The listener it stopped is closed by then.
    func stop() {
        let stopped: Listening? = queue.sync {
            guard let current = listening else { return nil }
            listening = nil
            Self.close(current)
            return current
        }
        // Outside `queue`, where the cancel handler runs.
        stopped?.closed.wait()
    }

    private static func close(_ listening: Listening) {
        // Without the folder's lock the socket stays: a dead one is cleared by the next server that starts.
        try? listening.folder.exclusively(wait: 0.25) {
            if listening.ownsPath { _ = unlinkat(listening.folder.fd, listening.name, 0) }
        }
        listening.source.cancel()
    }

    // MARK: Binding (on `queue`, with the folder's lock)

    private func listen(at path: AuditIPCPath, in folder: AuditIPCDirectory) throws -> Listening {
        try Self.clearStale(path, in: folder)
        let fd = try AuditIPCSocket.open()
        var bound: AuditIPCFileIdentity?
        do {
            let code = try AuditIPCSocket.withAddress(path.full) { Darwin.bind(fd, $0, $1) == 0 ? 0 : errno }
            guard code == 0 else { throw AuditIPCError.system("bind", code) }
            // The bind went by path: what it made must be in the folder that was checked.
            guard let made = try folder.entry(path.name), made.st_mode & S_IFMT == S_IFSOCK, made.st_uid == geteuid() else {
                throw AuditIPCError.unexpectedFileType("socket")
            }
            bound = AuditIPCFileIdentity(made)
            // Nobody can connect before `listen`, so nobody meets the mode the umask left.
            guard fchmodat(folder.fd, path.name, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else { throw AuditIPCError.system("fchmodat", errno) }
            guard let entry = try folder.entry(path.name), AuditIPCFileIdentity(entry) == bound, entry.st_mode & 0o777 == 0o600 else {
                throw AuditIPCError.unexpectedFileType("socket")
            }
            guard Darwin.listen(fd, 64) == 0 else { throw AuditIPCError.system("listen", errno) }
            let closed = DispatchGroup()
            return Listening(source: watch(fd, closed: closed), folder: folder, name: path.name,
                             identity: AuditIPCFileIdentity(entry), closed: closed)
        } catch {
            if let bound, let entry = try? folder.entry(path.name), AuditIPCFileIdentity(entry) == bound {
                _ = unlinkat(folder.fd, path.name, 0)
            }
            _ = Darwin.close(fd)
            throw error
        }
    }

    /// Removes a socket nobody listens at. Anything else at the path is left alone and refused.
    private static func clearStale(_ path: AuditIPCPath, in folder: AuditIPCDirectory) throws {
        guard let entry = try folder.entry(path.name) else { return }
        switch entry.st_mode & S_IFMT {
        case S_IFSOCK: break
        case S_IFLNK: throw AuditIPCError.symlinkRefused("socket")
        default: throw AuditIPCError.unexpectedFileType("socket")
        }
        guard entry.st_uid == geteuid() else { throw AuditIPCError.notOwned("socket") }
        // A live server with a full backlog refuses too, for a moment: only a steady refusal is a dead one.
        for attempt in 0..<3 {
            if attempt > 0 { usleep(10_000) }
            let fd = try AuditIPCSocket.open()
            defer { _ = Darwin.close(fd) }
            let code = try AuditIPCSocket.connect(fd, to: path.full, deadline: AuditIPCDeadline(after: 0.1))
            if code == ENOENT { return }
            guard code == ECONNREFUSED else { throw AuditIPCError.alreadyRunning }
        }
        guard let now = try folder.entry(path.name) else { return }
        guard AuditIPCFileIdentity(now) == AuditIPCFileIdentity(entry) else { throw AuditIPCError.alreadyRunning }
        guard unlinkat(folder.fd, path.name, 0) == 0 || errno == ENOENT else { throw AuditIPCError.system("unlinkat", errno) }
    }

    private func watch(_ fd: Int32, closed: DispatchGroup) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll(fd) }
        closed.enter()
        source.setCancelHandler {
            _ = Darwin.close(fd)
            closed.leave()
        }
        source.activate()
        return source
    }

    // MARK: Connections

    /// On `queue`.
    private func acceptAll(_ listener: Int32) {
        while listening != nil {
            let client = accept(listener, nil, nil)
            guard client >= 0 else {
                let code = errno
                if code == EINTR || code == ECONNABORTED { continue }
                // Out of descriptors, say: the connection stays pending and wakes this again at once, so don't spin on it.
                if code != EAGAIN { usleep(10_000) }
                return
            }
            guard inFlight < Self.maxInFlight else {
                _ = Darwin.close(client)
                continue
            }
            inFlight += 1
            ioQueue.async { self.serve(client) }
        }
    }

    /// On `ioQueue`: the peer first, then at most one line.
    private func serve(_ client: Int32) {
        guard (try? AuditIPCSocket.configure(client)) != nil, AuditIPCSocket.peerIsTrusted(client, extra: peerPolicy) else {
            return finish(client)
        }
        let command: AuditIPCCommand
        switch AuditIPCSocket.readLine(client, deadline: AuditIPCDeadline(after: ioTimeout)) {
        case .line(let line):
            do { command = try AuditIPCWire.decode(AuditIPCCommand.self, from: line) } catch {
                if case .unsupportedSchema? = error as? AuditIPCError {
                    return answer(client, AuditIPCReply(ok: false, reason: "unsupported schema"))
                }
                return answer(client, AuditIPCReply(ok: false, reason: "malformed command"))
            }
        case .tooLarge: return answer(client, AuditIPCReply(ok: false, reason: "payload too large"))
        case .malformed: return answer(client, AuditIPCReply(ok: false, reason: "malformed command"))
        case .closed, .timedOut, .failed: return finish(client)
        }
        guard queue.sync(execute: { listening != nil }) else { return finish(client) }
        Task(priority: .userInitiated) {
            let reply = await self.handler(command)
            // Writing may block in `poll`, which Swift's few cooperative threads must not do.
            self.ioQueue.async { self.answer(client, reply) }
        }
    }

    /// On `ioQueue`. The answer fits the socket's own buffer, so this doesn't wait for the client to read it.
    private func answer(_ client: Int32, _ reply: AuditIPCReply) {
        if let line = (try? AuditIPCWire.line(reply)) ?? (try? AuditIPCWire.line(AuditIPCReply(ok: reply.ok, reason: "reason too long"))) {
            _ = AuditIPCSocket.write(line, to: client, deadline: AuditIPCDeadline(after: ioTimeout))
        }
        finish(client)
    }

    private func finish(_ client: Int32) {
        _ = Darwin.close(client)
        queue.async { self.inFlight -= 1 }
    }
}

// MARK: - Client

/// Sends one command and waits for its ACK, for `timeout` in all. Whatever goes wrong, the caller gets a reason to fall back on
/// another way (opening the app, say), never a hang. Changes nothing on the disk.
struct AuditIPCClient: Sendable {
    enum FallbackReason: Equatable, Sendable {
        /// Nothing at the path: no server has run, or it stopped cleanly.
        case noSocket
        /// A socket nobody listens at: the server was killed.
        case refused
        case timedOut
        /// The other end is another user's, or can't be verified.
        case peerMismatch
        /// Anything else, a link at the socket's place and a command that can't be sent included.
        case ioError
        /// An answer that is no ACK.
        case badReply
    }

    enum SendOutcome: Equatable, Sendable {
        case acked(AuditIPCReply)
        case fallbackNeeded(FallbackReason)
    }

    static let defaultTimeout: TimeInterval = 0.15

    let socketPath: String?
    let timeout: TimeInterval
    private let peerPolicy: @Sendable (uid_t) -> Bool

    /// - Parameters:
    ///   - socketPath: nil for the default place.
    ///   - peerPolicy: a further condition on a peer that already passed the same-user check.
    init(socketPath: String? = nil, timeout: TimeInterval = AuditIPCClient.defaultTimeout,
         peerPolicy: @escaping @Sendable (uid_t) -> Bool = { _ in true }) {
        self.socketPath = socketPath ?? AuditIPCPath.defaultSocket()
        self.timeout = timeout
        self.peerPolicy = peerPolicy
    }

    /// Blocks the calling thread for `timeout` at most.
    func send(_ command: AuditIPCCommand) -> SendOutcome {
        let deadline = AuditIPCDeadline(after: timeout)
        guard let socketPath else { return .fallbackNeeded(.noSocket) }
        guard let line = try? AuditIPCWire.line(command) else { return .fallbackNeeded(.ioError) }
        do {
            let path = try AuditIPCPath(socketPath)
            try AuditIPCSocket.checkLength(path.full)
            if let refusal = try Self.inspect(path) { return .fallbackNeeded(refusal) }
            let fd = try AuditIPCSocket.open()
            defer { _ = Darwin.close(fd) }
            return exchange(line, on: fd, path: path.full, deadline: deadline)
        } catch {
            return .fallbackNeeded(.ioError)
        }
    }

    private func exchange(_ line: [UInt8], on fd: Int32, path: String, deadline: AuditIPCDeadline) -> SendOutcome {
        switch try? AuditIPCSocket.connect(fd, to: path, deadline: deadline) {
        case 0?: break
        case ENOENT?: return .fallbackNeeded(.noSocket)
        case ECONNREFUSED?: return .fallbackNeeded(.refused)
        case ETIMEDOUT?: return .fallbackNeeded(.timedOut)
        default: return .fallbackNeeded(.ioError)
        }
        guard AuditIPCSocket.peerIsTrusted(fd, extra: peerPolicy) else { return .fallbackNeeded(.peerMismatch) }
        if let code = AuditIPCSocket.write(line, to: fd, deadline: deadline) {
            return .fallbackNeeded(code == ETIMEDOUT ? .timedOut : .ioError)
        }
        switch AuditIPCSocket.readLine(fd, deadline: deadline) {
        case .line(let answer):
            guard let reply = try? AuditIPCWire.decode(AuditIPCReply.self, from: answer) else { return .fallbackNeeded(.badReply) }
            return .acked(reply)
        case .malformed, .tooLarge: return .fallbackNeeded(.badReply)
        case .timedOut: return .fallbackNeeded(.timedOut)
        case .closed, .failed: return .fallbackNeeded(.ioError)
        }
    }

    /// `connect` follows links, so what is at the path is looked at first. nil: a socket of this user's in a folder of this user's.
    private static func inspect(_ path: AuditIPCPath) throws -> FallbackReason? {
        do {
            let folder = try AuditIPCDirectory(path: path.directory, access: .existing)
            guard let entry = try folder.entry(path.name) else { return .noSocket }
            guard entry.st_mode & S_IFMT == S_IFSOCK else { return .ioError }
            return entry.st_uid == geteuid() ? nil : .peerMismatch
        } catch AuditIPCError.system(_, ENOENT) {
            return .noSocket
        } catch AuditIPCError.notOwned {
            return .peerMismatch
        }
    }
}
