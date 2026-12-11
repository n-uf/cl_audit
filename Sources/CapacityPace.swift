// Capacity, the pace: how much of the week you use across all accounts, in the unit (percent of the compared plan's week),
// worked out from the limit history (LimitHistory: the weekly percent readings each profile keeps). It is the last 7 days'
// use, never invented: an account whose history is too short or too old is not counted, and with none counted there is no
// pace (nil), which the screens say as such.
//
// How an account's use is read off its readings: each rise of its weekly percent between two readings of the same week is
// use; a new week starts at 0, so its first reading counts in full; a fall inside one week (a wobble) counts nothing. The use
// over the span the readings cover, scaled to 7 days, is the account's pace.

import Foundation

extension Capacity {
    /// How far back the pace looks.
    static let paceWindow: TimeInterval = 7 * 86400
    /// The least time the readings must cover for an account to count (shorter is no pace, not a small one).
    static let paceMinSpan: TimeInterval = 3 * 86400
    /// An account whose newest reading is older than this isn't counted: its numbers say nothing of what is used now.
    static let paceStale: TimeInterval = 24 * 3600

    /// What is used across the counted accounts.
    struct Pace: Equatable {
        /// Percent of the compared plan's week used in a week, and in a day.
        var perWeek: Double
        var perDay: Double { perWeek / 7 }
        /// Each account's own (key: percent a day): the shares the model spreads what's expected to be used by.
        var byAccount: [String: Double]
        /// How many accounts the pace is made of, of how many are counted in the totals (the others have too little history).
        var accounts: Int
        var of: Int
        /// The longest time the readings cover.
        var span: TimeInterval
    }

    /// The use in a list of readings over the last 7 days: points of the account's own week used, and the time the readings
    /// cover. nil: under two readings, they cover less than `paceMinSpan`, or the newest is older than `paceStale`.
    static func weekUse(_ list: [LimitSnapshot], now: Date) -> (points: Double, span: TimeInterval)? {
        let from = now.addingTimeInterval(-paceWindow), until = now.addingTimeInterval(LimitHistory.futureSkew)
        let pts = list.filter { $0.at >= from && $0.at <= until && ($0.week?.isFinite ?? false) }.sorted { $0.at < $1.at }
        guard pts.count >= 2, let first = pts.first, let last = pts.last, now.timeIntervalSince(last.at) <= paceStale else { return nil }
        let span = last.at.timeIntervalSince(first.at)
        guard span >= paceMinSpan else { return nil }
        var used = 0.0
        for (a, b) in zip(pts, pts.dropFirst()) {
            guard let wa = a.week, let wb = b.week else { continue }
            if let ra = a.weekResets, let rb = b.weekResets, abs(ra.timeIntervalSince(rb)) < LimitHistory.sameResetWithin {
                used += max(0, wb - wa)                     // the same week: what it rose
            } else if let ra = a.weekResets, b.at >= ra.addingTimeInterval(-LimitHistory.sameResetWithin) {
                used += max(0, wb)                          // a new week, from 0
            }                                               // else: not the same account or week: no judgement
        }
        return (used, span)
    }

    /// The pace over the counted accounts, or nil when none has enough history.
    static func pace(_ lines: [Line], now: Date) -> Pace? {
        let counted = lines.filter { $0.counted && $0.size != nil }
        var perDay: [String: Double] = [:]
        var span: TimeInterval = 0
        for l in counted {
            guard let size = l.size, let use = weekUse(l.history, now: now) else { continue }
            perDay[l.key] = use.points * size / (use.span / 86400)
            span = max(span, use.span)
        }
        guard !perDay.isEmpty else { return nil }
        return Pace(perWeek: perDay.values.reduce(0, +) * 7, byAccount: perDay, accounts: perDay.count, of: counted.count, span: span)
    }
}
