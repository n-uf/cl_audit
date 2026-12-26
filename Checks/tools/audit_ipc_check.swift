// Standalone checks for Sources/AuditIPC.swift: the lease, the wire format, the server and the client.
// Foundation + Darwin only, no fixtures. Works in short folders under TMPDIR (or /tmp when unset; a socket's path has 103 bytes at most) and removes
// them. It runs itself again as a child, to have a lease holder and a server that can be killed.

import Darwin
import Foundation

/// Values gathered from several threads.
final class Gathered<Value: Sendable>: @unchecked Sendable {
    private let queue = DispatchQueue(label: "audit-ipc-check.gathered")
    private var items: [Value] = []

    func add(_ value: Value) { queue.sync { items.append(value) } }
    var all: [Value] { queue.sync { items } }
}

/// This program run again in a child mode, up once it has said "ready".
struct Child {
    let process: Process
    let input: Pipe
    let ready: Bool

    init(_ mode: String, _ path: String) {
        process = Process()
        input = Pipe()
        let output = Pipe()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [mode, path]
        process.standardInput = input
        process.standardOutput = output
        do { try process.run() } catch {
            ready = false
            return
        }
        ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).hasPrefix("ready")
    }

    func kill() {
        guard process.processIdentifier > 0 else { return }
        _ = Darwin.kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
    }
}

@main
@MainActor
enum AuditIPCCheckMain {
    static var passed = 0
    static var failed = 0

    static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if condition {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL (line \(line)): \(message)\n", stderr)
        }
    }

    static func equal<T: Equatable>(_ got: T, _ want: T, _ message: String, line: Int = #line) {
        check(got == want, "\(message): got \(got), want \(want)", line: line)
    }

    static func fails(_ want: AuditIPCError, _ message: String, line: Int = #line, _ body: () throws -> Void) {
        do {
            try body()
            check(false, "\(message): nothing thrown", line: line)
        } catch {
            check(error as? AuditIPCError == want, "\(message): got \(error), want \(want)", line: line)
        }
    }

    static func main() async {
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1].hasPrefix("--child-") { return child(arguments[1], arguments[2]) }

        let sections: [(String, (String) throws -> Void)] = [
            ("paths", testPaths),
            ("lease", testLease),
            ("lease refusals", testLeaseRefusals),
            ("lease contention", testLeaseContention),
            ("lease of a killed process", testLeaseOfKilledProcess),
            ("wire format", testWireFormat),
            ("every command", testEveryCommand),
            ("nothing written when idle", testNoHeartbeat),
            ("server files", testServerFiles),
            ("server refusals", testServerRefusals),
            ("bad payloads", testBadPayloads),
            ("bad replies", testBadReplies),
            ("peer check", testPeerCheck),
            ("stopped and killed servers", testGoneServers),
            ("timeouts", testTimeouts),
            ("concurrent clients", testConcurrentClients),
            ("too many at once", testInFlightLimit),
            ("replaced socket", testReplacedSocket),
            ("servers racing to start", testStartRace),
            ("one server started and stopped at once", testStartStopRace),
        ]
        let base = tempBase()
        for (index, (name, body)) in sections.enumerated() {
            guard let folder = makeSectionFolder(under: base, index: index) else {
                check(false, "\(name): no temporary folder")
                continue
            }
            do { try body(folder) } catch { check(false, "\(name): unexpected error \(error)") }
            try? FileManager.default.removeItem(atPath: folder)
            check(lstatOf(folder) == nil, "\(name): its folder is removed")
        }

        print("audit_ipc_check: \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }

    // MARK: Helpers

    static func tempBase() -> String {
        if let env = ProcessInfo.processInfo.environment["TMPDIR"], !env.isEmpty {
            var trimmed = env
            while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
            if !trimmed.isEmpty { return trimmed }
        }
        return "/tmp"
    }

    /// Keeps per-section folders short so nested socket paths fit `sun_path`'s 103-byte limit even under a ~78-byte `TMPDIR`.
    static func makeSectionFolder(under base: String, index: Int) -> String? {
        if base.utf8.count <= 60 {
            var template = Array("\(base)/aipc.XXXXXX".utf8CString)
            guard mkdtemp(&template) != nil else { return nil }
            return String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        let candidate = "\(base)/i\(String(index, radix: 36))"
        return mkdir(candidate, 0o700) == 0 ? candidate : nil
    }

    /// Lives until it is killed, or until its input ends with the program that started it.
    static func child(_ mode: String, _ path: String) {
        do {
            let lease = mode == "--child-lease" ? try AuditAgentLease.acquire(at: URL(fileURLWithPath: path)) : nil
            let server = mode == "--child-server" ? AuditIPCServer(socketPath: path) { _ in AuditIPCReply(ok: true) } : nil
            try server?.start()
            FileHandle.standardOutput.write(Data("ready\n".utf8))
            while readLine() != nil {}
            withExtendedLifetime((lease, server)) {}
        } catch {
            exit(1)
        }
    }

    static func lstatOf(_ path: String) -> stat? {
        var st = stat()
        return lstat(path, &st) == 0 ? st : nil
    }

    static func mode(_ path: String) -> mode_t? { lstatOf(path).map { $0.st_mode & 0o777 } }

    static func names(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    static func milliseconds(_ body: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        body()
        return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1_000_000
    }

    /// Runs `body` on `count` threads at once and waits for all of them.
    nonisolated static func together<T: Sendable>(_ count: Int, _ body: @escaping @Sendable (Int) -> T) -> [T] {
        let gathered = Gathered<T>()
        let threads = DispatchGroup()
        for index in 0..<count {
            threads.enter()
            Thread.detachNewThread {
                gathered.add(body(index))
                threads.leave()
            }
        }
        threads.wait()
        return gathered.all
    }

    /// Sends bytes as they are, with no client in between. nil when the connection or the write failed.
    nonisolated static func raw(_ path: String, _ bytes: [UInt8], hangUp: Bool = false) -> AuditIPCSocket.Line? {
        let deadline = AuditIPCDeadline(after: 2)
        guard let fd = try? AuditIPCSocket.open() else { return nil }
        defer { _ = Darwin.close(fd) }
        guard (try? AuditIPCSocket.connect(fd, to: path, deadline: deadline)) == 0,
              AuditIPCSocket.write(bytes, to: fd, deadline: deadline) == nil else { return nil }
        if hangUp { _ = shutdown(fd, SHUT_WR) }
        return AuditIPCSocket.readLine(fd, deadline: deadline)
    }

    static func rawReply(_ path: String, _ text: String, hangUp: Bool = false) -> AuditIPCReply? {
        guard case .line(let line)? = raw(path, Array(text.utf8), hangUp: hangUp) else { return nil }
        return try? AuditIPCWire.decode(AuditIPCReply.self, from: line)
    }

    /// A bound and listening socket with no server behind it.
    static func bareListener(_ path: String) throws -> Int32 {
        let fd = try AuditIPCSocket.open()
        let bound = try AuditIPCSocket.withAddress(path) { Darwin.bind(fd, $0, $1) }
        check(bound == 0 && Darwin.listen(fd, 8) == 0, "a bare listener is up")
        return fd
    }

    static func echo(_ path: String, _ seen: Gathered<AuditIPCCommand> = Gathered()) throws -> AuditIPCServer {
        let server = AuditIPCServer(socketPath: path) { command in
            seen.add(command)
            return AuditIPCReply(ok: true)
        }
        try server.start()
        return server
    }

    // MARK: Paths

    static func testPaths(_ dir: String) throws {
        let path = try AuditIPCPath("/a//b/c.sock")
        equal(path.directory, "/a/b", "folder of a path")
        equal(path.name, "c.sock", "name of a path")
        equal(path.full, "/a/b/c.sock", "path put together again")
        equal(try AuditIPCPath("/c").full, "/c", "path in the root folder")
        for bad in ["", "/", "a/b", "/a/", "/a/../b", "/a/./b", "/a/..", "/a\0b"] {
            fails(.invalidPath, "refuses the path \(bad.debugDescription)") { _ = try AuditIPCPath(bad) }
        }
        let standard = AuditIPCPath.defaultSocket()
        check(standard?.hasSuffix("/n-uf-au/audit-ipc.sock") == true, "default socket path")
        check((standard?.utf8.count ?? .max) <= AuditIPCSocket.maxPathBytes, "default socket path fits sun_path")
        equal(AuditIPCSocket.maxPathBytes, 103, "sun_path's room")
        equal(AuditIPCClient.defaultTimeout, 0.15, "client's default timeout")
        check(AuditIPCDeadline(after: .nan).expired && AuditIPCDeadline(after: -1).expired, "no deadline from a bad timeout")
        check(!AuditIPCDeadline(after: .greatestFiniteMagnitude).expired, "a huge timeout is bounded, not a crash")
    }

    // MARK: Lease

    static func testLease(_ dir: String) throws {
        let url = URL(fileURLWithPath: dir + "/new/deep/agent.lease")
        check(!AuditAgentLease.isHeld(at: url), "no folder: not held")
        check(lstatOf(dir + "/new") == nil, "the probe creates nothing")

        let lease = try AuditAgentLease.acquire(at: url)
        check(lease.isActive, "acquired lease is active")
        check(AuditAgentLease.isHeld(at: url), "acquired lease is held")
        equal(mode(url.path), 0o600, "lease file's mode")
        equal(mode(dir + "/new/deep"), 0o700, "lease folder's mode")
        equal(mode(dir + "/new"), 0o700, "mode of a parent it had to create")
        fails(.leaseHeld, "a second lease") { _ = try AuditAgentLease.acquire(at: url) }
        check(AuditAgentLease.isHeld(at: url), "still held after a refused second lease")

        lease.release()
        check(!lease.isActive, "released lease is not active")
        check(!AuditAgentLease.isHeld(at: url), "released lease is not held")
        check(lstatOf(url.path) != nil, "the lease file stays")
        lease.release()
        check(!AuditAgentLease.isHeld(at: url), "a second release does nothing")

        var next: AuditAgentLease? = try AuditAgentLease.acquire(at: url)
        check(next != nil && AuditAgentLease.isHeld(at: url), "taken again after a release")
        lease.release()
        check(AuditAgentLease.isHeld(at: url), "an old lease's release leaves the new one alone")
        next = nil
        check(!AuditAgentLease.isHeld(at: url), "the lease ends with its object")

        chmod(url.path, 0o644)
        let tightened = try AuditAgentLease.acquire(at: url)
        equal(mode(url.path), 0o600, "a loose lease file is brought to 0600")
        tightened.release()
    }

    static func testLeaseRefusals(_ dir: String) throws {
        let real = dir + "/real.lease"
        let held = try AuditAgentLease.acquire(at: URL(fileURLWithPath: real))
        let link = URL(fileURLWithPath: dir + "/link.lease")
        symlink(real, link.path)
        check(!AuditAgentLease.isHeld(at: link), "a link to a held lease is not a lease")
        fails(.symlinkRefused("lease file"), "acquire through a link") { _ = try AuditAgentLease.acquire(at: link) }
        held.release()

        let dangling = URL(fileURLWithPath: dir + "/dangling.lease")
        symlink(dir + "/nowhere", dangling.path)
        fails(.symlinkRefused("lease file"), "acquire through a dangling link") { _ = try AuditAgentLease.acquire(at: dangling) }
        check(lstatOf(dir + "/nowhere") == nil, "nothing is made behind a dangling link")

        mkdir(dir + "/folder", 0o700)
        symlink(dir + "/folder", dir + "/linked")
        let through = URL(fileURLWithPath: dir + "/linked/agent.lease")
        fails(.symlinkRefused("folder"), "acquire in a linked folder") { _ = try AuditAgentLease.acquire(at: through) }
        equal(names(dir + "/folder"), [], "nothing is made in the folder behind the link")
        check(!AuditAgentLease.isHeld(at: through), "a lease in a linked folder is not held")

        check(!AuditAgentLease.isHeld(at: URL(fileURLWithPath: dir + "/missing.lease")), "a missing file is not held")
        check(!AuditAgentLease.isHeld(at: URL(fileURLWithPath: dir + "/folder")), "a folder is not a lease")
        mkfifo(dir + "/fifo", 0o600)
        var answer = true
        let took = milliseconds { answer = AuditAgentLease.isHeld(at: URL(fileURLWithPath: dir + "/fifo")) }
        check(!answer && took < 100, "a FIFO is not a lease and doesn't block the probe")
        fails(.unexpectedFileType("lease file"), "acquire on a FIFO") {
            _ = try AuditAgentLease.acquire(at: URL(fileURLWithPath: dir + "/fifo"))
        }
        if let web = URL(string: "https://example.com/agent.lease") {
            fails(.invalidPath, "acquire on a web address") { _ = try AuditAgentLease.acquire(at: web) }
            check(!AuditAgentLease.isHeld(at: web), "a web address is not a lease")
        }

        mkdir(dir + "/open", 0o700)
        chmod(dir + "/open", 0o777)
        fails(.insecureDirectory("folder"), "acquire in a folder others may write in") {
            _ = try AuditAgentLease.acquire(at: URL(fileURLWithPath: dir + "/open/agent.lease"))
        }
        equal(mode(dir + "/open"), 0o777, "a folder that isn't its own keeps its mode")
        fails(.notOwned("folder"), "acquire in another user's folder") {
            _ = try AuditAgentLease.acquire(at: URL(fileURLWithPath: "/usr/agent.lease"))
        }
    }

    static func testLeaseContention(_ dir: String) throws {
        let url = URL(fileURLWithPath: dir + "/agent.lease")
        try AuditAgentLease.acquire(at: url).release()
        let idle = together(8) { _ in (0..<200).filter { _ in AuditAgentLease.isHeld(at: url) }.count }
        equal(idle.reduce(0, +), 0, "probes at the same moment never take each other for an agent")

        let winners = Gathered<AuditAgentLease>()
        let refusals = together(8) { _ -> AuditIPCError? in
            do {
                winners.add(try AuditAgentLease.acquire(at: url))
                return nil
            } catch { return error as? AuditIPCError }
        }
        equal(winners.all.count, 1, "one of eight gets the lease")
        equal(refusals.compactMap { $0 }, Array(repeating: .leaseHeld, count: 7), "the other seven hear that it is held")
        let busy = together(8) { _ in (0..<200).filter { _ in AuditAgentLease.isHeld(at: url) }.count }
        equal(busy.reduce(0, +), 1600, "every probe sees the live lease")
        winners.all.forEach { $0.release() }
        check(!AuditAgentLease.isHeld(at: url), "not held once the winner lets go")

        // A probe's shared lock refuses an agent's exclusive one for a moment: `acquire` must try again, not report another agent.
        let done = Gathered<Bool>()
        let probers = DispatchGroup()
        for _ in 0..<3 {
            probers.enter()
            Thread.detachNewThread {
                while done.all.isEmpty { _ = AuditAgentLease.isHeld(at: url) }
                probers.leave()
            }
        }
        var collisions = 0
        var refused: [String] = []
        let deadline = AuditIPCDeadline(after: 10)
        var rounds = 0
        while rounds < 200 || (collisions == 0 && !deadline.expired) {
            rounds += 1
            // One try of the same lock, without the retry: shows that the probes do get in the way.
            let fd = Darwin.open(url.path, O_RDWR | O_CLOEXEC)
            if flock(fd, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK { collisions += 1 }
            _ = Darwin.close(fd)
            do {
                let lease = try AuditAgentLease.acquire(at: url)
                if !AuditAgentLease.isHeld(at: url) { refused.append("not held") }
                lease.release()
            } catch { refused.append("\(error)") }
        }
        done.add(true)
        probers.wait()
        check(collisions > 0, "probes and an exclusive lock do collide")
        equal(refused, [], "the lease is taken in spite of probes at the same moment")
    }

    static func testLeaseOfKilledProcess(_ dir: String) throws {
        let url = URL(fileURLWithPath: dir + "/agent.lease")
        let agent = Child("--child-lease", url.path)
        check(agent.ready, "a child holds the lease")
        check(AuditAgentLease.isHeld(at: url), "another process's lease is seen")
        fails(.leaseHeld, "another process's lease can't be taken") { _ = try AuditAgentLease.acquire(at: url) }
        agent.kill()
        check(!AuditAgentLease.isHeld(at: url), "SIGKILL ends the lease")
        let next = try AuditAgentLease.acquire(at: url)
        check(next.isActive, "the lease of a killed process can be taken")
        next.release()
    }

    // MARK: Messages

    static let commands: [AuditIPCCommand] = [
        .dockIcon(profileID: "work"),
        .dockTileMenu(profileID: "work", action: "usage"),
        .openSettings(profileID: "work", section: "dock"),
        .openSettings(profileID: "work", section: nil),
        .openSettings(profileID: nil, section: nil),
        .openDashboard,
        .openSwitch(key: "profile/\"one\" ü 日本"),
        .ping,
    ]

    static func testWireFormat(_ dir: String) throws {
        for command in commands {
            let line = try AuditIPCWire.line(command)
            equal(try AuditIPCWire.decode(AuditIPCCommand.self, from: line), command, "round trip of \(command)")
            check(line.last == 0x0A && line.filter { $0 == 0x0A }.count == 1, "one newline, at the end, for \(command)")
        }
        equal(String(decoding: try AuditIPCWire.line(AuditIPCCommand.dockTileMenu(profileID: "p", action: "a")), as: UTF8.self),
              "{\"action\":\"a\",\"command\":\"dockTileMenu\",\"profileID\":\"p\",\"schemaVersion\":1}\n", "a command's exact line")
        equal(String(decoding: try AuditIPCWire.line(AuditIPCReply(ok: true)), as: UTF8.self), "{\"ok\":true}\n", "an ACK's exact line")
        let refusal = AuditIPCReply(ok: false, reason: "no such profile")
        equal(try AuditIPCWire.decode(AuditIPCReply.self, from: try AuditIPCWire.line(refusal)), refusal, "round trip of a refusal")

        let longest = String(repeating: "\"", count: AuditIPCWire.maxFieldBytes)
        check((try? AuditIPCWire.line(AuditIPCCommand.dockTileMenu(profileID: longest, action: longest))) != nil,
              "the longest fields, escaped, fit a line")
        for bad in ["", longest + "x", "a\nb", "a\0b", "\u{7F}"] {
            check((try? AuditIPCWire.line(AuditIPCCommand.dockIcon(profileID: bad))) == nil, "won't encode an id of \(bad.utf8.count) bytes")
        }
        check((try? AuditIPCWire.line(AuditIPCReply(ok: false, reason: String(repeating: "x", count: 5000)))) == nil,
              "a line over 4 KiB is refused")

        func decoded(_ text: String) -> AuditIPCCommand? { try? AuditIPCWire.decode(AuditIPCCommand.self, from: Array(text.utf8)) }
        equal(decoded(#"{"schemaVersion":1,"command":"ping","later":[1]}"#), .ping, "an unknown field is ignored")
        for bad in [#"{"command":"ping"}"#, #"{"schemaVersion":"1","command":"ping"}"#, #"{"schemaVersion":1}"#,
                    #"{"schemaVersion":1,"command":"quit"}"#, #"{"schemaVersion":1,"command":"dockIcon"}"#,
                    #"{"schemaVersion":1,"command":"dockIcon","profileID":""}"#,
                    #"{"schemaVersion":1,"command":"dockTileMenu","profileID":"p"}"#,
                    #"{"schemaVersion":1,"command":"openSwitch","key":7}"#,
                    #"{"schemaVersion":1,"command":"openSwitch","key":"a\u0007"}"#, "[]", ""] {
            check(decoded(bad) == nil, "won't decode \(bad)")
        }
        fails(.unsupportedSchema(2), "a newer schema") {
            _ = try AuditIPCWire.decode(AuditIPCCommand.self, from: Array(#"{"schemaVersion":2,"command":"ping"}"#.utf8))
        }
    }

    static func testEveryCommand(_ dir: String) throws {
        let path = dir + "/a.sock"
        let seen = Gathered<AuditIPCCommand>()
        let server = AuditIPCServer(socketPath: path) { command in
            seen.add(command)
            if case .openSwitch(let key) = command { return AuditIPCReply(ok: false, reason: key) }
            return AuditIPCReply(ok: true)
        }
        try server.start()
        let client = AuditIPCClient(socketPath: path)
        for command in commands {
            var outcome = AuditIPCClient.SendOutcome.fallbackNeeded(.ioError)
            let took = milliseconds { outcome = client.send(command) }
            var want = AuditIPCReply(ok: true)
            if case .openSwitch(let key) = command { want = AuditIPCReply(ok: false, reason: key) }
            equal(outcome, .acked(want), "ACK for \(command)")
            check(took < 150, "ACK for \(command) in \(took) ms")
        }
        equal(seen.all, commands, "the handler got every command, once, in order")

        equal(client.send(.dockIcon(profileID: "")), .fallbackNeeded(.ioError), "a command that can't be sent")
        equal(seen.all.count, commands.count, "and it isn't sent")
        server.stop()

        let wordy = AuditIPCServer(socketPath: path) { _ in AuditIPCReply(ok: false, reason: String(repeating: "x", count: 9000)) }
        try wordy.start()
        equal(client.send(.ping), .acked(AuditIPCReply(ok: false, reason: "reason too long")), "an answer too long keeps its ok")
        wordy.stop()
    }

    static func testNoHeartbeat(_ dir: String) throws {
        let url = URL(fileURLWithPath: dir + "/agent.lease")
        let lease = try AuditAgentLease.acquire(at: url)
        let server = try echo(dir + "/ipc/a.sock")
        func times() -> [Int] {
            [url.path, dir, dir + "/ipc", dir + "/ipc/a.sock"].flatMap { path -> [Int] in
                guard let st = lstatOf(path) else { return [-1] }
                return [st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, st.st_ctimespec.tv_sec, st.st_ctimespec.tv_nsec, Int(st.st_size)]
            }
        }
        let before = times()
        for _ in 0..<20 {
            check(AuditAgentLease.isHeld(at: url), "held while idle")
            usleep(20_000)
        }
        equal(times(), before, "a held lease, its probes and an idle server write nothing")
        equal(AuditIPCClient(socketPath: dir + "/ipc/a.sock").send(.ping), .acked(AuditIPCReply(ok: true)), "ACK after idling")
        equal(times(), before, "nor does a command")
        equal(lstatOf(url.path)?.st_size, 0, "the lease file is empty")
        equal(names(dir), ["agent.lease", "ipc"], "no other file next to the lease")
        equal(names(dir + "/ipc"), ["a.sock"], "no other file next to the socket")
        server.stop()
        lease.release()
    }

    // MARK: Server

    static func testServerFiles(_ dir: String) throws {
        let folder = dir + "/x/y"
        let path = folder + "/a.sock"
        let server = try echo(path)
        check(server.isReachable, "a started server is reachable")
        equal(mode(folder), 0o700, "socket folder's mode")
        equal(mode(path), 0o600, "socket's mode")
        check(lstatOf(path).map { $0.st_mode & S_IFMT == S_IFSOCK } == true, "a socket is at the path")
        try server.start()
        check(server.isReachable, "a second start does nothing")

        unlink(path)
        check(!server.isReachable, "a server whose socket was cleared away knows it")
        try server.start()
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "start binds it again")

        server.stop()
        check(lstatOf(path) == nil, "stop removes the socket")
        check(!server.isReachable, "a stopped server is not reachable")
        server.stop()
        try server.start()
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "a stopped server starts again")
        server.stop()

        chmod(folder, 0o755)
        var short: AuditIPCServer? = try echo(path)
        equal(mode(folder), 0o700, "a loose socket folder is brought to 0700")
        check(short?.isReachable == true, "listening before its object ends")
        short = nil
        check(lstatOf(path) == nil, "the socket goes with its server's object")
    }

    static func testServerRefusals(_ dir: String) throws {
        func start(_ path: String) throws { try AuditIPCServer(socketPath: path) { _ in AuditIPCReply(ok: true) }.start() }
        let client = { (path: String) in AuditIPCClient(socketPath: path).send(.ping) }

        mkdir(dir + "/real", 0o700)
        symlink(dir + "/real", dir + "/linked")
        fails(.symlinkRefused("folder"), "a linked folder") { try start(dir + "/linked/a.sock") }
        equal(names(dir + "/real"), [], "nothing is made behind the linked folder")

        let live = try echo(dir + "/real/live.sock")
        equal(client(dir + "/linked/live.sock"), .fallbackNeeded(.ioError), "the client refuses a linked folder")
        symlink(dir + "/real/live.sock", dir + "/link.sock")
        equal(client(dir + "/link.sock"), .fallbackNeeded(.ioError), "the client refuses a link to a live socket")
        fails(.symlinkRefused("socket"), "a link at the socket's path") { try start(dir + "/link.sock") }
        check(lstatOf(dir + "/link.sock") != nil, "the link is left alone")
        equal(client(dir + "/real/live.sock"), .acked(AuditIPCReply(ok: true)), "and so is the server behind it")
        fails(.alreadyRunning, "a second server at a live socket") { try start(dir + "/real/live.sock") }
        equal(client(dir + "/real/live.sock"), .acked(AuditIPCReply(ok: true)), "the first server still answers")
        live.stop()

        FileManager.default.createFile(atPath: dir + "/file.sock", contents: Data("keep".utf8))
        fails(.unexpectedFileType("socket"), "a file at the socket's path") { try start(dir + "/file.sock") }
        equal(FileManager.default.contents(atPath: dir + "/file.sock"), Data("keep".utf8), "the file is left alone")
        equal(client(dir + "/file.sock"), .fallbackNeeded(.ioError), "the client refuses a file")

        let fitting = dir + "/" + String(repeating: "s", count: AuditIPCSocket.maxPathBytes - dir.utf8.count - 1)
        let long = try echo(fitting)
        equal(client(fitting), .acked(AuditIPCReply(ok: true)), "a path of 103 bytes works")
        long.stop()
        fails(.pathTooLong(104), "a path of 104 bytes") { try start(fitting + "s") }
        equal(client(fitting + "s"), .fallbackNeeded(.ioError), "the client refuses a path of 104 bytes")
        let accented = dir + "/" + String(repeating: "é", count: 60)
        fails(.pathTooLong(accented.utf8.count), "the length is counted in bytes") { try start(accented) }
        fails(.invalidPath, "a relative path") { try start("a.sock") }
        fails(.notOwned("folder"), "another user's folder") { try start("/usr/a.sock") }
        equal(client("/usr/a.sock"), .fallbackNeeded(.peerMismatch), "the client refuses another user's folder")

        equal(client(dir + "/none.sock"), .fallbackNeeded(.noSocket), "no socket")
        equal(client(dir + "/none/a.sock"), .fallbackNeeded(.noSocket), "no folder")
        check(lstatOf(dir + "/none") == nil, "the client creates nothing")
    }

    static func testBadPayloads(_ dir: String) throws {
        let path = dir + "/a.sock"
        let seen = Gathered<AuditIPCCommand>()
        let server = try echo(path, seen)
        let ping = #"{"schemaVersion":1,"command":"ping"}"#
        func padded(_ bytes: Int) -> String { ping + String(repeating: " ", count: bytes - ping.utf8.count - 1) + "\n" }

        equal(rawReply(path, padded(4096)), AuditIPCReply(ok: true), "a line of 4096 bytes is taken")
        equal(seen.all, [.ping], "and handled")
        equal(rawReply(path, padded(4097)), AuditIPCReply(ok: false, reason: "payload too large"), "a line of 4097 bytes is refused")
        equal(rawReply(path, String(repeating: "x", count: 4096)), AuditIPCReply(ok: false, reason: "payload too large"),
              "4096 bytes with no newline are refused")
        let malformed = AuditIPCReply(ok: false, reason: "malformed command")
        equal(rawReply(path, "not json\n"), malformed, "no JSON")
        equal(rawReply(path, "\n"), malformed, "an empty line")
        equal(rawReply(path, #"{"schemaVersion":1,"command":"quit"}"# + "\n"), malformed, "an unknown command")
        equal(rawReply(path, ping + "\n" + ping + "\n"), malformed, "two commands on one connection")
        equal(rawReply(path, ping, hangUp: true), malformed, "a command cut off before its newline")
        equal(rawReply(path, #"{"schemaVersion":9,"command":"ping"}"# + "\n"), AuditIPCReply(ok: false, reason: "unsupported schema"),
              "a newer schema")
        equal(raw(path, [], hangUp: true), .closed, "nothing sent, nothing answered")
        equal(raw(path, [0xFF, 0xFE, 0x00, 0x0A]).map { $0 != .closed }, true, "bytes that aren't text are answered")
        equal(seen.all.count, 1, "no bad payload reached the handler")

        var line: AuditIPCSocket.Line?
        let took = milliseconds { line = raw(path, Array(ping.utf8)) }
        equal(line, .closed, "a client that never finishes its line is dropped")
        check(took < 1000, "and soon (\(took) ms)")
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "the server is well after all that")
        server.stop()
    }

    /// Clients of a server that answers something else than an ACK.
    static func testBadReplies(_ dir: String) throws {
        let path = dir + "/a.sock"
        let listener = try bareListener(path)
        let cases: [(String, AuditIPCClient.SendOutcome, String)] = [
            ("{\"ok\":true}\n", .acked(AuditIPCReply(ok: true)), "a plain ACK"),
            ("{\"ok\":false,\"reason\":\"r\",\"later\":1}\n", .acked(AuditIPCReply(ok: false, reason: "r")), "an ACK with a new field"),
            ("nope\n", .fallbackNeeded(.badReply), "no JSON"),
            ("{\"reason\":\"r\"}\n", .fallbackNeeded(.badReply), "no ok"),
            ("{\"ok\":1}\n", .fallbackNeeded(.badReply), "an ok that is a number"),
            ("{\"ok\":true}", .fallbackNeeded(.badReply), "an ACK cut off before its newline"),
            ("{\"ok\":true}\n{", .fallbackNeeded(.badReply), "something after the ACK"),
            (String(repeating: "x", count: 4096), .fallbackNeeded(.badReply), "an endless answer"),
            ("", .fallbackNeeded(.ioError), "closed without an answer"),
        ]
        for (answer, want, what) in cases {
            Thread.detachNewThread {
                let deadline = AuditIPCDeadline(after: 2)
                guard AuditIPCSocket.wait(listener, for: Int16(POLLIN), deadline: deadline) == .ready else { return }
                let client = accept(listener, nil, nil)
                guard client >= 0 else { return }
                _ = AuditIPCSocket.readLine(client, deadline: deadline)
                _ = AuditIPCSocket.write(Array(answer.utf8), to: client, deadline: deadline)
                _ = Darwin.close(client)
            }
            equal(AuditIPCClient(socketPath: path, timeout: 2).send(.ping), want, "reply: \(what)")
        }
        _ = Darwin.close(listener)
    }

    static func testPeerCheck(_ dir: String) throws {
        let path = dir + "/a.sock"
        var pair: [Int32] = [-1, -1]
        check(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0, "a pair of sockets")
        check(AuditIPCSocket.peerIsTrusted(pair[0]) { $0 == geteuid() }, "this user is trusted")
        check(!AuditIPCSocket.peerIsTrusted(pair[0]) { _ in false }, "the further condition can refuse")
        pair.forEach { _ = Darwin.close($0) }
        let unconnected = try AuditIPCSocket.open()
        check(!AuditIPCSocket.peerIsTrusted(unconnected) { _ in true }, "a peer that can't be verified is refused")
        _ = Darwin.close(unconnected)
        check(!AuditIPCSocket.peerIsTrusted(-1) { _ in true }, "no socket, no trust")

        let seen = Gathered<AuditIPCCommand>()
        let strict = AuditIPCServer(socketPath: path, peerPolicy: { _ in false }) { command in
            seen.add(command)
            return AuditIPCReply(ok: true)
        }
        try strict.start()
        let refused = AuditIPCClient(socketPath: path).send(.ping)
        equal(refused, .fallbackNeeded(.ioError), "a peer the server refuses gets no answer")
        equal(seen.all, [], "and its command isn't handled")
        strict.stop()

        let server = try echo(path, seen)
        equal(AuditIPCClient(socketPath: path, peerPolicy: { _ in false }).send(.ping), .fallbackNeeded(.peerMismatch),
              "a server the client refuses")
        equal(AuditIPCClient(socketPath: path).send(.openDashboard), .acked(AuditIPCReply(ok: true)), "a trusted client after it")
        equal(seen.all, [.openDashboard], "a server that isn't trusted is sent nothing")
        server.stop()
    }

    // MARK: Fallbacks

    static func testGoneServers(_ dir: String) throws {
        let path = dir + "/a.sock"
        var outcome = AuditIPCClient.SendOutcome.fallbackNeeded(.ioError)
        let client = AuditIPCClient(socketPath: path)

        try echo(path).stop()
        var took = milliseconds { outcome = client.send(.ping) }
        equal(outcome, .fallbackNeeded(.noSocket), "a stopped server")
        check(took < 100, "is noticed at once (\(took) ms)")

        let agent = Child("--child-server", path)
        check(agent.ready, "a child serves")
        equal(client.send(.ping), .acked(AuditIPCReply(ok: true)), "ACK from another process")
        fails(.alreadyRunning, "a second server while another process serves") { _ = try echo(path) }
        agent.kill()
        check(lstatOf(path) != nil, "a killed server leaves its socket")
        took = milliseconds { outcome = client.send(.ping) }
        equal(outcome, .fallbackNeeded(.refused), "a killed server")
        check(took < 100, "is noticed at once (\(took) ms)")

        let stale = lstatOf(path)?.st_ino
        let server = try echo(path)
        check(lstatOf(path)?.st_ino != stale, "a stale socket is replaced")
        equal(client.send(.ping), .acked(AuditIPCReply(ok: true)), "ACK after the stale socket's replacement")
        server.stop()
    }

    static func testTimeouts(_ dir: String) throws {
        let path = dir + "/a.sock"
        let server = AuditIPCServer(socketPath: path) { command in
            if command == .openDashboard { try? await Task.sleep(nanoseconds: 600_000_000) }
            return AuditIPCReply(ok: true)
        }
        try server.start()
        var outcome = AuditIPCClient.SendOutcome.fallbackNeeded(.ioError)
        var took = milliseconds { outcome = AuditIPCClient(socketPath: path).send(.openDashboard) }
        equal(outcome, .fallbackNeeded(.timedOut), "a handler that stalls")
        check(took >= 140 && took < 450, "is given up after 150 ms (\(took) ms)")
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "others are answered meanwhile")
        equal(AuditIPCClient(socketPath: path, timeout: 5).send(.openDashboard), .acked(AuditIPCReply(ok: true)), "a patient client gets its ACK")
        equal(AuditIPCClient(socketPath: path, timeout: 0).send(.ping), .fallbackNeeded(.timedOut), "no time at all")
        // The first stalled answer went to a client that had left: still running means no SIGPIPE.
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "the server outlives clients that left")
        server.stop()

        let listener = try bareListener(dir + "/mute.sock")
        took = milliseconds { outcome = AuditIPCClient(socketPath: dir + "/mute.sock").send(.ping) }
        equal(outcome, .fallbackNeeded(.timedOut), "a listener that never accepts")
        check(took >= 140 && took < 450, "is given up after 150 ms (\(took) ms)")
        _ = Darwin.close(listener)
    }

    static func testConcurrentClients(_ dir: String) throws {
        let path = dir + "/a.sock"
        let seen = Gathered<AuditIPCCommand>()
        let server = AuditIPCServer(socketPath: path) { command in
            seen.add(command)
            guard case .openSwitch(let key) = command else { return AuditIPCReply(ok: false) }
            return AuditIPCReply(ok: true, reason: key)
        }
        try server.start()
        let right = together(16) { thread in
            (0..<25).filter { turn in
                let key = "\(thread)-\(turn)"
                return AuditIPCClient(socketPath: path, timeout: 5).send(.openSwitch(key: key)) == .acked(AuditIPCReply(ok: true, reason: key))
            }.count
        }
        equal(right.reduce(0, +), 400, "sixteen clients at once each get their own answers")
        equal(seen.all.count, 400, "and every command is handled once")
        server.stop()
    }

    static func testInFlightLimit(_ dir: String) throws {
        let path = dir + "/a.sock"
        let entered = Gathered<Int>()
        let gate = Gathered<Int>()
        let server = AuditIPCServer(socketPath: path) { command in
            guard command == .openDashboard else { return AuditIPCReply(ok: true) }
            entered.add(1)
            while gate.all.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
            return AuditIPCReply(ok: true)
        }
        try server.start()
        let outcomes = Gathered<AuditIPCClient.SendOutcome>()
        for _ in 0..<AuditIPCServer.maxInFlight {
            Thread.detachNewThread { outcomes.add(AuditIPCClient(socketPath: path, timeout: 10).send(.openDashboard)) }
        }
        func waitUntil(_ done: () -> Bool) {
            let deadline = AuditIPCDeadline(after: 5)
            while !done(), !deadline.expired { usleep(5_000) }
        }
        waitUntil { entered.all.count == AuditIPCServer.maxInFlight }
        equal(entered.all.count, AuditIPCServer.maxInFlight, "as many are handled at once as may be")
        equal(AuditIPCClient(socketPath: path, timeout: 2).send(.ping), .fallbackNeeded(.ioError), "one more falls back, without waiting")
        gate.add(1)
        waitUntil { outcomes.all.count == AuditIPCServer.maxInFlight }
        equal(outcomes.all.filter { $0 == .acked(AuditIPCReply(ok: true)) }.count, AuditIPCServer.maxInFlight, "the others all get their ACK")
        usleep(50_000)
        equal(AuditIPCClient(socketPath: path, timeout: 2).send(.ping), .acked(AuditIPCReply(ok: true)), "and there is room again")
        server.stop()
    }

    static func testReplacedSocket(_ dir: String) throws {
        let path = dir + "/a.sock"
        let first = try echo(path)
        unlink(path)
        let second = try echo(path)
        check(!first.isReachable && second.isReachable, "the second server has the path")
        let inode = lstatOf(path)?.st_ino
        first.stop()
        equal(lstatOf(path)?.st_ino, inode, "stop leaves a socket that replaced its own")
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "and the second server answers")
        second.stop()
        check(lstatOf(path) == nil, "the second removes its own")

        let third = try echo(path)
        unlink(path)
        FileManager.default.createFile(atPath: path, contents: Data("keep".utf8))
        third.stop()
        equal(FileManager.default.contents(atPath: path), Data("keep".utf8), "stop leaves a file that replaced its socket")
    }

    static func testStartRace(_ dir: String) throws {
        let path = dir + "/a.sock"
        for round in 0..<5 {
            // A stale socket to begin with: the case in which two servers could each clear the other's.
            _ = Darwin.close(try bareListener(path))
            let started = Gathered<AuditIPCServer>()
            let refusals = together(6) { _ -> AuditIPCError? in
                let server = AuditIPCServer(socketPath: path) { _ in AuditIPCReply(ok: true) }
                do {
                    try server.start()
                    started.add(server)
                    return nil
                } catch { return error as? AuditIPCError }
            }
            equal(started.all.count, 1, "round \(round): one of six servers starts")
            equal(refusals.compactMap { $0 }, Array(repeating: .alreadyRunning, count: 5), "round \(round): the others hear why")
            equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "round \(round): it answers")
            started.all.forEach { $0.stop() }
            check(lstatOf(path) == nil, "round \(round): nothing is left")
        }
    }

    /// `stop()` waits for the listener it stopped, and must not wait for one a `start()` on another thread opens meanwhile.
    static func testStartStopRace(_ dir: String) throws {
        let path = dir + "/a.sock"
        let server = AuditIPCServer(socketPath: path) { _ in AuditIPCReply(ok: true) }
        let errors = Gathered<String>()
        let threads = DispatchGroup()
        func thread(_ body: @escaping @Sendable () -> Void) {
            threads.enter()
            Thread.detachNewThread {
                body()
                threads.leave()
            }
        }
        // One thread starts, and takes the socket away half of the time, so that `start()` also replaces a listener.
        thread {
            for turn in 0..<400 {
                do { try server.start() } catch { errors.add("\(error)") }
                if turn % 2 == 0 { unlink(path) }
            }
        }
        for _ in 0..<2 { thread { for _ in 0..<400 { server.stop() } } }
        // With a limit: a deadlock is a failed check, not a check that never ends.
        guard threads.wait(timeout: .now() + 20) == .success else {
            return check(false, "start and stop at the same moment never block each other")
        }
        equal(errors.all, [], "every start among the stops succeeds")

        try server.start()
        equal(AuditIPCClient(socketPath: path).send(.ping), .acked(AuditIPCReply(ok: true)), "the server answers after all that")
        server.stop()
        check(!server.isReachable && lstatOf(path) == nil, "and stops, with nothing left")
    }
}
