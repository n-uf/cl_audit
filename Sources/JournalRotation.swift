// JournalRotation: a journal of JSON lines (billing/journal.jsonl) put away by month, compressed, with no line lost. Whoever writes the
// journal knows nothing of it: a writer opens the file by its name, appends one line and closes it.
//
//   journal.jsonl                     what is being written
//   archive/YYYY-MM.jsonl.lzfse       the lines of a month (their `at`), one LZFSE stream
//   archive/closing.jsonl             the journal that was closed last, under its new name
//   archive/rotation.json             how much of it is in the archives, and the step under way
//   archive/lock                      flock: one rotation at a time
//
// The journal is due when it holds a line of an earlier month, or is larger than `limit`. It is closed by a rename, so a writer either
// has the old file or makes a new one. A writer that had opened it just before may still append to it: the closed file stays for `settle`
// seconds, what came late is archived too, and only then does it go.
//
// An archive that grows is written whole and swapped in. Which archives a step changes, and the hash of each before and after, is on
// the disk before the first is touched: a run that ends half way is finished by the next one, and no line is put in twice.
//
// `history` is every byte ever written, in order: the archives, what is left of the closed journal, the journal.

import CryptoKit
import Foundation
import SafeFS

struct JournalRotation {
    let folder: URL
    var name = "journal.jsonl"
    /// The size that closes a journal before its month is over.
    var limit: Int64 = 4 << 20
    var settle: TimeInterval = 60

    private static let closing = "closing.jsonl", state = "rotation.json", suffix = ".jsonl.lzfse", most = 1 << 30

    #if CL_AUDIT_TESTING
    enum Stage: CaseIterable { case closed, planned, archived, counted }
    /// A check's seam: throwing ends the run there, as a crash would.
    var seam: ((Stage) throws -> Void)?
    /// Another: called when `history` has found no archive, before it reads the journal.
    var unarchived: (() throws -> Void)?
    #endif

    enum Outcome: Equatable {
        /// Nothing to put away.
        case notDue
        /// Everything of the closed journal is archived; it goes once late writers can't have it open any more.
        case settling
        /// The closed journal is archived and gone.
        case done
    }

    /// One archive a step writes: its lines are `from..<to` of the closed journal. Hashes are of the uncompressed text ("" for no archive yet).
    private struct Part: Codable, Equatable { var month: String; var from: Int; var to: Int; var before: String; var after: String }
    private struct State: Codable, Equatable { var closedAt: Date; var taken = 0; var step: [Part] = [] }

    private var archive: URL { folder.appendingPathComponent("archive") }

    // MARK: rotating

    /// One look, and what is due: the closed journal of an earlier run is finished first. Any failure leaves every line where it was.
    @discardableResult
    func rotate(now: Date = Date()) throws -> Outcome {
        // (nothing written yet: nothing is made. The journal first: one closed meanwhile is found under its other name)
        guard try Self.there(folder.appendingPathComponent(name)) || Self.there(archive.appendingPathComponent(Self.closing)) else { return .notDue }
        return try locked { dir in
            var out = Outcome.notDue
            if try dir.has(Self.closing) {
                guard try finish(dir, now: now) else { return .settling }
                out = .done
            } else { try dir.remove(Self.state) }       // (of a closed journal that is gone: it would be taken for the next one's)
            guard try due(now) else { return out }
            let from = try Folder(folder.path)
            guard from.call({ renameatx_np($0, name, dir.descriptor, Self.closing, UInt32(RENAME_EXCL)) }) == 0 else { throw CASError.failed("couldn't close the journal", errno) }
            #if CL_AUDIT_TESTING
            try seam?(.closed)
            #endif
            return try finish(dir, now: now) ? .done : .settling
        }
    }

    private func due(_ now: Date) throws -> Bool {
        var st = stat()
        let path = folder.appendingPathComponent(name).path
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0 else { return false }
        if Int64(st.st_size) > limit { return true }
        let this = Self.month(now)
        return Self.lines(try Folder(folder.path).read(name, max: Self.most)).contains { Self.month(ofLine: $0).map { $0 < this } ?? false }
    }

    /// Archives what of the closed journal isn't yet; true when it was whole and is gone.
    private func finish(_ dir: Folder, now: Date) throws -> Bool {
        var s = try state(dir) ?? State(closedAt: now)
        // a clock set back since: the wait begins again from here, as how long it has been isn't known (saved with every step below)
        if now < s.closedAt { s.closedAt = now }
        let text = try dir.read(Self.closing, max: Self.most)
        // the step of a run that ended half way (of the bytes it was made for, which are still the first ones)
        if !s.step.isEmpty { try carryOut(&s, text, dir) }
        let settled = now.timeIntervalSince(s.closedAt) >= settle
        // whole lines; what has no line end may still be in the writing, until nobody can be writing
        let end = settled ? text.count : (text.lastIndex(of: 0x0A).map { $0 + 1 } ?? 0)
        if end > s.taken {
            s.step = try parts(text, from: s.taken, to: end, dir, now: now)
            try save(s, dir)
            #if CL_AUDIT_TESTING
            try seam?(.planned)
            #endif
            try carryOut(&s, text, dir)
        } else { try save(s, dir) }
        guard settled, try dir.size(Self.closing) == s.taken else { return false }
        // (every byte of it read back from the archives, once more, by its hash: `carryOut`)
        try dir.remove(Self.closing)
        try dir.remove(Self.state)
        return true
    }

    /// The archives the next bytes go in. Each line in its own month, but never in an earlier one than the line before it nor in one still
    /// to come: a clock that was set back moves no line past another. A line with no date goes with the one before.
    private func parts(_ text: Data, from: Int, to: Int, _ dir: Folder, now: Date) throws -> [Part] {
        let this = Self.month(now)
        var month = try months().last ?? "", out: [Part] = [], at = from
        for line in Self.lines(text[from..<to]) {
            let said = min(Self.month(ofLine: line) ?? (month.isEmpty ? this : month), this)
            month = max(month, said)
            if out.last?.month == month { out[out.count - 1].to = at + line.count } else { out.append(Part(month: month, from: at, to: at + line.count, before: "", after: "")) }
            at += line.count
        }
        for i in out.indices {
            let old = try unpacked(out[i].month, dir)
            out[i].before = old.map(Self.hash) ?? ""
            out[i].after = Self.hash((old ?? Data()) + text[out[i].from..<out[i].to])
        }
        return out
    }

    /// Writes the archives of a step, each only when it isn't written yet, and counts their bytes as taken.
    private func carryOut(_ s: inout State, _ text: Data, _ dir: Folder) throws {
        for p in s.step {
            guard p.from >= 0, p.from < p.to, p.to <= text.count, Self.isMonth(p.month) else { throw CASError.damaged("the record of the journal's rotation") }
            let old = try unpacked(p.month, dir), is_ = old.map(Self.hash) ?? ""
            if is_ == p.after { continue }
            guard is_ == p.before else { throw CASError.damaged("the archive of \(p.month) isn't the one the rotation began with") }
            let new = (old ?? Data()) + text[p.from..<p.to]
            guard Self.hash(new) == p.after else { throw CASError.damaged("the closed journal changed") }
            let packed = try (new as NSData).compressed(using: .lzfse) as Data
            guard try (packed as NSData).decompressed(using: .lzfse) as Data == new else { throw CASError.damaged("the journal didn't come back from the compressor as it was") }
            try dir.replace(p.month + Self.suffix, packed)
            guard try unpacked(p.month, dir).map(Self.hash) == p.after else { throw CASError.damaged("the archive of \(p.month) isn't on the disk as it was written") }
            #if CL_AUDIT_TESTING
            try seam?(.archived)
            #endif
        }
        s.taken = s.step.last?.to ?? s.taken
        s.step = []
        try save(s, dir)
        #if CL_AUDIT_TESTING
        try seam?(.counted)
        #endif
    }

    // MARK: reading

    /// The months there is an archive of, in order. A folder that can't be listed is an error, not one without archives.
    func months() throws -> [String] {
        try BackupCAS.entries(archive.path, noneFor: [ENOENT]).filter { $0.hasSuffix(Self.suffix) }.map { String($0.dropLast(Self.suffix.count)) }.filter(Self.isMonth).sorted()
    }

    /// Every byte ever written to the journal, in order. An archive that can't be read is an error, never a gap.
    func history() throws -> Data {
        if try !Self.there(archive) {
            #if CL_AUDIT_TESTING
            try unarchived?()
            #endif
            let all = try current()
            // (the archive's folder is made before a journal is closed: still none, so what was read was all of it)
            if try !Self.there(archive) { return all }
        }
        return try locked { dir in
            var out = Data()
            let closed = try dir.has(Self.closing)
            var s = closed ? try state(dir) ?? State(closedAt: Date()) : State(closedAt: Date())
            let text = closed ? try dir.read(Self.closing, max: Self.most) : Data()
            // (a step a run left half way: finished first, or its lines would be there twice or not at all)
            if !s.step.isEmpty { try carryOut(&s, text, dir) }
            for m in try months() { out += try unpacked(m, dir) ?? Data() }
            if s.taken < text.count { out += text[s.taken...] }
            return out + (try current())
        }
    }

    /// Whether something has this name; only "no such file" says no.
    private static func there(_ u: URL) throws -> Bool {
        var st = stat()
        if lstat(u.path, &st) == 0 { return true }
        let code = errno
        guard code == ENOENT else { throw CASError.failed("couldn't look for \(u.lastPathComponent)", code) }
        return false
    }

    private func current() throws -> Data {
        do { return try Folder(folder.path, followingLink: true).read(name, max: Self.most) } catch let e as FSError where e.missing { return Data() }
    }

    private func unpacked(_ month: String, _ dir: Folder) throws -> Data? {
        let packed: Data
        do { packed = try dir.read(month + Self.suffix, max: Self.most) } catch let e as FSError where e.missing { return nil }
        guard let text = try? (packed as NSData).decompressed(using: .lzfse) as Data else { throw CASError.damaged("the archive of \(month)") }
        return text
    }

    private func state(_ dir: Folder) throws -> State? {
        let data: Data
        do { data = try dir.read(Self.state, max: 1 << 20) } catch let e as FSError where e.missing { return nil }
        guard let s = try? JSONDecoder().decode(State.self, from: data), s.taken >= 0 else { throw CASError.damaged("the record of the journal's rotation") }
        return s
    }

    private func save(_ s: State, _ dir: Folder) throws { try dir.replace(Self.state, try JSONEncoder().encode(s)) }

    private func locked<T>(_ body: (Folder) throws -> T) throws -> T {
        try BackupCAS.makeFolder(archive.path)
        let dir = try Folder(archive.path), fd = dir.call { openat($0, "lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600) }
        guard fd >= 0 else { throw CASError.failed("couldn't open the journal's lock", errno) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 { guard errno == EINTR else { throw CASError.failed("couldn't take the journal's lock", errno) } }
        return try body(dir)
    }

    // MARK: lines and months

    private static func hash(_ d: Data) -> String { BackupCAS.hex(SHA256.hash(data: d)) }

    /// The lines with their ends; the last may have none.
    private static func lines(_ d: Data) -> [Data] {
        var out: [Data] = [], from = d.startIndex
        while from < d.endIndex {
            let to = d[from...].firstIndex(of: 0x0A).map { $0 + 1 } ?? d.endIndex
            out.append(d[from..<to]); from = to
        }
        return out
    }

    static func isMonth(_ s: String) -> Bool { s.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil }

    /// The month (UTC) a line says it is from.
    private static func month(ofLine line: Data) -> String? {
        struct Line: Decodable { var at: String }
        return (try? JSONDecoder().decode(Line.self, from: line)).map { String($0.at.prefix(7)) }.flatMap { isMonth($0) ? $0 : nil }
    }

    private static func month(_ d: Date) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let p = c.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", p.year!, p.month!)
    }
}

private extension Folder {
    func size(_ name: String) throws -> Int {
        var st = stat()
        guard fstatat(descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { throw FSError(.open, name) }
        return Int(st.st_size)
    }

    func has(_ name: String) throws -> Bool {
        var st = stat()
        if fstatat(descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw FSError(.open, name) }
        return false
    }
}
