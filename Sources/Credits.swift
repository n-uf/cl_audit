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
    /// they're off. With a cap, "$6.40 of $10" and the bar filled to the share spent, amber from 80% of the cap, crimson
    /// once the cap is reached or the credits ran out; without a cap, no bar, just "$6.40 this month". The reply names no
    /// period end, so the period is "this month".
    var bar: CreditsBar? {
        guard enabled || out else { return nil }
        if let cap, cap > 0 {
            let p = (used ?? 0) / cap * 100
            let level: CreditsBar.Level = out || p >= 100 ? .crimson : p >= 80 ? .amber : .green
            return CreditsBar(value: "\(amount(used ?? 0)) of \(amount(cap))", percent: min(max(p, 0), 100), level: level,
                              period: CreditsBar.period)
        }
        if let used {
            return CreditsBar(value: "\(amount(used)) \(CreditsBar.period)", percent: nil, level: out ? .crimson : .green, period: nil)
        }
        // on, with no amount in the reply: says so, no number made up
        return CreditsBar(value: out ? "Out of credits" : "On", percent: nil, level: out ? .crimson : .green, period: nil)
    }

    /// An amount as the bar says it: whole dollars without cents ("$10"), else with them ("$6.40").
    func amount(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency; f.locale = Locale(identifier: "en_US"); f.currencyCode = currency ?? "USD"
        if v == v.rounded() { f.minimumFractionDigits = 0; f.maximumFractionDigits = 0 }
        return f.string(from: v as NSNumber) ?? money(v)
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

    /// The bar's colour, from the panels' own (grey for old numbers, as the other bars).
    func color(stale: Bool) -> NSColor {
        if stale { return Painter.grey }
        switch level {
        case .green: return Painter.green
        case .amber: return Painter.amber
        case .crimson: return Painter.crimson
        }
    }
}

/// The Credits bar on the card and the Dock panel, under the two limits, as the glow bars draw a limit: the title and the
/// value on one line, the bar, the period under it.
struct CreditsBarView: View {
    let bar: CreditsBar
    var large = false
    var stale = false

    var body: some View {
        let c = Color(nsColor: bar.color(stale: stale))
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(CreditsBar.title).font(large ? .body : .callout.weight(.medium))
                Spacer()
                Text(bar.value).font(.system(size: large ? 14 : 12.5, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(bar.level == .green || stale ? Color.primary : c).lineLimit(1).minimumScaleFactor(0.8)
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
