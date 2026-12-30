// LimitHistory: "what used my limit", the data and logic (no screens; they are Modules/audit_ui's, after the operator's pick).
//
//  1. Snapshots: on every good, confirmed reading one small record per profile (time, 5-hour %, week %, their reset times, and
//     a short hash of the account the numbers belong to), kept in usage-n-uf/limit-history/<id>.json, owner-only. Only the
//     current week and the one before stay. No address, token or message text is ever written.
//  2. The join: a window's percent change next to the replies in it (Reply.swift, read from the session files by StatsScanner.swift) as
//     "likely drivers". The percent is Anthropic's and the tokens are Claude Code's own files, so they never match
//     exactly: the result ranks by token share and says so (`LimitDrivers.caveat`), it never claims an exact split.
//  3. Pace: whether the rate of the last hour or two reaches 100% before the reset (a straight line through the snapshots).
//  4. Spike: the week rising `spikePoints` or more within an hour, once per spike (UsageReader.noteLimitHistory sends it).

import Foundation
import os
import ProfileCore

/// The two limits a snapshot keeps.
enum LimitKind: String, CaseIterable {
    case fiveHour, week
    var title: String { self == .fiveHour ? "5-hour" : "Weekly" }
}

/// One good reading of a profile's two limits.
struct LimitSnapshot: Codable, Equatable {
    var at: Date
    var five: Double?
    var fiveResets: Date?
    var week: Double?
    var weekResets: Date?
    /// Account.sha8 of the account id the numbers belong to (not an address, not the id): another account's numbers in the
    /// same profile (a switch) are never taken for a rise.
    var who: String?

    enum CodingKeys: String, CodingKey { case at = "t", five = "f", fiveResets = "fr", week = "w", weekResets = "wr", who = "o" }

    func percent(_ k: LimitKind) -> Double? { k == .fiveHour ? five : week }
    func resets(_ k: LimitKind) -> Date? { k == .fiveHour ? fiveResets : weekResets }
}

/// The week rose fast: from `fromPercent` at `from` to `toPercent` now.
struct LimitSpike: Equatable {
    var from: Date
    var to: Date
    var burst: Date                 // when the run of rises it ends began: the spike's identity (one alert per run)
    var fromPercent: Double
    var toPercent: Double
    var resets: Date?
    var rise: Double { toPercent - fromPercent }
}

/// A run of readings where a limit went up, nothing quiet for longer than `LimitHistory.burstGap` in between.
struct LimitBurst: Equatable {
    var limit: LimitKind
    var from: Date
    var to: Date
    var fromPercent: Double
    var toPercent: Double
    var rise: Double { toPercent - fromPercent }
}

/// One project, model or session among a window's likely drivers.
struct LimitDriver: Equatable {
    var name: String
    var detail: String? = nil       // a session's project
    var tokens: Int
    var replies: Int
    var share: Double               // 0…1 of the window's tokens
}

/// A window's percent change and the replies in it. The numbers are estimates side by side, not an attribution.
struct LimitDrivers: Equatable {
    var limit: LimitKind
    var from: Date
    var to: Date
    var fromPercent: Double?
    var toPercent: Double?
    var replies: Int
    var tokens: Int
    var projects: [LimitDriver]     // by token share, largest first
    var models: [LimitDriver]
    var sessions: [LimitDriver]     // empty while the replies carry no session id
    /// nil: the replies carry no session id (Reply has none yet), not "no sessions".
    var sessionCount: Int?

    /// The percent points the limit rose in the window (nil: not read at both ends).
    var change: Double? { fromPercent.flatMap { f in toPercent.map { $0 - f } } }

    /// Always shown with the result: the percent and the tokens come from different places.
    static let caveat = "Likely drivers, ranked by tokens. The percent comes from Anthropic and the tokens from Claude Code's session files, so they won't match exactly."

    /// "project atlas · Opus 5.5 · 3 sessions": the biggest of each. nil when no replies fell in the window.
    var summary: String? {
        guard let p = projects.first else { return nil }
        var parts = ["project \(p.name)"]
        if let m = models.first { parts.append(m.name) }
        if let n = sessionCount { parts.append(n == 1 ? "1 session" : "\(n) sessions") }
        return parts.joined(separator: " · ")
    }
}

/// Whether the rate of the last hour or two reaches 100% before the reset.
struct LimitPace: Equatable {
    var limit: LimitKind
    var percentNow: Double
    var perHour: Double             // points an hour, the slope of the line through the readings used
    var points: Int                 // how many readings the line went through
    var span: TimeInterval          // the time they cover
    var projectedAtReset: Double    // at this rate, not capped (130 means "30 points over")
    var resets: Date
    /// When it reaches 100% at this rate; nil when it doesn't before the reset (or isn't rising).
    var reachesAt: Date?
    var reaches: Bool { reachesAt != nil }

    /// How it was worked out, for the screen to say: "+6.0 points/h over the last 1h 20m (7 readings)".
    var explain: String {
        let mins = Int((span / 60).rounded())
        let over = mins >= 60 ? "\(mins / 60)h" + (mins % 60 > 0 ? " \(mins % 60)m" : "") : "\(mins) min"
        return String(format: "%+.1f points/h over the last ", perHour) + over + " (\(points) readings)"
    }
}

enum LimitHistory {
    // MARK: the rules, named

    /// A week that rose this many points within `spikeWindow` is a spike.
    static let spikePoints = 15.0
    static let spikeWindow: TimeInterval = 3600
    /// Pace: the readings the rate comes from and the least time they must cover (the week: 24 hours, 3 of them at least;
    /// the 5-hour: its window so far, 15 minutes at least), at least `paceMinPoints` of them, and none if the newest is
    /// older than `paceStale`.
    static func paceBasis(_ k: LimitKind) -> (window: TimeInterval, minSpan: TimeInterval) {
        if k == .week { return (24.0 * 3600.0, 3.0 * 3600.0) }
        return (5.0 * 3600.0, 15.0 * 60.0)
    }
    static let paceMinPoints = 3
    static let paceStale: TimeInterval = 30 * 60
    /// Rises with less than this between them are one burst.
    static let burstGap: TimeInterval = 20 * 60
    /// Two reset times this close are one reset (Anthropic's wobbles by a fraction of a second; windows are hours apart).
    static let sameResetWithin: TimeInterval = 600
    /// A safety cap on one profile's file (a read a minute for two weeks is about 20 000; a plateau is one record).
    static let maxRecords = 25_000

    // MARK: where it is kept

    /// usage-n-uf/limit-history, in the agent's own folder.
    static var defaultFolder: URL { AppPlaces.folder.appendingPathComponent("limit-history") }

    /// A profile's file name: its id when that is a plain name, else a hash (an id is never a path).
    private static func fileName(_ id: String) -> String {
        let safe = !id.isEmpty && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return (safe ? id : Account.sha8(id)) + ".json"
    }

    private static func coder() -> (JSONEncoder, JSONDecoder) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return (e, d)
    }

    /// A file larger than this is not ours (25 000 records are about 3 MB).
    static let maxFileBytes = 8 * 1024 * 1024
    /// A record this much after now is a wrong clock's, not history.
    static let futureSkew: TimeInterval = 5 * 60

    // The agent's reader keeps each profile's list in memory (read once, then added to) and has it written on one serial
    // utility queue: a reading costs no file work on the main thread, and only the newest list per profile is written.
    private struct Held {
        var cache: [String: [LimitSnapshot]] = [:]
        var pending: [String: [LimitSnapshot]] = [:]
    }
    // (a list replaced or removed in either is let go of once the lock is free)
    private static let held = OSAllocatedUnfairLock(initialState: Held())
    private static let writer = DispatchQueue(label: "local.usage-n-uf.limit-history", qos: .utility)
    private static func key(_ id: String, _ folder: URL) -> String { folder.path + "|" + id }

    /// A profile's snapshots, oldest first: what the agent holds in memory, else the file (none when there is none, it is
    /// larger than `maxFileBytes`, a link or not ours; a record dated after `now` + 5 minutes is dropped).
    static func load(_ id: String, in folder: URL = defaultFolder, now: Date = Date()) -> [LimitSnapshot] {
        let k = key(id, folder)
        let hit = held.withLock { $0.cache[k] }
        return hit ?? readFile(id, in: folder, now: now)
    }

    /// The file itself, whatever the memory holds (`load` is what the screens call).
    static func readFile(_ id: String, in folder: URL = defaultFolder, now: Date = Date()) -> [LimitSnapshot] {
        guard let data = SafeFiles.readPlain(folder.appendingPathComponent(fileName(id)).path, max: maxFileBytes),
              let list = try? coder().1.decode([LimitSnapshot].self, from: data) else { return [] }
        let last = now.addingTimeInterval(futureSkew)
        return list.filter { $0.at <= last }.sorted { $0.at < $1.at }
    }

    /// Waits for the writes asked for so far (the checks, a quitting process, a SIGTERM).
    static func flush() { writer.sync {} }

    /// Has the profile's file read into memory on the writer queue, once (the reader asks as it starts, so its first reading
    /// finds the history there and does no file work itself).
    static func preload(_ id: String, in folder: URL = defaultFolder) {
        writer.async { _ = ensureLoaded(id, in: folder, now: Date()) }
    }

    /// The profile's list in memory: at once when it is there; else read on the writer queue (waited for), and kept.
    private static func loaded(_ id: String, in folder: URL, now: Date) -> [LimitSnapshot] {
        let k = key(id, folder)
        let hit = held.withLock { $0.cache[k] }
        return hit ?? writer.sync { ensureLoaded(id, in: folder, now: now) }
    }

    /// On the writer queue only.
    private static func ensureLoaded(_ id: String, in folder: URL, now: Date) -> [LimitSnapshot] {
        let k = key(id, folder)
        if let hit = held.withLock({ $0.cache[k] }) { return hit }
        let read = readFile(id, in: folder, now: now)
        return held.withLock { h in
            if let raced = h.cache[k] { return raced }
            h.cache[k] = read
            return read
        }
    }

    /// Has `list` written (on the writer queue, whole, never over a newer one asked for meanwhile).
    private static func schedule(_ list: [LimitSnapshot], id: String, folder: URL) {
        let k = key(id, folder)
        let old = held.withLock { $0.pending.updateValue(list, forKey: k) }
        withExtendedLifetime(old) {}
        writer.async {
            let l = held.withLock { $0.pending.removeValue(forKey: k) }
            if let l { writeFile(l, id: id, folder: folder) }
        }
    }

    /// Owner-only, made the repo's careful way: the folder 0700 (an existing one set to it; a link or another owner's is
    /// refused), the new file made create-only at 0600 under a private name and put over the old one by a rename.
    private static func writeFile(_ list: [LimitSnapshot], id: String, folder: URL) {
        // the folder opened first (never through a link), then checked and set on the descriptor, so what is checked is what is written to
        var dir = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if dir < 0, errno == ENOENT {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            dir = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        }
        guard dir >= 0 else { return }
        defer { Darwin.close(dir) }
        var st = stat()
        guard fstat(dir, &st) == 0, st.st_uid == getuid() else { return }
        if st.st_mode & 0o777 != 0o700, fchmod(dir, 0o700) != 0 { return }
        guard let data = try? coder().0.encode(list) else { return }
        let name = fileName(id), next = name + ".next"
        unlinkat(dir, next, 0)
        unlinkat(dir, name + ".tmp", 0)
        guard CreateOnly.write(data, as: next, in: dir, temp: name + ".tmp", mode: 0o600, sync: false) == .created else { return }
        if renameat(dir, next, dir, name) != 0 { unlinkat(dir, next, 0) }
    }

    /// A removed profile's history goes with it (memory and file).
    static func forget(_ id: String, in folder: URL = defaultFolder) {
        let k = key(id, folder)
        let old = held.withLock { h in (h.cache.removeValue(forKey: k), h.pending.removeValue(forKey: k)) }
        withExtendedLifetime(old) {}
        writer.sync { _ = unlink(folder.appendingPathComponent(fileName(id)).path) }
    }

    // MARK: 1. snapshots

    /// The reading as a snapshot (the limits as they are now: none past its reset).
    static func snapshot(_ u: Usage, owner: String?, now: Date) -> LimitSnapshot {
        let c = u.current(now: now)
        // (a number that isn't finite is none: the file's encoder would refuse the whole list)
        func ok(_ p: Double?) -> Double? { p.flatMap { $0.isFinite ? $0 : nil } }
        func at(_ d: Date?) -> Date? { d.flatMap { $0.timeIntervalSince1970.isFinite ? $0 : nil } }
        return LimitSnapshot(at: min(u.fetchedAt, now), five: ok(c.fiveHour), fiveResets: at(c.fiveHourResets),
                             week: ok(c.weekly), weekResets: at(c.weeklyResets), who: owner.flatMap { $0.isEmpty ? nil : Account.sha8($0) })
    }

    /// `s` added to `list` (oldest first), pure. A reading with the same numbers as the last two replaces the last one's
    /// time instead of being a third (a quiet hour is two records, its first and last), and what is older than the previous
    /// week goes: the cut is two weeks before the newest week reset (two weeks before `s` while that is unknown).
    static func adding(_ s: LimitSnapshot, to list: [LimitSnapshot]) -> [LimitSnapshot] {
        var out = list
        func same(_ a: LimitSnapshot, _ b: LimitSnapshot) -> Bool {
            a.five == b.five && a.week == b.week && a.who == b.who
                && sameReset(a.fiveResets, b.fiveResets) && sameReset(a.weekResets, b.weekResets)
        }
        if out.count >= 2, same(out[out.count - 1], s), same(out[out.count - 2], s), s.at >= out[out.count - 1].at {
            out[out.count - 1].at = s.at
        } else {
            out.append(s)
            out.sort { $0.at < $1.at }
        }
        let cut = (s.weekResets ?? s.at.addingTimeInterval(7 * 86400)).addingTimeInterval(-14 * 86400)
        out.removeAll { $0.at < cut }
        if out.count > maxRecords { out.removeFirst(out.count - maxRecords) }
        return out
    }

    /// Keeps a good reading (in memory now, in the file a moment later, off the calling thread) and says whether it makes a
    /// spike not yet told: `lastSpike` is the `burst` of the last one told (one alert per spike). Call only for numbers
    /// that may act (fresh, confirmed): the first reading of a profile has nothing before it, so it is never a spike. A
    /// reading older than the newest one kept (a clock set back, a late reading) is left out.
    /// `owner`: the id of the account the numbers belong to, else their address (only its hash is kept); none at all: the
    /// reading is kept but never makes a spike.
    @discardableResult
    static func record(_ u: Usage, profile id: String, owner: String?, lastSpike: Date?, now: Date = Date(),
                       in folder: URL = defaultFolder) -> LimitSpike? {
        guard let list = keep(snapshot(u, owner: owner, now: now), profile: id, now: now, in: folder) else { return nil }
        return spike(list, lastSpike: lastSpike, now: now)
    }

    /// `s` kept for `id` (in memory now, in the file a moment later): the list with it, or nil when it has no number or is older
    /// than the newest kept. No spike is looked for: a Codex or Antigravity profile's alerts are its own (ToolAlertEvaluator).
    @discardableResult
    static func keep(_ s: LimitSnapshot, profile id: String, now: Date = Date(), in folder: URL = defaultFolder) -> [LimitSnapshot]? {
        let before = loaded(id, in: folder, now: now)            // (what the file holds is read once, and kept, before any early return)
        guard s.five != nil || s.week != nil else { return nil }
        if let newest = before.last, s.at < newest.at { return nil }
        let list = adding(s, to: before)
        let k = key(id, folder)
        let old = held.withLock { $0.cache.updateValue(list, forKey: k) }
        withExtendedLifetime(old) {}
        schedule(list, id: id, folder: folder)
        return list
    }

    /// Replaces a profile's history (the checks; the reader only ever adds).
    static func save(_ list: [LimitSnapshot], for id: String, in folder: URL = defaultFolder) {
        let k = key(id, folder)
        let old = held.withLock { $0.cache.updateValue(list, forKey: k) }
        withExtendedLifetime(old) {}
        schedule(list, id: id, folder: folder)
    }

    private static func sameReset(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x.timeIntervalSince(y)) < sameResetWithin
        default: return false
        }
    }

    /// The readings of the newest one's account and of the same reset window of `k` (older readings of another week or
    /// account are another count).
    static func sameWindow(_ list: [LimitSnapshot], _ k: LimitKind) -> [LimitSnapshot] {
        guard let last = list.last else { return [] }
        return list.filter { $0.who == last.who && sameReset($0.resets(k), last.resets(k)) && $0.percent(k) != nil }
    }

    // MARK: 4. spike

    /// The newest reading ends a run of rises (`bursts`) in which the week rose `spikePoints` or more within the last
    /// `spikeWindow`, counted from its lowest reading in that hour. One alert per spike: `lastSpike` is the `burst` (start)
    /// of the last one told, and the same run, however far it goes on rising, is not told again; the next spike is a new run,
    /// after the week was quiet for `burstGap`. nil when the account is unknown (`who` nil): readings of two unknown
    /// accounts can't be told apart.
    static func spike(_ list: [LimitSnapshot], lastSpike: Date?, now: Date) -> LimitSpike? {
        let win = sameWindow(list, .week)
        guard let cur = win.last, cur.who != nil, let curPct = cur.week,
              let run = bursts(win, limit: .week, minRise: 0).last, run.to == cur.at else { return nil }
        // (a mark in the future is a clock set back: it is not kept, so it never silences the spikes to come)
        if let told = lastSpike, told <= now, run.from <= told.addingTimeInterval(1) { return nil }
        let since = max(now.addingTimeInterval(-spikeWindow), run.from)
        let before = win.dropLast().filter { $0.at >= since && $0.at <= cur.at }
        guard let low = before.min(by: { $0.week! < $1.week! }), let lowPct = low.week, curPct - lowPct >= spikePoints else { return nil }
        return LimitSpike(from: low.at, to: cur.at, burst: run.from, fromPercent: lowPct, toPercent: curPct, resets: cur.weekResets)
    }

    // MARK: 2. the join

    /// The percent change `from`…`to` for a limit, from the snapshots: the last reading at or before `from` (the first one
    /// inside the window when none is) to the last at or before `to`. A reset in between starts the count at 0 at the reset.
    /// nil when there are no readings.
    static func change(_ list: [LimitSnapshot], limit k: LimitKind, from: Date, to: Date)
        -> (from: Date, fromPercent: Double, toPercent: Double)? {
        let upto = list.filter { $0.at <= to && $0.percent(k) != nil }
        let win = upto.filter { $0.who == upto.last?.who }
        guard let end = win.last, let endPct = end.percent(k) else { return nil }
        let start = win.last(where: { $0.at <= from }) ?? win.first(where: { $0.at >= from })
        guard let start, let startPct = start.percent(k) else { return nil }
        // a reset between the two readings: the new window began at the old one's reset time, at 0
        if let a = start.resets(k), let b = end.resets(k), !sameReset(a, b) { return (max(from, a), 0, endPct) }
        return (max(from, start.at), startPct, endPct)
    }

    /// Where the replies come from: StatsScanner. A check's seam (the session files are real files).
    static var repliesSource: (AccountEntry, Date) -> [Reply] {
        get { repliesHeld.withLockUnchecked { $0 } }
        set {
            let old = repliesHeld.withLockUnchecked { held -> (AccountEntry, Date) -> [Reply] in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let repliesHeld = OSAllocatedUnfairLock<(AccountEntry, Date) -> [Reply]>(uncheckedState: {
        historyOn() ? StatsScanner.replies(for: [$0], since: $1) : []
    })

    /// A reply's session: its id, or nil when the line gave none (no session figures from replies that don't know theirs).
    static func sessionID(_ r: Reply) -> String? { r.session.isEmpty ? nil : r.session }

    /// The likely drivers of a window: its percent change, and the replies in it ranked by token share. `replies` are the
    /// profile's own (any range: only those after `from`, up to `to`, count). `session` names a reply's session when the
    /// reply knows it (nil: no session figures); by default the reply's own session id (`sessionID`).
    static func drivers(limit k: LimitKind, from: Date, to: Date, snapshots: [LimitSnapshot], replies: [Reply],
                        account: String? = nil, session: (Reply) -> String? = LimitHistory.sessionID) -> LimitDrivers {
        let c = change(snapshots, limit: k, from: from, to: to)
        let start = c?.from ?? from
        // (`account`: the profile whose numbers these are; replies of another profile, in a list that holds several, are no driver)
        let inside = replies.filter { $0.date > start && $0.date <= to && (account == nil || $0.account == account) }
        let total = max(inside.reduce(0) { $0 + $1.tokens }, 1)
        func rank(_ key: (Reply) -> String?, detail: ((Reply) -> String?)? = nil) -> [LimitDriver] {
            var by: [String: LimitDriver] = [:]
            for r in inside {
                guard let n = key(r) else { continue }
                var d = by[n] ?? LimitDriver(name: n, detail: detail?(r), tokens: 0, replies: 0, share: 0)
                d.tokens += r.tokens; d.replies += 1
                by[n] = d
            }
            return by.values.map { var d = $0; d.share = Double(d.tokens) / Double(total); return d }
                .sorted { ($0.tokens, $1.name) > ($1.tokens, $0.name) }
        }
        let sessions = rank(session, detail: { $0.project })
        let known = inside.contains { session($0) != nil }
        return LimitDrivers(limit: k, from: start, to: to, fromPercent: c?.fromPercent, toPercent: c?.toPercent,
                            replies: inside.count, tokens: inside.reduce(0) { $0 + $1.tokens },
                            projects: rank { $0.project }, models: rank { $0.model }, sessions: sessions,
                            sessionCount: known ? sessions.count : nil)
    }

    /// The same, reading the profile's session files (off the main thread; nothing while Usage history is off).
    static func drivers(for entry: AccountEntry, limit k: LimitKind, from: Date, to: Date,
                        session: (Reply) -> String? = LimitHistory.sessionID, in folder: URL = defaultFolder) -> LimitDrivers {
        drivers(limit: k, from: from, to: to, snapshots: load(entry.id, in: folder),
                replies: repliesSource(entry, from), account: entry.id, session: session)
    }

    /// A spike's drivers, as the alert's body says them: "Likely: project atlas · Opus 5.5 · 3 sessions". Without replies
    /// (Usage history off, or none in the window) it says where the week is now instead.
    static func alertBody(_ spike: LimitSpike, entry: AccountEntry, session: (Reply) -> String? = LimitHistory.sessionID,
                          in folder: URL = defaultFolder) -> String {
        let d = drivers(for: entry, limit: .week, from: spike.from, to: spike.to, session: session, in: folder)
        if let s = d.summary { return "Likely: \(s)" }
        let at = "Now at \(Int(spike.toPercent.rounded()))%"
        return spike.resets.map { "\(at) · resets \(TimeWords.when($0))" } ?? at
    }

    /// "Claude Work's week rose 15 points in the last hour": the points the week rose, counted from its lowest reading in
    /// that hour (percentage points, not a percent of the week).
    static func alertTitle(_ spike: LimitSpike, name: String) -> String {
        "Claude \(name)'s week rose \(Int(spike.rise.rounded())) points in the last hour"
    }

    // MARK: bursts: where a limit went up

    /// The runs of rises in a limit's readings, oldest first (the newest account's and, within each reset window, the
    /// rises only: a drop or a reset ends a run). The screens list them, each opens its `drivers`.
    static func bursts(_ list: [LimitSnapshot], limit k: LimitKind, minRise: Double = 1) -> [LimitBurst] {
        var out: [LimitBurst] = []
        var burstResets: Date? = nil            // the reset window the last burst is in
        let usable = list.filter { $0.percent(k) != nil }
        for (a, b) in zip(usable, usable.dropFirst()) {
            guard let pa = a.percent(k), let pb = b.percent(k), pb > pa, a.who == b.who, sameReset(a.resets(k), b.resets(k)) else { continue }
            if var last = out.last, a.at.timeIntervalSince(last.to) <= burstGap, sameReset(burstResets, a.resets(k)) {
                last.to = b.at; last.toPercent = pb
                out[out.count - 1] = last
            } else {
                out.append(LimitBurst(limit: k, from: a.at, to: b.at, fromPercent: pa, toPercent: pb))
                burstResets = a.resets(k)
            }
        }
        return out.filter { $0.rise >= minRise }
    }

    // MARK: 3. pace

    /// A straight line through the newest reset window's readings, out to the reset: the week's over the last 24 hours (nights
    /// included, so a working day isn't taken for the whole week), the 5-hour's over its window so far (the sketch's rule).
    /// nil: too little data (under `paceMinPoints` readings or the basis's minimum span: the first hours after a reset have
    /// no rate), no reset time, the newest reading is old (`paceStale`), or the limit is full already. Not rising:
    /// `reachesAt` nil and the slope as is.
    static func pace(_ list: [LimitSnapshot], limit k: LimitKind, now: Date = Date()) -> LimitPace? {
        let win = sameWindow(list, k)
        guard let last = win.last, let nowPct = last.percent(k), let resets = last.resets(k),
              resets > now, now.timeIntervalSince(last.at) <= paceStale, nowPct < 100 else { return nil }
        for (w, minSpan) in [paceBasis(k)] {
            let pts = win.filter { $0.at >= last.at.addingTimeInterval(-w) }
            guard pts.count >= paceMinPoints, let first = pts.first, last.at.timeIntervalSince(first.at) >= minSpan else { continue }
            // least squares: percent against hours since the first reading
            let xs = pts.map { $0.at.timeIntervalSince(first.at) / 3600 }, ys = pts.map { $0.percent(k)! }
            let n = Double(pts.count), mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
            let sxx = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
            guard sxx > 0 else { continue }
            let slope = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / sxx
            let hoursLeft = resets.timeIntervalSince(now) / 3600
            let atReset = nowPct + max(slope, 0) * hoursLeft
            var reaches: Date? = nil
            if slope > 0.01, atReset >= 100 {
                reaches = now.addingTimeInterval((100 - nowPct) / slope * 3600)
            }
            return LimitPace(limit: k, percentNow: nowPct, perHour: slope, points: pts.count,
                             span: last.at.timeIntervalSince(first.at), projectedAtReset: atReset, resets: resets, reachesAt: reaches)
        }
        return nil
    }

    // MARK: what the card draws

    /// A week jump is shown while it ended within this long, and only from this many points up (the sketch's "steps of 5%
    /// and more"); a smaller one is folded away.
    static let jumpFresh: TimeInterval = 6 * 3600
    static let jumpMinRise = 5.0

    /// The newest run of rises of the week, ending within `jumpFresh`, of at least `jumpMinRise` points.
    static func latestJump(_ list: [LimitSnapshot], now: Date) -> LimitBurst? {
        guard let run = bursts(sameWindow(list, .week), limit: .week, minRise: jumpMinRise).last,
              now.timeIntervalSince(run.to) <= jumpFresh else { return nil }
        return run
    }

    /// The paces of the two limits as the card draws them.
    static func paceMarks(_ list: [LimitSnapshot], now: Date) -> (five: PaceMark?, week: PaceMark?) {
        // (a number that isn't finite never reaches the record: its encoder would refuse the whole file)
        func mark(_ k: LimitKind) -> PaceMark? {
            pace(list, limit: k, now: now).flatMap {
                $0.projectedAtReset.isFinite ? PaceMark(projected: $0.projectedAtReset, reaches: $0.reachesAt, resets: $0.resets) : nil
            }
        }
        return (mark(.fiveHour), mark(.week))
    }

    /// Whether Usage history is on (Settings ▸ General ▸ Privacy). The setting is the cl_audit app's: the agent is another
    /// process with its own preferences, so it reads the app's domain. Off: no session file is opened for any jump.
    static var historyOn: () -> Bool {
        get { historyOnHeld.withLockUnchecked { $0 } }
        set {
            let old = historyOnHeld.withLockUnchecked { held -> () -> Bool in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let historyOnHeld = OSAllocatedUnfairLock<() -> Bool>(uncheckedState: {
        if ProcessRole.isAgent { return UserDefaults(suiteName: Installer.managerID)?.object(forKey: HistoryPrefs.historyKey) as? Bool ?? true }
        return StatsScanner.enabled
    })
}

extension JumpMark {
    /// A run's jump as the record keeps it: the run's own times and percents, and its likely drivers (the top three projects
    /// and models by token share). `historyOff`: there are none to name. nil when a number isn't finite.
    init?(_ d: LimitDrivers, run: LimitBurst, historyOff: Bool = false) {
        guard run.fromPercent.isFinite, run.toPercent.isFinite, d.projects.allSatisfy({ $0.share.isFinite }), d.models.allSatisfy({ $0.share.isFinite }) else { return nil }
        self.init(from: run.from, to: run.to, fromPercent: run.fromPercent, toPercent: run.toPercent,
                  projects: d.projects.prefix(3).map { JumpShare(name: $0.name, share: $0.share) },
                  models: d.models.prefix(3).map { JumpShare(name: $0.name, share: $0.share) },
                  sessions: d.sessionCount, replies: d.replies, tokens: d.tokens, historyOff: historyOff ? true : nil)
    }
}

/// One reader's marks for the card (the paces and the newest jump), kept between readings: the paces are worked out on each
/// good reading, the jump (which reads the session files) only when the run of rises changed or ten minutes passed, off the
/// main thread. (What it keeps is decided and set on the main thread alone.)
final class LimitMarker: Sendable {
    private struct Fields {
        var marks: LimitMarks?
        var jumpKey: String?
        var jumpAt = Date.distantPast
        var generation = 0
    }
    private let fields = LockedFields(Fields())
    private(set) var marks: LimitMarks? { get { fields.marks } set { fields.marks = newValue } }
    private var jumpKey: String? { get { fields.jumpKey } set { fields.jumpKey = newValue } }
    private var jumpAt: Date { get { fields.jumpAt } set { fields.jumpAt = newValue } }
    private var generation: Int { get { fields.generation } set { fields.generation = newValue } }

    /// `changed` is called on the main thread once a new jump is in `marks`.
    @preconcurrency
    func update(entry: AccountEntry, now: Date, changed: @escaping @MainActor @Sendable () -> Void) {
        let list = LimitHistory.load(entry.id, now: now)
        let p = LimitHistory.paceMarks(list, now: now)
        var m = LimitMarks(at: now, five: p.five, week: p.week, jump: marks?.jump)
        guard let run = LimitHistory.latestJump(list, now: now) else { m.jump = nil; marks = m; jumpKey = nil; return }
        // (the run goes on: its end and percents follow it at once, its drivers are the last scan's)
        let key = "\(run.from.timeIntervalSince1970)"
        if jumpKey == key, var j = m.jump { j.to = run.to; j.toPercent = run.toPercent; m.jump = j } else { m.jump = nil }
        marks = m
        // one scan per run, and again every ten minutes while it is the newest (replies keep coming)
        guard key != jumpKey || now.timeIntervalSince(jumpAt) >= 600 else { return }
        jumpKey = key; jumpAt = now; generation += 1
        let gen = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let on = LimitHistory.historyOn()
            // only the files touched since the run began are read, and the agent lets the scanner's memory go afterwards (it keeps
            // every reply it read: nothing else in the agent scans, so nothing is lost; the app's own scanner is another process)
            let d = LimitHistory.drivers(limit: .week, from: run.from, to: run.to, snapshots: list,
                                         replies: on ? LimitHistory.repliesSource(entry, run.from) : [], account: entry.id)
            if on && ProcessRole.isAgent { StatsScanner.forget() }
            DispatchQueue.main.async {
                guard let self, gen == self.generation, var cur = self.marks else { return }
                cur.jump = JumpMark(d, run: run, historyOff: !on)
                self.marks = cur
                changed()
            }
        }
    }
}
