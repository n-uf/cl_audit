// LimitHistory: "what used my limit", the data and logic (no screens; they are Modules/audit_ui's, after the operator's pick).
//
//  1. Snapshots: on every good, confirmed reading one small record per profile (time, 5-hour %, week %, their reset times, and
//     a short hash of the account the numbers belong to), kept in usage-n-uf/limit-history/<id>.json, owner-only. Only the
//     current week and the one before stay. No address, token or message text is ever written.
//  2. The join: a window's percent change next to the replies in it (Stats.swift's Reply, from the session files) as
//     "likely drivers". The percent is Anthropic's and the tokens are Claude Code's own files, so they never match
//     exactly: the result ranks by token share and says so (`LimitDrivers.caveat`), it never claims an exact split.
//  3. Pace: whether the rate of the last hour or two reaches 100% before the reset (a straight line through the snapshots).
//  4. Spike: the week rising `spikePoints` or more within an hour, once per spike (UsageReader.noteLimitHistory sends it).

import Foundation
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
    /// Pace: the last hour of readings, then the last two when the hour has too few; at least this many readings over at
    /// least this long, and none if the newest is older than `paceStale`.
    static let paceWindows: [TimeInterval] = [3600, 7200]
    static let paceMinPoints = 3
    static let paceMinSpan: TimeInterval = 15 * 60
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

    private static func url(_ id: String, in folder: URL) -> URL {
        // (a profile id is a plain name; anything else is hashed, never a path)
        let safe = !id.isEmpty && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return folder.appendingPathComponent((safe ? id : Account.sha8(id)) + ".json")
    }

    private static func coder() -> (JSONEncoder, JSONDecoder) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return (e, d)
    }

    /// A profile's snapshots, oldest first (none when there's no file or it isn't ours).
    static func load(_ id: String, in folder: URL = defaultFolder) -> [LimitSnapshot] {
        guard let data = try? Data(contentsOf: url(id, in: folder)),
              let list = try? coder().1.decode([LimitSnapshot].self, from: data) else { return [] }
        return list.sorted { $0.at < $1.at }
    }

    /// Owner-only: the folder 0700, the file 0600, written whole (a half-written file is never read).
    static func save(_ list: [LimitSnapshot], for id: String, in folder: URL = defaultFolder) {
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])) != nil,
              let data = try? coder().0.encode(list) else { return }
        let u = url(id, in: folder)
        guard (try? data.write(to: u, options: .atomic)) != nil else { return }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }

    /// A removed profile's history goes with it.
    static func forget(_ id: String, in folder: URL = defaultFolder) {
        try? FileManager.default.removeItem(at: url(id, in: folder))
    }

    // MARK: 1. snapshots

    /// The reading as a snapshot (the limits as they are now: none past its reset).
    static func snapshot(_ u: Usage, owner: String?, now: Date) -> LimitSnapshot {
        let c = u.current(now: now)
        return LimitSnapshot(at: min(u.fetchedAt, now), five: c.fiveHour, fiveResets: c.fiveHourResets,
                             week: c.weekly, weekResets: c.weeklyResets, who: owner.flatMap { $0.isEmpty ? nil : Account.sha8($0) })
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

    /// Keeps a good reading and says whether it is a spike not yet told: `lastSpike` is when the last one was (a spike's
    /// readings before that don't count again). Call only for numbers that may act (fresh, confirmed): the first reading
    /// of a profile has nothing before it, so it is never a spike.
    @discardableResult
    static func record(_ u: Usage, profile id: String, owner: String?, lastSpike: Date?, now: Date = Date(),
                       in folder: URL = defaultFolder) -> LimitSpike? {
        let s = snapshot(u, owner: owner, now: now)
        guard s.five != nil || s.week != nil else { return nil }
        let list = adding(s, to: load(id, in: folder))
        save(list, for: id, in: folder)
        return spike(list, lastSpike: lastSpike, now: now)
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
    private static func sameWindow(_ list: [LimitSnapshot], _ k: LimitKind) -> [LimitSnapshot] {
        guard let last = list.last else { return [] }
        return list.filter { $0.who == last.who && sameReset($0.resets(k), last.resets(k)) && $0.percent(k) != nil }
    }

    // MARK: 4. spike

    /// The week rose `spikePoints` or more within the last `spikeWindow`, counted from its lowest reading in that hour, and
    /// not before `lastSpike` (one alert per spike: the next one is a further rise from where the last one was told).
    static func spike(_ list: [LimitSnapshot], lastSpike: Date?, now: Date) -> LimitSpike? {
        let win = sameWindow(list, .week)
        guard let cur = win.last, let curPct = cur.week else { return nil }
        let since = max(now.addingTimeInterval(-spikeWindow), lastSpike ?? .distantPast)
        let before = win.dropLast().filter { $0.at >= since && $0.at <= cur.at }
        guard let low = before.min(by: { $0.week! < $1.week! }), let lowPct = low.week, curPct - lowPct >= spikePoints else { return nil }
        return LimitSpike(from: low.at, to: cur.at, fromPercent: lowPct, toPercent: curPct, resets: cur.weekResets)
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

    /// Where the replies come from: Stats.swift's scanner. A check's seam (the session files are real files).
    nonisolated(unsafe) static var repliesSource: (AccountEntry, Date) -> [Reply] = { StatsScanner.replies(for: [$0], since: $1) }

    /// The likely drivers of a window: its percent change, and the replies in it ranked by token share. `replies` are the
    /// profile's own (any range: only those after `from`, up to `to`, count). `session` names a reply's session when the
    /// reply knows it (nil: no session figures); the app passes `{ $0.session }` once Reply has one.
    static func drivers(limit k: LimitKind, from: Date, to: Date, snapshots: [LimitSnapshot], replies: [Reply],
                        session: (Reply) -> String? = { _ in nil }) -> LimitDrivers {
        let c = change(snapshots, limit: k, from: from, to: to)
        let start = c?.from ?? from
        let inside = replies.filter { $0.date > start && $0.date <= to }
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
                        session: (Reply) -> String? = { _ in nil }, in folder: URL = defaultFolder) -> LimitDrivers {
        drivers(limit: k, from: from, to: to, snapshots: load(entry.id, in: folder),
                replies: repliesSource(entry, from), session: session)
    }

    /// A spike's drivers, as the alert's body says them: "Likely: project atlas · Opus 5.5 · 3 sessions". Without replies
    /// (Usage history off, or none in the window) it says where the week is now instead.
    static func alertBody(_ spike: LimitSpike, entry: AccountEntry, session: (Reply) -> String? = { _ in nil },
                          in folder: URL = defaultFolder) -> String {
        let d = drivers(for: entry, limit: .week, from: spike.from, to: spike.to, session: session, in: folder)
        if let s = d.summary { return "Likely: \(s)" }
        let at = "Now at \(Int(spike.toPercent.rounded()))%"
        return spike.resets.map { "\(at) · resets \(TimeWords.when($0))" } ?? at
    }

    /// "Claude Work's week rose 15% in the last hour": the points the week rose, counted from its lowest reading in that hour.
    static func alertTitle(_ spike: LimitSpike, name: String) -> String {
        "Claude \(name)'s week rose \(Int(spike.rise.rounded()))% in the last hour"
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

    /// A straight line through the newest reset window's readings of the last hour (the last two when the hour has too few),
    /// out to the reset. nil: too little data (under `paceMinPoints` readings or `paceMinSpan` of time), no reset time, the
    /// newest reading is old (`paceStale`), or the limit is full already. Not rising: `reachesAt` nil and the slope as is.
    static func pace(_ list: [LimitSnapshot], limit k: LimitKind, now: Date = Date()) -> LimitPace? {
        let win = sameWindow(list, k)
        guard let last = win.last, let nowPct = last.percent(k), let resets = last.resets(k),
              resets > now, now.timeIntervalSince(last.at) <= paceStale, nowPct < 100 else { return nil }
        for w in paceWindows {
            let pts = win.filter { $0.at >= last.at.addingTimeInterval(-w) }
            guard pts.count >= paceMinPoints, let first = pts.first, last.at.timeIntervalSince(first.at) >= paceMinSpan else { continue }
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
}
