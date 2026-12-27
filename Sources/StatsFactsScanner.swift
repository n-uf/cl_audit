// StatsFactsScanner: the session files read into small digests for the stats card's facts (Sources/StatsFactsCompute.swift).
//
// StatsScanner keeps every reply of the files the 30-day charts need; "all" goes back through every file Claude Code still has,
// and keeping those replies would hold the whole history in memory. So here each file is read once into a digest of its days
// (FactsDay: replies, tokens, 24 hour counts, tokens and replies per model, session ids) and the replies are let go. A digest
// is a few hundred bytes a day; the ids of the last 256 responses of a file are kept as 64-bit hashes (to tell a response split
// over several lines, written close together, from a new one), and the file's first bytes and the bytes before the stop, with
// its identity (inode), to tell a rewritten file: most session files begin with the same bytes, so the first ones alone can't.
//
// A file is read from where it stopped (Claude Code only appends), and only when its size or time changed. Each file is read
// under StatsScanner's scan lock on its own, never the whole history, so a scan the dashboard asked for goes first. A reply
// line still being written is left until it is whole. A change of time zone drops every digest: the next read buckets the
// replies again in the new zone (StatsFactsCompute.swift says why). Usage history turned off drops them too (StatsScanner.forget).
//
// Only time, model name, token counts and the session id of each reply are read, as StatsScanner does (it is the same parse);
// no message text is kept.

import Foundation
import os

enum StatsFactsScanner {
    /// What one session file has given so far.
    struct FileDigest {
        var offset = 0                      // the end of the last whole line read
        var head = Data()                   // the file's first bytes
        var last = Data()                   // the bytes just before `offset`: the file read on must still have them there
        var seen = RecentIDs()              // the last responses read, by hash of their id (one response's lines are written close together)
        var session = ""                    // the last session id (a line with none keeps it)
        var days: [Int: FactsDay] = [:]     // by local day number
    }

    /// The hashes of the last `capacity` response ids of a file: a response written as several lines is told from a new one
    /// while its lines are near each other, and a file of any length keeps only these (not one hash per reply for good).
    struct RecentIDs {
        static let capacity = 256
        private var ring: [UInt64] = []
        private var next = 0
        private var members = Set<UInt64>()
        var count: Int { members.count }
        /// Whether `h` is new (and kept now, the oldest let go once the ring is full).
        mutating func insert(_ h: UInt64) -> Bool {
            guard members.insert(h).inserted else { return false }
            if ring.count < Self.capacity {
                ring.append(h)
            } else {
                members.remove(ring[next])
                ring[next] = h
                next = (next + 1) % Self.capacity
            }
            return true
        }
    }
    /// `identity`: the file's own identity (its inode): another one is another file, read from the start.
    private struct Cached { let mtime: Date; let size: Int; let identity: NSObject?; let digest: FileDigest }
    private struct State {
        var cache: [String: Cached] = [:]
        var zone = ""                       // the time zone the digests are bucketed in
        var epoch = 0                       // forget() bumps it: a scan under way then keeps nothing
        var filesRead = 0
        var linesRead = 0
    }
    /// What is kept between scans. What leaves the cache is let go of once the lock is free.
    private static let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// For the checks: the files read (in whole or from a stop) and the lines looked at since the start.
    static var filesRead: Int { state.withLockUnchecked { $0.filesRead } }
    static var linesRead: Int { state.withLockUnchecked { $0.linesRead } }
    /// The digests kept now (for the checks).
    static var kept: Int { state.withLockUnchecked { $0.cache.count } }

    /// Usage history turned off: every digest goes.
    static func forget() {
        let old = state.withLockUnchecked { s -> [String: Cached] in
            let was = s.cache; s.cache = [:]; s.epoch += 1; return was
        }
        withExtendedLifetime(old) {}
    }

    /// Made at the first look (`days`), before a file is read: from then on StatsScanner.forget lets the digests go too. (Turned off
    /// before that, there is no digest, and `days` reads nothing.)
    private static let forgottenWithTheRest: Void = StatsScanner.alsoForget { forget() }

    /// The days of every file of the given accounts (`projects`: the folder of its session folders), by account id and local
    /// day number; none while Usage history is off. `existing`: every profile there is, shown or not: the digests of any other
    /// account (a profile removed) go; those of a profile only left out of `roots` (hidden) are kept. Call off the main thread.
    static func days(for roots: [(id: String, projects: URL)], calendar: Calendar, existing: Set<String>? = nil) -> [String: [Int: FactsDay]] {
        _ = forgottenWithTheRest
        let cal = StatsFactsCompute.gregorian(calendar)
        let zoneID = cal.timeZone.identifier
        let (started, otherZone) = state.withLockUnchecked { s -> (Int, [String: Cached]) in
            var was: [String: Cached] = [:]
            if s.zone != zoneID { was = s.cache; s.cache = [:]; s.zone = zoneID }
            return (s.epoch, was)
        }
        withExtendedLifetime(otherZone) {}
        guard StatsScanner.enabled else { return [:] }
        var out: [String: [Int: FactsDay]] = [:]
        var live = Set<String>()
        let fm = FileManager.default
        for r in roots {
            var mine = out[r.id] ?? [:]
            for dir in (try? fm.contentsOfDirectory(at: r.projects, includingPropertiesForKeys: nil)) ?? [] {
                let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .fileResourceIdentifierKey]
                let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
                for f in files where f.pathExtension == "jsonl" {
                    guard let v = try? f.resourceValues(forKeys: Set(keys)),
                          let mtime = v.contentModificationDate else { continue }
                    let size = v.fileSize ?? 0
                    let identity = v.fileResourceIdentifier as? NSObject
                    let key = r.id + "|" + f.path
                    live.insert(key)
                    let (hit, stop) = state.withLockUnchecked { ($0.cache[key], $0.epoch != started) }
                    if stop { return [:] }                                   // turned off meanwhile
                    let d: FileDigest
                    if let hit, hit.mtime == mtime, hit.size == size, hit.identity == identity {
                        d = hit.digest
                    } else {
                        // another file in the same place (another identity) is read from the start, whatever its first bytes
                        let before = hit.flatMap { $0.identity == identity ? $0.digest : nil }
                        d = StatsScanner.underScanLock {
                            read((try? Data(contentsOf: f, options: .alwaysMapped)) ?? Data(), account: r.id, after: before, calendar: cal)
                        }
                        let kept = Cached(mtime: mtime, size: size, identity: identity, digest: d)
                        let old = state.withLockUnchecked { s -> Cached? in
                            s.filesRead += 1
                            return s.epoch == started && s.zone == zoneID ? s.cache.updateValue(kept, forKey: key) : nil
                        }
                        withExtendedLifetime((old, kept)) {}
                    }
                    for (day, v) in d.days { mine[day, default: FactsDay()].merge(v) }
                }
            }
            out[r.id] = mine
        }
        // files that are gone (Claude Code's clean-up) lose their digests, for the accounts looked at; so do those of a profile
        // that is no more (when the caller says which there are)
        let ids = Set(roots.map(\.id))
        let unpruned = state.withLockUnchecked { s -> [String: Cached] in
            guard s.epoch == started else { return [:] }
            let was = s.cache
            s.cache = was.filter {
                let account = String($0.key.split(separator: "|", maxSplits: 1).first ?? "")
                if let existing, !existing.contains(account) { return false }
                return live.contains($0.key) || !ids.contains(account)
            }
            return was
        }
        withExtendedLifetime(unpruned) {}
        return out
    }

    /// A session file's contents read on from where `before` stopped, or from the start when there's nothing before or `data`
    /// isn't the file read then (shorter, other first bytes, or no line break where its last whole line ended).
    static func read(_ data: Data, account: String, after before: FileDigest?, calendar: Calendar) -> FileDigest {
        var d = FileDigest()
        if let b = before, StatsScanner.continues(data, offset: b.offset, head: b.head, last: b.last) {
            d = b
        } else {
            d.head = Data([UInt8](data.prefix(64)))        // a copy: a slice would keep the whole mapped file
        }
        var start = data.startIndex + d.offset
        var session = d.session
        var lines = 0
        while let end = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<end]
            start = data.index(after: end)
            lines += 1
            // (a pool per line: the parse's objects, message text included, are let go at once; see StatsScanner.read)
            autoreleasepool {
                guard let p = StatsScanner.parse(line, account: account, session: session),
                      d.seen.insert(hash(p.id)) else { return }
                session = p.reply.session
                let (day, hour) = StatsFactsCompute.dayAndHour(p.reply.date, calendar)
                d.days[day, default: FactsDay()].add(p.reply, hour: hour)
            }
        }
        d.offset = start - data.startIndex
        d.last = StatsScanner.sample(data, before: d.offset)
        d.session = session
        state.withLockUnchecked { $0.linesRead += lines }
        return d
    }

    /// FNV-1a over the id's bytes: the same in every run, so the checks can read it.
    static func hash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
}
