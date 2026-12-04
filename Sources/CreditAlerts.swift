// The usage-credits alerts past starting and running out (UsageReader.noteCredits sends them, at the profile's alerts
// switch): the spending cap's 50, 80 and 100%, each once a month as the spend crosses it; and the spend going up while
// no plan limit is full (Claude is meant to spend credits only past a full limit), once per episode. The rules are here,
// pure, for the checks; the reader keeps the marks and sends.

import Foundation
import ProfileCore

enum CreditAlerts {
    /// The cap's levels, in percent of the cap.
    static let levels = [50, 80, 100]

    /// The month a spend counts in ("2026-12", UTC): each level alerts once a month.
    static func month(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// The share of the cap spent, in percent; nil without a cap or the amount spent.
    static func share(_ c: Credits) -> Double? {
        guard let used = c.used, let cap = c.cap, cap > 0 else { return nil }
        return used / cap * 100
    }

    /// The highest level the spend is at or past (0: under 50%).
    static func level(_ c: Credits) -> Int? {
        share(c).map { s in levels.last { s + 1e-9 >= Double($0) } ?? 0 }
    }

    /// What one reading does to the cap's alerts. `kept`: the mark kept so far ("2026-12 50 164.00 82.00": the month, the
    /// highest level alerted or seen, the cap and the amount at the last reading). Only notes where the spend is, never
    /// alerting: the first reading of a month (no mark, an older form, or another month's), so a level already past then is
    /// never alerted; and the reading where the cap changed. A spend that went down arms the levels above it again only when
    /// it looks like Anthropic's new month (near nothing, or under half the last amount); a smaller drop (a refund) keeps
    /// them alerted. Crossing one level or more at once: one alert, for the highest. Without a cap or an amount nothing
    /// changes.
    static func capStep(_ c: Credits, kept: String?, now: Date) -> (mark: String?, alert: Int?) {
        guard let l = level(c), let used = c.used, let cap = c.cap else { return (kept, nil) }
        let m = month(now)
        func mark(_ level: Int) -> String { "\(m) \(level) \(String(format: "%.2f", cap)) \(String(format: "%.2f", used))" }
        let p = kept?.split(separator: " ").map(String.init) ?? []
        guard p.count == 4, p[0] == m, let was = Int(p[1]), let keptCap = Double(p[2]), let keptUsed = Double(p[3]),
              abs(keptCap - cap) < 0.005 else { return (mark(l), nil) }
        if l > was { return (mark(l), l) }
        if l < was, used < 0.01 || used < keptUsed / 2 { return (mark(l), nil) }
        return (mark(was), nil)
    }

    /// "Claude Work has spent $82.00 of $164.00 in usage credits (50%)"; at the cap, "Claude Work reached its usage-credits
    /// cap ($164.00)".
    static func capTitle(_ name: String, _ c: Credits, level: Int) -> String {
        let cap = money(c, c.cap ?? 0)
        if level >= 100 { return "Claude \(name) reached its usage-credits cap (\(cap))" }
        let pct = Int((share(c) ?? Double(level)).rounded(.down))
        return "Claude \(name) has spent \(money(c, c.used ?? 0)) of \(cap) in usage credits (\(pct)%)"
    }

    static func capBody(_ c: Credits, level: Int) -> String {
        if level >= 100 { return "Past a full limit, Claude stops until the cap is raised or the limit resets" }
        return "\(money(c, max(0, (c.cap ?? 0) - (c.used ?? 0)))) left before the cap this month"
    }

    /// The plan has room: no limit is full, a model's own (Fable's week) included, and the 5-hour or the week is known.
    static func room(_ u: Usage) -> Bool {
        guard u.fiveHour != nil || u.weekly != nil else { return false }
        return !AtLimit.isFull(u.fiveHour) && !AtLimit.isFull(u.weekly) && !u.scoped.contains { AtLimit.isFull($0.percent) }
    }

    /// When the reading's limits reset (the two, and each model's own).
    static func resets(_ u: Usage) -> [Date] {
        ([u.fiveHourResets, u.weeklyResets] + u.scoped.map(\.resets)).compactMap { $0 }
    }

    /// One reading that gave the amount spent, for the next: when, how much, whether the plan had room then, and when its
    /// limits reset.
    struct Spend: Equatable { var at: Date; var used: Double; var room: Bool; var resets: [Date] }

    /// The spend going up while the plan has room, reading after reading (only readings that gave the credits). A rise
    /// counts only when both readings had room and no limit reset between them (a limit full before its reset is where
    /// credits are meant to go: the reading after a reset shows room and a higher spend all the same). Two such rises in a
    /// row: `.room`, with what went up since the reading before the first of them, and again at each further one; a
    /// reading with no rise: `.flat` (the episode is over).
    struct RoomWatch {
        enum Step: Equatable { case none, flat, room(amount: Double, since: Date) }
        private(set) var last: Spend?
        private var start: Spend?
        private var rises = 0

        mutating func look(_ u: Usage) -> Step {
            guard let c = u.credits, let used = c.used else { return .none }
            let now = Spend(at: u.fetchedAt, used: used, room: CreditAlerts.room(u), resets: CreditAlerts.resets(u))
            let prev = last
            last = now
            guard let prev else { return .none }
            if used <= prev.used + 0.001 { rises = 0; start = nil; return .flat }
            guard c.enabled, !c.out, now.room, prev.room, !prev.resets.contains(where: { $0 <= u.fetchedAt }) else {
                rises = 0; start = nil; return .none
            }
            if rises == 0 { start = prev }
            rises += 1
            guard rises >= 2, let s = start else { return .none }
            return .room(amount: used - s.used, since: s.at)
        }
    }

    static func roomTitle(_ name: String) -> String { "Claude \(name) is spending usage credits while its plan has room" }

    /// "5-hour at 42%, week at 61% · $3.10 spent since 14:02".
    static func roomBody(_ u: Usage, _ c: Credits, amount: Double, since: Date, now: Date = Date()) -> String {
        let limits = [u.fiveHour.map { "5-hour at \(Int($0.rounded()))%" }, u.weekly.map { "week at \(Int($0.rounded()))%" }]
            .compactMap { $0 }.joined(separator: ", ")
        return "\(limits) · \(money(c, amount)) spent since \(TimeWords.when(since, now: now))"
    }

    /// An amount in the credits' currency ("$82.00"); with no currency given, the number alone ("82.00").
    static func money(_ c: Credits, _ v: Double) -> String { c.currency == nil ? String(format: "%.2f", v) : c.money(v) }
}
