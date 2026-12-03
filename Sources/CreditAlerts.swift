// The usage-credits alerts past starting and running out (UsageReader.noteCredits sends them, at the profile's alerts
// switch): the spending cap's 50, 80 and 100%, each once a month as the spend crosses it; and the spend going up while
// neither plan limit is full (Claude is meant to spend credits only past a full limit), once per episode. The rules are
// here, pure, for the checks; the reader keeps the marks and sends.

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

    /// What one reading does to the cap's alerts. `kept`: the mark kept so far ("2026-12 50": the month and the highest
    /// level seen). The first reading of a month (no mark, or another month's) only notes where the spend is, so a level
    /// already past then is never alerted. A spend that went down (Anthropic's new month) arms the levels above it again.
    /// Crossing one level or more at once: one alert, for the highest. Without a cap or an amount nothing changes.
    static func capStep(_ c: Credits, kept: String?, now: Date) -> (mark: String?, alert: Int?) {
        guard let l = level(c) else { return (kept, nil) }
        let m = month(now), mark = "\(m) \(l)"
        let parts = kept?.split(separator: " ") ?? []
        guard parts.count == 2, parts[0] == m, let was = Int(parts[1]) else { return (mark, nil) }
        return (mark, l > was ? l : nil)
    }

    /// "Claude Work has spent $82.00 of $164.00 in usage credits (50%)"; at the cap, "Claude Work reached its usage-credits
    /// cap ($164.00)".
    static func capTitle(_ name: String, _ c: Credits, level: Int) -> String {
        let cap = c.money(c.cap ?? 0)
        if level >= 100 { return "Claude \(name) reached its usage-credits cap (\(cap))" }
        let pct = Int((share(c) ?? Double(level)).rounded(.down))
        return "Claude \(name) has spent \(c.money(c.used ?? 0)) of \(cap) in usage credits (\(pct)%)"
    }

    static func capBody(_ c: Credits, level: Int) -> String {
        if level >= 100 { return "Past a full limit, Claude stops until the cap is raised or the limit resets" }
        return "\(c.money(max(0, (c.cap ?? 0) - (c.used ?? 0)))) left before the cap this month"
    }

    /// The last reading that gave the amount spent: when, and how much.
    struct Spend: Equatable { var at: Date; var used: Double }

    /// The spend went up since `last` while neither the 5-hour nor the week is full (at least one of them known): what went
    /// up, and since when. nil otherwise (credits off or run out, no rise, a limit full, or no limit known).
    static func spendingWithRoom(_ u: Usage, last: Spend?) -> (amount: Double, since: Date)? {
        guard let c = u.credits, c.enabled, !c.out, let used = c.used, let last, used > last.used + 0.001 else { return nil }
        guard u.fiveHour != nil || u.weekly != nil, !AtLimit.isFull(u.fiveHour), !AtLimit.isFull(u.weekly) else { return nil }
        return (used - last.used, last.at)
    }

    static func roomTitle(_ name: String) -> String { "Claude \(name) is spending usage credits while its plan has room" }

    /// "5-hour at 42%, week at 61% · $3.10 spent since 14:02".
    static func roomBody(_ u: Usage, _ c: Credits, amount: Double, since: Date, now: Date = Date()) -> String {
        let limits = [u.fiveHour.map { "5-hour at \(Int($0.rounded()))%" }, u.weekly.map { "week at \(Int($0.rounded()))%" }]
            .compactMap { $0 }.joined(separator: ", ")
        return "\(limits) · \(c.money(amount)) spent since \(TimeWords.when(since, now: now))"
    }
}
