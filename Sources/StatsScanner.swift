// StatsScanner: usage history from the session files Claude Code writes under <settings folder>/projects.
// Every assistant reply records its time, model, token counts, project folder (cwd) and surface
// (entrypoint). Only those fields are read; message text is never kept. Files are re-read only when
// they change, so after the first scan (a few seconds) updates are quick.
//
// The charts made of the replies are Stats.swift's, and whether anything may be read at all is HistoryPrefs'.

import Foundation
import os

enum StatsScanner {
    /// What a session file has given so far. Claude Code only appends to these files, so the next look reads on from
    /// `offset` (the end of the last whole line) with the response ids seen up to there. The last line, while it's still
    /// being written (no line break yet), is read again each time and kept apart (`tail`) until it's whole.
    struct Progress {
        var offset = 0
        var replies: [Reply] = []
        var seen = Set<String>()
        var tail: [Reply] = []
        var head = Data()                       // the file's first bytes: different ones mean another file (rewritten)
        var last = Data()                       // the bytes just before `offset`: the file read on must still have them there
    }
    /// `identity`: the file's own identity (its inode, `.fileResourceIdentifierKey`): another one is another file, read from the start.
    private struct Cached { let mtime: Date; let size: Int; let identity: NSObject?; let progress: Progress }

    /// Whether `data` still holds what was read up to `offset` (a file Claude Code only appended to): it reaches that far, a line
    /// ended there, and its first bytes and the bytes before the offset are the ones seen then. (The first 64 bytes alone are not
    /// enough: most session files begin with the same ones.)
    static func continues(_ data: Data, offset: Int, head: Data, last: Data) -> Bool {
        guard offset > 0, offset <= data.count, data[data.startIndex + offset - 1] == 0x0A,
              data.prefix(head.count) == head, offset >= last.count else { return false }
        return data[(data.startIndex + offset - last.count)..<(data.startIndex + offset)] == last
    }

    /// The (up to) 64 bytes before `offset`, copied (a slice would keep the whole mapped file).
    static func sample(_ data: Data, before offset: Int) -> Data {
        Data([UInt8](data[(data.startIndex + max(0, offset - 64))..<(data.startIndex + offset)]))
    }
    private struct State {
        var cache: [String: Cached] = [:]
        var epoch = 0                           // forget() bumps it: a scan under way then keeps nothing
    }
    /// What is kept between scans. What leaves the cache is let go of once the lock is free.
    private static let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// One scan at a time (the dashboard, the launcher's week, the CSV): the next one finds what the last one read.
    private static let scanLock = NSLock()

    /// Settings ▸ General ▸ Privacy ▸ Usage history (DashboardPrefs.history). Off: no session file is opened.
    static var enabled: Bool { HistoryPrefs.enabled }

    /// Usage history turned off: everything read so far goes, here and wherever else it was kept (`alsoForget`), before this returns.
    static func forget() {
        let old = state.withLockUnchecked { s -> [String: Cached] in
            let was = s.cache; s.cache = [:]; s.epoch += 1; return was
        }
        withExtendedLifetime(old) {}
        let others = forgetters.withLockUnchecked { $0 }       // (copied out of their lock before they run)
        for f in others { f() }
    }

    /// What `forget` runs too. Whoever keeps something of its own from the session files (StatsFactsScanner's digests) adds how to
    /// let it go, once, before it reads the first file.
    static func alsoForget(_ body: @escaping () -> Void) { forgetters.withLockUnchecked { $0.append(body) } }
    private static let forgetters = OSAllocatedUnfairLock<[() -> Void]>(uncheckedState: [])

    /// Runs `body` while no history scan is under way (and none starts): StatsFactsScanner reads one file at a time under
    /// it, so a scan the dashboard asked for goes first and never waits for a whole history.
    static func underScanLock<T>(_ body: () -> T) -> T {
        scanLock.lock(); defer { scanLock.unlock() }
        return body()
    }

    /// All replies of the given accounts since `since` (none while Usage history is off). Call off the main thread.
    static func replies(for entries: [AccountEntry], since: Date) -> [Reply] {
        scanLock.lock(); defer { scanLock.unlock() }
        let started = state.withLockUnchecked { $0.epoch }     // before `enabled`: turned off after this, it stops below
        guard enabled else { return [] }
        var out: [Reply] = []
        let fm = FileManager.default
        for e in entries {
            let projects = URL(fileURLWithPath: Account(e).configDir).appendingPathComponent("projects")
            for dir in (try? fm.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [] {
                let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .fileResourceIdentifierKey]
                let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)) ?? []
                for f in files where f.pathExtension == "jsonl" {
                    guard let v = try? f.resourceValues(forKeys: Set(keys)),
                          let mtime = v.contentModificationDate, mtime >= since else { continue }
                    let size = v.fileSize ?? 0
                    let identity = v.fileResourceIdentifier as? NSObject
                    let key = e.id + "|" + f.path
                    let (hit, stop) = state.withLockUnchecked { ($0.cache[key], $0.epoch != started) }
                    if stop { return [] }                                    // turned off meanwhile
                    let p: Progress
                    if let hit, hit.mtime == mtime, hit.size == size, hit.identity == identity {
                        p = hit.progress
                    } else {
                        // another file in the same place (another identity) is read from the start, whatever its first bytes
                        let before = hit.flatMap { $0.identity == identity ? $0.progress : nil }
                        p = read((try? Data(contentsOf: f, options: .alwaysMapped)) ?? Data(), account: e.id, after: before)
                        let kept = Cached(mtime: mtime, size: size, identity: identity, progress: p)
                        let old = state.withLockUnchecked { s in s.epoch == started ? s.cache.updateValue(kept, forKey: key) : nil }
                        withExtendedLifetime((old, kept)) {}
                    }
                    out.append(contentsOf: p.replies.lazy.filter { $0.date >= since })
                    out.append(contentsOf: p.tail.lazy.filter { $0.date >= since })
                }
            }
        }
        return out
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let assistantTag = Data(#""type":"assistant""#.utf8)

    /// A session file's contents read on from where `before` stopped, or from the start when there's nothing before or
    /// `data` isn't the file read then (shorter, other first bytes, or no line break where its last whole line ended).
    /// One reply per API response: a response split over several entries shares message.id and usage.
    static func read(_ data: Data, account: String, after before: Progress?) -> Progress {
        var p = Progress()
        if let b = before, continues(data, offset: b.offset, head: b.head, last: b.last) {
            p = b
            p.tail = []
        } else {
            p.head = Data([UInt8](data.prefix(64)))        // a copy: a slice would keep the whole mapped file
        }
        var start = data.startIndex + p.offset
        // the last session id, so a line with none after a stop keeps it (a deliberate change: it began again from "" at each
        // read): a file's replies share one string, not 36 bytes each
        var session = p.replies.last?.session ?? ""
        while let end = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<end]
            start = data.index(after: end)
            // JSONSerialization autoreleases what it reads (the whole line, message text included), and the background
            // queue this runs on keeps those until its work is over: without a pool per line a scan held every line it
            // had read, and cl_audit grew by hundreds of MB.
            if let r = autoreleasepool(invoking: { reply(line, account: account, seen: &p.seen, session: &session) }) { p.replies.append(r) }
        }
        p.offset = start - data.startIndex
        p.last = sample(data, before: p.offset)
        if start < data.endIndex {                                           // the last line, not whole yet
            var seen = p.seen
            if let r = autoreleasepool(invoking: { reply(data[start...], account: account, seen: &seen, session: &session) }) { p.tail = [r] }
        }
        return p
    }

    /// The reply one line records, or nil (not an assistant reply, synthetic, or a part of a response already seen).
    private static func reply(_ line: Data, account: String, seen: inout Set<String>, session: inout String) -> Reply? {
        guard let p = parse(line, account: account, session: session), seen.insert(p.id).inserted else { return nil }
        session = p.reply.session                                      // taken after the duplicate check, as it always was
        return p.reply
    }

    /// The reply one line records with its response id, whether or not that response was seen before (the caller says: the
    /// history keeps the ids as strings, StatsFactsScanner as recent hashes), or nil (not an assistant reply, or synthetic).
    /// `session` is the session id the file had so far: the reply has the line's own, else that one. The caller takes the
    /// reply's as the file's now, once it has kept the reply.
    static func parse(_ line: Data, account: String, session: String) -> (id: String, reply: Reply)? {
        guard line.range(of: assistantTag) != nil,
              let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              j["type"] as? String == "assistant",
              let msg = j["message"] as? [String: Any],
              let usage = msg["usage"] as? [String: Any],
              let ts = j["timestamp"] as? String, let date = iso.date(from: ts) else { return nil }
        let model = msg["model"] as? String ?? ""
        if model.hasPrefix("<") { return nil }                         // synthetic entries
        let id = (msg["id"] as? String) ?? (j["requestId"] as? String) ?? (j["uuid"] as? String) ?? ts
        func n(_ k: String) -> Int { (usage[k] as? NSNumber)?.intValue ?? 0 }
        // cache writes: the 5-minute and 1-hour ones apart when the line has them, else all as 5-minute
        let writes = n("cache_creation_input_tokens"), split = usage["cache_creation"] as? [String: Any]
        func w(_ k: String) -> Int { (split?[k] as? NSNumber)?.intValue ?? 0 }
        let w1h = split == nil ? 0 : w("ephemeral_1h_input_tokens")
        let w5m = split == nil ? writes : w("ephemeral_5m_input_tokens")
        var session = session
        if let s = j["sessionId"] as? String, s != session { session = s }
        let r = Reply(account: account, date: date, model: modelName(model),
                      project: projectName(j["cwd"] as? String),
                      surface: surfaceName(j["entrypoint"] as? String),
                      tokens: n("input_tokens") + writes + n("output_tokens"),
                      modelID: model, input: n("input_tokens"), output: n("output_tokens"),
                      cacheWrite5m: w5m, cacheWrite1h: w1h, cacheRead: n("cache_read_input_tokens"),
                      fast: (usage["speed"] as? String) == "fast",
                      usOnly: (usage["inference_geo"] as? String) == "us",
                      session: session)
        return (id, r)
    }

    /// "claude-opus-5-5" → "Opus 5.5".
    static func modelName(_ id: String) -> String {
        var parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
        guard !parts.isEmpty else { return "Other" }
        let family = parts.removeFirst().capitalized
        let version = parts.filter { $0.allSatisfy(\.isNumber) && $0.count <= 2 }.joined(separator: ".")
        return version.isEmpty ? family : "\(family) \(version)"
    }

    /// The project folder's name; worktrees count as their repository.
    static func projectName(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "Other" }
        let parts = cwd.split(separator: "/").map(String.init)
        var name = parts.last ?? "Other"
        if let i = parts.firstIndex(of: "worktrees"), i + 1 < parts.count { name = parts[i + 1] }
        if let r = name.range(of: "--") { name = String(name[..<r.lowerBound]) }
        return name == NSUserName() ? "~ (home)" : name
    }

    static func surfaceName(_ entry: String?) -> String {
        switch entry {
        case "claude-desktop": return "Desktop Code tab"
        case "claude-vscode": return "VS Code"
        case "cli": return "Terminal"
        case let e? where e.hasPrefix("sdk"): return "SDK apps (T3…)"
        default: return "Other"
        }
    }
}
