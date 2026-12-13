// Capacity, the timeline: what changes in what's left over the next days (7 by default), at your pace.
//
// Every counted account is projected on its own, and the line is the sum of the accounts:
// - the pace (CapacityPace, in the unit: percent of the compared plan's week a day) is what you use. Each account takes the
//   part of it that its own recent use says; an account with no recent use takes none. When an account runs out, what it was
//   taking goes to the accounts that still have capacity, in proportion to their own recent use (and, when none of them has
//   any, to their size left), so the whole pace is used as long as any account has something left. An account that comes back
//   at a reset takes its part again;
// - a known weekly reset (and the following weekly ones inside the window) brings back what the account has used by then:
//   its use so far plus the use projected until the reset, never more than a full week of it. A full account, one that has
//   used nothing, brings back what it takes on from the spill, which is 0 when nothing reaches it, and is listed either way;
// - a cancelled plan's end: the account leaves the totals, taking what it has left then;
// - renewals (payments), with their price: no effect on what's left.
//
// The line (`future`) falls with the pace, jumps up at the resets, steps down at an end, and stays between 0 and what there
// is when every account is full (`ceiling`, which steps down at an end too). Its points are the corners: a jump or a step is
// two points at one time, so a polyline through them is the picture. `past` is the last 2 days as they were, from the
// accounts' readings. With no pace the line is flat between events and `cover` says unknown.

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
        /// The effect on what's left: a reset's coming back, an end's leaving (negative), a renewal's 0.
        var change: Double
        /// A reset of an account that was full now (nothing used this week).
        var isFull: Bool
        /// A renewal's price, where told.
        var price: Double?
    }

    /// Whether what's left covers your pace.
    enum Cover: Equatable {
        case covered
        /// What's left reaches 0 at your pace, from this time (the first time it does in the window).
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
        /// Whether every counted account had readings for the whole of `past` (a missing one is held at its value now, a
        /// late starter at its first reading).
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

    /// One counted account while the line is worked out.
    private struct Acct {
        var line: Line
        var cap: Double
        var left: Double
        var rate: Double                    // its own recent use, units a day
        var nextReset: Date?
        var end: Date?
        var gone = false
    }

    static func timeline(_ lines: [Line], pace: Pace?, now: Date, days: Int = 7, calendar: Calendar = .current) -> Timeline {
        let to = now.addingTimeInterval(Double(max(days, 1)) * 86400)
        let perDay = pace?.perDay ?? 0
        // what counts as nothing left: a billionth of a day's draw (never less than 1e-9), so a balance the draw eats in
        // under a tenth of a millisecond is already 0 and the projection cannot stall on it
        let eps = 1e-9 * max(1, perDay)
        var accts: [Acct] = lines.filter { $0.counted && $0.size != nil && $0.weekUsed != nil }.map { l in
            Acct(line: l, cap: l.capacity ?? 0, left: l.left ?? 0, rate: max(0, pace?.byAccount[l.key] ?? 0), nextReset: l.weekResets,
                 end: l.payment.kind == .ends || l.payment.kind == .notBilled ? l.payment.date : nil)
        }

        // renewals of every account, and the end of one that isn't counted (no effect on what's left)
        var events: [Event] = []
        for l in lines {
            if !l.counted, l.excluded != .byYou, l.payment.kind == .ends || l.payment.kind == .notBilled, let e = l.payment.date, e > now, e <= to {
                events.append(Event(at: e, kind: .end, account: l.key, label: l.label, change: 0, isFull: l.isFull, price: l.payment.price))
            }
            if l.payment.kind == .renews, let anchor = l.payment.anchor {
                for d in occurrences(of: anchor, in: now...to, calendar: l.payment.calendar(local: calendar), includeAnchor: !l.payment.estimated) {
                    events.append(Event(at: d, kind: .renewal, account: l.key, label: l.label, change: 0, isFull: false, price: l.payment.price))
                }
            }
        }

        // the accounts, side by side over time
        var t = now
        var ceiling = accts.reduce(0) { $0 + $1.cap }
        func total() -> Double { accts.filter { !$0.gone }.reduce(0) { $0 + $1.left } }
        var future = [Point(at: now, value: total())], ceilingPts = [Point(at: now, value: ceiling)]
        var runsOut: Date? = (total() <= eps && perDay > 0 && !accts.isEmpty) ? now : nil
        var steps = 0
        while t < to, steps < 20_000 {
            steps += 1
            // what each active account takes of the pace now
            var take = [Double](repeating: 0, count: accts.count)
            let active = accts.indices.filter { !accts[$0].gone && accts[$0].left > eps }
            if perDay > 0, !active.isEmpty {
                let rates = active.reduce(0) { $0 + accts[$1].rate }
                let sizes = active.reduce(0) { $0 + accts[$1].left }
                for i in active { take[i] = perDay * (rates > 0 ? accts[i].rate / rates : accts[i].left / sizes) }
            }
            // the next moment something changes: a reset, an end, an account running out, the end of the window
            var next = to
            for i in accts.indices where !accts[i].gone {
                if let r = accts[i].nextReset { next = min(next, r) }
                if let e = accts[i].end { next = min(next, e) }
                if take[i] > 0 { next = min(next, t.addingTimeInterval(accts[i].left / take[i] * 86400)) }
            }
            next = max(next, t)
            let dt = next.timeIntervalSince(t) / 86400
            for i in accts.indices where !accts[i].gone {
                // an account that runs out by `next` is at 0 exactly (the subtraction would leave a residue, and when the draw
                // empties it within the time's resolution `next` is no later than now and nothing would move on)
                if take[i] > 0, t.addingTimeInterval(accts[i].left / take[i] * 86400) <= next { accts[i].left = 0 }
                else { accts[i].left = max(0, accts[i].left - take[i] * dt) }
                if accts[i].left < eps { accts[i].left = 0 }
            }
            t = next
            let before = total()
            if runsOut == nil, perDay > 0, before <= eps, !accts.allSatisfy(\.gone) { runsOut = t }
            future.append(Point(at: t, value: before))
            // what happens now: ends first (the account is gone), then resets
            var changed = false
            for i in accts.indices where !accts[i].gone {
                if let e = accts[i].end, e <= t {
                    let l = accts[i].line
                    events.append(Event(at: e, kind: .end, account: l.key, label: l.label, change: -accts[i].left, isFull: l.isFull, price: l.payment.price))
                    ceilingPts.append(Point(at: e, value: ceiling))
                    ceiling = max(0, ceiling - accts[i].cap)
                    ceilingPts.append(Point(at: e, value: ceiling))
                    accts[i].gone = true; changed = true
                } else if let r = accts[i].nextReset, r <= t {
                    let l = accts[i].line
                    events.append(Event(at: r, kind: .reset, account: l.key, label: l.label, change: max(0, accts[i].cap - accts[i].left), isFull: l.isFull, price: nil))
                    accts[i].left = accts[i].cap
                    let following = r.addingTimeInterval(weekLength)
                    accts[i].nextReset = accts[i].end.map { following < $0 } ?? true ? following : nil
                    changed = true
                }
            }
            if changed { future.append(Point(at: t, value: total())) }
        }
        ceilingPts.append(Point(at: to, value: ceiling))
        future = simplified(future)

        func rank(_ k: Event.Kind) -> Int { k == .reset ? 0 : k == .end ? 1 : 2 }
        events.sort {
            $0.at != $1.at ? $0.at < $1.at : rank($0.kind) != rank($1.kind) ? rank($0.kind) < rank($1.kind)
                : $0.label != $1.label ? $0.label < $1.label : $0.account < $1.account
        }
        let back = events.first { $0.kind == .reset && $0.change > 0 }
        let cover: Cover = perDay <= 0 ? .unknown : runsOut.map { .short(from: $0) } ?? .covered

        let (past, complete) = pastSeries(lines, now: now, leftNow: future.first?.value ?? 0)
        return Timeline(from: now, to: to, events: events, past: past, pastComplete: complete, future: future, ceiling: ceilingPts,
                        cover: cover, runsOutAt: runsOut, nextBack: back)
    }

    /// The points with the ones that lie on the straight line between their neighbours (and repeats) taken out: the corners
    /// of the polyline, a jump staying two points at one time.
    private static func simplified(_ pts: [Point]) -> [Point] {
        var out: [Point] = []
        for p in pts {
            if let l = out.last, l == p { continue }
            out.append(p)
            while out.count >= 3 {
                let a = out[out.count - 3], b = out[out.count - 2], c = out[out.count - 1]
                let t1 = b.at.timeIntervalSince(a.at), t2 = c.at.timeIntervalSince(b.at)
                guard t1 > 0, t2 > 0 else { break }
                let s1 = (b.value - a.value) / t1, s2 = (c.value - b.value) / t2
                guard abs(s1 - s2) <= 1e-9 * max(1, abs(s1), abs(s2)) else { break }
                out.remove(at: out.count - 2)
            }
        }
        return out
    }

    /// The last 2 days as they were, every `pastStep`, from the counted accounts' weekly readings: an account's value at a time
    /// is its newest reading by then, and before its first reading it is held at that reading (an account that has readings
    /// only from later: one that was only just added, say). An account with no readings at all is held at what it has now.
    /// `complete` says nothing was held. Starts when the oldest account's readings do, at the latest 2 days back; ends at now
    /// with `leftNow`. Empty: no account has readings, or they start less than an hour ago.
    static func pastSeries(_ lines: [Line], now: Date, leftNow: Double) -> (points: [Point], complete: Bool) {
        struct Series { var size: Double; var readings: [(at: Date, week: Double)] }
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
            if r.isEmpty { missing += l.left ?? 0; missingCount += 1 } else { series.append(Series(size: size, readings: r)) }
        }
        guard !series.isEmpty else { return ([], false) }
        let start = max(now.addingTimeInterval(-pastSpan), series.map { $0.readings[0].at }.min() ?? now)
        guard now.timeIntervalSince(start) >= 3600 else { return ([], false) }
        let late = series.contains { $0.readings[0].at > start }
        var out: [Point] = []
        var at = start
        while at < now {
            var v = missing
            for s in series { v += s.size * (100 - (s.readings.last(where: { $0.at <= at }) ?? s.readings[0]).week) }
            out.append(Point(at: at, value: v))
            at = at.addingTimeInterval(pastStep)
        }
        out.append(Point(at: now, value: leftNow))
        return (out, missingCount == 0 && !late)
    }
}
