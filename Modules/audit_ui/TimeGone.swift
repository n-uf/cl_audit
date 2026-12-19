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
/// time, a limit that is 100% used and the window's first percent show none.
public enum TimeGoneMarkRule {
    /// `elapsed` (the share of the window gone, 0…100) when the bar shows its mark, else nil.
    public static func elapsed(percent: Double?, elapsed: Double?, stale: Bool = false) -> Double? {
        PaceVerdict.of(percent: percent, elapsed: elapsed, stale: stale) == nil ? nil : elapsed
    }
}

public extension View {
    /// The time-gone mark across this bar (the bar's own height, `barHeight`), when `elapsed` is given (TimeGoneMarkRule): the
    /// one way every limit bar carries it, whatever its look.
    func timeGoneMark(_ elapsed: Double?, barHeight: CGFloat) -> some View {
        overlay { if let elapsed { TimeGoneMark(elapsed: elapsed, barHeight: barHeight) } }
    }
}

/// The white tick of time gone, across a usage bar (put it as the bar's overlay, the bar's own height): 2.5 pt wide and 8 pt taller
/// than the bar, with a dark edge so it shows on any plate.
public struct TimeGoneMark: View {
    let elapsed: Double
    let barHeight: CGFloat

    public init(elapsed: Double, barHeight: CGFloat) { self.elapsed = elapsed; self.barHeight = barHeight }

    public var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white)
                .frame(width: 2.5, height: barHeight + 8)
                .shadow(color: .black.opacity(0.5), radius: 1)
                .position(x: g.size.width * CGFloat(min(max(elapsed, 0), 100)) / 100, y: g.size.height / 2)
        }
        .frame(height: barHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
