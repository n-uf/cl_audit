// StatsFactsScanner: the session files read into small digests for the stats card's facts (Sources/StatsFacts.swift).
//
// StatsScanner keeps every reply of the files the 30-day charts need; "all" goes back through every file Claude Code still has,
// and keeping those replies would hold the whole history in memory. So here each file is read once into a digest of its days
// (FactsDay: replies, tokens, 24 hour counts, tokens and replies per model, session ids) and the replies are let go. A digest
// is a few hundred bytes a day; the ids of the responses seen are kept as 64-bit hashes (to tell a response split over several
// lines from a new one), and the file's first bytes, to tell a rewritten file.
//
// A file is read from where it stopped (Claude Code only appends), and only when its size or time changed. Each file is read
// under StatsScanner's scan lock on its own, never the whole history, so a scan the dashboard asked for goes first. A reply
// line still being written is left until it is whole. A change of time zone drops every digest: the next read buckets the
// replies again in the new zone (StatsFacts.swift says why). Usage history turned off drops them too (StatsScanner.forget).
//
// Only time, model name, token counts and the session id of each reply are read, as StatsScanner does (it is the same parse);
// no message text is kept.

import Foundation

enum StatsFactsScanner {
    /// What one session file has given so far.
    struct FileDigest {
        var offset = 0                      // the end of the last whole line read
        var head = Data()                   // the file's first bytes: different ones mean another file (rewritten)
        var seen = Set<UInt64>()            // the responses read, by hash of their id
        var session = ""                    // the last session id (a line with none keeps it)
        var days: [Int: FactsDay] = [:]     // by local day number
    }
    private struct Cached { let mtime: Date; let size: Int; let digest: FileDigest }
    private static var cache: [String: Cached] = [:]
    private static var zone = ""            // the time zone the digests are bucketed in
    private static var epoch = 0            // forget() bumps it: a scan under way then keeps nothing
    private static let lock = NSLock()
    /// For the checks: the files read (in whole or from a stop) and the lines looked at since the start.
    private(set) static var filesRead = 0
    private(set) static var linesRead = 0
    /// The digests kept now (for the checks).
    static var kept: Int { lock.lock(); defer { lock.unlock() }; return cache.count }

    /// Usage history turned off: every digest goes.
    static func forget() {
        lock.lock(); cache = [:]; epoch += 1; lock.unlock()
    }

    /// The days of every file of the given accounts (`projects`: the folder of its session folders), by account id and local
    /// day number; none while Usage history is off. Call off the main thread.
    static func days(for roots: [(id: String, projects: URL)], calendar: Calendar) -> [String: [Int: FactsDay]] {
        let cal = StatsFactsCompute.gregorian(calendar)
        let zoneID = cal.timeZone.identifier
        lock.lock()
        if zone != zoneID { cache = [:]; zone = zoneID }
        let started = epoch
        lock.unlock()
        guard StatsScanner.enabled else { return [:] }
        var out: [String: [Int: FactsDay]] = [:]
        var live = Set<String>()
        let fm = FileManager.default
        for r in roots {
            var mine = out[r.id] ?? [:]
            for dir in (try? fm.contentsOfDirectory(at: r.projects, includingPropertiesForKeys: nil)) ?? [] {
                let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys:
                                [.contentModificationDateKey, .fileSizeKey])) ?? []
                for f in files where f.pathExtension == "jsonl" {
                    guard let v = try? f.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                          let mtime = v.contentModificationDate else { continue }
                    let size = v.fileSize ?? 0
                    let key = r.id + "|" + f.path
                    live.insert(key)
                    lock.lock(); let hit = cache[key], stop = epoch != started; lock.unlock()
                    if stop { return [:] }                                   // turned off meanwhile
                    let d: FileDigest
                    if let hit, hit.mtime == mtime, hit.size == size {
                        d = hit.digest
                    } else {
                        d = StatsScanner.underScanLock {
                            read((try? Data(contentsOf: f, options: .alwaysMapped)) ?? Data(), account: r.id, after: hit?.digest, calendar: cal)
                        }
                        lock.lock()
                        if epoch == started && zone == zoneID { cache[key] = Cached(mtime: mtime, size: size, digest: d) }
                        filesRead += 1
                        lock.unlock()
                    }
                    for (day, v) in d.days { mine[day, default: FactsDay()].merge(v) }
                }
            }
            out[r.id] = mine
        }
        // files that are gone (Claude Code's clean-up) lose their digests, for the accounts looked at
        let ids = Set(roots.map(\.id))
        lock.lock()
        if epoch == started { cache = cache.filter { live.contains($0.key) || !ids.contains(String($0.key.split(separator: "|", maxSplits: 1).first ?? "")) } }
        lock.unlock()
        return out
    }

    /// A session file's contents read on from where `before` stopped, or from the start when there's nothing before or `data`
    /// isn't the file read then (shorter, other first bytes, or no line break where its last whole line ended).
    static func read(_ data: Data, account: String, after before: FileDigest?, calendar: Calendar) -> FileDigest {
        var d = FileDigest()
        if let b = before, b.offset > 0, b.offset <= data.count, data[data.startIndex + b.offset - 1] == 0x0A,
           data.prefix(b.head.count) == b.head {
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
                guard let p = StatsScanner.parse(line, account: account, session: &session),
                      d.seen.insert(hash(p.id)).inserted else { return }
                let (day, hour) = StatsFactsCompute.dayAndHour(p.reply.date, calendar)
                d.days[day, default: FactsDay()].add(p.reply, hour: hour)
            }
        }
        d.offset = start - data.startIndex
        d.session = session
        lock.lock(); linesRead += lines; lock.unlock()
        return d
    }

    /// FNV-1a over the id's bytes: the same in every run, so the checks can read it.
    static func hash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
}
