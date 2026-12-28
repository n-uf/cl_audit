// What cl_audit's data takes on the disk (Sources/StorageMeasure.swift), on a made-up data folder with real APFS clones
// (fclonefileat): blocks two clones share against blocks a write gave one of them for itself, each category's own sums, a hard
// link counted once, links not followed, and that the look writes nothing and its words name nobody.
//
// Runs only with HOME and CFFIXED_USER_HOME = .../Checks/.work/storage/home (Checks/run.sh sets and guards it). The real data
// folder is never looked at. The home must be on an APFS volume (clones); the suite is red where it isn't.
import Foundation

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/storage/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
@MainActor func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1; print("ok: \(what)") } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
// (computed and nonisolated, so the functions below that are on no actor can use it)
nonisolated var fm: FileManager { .default }
let mb = 1 << 20
let data = URL(fileURLWithPath: "\(home)/Library/Application Support/usage-n-uf")
func at(_ p: String) -> String { data.appendingPathComponent(p).path }
func folder(of p: String) { try! fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true) }

/// Bytes nothing can shrink, and on the disk before anyone asks for their blocks (APFS gives a file its blocks when it is flushed).
func write(_ p: String, _ bytes: Int, at offset: Int = 0) {
    folder(of: p)
    let fd = open(p, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { fatalError("can't write \(p)") }
    defer { close(fd) }
    var b = [UInt8](repeating: 0, count: bytes)
    arc4random_buf(&b, bytes)
    guard pwrite(fd, b, bytes, off_t(offset)) == bytes, fsync(fd) == 0 else { fatalError("can't write \(p)") }
}
/// `to` as a clone of `from`, through the call a backup uses.
func clone(_ from: String, _ to: String) {
    folder(of: to)
    let fd = open(from, O_RDONLY)
    defer { close(fd) }
    guard fd >= 0, fclonefileat(fd, AT_FDCWD, to, 0) == 0 else {
        print("FAIL: no clone could be made here (\(String(cString: strerror(errno)))): is this an APFS volume?"); exit(1)
    }
}
func sizes(files: Int, logical: Int, allocated: Int, unique: Int, once: Int) -> StorageMeasure.Sizes {
    StorageMeasure.Sizes(files: files, logicalBytes: Int64(logical), allocatedBytes: Int64(allocated), uniquePrivateBytes: Int64(unique),
                         allocatedOncePerCloneBytes: Int64(once))
}
let profiles: Set<String> = ["ann", "caf\u{e9}"]
func measure(_ apps: [URL] = []) -> StorageMeasure.Report { StorageMeasure.measure(folder: data, profiles: profiles, dockIconApps: apps) }

// ============ nothing there ============
let none = measure([URL(fileURLWithPath: "\(home)/none.app")])
check(none.total == StorageMeasure.Sizes() && none.foldersNotMeasured == 0 && none.dockIconAppCount == 0, "no data folder: zeros, nothing said to be missed")

// ============ clones: shared, then diverged ============
let live = "\(home)/live/transcript.jsonl"
write(live, 4 * mb)
clone(live, at("backups/ann/20261201-000000-aaaa/transcripts/t.jsonl"))
clone(live, at("backups/ann/20261202-000000-bbbb/transcripts/t.jsonl"))
clone(live, at("backups/gone/20261101-000000-cccc/transcripts/t.jsonl"))
var r = measure()
check(r[.backupsActive] == sizes(files: 2, logical: 8 * mb, allocated: 8 * mb, unique: 0, once: 4 * mb),
      "two exact clones: 8 MB listed, none of it private, 4 MB once for the clone (\(r[.backupsActive]))")
check(r[.backupsOrphaned] == sizes(files: 1, logical: 4 * mb, allocated: 4 * mb, unique: 0, once: 4 * mb), "a removed profile's clone: private to nobody")
check(r.total.allocatedOncePerCloneBytes == Int64(4 * mb) && r.total.allocatedBytes == Int64(12 * mb), "all together: the clone found in two categories counts once in the total")
check(r.activeProfileFolders == 1 && r.orphanedProfileFolders == 1 && r.profileListRead && r.filesWithoutPrivateSize == 0, "one folder of a listed profile, one of a removed one")

// 1 MB of the removed profile's copy written over: exactly those blocks are its own now
write(at("backups/gone/20261101-000000-cccc/transcripts/t.jsonl"), mb, at: mb)
r = measure()
check(r[.backupsOrphaned] == sizes(files: 1, logical: 4 * mb, allocated: 4 * mb, unique: mb, once: 4 * mb),
      "1 MB of a clone written over: 1 MB private, its other 3 MB still shared (\(r[.backupsOrphaned]))")
check(r[.backupsActive].uniquePrivateBytes == 0, "…the clones it left are still shared among themselves")
check(r.total.allocatedOncePerCloneBytes == Int64(8 * mb), "…and it is no exact clone any more: counted on its own")

// 2 MB appended to an active one: the new blocks only
write(at("backups/ann/20261202-000000-bbbb/transcripts/t.jsonl"), 2 * mb, at: 4 * mb)
r = measure()
check(r[.backupsActive] == sizes(files: 2, logical: 10 * mb, allocated: 10 * mb, unique: 2 * mb, once: 10 * mb), "2 MB appended to a clone: 2 MB private (\(r[.backupsActive]))")

// the original and the other clones gone: what only they shared becomes the last one's
try! fm.removeItem(atPath: live)
try! fm.removeItem(atPath: at("backups/ann/20261202-000000-bbbb"))
try! fm.removeItem(atPath: at("backups/gone"))
r = measure()
check(r[.backupsActive] == sizes(files: 1, logical: 4 * mb, allocated: 4 * mb, unique: 4 * mb, once: 4 * mb), "the last of its clones: all 4 MB private")

// ============ the categories ============
write(at("backups/cafe\u{301}/20261203-000000-dddd/x"), mb)          // the listed profile's id, its accent spelt the other way
write(at("backups/.export-1/x"), mb)
write(at("restores/1/journal.jsonl"), mb)
write(at("billing/journal.jsonl"), 2 * mb)
write(at("limit-history/ann.json"), 3 * mb)
write(at("readings/v2/a/r.json"), 4 * mb)
write(at("readings/old.json"), mb)
write(at("status/ann.json"), mb)
write(at("accounts.json"), mb)
let app = URL(fileURLWithPath: "\(home)/Applications/cl_audit Ann.app")
write(app.appendingPathComponent("Contents/MacOS/UsageDock").path, 2 * mb)
r = measure([app])
func plain(_ n: Int, files: Int = 1) -> StorageMeasure.Sizes { sizes(files: files, logical: n, allocated: n, unique: n, once: n) }
check(r[.backupsActive] == plain(5 * mb, files: 2) && r.activeProfileFolders == 2 && r[.backupsOrphaned].files == 0,
      "a profile id with an accent is its folder's, however either spells it")
check(r[.restores] == plain(mb) && r[.billing] == plain(2 * mb) && r[.limitHistory] == plain(3 * mb) && r[.readingsV2] == plain(4 * mb),
      "restores, billing, the limit history and the shared readings, each its own")
check(r[.dockIconApps] == plain(2 * mb) && r.dockIconAppCount == 1, "the Dock icon apps")
check(r[.other] == plain(4 * mb, files: 4), "the rest: a backup's work folder, older readings, records, the profile list (\(r[.other]))")
check(StorageMeasure.Category.allCases.map { r[$0].allocatedBytes }.reduce(0, +) == r.total.allocatedBytes && r.total.files == 11, "the total is their sum")
let blind = StorageMeasure.measure(folder: data, profiles: nil)
check(!blind.profileListRead && blind[.backupsUnclassified] == r[.backupsActive] && blind[.backupsActive].files + blind[.backupsOrphaned].files == 0
      && blind.orphanedProfileFolders == 0, "no profile list: no backup is called orphaned")

// ============ compact storage and the originals set aside ============
write(at("backups/v2/x/y"), mb)
check(measure()[.backupsOrphaned] == plain(mb) && measure()[.backupsCompact].files == 0 && measure().orphanedProfileFolders == 1, "a folder v2 that no store.json is in: a profile's, as any other")
write(at("backups/v2/store.json"), 4096)
let hot = "\(home)/live/hot.jsonl"
write(hot, 3 * mb)
clone(hot, at("backups/v2/blobs/ab/ab.raw"))
write(at("backups/v2/snapshots/ann/20261204-000000-eeee/manifest.json"), 4096)
write(at("backups/.retired/20261101-000000-ffff/transcripts/t.jsonl"), 2 * mb)
write(at("backups/.retired/20261101-000000-ffff.json"), 4096)
do {
    let s = measure([app])
    check(s[.backupsCompact] == sizes(files: 4, logical: 4 * mb + 8192, allocated: 4 * mb + 8192, unique: mb + 8192, once: 4 * mb + 8192),
          "compact storage on its own: what its files are long, and of it only the blocks no original shares (\(s[.backupsCompact]))")
    check(s[.backupsRetired] == plain(2 * mb + 4096, files: 2), "the originals set aside, on their own")
    check(s[.backupsActive] == r[.backupsActive] && s[.backupsOrphaned].files == 0 && s[.other] == r[.other] && s.activeProfileFolders == 2 && s.orphanedProfileFolders == 0,
          "…and neither is a profile's folder, a removed one's or the rest")
    check(StorageMeasure.Category.allCases.map { s[$0].uniquePrivateBytes }.reduce(0, +) == s.total.uniquePrivateBytes, "the total is still their sum")
    let none = StorageMeasure.measure(folder: data, profiles: nil)
    check(none[.backupsCompact] == s[.backupsCompact] && none[.backupsRetired] == s[.backupsRetired], "…whether or not the profile list can be read")
    // every field and category an earlier version printed is still there
    let old = ["backupsActive", "backupsOrphaned", "backupsUnclassified", "restores", "billing", "limitHistory", "readingsV2", "dockIconApps", "other"]
    let said = (try? JSONSerialization.jsonObject(with: Data(s.json.utf8))) as? [String: Any], kinds = said?["categories"] as? [String: [String: Any]]
    check(Set(said?.keys.map { $0 } ?? []) == ["version", "categories", "total", "activeProfileFolders", "orphanedProfileFolders", "dockIconAppCount", "profileListRead", "backupsKeptElsewhere", "filesWithoutPrivateSize", "foldersNotMeasured"]
          && said?["version"] as? Int == 1 && old.allSatisfy { Set(kinds?[$0]?.keys.map { $0 } ?? []) == ["files", "logicalBytes", "allocatedBytes", "uniquePrivateBytes", "allocatedOncePerCloneBytes"] }
          && Set(kinds?.keys.map { $0 } ?? []) == Set(old + ["backupsCompact", "backupsRetired"]), "the JSON has every field it had, and two categories more")
    // backups elsewhere: only the folders the caller names
    write("\(home)/picked/v2/blobs/cd/cd.lzfse", mb); write("\(home)/picked/holiday.jpg", mb)
    let more = StorageMeasure.measure(folder: data, profiles: profiles, also: [("\(home)/picked/v2", .backupsCompact), ("\(home)/picked/.retired", .backupsRetired)])
    check(more[.backupsCompact].files == 5 && more[.backupsRetired] == s[.backupsRetired] && more.foldersNotMeasured == 0, "folders elsewhere count as what the caller says; one that isn't there, nothing; nothing beside them is looked at")
}
for p in [at("backups/v2"), at("backups/.retired"), hot, "\(home)/picked"] { try! fm.removeItem(atPath: p) }

// ============ hard links, links, holes, a closed folder ============
link(at("restores/1/journal.jsonl"), at("restores/1/again.jsonl"))
symlink(at("limit-history"), at("restores/1/elsewhere"))
symlink(at("limit-history/ann.json"), at("restores/1/file"))
check(measure()[.restores] == plain(mb), "a hard link counts once; a link to a folder or a file, not at all")
let hole = open(at("billing/holes"), O_RDWR | O_CREAT, 0o600)
ftruncate(hole, off_t(64 * mb)); fsync(hole); close(hole)
let holed = measure()[.billing]
check(holed.logicalBytes == Int64(66 * mb) && holed.allocatedBytes < Int64(3 * mb), "a file of holes: 64 MB long, next to nothing on the disk")
mkdir(at("restores/closed"), 0o000)
check(measure().foldersNotMeasured == 1, "a folder that can't be opened is said, not passed over")
rmdir(at("restores/closed"))

// more entries than one call returns
folder(of: at("switches/x"))
for i in 0..<3000 { fm.createFile(atPath: at("switches/\(String(format: "%04d", i))-a-long-enough-name-to-fill-the-buffer-several-times"), contents: nil) }
check(measure()[.other].files == 3004, "a folder of 3,000 files, listed over several calls: each once")

// entries the system had an error for (made up: no folder here gives one), as getattrlistbulk lays them out
func entry(_ name: String?, error: Int32?) -> [UInt8] {
    var got = attribute_set_t(), body: [UInt8] = []
    got.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
    func put<T>(_ v: T) { withUnsafeBytes(of: v) { body += $0 } }
    if let error { got.commonattr |= attrgroup_t(ATTR_CMN_ERROR); put(UInt32(error)) }
    if let name {
        got.commonattr |= attrgroup_t(ATTR_CMN_NAME)
        put(attrreference_t(attr_dataoffset: 8, attr_length: UInt32(name.utf8.count + 1)))
        body += Array(name.utf8) + [0]
    }
    while body.count % 4 != 0 { body.append(0) }
    return withUnsafeBytes(of: UInt32(24 + body.count)) { Array($0) } + withUnsafeBytes(of: got) { Array($0) } + body
}
func read(_ entries: [[UInt8]]) -> (names: [String], failed: Int?) {
    var names: [String] = []
    let failed = entries.flatMap { $0 }.withUnsafeBytes { StorageMeasure.Buffer.each(entries.count, in: $0) { names.append(String(cString: $0.name)) } }
    return (names, failed)
}
check(read([entry("a", error: nil), entry("b", error: 0)]) == (["a", "b"], 0), "entries with no error, or error 0: none missed")
check(read([entry("a", error: nil), entry(nil, error: EACCES), entry("c", error: EIO), entry("d", error: nil)]) == (["a", "c", "d"], 2),
      "an entry with an error counts as missed, with a name or without, and those after it are still read")
check(read([entry(nil, error: nil)]) == ([], 1), "…and so does one with neither a name nor an error")
check(read([entry("a", error: nil), [UInt8](repeating: 0, count: 24)]).failed == nil, "bytes that are no entry end the listing, and that is said")

// ============ it only looks, and names nobody ============
func everything() -> [String] {
    var out: [String] = []
    let e = fm.enumerator(atPath: home)
    while let p = e?.nextObject() as? String {
        var st = stat()
        lstat("\(home)/\(p)", &st)
        out.append("\(p) \(st.st_ino) \(st.st_size) \(st.st_mode) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec) \(st.st_ctimespec.tv_sec).\(st.st_ctimespec.tv_nsec)")
    }
    return out.sorted()
}
let before = everything()
let json = measure([app]).json
check(everything() == before && before.count > 3000, "nothing made, changed or removed by the look")
let said = json.lowercased()
check(!["ann", "caf", "gone", "transcript", "@", "/", home.lowercased(), NSUserName().lowercased()].contains { said.contains($0) }, "the words it prints hold no name, id, path or address")
let back = try? JSONDecoder().decode(StorageMeasure.Report.self, from: Data(json.utf8))
check(back == measure([app]) && Set(back?.categories.keys.map { $0 } ?? []) == Set(StorageMeasure.Category.allCases.map(\.rawValue)), "the JSON reads back whole, every category in it")

// ============ the profile list's ids ============
check(StorageMeasure.profileIDs(Data(#"{"accounts":[{"id":"ann","name":"Ann"},{"id":"bob"}]}"#.utf8)) == ["ann", "bob"], "the ids of a profile list")
check(StorageMeasure.profileIDs(Data(#"{"accounts":[]}"#.utf8)) == [] && StorageMeasure.profileIDs(Data("no".utf8)) == nil && StorageMeasure.profileIDs(Data("{}".utf8)) == nil,
      "an empty list is a list; what isn't one is nil")

print("storage checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
