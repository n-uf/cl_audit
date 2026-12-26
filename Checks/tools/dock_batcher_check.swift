// Standalone checks for Sources/DockBatcher.swift: Foundation and Darwin alone, a made-up Dock, lock files in a folder of its own under
// TMPDIR (or /tmp when unset, removed at the end). The real Dock is never read, written or restarted.
//
//   swiftc -swift-version 6 -target arm64-apple-macos13.0 Sources/DockBatcher.swift Checks/tools/dock_batcher_check.swift -o CHECK && CHECK
//   CHECK --seed N          the random batches of another seed (every failure of one prints its seed)
//   CHECK --hold-lock FILE  (its own helper) locks FILE, says so, and holds it until its standard input ends

import Darwin
import Foundation

// MARK: - A made-up Dock

actor MockDock {
    private(set) var lists: DockLists?
    private(set) var reads = 0, writes = 0, restarts = 0
    /// How many of the next writes the Dock loses: its old lists are back after the restart.
    private var drops: Int
    /// What a restart leaves instead of the lists, from the first one on (a Dock that was reset).
    private var afterRestart: DockLists??
    private var beforeWrite: DockLists?
    /// The Dock stamps a tile without a bundle id with this one, by path key, as the real one does.
    private let stamps: [String: String]
    private let writeFails: Bool

    init(_ lists: DockLists?, drops: Int = 0, afterRestart: DockLists?? = .none, stamps: [String: String] = [:], writeFails: Bool = false) {
        self.lists = lists
        self.drops = drops
        self.afterRestart = afterRestart
        self.stamps = stamps
        self.writeFails = writeFails
    }

    struct WriteFailed: Error {}

    func read() -> DockLists? { reads += 1; return lists }

    func write(_ new: DockLists) throws {
        writes += 1
        if writeFails { throw WriteFailed() }
        beforeWrite = lists
        lists = new
    }

    func restart() {
        restarts += 1
        if drops > 0 { drops -= 1; lists = beforeWrite }
        if let left = afterRestart { lists = left }
        guard var now = lists else { return }
        for i in now.pinned.indices where now.pinned[i].bundleID == nil { now.pinned[i].bundleID = stamps[DockPath.key(now.pinned[i].path)] }
        lists = now
    }

    nonisolated var backend: DockBatchBackend {
        DockBatchBackend(read: { await self.read() }, write: { try await self.write($0) }, restart: { await self.restart() })
    }
}

/// How many are between a read and the end of a restart at once.
actor Gauge {
    private(set) var inside = 0, most = 0
    func enter() { inside += 1; most = max(most, inside) }
    func leave() { inside -= 1 }
}

/// The same numbers for the same seed, on every machine (SplitMix64).
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func roll(_ n: Int) -> Int { Int.random(in: 0..<n, using: &self) }
}

// MARK: - The checks

@main
@MainActor
enum DockBatcherCheck {
    static var passed = 0, failed = 0
    static var folder = URL(fileURLWithPath: "/")
    static var lockCount = 0

    static func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
        if ok { passed += 1; return }
        failed += 1
        fputs("FAIL (line \(line)): \(what())\n", stderr)
    }

    static func equal<T: Equatable>(_ a: T, _ b: T, _ what: String, line: Int = #line) {
        check(a == b, "\(what)\n  is     \(a)\n  wanted \(b)", line: line)
    }

    static func main() async {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--hold-lock" { holdLock(args[2]) }
        let seed = args.count == 3 && args[1] == "--seed" ? UInt64(args[2]) ?? 0 : 20_261_225

        let tempBase: String = {
            if let env = ProcessInfo.processInfo.environment["TMPDIR"], !env.isEmpty {
                var trimmed = env
                while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
                if !trimmed.isEmpty { return trimmed }
            }
            return "/tmp"
        }()
        var name = Array("\(tempBase)/cl-audit-dock-batcher-check.XXXXXX".utf8CString)
        guard mkdtemp(&name) != nil else { fputs("no folder under \(tempBase) (error \(errno))\n", stderr); exit(2) }
        folder = URL(fileURLWithPath: name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }, isDirectory: true)

        paths()
        pins()
        unpins()
        renewals()
        arrangements()
        combined()
        strangers()
        randomBatches(seed: seed)
        quarantineOfLists()
        quarantineOfOne()
        await oneWrite()
        await nothingToDo()
        await droppedWrites()
        await unreadableLists()
        await lockHeld()
        await lockLinks()
        await lockFile()
        await oneAtATime()

        try? FileManager.default.removeItem(at: folder)
        check(!FileManager.default.fileExists(atPath: folder.path), "the temporary folder is gone")
        print("dock_batcher_check: \(passed) passed, \(failed) failed (seed \(seed))")
        exit(failed == 0 ? 0 : 1)
    }

    // MARK: Made-up apps

    static func path(_ n: String) -> String { "/Applications/Example \(n).app" }
    static func id(_ n: String) -> String { "com.example.\(n.lowercased())" }
    static func tile(_ n: String, _ revision: Int = 0) -> DockEntry { DockEntry(bundleID: id(n), path: path(n), revision: revision) }
    static func pin(_ n: String, after: String? = nil) -> DockBatchOperation {
        .pin(bundleID: id(n), path: path(n), afterPath: after.map { $0.isEmpty ? "" : path($0) })
    }
    static func unpin(_ n: String) -> DockBatchOperation { .unpin(bundleID: id(n), path: path(n)) }
    static func renew(_ n: String, _ revision: Int = 1) -> DockBatchOperation { .renew(bundleID: id(n), path: path(n), revision: revision) }
    static func arrange(_ names: String, _ mode: DockClaudeMode = .leave, together: Bool = true) -> DockBatchOperation {
        .arrange(orderedPaths: names.map { path(String($0)) }, claudePath: path("Claude"), claudeMode: mode, iconsTogether: together)
    }
    /// "XAB": three tiles. "*" is the Claude app, "_" a spacer.
    static func dock(_ pinned: String, recent: String = "") -> DockLists {
        func tiles(_ s: String) -> [DockEntry] { s.map { $0 == "*" ? tile("Claude") : $0 == "_" ? DockEntry(path: "") : tile(String($0)) } }
        return DockLists(pinned: tiles(pinned), recent: tiles(recent))
    }
    /// The other way round.
    static func names(_ tiles: [DockEntry]) -> String {
        tiles.map { t in
            let k = DockPath.key(t.path)
            return k.isEmpty ? "_" : k == DockPath.key(path("Claude")) ? "*" : String(k.dropLast(".app".count).last!).uppercased()
        }.joined()
    }

    /// The batch applied, and applied once more: nothing may change then.
    static func apply(_ ops: [DockBatchOperation], _ lists: DockLists, line: Int = #line) -> DockLists {
        let once = DockBatchPlanner.apply(ops, to: lists)
        equal(DockBatchPlanner.apply(ops, to: once), once, "a second time changes nothing: \(ops)", line: line)
        return once
    }
    static func pinned(_ ops: [DockBatchOperation], _ before: String, line: Int = #line) -> String {
        names(apply(ops, dock(before), line: line).pinned)
    }

    // MARK: The planner

    static func paths() {
        let key = DockPath.key("/Applications/Example A.app")
        for same in ["/Applications/Example A.app/", "file:///Applications/Example%20A.app/", "/applications/example a.APP",
                     "/Applications//./Other/../Example A.app", "file:///Applications/Example%20A.app"] {
            equal(DockPath.key(same), key, "\(same) is the same place")
        }
        check(DockPath.key("/Applications/Example B.app") != key, "another app is another place")
        for none in ["", "/", "file:///", "/.."] { equal(DockPath.key(none), "", "\(none) is no place") }
    }

    static func pins() {
        equal(pinned([pin("A")], "XY"), "XYA", "a new pin goes last")
        equal(pinned([pin("A", after: "X")], "XY"), "XAY", "a new pin goes after its neighbour")
        equal(pinned([pin("A", after: "")], "XY"), "AXY", "a new pin goes first")
        equal(pinned([pin("A", after: "Q")], "XY"), "XYA", "a neighbour that is gone: last")
        equal(pinned([pin("A", after: "Y")], "AXY"), "AXY", "a pin that is there stays in its place")
        equal(pinned([pin("A"), pin("A"), pin("A", after: "X")], "XY"), "XAY", "the same app is pinned once")
        equal(pinned([pin("A")], "AXAA"), "AX", "further pins of the same app go")
        equal(pinned([pin("A", after: "X"), pin("B", after: "X")], "XY"), "XABY", "two after one neighbour keep the batch's order")
        equal(pinned([pin("B", after: "A"), pin("A", after: "X")], "XY"), "XABY", "a neighbour pinned later in the batch counts")
        equal(pinned([pin("A", after: "X"), pin("C", after: "A"), pin("B", after: "X")], "XY"), "XACBY", "a pin stays right after its new neighbour")
        equal(pinned([pin("A", after: "B"), pin("B", after: "A")], "XY").sorted(), "ABXY".sorted(), "neighbours in a circle are both pinned")
        equal(apply([pin("A")], dock("X", recent: "A")).recent, dock("A").pinned, "a pin leaves the recent apps alone")

        let moved = DockEntry(bundleID: id("A"), path: "/Applications/Example Old.app", revision: 4)
        equal(apply([pin("A")], DockLists(pinned: [tile("X"), moved, tile("Y")])).pinned, [tile("X"), tile("A", 4), tile("Y")],
              "a renamed app's pin follows it in its place")
        let unstamped = DockLists(pinned: [DockEntry(path: "file:///Applications/Example%20A.app/")])
        equal(apply([pin("A")], unstamped), unstamped, "a tile without a bundle id is known by its path and not rewritten")
        equal(apply([.pin(bundleID: nil, path: path("A"), afterPath: nil)], dock("XA")), dock("XA"), "and so is an operation without one")
        equal(apply([.pin(bundleID: id("A"), path: "", afterPath: nil)], dock("X")), dock("X"), "an app without a place can't be pinned")
        equal(apply([pin("A")], DockLists(pinned: [DockEntry(bundleID: id("Q"), path: path("A")), tile("X"), tile("A")])).pinned, [tile("X"), tile("A")],
              "of two tiles at its path, the one with its bundle id stays")
        // two renamed at once, each to the other's old name
        let swap: [DockBatchOperation] = [.pin(bundleID: id("A"), path: path("B"), afterPath: nil), .pin(bundleID: id("B"), path: path("A"), afterPath: nil)]
        equal(apply(swap, dock("AXB")).pinned,
              [DockEntry(bundleID: id("A"), path: path("B")), tile("X"), DockEntry(bundleID: id("B"), path: path("A"))], "two apps swap names")
        // B moved on to C's name, then A took B's
        let chain: [DockBatchOperation] = [pin("B"), .pin(bundleID: id("B"), path: path("C"), afterPath: nil), .pin(bundleID: id("A"), path: path("B"), afterPath: nil)]
        equal(apply(chain, dock("AXB")).pinned,
              [DockEntry(bundleID: id("A"), path: path("B")), tile("X"), DockEntry(bundleID: id("B"), path: path("C"))], "a name that was passed on")
    }

    static func unpins() {
        equal(apply([unpin("A")], dock("XAYA", recent: "AZ")), dock("XY", recent: "Z"), "unpinned: every pin and the recent entry")
        equal(apply([unpin("A")], dock("XY", recent: "Z")), dock("XY", recent: "Z"), "nothing to unpin")
        let old = DockLists(pinned: [tile("X"), DockEntry(bundleID: id("A"), path: "/Applications/Example Old.app")])
        equal(apply([unpin("A")], old), dock("X"), "unpinned wherever its tile points")
        equal(apply([unpin("A")], DockLists(pinned: [DockEntry(path: path("A")), tile("X")])), dock("X"), "unpinned by its path")
        equal(pinned([pin("A"), unpin("A")], "X"), "X", "pinned, then unpinned: out")
        equal(pinned([pin("A"), unpin("A")], "AX"), "X", "pinned, then unpinned: out, when it was in")
        equal(pinned([unpin("A"), pin("A")], "X"), "XA", "unpinned, then pinned: in")
        equal(pinned([unpin("A"), pin("A", after: "Y")], "AXY"), "AXY", "unpinned, then pinned again: nothing changed")
        equal(pinned([unpin("X"), pin("A", after: "X")], "XY"), "AY", "a pin takes the place after one that goes")
        equal(pinned([unpin("A"), pin("A", after: "X"), unpin("X")], "XY"), "AY", "and does so whatever the order")
    }

    static func renewals() {
        equal(apply([renew("A")], dock("XAY")).pinned, [tile("X"), tile("A", 1), tile("Y")], "renewed in place")
        equal(apply([renew("A", 5), renew("A", 3)], dock("A")).pinned, [tile("A", 5)], "the newest picture wins, in any order")
        equal(apply([renew("A", 2)], DockLists(pinned: [tile("A", 7)])).pinned, [tile("A", 7)], "an older picture never comes back")
        equal(apply([.renew(bundleID: id("A"), path: path("A"))], dock("A")).pinned, [tile("A", 1)], "the first renewal needs no number")
        equal(apply([renew("A")], dock("X")), dock("X"), "an app that isn't pinned isn't pinned by renewing it")
        equal(apply([unpin("A"), renew("A")], dock("XA")), dock("X"), "nor kept by it")
        equal(apply([renew("A", 2), pin("A")], dock("X")).pinned, [tile("X"), tile("A", 2)], "pinned and renewed at once")
        equal(apply([renew("A", 2), arrange("A")], dock("X")).pinned, [tile("X"), tile("A", 2)], "arranged and renewed at once")
        let next = DockBatchPlanner.apply([renew("A", 2)], to: apply([renew("A", 1)], dock("A")))
        equal(next.pinned, [tile("A", 2)], "the next picture renews it again")
    }

    static func arrangements() {
        equal(pinned([arrange("AB", .one)], "XBYAZ*"), "X*ABYZ", "together, where the first was, Claude before them")
        equal(pinned([arrange("AB", .one)], "X*YBA"), "X*ABY", "Claude's place counts")
        equal(pinned([arrange("AB", .one)], "X*A*B*"), "X*AB", "one Claude pin")
        equal(pinned([arrange("AB", .one)], "XY"), "XY*AB", "what is missing is pinned")
        equal(pinned([arrange("AB", .none)], "X*YAB"), "XABY", "no Claude pin")
        equal(pinned([arrange("AB", .leave)], "*XB*A"), "*XAB*", "Claude left alone")
        equal(pinned([arrange("AB", .one, together: false)], "XB*YA*"), "XB*YA", "icons left alone, one Claude pin")
        equal(pinned([arrange("AB", .one, together: false)], "XB"), "XB*", "icons left alone, Claude pinned")
        equal(pinned([arrange("AB", .none, together: false)], "XB*YA*"), "XBYA", "icons left alone, no Claude pin")
        equal(pinned([arrange("AB", .leave, together: false)], "X*B*YA"), "X*B*YA", "both left alone")
        equal(pinned([arrange("ABAB")], "BXA"), "ABX", "an app named twice is pinned once")
        equal(pinned([arrange("")], "XAB"), "XAB", "nothing to order")
        equal(pinned([.arrange(orderedPaths: [path("A")], claudePath: nil, claudeMode: .one, iconsTogether: true)], "XA"), "XA", "no Claude app on this Mac")
        equal(pinned([arrange("ABC"), arrange("CB")], "XABC"), "XACB", "the last arrangement stands")
        equal(pinned([arrange("AB"), unpin("A")], "XAB"), "XB", "unpinned after it was arranged")
        equal(pinned([unpin("A"), arrange("AB")], "XBA"), "XAB", "arranged after it was unpinned")
        equal(pinned([arrange("A", .one), unpin("Claude")], "X*A"), "XA", "Claude unpinned after it was arranged")
        equal(pinned([arrange("A", .none), pin("Claude")], "XA"), "XA*", "Claude pinned after it was arranged away")
        equal(pinned([pin("Claude", after: ""), arrange("A", .none)], "XA"), "XA", "Claude arranged away after it was pinned")
        let renamed: DockBatchOperation = .pin(bundleID: id("A"), path: path("C"), afterPath: nil)
        equal(pinned([pin("A"), renamed, arrange("BA")], "AXB"), "BCX", "an arrangement follows a renamed app")
    }

    static func combined() {
        let ops = [pin("D", after: "X"), unpin("B"), renew("A", 3), arrange("CAD", .one)]
        let out = apply(ops, dock("XBYA*Z", recent: "BQ"))
        equal(out.pinned, [tile("X"), tile("Claude"), tile("C").bare, tile("A", 3), tile("D"), tile("Y"), tile("Z")], "everything at once")
        equal(out.recent, [tile("Q")], "and in the recent apps")
        equal(apply([], dock("XA", recent: "B")), dock("XA", recent: "B"), "an empty batch")
    }

    static func strangers() {
        // spacers and an app pinned twice belong to nobody here
        let ops = [pin("A", after: "X"), unpin("B"), renew("C"), arrange("CA", .one)]
        equal(pinned(ops, "_XYX_BC*_"), "_X*CAYX__", "spacers and doubles of other apps stay, in their order")
        equal(apply(ops, dock("XC*A", recent: "XBX_")).recent, dock("XX_").pinned, "in the recent apps too")
        equal(apply([.unpin(bundleID: id("A"), path: "")], dock("_A_", recent: "_")), dock("__", recent: "_"), "an app without a path isn't every spacer")
        let same = DockEntry(bundleID: "com.example.other", path: "/Applications/Example Else.app", revision: 9)
        equal(apply(ops, DockLists(pinned: [same])).pinned.first, same, "another app's tile is the same, revision and all")
    }

    /// Batches of 0 to 30 over few apps, so they contradict each other: bundle ids left out, apps at each other's paths.
    static func randomBatches(seed: UInt64) {
        let ours = Array("ABCDE").map(String.init), others = Array("XYZ_").map(String.init)
        var notTwice = 0, lost = 0, doubled = 0, wrong = 0, runs = 0
        func complain(_ count: inout Int, _ run: Int, _ what: String, _ ops: [DockBatchOperation], _ lists: DockLists) {
            count += 1
            if count == 1 { fputs("seed \(seed), run \(run): \(what)\n  ops   \(ops)\n  lists \(lists)\n", stderr) }
        }
        for run in 0..<20_000 {
            var dice = Dice(state: seed &+ UInt64(run) &* 7919)
            let tidy = run % 2 == 0             // every app at its own path, with its id
            func some(_ dice: inout Dice) -> (String?, String) {
                let a = ours[dice.roll(5)]
                return tidy ? (id(a), path(a)) : (dice.roll(4) == 0 ? nil : id(a), path(ours[dice.roll(5)]))
            }
            func list(_ dice: inout Dice) -> [DockEntry] {
                (0..<dice.roll(12)).map { _ in
                    if dice.roll(2) == 0 { return dock(others[dice.roll(4)]).pinned[0] }
                    if dice.roll(8) == 0 { return tile("Claude") }
                    let (i, p) = some(&dice)
                    return DockEntry(bundleID: i, path: p, revision: dice.roll(3))
                }
            }
            let lists = DockLists(pinned: list(&dice), recent: list(&dice))
            let ops: [DockBatchOperation] = (0..<dice.roll(31)).map { _ in
                let (i, p) = some(&dice)
                switch dice.roll(10) {
                case 0...3:
                    let after = [nil, "", path("X"), path("Claude"), path(ours[dice.roll(5)])][dice.roll(5)]
                    return .pin(bundleID: i, path: p, afterPath: after)
                case 4...6: return .unpin(bundleID: i, path: p)
                case 7, 8: return .renew(bundleID: i, path: p, revision: dice.roll(4))
                default:
                    return .arrange(orderedPaths: (0..<dice.roll(6)).map { _ in path(ours[dice.roll(5)]) }, claudePath: path("Claude"),
                                    claudeMode: DockClaudeMode.allCases[dice.roll(3)], iconsTogether: dice.roll(2) == 0)
                }
            }
            runs += 1
            let once = DockBatchPlanner.apply(ops, to: lists)
            if DockBatchPlanner.apply(ops, to: once) != once { complain(&notTwice, run, "a second time changed the lists", ops, lists) }
            func strange(_ l: [DockEntry]) -> [DockEntry] { l.filter { "XYZ_".contains(names([$0])) } }
            if strange(once.pinned) != strange(lists.pinned) || strange(once.recent) != strange(lists.recent) {
                complain(&lost, run, "another app's tile was touched", ops, lists)
            }
            guard tidy else { continue }
            // the last word on each app, found the simple way
            for a in ours {
                var said: Bool?, named = false
                let lastArrange = ops.lastIndex { if case .arrange = $0 { return true } else { return false } }
                for (i, op) in ops.enumerated() {
                    switch op {
                    case .pin(_, let p, _) where p == path(a): said = true; named = true
                    case .unpin(_, let p) where p == path(a): said = false; named = true
                    case .renew(_, let p, _) where p == path(a): named = true
                    case .arrange(let order, _, _, let together) where i == lastArrange && together && order.contains(path(a)): said = true; named = true
                    default: break
                    }
                }
                let count = once.pinned.filter { $0.path == path(a) }.count, before = lists.pinned.filter { $0.path == path(a) }.count
                if count != (said.map { $0 ? 1 : 0 } ?? (named ? min(before, 1) : before)) { complain(&doubled, run, "\(a) is pinned \(count) times", ops, lists) }
                let tokens = ops.compactMap { op -> Int? in if case .renew(_, let p, let r) = op, p == path(a) { return r } else { return nil } }
                if let newest = tokens.max(), once.pinned.contains(where: { $0.path == path(a) && $0.revision < newest }) {
                    complain(&wrong, run, "\(a) has an old picture", ops, lists)
                }
            }
        }
        equal(runs, 20_000, "every random batch ran")
        equal(notTwice, 0, "random batches that change something the second time (seed \(seed))")
        equal(lost, 0, "random batches that touch another app (seed \(seed))")
        equal(doubled, 0, "random batches that leave an app pinned other than asked (seed \(seed))")
        equal(wrong, 0, "random batches that leave an old picture (seed \(seed))")
    }

    // MARK: The quarantine

    static func icon(_ n: String, hidden: Bool = false, settled: Bool = true) -> DockVanishQuarantine.Icon {
        .init(id: n, bundleID: id(n), path: path(n), hidden: hidden, settled: settled)
    }

    static func quarantineOfLists() {
        let abc = [icon("A"), icon("B"), icon("C")]
        var q = DockVanishQuarantine()
        equal(q.observe(dock("XABC").pinned, icons: abc), [], "all there: nothing to say")
        for _ in 0..<5 {
            equal(q.observe(nil, icons: abc), [.quarantined(.unreadableOrEmpty)], "a list that can't be read, however often")
            equal(q.observe([], icons: abc), [.quarantined(.unreadableOrEmpty)], "an empty list, however often")
            equal(q.observe(dock("XA").pinned, icons: abc), [.quarantined(.massDisappearance(count: 2))], "two gone at once, however often")
            equal(q.observe(dock("X").pinned, icons: abc), [.quarantined(.massDisappearance(count: 3))], "three gone at once, however often")
        }
        equal(q.observe(nil, icons: [icon("A", hidden: true)]), [], "no icon is expected in a list that can't be read")
        equal(q.observe([], icons: []), [], "no icon at all")

        // a look that proves nothing starts the count over
        for (what, look) in [("unreadable", nil), ("empty", []), ("several gone", dock("X").pinned)] as [(String, [DockEntry]?)] {
            var q = DockVanishQuarantine()
            equal(q.observe(dock("XBC").pinned, icons: abc), [], "\(what): A is gone, first look")
            check(q.looks == 1 && q.missing == "A", "\(what): counted")
            check(q.observe(look, icons: abc).count == 1, "\(what): quarantined")
            check(q.looks == 0 && q.missing == nil, "\(what): the count starts over")
            equal(q.observe(dock("XBC").pinned, icons: abc), [], "\(what): first look again")
            equal(q.observe(dock("XBC").pinned, icons: abc), [.confirmedRemoved("A")], "\(what): second look")
        }
        var r = DockVanishQuarantine()
        equal(r.observe(dock("XH").pinned, icons: abc + [icon("H", hidden: true)]), [.quarantined(.massDisappearance(count: 3))],
              "a quarantined look says nothing else, not even what came back")
    }

    static func quarantineOfOne() {
        let ab = [icon("A"), icon("B")], onlyB = dock("XB").pinned, onlyA = dock("XA").pinned, both = dock("XAB").pinned
        var q = DockVanishQuarantine()
        equal(q.observe(onlyB, icons: ab), [], "one look isn't enough")
        equal(q.observe(onlyB, icons: ab), [.confirmedRemoved("A")], "two are")
        equal(q.observe(onlyB, icons: ab), [.confirmedRemoved("A")], "said again until it is hidden")
        equal(q.observe(onlyB, icons: [icon("A", hidden: true), icon("B")]), [], "hidden: done")
        equal(q.observe(both, icons: [icon("A", hidden: true), icon("B")]), [.confirmedPresent("A")], "put back into the Dock")
        equal(q.observe(both, icons: [icon("A", hidden: true, settled: false), icon("B")]), [], "being taken out by cl_audit itself")

        q = DockVanishQuarantine()
        equal(q.observe(onlyB, icons: ab), [], "gone")
        equal(q.observe(both, icons: ab), [], "back")
        equal(q.observe(onlyB, icons: ab), [], "gone again: the first look")
        equal(q.observe(onlyA, icons: ab), [], "another one gone instead: its first look")
        equal(q.observe(onlyA, icons: ab), [.confirmedRemoved("B")], "and its second")

        q = DockVanishQuarantine()
        let busyA = [icon("A", settled: false), icon("B")]
        equal(q.observe(onlyB, icons: ab), [], "gone")
        equal(q.observe(onlyB, icons: busyA), [], "being changed: no wish of anybody's")
        equal(q.observe(onlyB, icons: ab), [], "settled again: the first look")
        equal(q.observe(onlyB, icons: ab), [.confirmedRemoved("A")], "the second")

        q = DockVanishQuarantine()
        for _ in 0..<4 { equal(q.observe(dock("X").pinned, icons: busyA), [], "B gone while A is being changed: the look doesn't count") }
        equal(q.observe(onlyA, icons: ab), [], "A is back: B's first look")
        equal(q.observe(onlyA, icons: ab), [.confirmedRemoved("B")], "B's second")

        q = DockVanishQuarantine()
        let renamed = [DockEntry(bundleID: id("A"), path: "/Applications/Example Old.app"), DockEntry(path: path("B"))]
        for _ in 0..<3 { equal(q.observe(renamed, icons: ab), [], "there by its bundle id, or by its path") }
        for _ in 0..<2 { _ = q.observe(onlyB, icons: ab + ab) }
        equal(q.missing, "A", "an icon given twice is one icon")
        q = DockVanishQuarantine()
        let nameless = DockVanishQuarantine.Icon(id: "A", bundleID: "", path: path("A")), other = [tile("X"), DockEntry(bundleID: "", path: path("Y"))]
        equal((0..<2).map { _ in q.observe(other, icons: [nameless]) }, [[], [.confirmedRemoved("A")]], "an empty bundle id is nobody's")
        equal(q.observe([DockEntry(bundleID: "", path: path("A"))], icons: [nameless]), [], "and the path still counts")
        equal(DockVanishQuarantine(requiredLooks: 0).requiredLooks, 2, "never fewer than two looks")
        q = DockVanishQuarantine(requiredLooks: 3)
        equal((0..<3).map { _ in q.observe(onlyB, icons: ab).count }, [0, 0, 1], "or more, when asked")
    }

    // MARK: The reconciler

    static func newLock() -> URL { lockCount += 1; return folder.appendingPathComponent("dock-\(lockCount).lock") }

    static func run(_ dock: MockDock, _ ops: [DockBatchOperation], lock: URL? = nil, wait: TimeInterval = 5,
                    attempts: Int = 3) async -> Result<DockBatchOutcome, any Error> {
        let r = DockBatchReconciler(backend: dock.backend, lockURL: lock ?? newLock(), lockTimeout: wait, maxAttempts: attempts)
        do { return .success(try await r.reconcile(ops)) } catch { return .failure(error) }
    }
    static func error(_ r: Result<DockBatchOutcome, any Error>) -> DockBatchError? {
        if case .failure(let e) = r { return e as? DockBatchError } else { return nil }
    }
    static func outcome(_ r: Result<DockBatchOutcome, any Error>) -> DockBatchOutcome? { try? r.get() }
    static func counts(_ dock: MockDock) async -> [Int] { [await dock.writes, await dock.restarts] }

    static func oneWrite() async {
        for n in 1...30 {
            let ops: [DockBatchOperation] = (0..<n).map { i in
                let app = String(UnicodeScalar(UInt8(65 + i / 4 % 8)))      // A to H
                switch i % 4 {
                case 0: return pin(app, after: "X")
                case 1: return renew(app, i)
                case 2: return i % 8 == 2 ? unpin(app) : pin(app)
                default: return arrange("BDFH", .one)
                }
            }
            let mock = MockDock(dock("XCY*", recent: "AZ")), out = outcome(await run(mock, ops))
            equal(await counts(mock), [1, 1], "\(n) operations: one write, one restart")
            equal(out, DockBatchOutcome(lists: DockBatchPlanner.apply(ops, to: dock("XCY*", recent: "AZ")), writes: 1, restarts: 1), "\(n) operations: the outcome")
            _ = await run(mock, ops)
            equal(await counts(mock), [1, 1], "\(n) operations again: nothing more")
        }
    }

    static func nothingToDo() async {
        let there = dock("X*ABY", recent: "Z"), mock = MockDock(there)
        for ops in [[], [pin("A")], [unpin("Q")], [renew("A", 0)], [arrange("AB", .one)], [pin("B"), unpin("Q"), renew("Q"), arrange("AB", .one)]] {
            equal(outcome(await run(mock, ops)), DockBatchOutcome(lists: there, writes: 0, restarts: 0), "already so: \(ops)")
        }
        equal(await counts(mock), [0, 0], "no write, no restart")
        // the Dock stamps a new tile with its bundle id: that isn't a change it lost
        let stamping = MockDock(dock("X"), stamps: [DockPath.key(path("A")): id("A")])
        equal(outcome(await run(stamping, [arrange("A")]))?.lists, dock("XA"), "a tile the Dock stamped is kept")
        equal(await counts(stamping), [1, 1], "with one write")
    }

    static func droppedWrites() async {
        let ops = [pin("A", after: "X"), unpin("B"), renew("A", 2)], after = DockLists(pinned: [tile("X"), tile("A", 2), tile("Y")])
        for drops in 0...2 {
            let mock = MockDock(dock("XYB"), drops: drops)
            equal(outcome(await run(mock, ops)), DockBatchOutcome(lists: after, writes: drops + 1, restarts: drops + 1), "dropped \(drops) times, then kept")
        }
        for most in 1...4 {
            let mock = MockDock(dock("XYB"), drops: 99)
            equal(error(await run(mock, ops, attempts: most)), .changeDropped(attempts: most), "dropped every time")
            equal(await counts(mock), [most, most], "after \(most) attempts, no more")
            equal(await mock.lists, dock("XYB"), "and the Dock is as it was")
        }
        let first = MockDock(dock(""), drops: 1)
        equal(outcome(await run(first, [pin("A")]))?.writes, 2, "a drop in a Dock that had no pins is written again")
        let none = MockDock(dock("X"), drops: 99)
        equal(error(await run(none, [pin("A")], attempts: 0)), .changeDropped(attempts: 1), "at least one attempt")
    }

    static func unreadableLists() async {
        let mock = MockDock(nil)
        equal(error(await run(mock, [pin("A")])), .unreadable(afterWrites: 0), "lists that can't be read")
        equal(await counts(mock), [0, 0], "aren't written")
        let gone = MockDock(dock("XY"), afterRestart: .some(nil))
        equal(error(await run(gone, [pin("A")])), .unreadable(afterWrites: 1), "not readable after the restart")
        equal(await counts(gone), [1, 1], "aren't written again")
        let reset = MockDock(dock("XY"), afterRestart: .some(dock("")))
        equal(error(await run(reset, [pin("A")])), .unreadable(afterWrites: 1), "a Dock that was reset by the restart")
        equal(await counts(reset), [1, 1], "isn't given a list without the other apps")
        // also when the batch asks nothing (more) of an empty list
        for (what, before, left, op) in [
            ("unpinned", dock("XA"), dock(""), unpin("A")),
            ("unpinned, still in the recent apps", dock("XA", recent: "A"), dock("", recent: "A"), unpin("A")),
            ("renewed", dock("XA"), dock(""), renew("A", 2)),
            ("arranged, no Claude pin", dock("X*A"), dock(""), arrange("A", .none, together: false)),
        ] {
            let mock = MockDock(before, afterRestart: .some(left))
            equal(error(await run(mock, [op])), .unreadable(afterWrites: 1), "\(what): a Dock that was reset is no success")
            equal(await counts(mock), [1, 1], "\(what): and isn't written again")
        }
        let last = MockDock(dock("A"))
        equal(outcome(await run(last, [unpin("A")]))?.lists, dock(""), "the only pin may go, though")

        let failing = MockDock(dock("X"), writeFails: true), lock = newLock()
        if case .failure(let e) = await run(failing, [pin("A")], lock: lock) { check(e is MockDock.WriteFailed, "a write's own error comes through") }
        else { check(false, "a write that fails isn't a success") }
        equal(await counts(failing), [1, 0], "and nothing is restarted")
        equal(outcome(await run(MockDock(dock("X")), [pin("A")], lock: lock, wait: 0))?.writes, 1, "the lock is free after an error")

        let cancelled = MockDock(dock("X")), held = newLock(), fd = open(held.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        check(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0, "a lock to wait for")
        let task = Task { await run(cancelled, [pin("A")], lock: held, wait: 30) }
        try? await Task.sleep(for: .milliseconds(60))
        task.cancel()
        if case .failure(let e) = await task.value { check(e is CancellationError, "cancelled while it waits") } else { check(false, "cancelled, not done") }
        close(fd)
        equal(await counts(cancelled), [0, 0], "and nothing was written")
        var late = cancelled.backend
        late.read = { withUnsafeCurrentTask { $0?.cancel() }; return await cancelled.read() }
        let one = DockBatchReconciler(backend: late, lockURL: held)
        let result = await Task { () -> Bool in do { try await one.reconcile([pin("A")]); return false } catch { return error is CancellationError } }.value
        check(result, "cancelled while it reads")
        equal(await counts(cancelled), [0, 0], "and nothing was written then either")
    }

    // MARK: The lock

    static func lockHeld() async {
        // by another process: this program again, as its helper
        let lock = newLock(), helper = Process(), say = Pipe(), hear = Pipe()
        helper.executableURL = Bundle.main.executableURL
        helper.arguments = ["--hold-lock", lock.path]
        helper.standardInput = say
        helper.standardOutput = hear
        do { try helper.run() } catch { check(false, "the helper doesn't start: \(error)"); return }
        equal(String(decoding: hear.fileHandleForReading.availableData, as: UTF8.self), "held\n", "another process has the lock")
        let mock = MockDock(dock("X")), clock = ContinuousClock(), start = clock.now
        equal(error(await run(mock, [pin("A")], lock: lock, wait: 0.3)), .lockTimeout, "it stays locked: no change")
        let took = clock.now - start
        check(took >= .milliseconds(300) && took < .seconds(5), "it waited as long as told: \(took)")
        equal(error(await run(mock, [pin("A")], lock: lock, wait: 0)), .lockTimeout, "without waiting, too")
        equal(error(await run(mock, [pin("A")], lock: lock, wait: -.infinity)), .lockTimeout, "a senseless wait is none")
        equal(await mock.reads, 0, "nothing was read")
        equal(await counts(mock), [0, 0], "nothing was written without the lock")

        // let go while someone waits
        let waiting = Task { await run(mock, [pin("A")], lock: lock, wait: 20) }
        try? await Task.sleep(for: .milliseconds(60))
        equal(await counts(mock), [0, 0], "still waiting")
        try? say.fileHandleForWriting.close()
        equal(outcome(await waiting.value)?.lists, dock("XA"), "done once the lock is free")
        helper.waitUntilExit()
        equal(helper.terminationStatus, 0, "the helper ended")
    }

    nonisolated static func holdLock(_ path: String) -> Never {
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { exit(3) }
        FileHandle.standardOutput.write(Data("held\n".utf8))
        _ = FileHandle.standardInput.readDataToEndOfFile()
        exit(0)
    }

    static func lockLinks() async {
        let files = FileManager.default, mock = MockDock(dock("X"))
        let real = folder.appendingPathComponent("real", isDirectory: true), target = real.appendingPathComponent("target.lock")
        try? files.createDirectory(at: real, withIntermediateDirectories: false)
        check(files.createFile(atPath: target.path, contents: Data("as it was".utf8)), "a file to link to")

        let link = folder.appendingPathComponent("link.lock"), dangling = folder.appendingPathComponent("dangling.lock")
        let nowhere = folder.appendingPathComponent("nowhere"), linkedFolder = folder.appendingPathComponent("linked")
        symlink(target.path, link.path)
        symlink(nowhere.path, dangling.path)
        symlink(real.path, linkedFolder.path)
        equal(error(await run(mock, [pin("A")], lock: link)), .symlinkRefused, "a lock file that is a link")
        equal(error(await run(mock, [pin("A")], lock: dangling)), .symlinkRefused, "a link to nothing")
        check(!files.fileExists(atPath: nowhere.path), "and nothing was made there")
        equal(error(await run(mock, [pin("A")], lock: linkedFolder.appendingPathComponent("new.lock"))), .symlinkRefused, "a folder that is a link")
        check(!files.fileExists(atPath: real.appendingPathComponent("new.lock").path), "and no file was made through it")
        equal(files.contents(atPath: target.path), Data("as it was".utf8), "the file behind the link is as it was")

        // however the path is spelled: the link is seen, and a real folder is none
        let sub = real.appendingPathComponent("sub", isDirectory: true)
        try? files.createDirectory(at: sub, withIntermediateDirectories: false)
        func inside() -> [String] { ((try? files.subpathsOfDirectory(atPath: real.path)) ?? []).sorted() }
        equal(inside(), ["sub", "target.lock"], "a real folder in the real one")
        let spellings = ["//new.lock", "/./new.lock", "/sub/../new.lock", "/sub/..//./new.lock", "/\u{301}new.lock"]
        // (a lock file that is there already: only then does Foundation resolve the link in a path with "..")
        for rest in ["/", "/.", "/sub/../target.lock", "/sub/..//./target.lock"] + spellings {
            let lock = URL(fileURLWithPath: linkedFolder.path + rest)
            equal(error(await run(mock, [pin("A")], lock: lock)), .symlinkRefused, "linked\(rest): a link")
            equal(inside(), ["sub", "target.lock"], "linked\(rest): and nothing was made through it")
        }
        for rest in spellings {
            let lock = URL(fileURLWithPath: real.path + rest), name = rest.hasSuffix("/new.lock") ? "new.lock" : "\u{301}new.lock"
            equal(outcome(await run(MockDock(dock("X")), [pin("A")], lock: lock))?.writes, 1, "real\(rest): no link")
            check(unlink(real.path + "/" + name) == 0, "real\(rest): its lock file is in the real folder")
            equal(inside(), ["sub", "target.lock"], "real\(rest): and nowhere else")
        }
        for (none, code) in [("file:///", EISDIR), ("file:///..", EISDIR), ("dock:", EINVAL), ("..", EINVAL)] {
            guard let lock = URL(string: none) else { check(false, "\(none) is a URL"); continue }
            equal(error(await run(mock, [pin("A")], lock: lock)), .lockUnavailable(code), "\(none) names no file")
        }

        equal(error(await run(mock, [pin("A")], lock: real)), .lockUnavailable(EISDIR), "a folder in the lock's place")
        equal(error(await run(mock, [pin("A")], lock: target.appendingPathComponent("x.lock"))), .lockUnavailable(ENOTDIR), "a file in the folder's place")
        let pipe = newLock()
        check(mkfifo(pipe.path, 0o600) == 0, "a pipe to try")
        equal(error(await run(mock, [pin("A")], lock: pipe)), .lockUnavailable(EFTYPE), "a pipe in the lock's place")
        equal(await mock.reads, 0, "nothing was read")
        equal(await counts(mock), [0, 0], "nothing was written in any of these")
    }

    static func lockFile() async {
        func mode(_ url: URL) -> mode_t { var st = stat(); return lstat(url.path, &st) == 0 ? st.st_mode & 0o777 : 0 }
        let new = folder.appendingPathComponent("made/for/it/dock.lock")
        equal(outcome(await run(MockDock(dock("X")), [pin("A")], lock: new))?.writes, 1, "a folder that is missing is made")
        equal(mode(new), 0o600, "the lock file is its owner's alone")
        equal(mode(new.deletingLastPathComponent()), 0o700, "and so is the folder")
        let wide = newLock()
        FileManager.default.createFile(atPath: wide.path, contents: nil, attributes: [.posixPermissions: 0o644])
        equal(outcome(await run(MockDock(dock("X")), [pin("A")], lock: wide))?.writes, 1, "a lock file that was there")
        equal(mode(wide), 0o600, "is its owner's alone now")
        check(FileManager.default.fileExists(atPath: wide.path), "the lock file stays")

        // the file is replaced while someone waits for it, and the new one is locked: the old one's lock is worth nothing
        let old = open(wide.path, O_RDWR | O_CLOEXEC)
        check(old >= 0 && flock(old, LOCK_EX | LOCK_NB) == 0, "a lock to wait for")
        let mock = MockDock(dock("X")), waiting = Task { await run(mock, [pin("A")], lock: wide, wait: 1) }
        try? await Task.sleep(for: .milliseconds(100))
        unlink(wide.path)
        let next = open(wide.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        check(next >= 0 && flock(next, LOCK_EX | LOCK_NB) == 0, "a new file, locked")
        close(old)
        equal(error(await waiting.value), .lockTimeout, "the lock of a file that was replaced isn't enough")
        equal(await counts(mock), [0, 0], "and nothing was written")
        close(next)
    }

    /// Many batches at once, through one reconciler and through several: each finds what the one before it left.
    static func oneAtATime() async {
        let mock = MockDock(dock("X")), gauge = Gauge(), lock = newLock()
        let backend = DockBatchBackend(
            read: { let l = await mock.read(); await gauge.enter(); await Task.yield(); await gauge.leave(); return l },
            write: { await gauge.enter(); try await Task.sleep(for: .milliseconds(5)); try await mock.write($0) },
            restart: { await mock.restart(); await gauge.leave() })
        let shared = DockBatchReconciler(backend: backend, lockURL: lock, lockTimeout: 30)
        let writes = await withTaskGroup(of: Int?.self) { group in
            for (i, name) in "ABCDEFGH".enumerated() {
                let op = pin(String(name)), one = i % 2 == 0 ? shared : DockBatchReconciler(backend: backend, lockURL: lock, lockTimeout: 30)
                group.addTask { try? await one.reconcile([op]).writes }
            }
            var all: [Int?] = []
            for await w in group { all.append(w) }
            return all
        }
        equal(writes, Array(repeating: 1, count: 8), "eight at once: one write each")
        equal(await gauge.most, 1, "never two inside")
        equal(names((await mock.lists)?.pinned ?? []).sorted(), "XABCDEFGH".sorted(), "none lost another's change")
    }
}

private extension DockEntry {
    /// As it is when only a path was given for it.
    var bare: DockEntry { DockEntry(path: path, revision: revision) }
}
