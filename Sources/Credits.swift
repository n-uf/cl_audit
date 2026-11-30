// Credits: usage credits, which carry a profile on past its plan limits. Read from Anthropic's usage reply ("spend",
// or the older "extra_usage"). Shown only while they're being spent: credits are on and a plan limit is full, or the
// amount spent went up within the last hour. The agent alerts once when a profile starts spending them, and once when
// they run out.

import AppKit
import ProfileCore
import SwiftUI

// (Credits, the data and its rules, is ProfileCore's: Core/Limits.swift. cl_audit's words for it are here.)

extension Credits {
    /// "$4.20 spent", "$4.20 of $50.00 spent".
    var spentWords: String? {
        guard let used else { return nil }
        return cap.map { "\(money(used)) of \(money($0)) spent" } ?? "\(money(used)) spent"
    }

    /// "Using usage credits · $4.20 spent".
    var line: String { "Using usage credits" + (spentWords.map { " · \($0)" } ?? "") }

    /// The Credits bar, the third under the 5-hour and the week: shown while credits are on (or have run out), never while
    /// they're off. With a cap and the amount spent, "$6.40 of $10" and the bar filled to the share spent, amber from 80% of
    /// the cap, crimson once it is reached (or passed) or the credits ran out; a cap without the amount spent, "Cap $10" and
    /// no bar; no cap, "$6.40 this month" and no bar; no amount or no known currency, "On". Never a number made up: an
    /// amount below zero or not finite counts as absent, and with no currency code no amount is said (no "$" guessed).
    /// Amounts are rounded to the currency's own minor digits first, so the words, the bar and its colour agree ($9.996 is
    /// "$10 of $10", full). The reply names no period end, so the period is "this month".
    var bar: CreditsBar? {
        guard enabled || out else { return nil }
        let level: CreditsBar.Level = out ? .crimson : .green
        let bare = CreditsBar(value: out ? "Out of credits" : "On", percent: nil, level: level, period: nil)
        guard let f = CreditsBar.formatter(currency) else { return bare }
        func valid(_ v: Double?) -> Double? {
            guard let v, v.isFinite, v >= 0 else { return nil }
            let k = pow(10, Double(f.digits))
            return (v * k).rounded() / k
        }
        let used = valid(used), cap = valid(cap)
        func say(_ v: Double) -> String { CreditsBar.say(v, f) }
        switch (used, cap) {
        case let (u?, c?) where c > 0:
            let p = u / c * 100
            let lv: CreditsBar.Level = out || p >= 100 ? .crimson : p >= 80 ? .amber : .green
            return CreditsBar(value: "\(say(u)) of \(say(c))", percent: min(p, 100), level: lv, period: CreditsBar.period)
        case let (_, c?):
            // a cap without the amount spent, or a cap of nothing: the cap alone, no bar
            return CreditsBar(value: "Cap \(say(c))", percent: nil, level: c == 0 ? .crimson : level, period: nil)
        case let (u?, nil):
            return CreditsBar(value: "\(say(u)) \(CreditsBar.period)", percent: nil, level: level, period: nil)
        case (nil, nil):
            return bare
        }
    }
}

/// What the Credits bar shows (Credits.bar): the value, the share of the cap (nil: no cap, no bar), its level and the
/// period under it (nil: said on the value's own line).
struct CreditsBar: Equatable {
    enum Level: Equatable { case green, amber, crimson }
    static let title = "Credits"
    static let period = "this month"
    var value: String
    var percent: Double?
    var level: Level
    var period: String?

    /// The bar's fill, from the panels' own colours (grey for old numbers, as the other bars).
    func color(stale: Bool) -> NSColor {
        if stale { return Painter.grey }
        switch level {
        case .green: return Painter.green
        case .amber: return Painter.amber
        case .crimson: return Painter.crimson
        }
    }

    /// The value's text colour, as a limit's percent is drawn: the face's level colours (darker on the light plate), grey for
    /// old numbers.
    func textColor(_ face: FaceTheme, stale: Bool) -> Color {
        if stale { return Color(nsColor: Painter.grey) }
        guard face.active && face.light else { return Color(nsColor: color(stale: false)) }
        switch level {
        case .green: return face.levelGreen
        case .amber: return face.levelAmber
        case .crimson: return face.levelCrimson
        }
    }

    /// A currency's two formatters (en_US words, the currency's own sign and minor digits; and the same with none, for a
    /// whole amount), made once per code and never changed after; nil without a three-letter code: no amount is said in an
    /// unknown currency.
    struct Money {
        let full: NumberFormatter, whole: NumberFormatter
        /// The currency's minor digits (2 for USD, 0 for JPY).
        var digits: Int { full.maximumFractionDigits }
    }
    static func formatter(_ code: String?) -> Money? {
        guard let code = code?.uppercased(), code.count == 3, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let m = formatters[code] { return m }
        func make(whole: Bool) -> NumberFormatter {
            let f = NumberFormatter()
            f.numberStyle = .currency; f.locale = Locale(identifier: "en_US"); f.currencyCode = code
            if whole { f.minimumFractionDigits = 0; f.maximumFractionDigits = 0 }
            return f
        }
        let m = Money(full: make(whole: false), whole: make(whole: true))
        formatters[code] = m
        return m
    }
    nonisolated(unsafe) private static var formatters: [String: Money] = [:]
    private static let lock = NSLock()

    /// An amount already rounded to the currency's minor digits: whole without them ("$10", "¥1,000"), else with them.
    static func say(_ v: Double, _ m: Money) -> String {
        (v == v.rounded() ? m.whole : m.full).string(from: v as NSNumber) ?? String(v)
    }
}

/// The Credits bar on the card and the Dock panel, under the two limits, as the glow bars draw a limit: the title and the
/// value on one line (the percent's size and colours), the bar, the period under it.
struct CreditsBarView: View {
    let bar: CreditsBar
    var large = false
    var stale = false
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(CreditsBar.title).font(large ? .body : .callout.weight(.medium))
                Spacer(minLength: 6)
                Text(bar.value).font(.system(size: large ? 15 : 13, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(bar.textColor(face, stale: stale)).lineLimit(1).minimumScaleFactor(0.75)
            }
            if let p = bar.percent {
                LevelBar(p: p, height: large ? 9 : 7, tint: bar.color(stale: stale))
            }
            if let period = bar.period {
                Text(period).font(large ? .caption : .caption2).foregroundStyle(.secondary)
            }
        }
        .help("Usage credits carry Claude Code on past the plan limits and are paid for. Anthropic's usage page has the details.")
    }
}

/// The line under the limits while credits are being spent.
struct CreditsLine: View {
    let credits: Credits
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "creditcard.fill").font(.system(size: 10.5, weight: .semibold))
            Text(credits.line).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(face.active ? face.caution : Color(nsColor: .systemOrange))
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Claude Code goes on past the plan limits with usage credits, which are paid for. Anthropic's usage page has the details.")
    }
}
