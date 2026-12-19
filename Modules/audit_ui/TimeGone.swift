// audit_ui · time gone: how much of a limit's window has passed, and the pace that says whether the limit is used faster than time.
//
// Two ways to draw it, set per surface ("Time gone": Mark · Bar): the Mark, a white tick across the usage bar (TimeGoneMark),
// and the Bar, a thin neutral bar above it (TimeGoneBar). The rules of when a pace shows at all are PaceVerdict's, shared with
// cl_quick's usage menu: none for a full limit, none in the first percent of the window, none for old numbers. Nothing here
// reads anything: the app hands in the numbers.
import ProfileCore
import SwiftUI

/// Where a limit stands against the time: the chip's words ("ahead of pace") and its colour's meaning.
public enum PaceVerdict: Equatable {
    case ahead, onPace, spare

    /// The limit's `percent` used against the `elapsed` share of its window gone (both 0…100), or nil when no pace shows:
    /// old numbers (`stale`), no number or no reset time, a limit that is 100% used, or less than 1% of the window gone.
    /// Within ±10 points of each other it is on pace.
    public static func of(percent: Double?, elapsed: Double?, stale: Bool = false) -> PaceVerdict? {
        guard !stale, let p = percent, let e = elapsed, !AtLimit.isFull(p), e >= 1 else { return nil }
        let d = p - e
        return d > 10 ? .ahead : d < -10 ? .spare : .onPace
    }

    public var words: String {
        switch self {
        case .ahead: return "ahead of pace"
        case .onPace: return "on pace"
        case .spare: return "room to spare"
        }
    }
}

/// The words of time gone, one spelling for the line under a bar and for a screen reader.
public enum TimeGoneWords {
    /// "31% of the window gone"
    public static func gone(_ elapsed: Double) -> String { "\(Int(elapsed.rounded()))% of the window gone" }

    /// What a screen reader says of one limit: "Week 38%, resets in 4 days, 31% of the window gone, on pace". `resets` is the
    /// line's own words ("resets in 4 days", "full · back at 14:20"), nil when it has none; `gone` the time-gone words, nil
    /// when the limit shows none; `verdict` the chip, nil when no chip shows.
    public static func spoken(name: String, percent: Double?, resets: String?, gone: String?, verdict: PaceVerdict?) -> String {
        let head = percent.map { "\(name) \(Int($0.rounded()))%" } ?? name
        return ([head] + [resets, gone, verdict?.words].compactMap { $0 }).joined(separator: ", ")
    }
}

/// The thin bar of time gone, above a limit's usage bar: a track and, over it, the share of the window gone, in the face's ink
/// at the strengths of the sketch (about half for the fill, about a fifteenth for the track). Neutral at every level, no glow.
public struct TimeGoneBar: View {
    /// A card's thin bar is 3 pt high with 3 pt between it and the usage bar; the Dock icon's is 1.5 pt with 2 pt (the app draws that
    /// one itself: Painter).
    public static let height: CGFloat = 3
    public static let gap: CGFloat = 3
    /// The ink's strength: the fill and the track.
    public static let fillStrength = 0.5, trackStrength = 0.07

    let elapsed: Double
    let ink: Color
    let height: CGFloat

    /// `elapsed`: the share of the window gone, 0…100 (held inside). `ink`: the face's print, white in a dark face and black in
    /// a light one.
    public init(elapsed: Double, ink: Color, height: CGFloat = TimeGoneBar.height) {
        self.elapsed = elapsed; self.ink = ink; self.height = height
    }

    /// The fill's share of the track, 0…1.
    static func fraction(_ elapsed: Double) -> CGFloat { CGFloat(min(max(elapsed, 0), 100)) / 100 }

    public var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(Self.trackStrength))
                Capsule().fill(ink.opacity(Self.fillStrength)).frame(width: g.size.width * Self.fraction(elapsed))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// When a limit's bar carries the time-gone mark: the rules of PaceVerdict, one for every bar. Old numbers, no number or no reset
/// time, a limit that is 100% used, the window's first percent and a window that is over show none.
public enum TimeGoneMarkRule {
    /// `elapsed` (the share of the window gone, 0…100) when the bar shows its mark, else nil.
    public static func elapsed(percent: Double?, elapsed: Double?, stale: Bool = false) -> Double? {
        guard let e = elapsed, e < 100 else { return nil }
        return PaceVerdict.of(percent: percent, elapsed: e, stale: stale) == nil ? nil : e
    }
}

public extension View {
    /// The time-gone mark across this bar (the bar's own height, `barHeight`), when `elapsed` is given (TimeGoneMarkRule): the
    /// one way every limit bar carries it, whatever its look. The bar then also says "31% of the window gone" to VoiceOver (a place
    /// that already says it in its own label, as the Pace and Segments cards do, ignores its children, so it is said once).
    @ViewBuilder func timeGoneMark(_ elapsed: Double?, barHeight: CGFloat) -> some View {
        if let elapsed {
            overlay { TimeGoneMark(elapsed: elapsed, barHeight: barHeight) }
                .accessibilityElement(children: .ignore)
                .accessibilityValue(TimeGoneWords.gone(elapsed))
        } else {
            self
        }
    }
}

/// The white tick of time gone, across a usage bar (put it as the bar's overlay, the bar's own height): 2.5 pt wide and, over a bar
/// of 5.3 pt or more, 8 pt taller than the bar (a thinner bar's tick is 1.5 times its height taller, so it doesn't crowd the line
/// under it), with a dark edge so it shows on any plate.
public struct TimeGoneMark: View {
    let elapsed: Double
    let barHeight: CGFloat
    /// The tick's width.
    public static let width: CGFloat = 2.5

    public init(elapsed: Double, barHeight: CGFloat) { self.elapsed = elapsed; self.barHeight = barHeight }

    /// The tick's height over a bar `barHeight` high.
    public static func height(forBar barHeight: CGFloat) -> CGFloat { barHeight + min(8, barHeight * 1.5) }

    /// The tick's place along a bar `width` wide: the window gone, kept inside the bar's ends so the tick is never cut off.
    public static func x(elapsed: Double, width: CGFloat) -> CGFloat {
        let half = Self.width / 2
        return min(max(width * CGFloat(min(max(elapsed, 0), 100)) / 100, half), max(width - half, half))
    }

    public var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white)
                .frame(width: Self.width, height: Self.height(forBar: barHeight))
                .shadow(color: .black.opacity(0.5), radius: 1)
                .position(x: Self.x(elapsed: elapsed, width: g.size.width), y: g.size.height / 2)
        }
        .frame(height: barHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
