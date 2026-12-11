// Capacity, the timeline: what changes in what's left over the next days (7 by default), at your pace.
//
// Events, each with its time and its effect on what's left (the unit is percent of the compared plan's week):
// - every known weekly reset of a counted account (and its following weekly ones inside the window), with what comes back:
//   what the account has used by then, which is what it has used so far plus what is expected to be used before it. The
//   expected use is the pace (CapacityPace) spread over the accounts that are being used, in proportion to each one's own
//   recent use; an account that is full (nothing used this week) is not being used, so its reset brings back 0 and is listed
//   as such. A reset never brings back more than a full week of the account;
// - a cancelled plan's end: the account leaves the totals, taking what it has left then;
// - renewals (payments), with their price: no effect on what's left.
//
// The line (`future`) is what's left over time: it falls with the pace (use is spread over every account, so it counts
// against what's left, whoever's it is), jumps up at the resets that bring capacity back, steps down at an end, never below 0
// or above what's there when every account is full (`ceiling`, which steps down at an end too). Its points are the corners:
// a jump or a step is two points at one time, so a polyline through them is the picture. `past` is the last 2 days as they
// were, from the accounts' readings. With no pace the line is flat between events and `cover` says unknown.

import Foundation

extension Capacity {
    struct Point: Equatable {
        var at: Date
        var value: Double
    }

    struct Event: Equatable {
        enum Kind: Equatable { case reset, end, renewal }
        var at: Date
        var kind: Kind
        /// The account (`Line.key`) and its label.
        var account: String
        var label: String
        /// The effect on what's left: a reset's coming back (0 for a full account), an end's leaving (negative), a renewal's 0.
        var change: Double
        /// A reset of an account that is full: nothing comes back.
        var isFull: Bool
        /// A renewal's price, where told.
        var price: Double?
    }

    /// Whether what's left covers your pace until capacity comes back.
    enum Cover: Equatable {
        case covered
        /// What's left reaches 0 from this time, before the next reset that brings capacity back (or with none in the window).
        case short(from: Date)
        /// No pace: can't say.
        case unknown
    }

    struct Timeline: Equatable {
        var from: Date
        var to: Date
        /// Resets, ends and renewals in `(from, to]`, by time.
        var events: [Event]
        /// The last 2 days as they were, ending at now with what's left now; empty when the history is too short.
        var past: [Point]
        /// Whether every counted account had readings for `past` (a missing one is held at its value now).
        var pastComplete: Bool
        /// What's left at your pace, from now to `to`.
        var future: [Point]
        /// What there'd be when every counted account is full, from now to `to`.
        var ceiling: [Point]
        var cover: Cover
        /// When what's left first reaches 0 at your pace, anywhere in the window.
        var runsOutAt: Date?
        /// The first reset in the window that brings capacity back.
        var nextBack: Event?
    }

    static let weekLength: TimeInterval = 7 * 86400
    static let pastSpan: TimeInterval = 2 * 86400
    static let pastStep: TimeInterval = 30 * 60

    /// One counted account as the line is worked out: what it has, its reset and its end, and the share of what's expected
    /// to be used that falls on it.
    private struct Sim {
        var key: String
        var cap: Double
        var left0: Double
        var full: Bool
        var reset: Date?
        var share: Double                   // units a day

        /// What it has left just before `t`: its resets before `t` have come, and the use since the last one.
        func leftBefore(_ t: Date, now: Date) -> Double {
            if let r1 = reset, t > r1 {
                let last = r1.addingTimeInterval((t.timeIntervalSince(r1) / weekLength).rounded(.up) * weekLength - weekLength)
                return min(cap, max(0, cap - share * t.timeIntervalSince(last) / 86400))
            }
            return min(cap, max(0, left0 - share * max(0, t.timeIntervalSince(now)) / 86400))
        }
    }

    static func timeline(_ lines: [Line], pace: Pace?, now: Date, days: Int = 7, calendar: Calendar = .current) -> Timeline {
        let to = now.addingTimeInterval(Double(max(days, 1)) * 86400)
        let counted = lines.filter { $0.counted && $0.size != nil && $0.weekUsed != nil }
        let perDay = pace?.perDay ?? 0

        // who is being used: the counted accounts that aren't full and have recent use, in proportion to it
        let weights = counted.map { l -> Double in l.isFull ? 0 : max(0, pace?.byAccount[l.key] ?? 0) }
        let weightSum = weights.reduce(0, +)
        var sims: [String: Sim] = [:]
        for (l, w) in zip(counted, weights) {
            sims[l.key] = Sim(key: l.key, cap: l.capacity ?? 0, left0: l.left ?? 0, full: l.isFull, reset: l.weekResets,
                              share: weightSum > 0 ? perDay * w / weightSum : 0)
        }

        // the events
        var events: [Event] = []
        for l in counted {
            guard let s = sims[l.key] else { continue }
            let end = l.payment.kind == .ends ? l.payment.date : nil
            if let r1 = s.reset {
                var r = r1
                while r <= to {
                    if let end, r >= end { break }
                    if r > now {
                        let back = s.full ? 0 : max(0, s.cap - s.leftBefore(r, now: now))
                        events.append(Event(at: r, kind: .reset, account: l.key, label: l.label, change: back, isFull: s.full, price: nil))
                    }
                    r = r.addingTimeInterval(weekLength)
                }
            }
        }
        for l in lines {
            if l.payment.kind == .ends, let e = l.payment.date, e > now, e <= to {
                let leaves = sims[l.key].map { -$0.leftBefore(e, now: now) } ?? 0
                events.append(Event(at: e, kind: .end, account: l.key, label: l.label, change: leaves, isFull: l.isFull, price: l.payment.price))
            }
            if l.payment.kind == .renews, let anchor = l.payment.anchor {
                for d in occurrences(of: anchor, in: now...to, calendar: calendar, includeAnchor: !l.payment.estimated) {
                    events.append(Event(at: d, kind: .renewal, account: l.key, label: l.label, change: 0, isFull: false, price: l.payment.price))
                }
            }
        }
        func rank(_ k: Event.Kind) -> Int { k == .reset ? 0 : k == .end ? 1 : 2 }
        events.sort { $0.at != $1.at ? $0.at < $1.at : rank($0.kind) != rank($1.kind) ? rank($0.kind) < rank($1.kind) : $0.label < $1.label }

        // the line: what's left, falling with the pace, jumping at resets, stepping down at ends
        let tot = totals(lines)
        var left = tot.left, ceiling = tot.ceiling, t = now
        var future = [Point(at: now, value: left)], ceilingPts = [Point(at: now, value: ceiling)]
        var runsOut: Date? = (left <= 0 && perDay > 0 && !counted.isEmpty) ? now : nil
        func put(_ at: Date) {
            if let last = future.last, last.at == at, last.value == left { return }
            future.append(Point(at: at, value: left))
        }
        func advance(to τ: Date) {
            let dt = τ.timeIntervalSince(t) / 86400
            if perDay > 0, left > 0, left - perDay * dt <= 0 {
                let hit = t.addingTimeInterval(left / perDay * 86400)
                if runsOut == nil { runsOut = hit }
                left = 0
                put(hit)
            } else {
                left = max(0, left - perDay * dt)
            }
            put(τ)
            t = τ
        }
        for e in events where e.kind == .reset ? e.change != 0 : (e.kind == .end && sims[e.account] != nil) {
            advance(to: e.at)
            if e.kind == .reset {
                left = min(left + e.change, ceiling)
            } else {
                let cap = sims[e.account]?.cap ?? 0
                ceilingPts.append(Point(at: e.at, value: ceiling))
                ceiling = max(0, ceiling - cap)
                ceilingPts.append(Point(at: e.at, value: ceiling))
                left = min(max(0, left + e.change), ceiling)
            }
            put(e.at)
        }
        advance(to: to)
        ceilingPts.append(Point(at: to, value: ceiling))

        let back = events.first { $0.kind == .reset && $0.change > 0 }
        let cover: Cover
        if perDay <= 0 { cover = .unknown }
        else if let z = runsOut, back.map({ z < $0.at }) ?? true { cover = .short(from: z) }
        else { cover = .covered }

        let (past, complete) = pastSeries(lines, now: now, leftNow: tot.left)
        return Timeline(from: now, to: to, events: events, past: past, pastComplete: complete, future: future, ceiling: ceilingPts,
                        cover: cover, runsOutAt: runsOut, nextBack: back)
    }

    /// The last 2 days as they were, every `pastStep`, from the counted accounts' weekly readings: an account's value at a time
    /// is its newest reading by then. It starts when every account that has readings has one; an account with none is held at
    /// what it has now (and `complete` says so). Ends at now with `leftNow`. Empty: no account has readings, or they start
    /// less than an hour ago.
    static func pastSeries(_ lines: [Line], now: Date, leftNow: Double) -> (points: [Point], complete: Bool) {
        struct Series { var size: Double; var readings: [(at: Date, week: Double)]; var now: Double }
        let counted = lines.filter { $0.counted && $0.size != nil && $0.weekUsed != nil }
        let until = now.addingTimeInterval(LimitHistory.futureSkew)
        var series: [Series] = []
        var missing = 0.0, missingCount = 0
        for l in counted {
            guard let size = l.size else { continue }
            let r = l.history.compactMap { s -> (at: Date, week: Double)? in
                guard s.at <= until, let w = s.week, w.isFinite else { return nil }
                return (s.at, min(max(w, 0), 100))
            }.sorted { $0.at < $1.at }
            if r.isEmpty { missing += l.left ?? 0; missingCount += 1 } else { series.append(Series(size: size, readings: r, now: l.left ?? 0)) }
        }
        guard !series.isEmpty else { return ([], false) }
        let start = max(now.addingTimeInterval(-pastSpan), series.map { $0.readings[0].at }.max() ?? now)
        guard now.timeIntervalSince(start) >= 3600 else { return ([], false) }
        var out: [Point] = []
        var at = start
        while at < now {
            var v = missing
            for s in series { if let r = s.readings.last(where: { $0.at <= at }) { v += s.size * (100 - r.week) } }
            out.append(Point(at: at, value: v))
            at = at.addingTimeInterval(pastStep)
        }
        out.append(Point(at: now, value: leftNow))
        return (out, missingCount == 0)
    }
}
