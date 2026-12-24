// StorageMeasure: what cl_audit's data folder and its Dock icon apps take on the disk, by category, looked at and never
// touched. `cl_audit --measure-storage` prints it (Sources/main.swift). Foundation and Darwin only.
//
// A backup is made of clones: its files share their blocks with the originals and with other backups, so the sizes a folder
// listing adds up say little about the disk. Three numbers for each category, each file counted once (by volume and file
// number, so a hard link isn't counted twice):
//
//   logicalBytes         the files' lengths (st_size), what a listing adds up
//   allocatedBytes       the blocks the files name (st_blocks * 512): a block two clones share is counted in both
//   uniquePrivateBytes   the blocks no other file and no snapshot names (ATTR_CMNEXT_PRIVATESIZE): what deleting that one file
//                        alone gives back
//
// uniquePrivateBytes is a floor for a whole category: blocks shared only among its own files are private to none of them, yet
// go when all of them go. So a fourth number gives the ceiling: allocatedOncePerCloneBytes counts files that are still exact
// clones of each other (one clone id, ATTR_CMNEXT_CLONEID) once. What the category really takes lies between the two.
//
// What is printed is sums: no path, name, profile id, address or account is in it. Nothing is written, no file's contents are
// read (but the profile list's ids, by the caller), and no link is followed.

import Foundation

enum StorageMeasure {
    enum Category: String, CaseIterable {
        case backupsActive                  // backups/<a profile in the list>/
        case backupsOrphaned                // backups/<a profile no longer in it>/
        case backupsUnclassified            // the profile list couldn't be read, so nobody can say which of the two
        case backupsCompact                 // backups/v2/: every profile's, kept by their contents (BackupCAS)
        case backupsRetired                 // backups/.retired/: originals kept until their compact copies are proved
        case restores, billing, limitHistory
        case readingsV2                     // readings/v2/
        case dockIconApps                   // the per-profile Dock icon apps, in /Applications
        case other                          // everything else in the data folder
    }

    struct Sizes: Codable, Equatable {
        var files = 0
        var logicalBytes: Int64 = 0
        var allocatedBytes: Int64 = 0
        var uniquePrivateBytes: Int64 = 0
        var allocatedOncePerCloneBytes: Int64 = 0
    }

    struct Report: Codable, Equatable {
        var version = 1
        var categories: [String: Sizes] = Dictionary(uniqueKeysWithValues: Category.allCases.map { ($0.rawValue, Sizes()) })
        /// Every category together. Its allocatedOncePerCloneBytes counts a clone found in two categories once, so it can be less than
        /// their sum.
        var total = Sizes()
        var activeProfileFolders = 0, orphanedProfileFolders = 0, dockIconAppCount = 0
        /// The profile list was read: only then is a backup called active or orphaned.
        var profileListRead = false
        /// Backups go to a folder the person picked (Settings ▸ General ▸ Backups): what lies there isn't measured here.
        var backupsKeptElsewhere = false
        /// Files the volume gave no private size for (not APFS): their allocated size stands in for it.
        var filesWithoutPrivateSize = 0
        /// Folders that couldn't be opened or listed, ones on another volume, and entries a listing had an error for: 0 is all measured.
        var foldersNotMeasured = 0

        subscript(_ c: Category) -> Sizes {
            get { categories[c.rawValue] ?? Sizes() }
            set { categories[c.rawValue] = newValue }
        }

        /// The report as JSON, its keys sorted.
        var json: String {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }

    /// `folder`: cl_audit's data folder. `profiles`: the ids in the profile list, nil when it couldn't be read. `dockIconApps`:
    /// the Dock icon apps. One that isn't there counts nothing. `also`: folders elsewhere, each with what it counts as (backups in a
    /// folder the person picked, where only cl_audit's own may be looked at: the caller knows which).
    static func measure(folder: URL, profiles: Set<String>?, dockIconApps: [URL] = [], also: [(folder: String, as: Category)] = []) -> Report {
        var walk = Walk(profiles: profiles.map { Set($0.map(key)) })
        walk.report.profileListRead = profiles != nil
        walk.root(folder.path, .top)
        for a in also { walk.root(a.folder, .inside(a.as)) }
        for app in dockIconApps where walk.root(app.path, .inside(.dockIconApps)) { walk.report.dockIconAppCount += 1 }
        return walk.report
    }

    /// The ids in a profile list's bytes (accounts.json), or nil when it isn't one. Only the ids are taken, and nothing is tidied or
    /// saved, as the app's own loading of the list may do.
    static func profileIDs(_ list: Data) -> Set<String>? {
        struct List: Decodable { struct Entry: Decodable { var id: String }; var accounts: [Entry] }
        return (try? JSONDecoder().decode(List.self, from: list)).map { Set($0.accounts.map(\.id)) }
    }

    /// A profile id as a folder's name is compared: APFS takes the two spellings of an accent, and by default either case, for one.
    private static func key(_ id: String) -> String { id.precomposedStringWithCanonicalMapping.lowercased() }

    // MARK: the walk

    /// Where in the data folder a folder lies: what its files count as, and what its folders are.
    private enum Place {
        case top, backups, readings
        case inside(Category)
    }

    private struct FileKey: Hashable { let volume: dev_t; let number: UInt64 }
    private struct CloneKey: Hashable { let volume: dev_t; let clone: UInt64 }

    private struct Walk {
        let profiles: Set<String>?
        var report = Report()
        private var linked = Set<FileKey>()                       // files with more than one name, counted
        private var clones: [CloneKey: UInt32] = [:]              // clone ids counted: a bit for each category
        private let buffer = Buffer()

        init(profiles: Set<String>?) { self.profiles = profiles }

        /// A folder to measure, by its path (its own last step never a link). False: it isn't there.
        @discardableResult
        mutating func root(_ path: String, _ place: Place) -> Bool {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { if errno != ENOENT { report.foldersNotMeasured += 1 }; return false }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0 else { report.foldersNotMeasured += 1; return false }
            visit(fd, place, volume: st.st_dev)
            return true
        }

        private mutating func visit(_ dir: Int32, _ place: Place, volume: dev_t) {
            var folders: [(name: [CChar], place: Place)] = []
            // (the entries first and the folders in it after: the buffer is one, and shared)
            let missed = buffer.list(dir) { e in
                var st = stat()
                // (gone since, or the agent's temp file: nothing to count)
                guard fstatat(dir, e.name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return }
                switch st.st_mode & S_IFMT {
                case S_IFDIR:
                    guard st.st_dev == volume else { report.foldersNotMeasured += 1; return }
                    folders.append((e.name, child(place, String(cString: e.name), in: dir)))
                case S_IFREG: count(e, st, as: category(place))
                default: break                  // a link, a socket: no size of its own worth a number
                }
            }
            report.foldersNotMeasured += missed
            for f in folders {
                let fd = openat(dir, f.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { if errno != ENOENT { report.foldersNotMeasured += 1 }; continue }
                visit(fd, f.place, volume: volume)
                close(fd)
            }
        }

        private func category(_ place: Place) -> Category {
            if case .inside(let c) = place { return c }
            return .other
        }

        private mutating func child(_ place: Place, _ name: String, in dir: Int32) -> Place {
            switch place {
            case .inside: return place
            case .readings: return .inside(name == "v2" ? .readingsV2 : .other)
            case .top:
                switch name {
                case "backups": return .backups
                case "readings": return .readings
                case "restores": return .inside(.restores)
                case "billing": return .inside(.billing)
                case "limit-history": return .inside(.limitHistory)
                default: return .inside(.other)
                }
            case .backups:
                if name == ".retired" { return .inside(.backupsRetired) }
                // (the store, by the file it is known by: a profile may be called v2 where there is none)
                var st = stat()
                if name == "v2", fstatat(dir, "v2/store.json", &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG { return .inside(.backupsCompact) }
                // (a hidden one is an export's or an import's work folder, no profile's: SessionsBackup.validProfile)
                guard !name.hasPrefix(".") else { return .inside(.other) }
                guard let profiles else { return .inside(.backupsUnclassified) }
                if profiles.contains(StorageMeasure.key(name)) { report.activeProfileFolders += 1; return .inside(.backupsActive) }
                report.orphanedProfileFolders += 1
                return .inside(.backupsOrphaned)
            }
        }

        private mutating func count(_ e: Buffer.Entry, _ st: stat, as c: Category) {
            if st.st_nlink > 1, !linked.insert(FileKey(volume: st.st_dev, number: st.st_ino)).inserted { return }
            let allocated = Int64(st.st_blocks) * 512
            if e.privateBytes == nil { report.filesWithoutPrivateSize += 1 }
            var one = Sizes(files: 1, logicalBytes: Int64(st.st_size), allocatedBytes: allocated, uniquePrivateBytes: e.privateBytes ?? allocated,
                            allocatedOncePerCloneBytes: allocated)
            var all = one
            if let id = e.clone, id != 0 {
                let k = CloneKey(volume: st.st_dev, clone: id), bit = UInt32(1) << UInt32(Category.allCases.firstIndex(of: c)!)
                let seen = clones[k] ?? 0
                if seen & bit != 0 { one.allocatedOncePerCloneBytes = 0 }
                if seen != 0 { all.allocatedOncePerCloneBytes = 0 }
                clones[k] = seen | bit
            }
            StorageMeasure.add(one, to: &report[c])
            StorageMeasure.add(all, to: &report.total)
        }
    }

    private static func add(_ s: Sizes, to t: inout Sizes) {
        t.files += s.files
        t.logicalBytes += s.logicalBytes
        t.allocatedBytes += s.allocatedBytes
        t.uniquePrivateBytes += s.uniquePrivateBytes
        t.allocatedOncePerCloneBytes += s.allocatedOncePerCloneBytes
    }

    // MARK: getattrlistbulk

    /// A folder's entries with their private sizes and clone ids, many at a call (getattrlistbulk).
    final class Buffer {                        // (not private: Checks/storage reads made-up entries with `each`)
        struct Entry {
            let name: [CChar]                   // the bytes as the volume has them, NUL at the end
            let privateBytes: Int64?            // nil: not said (no APFS volume, or not a file)
            let clone: UInt64?
        }

        private static let size = 256 * 1024
        private let raw = UnsafeMutableRawBufferPointer.allocate(byteCount: Buffer.size, alignment: 8)
        deinit { raw.deallocate() }

        /// Every entry of the open folder `dir` to `body`. How many it had an error for (`each`), and one more when the listing failed
        /// before its end: 0 is a folder read whole.
        func list(_ dir: Int32, _ body: (Entry) -> Void) -> Int {
            var missed = 0
            var want = attrlist()
            want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            want.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_ERROR)
            want.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) | attrgroup_t(ATTR_CMNEXT_CLONEID)
            while true {
                let n = getattrlistbulk(dir, &want, raw.baseAddress!, raw.count, UInt64(FSOPT_ATTR_CMN_EXTENDED))
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return n == 0 ? missed : missed + 1 }
                guard let failed = Buffer.each(Int(n), in: UnsafeRawBufferPointer(raw), body) else { return missed + 1 }
                missed += failed
            }
        }

        /// The `n` entries one call wrote to `raw`, each that has a name to `body`. How many came with an error or can't be read, with a
        /// name or without (one with a name is still looked at by it); nil when the bytes are no entries.
        static func each(_ n: Int, in raw: UnsafeRawBufferPointer, _ body: (Entry) -> Void) -> Int? {
            var at = 0, failed = 0
            for _ in 0..<n {
                guard at + 24 <= raw.count else { return nil }
                let length = Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
                // (never past what the call can have written)
                guard length >= 24, at + length <= raw.count else { return nil }
                let (e, error) = entry(raw, at, length)
                if error != 0 || e == nil { failed += 1 }
                if let e { body(e) }
                at += length
            }
            return failed
        }

        /// One entry: its length, the attributes returned, the error if there was one, then the attributes themselves in the order of
        /// their bits, each only when it was returned.
        private static func entry(_ raw: UnsafeRawBufferPointer, _ start: Int, _ length: Int) -> (Entry?, error: UInt32) {
            let got = raw.loadUnaligned(fromByteOffset: start + 4, as: attribute_set_t.self), end = start + length
            var at = start + 4 + MemoryLayout<attribute_set_t>.size
            func next<T>(_: T.Type) -> T? {
                guard at + MemoryLayout<T>.size <= end else { return nil }
                defer { at += MemoryLayout<T>.size }
                return raw.loadUnaligned(fromByteOffset: at, as: T.self)
            }
            let error = got.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0 ? next(UInt32.self) ?? 0 : 0
            guard got.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { return (nil, error) }
            let nameAt = at
            guard let ref = next(attrreference_t.self) else { return (nil, error) }
            let from = nameAt + Int(ref.attr_dataoffset), count = Int(ref.attr_length)
            guard count > 1, from >= start, from + count <= end, raw[from + count - 1] == 0 else { return (nil, error) }
            let name = raw[from..<(from + count)].map { CChar(bitPattern: $0) }
            let size = got.forkattr & attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) != 0 ? next(Int64.self) : nil
            let clone = got.forkattr & attrgroup_t(ATTR_CMNEXT_CLONEID) != 0 ? next(UInt64.self) : nil
            return (Entry(name: name, privateBytes: size, clone: clone), error)
        }
    }
}
