// Panel designs: the five ways the compact and the large panel draw the two limits.
// Bars, rings and segments are drawn by the app so they keep their colour while it isn't in front.

import AppKit
import ProfileCore
import audit_ui
import cl_ui
import SwiftUI

// (PanelDesign itself, kept in the profile, is Looks.swift's)

/// How much of a limit's window has already passed, in %, from its reset time.
func windowElapsed(_ resets: Date?, _ window: TimeInterval) -> Double? {
    guard let resets else { return nil }
    return min(max(1 - resets.timeIntervalSince(ViewClock.now()) / window, 0), 1) * 100
}

/// One limit as the panels show it.
struct Limit: Identifiable {
    let id: String
    let title: String          // "5-hour session"
    let name: String           // "5-hour"
    let p: Double?
    let resets: Date?
    let window: TimeInterval   // length of the limit's window
    /// Old numbers (the panel's, ProfileDisplay's grey tier): every level colour in grey (the bar, the segments, the ring,
    /// the percentage), so no grey bar stands beside a red or amber number.
    var stale = false
    /// Where the limit is heading at its present rate (LimitHistory.pace, from the record): the bar's tick and the words under
    /// it. nil: no rate yet, or a model's own limit.
    var pace: PaceMark? = nil
    /// The pace as it may be drawn now: the limit has a percent, it is the reset the pace was worked out for and still ahead,
    /// and the time it fills (if any) is too (a pace outlives neither its reset nor the moment it named).
    var livePace: PaceMark? { pace.flatMap { $0.holds(percent: p, resets: resets) ? $0 : nil } }

    /// How much of the window has already passed, in %, from the reset time.
    var elapsed: Double? { windowElapsed(resets, window) }
    /// The share of the window gone, when this limit's bar carries the time-gone mark (TimeGoneMarkRule: none for old numbers, a
    /// full limit, no reset time or the window's first percent); nil: no mark.
    var markElapsed: Double? { TimeGoneMarkRule.elapsed(percent: p, elapsed: elapsed, stale: stale) }
    var color: Color { Color(nsColor: Painter.color(p, stale: stale)) }
    var frac: CGFloat { CGFloat(min(max(p ?? 0, 0), 100)) / 100 }
}

extension DetailsInfo {
    /// The full limit that holds the profile back now, or nil.
    var full: FullLimit? {
        AtLimit.blocker(fiveHour: fiveHour, fiveHourResets: fiveHourResets, weekly: weekly, weeklyResets: weeklyResets,
                        now: ViewClock.now())
    }

    var limits: [Limit] {
        ((noFiveHour ? [] : [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: fiveHour, resets: fiveHourResets, window: 5 * 3600)])
            + [Limit(id: "wk", title: "Week", name: "Week", p: weekly, resets: weeklyResets, window: 7 * 86400)]
            + scoped.map(\.limit)).map { var l = $0; l.stale = stale || oldLimits.contains(l.id); return l }
    }
}

struct LimitsView: View {
    let limits: [Limit]
    let design: PanelDesign
    let large: Bool
    /// The Credits row, for the looks that put it beside the limits: Twin rings' third, smaller ring, Big numbers' third
    /// number (the bar looks draw it under them, CreditsRowView).
    var credits: CreditsRow? = nil
    var creditsStale = false
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme
    @Environment(\.timeGone) private var timeGone

    var body: some View {
        switch design {
        case .glow:
            VStack(spacing: large ? 12 : 8) { ForEach(limits) { glow($0) } }
        case .rings:
            HStack(spacing: limits.count + (credits == nil ? 0 : 1) > 2 ? (large ? 16 : 10) : (large ? 28 : 16)) {
                ForEach(limits) { ring($0) }
                if let credits { CreditsRing(row: credits, large: large, stale: creditsStale) }
            }
                .frame(maxWidth: .infinity)
        case .numbers:
            HStack(alignment: .top, spacing: 16) {
                ForEach(limits) { number($0) }
                if let credits { CreditsNumber(row: credits, large: large, stale: creditsStale) }
            }
        case .segments:
            VStack(spacing: large ? 12 : 9) { ForEach(limits) { segments($0) } }
        case .pace:
            VStack(spacing: large ? 12 : 9) { ForEach(limits) { pace($0) } }
        }
    }

    /// Old numbers: dimmed to the muted grey and semibold, so they don't read as now.
    func pct(_ l: Limit, _ size: CGFloat) -> some View {
        Text(Painter.pct(l.p)).font(.system(size: size, weight: l.stale ? .semibold : .bold, design: .rounded)).monospacedDigit()
            .foregroundStyle(l.p == nil ? Color.secondary : l.stale ? OldLook.dim(face) : face.levelColor(l.p))
    }

    func resets(_ l: Limit) -> some View {
        Group {
            if let r = l.resets, AtLimit.isFull(l.p) {
                // a model's own limit full (the two take the full-limit box instead): when it's back
                Text(large ? "Full · \(TimeWords.back(r))" : "full · \(TimeWords.back(r))")
            } else if let r = l.resets, let m = l.livePace {
                // at the present rate: "· 100% by Fri 06:20" (red: the bar fills before the reset) or "· ≈61% at reset"
                let w = LimitJumpWords.pace(m)
                Text(large ? "Resets \(DetailsFormat.until(r))" : "resets in \(DetailsFormat.short(r))")
                    + Text(" · " + w.words).foregroundColor(w.over ? .red : nil)
            } else if let r = l.resets {
                Text(large ? "Resets \(DetailsFormat.until(r))" : "resets in \(DetailsFormat.short(r))")
            } else {
                Text(" ")
            }
        }
        .font(large ? .caption : .caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
    }

    // Glow bars: bar per limit with the % on the right and the reset time under it.
    func glow(_ l: Limit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(large ? l.title : l.name).font(large ? .body : .callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                pct(l, large ? 15 : 13)
            }
            LevelBar(p: l.p, height: large ? 9 : 7, stale: l.stale)
                .overlay { if let m = l.livePace, !l.stale { PaceTick(projected: m.projected, barHeight: large ? 9 : 7, over: m.over) } }
                .timeGoneMark(l.markElapsed, barHeight: large ? 9 : 7)
            resets(l)
        }
    }

    // Twin rings: like Activity rings, the % inside, name and reset time under.
    func ring(_ l: Limit) -> some View {
        let three = limits.count > 2       // a model's own limit beside the two: a size smaller, so they fit the panel
        let d: CGFloat = large ? (three ? 82 : 96) : (three ? 60 : 66), w: CGFloat = large ? (three ? 9 : 10) : 7
        return VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: w)
                Circle().trim(from: 0, to: l.frac)
                    .stroke(l.stale ? AnyShapeStyle(OldLook.hatch(face, scheme)) : AnyShapeStyle(l.color),
                            style: StrokeStyle(lineWidth: w, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: l.stale ? .clear : l.color.opacity(0.5), radius: 4)
                Text(Painter.pct(l.p)).font(.system(size: large ? 21 : 15, weight: l.stale ? .semibold : .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(l.stale ? AnyShapeStyle(OldLook.dim(face)) : AnyShapeStyle(.foreground))
            }
            .frame(width: d, height: d)
            .padding(.bottom, 2)
            Text(l.name).font((large ? Font.callout : .caption).weight(.semibold))
            if limits.count > 2, let r = l.resets {
                // three rings leave less room under each: the short form
                Text(AtLimit.isFull(l.p) ? TimeWords.back(r) : "in \(DetailsFormat.short(r))")
                    .font(large ? .caption : .caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            } else {
                resets(l)
            }
        }
    }

    // Big numbers: large coloured % with a thin bar and the reset time.
    func number(_ l: Limit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(l.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                // three numbers side by side: a size smaller, so "100%" stays on one line
                let k: CGFloat = limits.count > 2 ? 0.78 : 1
                Text(l.p.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(size: (large ? 42 : 30) * k, weight: .heavy, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("%").font(.system(size: (large ? 20 : 15) * k, weight: .bold, design: .rounded))
            }
            .foregroundStyle(l.p == nil ? Color.secondary : l.stale ? OldLook.dim(face) : l.color)
            LevelBar(p: l.p, height: 4, glow: false, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: 4)
            resets(l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Segmented: twelve segments lighting up green → amber → red along the way. On the dashboard cards and the widget it shows
    // time gone too (the surface's Time gone: a thin bar above the segments, or the tick across them), laid out as Pace bars are.
    @ViewBuilder func segments(_ l: Limit) -> some View {
        if let style = timeGone {
            let h: CGFloat = large ? 11 : 9
            timed(l, style: style, barHeight: h) { SegmentBar(p: l.p, height: h, stale: l.stale) }
        } else {
            segmentsOnly(l)
        }
    }

    private func segmentsOnly(_ l: Limit) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(large ? l.title : l.name).font((large ? Font.body : .callout).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                if let r = l.resets {
                    Text(AtLimit.isFull(l.p) ? "· full · \(TimeWords.back(r))" : "· in \(DetailsFormat.short(r))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer()
                pct(l, large ? 15 : 13)
            }
            SegmentBar(p: l.p, height: large ? 11 : 9, stale: l.stale).timeGoneMark(l.markElapsed, barHeight: large ? 11 : 9)
        }
    }

    // Pace bars: how much of the window has passed (the tick across the bar, or on the cards and the widget the surface's Time
    // gone: Mark or Bar), and whether usage is ahead of it.
    func pace(_ l: Limit) -> some View {
        let h: CGFloat = large ? 10 : 8
        return timed(l, style: timeGone ?? .mark, barHeight: h) { LevelBar(p: l.p, height: h, stale: l.stale) }
    }

    /// A limit that shows time gone: its name, the chip and the percent, the bar with the time on it (`bar`, `h` high: a thin bar
    /// above it or the tick across it), and the words under. Old numbers show no time bar, no mark and no chip.
    private func timed<Bar: View>(_ l: Limit, style: TimeGone, barHeight h: CGFloat, @ViewBuilder bar: () -> Bar) -> some View {
        let e = l.stale ? nil : l.elapsed
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(large ? l.title : l.name).font((large ? Font.body : .callout).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                PaceChip(p: l.p, elapsed: l.elapsed, stale: l.stale)
                Spacer()
                pct(l, large ? 15 : 13)
            }
            if style == .bar {
                VStack(spacing: TimeGoneBar.gap) {
                    // (old numbers or no reset time: no thin bar, but its room stays, so cards side by side keep their rows level)
                    if let e { TimeGoneBar(elapsed: e, ink: face.active ? face.text : .primary) }
                    else { Color.clear.frame(height: TimeGoneBar.height) }
                    bar()
                }
                .padding(.vertical, 3)
            } else {
                bar().timeGoneMark(l.markElapsed, barHeight: h).padding(.vertical, 4)
            }
            // one line, as the bars' labels (a narrow card shrinks it a little rather than wrapping: its slot keeps its height)
            if let line = timeLine(l) {
                Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(l))
    }

    /// The words under a timed limit's bar: "full · back at 14:20", or "resets in 4 days · 31% of the window gone". Old numbers
    /// show no time gone, so theirs is "resets in 4 days" alone.
    private func timeLine(_ l: Limit) -> String? {
        if let r = l.resets, AtLimit.isFull(l.p) { return "full · \(TimeWords.back(r))" }
        if let r = l.resets, l.stale { return "resets in \(DetailsFormat.short(r))" }
        if let r = l.resets, let e = l.elapsed { return "resets in \(DetailsFormat.short(r)) · \(TimeGoneWords.gone(e))" }
        return nil
    }

    /// What VoiceOver reads for the limit: "Week 38%, resets in 4 days, 31% of the window gone, on pace".
    private func spoken(_ l: Limit) -> String {
        let full = AtLimit.isFull(l.p)
        let resets = l.resets.map { full ? "full, \(TimeWords.back($0))" : "resets in \(DetailsFormat.short($0))" }
        return TimeGoneWords.spoken(name: l.title, percent: l.p, resets: resets, gone: full || l.stale ? nil : l.elapsed.map(TimeGoneWords.gone),
                                    verdict: PaceVerdict.of(percent: l.p, elapsed: l.elapsed, stale: l.stale))
    }
}

/// How the surface draws time gone: Mark or Bar, set where the limits are drawn (the dashboard cards, the widget's preview). Not
/// set (the panels by the Dock icon): the Mark, as the Pace look's tick ever was; the Glow, Numbers and Segmented bars carry the
/// Mark whatever is set (the setting only picks the Bar for the looks that have it).
private struct TimeGoneKey: EnvironmentKey { static let defaultValue: TimeGone? = nil }
extension EnvironmentValues {
    var timeGone: TimeGone? {
        get { self[TimeGoneKey.self] }
        set { self[TimeGoneKey.self] = newValue }
    }
}

struct SegmentBar: View {
    let p: Double?
    var height: CGFloat = 9
    /// Old numbers: the lit segments hatched (Hatch).
    var stale = false
    let count = 12
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // the nearest number of segments, but anything above 0 lights the first one (3 % never reads as nothing)
        let v = p ?? 0
        let lit = v > 0 ? max(1, Int((v / 100 * Double(count)).rounded())) : 0
        HStack(spacing: 3) {
            ForEach(0..<count, id: \.self) { i in
                let zone = Double(i + 1) / Double(count) * 100
                let c = Color(nsColor: stale ? Painter.grey : zone > 95 ? Painter.crimson : zone > 80 ? Painter.red : zone > 50 ? Painter.amber : Painter.green)
                // inside the window an unlit segment is sunk into the plate
                RoundedRectangle(cornerRadius: face.active ? 1.5 : 2)
                    .fill(i < lit ? (stale ? AnyShapeStyle(OldLook.hatch(face, scheme)) : AnyShapeStyle(c)) : face.meterOff)
                    .brightness(i < lit && !stale && face.active && face.light ? -0.08 : 0)
                    .shadow(color: i < lit && !stale && !(face.active && face.light) ? c.opacity(0.5) : .clear, radius: 2.5)
            }
        }
        .frame(height: height)
    }
}

struct PaceChip: View {
    let p: Double?
    let elapsed: Double?
    /// Old numbers: no chip.
    var stale = false

    var body: some View {
        // (PaceVerdict: none for a full limit, in the window's first percent or for old numbers; ±10 points is on pace)
        if let v = PaceVerdict.of(percent: p, elapsed: elapsed, stale: stale) {
            let (text, tint): (String, Color) = (v.words, v == .ahead ? .red : v == .spare ? .green : .gray)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(tint.opacity(0.2), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(tint == .gray ? Color.primary.opacity(0.8) : tint)
        }
    }
}
