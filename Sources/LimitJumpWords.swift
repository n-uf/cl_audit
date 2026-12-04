// LimitJumpWords: the week's newest jump (the record's JumpMark) in the words the card's line and its drivers use.
// No view here: the line and the drivers are audit_ui's (LimitJump.swift); this only says the record in sentences.

import audit_ui
import Foundation

enum LimitJumpWords {
    /// "13:10" today, else "Thu 13:10".
    static func clock(_ d: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar; f.locale = locale; f.timeZone = calendar.timeZone
        f.dateFormat = calendar.isDate(d, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }

    static func points(_ j: JumpMark) -> Int { max(Int(j.points.rounded()), 0) }

    /// "+15 points since 13:10 · atlas · 3 sessions · Opus 5.5" (the biggest project and model; "no session on this Mac" when
    /// none ran), and the drivers it opens.
    static func info(_ j: JumpMark, now: Date = Date()) -> LimitJumpInfo {
        let n = points(j)
        var parts = ["+\(n) points since \(clock(j.from, now: now))"]
        if let p = j.projects.first {
            parts.append(p.name)
            if let s = j.sessions { parts.append(s == 1 ? "1 session" : "\(s) sessions") }
            if let m = j.models.first { parts.append(m.name) }
        } else {
            parts.append("no session on this Mac")
        }
        let sessions = j.sessions.map { $0 == 1 ? "1 session ran in that time" : "\($0) sessions ran in that time" }
        return LimitJumpInfo(
            headline: parts.joined(separator: " · "),
            title: "The week rose \(n) points",
            when: "\(clock(j.from, now: now)) – \(clock(j.to, now: j.from).replacingOccurrences(of: "^[A-Za-z]{3} ", with: "", options: .regularExpression))",
            change: "\(Int(j.fromPercent.rounded()))% → \(Int(j.toPercent.rounded()))%",
            projects: j.projects.map { .init(name: $0.name, share: $0.share) },
            models: j.models.map { .init(name: $0.name, share: $0.share) },
            sessions: j.projects.isEmpty ? nil : sessions,
            caveat: LimitDrivers.caveat)
    }

    /// The words under a limit's bar for its pace: "100% by Fri 06:20" when it fills before the reset, "≈61% at reset" when
    /// it won't (nil: no pace). `over` is whether it passes the end.
    static func pace(_ m: PaceMark, now: Date = Date()) -> (words: String, over: Bool) {
        if let r = m.reaches { return ("100% by \(clock(r, now: now))", true) }
        return ("≈\(Int(min(m.projected, 99.4).rounded()))% at reset", false)
    }
}
