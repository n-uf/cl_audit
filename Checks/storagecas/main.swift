// Backups kept by their contents (Sources/BackupCAS.swift), which of them may go (Sources/BackupRetention.swift), the billing journal put
// away by month (Sources/JournalRotation.swift) and the page that shows it all (Modules/audit_ui/StorageInspectorView.swift), on made-up
// folders with real APFS clones. Much of it is random: the seed is printed, and `cl_audit-checks-storagecas <seed>` runs the same again.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/storagecas/home (Checks/run.sh sets and guards it). The real data folder
// is never looked at, and the Trash is a folder of this home. The home must be on an APFS volume.
import AppKit
import CryptoKit
import Foundation
import os
import ProfileCore
import SafeFS
import SwiftUI
@testable import CLUI
@testable import audit_ui

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/storagecas/home") else { print("refusing: HOME is \(home)"); exit(2) }
let tally = OSAllocatedUnfairLock(initialState: (passed: 0, failed: 0))
@Sendable func check(_ ok: Bool, _ what: String, line: Int = #line) {
    tally.withLock {
        if ok { $0.passed += 1; print("ok: \(what)") } else { $0.failed += 1; print("FAIL (line \(line)): \(what)") }
    }
}
/// One of many of a kind: said only when it is wrong, and counted by its caller.
@Sendable func hold(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) -> Bool {
    if !ok {
        let said = what()      // (made before the lock: it isn't called inside one)
        tally.withLock { $0.failed += 1; print("FAIL (line \(line)): \(said)") }
    }
    return ok
}
/// What `body` threw, nil for nothing.
@Sendable func thrown(_ body: () throws -> Void) -> CASError? {
    do { try body(); return nil } catch let e as CASError { return e } catch { return .failed("\(error)", 0) }
}
func damaged(_ e: CASError?) -> Bool { if case .damaged = e { return true }; return false }
func refused(_ e: CASError?) -> Bool { if case .refused = e { return true }; return false }

struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
let seed = CommandLine.arguments.dropFirst().first.flatMap { UInt64($0) } ?? UInt64.random(in: 1...999_999)
print("seed \(seed)")
var rng = Random(state: seed)

// (computed and nonisolated, so the functions below that are on no actor can use it)
nonisolated var fm: FileManager { .default }
let mb = 1 << 20
func dir(_ p: String) -> String { let d = home + "/" + p; try! fm.createDirectory(atPath: d, withIntermediateDirectories: true); return d }
func put(_ p: String, _ d: Data, mode: mode_t = 0o600) {
    try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    let fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
    guard fd >= 0 else { fatalError("can't write \(p)") }
    defer { close(fd) }
    try! BackupCAS.write(fd, d)
    guard fchmod(fd, mode) == 0, fsync(fd) == 0 else { fatalError("can't write \(p)") }
}
@Sendable func append(_ p: String, _ d: Data) {
    let fd = open(p, O_WRONLY | O_APPEND)
    guard fd >= 0 else { fatalError("can't append to \(p)") }
    defer { close(fd) }
    try! BackupCAS.write(fd, d)
}
@Sendable func bytes(_ p: String) -> Data { fm.contents(atPath: p) ?? Data() }
func noise(_ n: Int) -> Data { var d = Data(count: n); if n > 0 { d.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, n) } }; return d }
/// Lines as a transcript has them: they compress, and no two are the same.
@Sendable func transcript(_ size: Int, _ r: inout Random) -> Data {
    var out = Data(capacity: size + 400)
    while out.count < size {
        let words = (0..<Int.random(in: 2...30, using: &r)).map { _ in ["read", "write", "the", "file", "and", "then", "look", "again"].randomElement(using: &r)! }
        out += Data("{\"n\":\(r.next()),\"text\":\"\(words.joined(separator: " "))\"}\n".utf8)
    }
    return out
}
/// Changes one byte of a file in place, whatever its mode.
@MainActor func flip(_ p: String, at offset: Int? = nil) {
    var st = stat()
    guard lstat(p, &st) == 0, st.st_size > 0 else { fatalError("nothing to damage at \(p)") }
    chmod(p, 0o600)
    let fd = open(p, O_RDWR), at = off_t(offset ?? Int.random(in: 0..<Int(st.st_size), using: &rng))
    defer { close(fd); chmod(p, st.st_mode & 0o7777) }
    var b: UInt8 = 0
    guard fd >= 0, pread(fd, &b, 1, at) == 1 else { fatalError("can't damage \(p)") }
    b ^= 1 << UInt8.random(in: 0..<8, using: &rng)
    pwrite(fd, &b, 1, at)
}

/// A folder as it is: each path with its kind, mode, and for a file its size, date and hash. The suite's own look, not the store's.
@Sendable func picture(_ top: String) -> [String: String] {
    var out: [String: String] = [:]
    for p in [""] + ((fm.enumerator(atPath: top)?.allObjects as? [String]) ?? []) {
        let full = p.isEmpty ? top : top + "/" + p
        var st = stat()
        guard lstat(full, &st) == 0 else { continue }
        let mode = String(st.st_mode, radix: 8)
        out[p] = (st.st_mode & S_IFMT) == S_IFREG
            ? "\(mode) \(st.st_size) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec) \(SHA256.hash(data: bytes(full)))" : mode
    }
    return out
}
func leftovers(_ folder: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.contains(".restoring") } }

/// A made-up folder: nested folders with modes of their own, files of every awkward size.
func tree(_ at: String, big: Bool, _ r: inout Random) {
    var folders = [at]
    _ = dir(String(at.dropFirst(home.count + 1)))
    for i in 0..<Int.random(in: 1...6, using: &r) {
        let d = folders.randomElement(using: &r)! + "/" + ["sub", "caf\u{e9}", "cafe\u{301} 2", "with space", "\u{0456}\u{0434}", "a.b"].randomElement(using: &r)! + "\(i)"
        try! fm.createDirectory(atPath: d, withIntermediateDirectories: true); folders.append(d)
    }
    for i in 0..<Int.random(in: 5...25, using: &r) {
        let size = [0, 1, 4095, 4096, 4097, Int.random(in: 2...60_000, using: &r)].randomElement(using: &r)!
        put(folders.randomElement(using: &r)! + "/f\(i).jsonl", Bool.random(using: &r) ? noise(size) : transcript(size, &r).prefix(size), mode: [0o600, 0o644, 0o400, 0o755, 0o444, 0o640].randomElement(using: &r)!)
    }
    if big {
        put(at + "/big.jsonl", transcript(Int.random(in: 5...11, using: &r) * mb, &r))
        put(at + "/long-lines.jsonl", noise(9 * mb), mode: 0o644)            // (nothing to compress, few line ends)
        put(at + "/one-line.txt", Data(repeating: 0x61, count: 4 * mb + 1))
        put(at + "/just-a-chunk.txt", Data(repeating: 0x62, count: 4 * mb))
    }
    for d in folders.dropFirst() { chmod(d, [0o700, 0o755, 0o500].randomElement(using: &r)!) }
}
/// Folders a test made read-only can't be emptied by the next run: opened again.
func openUp(_ top: String) { for case let p as String in fm.enumerator(atPath: top) ?? FileManager.DirectoryEnumerator() { var st = stat(); if lstat(top + "/" + p, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR { chmod(top + "/" + p, 0o700) } } }

let day = 86400.0, now = Date(timeIntervalSince1970: 1_800_000_000)
var made = 0
@MainActor func newID() -> String { made += 1; return String(format: "20270101-%06d-%04x", made, made & 0xffff) }
func store(_ name: String, cloning: Bool = true) -> BackupCAS { try! BackupCAS(place: URL(fileURLWithPath: dir(name)), cloning: cloning) }
func blobPath(_ s: BackupCAS, _ blob: String) -> String { s.path("blobs/\(blob.prefix(2))/\(blob)") }
func blobsThere(_ s: BackupCAS) -> Set<String> { Set(try! s.blobSizes().keys) }

// ============ random folders, there and back ============
do {
    let hot = store("trees/hot"), cold = store("trees/cold", cloning: false)
    var rounds = 0, files = 0, whole = true
    for n in 0..<10 {
        let src = home + "/trees/src\(n)", id = newID(), big = n % 5 == 0
        tree(src, big: big, &rng)
        let before = picture(src)
        let m = try! hot.ingest(tree: src, profile: "ann", id: id, kind: .auto, createdAt: now)
        whole = hold(m.files.allSatisfy { $0.chunks.count == ($0.size == 0 ? 0 : 1) && $0.chunks.allSatisfy { $0.codec == .raw } } && !m.compacted, "a new backup is whole clones") && whole
        try! hot.restore("ann", id, to: URL(fileURLWithPath: home + "/trees/out\(n)-hot"))
        whole = hold(picture(home + "/trees/out\(n)-hot") == before, "round \(n): hot, not the same") && whole
        let old = try! hot.compact("ann", id)
        try! hot.gc(only: old)
        try! hot.restore("ann", id, to: URL(fileURLWithPath: home + "/trees/out\(n)-compact"))
        whole = hold(picture(home + "/trees/out\(n)-compact") == before, "round \(n): compacted, not the same") && whole
        let c = try! cold.ingest(tree: src, profile: "ann", id: id, kind: .auto, createdAt: now)
        try! cold.restore("ann", id, to: URL(fileURLWithPath: home + "/trees/out\(n)-cold"))
        whole = hold(c.compacted && picture(home + "/trees/out\(n)-cold") == before, "round \(n): never cloned, not the same") && whole
        whole = hold(c.files == (try! hot.load("ann", id)).files, "round \(n): cold from the start is the same as made cold") && whole
        whole = hold(picture(src) == before, "round \(n): the source changed") && whole
        rounds += 1; files += m.files.count
        for d in ["src\(n)", "out\(n)-hot", "out\(n)-compact", "out\(n)-cold"] { openUp(home + "/trees/" + d); try! fm.removeItem(atPath: home + "/trees/" + d) }
    }
    check(whole, "\(rounds) random folders, \(files) files: bytes, modes, dates and names back exactly, hot, compacted and without clones")
    check(leftovers(home + "/trees").isEmpty && BackupCAS.names(hot.path("staging")).isEmpty, "no half-restored folder and no staging left")

    // what it refuses
    symlink("/etc", dir("trees/linked") + "/etc")
    check(refused(thrown { try hot.ingest(tree: home + "/trees/linked", profile: "ann", id: newID(), kind: .auto, createdAt: now) }), "a link in the folder is refused, not left out in silence")
    let f = home + "/trees/one"; put(f, Data("x".utf8))
    check(refused(thrown { try hot.ingest(profile: "ann", id: newID(), kind: .auto, createdAt: now, files: [.init(path: f, rel: "../one")]) })
          && refused(thrown { try hot.ingest(profile: "../ann", id: newID(), kind: .auto, createdAt: now, files: []) }), "a path or a profile that would leave the store is refused")
    let one = newID()
    let gone = try! hot.ingest(profile: "ann", id: one, kind: .auto, createdAt: now, files: [.init(path: f, rel: "a/b/one"), .init(path: f + "-gone", rel: "two")])
    check(gone.leftOut == 1 && gone.files.map(\.path) == ["a/b/one"] && gone.folders.map(\.path) == ["a", "a/b"], "a file that is gone is left out and counted; the folders of the others are there")
    check(refused(thrown { try hot.ingest(profile: "ann", id: one, kind: .auto, createdAt: now, files: []) }), "a name that is taken is refused")
    check(refused(thrown { try hot.restore("ann", one, to: URL(fileURLWithPath: home + "/trees/one")) }) && bytes(f) == Data("x".utf8), "a restore never goes over what is there")
    // a file its owner locked: backed up, and the store's copy of it can still be cleared away
    let locked = dir("trees/locked") + "/f", lockedID = newID()
    put(locked, noise(9000), mode: 0o444); chflags(locked, UInt32(UF_IMMUTABLE))
    let lm = try! hot.ingest(tree: home + "/trees/locked", profile: "bob", id: lockedID, kind: .auto, createdAt: now)
    try! hot.delete("bob", lockedID); try! hot.gc()
    check(lm.files[0].mode == 0o444 && blobsThere(hot).isDisjoint(with: lm.blobs), "a locked file is backed up, and its blob isn't locked")
    chflags(locked, 0)
    _ = dir("trees/foreign/v2"); put(home + "/trees/foreign/v2/notes.txt", Data("mine".utf8))
    check(refused(thrown { _ = try BackupCAS(place: URL(fileURLWithPath: home + "/trees/foreign")) }), "a v2 folder that isn't a store is left alone")
}

// ============ some cloned and some copied; modes ============
do {
    let s = store("mixed"), src = home + "/mixed-src", id = newID()
    put(src + "/a.jsonl", transcript(50_000, &rng)); put(src + "/b.jsonl", transcript(50_000, &rng))
    let before = picture(src)
    s.uncloneable = { $0.hasSuffix("/b.jsonl") }
    let m = try! s.ingest(tree: src, profile: "ann", id: id, kind: .auto, createdAt: now)
    check(m.files.map { $0.chunks[0].codec } == [.raw, .lzfse] && !m.compacted, "one file cloned and one copied: the backup isn't called cold")
    try! s.gc(only: try! s.compact("ann", id))
    let cold = try! s.load("ann", id)
    try! s.restore("ann", id, to: URL(fileURLWithPath: home + "/mixed-out"))
    check(cold.compacted && cold.files.allSatisfy { $0.chunks[0].codec == .lzfse } && blobsThere(s) == cold.blobs && picture(home + "/mixed-out") == before, "…so the clone is made cold with the next look, and all of it comes back the same")
    s.uncloneable = { _ in true }
    let copied = try! s.ingest(tree: src, profile: "ann", id: newID(), kind: .auto, createdAt: now)
    let none = try! store("mixed-cold", cloning: false).ingest(profile: "ann", id: newID(), kind: .auto, createdAt: now, files: [])
    check(copied.compacted && none.compacted, "nothing cloned, or no file at all where the disk can't clone: cold from the start")

    // setuid, setgid and sticky: not kept, not set, whatever a manifest says. (The files here are sticky: the suite's sandbox lets no
    // program set the other two)
    let t = store("modes"), odd = home + "/modes-src", oddID = newID()
    put(odd + "/tool", noise(6000), mode: 0o755); put(odd + "/sub/plain", noise(100), mode: 0o640)
    chmod(odd + "/tool", 0o1755); chmod(odd + "/sub", 0o1755); chmod(odd, 0o1700)
    func mode(_ p: String) -> mode_t { var st = stat(); return lstat(p, &st) == 0 ? st.st_mode & 0o7777 : 0 }
    let real = mode(odd + "/tool") == 0o1755 && mode(odd + "/sub") == 0o1755 && mode(odd) == 0o1700
    func plain(_ out: String) -> Bool { mode(out) == 0o700 && mode(out + "/tool") == 0o755 && mode(out + "/sub") == 0o755 && mode(out + "/sub/plain") == 0o640 }
    var o = try! t.ingest(tree: odd, profile: "ann", id: oddID, kind: .auto, createdAt: now)
    try! t.restore("ann", oddID, to: URL(fileURLWithPath: home + "/modes-a"))
    check(real && o.files.map(\.mode) == [0o640, 0o755] && o.folders.map(\.mode) == [0o755] && o.folderMode == 0o700 && plain(home + "/modes-a"), "a sticky file and sticky folders: backed up and restored with their permissions alone")
    let given = try! t.ingest(profile: "ann", id: newID(), kind: .auto, createdAt: now, files: [], folders: [.init(path: "x", mode: 0o7750)], folderMode: 0o2700)
    check(given.folders[0].mode == 0o750 && given.folderMode == 0o700, "…also modes that a caller names")
    // a manifest that asks for them, sealed as one of the store's own
    o.folderMode |= 0o1000; o.folders[0].mode |= 0o1000; for i in o.files.indices { o.files[i].mode |= 0o4000 }
    let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    o.digest = ""; o.digest = BackupCAS.hex(SHA256.hash(data: try! e.encode(o)))
    put(t.path("snapshots/ann/\(oddID)/manifest.json"), try! e.encode(o))
    let asks = (try? t.load("ann", oddID))?.files.allSatisfy { $0.mode & 0o4000 != 0 } == true
    check(asks && thrown { try t.restore("ann", oddID, to: URL(fileURLWithPath: home + "/modes-b")) } == nil && plain(home + "/modes-b"), "a manifest that names setuid: the restore doesn't set it")
    // a take-over of such a folder isn't stopped by what isn't kept
    check(try! BackupCAS.difference(odd, home + "/modes-a") == nil, "…and those bits are no difference")

    // a link in a folder's place while a restore is under way
    let linked = home + "/links-src", linkID = newID(), outside = dir("links-outside")
    put(linked + "/f", noise(100)); _ = dir("links-src/empty"); chmod(linked + "/empty", 0o755); chmod(outside, 0o700)
    try! t.ingest(tree: linked, profile: "ann", id: linkID, kind: .auto, createdAt: now)
    var swapped = false
    t.seam = { stage, p in
        guard stage == .written else { return }
        let empty = (p as NSString).deletingLastPathComponent + "/empty"
        swapped = rmdir(empty) == 0 && symlink(outside, empty) == 0
    }
    let bad = thrown { try t.restore("ann", linkID, to: URL(fileURLWithPath: home + "/links-out")) }
    t.seam = nil
    check(swapped && damaged(bad) && mode(outside) == 0o700 && !fm.fileExists(atPath: home + "/links-out") && leftovers(home).isEmpty, "a link put in a folder's place: the restore fails, and what it leads to keeps its mode")
}

// ============ a store that can't be read whole ============
do {
    let s = store("shut"), live = home + "/shut-live"
    put(live + "/t.bin", noise(20_000))
    for i in 0..<8 { try! s.ingest(tree: live, profile: "ann", id: newID(), kind: .auto, createdAt: now.addingTimeInterval(Double(i) * day)) }
    let loose = noise(5000), sha = BackupCAS.hex(SHA256.hash(data: loose)) + ".raw"
    put(blobPath(s, sha), loose)
    let l = try! s.lease(); try! l.claim([sha])
    let all = blobsThere(s), late = now + 900 * day
    /// With `p` closed to its owner too: no blob goes, whichever way it is asked, and the failure is the system's own.
    func shut(_ p: String) -> Bool {
        var st = stat()
        guard lstat(p, &st) == 0, chmod(p, 0) == 0 else { return false }
        defer { chmod(p, st.st_mode & 0o7777) }
        for only in [nil, all] {
            guard case .failed(_, EACCES)? = thrown({ try s.gc(only: only) }) else { return false }
        }
        return blobsThere(s) == all
    }
    check(all.count == 2 && shut(s.path("snapshots")), "`snapshots` can't be listed: nothing is cleared away")
    check(shut(s.path("snapshots/ann")), "…nor when one profile's folder can't")
    check(shut(s.path("staging")), "…nor when the work under way can't be listed")
    check(shut(l.path + "/claims") && fm.fileExists(atPath: l.path + "/claims"), "claims that can't be opened: the work isn't taken for dead, and nothing is cleared away")
    let profile = s.path("snapshots/ann")
    chmod(profile, 0)
    let sweep = try? BackupRetention.sweep(s, profiles: ["ann", "bob"], policy: .init(mode: .auto, budgetBytes: 0, keepLast: 0, keepDays: 0), now: late)
    let nobody = thrown { _ = try BackupRetention.orphans(place: s.place, profiles: ["bob"]) }, aside = thrown { _ = try s.bundle("ann", in: URL(fileURLWithPath: dir("shut-aside"))) }
    chmod(profile, 0o700)
    check(sweep?.plan.unreadable == 1 && sweep?.deleted.isEmpty == true && sweep?.plan.candidates.isEmpty == true && nobody != nil && aside != nil, "…a sweep then deletes nothing and says one can't be read; no profile is called gone, and none is put aside in part")
    check(try! s.gc() == .init(blobs: 0, bytes: 0, kept: 2) && s.list().snapshots.count == 8, "open again: all of it is there, and what the living work names stays")
    try! fm.moveItem(atPath: s.path("snapshots"), toPath: s.path("moved"))
    check(thrown { try s.gc() } != nil && blobsThere(s) == all, "no `snapshots` at all is not an empty one")
    try! fm.moveItem(atPath: s.path("moved"), toPath: s.path("snapshots"))
    put(s.path("snapshots/notes.txt"), Data("x".utf8))
    l.end()
    check(try! s.gc().blobs == 1 && fm.fileExists(atPath: s.path("snapshots/notes.txt")), "a stray file beside the profiles' folders stops nothing")
}

// ============ a profile's backups on their own, where the disk can't clone ============
do {
    for (name, cloning) in [("bundle-cold", false), ("bundle-hot", true)] {
        let s = store(name, cloning: cloning), live = home + "/\(name)-live"
        put(live + "/same.jsonl", transcript(5 * mb, &rng)); put(live + "/two/same.bin", noise(9000))
        var ids: [String] = [], pictures: [[String: String]] = []
        for i in 0..<3 {
            put(live + "/own.jsonl", transcript(20_000, &rng)); ids.append(newID()); pictures.append(picture(live))
            try! s.ingest(tree: live, profile: "ann", id: ids[i], kind: .auto, createdAt: now.addingTimeInterval(Double(i)))
        }
        if cloning { s.uncloneable = { _ in true } }
        let shared = try! ids.map { try s.load("ann", $0).blobs }.reduce(blobsThere(s)) { $0.intersection($1) }
        let aside = URL(fileURLWithPath: dir(name + "-aside"))
        let e = thrown { _ = try s.bundle("ann", in: aside) }
        let out = try! BackupCAS.existing(aside)!
        var same = out.list().snapshots.count == 3
        for (id, p) in zip(ids, pictures) {
            let to = home + "/\(name)-\(id)"
            same = same && thrown { try out.restore("ann", id, to: URL(fileURLWithPath: to)) } == nil && picture(to) == p
        }
        check(e == nil && shared.count >= 2 && same && blobsThere(out) == blobsThere(s), "\(name): 3 backups with \(shared.count) blobs in common, copied: each blob once, and all three come back from it")
        // a place that takes no copy: said as the store says things
        let closed = URL(fileURLWithPath: dir(name + "-closed")), c = try! BackupCAS(place: closed)
        let subs = Set(blobsThere(s).map { c.path("blobs/\($0.prefix(2))") })
        for d in subs { mkdir(d, 0o500) }
        let no = thrown { _ = try s.bundle("ann", in: closed) }
        for d in subs { chmod(d, 0o700) }
        check(no == .failed("couldn't put a backup aside", EACCES), "…a copy that fails is an error of the store's own")
    }
}

// ============ transcripts: written to meanwhile, and grown ============
do {
    let s = store("grow"), live = home + "/grow-live/t.jsonl"
    put(live, transcript(3 * mb, &rng))
    // the clone is taken first: what is done to the file right after is not in the backup, and never makes it wrong
    let before = bytes(live), a = newID()
    s.seam = { stage, _ in
        guard stage == .staged else { return }
        append(live, Data("{\"late\":true}\n".utf8)); flip(live, at: 10)
    }
    let m = try! s.ingest(tree: home + "/grow-live", profile: "ann", id: a, kind: .auto, createdAt: now)
    s.seam = nil
    try! s.restore("ann", a, to: URL(fileURLWithPath: home + "/grow-a"))
    check(bytes(home + "/grow-a/t.jsonl") == before && m.files[0].size == Int64(before.count) && bytes(live) != before, "appended to and changed between the clone and its hash: the backup is the file as it was cloned")

    // a writer at work all the while
    put(live, transcript(5 * mb, &rng))
    let going = OSAllocatedUnfairLock(initialState: true), seeded = rng
    let ended = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        var writer = seeded
        while going.withLock({ $0 }) { append(live, transcript(900, &writer)) }
        ended.signal()
    }
    var ids: [String] = []
    for i in 0..<8 {
        let id = newID(); ids.append(id)
        try! s.ingest(tree: home + "/grow-live", profile: "ann", id: id, kind: .auto, createdAt: now.addingTimeInterval(Double(i)))
        if i % 3 == 2 { try! s.compactOlder() }
    }
    going.withLock { $0 = false }; ended.wait()
    let final = bytes(live)
    var sizes: [Int] = [], prefix = true
    for id in ids {
        try! s.restore("ann", id, to: URL(fileURLWithPath: home + "/grow-" + id))
        let b = bytes(home + "/grow-" + id + "/t.jsonl")
        prefix = prefix && final.prefix(b.count) == b && b.count >= 5 * mb; sizes.append(b.count)
    }
    check(prefix && sizes == sizes.sorted() && sizes.last! > sizes.first!, "8 backups beside a writer: each is the transcript up to a moment, later ones longer")

    // grown by appending: every chunk but the last is shared
    let g = store("grow2"), file = home + "/grow2-live/t.jsonl", first = newID(), second = newID()
    put(file, transcript(13 * mb, &rng))
    let one = try! g.ingest(tree: home + "/grow2-live", profile: "ann", id: first, kind: .auto, createdAt: now)
    check(try! g.blobSizes().values.reduce(0, +) == 0, "a new backup has no disk block of its own while the original is there")
    append(file, transcript(2 * mb, &rng))
    try! g.ingest(tree: home + "/grow2-live", profile: "ann", id: second, kind: .auto, createdAt: now.addingTimeInterval(60))
    let done = try! g.compactOlder()
    let x = try! g.load("ann", first), y = try! g.load("ann", second)
    check(done.compacted == 1 && done.failed.isEmpty && x.compacted && !y.compacted, "older ones are made cold, the newest stays a clone")
    check(!blobsThere(g).contains(one.files[0].chunks[0].blob) && blobsThere(g) == x.blobs.union(y.blobs), "the clone the cold one replaced is gone, and nothing else")
    try! g.gc(only: try! g.compact("ann", second))
    let c1 = x.files[0].chunks, c2 = try! g.load("ann", second).files[0].chunks
    check(c1.count >= 4 && c2.starts(with: c1.dropLast()) && c2.count >= c1.count, "2 MB appended to 13: the \(c1.count - 1) full chunks are shared (\(c2.count) in the longer one)")
    var at = 0, atLines = true
    let text = bytes(file)
    for c in c2.dropLast() { at += Int(c.size); atLines = atLines && text[at - 1] == 0x0A && c.size <= Int64(BackupCAS.chunkSize) && c.size > Int64(BackupCAS.chunkSize / 2) }
    check(atLines && c2.allSatisfy { $0.codec == .lzfse }, "chunks end at line ends, near 4 MB and never over, compressed")
    let took = try! g.blobSizes().values.reduce(0, +)
    check(took > 0 && took < Int64(text.count), "both together take \(took >> 20) MB, less than the one transcript of \(text.count >> 20) MB")
    check(try! g.compact("ann", second).isEmpty, "made cold twice: nothing the second time")

    // the cut depends on nothing after it
    var same = true
    for _ in 0..<6 {
        var d = noise(BackupCAS.chunkSize)
        if Bool.random(using: &rng) { for i in d.indices where d[i] == 0x0A { d[i] = 0 } }
        if Bool.random(using: &rng) { d[Int.random(in: 0..<d.count, using: &rng)] = 0x0A }
        let n = BackupCAS.cut(d)
        let half = BackupCAS.chunkSize / 2, ends = d[half...].lastIndex(of: 0x0A).map { $0 + 1 }
        same = same && n == (ends ?? BackupCAS.chunkSize) && n > half
    }
    check(same, "a chunk is cut after the last line end of its second half, or at 4 MB when there is none")
}

// ============ one byte wrong ============
do {
    let s = store("bad"), src = home + "/bad-src"
    tree(src, big: true, &rng); openUp(src)
    var ok = true
    for n in 0..<12 {
        let id = newID(), out = URL(fileURLWithPath: home + "/bad-out\(n)")
        try! s.ingest(tree: src, profile: "ann", id: id, kind: .auto, createdAt: now)
        if n % 2 == 1 { try! s.gc(only: try! s.compact("ann", id)) }
        let m = try! s.load("ann", id), victim = blobPath(s, m.blobs.sorted().randomElement(using: &rng)!), kept = bytes(victim)
        flip(victim)
        ok = hold(damaged(thrown { try s.restore("ann", id, to: out) }) && !fm.fileExists(atPath: out.path) && leftovers(home).isEmpty, "round \(n): a damaged blob was restored, or left something") && ok
        ok = hold(damaged(thrown { try s.verify(m) }), "round \(n): not seen by verify") && ok
        put(victim, kept)
        // cut short, and gone
        put(victim, kept.dropLast()); ok = hold(damaged(thrown { try s.restore("ann", id, to: out) }), "round \(n): cut short") && ok
        unlink(victim); ok = hold(damaged(thrown { try s.restore("ann", id, to: out) }) && damaged(thrown { try s.verify(m, deep: false) }), "round \(n): gone") && ok
        put(victim, kept)
        try! s.verify(m)
        try! s.delete("ann", id)
        if n % 3 == 0 { try! s.gc() }
    }
    check(ok, "12 backups, hot and cold: one bit of a blob, a blob cut short, a blob gone: nothing is restored and nothing is left behind")

    // written wrong by the disk
    let id = newID()
    try! s.ingest(tree: src, profile: "ann", id: id, kind: .auto, createdAt: now)
    s.seam = { stage, p in if stage == .written, p.hasSuffix("big.jsonl") { flip(p) } }
    let e = thrown { try s.restore("ann", id, to: URL(fileURLWithPath: home + "/bad-out")) }
    s.seam = nil
    check(damaged(e) && !fm.fileExists(atPath: home + "/bad-out") && leftovers(home).isEmpty, "a file that isn't on the disk as it was written: the restore fails and cleans up")

    // the manifest itself
    let file = s.path("snapshots/ann/\(id)/manifest.json"), kept = bytes(file), blobs = blobsThere(s)
    var seen = true
    for _ in 0..<40 {
        flip(file)
        seen = hold(damaged(thrown { _ = try s.load("ann", id) }) && s.list().unreadable.count == 1, "a changed manifest was read") && seen
        seen = hold(damaged(thrown { try s.gc() }) && blobsThere(s) == blobs, "something was cleared away beside a manifest that can't be read") && seen
        put(file, kept)
    }
    check(seen, "one bit of a manifest, 40 times: never read, and nothing is cleared away while it is so")
    // mutations JSONDecoder silently accepts must still fail canonical raw-byte verification
    let rawManifest = String(decoding: kept, as: UTF8.self)
    func replaceInCreatedAt(_ from: Character, _ to: Character) -> Data? {
        guard let start = rawManifest.range(of: "\"createdAt\":\"")?.upperBound,
              let end = rawManifest[start...].firstIndex(of: "\""),
              let hit = rawManifest[start..<end].firstIndex(of: from) else { return nil }
        var copy = rawManifest
        copy.replaceSubrange(hit...hit, with: String(to))
        return Data(copy.utf8)
    }
    let decoderAccepted: [(String, Data?)] = [
        ("ISO-8601 'T'->'t'", replaceInCreatedAt("T", "t")),
        ("ISO-8601 'Z'->'z'", replaceInCreatedAt("Z", "z")),
        ("trailing whitespace", kept + Data(" ".utf8)),
        ("extra unknown JSON key", rawManifest.hasSuffix("}") ? Data((String(rawManifest.dropLast()) + ",\"extra\":1}").utf8) : nil),
    ]
    var strict = true
    for (label, mutated) in decoderAccepted {
        guard let mutated, mutated != kept else {
            strict = hold(false, "could not construct manifest mutation: \(label)") && strict
            continue
        }
        put(file, mutated)
        strict = hold(damaged(thrown { _ = try s.load("ann", id) }), "\(label): manifest was read") && strict
        strict = hold(s.list().unreadable.count == 1, "\(label): manifest not reported unreadable") && strict
        strict = hold(damaged(thrown { try s.gc() }) && blobsThere(s) == blobs, "\(label): gc cleared blobs beside unreadable manifest") && strict
        put(file, kept)
        strict = hold((try? s.load("ann", id)) != nil, "\(label): load did not recover after restore") && strict
    }
    check(strict, "manifest raw-byte mutations accepted by JSONDecoder (ISO-8601 case, trailing whitespace, extra key) are rejected and block gc")
    let sick = try! BackupRetention.sweep(s, profiles: ["ann"], policy: .init(mode: .auto, budgetBytes: 0), now: now)
    check(sick.deleted.isEmpty && (try? s.load("ann", id)) != nil, "whole again, it reads again")

    // a damaged blob heals when the same contents come again, hot or cold
    let m = try! s.load("ann", id), big = m.files.first { $0.path == "big.jsonl" }!.chunks[0].blob
    flip(blobPath(s, big))
    let again = newID()
    try! s.ingest(tree: src, profile: "ann", id: again, kind: .auto, createdAt: now)
    check(thrown { try s.verify(m) } == nil, "the same file backed up again: the damaged blob is written anew")
    openUp(home + "/bad-src")
}

// ============ the first format, taken over ============
/// A backup of the first format, as SessionsBackup writes one.
func legacy(_ place: String, _ profile: String, _ id: String, _ created: Date, kind: String = "beforeSwitch", _ r: inout Random) -> LegacyBackup {
    let d = place + "/\(profile)/\(id)"
    tree(d, big: false, &r); openUp(d)
    let at = ISO8601DateFormatter().string(from: created)
    put(d + "/backup.json", Data(#"{"version":4,"id":"\#(id)","profile":"\#(profile)","created":"\#(at)","kind":{"type":"\#(kind)","receipt":"r"},"items":[]}"#.utf8))
    return LegacyBackup(profile: profile, id: id, place: URL(fileURLWithPath: place))!
}
do {
    let place = dir("migrate"), s = store("migrate")
    var olds: [LegacyBackup] = []
    for i in 0..<5 {
        let profile = i == 4 ? "bob" : "ann"
        let created = now.addingTimeInterval(Double(i) * day)
        let kind = i == 3 ? "manual" : "beforeSwitch"
        olds.append(legacy(place, profile, newID(), created, kind: kind, &rng))
    }
    check(LegacyBackup.all(s.place) == olds && olds[3].kind == .manual && olds[0].kind == .preSwitch, "the first format's backups are found, with their dates and kinds, and the store beside them is none")
    let before = olds.map { picture($0.folder) }
    func untouched(_ i: Int) -> Bool { picture(olds[i].folder) == before[i] && s.retired().isEmpty && (try? s.load(olds[i].profile, olds[i].id)) == nil }

    // each way it can go wrong: the original stays, exactly, and the new backup is taken back
    s.seam = { stage, id in
        guard stage == .ingested else { return }
        let m = try! s.load("ann", id); flip(blobPath(s, m.blobs.sorted().randomElement(using: &rng)!))
    }
    check(damaged(thrown { try s.migrate(olds[0], launch: "L0") }) && untouched(0), "one bit of the new copy wrong: the take-over fails, the original is as it was")
    s.seam = { stage, p in if stage == .compared { flip(p + "/backup.json") } }
    check(damaged(thrown { try s.migrate(olds[0], launch: "L0") }) && untouched(0), "…one bit of what came back wrong: the same")
    s.seam = { stage, p in if stage == .compared { put(p + "/extra", Data("x".utf8)) } }
    check(damaged(thrown { try s.migrate(olds[0], launch: "L0") }) && untouched(0), "…a file too many: the same")
    s.seam = { stage, p in if stage == .compared { chmod(p + "/backup.json", 0o640) } }
    check(damaged(thrown { try s.migrate(olds[0], launch: "L0") }) && untouched(0), "…a mode that differs: the same")
    s.seam = nil
    check(refused(thrown { try s.migrate(olds[0], launch: "L0", held: [olds[0].id]) }) && untouched(0), "one an unfinished switch names stays where it is")
    check(blobsThere(s).isEmpty, "…and no blob of a failed take-over is left")

    // right
    var moved: [BackupCAS.Retired] = []
    for o in olds { moved.append(try! s.migrate(o, launch: "L0", now: now)) }
    check(zip(moved, before).allSatisfy { picture(s.retiredPath + "/" + $0.name) == $1 } && LegacyBackup.all(s.place).isEmpty, "all five taken over: each original is in .retired, exactly as it was")
    let back = home + "/migrate-back"
    try! s.restore("ann", olds[1].id, to: URL(fileURLWithPath: back))
    check(picture(back) == before[1] && (try! s.load("ann", olds[1].id)).createdAt == olds[1].createdAt && (try! s.load("bob", olds[4].id)).kind == .preSwitch, "…and comes back from the new store the same, with its date and kind")

    // two starts
    var binned: [String] = []
    let bin = dir("migrate-trash")
    func toBin(_ u: URL) throws { binned.append(u.lastPathComponent); try fm.moveItem(atPath: u.path, toPath: bin + "/" + u.lastPathComponent) }
    let name = moved[0].name
    check(refused(thrown { try s.trashRetired(name, confirmed: true, trash: toBin) }) && binned.isEmpty, "no start since: the original can't go")
    try! s.recordStart("L0")
    check(s.retired().allSatisfy { $0.verifiedStarts == 0 }, "the start that moved it proves nothing")
    try! s.recordStart("L1"); try! s.recordStart("L1")
    check(s.retired().allSatisfy { $0.verifiedStarts == 1 && !$0.eligible } && refused(thrown { try s.trashRetired(name, confirmed: true, trash: toBin) }) && binned.isEmpty, "one start, asked twice, counts once: the original can't go")
    // a start that finds a copy damaged starts that one again
    let m2 = try! s.load("ann", olds[2].id)
    let others: [BackupCAS.Manifest] = try! [0, 1, 3, 4].map { try s.load(olds[$0].profile, olds[$0].id) }
    let only = m2.blobs.subtracting(others.flatMap { $0.blobs }).sorted()[0]
    let kept = bytes(blobPath(s, only))
    flip(blobPath(s, only))
    try! s.recordStart("L2")
    let after = Dictionary(uniqueKeysWithValues: s.retired().map { ($0.id, $0) })
    check(after[olds[2].id]!.verifiedStarts == 0 && after[olds[0].id]!.eligible && after.values.filter(\.eligible).count == 4, "a second start proves four; the one whose copy is damaged starts from none")
    check(refused(thrown { try s.trashRetired(moved[2].name, confirmed: true, trash: toBin) }), "…and that original can't go")
    put(blobPath(s, only), kept)
    check(refused(thrown { try s.trashRetired(name, confirmed: false, trash: toBin) }) && binned.isEmpty, "proved, but the person hasn't said so: it stays")
    try! s.trashRetired(name, confirmed: true, trash: toBin)
    check(binned == [name] && picture(bin + "/" + name) == before[0] && !s.retired().contains { $0.name == name }, "two starts and a yes: the original is in the Trash, whole")
    // damaged after it was proved
    flip(blobPath(s, try! s.load("ann", olds[1].id).blobs.sorted()[0]))
    check(damaged(thrown { try s.trashRetired(moved[1].name, confirmed: true, trash: toBin) }) && fm.fileExists(atPath: s.retiredPath + "/" + moved[1].name), "proved and damaged since: the original stays")
    // while an original waits, its new copy isn't swept
    check(try! BackupRetention.plan(s, profiles: ["ann", "bob"], policy: .init(budgetBytes: 0), now: now.addingTimeInterval(400 * day)).candidates.allSatisfy { c in !s.retired().contains { $0.id == c.id } },
          "a backup whose original waits in .retired is no candidate")

    // two profiles' backups of one name
    let p2 = dir("migrate2"), s2 = store("migrate2"), id = newID()
    let twins = [legacy(p2, "ann", id, now, &rng), legacy(p2, "bob", id, now, &rng)].map { try! s2.migrate($0, launch: "L") }
    check(twins.map(\.name) == [id, id + "-2"] && s2.retired().count == 2, "two profiles' backups of one name lie side by side")
    // …also when they are taken over at the same moment
    let p3 = dir("migrate3"), people = ["ann", "bob", "eve"]
    // (one store used from several threads is what is checked here, and the app's class isn't declared Sendable)
    nonisolated(unsafe) let s3 = store("migrate3")
    var apart = true
    for n in 0..<6 {
        let id = newID(), three = people.map { legacy(p3, $0, id, now, &rng) }, pictures = Dictionary(uniqueKeysWithValues: three.map { ($0.profile, picture($0.folder)) })
        // (each waits, its copy proved, until all three are there: they go for the name together)
        let gate = NSCondition(), arrived = OSAllocatedUnfairLock(initialState: 0)
        s3.seam = { @Sendable stage, _ in
            guard stage == .compared else { return }
            gate.lock(); arrived.withLock { $0 += 1 }; gate.broadcast()
            let until = Date() + 30
            while arrived.withLock({ $0 }) < 3, gate.wait(until: until) {}
            gate.unlock()
        }
        let ended = DispatchGroup()
        for o in three {
            ended.enter()
            Thread.detachNewThread {
                let e = thrown { try s3.migrate(o, launch: "L", now: now) }
                _ = hold(e == nil, "round \(n), \(o.profile): \(String(describing: e))")
                ended.leave()
            }
        }
        ended.wait()
        s3.seam = nil
        let mine = s3.retired().filter { $0.id == id }
        apart = hold(arrived.withLock({ $0 }) == 3 && Set(mine.map(\.name)) == [id, id + "-2", id + "-3"] && Set(mine.map(\.profile)) == Set(people)
                     && mine.allSatisfy { picture(s3.retiredPath + "/" + $0.name) == pictures[$0.profile] }, "round \(n): \(mine.map { $0.name + " " + $0.profile })") && apart
    }
    check(apart, "three profiles' backups of one name taken over at once, 6 times: each has its own folder and the record that is its own")
    // stopped after the copy, before the move
    let third = legacy(p2, "ann", newID(), now, &rng)
    try! s2.ingest(tree: third.folder, profile: "ann", id: third.id, kind: .preSwitch, createdAt: now)
    check(thrown { try s2.migrate(third, launch: "L") } == nil && !fm.fileExists(atPath: third.folder), "a take-over that stopped before the move is finished by the next")
}

// ============ what may go: any order of anything ============
/// The suite's own answer to what must still be there after a sweep, worked out from the rules alone.
struct Kept { var profile: String; var id: String; var at: Date; var kind: BackupCAS.Kind; var pinned = false; var picture: [String: String] }
do {
    var ops = 0, swept = 0, orphaned = 0, clean = true
    for n in 0..<6 {
        let s = store("model\(n)")
        var clock = now, there: [Kept] = [], active: Set<String> = ["ann", "bob", "caf\u{e9}"], held = Set<String>()
        let profiles = active.sorted()
        for p in profiles { tree(home + "/model\(n)-live/" + p, big: false, &rng); openUp(home + "/model\(n)-live/" + p) }
        for _ in 0..<110 {
            ops += 1
            clock += Double.random(in: 0.2...9, using: &rng) * day
            switch Int.random(in: 0..<13, using: &rng) {
            case 0...4:
                guard let p = active.sorted().randomElement(using: &rng) else { continue }
                let live = home + "/model\(n)-live/" + p, id = newID()
                put(live + "/t\(Int.random(in: 0..<4, using: &rng)).jsonl", transcript(Int.random(in: 100...30_000, using: &rng), &rng))
                let kind: BackupCAS.Kind = [.auto, .auto, .preSwitch, .manual].randomElement(using: &rng)!, pinned = Int.random(in: 0..<8, using: &rng) == 0
                // (a sweep while the backup is being made)
                if Bool.random(using: &rng) { s.seam = { stage, _ in if stage == .staged { _ = try? s.gc() } } }
                try! s.ingest(tree: live, profile: p, id: id, kind: kind, pinned: pinned, createdAt: clock)
                s.seam = nil
                there.append(Kept(profile: p, id: id, at: clock, kind: kind, pinned: pinned, picture: picture(live)))
            case 5:
                if active.count > 1, Int.random(in: 0..<4, using: &rng) == 0 { active.remove(active.sorted().randomElement(using: &rng)!); orphaned += 1 }
            case 6:
                guard let i = there.indices.randomElement(using: &rng) else { continue }
                there[i].pinned.toggle(); try! s.pin(there[i].profile, there[i].id, there[i].pinned)
            case 7:
                guard let k = there.randomElement(using: &rng) else { continue }
                _ = try! s.compact(k.profile, k.id)
            case 8:
                // a restore, everything else going on in the middle of it: the backup made cold, deleted, and swept
                guard let k = there.randomElement(using: &rng), !k.pinned else { continue }
                let out = home + "/model-out"
                var once = false
                let deletes = Bool.random(using: &rng)
                s.seam = { stage, _ in
                    guard stage == .written, !once else { return }
                    once = true
                    try! s.compactOlder(active: active)
                    if deletes { try! s.delete(k.profile, k.id) }
                    try! s.gc()
                }
                let e = thrown { try s.restore(k.profile, k.id, to: URL(fileURLWithPath: out)) }
                s.seam = nil
                clean = hold(e == nil && picture(out) == k.picture, "a restore with a sweep in the middle: \(String(describing: e))") && clean
                BackupCAS.removeTree(out)
                if once && deletes { there.removeAll { $0.id == k.id } }
            case 9:
                held = Set(there.shuffled(using: &rng).prefix(1).map(\.id))
            default:
                let auto = Bool.random(using: &rng), known: Set<String>? = Int.random(in: 0..<6, using: &rng) == 0 ? nil : active
                let policy = BackupRetention.Policy(mode: auto ? .auto : .ask, budgetBytes: [0, 0, 200_000, 10 << 30].randomElement(using: &rng)!, keepLast: Int.random(in: 0...9, using: &rng), keepDays: [0, 7, 30].randomElement(using: &rng)!)
                let r = try! BackupRetention.sweep(s, profiles: known, held: held, policy: policy, now: clock)
                clean = hold(auto || r.deleted.isEmpty, "`.ask` deleted something") && clean
                clean = hold(known != nil || (r.deleted.isEmpty && r.plan.candidates.isEmpty), "something went with no profile list") && clean
                clean = hold(r.deleted.isEmpty || r.plan.physicalBytes > policy.budgetBytes, "something went within the budget") && clean
                for d in r.deleted + r.plan.candidates {
                    let k = there.first { $0.id == d.id }!
                    let newer = there.filter { $0.profile == k.profile && ($0.at, $0.id) > (k.at, k.id) }.count
                    clean = hold(active.contains(k.profile) && !k.pinned && k.kind != .manual && !held.contains(k.id) && newer >= max(policy.keepLast, 3)
                                 && clock.timeIntervalSince(k.at) >= Double(policy.keepDays) * day - 1, "\(d.id) of \(d.profile) may not go") && clean
                }
                swept += r.deleted.count
                there.removeAll { k in r.deleted.contains { $0.id == k.id } }
            }
            let list = s.list()
            clean = hold(list.unreadable.isEmpty && Set(list.snapshots.map(\.id)) == Set(there.map(\.id)), "the list isn't what it should be") && clean
            for m in list.snapshots { clean = hold(thrown { try s.verify(m) } == nil, "\(m.id): something it needs is gone") && clean }
        }
        try! s.gc()
        clean = hold(blobsThere(s) == Set(s.list().snapshots.flatMap(\.blobs)), "after a sweep: a blob too many or too few") && clean
        for k in there {
            try! s.restore(k.profile, k.id, to: URL(fileURLWithPath: home + "/model-out"))
            clean = hold(picture(home + "/model-out") == k.picture, "\(k.id) isn't what was backed up") && clean
            BackupCAS.removeTree(home + "/model-out")
        }
    }
    check(clean, "\(ops) random steps in 6 stores (backups, pins, \(orphaned) profiles removed, restores, sweeps): no blob in use went, no orphan, pinned, manual or held backup, never the newest of a profile")
    check(swept > 0, "…and \(swept) old ones did go")
}

// all at once, from several threads
do {
    // (as above: one store used from several threads)
    nonisolated(unsafe) let s = store("threads")
    let live = home + "/threads-live"
    tree(live, big: false, &rng); openUp(live)
    let ids = OSAllocatedUnfairLock(initialState: [String]())
    let names = (0..<24).map { _ in newID() }, expected = picture(live)
    DispatchQueue.concurrentPerform(iterations: 24) { i in
        let e = thrown {
            switch i % 4 {
            case 0, 1:
                try s.ingest(tree: live, profile: "ann", id: names[i], kind: .auto, createdAt: now.addingTimeInterval(Double(i)))
                ids.withLock { $0.append(names[i]) }
            case 2: for _ in 0..<5 { try s.gc() }
            default:
                try s.compactOlder()
                let some = ids.withLock { $0.first }
                if let some { let out = home + "/threads-out\(i)"; try s.restore("ann", some, to: URL(fileURLWithPath: out)); if picture(out) != expected { throw CASError.damaged("not the same") } }
            }
        }
        _ = hold(e == nil, "beside each other: \(e!)")
    }
    try! s.gc()
    check(s.list().snapshots.count == 12 && s.list().snapshots.allSatisfy { m in thrown { try s.verify(m) } == nil } && BackupCAS.names(s.path("staging")).isEmpty, "backups, sweeps, compacting and restores beside each other: all 12 backups whole")
    // what a dead run left, and what a living one holds
    let orphanBlob = noise(5000), sha = BackupCAS.hex(SHA256.hash(data: orphanBlob)) + ".raw"
    put(blobPath(s, sha), orphanBlob)
    let l = try! s.lease(); try! l.claim([sha])
    check(try! s.gc().blobs == 0 && fm.fileExists(atPath: blobPath(s, sha)), "a blob that only work under way names stays")
    l.end()
    put(s.path("staging/dead/claims"), Data((sha + "\n").utf8)); put(s.path("blobs/\(sha.prefix(2))/notes.txt"), Data("x".utf8))
    let g = try! s.gc()
    check(g.blobs == 1 && g.bytes >= 5000 && BackupCAS.names(s.path("staging")).isEmpty && fm.fileExists(atPath: s.path("blobs/\(sha.prefix(2))/notes.txt")), "what a dead run left goes, its claims with it; a file that is no blob stays")
}

// ============ a backup read by its paths ============
do {
    let s = store("unpack"), live = dir("unpack-live"), id = newID(), second = newID()
    put(live + "/backup.json", Data("{\"a\":1}".utf8)); put(live + "/deep/t.jsonl", transcript(6 * mb, &rng)); put(live + "/empty", Data())
    let was = picture(live)
    try! s.ingest(tree: live, profile: "ann", id: id, kind: .manual, createdAt: now)
    put(live + "/deep/t.jsonl", bytes(live + "/deep/t.jsonl") + transcript(1000, &rng))
    try! s.ingest(tree: live, profile: "ann", id: second, kind: .manual, createdAt: now + 1)
    check(try! s.ids("ann").sorted() == [id, second] && s.ids("nobody").isEmpty, "a profile's backups by their names, none for one without")
    for cold in [false, true] {
        if cold { check(try! s.compactOlder(stop: { true }) == (0, []) && !(try! s.load("ann", id)).compacted, "asked to stop before the first: none is made cold, for the next time"); try! s.compactOlder(); check(try! s.load("ann", id).compacted, "…which does it") }
        check(try! s.contents("ann", id, "backup.json", max: 100) == Data("{\"a\":1}".utf8) && s.contents("ann", id, "empty", max: 0) == Data() && s.contents("ann", id, "none", max: 100) == nil
              && refused(thrown { _ = try s.contents("ann", id, "deep/t.jsonl", max: 100) }), "one file of it (\(cold ? "cold" : "hot")): its bytes, nil for none, never one larger than asked for")
        var u: BackupCAS.Unpacked? = try! s.unpack("ann", id)
        check(picture(u!.folder.path) == was, "unpacked (\(cold ? "cold" : "hot")): the folder exactly as it was")
        // whatever goes meanwhile, what is unpacked stays readable, and its contents are cleared away only after it
        if cold {
            try! s.delete("ann", id)
            let kept = try! s.gc()
            check(kept.blobs == 0 && picture(u!.folder.path) == was, "deleted while it is read: nothing goes from under the reader")
        }
        let at = u!.folder.path
        u = nil
        check(!fm.fileExists(atPath: at) && BackupCAS.names(s.path("staging")).isEmpty, "let go: nothing is left of it")
    }
    check(try! s.gc().blobs > 0 && s.list().snapshots.map(\.id) == [second] && thrown { try s.verify(try s.load("ann", second)) } == nil, "…and then what only it needed goes")
    let m = try! s.load("ann", second); flip(blobPath(s, m.files.first { $0.path == "backup.json" }!.chunks[0].blob))
    check(damaged(thrown { _ = try s.unpack("ann", second) }) && damaged(thrown { _ = try s.contents("ann", second, "backup.json", max: 100) }) && BackupCAS.names(s.path("staging")).isEmpty, "a damaged one isn't unpacked, and leaves nothing half done")
    check(BackupCAS.isStore(s.place) && !BackupCAS.isStore(URL(fileURLWithPath: live)), "a store says what it is; another folder doesn't")
}

// ============ the budget ============
do {
    check(BackupRetention.Policy() == .init(mode: .ask, budgetBytes: 10 * 1024 * 1024 * 1024, keepLast: 5, keepDays: 30), "by default: ask, 10 GB, the last 5 and 30 days")
    let s = store("budget"), live = dir("budget-live")
    check(BackupRetention.policy(s) == .init(), "no policy kept: the default")
    var ids: [String] = []
    for i in 0..<10 {
        put(live + "/t.bin", noise(300_000 + i))                            // (nothing shared between two of them)
        ids.append(newID())
        try! s.ingest(tree: live, profile: "ann", id: ids[i], kind: i == 1 ? .manual : .auto, pinned: i == 2, createdAt: now.addingTimeInterval(Double(i - 60) * day))
    }
    let tight = BackupRetention.Policy(mode: .ask, budgetBytes: 1_000_000, keepLast: 5, keepDays: 30)
    let asked = try! BackupRetention.sweep(s, profiles: ["ann"], held: [ids[4]], policy: tight, now: now)
    check(asked.plan.overBudget && asked.plan.candidates.map(\.id) == [ids[0], ids[3]] && asked.deleted.isEmpty && s.list().snapshots.count == 10,
          "ask: of 10, the last 5, the manual, the pinned and the held one stay; two may go, and none has")
    func disk() -> Int64 { DiskSize.measure([s.path("blobs")])!.exclusive }
    let was = disk()
    check(asked.plan.physicalBytes == was && was > 2_500_000, "what they take is what the disk says")
    check(refused(thrown { _ = try BackupRetention.apply(asked.plan.candidates, s, profiles: ["ann"], policy: tight, confirmed: false, now: now) }) && s.list().snapshots.count == 10, "no answer: nothing goes")
    try! s.pin("ann", ids[3], true)
    let went = try! BackupRetention.apply(asked.plan.candidates, s, profiles: ["ann"], held: [ids[4]], policy: tight, confirmed: true, now: now)
    check(went.deleted.map(\.id) == [ids[0]] && went.freedBytes == was - disk() && went.freedBytes == went.plan.reclaimableBytes && went.freedBytes >= 300_000,
          "yes: the one that may still go goes, the one pinned since stays, and the disk has back exactly what was said")
    try! s.pin("ann", ids[3], false)
    // auto: only as much as the budget needs, the oldest first
    let two = try! BackupRetention.plan(s, profiles: ["ann"], policy: tight, now: now)
    let auto = BackupRetention.Policy(mode: .auto, budgetBytes: two.physicalBytes - 1, keepLast: 5, keepDays: 30)
    let r = try! BackupRetention.sweep(s, profiles: ["ann"], policy: auto, now: now)
    check(two.candidates.map(\.id) == [ids[3], ids[4]] && r.deleted.map(\.id) == [ids[3]], "auto, one byte over: the oldest one goes, not both")
    // everything old, the newest ones damaged
    for i in 6..<10 { let m = try! s.load("ann", ids[i]); flip(blobPath(s, m.blobs.first!)) }
    let late = now.addingTimeInterval(500 * day), all = BackupRetention.Policy(mode: .auto, budgetBytes: 0, keepLast: 0, keepDays: 0)
    let sick = try! BackupRetention.sweep(s, profiles: ["ann"], policy: all, now: late)
    check(sick.deleted.map(\.id) == [ids[6]] && Set(s.list().snapshots.map(\.id)).isSuperset(of: [ids[5], ids[4]]),
          "auto, no budget, the newest four damaged: the two newest good ones stay, however old; a damaged one past the last three may go")
    let sicker = s.list().snapshots.filter { $0.id == ids[5] || $0.id == ids[4] || $0.id == ids[1] }
    for m in sicker { flip(blobPath(s, m.blobs.first!)) }
    check(try! BackupRetention.plan(s, profiles: ["ann"], policy: all, now: late).candidates.isEmpty, "fewer than two good ones: none may go")
    // what the page goes on saying after another look
    let list = BackupRetention.mayGo + "ann · 2 Nov 2026"
    check(BackupRetention.carried(list, was: two.candidates, now: two.candidates) == list, "the list of what may go stays while the same backups may")
    check(BackupRetention.carried(list, was: two.candidates, now: Array(two.candidates.dropFirst())) == nil && BackupRetention.carried(list, was: two.candidates, now: []) == nil
          && BackupRetention.carried(list, was: [two.candidates[0]], now: two.candidates) == nil && BackupRetention.carried(list, was: two.candidates, now: two.candidates.reversed()) == nil,
          "…and goes when one went, all went, one more may or they are others")
    check(BackupRetention.carried("Deleted 1 backup.", was: two.candidates, now: []) == "Deleted 1 backup." && BackupRetention.carried("", was: two.candidates, now: []) == "" && BackupRetention.carried(nil, was: [], now: two.candidates) == nil,
          "…while what was said of something done stays whatever may go now")
    // Keep the last says 12: 12 stay, not five
    check([1, 3, 5, 12, 50].map { BackupRetention.Policy(keepLast: $0).last } == [3, 3, 5, 12, 50], "how many are kept is what was said, from 3 up")
    let many = store("budget-many"), manyLive = dir("budget-many-live")
    var all14: [String] = []
    for i in 0..<14 {
        put(manyLive + "/t.bin", noise(20_000 + i)); all14.append(newID())
        try! many.ingest(tree: manyLive, profile: "ann", id: all14[i], kind: .auto, createdAt: now.addingTimeInterval(Double(i - 60) * day))
    }
    let twelve = BackupRetention.Policy(mode: .auto, budgetBytes: 0, keepLast: 12, keepDays: 0)
    check(try! BackupRetention.plan(many, profiles: ["ann"], policy: twelve, now: now).candidates.map(\.id) == Array(all14.prefix(2)), "keep the last 12 of 14: two may go")
    // (the policy given goes before the one kept with the store, which says five)
    let swept = try! BackupRetention.daily(many, profiles: ["ann"], policy: twelve, now: now)
    check(swept?.deleted.map(\.id) == Array(all14.prefix(2)) && Set(many.list().snapshots.map(\.id)) == Set(all14.suffix(12)), "auto, no budget: 12 are left")
    // once a day, by the policy kept with the store
    let d = store("daily")
    try! BackupRetention.setPolicy(auto, d)
    check(BackupRetention.policy(d) == auto, "the policy is kept with the backups")
    put(d.path("policy.json"), Data("{".utf8))
    check(BackupRetention.policy(d) == .init(), "one that can't be read is the default: ask")
    check(try! BackupRetention.daily(d, profiles: [], now: now) != nil && BackupRetention.daily(d, profiles: [], now: now + 3600) == nil && BackupRetention.daily(d, profiles: [], now: now + 86400) != nil
          && BackupRetention.daily(d, profiles: [], now: now) != nil, "the look is once a day, and a clock set back doesn't stop it")
}

// ============ profiles that are gone ============
do {
    let place = dir("orphans"), s = store("orphans"), live = dir("orphans-live"), url = URL(fileURLWithPath: place)
    put(live + "/t.bin", noise(700_000))
    let mine = newID(), theirs = [newID(), newID()]
    try! s.ingest(tree: live, profile: "ann", id: mine, kind: .auto, createdAt: now)
    let shared = picture(live)
    try! s.ingest(tree: live, profile: "gone", id: theirs[0], kind: .auto, createdAt: now)
    put(live + "/t.bin", noise(500_000))
    let last = picture(live)
    try! s.ingest(tree: live, profile: "gone", id: theirs[1], kind: .manual, createdAt: now + day)
    try! fm.removeItem(atPath: live)
    let old = legacy(place, "older", newID(), now, &rng), oldPicture = picture(old.folder)
    _ = dir("orphans/holiday pictures")
    try! s.compactOlder(active: ["ann"])
    check(try! s.load("gone", theirs[1]).compacted && !(try! s.load("ann", mine)).compacted, "the newest of a profile that is gone is made cold too")
    let found = try! BackupRetention.orphans(place: url, profiles: ["Ann"])!
    check(found.map(\.profile) == ["gone", "older"] && found[0].snapshots == 2 && found[1].legacy == 1 && found[0].newest == now + day, "orphans in either format, not a listed profile (by either case), the store or a folder of the person's")
    let own = try! s.load("gone", theirs[1]).blobs.reduce(Int64(0)) { $0 + (try! s.blobSizes()[$1] ?? 0) }
    check(found[0].physicalBytes == own && own >= 500_000 && found[1].physicalBytes == DiskSize.measure([old.folder])!.exclusive && found[1].physicalBytes > 0,
          "what one takes is the disk's private blocks: what it shares with a listed profile isn't counted")
    check(try! BackupRetention.orphans(place: url, profiles: nil) == nil, "no profile list: nobody is called gone")
    let every = BackupRetention.Policy(mode: .auto, budgetBytes: 0, keepLast: 0, keepDays: 0)
    check(try! BackupRetention.sweep(s, profiles: ["ann"], policy: every, now: now + 900 * day).deleted.isEmpty && s.list(profile: "gone").snapshots.count == 2, "no sweep takes an orphan's backup")

    let bin = dir("orphans-trash"); var binned: [URL] = []
    func toBin(_ u: URL) throws { let t = URL(fileURLWithPath: bin + "/" + u.lastPathComponent); try fm.moveItem(at: u, to: t); binned.append(t) }
    check(refused(thrown { try BackupRetention.trashOrphan("gone", place: url, profiles: ["ann"], confirmed: false, trash: toBin) })
          && refused(thrown { try BackupRetention.trashOrphan("ann", place: url, profiles: ["ann"], confirmed: true, trash: toBin) })
          && refused(thrown { try BackupRetention.trashOrphan("gone", place: url, profiles: nil, confirmed: true, trash: toBin) }) && binned.isEmpty, "not without a yes, not a listed profile, not with no list")
    check(refused(thrown { try BackupRetention.trashOrphan("gone", place: url, profiles: ["ann"], held: [theirs[1]], confirmed: true, trash: toBin) })
          && refused(thrown { try BackupRetention.trashOrphan("older", place: url, profiles: ["ann"], held: [old.id], confirmed: true, trash: toBin) })
          && binned.isEmpty && s.list(profile: "gone").snapshots.count == 2 && picture(old.folder) == oldPicture, "not while an unfinished switch names one of them, in either format")
    try! s.pin("gone", theirs[0], true)
    check(refused(thrown { try BackupRetention.trashOrphan("gone", place: url, profiles: ["ann"], confirmed: true, trash: toBin) }) && binned.isEmpty, "not while one is pinned")
    try! s.pin("gone", theirs[0], false)
    struct Full: Error {}
    check(thrown { try BackupRetention.trashOrphan("gone", place: url, profiles: ["ann"], confirmed: true, trash: { _ in throw Full() }) } != nil && s.list(profile: "gone").snapshots.count == 2
          && s.list().snapshots.allSatisfy { m in thrown { try s.verify(m) } == nil }, "a Trash that won't take it: they are still there")
    try! BackupRetention.trashOrphan("gone", place: url, profiles: ["ann"], held: [mine, old.id], confirmed: true, trash: toBin)
    check(s.list().snapshots.map(\.id) == [mine] && thrown { try s.verify(try s.load("ann", mine)) } == nil && blobsThere(s) == (try! s.load("ann", mine)).blobs, "a yes: they are gone from the store, and the listed profile's are whole")
    let again = try! BackupCAS.existing(binned[0])!
    try! again.restore("gone", theirs[0], to: URL(fileURLWithPath: home + "/orphans-a")); try! again.restore("gone", theirs[1], to: URL(fileURLWithPath: home + "/orphans-b"))
    check(picture(home + "/orphans-a") == shared && picture(home + "/orphans-b") == last, "what is in the Trash is a store that opens, and both come back from it")
    // one whose folder in the store can't be listed: what is held there isn't known, so nothing goes, in the store or beside it
    try! s.ingest(tree: old.folder, profile: "older", id: newID(), kind: .auto, createdAt: now)
    chmod(s.path("snapshots/older"), 0)
    let shut = thrown { try BackupRetention.trashOrphan("older", place: url, profiles: ["ann"], confirmed: true, trash: toBin) }
    chmod(s.path("snapshots/older"), 0o700)
    check(shut == .failed("couldn't list the folder older", EACCES) && binned.count == 1 && picture(old.folder) == oldPicture && s.list(profile: "older").snapshots.count == 1, "one that can't be listed whole stays whole")
    // one whose original still waits in .retired: the copy that proves it stays too
    let taken = legacy(place, "taken", newID(), now, &rng)
    try! s.migrate(taken, launch: "L")
    check(refused(thrown { try BackupRetention.trashOrphan("taken", place: url, profiles: ["ann"], confirmed: true, trash: toBin) }) && binned.count == 1 && s.retired().map(\.profile) == ["taken"] && s.list(profile: "taken").snapshots.count == 1,
          "nor while the original of one of them is still kept")
    try! s.recordStart("L1"); try! s.recordStart("L2")
    try! s.trashRetired(taken.id, confirmed: true, trash: toBin)
    try! BackupRetention.trashOrphan("taken", place: url, profiles: ["ann"], confirmed: true, trash: toBin)
    check(binned.count == 3 && s.retired().isEmpty && s.list(profile: "taken").snapshots.isEmpty, "…once that is in the Trash, they go")
    try! s.delete("older", s.list(profile: "older").snapshots[0].id); try! s.gc()
    try! BackupRetention.trashOrphan("older", place: url, profiles: ["ann"], confirmed: true, trash: toBin)
    check(picture(bin + "/older/" + old.id) == oldPicture && (try! BackupRetention.orphans(place: url, profiles: ["ann"])!).isEmpty && fm.fileExists(atPath: place + "/holiday pictures"), "one of the first format goes as its folder; the person's own folder stays")
}

// ============ the billing journal ============
do {
    let utc = ISO8601DateFormatter()
    func date(_ s: String) -> Date { utc.date(from: s + "T12:00:00Z")! }
    var revision = 0
    func line(_ at: Date) -> Data { revision += 1; return Data("{\"at\":\"\(utc.string(from: at))\",\"change\":\"edit\",\"revision\":\(revision),\"x\":\"\(rng.next())\"}\n".utf8) }
    @Sendable func say(_ folder: String, _ d: Data) {
        let fd = open(folder + "/journal.jsonl", O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600); defer { close(fd) }
        _ = d.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
    }
    func archive(_ folder: String, _ month: String) -> Data? { try? (bytes(folder + "/archive/\(month).jsonl.lzfse") as NSData).decompressed(using: .lzfse) as Data }

    let a = dir("journal/a"); var all = Data()
    var j = JournalRotation(folder: URL(fileURLWithPath: a))
    check(try! j.rotate(now: date("2026-12-05")) == .notDue && j.history() == Data() && !fm.fileExists(atPath: a + "/archive"), "no journal: nothing to do, and nothing is made")
    let clean = JournalRotation(folder: URL(fileURLWithPath: home + "/journal/none/billing"))
    check(thrown { guard try clean.rotate(now: date("2026-12-05")) == .notDue, try clean.history() == Data(), try clean.months() == [] else { throw CASError.damaged("") } } == nil
          && !fm.fileExists(atPath: home + "/journal/none"), "…nor when its folder isn't there yet, on a new Mac")
    for d in ["2026-10-03", "2026-10-30", "2026-11-02"] { let l = line(date(d)); all += l; say(a, l) }
    let october = all.prefix(all.count / 3 * 2)
    let r = try! j.rotate(now: date("2026-12-05"))
    check(r == .settling && !fm.fileExists(atPath: a + "/journal.jsonl") && archive(a, "2026-10").map { october.starts(with: $0) || $0.count > 0 } == true && archive(a, "2026-11") != nil && (try! j.history()) == all,
          "months gone by: each in its own archive, and the history is every byte in order")
    let late = line(date("2026-12-05")); all += late
    let fd = open(a + "/archive/closing.jsonl", O_WRONLY | O_APPEND); _ = late.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }; close(fd)
    let new = line(date("2026-12-06")); say(a, new)
    check(try! j.history() == all + new, "a line a late writer put in the closed journal is in the history")
    all += new
    check(try! j.rotate(now: date("2026-12-07")) == .done && !fm.fileExists(atPath: a + "/archive/closing.jsonl") && j.history() == all, "a day later the closed journal is gone, the late line in the archive")
    check(try! j.rotate(now: date("2026-12-08")) == .notDue && bytes(a + "/journal.jsonl") == new, "this month's lines aren't due")
    j.limit = 50
    check(try! j.rotate(now: date("2026-12-09")) == .settling && archive(a, "2026-12")!.suffix(new.count) == new && j.history() == all, "larger than the limit: closed before its month is over")
    var st = stat(), dirst = stat()
    stat(a + "/archive/2026-12.jsonl.lzfse", &st); stat(a + "/archive", &dirst)
    check(st.st_mode & 0o777 == 0o600 && dirst.st_mode & 0o777 == 0o700, "the archives are the owner's only")

    // stopped anywhere, any number of times
    struct Crash: Error {}
    var whole = true, stops = 0
    for n in 0..<30 {
        let f = dir("journal/r\(n)"); var expect = Data(), clock = date("2026-01-10")
        var k = JournalRotation(folder: URL(fileURLWithPath: f), limit: Int64([200, 2000, 1 << 20].randomElement(using: &rng)!), settle: [0, 60].randomElement(using: &rng)!)
        for _ in 0..<14 {
            clock += Double.random(in: 0...20, using: &rng) * day
            for _ in 0..<Int.random(in: 0...6, using: &rng) {
                // (now and then a clock set back or ahead, a line that is none, one with no date)
                let l = [line(clock), line(clock), line(clock + Double.random(in: -90...90, using: &rng) * day), Data("not json\n".utf8), Data("{\"revision\":1}\n".utf8)].randomElement(using: &rng)!
                expect += l; say(f, l)
            }
            let at = JournalRotation.Stage.allCases.randomElement(using: &rng)!
            if Bool.random(using: &rng) { k.seam = { if $0 == at { throw Crash() } } }
            do { try k.rotate(now: clock) } catch is Crash { stops += 1 } catch { whole = hold(false, "round \(n): \(error)") }
            k.seam = nil
            whole = hold((try? k.history()) == expect, "round \(n): the history isn't what was written") && whole
        }
        let months = try! k.months()
        whole = hold(months == months.sorted() && Set(months).count == months.count, "round \(n): the archives") && whole
    }
    check(whole && stops > 20, "30 random journals, stopped half way \(stops) times: never a byte lost, doubled or moved")

    // a clock set back while the closed journal waits for late writers: it waits on, from there
    do {
        let c = dir("journal/clock"), at = date("2026-12-05"), back = at - 3600, closing = c + "/archive/closing.jsonl"
        let r = JournalRotation(folder: URL(fileURLWithPath: c), limit: 10, settle: 60)
        var expect = line(at); say(c, expect)
        let first = try! r.rotate(now: at), second = try! r.rotate(now: back)
        check(first == .settling && second == .settling && fm.fileExists(atPath: closing), "a clock set back an hour: the closed journal isn't taken for settled")
        let l = line(at); expect += l; append(closing, l)
        check(try! r.rotate(now: back + 59) == .settling && fm.fileExists(atPath: closing) && r.history() == expect, "…a writer that still had it open loses nothing")
        check(try! r.rotate(now: back + 60) == .done && !fm.fileExists(atPath: closing) && r.history() == expect, "…and it goes once the wait is over by the clock as it is now, not an hour later")
    }

    // the very first rotation, right after `history` found no archive
    do {
        let f = dir("journal/first"), l = line(date("2026-11-02")); say(f, l)
        var r = JournalRotation(folder: URL(fileURLWithPath: f))
        let other = r
        var ran = 0
        r.unarchived = { ran += 1; try other.rotate(now: date("2026-12-05")) }
        check(try! r.history() == l && ran == 1 && !fm.fileExists(atPath: f + "/journal.jsonl"), "the first rotation ever in the middle of a reading: the history is whole")
        chmod(f + "/archive", 0)
        let shut = thrown { _ = try r.months() }, unread = thrown { _ = try r.history() }
        chmod(f + "/archive", 0o700)
        check(shut == .failed("couldn't list the folder archive", EACCES) && unread != nil && (try! r.months()) == ["2026-11"], "archives that can't be listed are an error, not none")
    }

    // writers that know nothing of it. The clock is the check's own and goes past `settle` only when no writer is between opening the journal
    // and having written its line (`writing`, held for each line): what `settle` stands for, however long the machine keeps a thread waiting.
    // The rotations themselves take no part in that: each runs among the writers
    let w = dir("journal/w"), k = JournalRotation(folder: URL(fileURLWithPath: w), limit: 3000, settle: 60), stamp = utc.string(from: date("2026-12-05"))
    // (a writer's line is one block of this queue; a barrier block waits for the lines being written and holds back the next)
    let writing = DispatchQueue(label: "journal.writing", attributes: .concurrent)
    // (each writes 1500 lines, and then goes on until the journal was closed under them more than once: a disk that takes seconds to flush
    // one rotation must not leave the others without a writer beside them)
    let writers = DispatchGroup()
    let go = OSAllocatedUnfairLock(initialState: (enough: false, written: [0, 0, 0, 0]))
    @Sendable func more() -> Bool { go.withLock { !$0.enough } }
    for t in 0..<4 {
        writers.enter()
        Thread.detachNewThread {
            var i = 0
            while i < 1500 || more() {
                let text = Data("{\"at\":\"\(stamp)\",\"w\":\(t),\"i\":\(i)}\n".utf8)
                writing.sync { say(w, text) }
                i += 1
                // (past the first 1500 only as many as the wait needs)
                if i >= 1500 { usleep(500) }
            }
            let count = i
            go.withLock { $0.written[t] = count }
            writers.leave()
        }
    }
    var turns = 0, clock = date("2026-12-05"), closed = 0
    while writers.wait(timeout: .now()) == .timedOut {
        if try! k.rotate(now: clock) == .settling { closed += 1 }
        if closed > 1 { go.withLock { $0.enough = true } }
        turns += 1
        writing.sync(flags: .barrier) {}
        clock += 61
    }
    while try! k.rotate(now: clock) == .settling { clock += 61 }
    let written = go.withLock { $0.written }
    let said = String(decoding: try! k.history(), as: UTF8.self).split(separator: "\n").map(String.init)
    let inOrder = (0..<4).allSatisfy { t in said.filter { $0.contains("\"w\":\(t),") } == (0..<written[t]).map { "{\"at\":\"\(stamp)\",\"w\":\(t),\"i\":\($0)}" } }
    let lines = written.reduce(0, +)
    check(lines >= 6000 && said.count == lines && inOrder && closed > 1 && !fm.fileExists(atPath: w + "/archive/closing.jsonl"),
          "four writers beside \(turns) rotations, \(closed) of which closed the journal: all \(lines) lines, each writer's in order")

    // an archive that is damaged
    let packed = a + "/archive/2026-10.jsonl.lzfse", kept = bytes(packed)
    put(packed, kept.prefix(kept.count / 2))
    check(thrown { _ = try j.history() } != nil, "an archive that can't be read is an error, not a gap")
    put(packed, kept)
    check(try! j.history() == all, "…and whole again it reads")
    let b = dir("journal/b"), h = JournalRotation(folder: URL(fileURLWithPath: b), settle: 0), before = line(date("2026-10-01"))
    say(b, before); try! h.rotate(now: date("2026-11-05"))
    put(b + "/archive/2026-10.jsonl.lzfse", Data("junk".utf8))
    let more = line(date("2026-10-02")); say(b, more)
    check(damaged(thrown { try h.rotate(now: date("2026-12-05")) }) && bytes(b + "/archive/closing.jsonl") == more && bytes(b + "/archive/2026-10.jsonl.lzfse") == Data("junk".utf8), "a damaged archive is never written over, and the lines meant for it stay in the closed journal")
}

// ============ the page ============
MainActor.assumeIsolated {
    let gb: Int64 = 1 << 30
    typealias S = StorageInspectorState
    check(StorageText.size(10 * gb) == "10\u{00A0}GB" && StorageText.size(-5) == StorageText.size(0), "the budget of 10 GB reads 10 GB")
    let calm = S.Budget(usedBytes: 3 * gb), asks = S.Budget(usedBytes: 14 * gb, candidates: 7, reclaimableBytes: 5 * gb), stuck = S.Budget(usedBytes: 14 * gb, candidates: 7, reclaimableBytes: 5 * gb, unreadable: 1)
    let auto = S.Budget(mode: .auto, usedBytes: 14 * gb, candidates: 7, reclaimableBytes: 5 * gb)
    check(calm.limitBytes == 10 * gb && calm.mode == .ask && !calm.asks && asks.asks && !auto.asks && !stuck.asks && !S.Budget(usedBytes: 14 * gb).asks, "the page asks only over the budget, in ask, with something that may go and nothing unreadable")
    check(StorageText.budget(asks).detail.contains("7 older backups may go") && StorageText.budget(stuck).detail.hasPrefix("1 backup can't be read") && StorageText.budget(auto).detail.contains("daily look")
          && StorageText.budget(calm).detail.contains("asks before it deletes"), "each says what will happen")
    let folders = StorageText.budget(S.Budget(usedBytes: 3 * gb, compact: false))
    check(folders.title == StorageText.budget(calm).title && folders.detail.contains("as Backups above says") && !folders.detail.contains("always stay"), "backups that are folders go by the Backups card's rules, and nothing else is promised")
    check(StorageText.share(5, of: 0) == 0 && StorageText.share(20, of: 10) == 1 && StorageText.count(1, "backup") == "1 backup" && StorageText.count(0, "backup") == "0 backups", "shares are held inside the bar; one is singular")
    let orphan = S.Orphan(id: "o1", name: "Old work", backups: 4, newest: "2 Dec 2026", physicalBytes: 2 * gb, logicalBytes: 9 * gb)
    var pinned = orphan; pinned.pinned = true
    check(StorageText.orphan(orphan) == "4 backups · newest 2 Dec 2026" && StorageText.orphan(pinned).hasSuffix("one is pinned"), "a removed profile's line")
    check(StorageText.budget(asks).title == "Backups take 14\u{00A0}GB, over the budget of 10\u{00A0}GB" && StorageText.budget(calm).title == "Backups take 3\u{00A0}GB of 10\u{00A0}GB", "over the budget, it says so")

    @MainActor func host(_ v: some View, face: FaceTheme, width: CGFloat) -> NSView {
        let h = NSHostingView(rootView: v.frame(width: width).padding(16).background(face.light ? Color.hex(0xd9dbe0) : Color.hex(0x17181b))
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark))
        h.appearance = NSAppearance(named: face.light ? .aqua : .darkAqua)
        h.frame = CGRect(origin: .zero, size: h.fittingSize)
        h.layoutSubtreeIfNeeded()
        return h
    }
    @MainActor func draw(_ v: some View, _ name: String?, face: FaceTheme = .of(.std), width: CGFloat) -> CGSize {
        let h = host(v, face: face, width: width)
        if let name, let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
            h.cacheDisplay(in: h.bounds, to: rep)
            let out = URL(fileURLWithPath: home).deletingLastPathComponent().appendingPathComponent("out")
            try? fm.createDirectory(at: out, withIntermediateDirectories: true)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        return h.fittingSize
    }
    let kinds = [S.Category(id: "b", name: "Backups", physicalBytes: 10 * gb + gb / 2, logicalBytes: 31 * gb), .init(id: "r", name: "Set aside after compacting", physicalBytes: 3 * gb, logicalBytes: 12 * gb),
                 .init(id: "o", name: "Backups of removed profiles", physicalBytes: 2 * gb, logicalBytes: 9 * gb), .init(id: "j", name: "Billing journal", physicalBytes: 40_000, logicalBytes: 2_100_000)]
    let long = S.Orphan(id: "o2", name: "A profile with quite a long name that goes on and on", backups: 1, physicalBytes: 40_000_000, logicalBytes: 90_000_000, pinned: true)
    let full = S(budget: asks, categories: kinds, orphans: [orphan, long], compaction: .offered(backups: 23, bytes: 8 * gb), measured: "measured 14:02",
                 note: "May go: Work · 2 Nov 2026 · 1.2\u{00A0}GB listed; Home · 9 Nov 2026 · 640\u{00A0}MB listed; and 5 more.")
    let steps: [(String, S.Compaction)] = [("none", .none), ("running", .running(done: 9, total: 23)), ("proving", .proving(backups: 23, starts: 1, needed: 2)), ("ready", .ready(backups: 23, bytes: 8 * gb)), ("stopped", .stopped("One backup can't be read. The originals are where they were."))]
    for (n, face) in [("std", FaceTheme.of(.std)), ("black", .of(.black)), ("silver", .of(.silver))] {
        for (w, width) in [("wide", CGFloat(720)), ("narrow", 400)] {
            let size = draw(StorageInspectorView(state: full, actions: .init()), "storage-full-\(n)-\(w)", face: face, width: width)
            _ = hold(size.width == width + 32, "the page is \(size.width) wide in \(width + 32)")
        }
    }
    for (n, c) in steps { _ = draw(StorageInspectorView(state: S(budget: n == "stopped" ? stuck : n == "ready" ? auto : calm, compaction: c), actions: .init()), "storage-\(n)", width: 560) }
    _ = draw(StorageInspectorView(state: S(budget: calm), actions: .init()), "storage-empty", width: 560)

    // the keys that ask: none moves or changes its size, and each label fits
    let ask = { (on: Bool, plain: String?) in StorageAsk(plain: plain, ask: "Move to Trash…", yes: "Move now", question: "Move 4 backups of Old work to the Trash?", width: 116, first: {}, confirmed: {}, asking: on) }
    let off = draw(ask(false, "Inspect"), "ask-off", width: 400), on = draw(ask(true, "Inspect"), "ask-on", width: 400), bare = draw(ask(false, nil), "ask-alone", width: 400)
    _ = draw(ask(true, nil), "ask-alone-on", width: 400)
    check(on.width == off.width && on.height > off.height && bare == off, "asked: the question comes under the keys, and a key that isn't there keeps its place (\(off), \(on))")
    let font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    let fits = [("Show them", 92.0), ("Delete…", 92), ("Delete now", 92), ("Make compact", 92), ("Try again", 92), ("Keep", 92), ("Move to Trash…", 116), ("Move now", 116), ("Inspect", 116)].allSatisfy { ($0.0 as NSString).size(withAttributes: [.font: font]).width <= $0.1 }
    check(fits, "every label fits its key, whose width is fixed")
    let key = { (s: String, next: Bool) in draw(Button(action: {}) { Text(s).lineLimit(1).frame(width: 116) }.buttonStyle(.sentenceKey(next: next)), nil, width: 300) }
    check(key("Inspect", false) == key("Move now", true) && key("Move to Trash…", false) == key("Keep", false), "a key is as large with either label")
}

let (passed, failed) = tally.withLock { $0 }
print("storagecas checks: \(passed) passed, \(failed) failed (seed \(seed))")
exit(failed == 0 ? 0 : 1)
