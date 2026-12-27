// BackupCAS: backups kept by their contents, <backups place>/v2/. A file that several backups hold is on the disk once, and an old
// backup is compressed. It knows no window, session or account: it takes files and gives them back exactly.
//
//   v2/store.json                            says what the folder is (a `v2` that doesn't isn't touched)
//   v2/lock                                  flock: shared for a step that adds, exclusive for one that takes away or changes a manifest
//   v2/snapshots/<profile>/<id>/manifest.json    one backup: its folders and files, each with its mode, size, SHA-256 and chunks
//   v2/blobs/<2 hex>/<sha256>.raw|.lzfse     the contents, named by the SHA-256 of what they hold uncompressed
//   v2/staging/<token>/                      work under way. `claims` in it names the blobs the work needs, and is locked (flock) for as
//                                            long as the work lives: one nobody holds is a dead run's
//   .retired/<id>, .retired/<id>.json        a backup of the first format after it was taken over, and how many starts have proved the copy
//
// Two tiers. A new backup is hot: each file is cloned into staging first (fclonefileat, no blocks of its own while the original lives) and
// only that clone is looked at, so a file being written to meanwhile can't differ from its hash. The clone then becomes the blob, `.raw`.
// `compact` makes a backup cold: files are cut at line ends into chunks of at most 4 MB, so a transcript that only grew shares every
// chunk but its last with the backup before, and each chunk is compressed (LZFSE) and read back before anything it replaces goes.
// Where the disk can't clone (another volume, not APFS) a backup is cold from the start.
//
// Nothing here is deleted on a guess. A blob goes only when no manifest and no work under way names it (`gc`), and not at all while any
// manifest, any folder of them or the work under way can't be read. What doesn't come out as it went in is an error, never a shorter file.
//
// Kept of a file: its bytes, permissions (0777; setuid, setgid and sticky are neither kept nor ever set) and modification date. Links,
// sockets and devices are refused, not skipped in silence.

import Compression
import CryptoKit
import Foundation
import SafeFS

enum CASError: Error, Equatable, CustomStringConvertible {
    /// Asked for something it doesn't do: a name that isn't a plain one, a place that is taken, a pinned backup deleted.
    case refused(String)
    /// What is there isn't what was put in.
    case damaged(String)
    case missing(String)
    case failed(String, Int32)

    var description: String {
        switch self {
        case .refused(let w): return w
        case .damaged(let w): return "damaged: \(w)"
        case .missing(let w): return "not there: \(w)"
        case .failed(let w, let code): return "\(w): \(String(cString: strerror(code)))"
        }
    }
}

/// Why a backup was made.
enum BackupKind: String, Codable { case auto, manual, preSwitch }

/// The names in a backups folder, the same in either format (as SessionsBackup's): which are a backup's or a profile's, and what a folder holds.
enum BackupNames {
    static func validID(_ s: String) -> Bool { s.range(of: #"^[0-9]{8}-[0-9]{6}-[0-9a-f]{4}$"#, options: .regularExpression) != nil }

    static func validProfile(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 255 && !s.contains("/") && !s.contains("\0") && !s.hasPrefix(".")
    }

    /// A profile id as a folder's name is compared: APFS takes the two spellings of an accent, and by default either case, for one.
    static func key(_ profile: String) -> String { profile.precomposedStringWithCanonicalMapping.lowercased() }

    /// The names in a folder but hidden ones, in order. A folder that can't be read to its end is an error, but for the `noneFor` codes of
    /// opening it, which say that it holds none.
    static func entries(_ folder: String, noneFor: Set<Int32> = []) throws -> [String] {
        let what = "couldn't list the folder \((folder as NSString).lastPathComponent)"
        var fd: Int32
        repeat { fd = open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC) } while fd < 0 && errno == EINTR
        if fd < 0 {
            let code = errno
            if noneFor.contains(code) { return [] }
            throw CASError.failed(what, code)
        }
        guard let dir = fdopendir(fd) else { let code = errno; close(fd); throw CASError.failed(what, code) }
        defer { closedir(dir) }
        var out: [String] = []
        while true {
            errno = 0
            guard let e = readdir(dir) else {
                let code = errno
                guard code == 0 else { throw CASError.failed(what, code) }
                return out.sorted()
            }
            let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            if !name.hasPrefix(".") { out.append(name) }
        }
    }

    /// `entries`, none for a folder that can't be read. Never for what says which blobs are needed (BackupCAS's `list`, `marked`).
    static func names(_ folder: String) -> [String] { (try? entries(folder)) ?? [] }
}

final class BackupCAS {
    static let version = 2
    static let folderName = "v2", retiredName = ".retired"
    /// The most a chunk of a cold file holds.
    static let chunkSize = 4 << 20
    private static let manifestFile = "manifest.json", maxManifest = 512 << 20

    typealias Kind = BackupKind
    enum Codec: String, Codable { case raw, lzfse }

    struct Chunk: Codable, Hashable {
        var sha256: String
        var size: Int64
        var codec: Codec
        /// The blob's file name.
        var blob: String { "\(sha256).\(codec.rawValue)" }
    }

    struct StoredFile: Codable, Equatable {
        var path: String                    // relative, its parts joined by "/"
        var mode: UInt16
        var size: Int64
        var sha256: String                  // of the whole file
        var modifiedNs: Int64
        var chunks: [Chunk]                 // in order; none for an empty file
    }

    struct StoredFolder: Codable, Equatable { var path: String; var mode: UInt16 }

    struct Manifest: Codable, Equatable {
        var version = BackupCAS.version
        var id: String
        var profile: String
        var createdAt: Date                 // to the second
        var pinned: Bool
        var kind: Kind
        var folderMode: UInt16
        var folders: [StoredFolder]
        var files: [StoredFile]
        var logicalBytes: Int64
        /// Files that were gone before they could be cloned.
        var leftOut: Int
        /// Cold: its files are chunks, not clones.
        var compacted: Bool
        /// The SHA-256 of this manifest without it: a mode or a path that changed on the disk is found too.
        var digest = ""

        var blobs: Set<String> { Set(files.flatMap { $0.chunks.map(\.blob) }) }
    }

    let place: URL
    let root: URL
    /// false: never cloned, as on a volume that can't (such a volume is also found by itself).
    let cloning: Bool

    #if CL_AUDIT_TESTING
    enum Stage { case staged, ingested, written, compared }
    /// A check's seam: called with a path right after a file was staged, a first-format backup was taken in, a file was written by a
    /// restore, and before a take-over is compared.
    var seam: ((Stage, String) -> Void)?
    /// Another: the files (a source's path, a path in a restored backup, a blob's name) the disk is taken not to clone.
    var uncloneable: ((String) -> Bool)?
    #endif

    /// Whether a clone is tried at all: where it isn't, or the disk can't, the file is copied.
    private func clones(_ what: String) -> Bool {
        #if CL_AUDIT_TESTING
        if uncloneable?(what) == true { return false }
        #endif
        return cloning
    }

    // MARK: opening

    /// The store in a backups folder, made when it isn't there.
    init(place: URL, cloning: Bool = true) throws {
        self.place = place; self.cloning = cloning
        root = place.appendingPathComponent(Self.folderName)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Self.makeFolder(root.path)
        let folder = try Folder(root.path)
        do {
            let said = try folder.read("store.json", max: 4096)
            guard (try? JSONDecoder().decode([String: Int].self, from: said))?["version"] == Self.version else {
                throw CASError.refused("the backups were written by a newer cl_audit")
            }
        } catch let e as FSError where e.missing {
            guard ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [""]).allSatisfy({ $0 == ".DS_Store" || $0.hasPrefix(".safefs-") }) else {
                throw CASError.refused("a folder named \(Self.folderName) is in the backups folder and isn't cl_audit's")
            }
            do { try folder.create("store.json", Data("{\"version\":\(Self.version)}\n".utf8)) } catch let e as FSError where e.exists {}
        }
        for name in ["snapshots", "blobs", "staging"] { try Self.makeFolder(path(name)) }
    }

    /// The store of a backups folder, nil when it has none: nothing is made.
    static func existing(_ place: URL, cloning: Bool = true) throws -> BackupCAS? {
        FileManager.default.fileExists(atPath: place.appendingPathComponent("\(folderName)/store.json").path) ? try BackupCAS(place: place, cloning: cloning) : nil
    }

    func path(_ rel: String) -> String { root.path + "/" + rel }

    static func makeFolder(_ path: String) throws {
        var st = stat()
        guard mkdir(path, 0o700) != 0 else { return }
        let code = errno
        guard code == EEXIST, lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            throw CASError.failed("couldn't make the folder \((path as NSString).lastPathComponent)", code)
        }
    }

    // MARK: names (BackupNames)

    static func validID(_ s: String) -> Bool { BackupNames.validID(s) }
    static func validProfile(_ s: String) -> Bool { BackupNames.validProfile(s) }
    static func key(_ profile: String) -> String { BackupNames.key(profile) }

    static func validPath(_ rel: String) -> Bool {
        !rel.isEmpty && rel.utf8.split(separator: 0x2F, omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) && !$0.contains(0)
        }
    }

    private static func validHash(_ s: String) -> Bool { s.utf8.count == 64 && s.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) } }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        for b in digest { out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 15)]) }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: the lock and the work under way

    enum Hold { case shared, exclusive }

    /// `body` under the store's lock, against other threads and other programs. Never one inside another.
    func locked<T>(_ hold: Hold, _ body: () throws -> T) throws -> T {
        let fd = open(path("lock"), O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CASError.failed("couldn't open the backups' lock", errno) }
        defer { close(fd) }                 // (and with it the lock)
        while flock(fd, hold == .shared ? LOCK_SH : LOCK_EX) != 0 {
            guard errno == EINTR else { throw CASError.failed("couldn't take the backups' lock", errno) }
        }
        return try body()
    }

    /// Work under way: a folder of its own in staging, and the blobs it needs, which `gc` leaves alone for as long as it lives.
    final class Lease {
        let path: String
        let folder: Folder
        private let claims: Int32
        private var claimed = Set<String>()
        private var live = true

        fileprivate init(_ path: String) throws {
            self.path = path
            try BackupCAS.makeFolder(path)
            folder = try Folder(path)
            claims = openat(folder.descriptor, "claims", O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard claims >= 0 else { throw CASError.failed("couldn't start", errno) }
            guard flock(claims, LOCK_EX | LOCK_NB) == 0 else { throw CASError.failed("couldn't start", errno) }
        }

        deinit { end() }

        /// Names blobs before they are looked for or put there (inside the store's lock).
        func claim(_ blobs: Set<String>) throws {
            let new = blobs.subtracting(claimed)
            guard !new.isEmpty else { return }
            try BackupCAS.write(claims, Data(new.map { $0 + "\n" }.joined().utf8))
            claimed.formUnion(new)
        }

        func end() {
            guard live else { return }
            live = false
            BackupCAS.removeTree(path)
            close(claims)
        }
    }

    func lease() throws -> Lease { try locked(.shared) { try Lease(path("staging/" + UUID().uuidString.lowercased())) } }

    /// Work on one backup as its manifest is now: its blobs stay until `body` is done, whatever is deleted or compacted meanwhile.
    func holding<T>(_ profile: String, _ id: String, _ body: (Manifest, Lease) throws -> T) throws -> T {
        let l = try lease()
        defer { l.end() }
        let m = try locked(.shared) { () -> Manifest in
            let m = try load(profile, id)
            try l.claim(m.blobs)
            return m
        }
        return try body(m, l)
    }

    // MARK: manifests

    private static func encoded(_ m: Manifest) throws -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(m)
    }

    private static func sealed(_ m: Manifest) throws -> Manifest {
        var out = m; out.digest = ""
        out.digest = hex(SHA256.hash(data: try encoded(out)))
        return out
    }

    /// Whether a manifest can be worked from: its own digest, plain names and paths, chunks that add up.
    private static func check(_ m: Manifest) throws {
        let what = "the manifest of \(m.id)"
        guard try sealed(m).digest == m.digest else { throw CASError.damaged(what) }
        guard m.version == version, validID(m.id), validProfile(m.profile), m.folders.allSatisfy({ validPath($0.path) }) else { throw CASError.damaged(what) }
        for f in m.files {
            guard validPath(f.path), validHash(f.sha256), f.size >= 0, f.chunks.allSatisfy({ validHash($0.sha256) && $0.size > 0 }),
                  f.chunks.reduce(Int64(0), { $0 &+ $1.size }) == f.size,
                  // (only a whole file kept as a clone is larger than a chunk)
                  f.chunks.allSatisfy({ $0.size <= Int64(chunkSize) || ($0.codec == .raw && f.chunks.count == 1) }) else { throw CASError.damaged("\(what): \(f.path)") }
        }
        guard m.files.reduce(Int64(0), { $0 &+ $1.size }) == m.logicalBytes else { throw CASError.damaged(what) }
    }

    private func snapshotFolder(_ profile: String, _ id: String) throws -> String {
        guard Self.validProfile(profile), Self.validID(id) else { throw CASError.refused("the profile or backup name isn't a plain one") }
        return path("snapshots/\(profile)/\(id)")
    }

    func load(_ profile: String, _ id: String) throws -> Manifest {
        let dir = try snapshotFolder(profile, id)
        let data: Data
        do { data = try Folder(dir).read(Self.manifestFile, max: Self.maxManifest) } catch let e as FSError {
            throw e.missing ? CASError.missing("the backup \(id)") : CASError.failed("couldn't read the backup \(id)", e.code)
        }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let m = try? d.decode(Manifest.self, from: data), m.id == id, Self.key(m.profile) == Self.key(profile) else {
            throw CASError.damaged("the manifest of \(id)")
        }
        try Self.check(m)
        // Require canonical raw-byte identity: JSONDecoder silently accepts equivalent encodings
        // (e.g. ISO-8601 case flips, extra whitespace, or unknown keys) that would otherwise pass check(_:).
        guard (try? Self.encoded(m)) == data else { throw CASError.damaged("the manifest of \(id)") }
        return m
    }

    struct Listed {
        /// Newest first.
        var snapshots: [Manifest] = []
        /// Those whose manifest is there and can't be read, by profile folder and id: what they need isn't known.
        var unreadable: [(profile: String, id: String)] = []
        /// The first folder of backups that couldn't be listed: which ones lie in it isn't known.
        var failure: Error?
        /// Everything there is was read.
        var whole: Bool { unreadable.isEmpty && failure == nil }
    }

    /// Every backup of the store, or one profile's.
    func list(profile only: String? = nil) -> Listed {
        var out = Listed()
        do {
            // (`snapshots` is made with the store: one that isn't there is no empty one)
            for profile in try Self.entries(path("snapshots")) where Self.validProfile(profile) && (only.map { Self.key($0) == Self.key(profile) } ?? true) {
                do {
                    // (gone since, with its last backup; or a stray file, which holds none)
                    for id in try Self.entries(path("snapshots/\(profile)"), noneFor: [ENOENT, ENOTDIR]) where Self.validID(id) {
                        autoreleasepool {
                            do { out.snapshots.append(try load(profile, id)) }
                            catch CASError.missing { }              // being made, or being deleted
                            catch { out.unreadable.append((profile, id)) }
                        }
                    }
                } catch { out.failure = out.failure ?? error }
            }
        } catch { out.failure = error }
        out.snapshots.sort { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : ($0.id, $0.profile) > ($1.id, $1.profile) }
        return out
    }

    /// The names in a folder (BackupNames): `entries` throws where one can't be read, `names` then says none, so never for what says which
    /// blobs are needed (`list`, `marked`).
    static func entries(_ folder: String, noneFor: Set<Int32> = []) throws -> [String] { try BackupNames.entries(folder, noneFor: noneFor) }
    static func names(_ folder: String) -> [String] { BackupNames.names(folder) }

    /// A new backup's manifest in place, once everything it names is on the disk.
    private func publish(_ m: Manifest) throws -> Manifest {
        let m = try Self.sealed(m), dir = try snapshotFolder(m.profile, m.id)
        try Self.check(m)
        let data = try Self.encoded(m)
        syncVolume()
        try locked(.shared) {
            try Self.makeFolder(path("snapshots/\(m.profile)"))
            try Self.makeFolder(dir)
            do { try Folder(dir).create(Self.manifestFile, data) } catch let e as FSError {
                throw e.exists ? CASError.refused("a backup with that name is there already") : CASError.failed("couldn't write the backup's manifest", e.code)
            }
        }
        return m
    }

    /// Changes a manifest under the exclusive lock.
    @discardableResult
    private func rewrite(_ profile: String, _ id: String, _ change: (inout Manifest) throws -> Void) throws -> Manifest {
        try locked(.exclusive) {
            var m = try load(profile, id)
            let before = m
            try change(&m)
            guard m != before else { return m }
            m = try Self.sealed(m)
            try Self.check(m)
            try Folder(try snapshotFolder(profile, id)).replace(Self.manifestFile, try Self.encoded(m))
            return m
        }
    }

    /// A pinned backup is never deleted, by a sweep or by hand, until it is unpinned.
    func pin(_ profile: String, _ id: String, _ on: Bool) throws { try rewrite(profile, id) { $0.pinned = on } }

    /// Takes one backup off the list. Its blobs go with the next `gc`, those no other backup needs.
    func delete(_ profile: String, _ id: String) throws {
        try locked(.exclusive) {
            guard try !load(profile, id).pinned else { throw CASError.refused("a pinned backup stays until it is unpinned") }
            let dir = try snapshotFolder(profile, id)
            try Folder(dir).remove(Self.manifestFile)
            rmdir(dir)
            rmdir(path("snapshots/\(profile)"))             // (only when it was the last one)
        }
    }

    /// Everything written so far on the disk before a manifest says so. One call for the volume: a clone and a rename are the volume's
    /// own records, and thousands of files are not flushed one by one.
    private func syncVolume() {
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return sync() }
        defer { close(fd) }
        if fsync_volume_np(fd, Int32(SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT)) != 0 { sync() }
    }

    // MARK: blobs

    private func blobFolder(_ blob: String, make: Bool = false) throws -> Folder {
        let p = path("blobs/\(blob.prefix(2))")
        if make { try Self.makeFolder(p) }
        return try Folder(p)
    }

    /// The bytes of a chunk, checked against its hash, a piece at a time. (A caller keeps nothing of them when this throws.)
    private func stream(_ c: Chunk, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        let what = "the contents \(c.sha256.prefix(12))"
        do {
            switch c.codec {
            case .lzfse:
                let packed = try blobFolder(c.blob).read(c.blob, max: Self.chunkSize)
                guard c.size <= Int64(Self.chunkSize), let whole = LZFSE.unpack(packed, size: Int(c.size)), Self.hex(SHA256.hash(data: whole)) == c.sha256 else {
                    throw CASError.damaged(what)
                }
                try whole.withUnsafeBytes(body)
            case .raw:
                let dir = try blobFolder(c.blob), fd = dir.call { openat($0, c.blob, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
                guard fd >= 0 else { throw FSError(.open, c.blob) }
                defer { close(fd) }
                var hash = SHA256(), size: Int64 = 0
                try Self.pieces(fd) { p in
                    size += Int64(p.count)
                    guard size <= c.size else { throw CASError.damaged(what) }
                    hash.update(bufferPointer: p)
                    try body(p)
                }
                guard size == c.size, Self.hex(hash.finalize()) == c.sha256 else { throw CASError.damaged(what) }
            }
        } catch let e as FSError {
            throw e.missing ? CASError.damaged("\(what) is gone") : CASError.failed("couldn't read \(what)", e.code)
        }
    }

    private func sound(_ c: Chunk) -> Bool { (try? stream(c) { _ in }) != nil }

    /// Everything a backup needs is there and whole; the first thing that isn't is thrown. `deep: false`: there and as long as it should
    /// be, the contents not read.
    func verify(_ m: Manifest, deep: Bool = true) throws {
        try Self.check(m)
        var seen = Set<Chunk>()
        for f in m.files {
            if deep, f.chunks.count == 1, let c = f.chunks.first, c.sha256 == f.sha256 {
                if seen.insert(c).inserted { try stream(c) { _ in } }
            } else if deep {
                var hash = SHA256()
                for c in f.chunks { try stream(c) { hash.update(bufferPointer: $0) } }
                guard Self.hex(hash.finalize()) == f.sha256 else { throw CASError.damaged(f.path) }
            } else {
                for c in f.chunks where seen.insert(c).inserted {
                    var st = stat()
                    guard lstat(path("blobs/\(c.blob.prefix(2))/\(c.blob)"), &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
                          c.codec == .raw ? Int64(st.st_size) == c.size : st.st_size > 0 else { throw CASError.damaged("the contents \(c.sha256.prefix(12)) are gone") }
                }
            }
        }
    }

    /// A staged clone as the blob of its contents, over one that is there: the same bytes, and the new clone is the one that shares its
    /// blocks with the file as it is now.
    private func keepRaw(_ staged: String, _ sha: String, size: Int64, _ l: Lease) throws -> Chunk {
        let c = Chunk(sha256: sha, size: size, codec: .raw)
        try locked(.shared) {
            try l.claim([c.blob])
            let dir = try blobFolder(c.blob, make: true)
            guard dir.call({ renameat(l.folder.descriptor, staged, $0, c.blob) }) == 0 else { throw CASError.failed("couldn't keep a file", errno) }
        }
        return c
    }

    /// One chunk kept compressed, or as it is when that saves no block of the disk. It counts as kept only once it has been read back.
    private func keepCold(_ piece: Data, _ l: Lease) throws -> Chunk {
        let sha = Self.hex(SHA256.hash(data: piece)), packed = LZFSE.pack(piece)
        if let packed, LZFSE.unpack(packed, size: piece.count) != piece { throw CASError.damaged("a chunk didn't come back from the compressor as it was") }
        let c = Chunk(sha256: sha, size: Int64(piece.count), codec: packed == nil ? .raw : .lzfse)
        try locked(.shared) { try l.claim([c.blob]) }
        // (claimed: from here on it stays, if it is there; one that is there and damaged is written anew)
        if sound(c) { return c }
        do { try blobFolder(c.blob, make: true).replace(c.blob, packed ?? piece) } catch let e as FSError { throw CASError.failed("couldn't keep a file", e.code) }
        guard sound(c) else { throw CASError.damaged("a chunk isn't on the disk as it was written") }
        return c
    }

    /// Where a chunk that starts `window` ends: after its last line end, looked for in its second half only (so no chunk is tiny), else
    /// at its full length. It depends on nothing after the window, so what is appended to a file moves no cut before it.
    static func cut(_ window: Data) -> Int {
        guard window.count >= chunkSize else { return window.count }
        let half = window.startIndex + chunkSize / 2
        return window[half..<(window.startIndex + chunkSize)].lastIndex(of: 0x0A).map { $0 + 1 - window.startIndex } ?? chunkSize
    }

    private func keepCold(_ fd: Int32, size: Int64, _ l: Lease) throws -> (sha: String, chunks: [Chunk]) {
        var at: Int64 = 0, hash = SHA256(), out: [Chunk] = []
        while at < size {
            try autoreleasepool {
                let window = try Self.read(fd, at: at, Int(min(Int64(Self.chunkSize), size - at)))
                let piece = size - at > Int64(Self.chunkSize) ? window.prefix(Self.cut(window)) : window
                hash.update(data: piece)
                out.append(try keepCold(Data(piece), l))
                at += Int64(piece.count)
            }
        }
        return (Self.hex(hash.finalize()), out)
    }

    // MARK: taking a backup

    /// A file to back up: where it is, and its path in the backup.
    struct Source { var path: String; var rel: String }

    /// A backup of these files. One gone since is left out and counted; anything else that goes wrong leaves no backup.
    @discardableResult
    func ingest(profile: String, id: String, kind: Kind, pinned: Bool = false, createdAt: Date, files: [Source], folders: [StoredFolder] = [],
                folderMode: UInt16 = 0o700) throws -> Manifest {
        let dir = try snapshotFolder(profile, id)
        guard files.allSatisfy({ Self.validPath($0.rel) }), folders.allSatisfy({ Self.validPath($0.path) }), Set(files.map(\.rel)).count == files.count else {
            throw CASError.refused("a file's path in the backup isn't a plain one")
        }
        guard !FileManager.default.fileExists(atPath: dir + "/" + Self.manifestFile) else { throw CASError.refused("a backup with that name is there already") }
        let l = try lease()
        defer { l.end() }
        var kept: [StoredFile] = [], leftOut = 0, anyCloned = false
        var open: (path: String, folder: Folder)?
        for (n, f) in files.enumerated() {
            try autoreleasepool {
                let parent = (f.path as NSString).deletingLastPathComponent
                do {
                    if open?.path != parent { open = (parent, try Folder(parent, followingLink: true)) }
                    let one = try take(open!.folder, (f.path as NSString).lastPathComponent, f, staged: "f\(n)", l)
                    kept.append(one.file); anyCloned = anyCloned || one.cloned
                } catch let e as FSError {
                    guard e.missing, e.step == .open || e.step == .openFolder else { throw CASError.failed("couldn't back up \(f.rel)", e.code == 0 ? EFTYPE : e.code) }
                    leftOut += 1
                }
            }
        }
        // the folders the files lie in are there too, named or not
        var dirs = Dictionary(folders.map { ($0.path, $0.mode & Self.permissions) }, uniquingKeysWith: { a, _ in a })
        for p in files.map(\.rel) + folders.map(\.path) {
            var up = (p as NSString).deletingLastPathComponent
            while !up.isEmpty { if dirs[up] == nil { dirs[up] = 0o700 }; up = (up as NSString).deletingLastPathComponent }
        }
        return try publish(Manifest(id: id, profile: profile, createdAt: Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down)), pinned: pinned,
                                    kind: kind, folderMode: folderMode & Self.permissions, folders: dirs.map { StoredFolder(path: $0.key, mode: $0.value) }.sorted { $0.path < $1.path },
                                    // (one clone among copies is still to be made cold)
                                    files: kept.sorted { $0.path < $1.path }, logicalBytes: kept.reduce(0) { $0 + $1.size }, leftOut: leftOut, compacted: !anyCloned))
    }

    /// A backup of a whole folder, exactly: a link or anything else that is no file and no folder is refused.
    @discardableResult
    func ingest(tree: String, profile: String, id: String, kind: Kind, pinned: Bool = false, createdAt: Date) throws -> Manifest {
        let t = try Self.walk(tree)
        return try ingest(profile: profile, id: id, kind: kind, pinned: pinned, createdAt: createdAt,
                          files: t.files.map { Source(path: tree + "/" + $0, rel: $0) }, folders: t.folders, folderMode: t.mode)
    }

    /// One file, staged first and looked at only there.
    private func take(_ from: Folder, _ name: String, _ f: Source, staged: String, _ l: Lease) throws -> (file: StoredFile, cloned: Bool) {
        var st = stat(), cloned = false
        if clones(f.path) {
            do { try l.folder.clone(staged, from: from, name); cloned = true }
            catch let e as FSError where e.step == .clone && [ENOTSUP, EXDEV, EINVAL].contains(e.code) {}
        }
        if !cloned { st = try Self.copy(from, name, to: l.folder, staged) }
        let fd = openat(l.folder.descriptor, staged, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CASError.failed("couldn't back up \(f.rel)", errno) }
        defer { close(fd); unlinkat(l.folder.descriptor, staged, 0) }
        if cloned {
            guard fstat(fd, &st) == 0 else { throw CASError.failed("couldn't back up \(f.rel)", errno) }
            // (a clone has the original's mode and flags: one that can't be changed couldn't be cleared away either)
            if st.st_flags != 0 { fchflags(fd, 0) }
            fchmod(fd, 0o600)
        }
        #if CL_AUDIT_TESTING
        seam?(.staged, f.path)
        #endif
        let size = Int64(st.st_size)
        var out = StoredFile(path: f.rel, mode: UInt16(st.st_mode) & Self.permissions, size: size, sha256: "",
                             modifiedNs: Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec), chunks: [])
        if cloned {
            var hash = SHA256(), read: Int64 = 0
            try Self.pieces(fd) { hash.update(bufferPointer: $0); read += Int64($0.count) }
            guard read == size else { throw CASError.damaged(f.rel) }
            out.sha256 = Self.hex(hash.finalize())
            if size > 0 { out.chunks = [try keepRaw(staged, out.sha256, size: size, l)] }
        } else {
            (out.sha256, out.chunks) = try keepCold(fd, size: size, l)
        }
        return (out, cloned)
    }

    /// A real copy, for where the disk can't clone: as long as the file was when it was opened. The original's stat, its size the copy's.
    private static func copy(_ from: Folder, _ name: String, to: Folder, _ staged: String) throws -> stat {
        let fd = openat(from.descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw FSError(.open, name) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw FSError(.notRegular, name, 0) }
        let out = openat(to.descriptor, staged, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard out >= 0 else { throw FSError(.make, name) }
        defer { close(out) }
        var left = Int64(st.st_size), copied: Int64 = 0
        try pieces(fd) { p in
            let n = Int(min(left, Int64(p.count)))
            try write(out, Data(p[0..<n]))
            left -= Int64(n); copied += Int64(n)
        }
        st.st_size = off_t(copied)
        return st
    }

    // MARK: compacting

    /// Makes a backup cold. The names of the blobs it no longer needs (for `gc(only:)`); none when it was cold already.
    func compact(_ profile: String, _ id: String) throws -> Set<String> {
        try holding(profile, id) { m, l in
            guard !m.compacted else { return [] }
            var done: [String: [Chunk]] = [:]           // (a file twice in one backup is cut once)
            var files = m.files
            for i in files.indices where files[i].chunks.count == 1 && files[i].chunks[0].codec == .raw {
                let f = files[i]
                if done[f.sha256] == nil {
                    let blob = f.chunks[0].blob, fd = try blobFolder(blob).call { openat($0, blob, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
                    guard fd >= 0 else { throw CASError.damaged("the contents \(f.sha256.prefix(12)) are gone") }
                    defer { close(fd) }
                    var st = stat()
                    guard fstat(fd, &st) == 0, Int64(st.st_size) == f.size else { throw CASError.damaged(f.path) }
                    let cold = try keepCold(fd, size: f.size, l)
                    guard cold.sha == f.sha256 else { throw CASError.damaged(f.path) }
                    done[f.sha256] = cold.chunks
                }
                files[i].chunks = done[f.sha256]!
            }
            syncVolume()
            // (pinned meanwhile: it stays so. Compacted meanwhile by another: its manifest stands, and says the same)
            let now = try rewrite(profile, id) { now in
                guard !now.compacted else { return }
                now.files = files; now.compacted = true
            }
            return m.blobs.subtracting(now.blobs)
        }
    }

    /// Makes every backup cold but the newest of each profile, whose clones cost next to nothing. `active`: the profiles there are; the
    /// newest of one that is gone has no originals to share with, and goes cold too. One that can't be compacted stays as it is.
    /// How many were, and those that couldn't be. `stop`: asked before each one; the rest are for the next time.
    @discardableResult
    func compactOlder(active: Set<String>? = nil, stop: () -> Bool = { false }) throws -> (compacted: Int, failed: [String]) {
        let known = active.map { Set($0.map(Self.key)) }
        var newest = Set<String>(), work: [(String, String)] = [], failed: [String] = [], old = Set<String>()
        for m in list().snapshots {
            let k = Self.key(m.profile)
            if newest.insert(k).inserted, known?.contains(k) ?? true { continue }
            if !m.compacted { work.append((m.profile, m.id)) }
        }
        var done = 0
        for (profile, id) in work where !stop() {
            do { old.formUnion(try compact(profile, id)); done += 1 } catch { failed.append(id) }
        }
        if !old.isEmpty { try gc(only: old) }
        return (done, failed)
    }

    // MARK: mark and sweep

    struct Swept: Equatable { var blobs = 0; var bytes: Int64 = 0; var kept = 0 }

    /// Every blob a manifest or work under way names. Throws when a manifest, a folder of them or the work's claims can't be read: what they
    /// name isn't known, so nothing may go (inside the exclusive lock only).
    private func marked() throws -> Set<String> {
        let all = list()
        if let e = all.failure { throw e }
        if let bad = all.unreadable.first { throw CASError.damaged("the manifest of \(bad.id): nothing is cleared away while it can't be read") }
        var live = Set<String>()
        for m in all.snapshots { live.formUnion(m.blobs) }
        for token in try Self.entries(path("staging"), noneFor: [ENOENT]) {
            let dir = path("staging/" + token)
            var fd: Int32
            repeat { fd = open(dir + "/claims", O_RDONLY | O_NOFOLLOW | O_CLOEXEC) } while fd < 0 && errno == EINTR
            if fd < 0 {
                let code = errno
                // (no claims: a run that ended before it had any, or work that is just being cleared away)
                guard code == ENOENT else { throw CASError.failed("couldn't read what the work under way needs", code) }
                Self.removeTree(dir); continue
            }
            defer { close(fd) }
            var held: Int32
            repeat { held = flock(fd, LOCK_SH | LOCK_NB) } while held != 0 && errno == EINTR
            // nobody holds it: the run that made it is dead, and what it left goes
            if held == 0 { Self.removeTree(dir); continue }
            guard errno == EWOULDBLOCK else { throw CASError.failed("couldn't tell whether the work under way lives", errno) }
            var text = Data()
            try Self.pieces(fd) { text.append(contentsOf: $0) }
            live.formUnion(String(decoding: text, as: UTF8.self).split(separator: "\n").map(String.init))
        }
        return live
    }

    /// Removes the blobs nothing names. `only`: just these, when nothing names them. Files that aren't blobs are left alone.
    /// `bytes`: the disk space they had to themselves.
    @discardableResult
    func gc(only: Set<String>? = nil) throws -> Swept {
        try locked(.exclusive) {
            let live = try marked()
            var out = Swept()
            for (blob, own) in try blobSizes() {
                guard !live.contains(blob), only?.contains(blob) ?? true else { out.kept += 1; continue }
                try blobFolder(blob).remove(blob)
                out.blobs += 1; out.bytes += own
            }
            if only == nil {
                for sub in Self.names(path("blobs")) { (try? Folder(path("blobs/" + sub)))?.sweepTemporaries() }
                // a backup's folder left without its manifest by a run that ended between the two (rmdir takes only an empty one)
                for p in Self.names(path("snapshots")) {
                    for id in Self.names(path("snapshots/" + p)) { rmdir(path("snapshots/\(p)/\(id)")) }
                    rmdir(path("snapshots/" + p))
                }
            }
            return out
        }
    }

    /// Each blob with the disk space no other file shares (ATTR_CMNEXT_PRIVATESIZE; its whole space where the disk doesn't say).
    func blobSizes() throws -> [String: Int64] {
        var out: [String: Int64] = [:]
        let buffer = StorageMeasure.Buffer()
        for sub in Self.names(path("blobs")) {
            let dir = try Folder(path("blobs/" + sub))
            _ = dir.call { fd in buffer.list(fd) { e in
                let name = String(cString: e.name), parts = name.split(separator: ".", omittingEmptySubsequences: false)
                guard parts.count == 2, Self.validHash(String(parts[0])), Codec(rawValue: String(parts[1])) != nil, name.hasPrefix(sub) else { return }
                var st = stat()
                guard fstatat(fd, e.name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return }
                out[name] = e.privateBytes ?? Int64(st.st_blocks) * 512
            } }
        }
        return out
    }

    // MARK: restoring

    /// A backup's folder exactly as it was, at `dest`, where nothing may be yet: built beside it under a hidden name, every file read back
    /// from the disk and compared by its hash, and put in place only when all of it is right. Anything else leaves nothing behind.
    func restore(_ profile: String, _ id: String, to dest: URL) throws {
        try holding(profile, id) { m, _ in try restore(m, to: dest) }
    }

    /// (`m`'s blobs are held by the caller.)
    private func restore(_ m: Manifest, to dest: URL) throws {
        var st = stat()
        guard lstat(dest.path, &st) != 0 else { throw CASError.refused("something is at the place to restore to") }
        let partial = dest.deletingLastPathComponent().appendingPathComponent(".\(dest.lastPathComponent).\(UUID().uuidString.prefix(8).lowercased()).restoring").path
        guard mkdir(partial, 0o700) == 0 else { throw CASError.failed("couldn't start to restore", errno) }
        var done = false
        defer { if !done { Self.removeTree(partial) } }
        for f in m.folders.sorted(by: { $0.path < $1.path }) {       // (a folder sorts before what is in it)
            guard mkdir(partial + "/" + f.path, 0o700) == 0 else { throw CASError.failed("couldn't make \(f.path)", errno) }
        }
        for f in m.files { try autoreleasepool { try write(f, under: partial) } }
        // the folders' own modes last, the deepest first: one may not let anything be written in it
        for f in m.folders.sorted(by: { $0.path > $1.path }) + [StoredFolder(path: "", mode: m.folderMode)] {
            let p = f.path.isEmpty ? partial : partial + "/" + f.path, mode = mode_t(f.mode & Self.permissions)
            // (never through a link that took the folder's place)
            guard fchmodat(AT_FDCWD, p, mode, AT_SYMLINK_NOFOLLOW) == 0, lstat(p, &st) == 0 else { throw CASError.failed("couldn't set the mode of \(f.path)", errno) }
            guard st.st_mode == S_IFDIR | mode else { throw CASError.damaged("the folder \(f.path) isn't on the disk as it was made") }
        }
        guard renamex_np(partial, dest.path, UInt32(RENAME_EXCL)) == 0 else { throw CASError.failed("couldn't put the restored folder in place", errno) }
        done = true
    }

    private func write(_ f: StoredFile, under base: String) throws {
        let full = base + "/" + f.path, name = (full as NSString).lastPathComponent
        let dir = try Folder((full as NSString).deletingLastPathComponent)
        var cloned = false
        if clones(f.path), f.chunks.count == 1, let c = f.chunks.first, c.codec == .raw {
            do { try dir.clone(name, from: try blobFolder(c.blob), c.blob); cloned = true } catch let e as FSError {
                if e.missing { throw CASError.damaged("the contents of \(f.path) are gone") }
                guard e.step == .clone, [ENOTSUP, EXDEV, EINVAL].contains(e.code) else { throw CASError.failed("couldn't restore \(f.path)", e.code) }
            }
        }
        if !cloned {
            let out = dir.call { openat($0, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
            guard out >= 0 else { throw CASError.failed("couldn't restore \(f.path)", errno) }
            defer { close(out) }
            for c in f.chunks { try stream(c) { try Self.write(out, Data($0)) } }
        }
        #if CL_AUDIT_TESTING
        seam?(.written, full)
        #endif
        // what is on the disk now, not what was meant to be
        let fd = dir.call { openat($0, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { throw CASError.failed("couldn't read back \(f.path)", errno) }
        defer { close(fd) }
        var hash = SHA256(), size: Int64 = 0
        try Self.pieces(fd) { hash.update(bufferPointer: $0); size += Int64($0.count) }
        guard size == f.size, Self.hex(hash.finalize()) == f.sha256 else { throw CASError.damaged(f.path) }
        let at = timespec(tv_sec: Int(f.modifiedNs / 1_000_000_000), tv_nsec: Int(f.modifiedNs % 1_000_000_000))
        var st = stat()
        let mode = mode_t(f.mode & Self.permissions)
        guard futimens(fd, [at, at]) == 0, fchmod(fd, mode) == 0, fstat(fd, &st) == 0 else { throw CASError.failed("couldn't set the mode of \(f.path)", errno) }
        guard st.st_mode == S_IFREG | mode else { throw CASError.damaged("the mode of \(f.path) isn't on the disk as it was set") }
    }

    // MARK: reading from a backup

    /// A backup's folder, as it was, for whoever reads files by their paths (a restore, an export). It lies in the work under way, so its
    /// contents stay whatever is swept meanwhile, and it goes with the last one who holds this (or, after a crash, with the next `gc`).
    /// Of a hot backup it is clones, which take no room; a cold one is unpacked for real.
    final class Unpacked {
        let folder: URL
        private let lease: Lease
        fileprivate init(_ folder: URL, _ lease: Lease) { self.folder = folder; self.lease = lease }
    }

    /// (every file read back and compared by its hash, as any restore: a backup that isn't whole is an error, never a shorter folder)
    func unpack(_ profile: String, _ id: String) throws -> Unpacked {
        let l = try lease()
        let m = try locked(.shared) { () -> Manifest in
            let m = try load(profile, id)
            try l.claim(m.blobs)
            return m
        }
        let folder = URL(fileURLWithPath: l.path + "/" + id)
        try restore(m, to: folder)
        return Unpacked(folder, l)
    }

    /// One file of a backup, its contents checked; nil: the backup has none at that path.
    func contents(_ profile: String, _ id: String, _ rel: String, max: Int) throws -> Data? {
        try holding(profile, id) { m, _ in
            guard let f = m.files.first(where: { $0.path == rel }) else { return nil }
            guard f.size <= Int64(max) else { throw CASError.refused("\(rel) is larger than it can be") }
            var out = Data()
            for c in f.chunks { try stream(c) { out.append(contentsOf: $0) } }
            guard Self.hex(SHA256.hash(data: out)) == f.sha256 else { throw CASError.damaged(rel) }
            return out
        }
    }

    /// Where a backup's manifest lies, for a look at the disk (is it there, did it change).
    func manifestPath(_ profile: String, _ id: String) throws -> String { try snapshotFolder(profile, id) + "/" + Self.manifestFile }

    /// The ids there is a folder of in a profile's backups, none for a profile with none. A folder that can't be listed is an error.
    func ids(_ profile: String) throws -> [String] {
        guard Self.validProfile(profile) else { return [] }
        return try Self.entries(path("snapshots/\(profile)"), noneFor: [ENOENT, ENOTDIR]).filter(Self.validID)
    }

    /// Whether the folder `v2` of a backups place says it is cl_audit's, of this version or a newer one. Nothing is made or changed.
    static func isStore(_ place: URL) -> Bool { storeVersion(place).map { $0 >= version } ?? false }

    /// The version the folder `v2` of a backups place says it is of; nil: there is none, or it doesn't say.
    static func storeVersion(_ place: URL) -> Int? {
        guard let said = try? Folder(place.path + "/" + folderName).read("store.json", max: 4096) else { return nil }
        return (try? JSONDecoder().decode([String: Int].self, from: said))?["version"]
    }

    // MARK: files and folders

    /// What is kept of a mode: who may read, write and run. Not setuid, setgid and sticky, which a restore must not hand out (and which the
    /// system takes off by itself).
    static let permissions: UInt16 = 0o777

    struct Tree: Equatable { var mode: UInt16 = 0; var folders: [StoredFolder] = []; var files: [String] = [] }

    /// What a folder holds, all the way down.
    static func walk(_ top: String) throws -> Tree {
        var out = Tree()
        let buffer = StorageMeasure.Buffer()
        func visit(_ rel: String) throws {
            let dir: Folder
            do { dir = try Folder(rel.isEmpty ? top : top + "/" + rel) } catch let e as FSError { throw CASError.failed("couldn't open \(rel.isEmpty ? "the folder" : rel)", e.code) }
            var st = stat(), entries: [[CChar]] = [], inside: [String] = []
            guard dir.call({ fstat($0, &st) }) == 0 else { throw CASError.failed("couldn't open \(rel)", errno) }
            let mode = UInt16(st.st_mode) & permissions
            if rel.isEmpty { out.mode = mode } else { out.folders.append(StoredFolder(path: rel, mode: mode)) }
            guard dir.call({ buffer.list($0) { entries.append($0.name) } }) == 0 else { throw CASError.failed("couldn't list \(rel)", EIO) }
            for e in entries {
                guard let name = String(validatingUTF8: e) else { throw CASError.refused("a name in \(rel) isn't text") }
                let p = rel.isEmpty ? name : rel + "/" + name
                // (gone since: as if it had never been there)
                guard dir.call({ fstatat($0, e, &st, AT_SYMLINK_NOFOLLOW) }) == 0 else { continue }
                switch st.st_mode & S_IFMT {
                case S_IFDIR: inside.append(p)
                case S_IFREG: out.files.append(p)
                default: throw CASError.refused("\(p) is neither a file nor a folder")
                }
            }
            for p in inside.sorted() { try visit(p) }
        }
        try visit("")
        out.folders.sort { $0.path < $1.path }
        out.files.sort()
        return out
    }

    /// The first difference between two folders: a name, a mode (its `permissions`), a byte. nil: there is none.
    static func difference(_ a: String, _ b: String) throws -> String? {
        let x = try walk(a), y = try walk(b)
        if x.mode != y.mode { return "the folder's mode" }
        if x.folders != y.folders { return "its folders" }
        if x.files != y.files { return "its files" }
        for f in x.files where try !same(a + "/" + f, b + "/" + f) { return f }
        return nil
    }

    private static func same(_ a: String, _ b: String) throws -> Bool {
        let x = open(a, O_RDONLY | O_NOFOLLOW | O_CLOEXEC), y = open(b, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        defer { if x >= 0 { close(x) }; if y >= 0 { close(y) } }
        var p = stat(), q = stat()
        guard x >= 0, y >= 0, fstat(x, &p) == 0, fstat(y, &q) == 0, p.st_size == q.st_size,
              (p.st_mode ^ q.st_mode) & (S_IFMT | mode_t(permissions)) == 0 else { return false }
        var at: Int64 = 0
        while at < Int64(p.st_size) {
            let n = Int(min(1 << 20, Int64(p.st_size) - at))
            guard try autoreleasepool(invoking: { try read(x, at: at, n) == read(y, at: at, n) }) else { return false }
            at += Int64(n)
        }
        return true
    }

    /// A whole file, a piece at a time.
    static func pieces(_ fd: Int32, _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        let buf = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 16)
        defer { buf.deallocate() }
        while true {
            let n = Darwin.read(fd, buf.baseAddress!, buf.count)
            if n < 0 { if errno == EINTR { continue }; throw CASError.failed("couldn't read a file", errno) }
            if n == 0 { return }
            try body(UnsafeRawBufferPointer(rebasing: buf[0..<n]))
        }
    }

    /// Exactly `count` bytes from `at`: fewer is an error.
    private static func read(_ fd: Int32, at: Int64, _ count: Int) throws -> Data {
        var out = Data(count: count), got = 0
        while got < count {
            let n = out.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + got, count - got, off_t(at) + off_t(got)) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { throw CASError.failed("couldn't read a file", n < 0 ? errno : EIO) }
            got += n
        }
        return out
    }

    static func write(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw CASError.failed("couldn't write a file", errno) }
                off += n
            }
        }
    }

    /// Takes away a folder this program made, also one whose restored folders may not be written in.
    static func removeTree(_ path: String) {
        guard (try? FileManager.default.removeItem(atPath: path)) == nil else { return }
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        chmod(path, 0o700)
        for case let p as String in FileManager.default.enumerator(atPath: path) ?? .init() where lstat(path + "/" + p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
            chmod(path + "/" + p, 0o700)
        }
        try? FileManager.default.removeItem(atPath: path)
    }
}

extension Folder {
    /// A system call on the open folder, which stays open until the call is back: one nobody holds any more closes its descriptor.
    func call<T>(_ body: (Int32) throws -> T) rethrows -> T { try withExtendedLifetime(self) { try body(descriptor) } }
}

// MARK: - LZFSE

enum LZFSE {
    private static let block = 4096

    /// `data` compressed, or nil when that wouldn't save a block of the disk.
    static func pack(_ data: Data) -> Data? {
        guard data.count > block else { return nil }
        var out = Data(count: data.count)
        let n = out.withUnsafeMutableBytes { d in
            data.withUnsafeBytes { s in
                compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, d.count, s.bindMemory(to: UInt8.self).baseAddress!, s.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard n > 0, (n + block - 1) / block < (data.count + block - 1) / block else { return nil }
        return Data(out.prefix(n))
    }

    /// Exactly `size` bytes, or nil.
    static func unpack(_ data: Data, size: Int) -> Data? {
        guard size > 0, !data.isEmpty else { return nil }
        var out = Data(count: size + 1)     // (a byte more than there should be, so more than that shows)
        let n = out.withUnsafeMutableBytes { d in
            data.withUnsafeBytes { s in
                compression_decode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, d.count, s.bindMemory(to: UInt8.self).baseAddress!, s.count, nil, COMPRESSION_LZFSE)
            }
        }
        return n == size ? Data(out.prefix(size)) : nil
    }
}

// MARK: - the first format, taken over

/// A backup of the first format, <place>/<profile>/<id>/ with its backup.json: only what a take-over needs of it.
struct LegacyBackup: Equatable {
    var profile: String
    var id: String
    var createdAt: Date
    var kind: BackupKind
    var folder: String

    private struct File: Decodable {
        struct Kind: Decodable { var type: String }
        var id: String, profile: String, created: Date, kind: Kind
    }

    init?(profile: String, id: String, place: URL) {
        guard BackupNames.validProfile(profile), BackupNames.validID(id) else { return nil }
        let folder = place.appendingPathComponent("\(profile)/\(id)").path
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        guard let data = try? Folder(folder).read("backup.json", max: 256 << 20), let f = try? d.decode(File.self, from: data),
              f.id == id, BackupNames.key(f.profile) == BackupNames.key(profile) else { return nil }
        self.profile = profile; self.id = id; self.folder = folder
        createdAt = f.created
        // (an imported one was the person's own doing, as a manual one: neither is ever swept)
        kind = f.kind.type == "beforeSwitch" ? .preSwitch : .manual
    }

    /// Those in a backups folder, oldest first.
    static func all(_ place: URL) -> [LegacyBackup] {
        BackupNames.names(place.path).flatMap { p in BackupNames.names(place.path + "/" + p).compactMap { LegacyBackup(profile: p, id: $0, place: place) } }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }
}

extension BackupCAS {
    /// What is known of a first-format backup that was taken over: `.retired/<name>.json`, beside the folder itself.
    struct Retired: Codable, Equatable {
        var version = BackupCAS.version
        var name: String                    // its folder in .retired: the backup's id, with a number when another profile's has it
        var profile: String
        var id: String
        var movedAt: Date
        var movedBy: String                 // the start of the app that moved it, which proves nothing yet
        var verifiedStarts = 0
        var lastStart: String? = nil
        /// Two starts since the move found the new copy whole.
        var eligible: Bool { verifiedStarts >= BackupCAS.startsNeeded }
    }

    static let startsNeeded = 2
    var retiredPath: String { place.path + "/" + Self.retiredName }

    /// Takes a first-format backup over: it is read in, restored again beside, and that restored folder compared with the original byte
    /// by byte. Only when they are the same does the original move to `.retired`; nothing is ever deleted here. Any difference or failure
    /// leaves the original where it was, and the new backup (if this call made it) is taken back.
    /// `launch`: this start of the app, any text of its own. `held`: backups an unfinished switch or restore names, which stay where they are.
    @discardableResult
    func migrate(_ old: LegacyBackup, launch: String, held: Set<String> = [], now: Date = Date()) throws -> Retired {
        guard !held.contains(old.id) else { throw CASError.refused("a switch or a restore that stopped half way names this backup") }
        var made: Manifest?
        do {
            // (there already: a run that ended between the two halves. It is compared like a new one)
            if (try? load(old.profile, old.id)) == nil {
                made = try ingest(tree: old.folder, profile: old.profile, id: old.id, kind: old.kind, createdAt: old.createdAt)
                guard made?.leftOut == 0 else { throw CASError.damaged("the backup \(old.id) changed while it was read") }
            }
            #if CL_AUDIT_TESTING
            seam?(.ingested, old.id)
            #endif
            try holding(old.profile, old.id) { m, l in
                let again = l.path + "/again"
                try restore(m, to: URL(fileURLWithPath: again))
                #if CL_AUDIT_TESTING
                seam?(.compared, again)
                #endif
                if let what = try Self.difference(old.folder, again) { throw CASError.damaged("the backup \(old.id) didn't come back the same: \(what)") }
            }
        } catch {
            if let made {
                try? delete(old.profile, old.id)
                _ = try? gc(only: made.blobs)
            }
            throw error
        }
        // (one at a time: a name free in .retired is this one's until the folder has it, and a record without a folder is a dead run's)
        return try locked(.exclusive) { try retire(old, launch: launch, now: now) }
    }

    private func retire(_ old: LegacyBackup, launch: String, now: Date) throws -> Retired {
        try Self.makeFolder(retiredPath)
        let folder = try Folder(retiredPath)
        for n in 1...99 {
            let r = Retired(name: n == 1 ? old.id : "\(old.id)-\(n)", profile: old.profile, id: old.id, movedAt: now, movedBy: launch)
            let to = retiredPath + "/" + r.name
            var st = stat()
            if lstat(to, &st) == 0 { continue }
            // the record first: a folder in .retired without one would never be offered
            do { try folder.replace(r.name + ".json", try Self.record(r)) } catch let e as FSError { throw CASError.failed("couldn't write the record of \(old.id)", e.code) }
            if renamex_np(old.folder, to, UInt32(RENAME_EXCL)) == 0 {
                rmdir((old.folder as NSString).deletingLastPathComponent)       // (only when it was the last one)
                return r
            }
            let code = errno
            try? folder.remove(r.name + ".json")
            guard code == EEXIST else { throw CASError.failed("couldn't move the backup \(old.id)", code) }
        }
        throw CASError.refused("the backup \(old.id) has no free name in \(Self.retiredName)")
    }

    private static func record(_ r: Retired) throws -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(r)
    }

    /// The taken-over backups whose folder is still in `.retired`.
    func retired() -> [Retired] { Self.retired(place) }

    /// …of a backups place, whether or not its store can be opened.
    static func retired(_ place: URL) -> [Retired] {
        let path = place.path + "/" + retiredName
        guard let folder = try? Folder(path) else { return [] }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return names(path).filter { $0.hasSuffix(".json") }.compactMap { file in
            guard let r = (try? folder.read(file, max: 1 << 20)).flatMap({ try? d.decode(Retired.self, from: $0) }), r.name + ".json" == file,
                  validPath(r.name), !r.name.contains("/") else { return nil }
            var st = stat()
            return lstat(path + "/" + r.name, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR ? r : nil
        }
    }

    /// Once at each start of the app: every taken-over backup is read whole from the new store. A start counts once, the one that moved it
    /// not at all, and a copy that isn't whole starts again from none.
    @discardableResult
    func recordStart(_ launch: String) throws -> [Retired] {
        let folder = try? Folder(retiredPath)
        return try retired().map { r in
            guard r.movedBy != launch, r.lastStart != launch else { return r }
            var next = r
            next.lastStart = launch
            next.verifiedStarts = (try? holding(r.profile, r.id) { m, _ in try verify(m) }) != nil ? r.verifiedStarts + 1 : 0
            try folder?.replace(r.name + ".json", try Self.record(next))
            return next
        }
    }

    /// Moves a taken-over backup's original out of `.retired`, after the person said so: refused before two starts have proved the copy, and
    /// when the copy isn't whole now. `trash` puts a folder in the Trash or throws.
    func trashRetired(_ name: String, confirmed: Bool, trash: (URL) throws -> Void = BackupCAS.toTrash) throws {
        guard confirmed else { throw CASError.refused("only after the person said so") }
        guard let r = retired().first(where: { $0.name == name }) else { throw CASError.missing("the backup \(name)") }
        guard r.eligible else { throw CASError.refused("the new copy has been proved by \(r.verifiedStarts) of \(Self.startsNeeded) starts") }
        try holding(r.profile, r.id) { m, _ in try verify(m) }
        try trash(URL(fileURLWithPath: retiredPath + "/" + name))
        try Folder(retiredPath).remove(name + ".json")
    }

    static func toTrash(_ url: URL) throws { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }

    // MARK: a profile's backups on their own

    /// A profile's backups as a store of their own in `folder` (made, empty): their manifests and every blob they need, cloned, so it takes
    /// no room (copied, where the disk can't clone) and opens like any other.
    func bundle(_ profile: String, in folder: URL) throws -> BackupCAS {
        let out = try BackupCAS(place: folder, cloning: cloning)
        let all = list(profile: profile)
        if let e = all.failure { throw e }
        if let bad = all.unreadable.first { throw CASError.damaged("the manifest of \(bad.id)") }
        var there = Set<String>()                   // (a blob several of them name is put there once)
        for s in all.snapshots {
            try holding(s.profile, s.id) { m, l in
                try verify(m)
                let into = try out.lease()
                defer { into.end() }
                for blob in m.blobs.subtracting(there) {
                    do {
                        let from = try blobFolder(blob), to = try out.blobFolder(blob, make: true)
                        var cloned = false
                        if clones(blob) {
                            do { try to.clone(blob, from: from, blob); cloned = true }
                            catch let e as FSError where e.step == .clone && [ENOTSUP, EXDEV, EINVAL].contains(e.code) {}
                        }
                        if !cloned { _ = try Self.copy(from, blob, to: to, blob) }
                    } catch let e as FSError where e.exists {
                        // (there already: read and compared below, like every other)
                    } catch let e as FSError { throw CASError.failed("couldn't put a backup aside", e.code == 0 ? EFTYPE : e.code) }
                    there.insert(blob)
                }
                try out.verify(try out.publish(m))
            }
        }
        return out
    }
}
