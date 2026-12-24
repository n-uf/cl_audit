// LimitJumpWords: the week's newest jump (the record's JumpMark) in the words the card's line and its drivers use.
// No view here: the line and the drivers are audit_ui's (LimitJump.swift); this only says the record in sentences.

import audit_ui
import Foundation

enum LimitJumpWords {
    /// The time in the person's own format ("14:20", or "2:20 PM"), with the weekday ("Thu 14:20") when it isn't `now`'s day.
    static func clock(_ d: Date, now: Date) -> String { LimitWords.clock(d, now: now) }

    static func points(_ j: JumpMark) -> Int { max(Int(j.points.rounded()), 1) }

    /// "+15 points since 13:10 · atlas · 3 sessions · Opus 5.5" (the biggest project and model; "no session on this Mac" when
    /// none ran; nothing about who, while Usage history was off), and the drivers it opens.
    static func info(_ j: JumpMark, now: Date = Date()) -> LimitJumpInfo {
        let off = j.historyOff == true
        let n = points(j)
        var parts = ["+\(n) points since \(clock(j.from, now: now))"]
        if off {
            // (no drivers to name: it was not looked at)
        } else if let p = j.projects.first {
            parts.append(p.name)
            if let s = j.sessions { parts.append(s == 1 ? "1 session" : "\(s) sessions") }
            if let m = j.models.first { parts.append(m.name) }
        } else {
            parts.append("no session on this Mac")
        }
        let sessions = j.sessions.map { $0 == 1 ? "1 session ran in that time" : "\($0) sessions ran in that time" }
        // the end: its time alone on the start's day, else with its weekday
        let end = clock(j.to, now: j.from)
        return LimitJumpInfo(
            headline: parts.joined(separator: " · "),
            title: "The week rose \(n) points",
            when: "\(clock(j.from, now: now)) – \(end)",
            change: "\(Int(j.fromPercent.rounded()))% → \(Int(j.toPercent.rounded()))%",
            projects: off ? [] : j.projects.map { .init(name: $0.name, share: $0.share) },
            models: off ? [] : j.models.map { .init(name: $0.name, share: $0.share) },
            sessions: off || j.projects.isEmpty ? nil : sessions,
            historyOff: off,
            caveat: LimitDrivers.caveat)
    }

    /// A jump as a row of the history's Limit card: when, the points, what ran here in that time, the tokens, and its drivers.
    /// nil when a number isn't finite.
    static func row(_ d: LimitDrivers, run: LimitBurst, now: Date = Date()) -> LimitStepRow? {
        guard let mark = JumpMark(d, run: run) else { return nil }
        let i = info(mark, now: now)
        let ran = mark.projects.isEmpty ? "No session on this Mac" : i.headline.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
        return LimitStepRow(id: String(Int(run.from.timeIntervalSince1970)), when: i.when, points: "+\(points(mark))", summary: ran,
                            tokens: mark.tokens > 0 ? "≈ " + StatsFormat.tokens(mark.tokens) : "", info: i)
    }

    /// The words under a limit's bar for its pace (audit_ui's LimitWords.pace, which the panels say).
    static func pace(_ m: PaceMark, now: Date = Date()) -> (words: String, over: Bool) { LimitWords.pace(LimitForecast(m), now: now) }
}

extension LimitForecast {
    /// The record's pace as the panels draw it.
    init(_ m: PaceMark) { self.init(projected: m.projected, reaches: m.reaches, resets: m.resets, over: m.over) }
}

extension PaceMark {
    /// Whether it may be drawn for a limit now (LimitForecast.holds, the one rule).
    func holds(percent: Double?, resets now: Date?, at date: Date = Date()) -> Bool { LimitForecast(self).holds(percent: percent, resets: now, at: date) }
}
