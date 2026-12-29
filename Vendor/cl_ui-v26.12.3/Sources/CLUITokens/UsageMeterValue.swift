// What a meter is given: plain numbers, no rule of its own. The app says the level; a meter never works it out. CLUI draws it as a view
// (`UsageMeterBar`), `MeterPainter` into a CGContext, both by the numbers here.

import CoreGraphics
import Foundation

/// What a meter shows, in plain values.
public struct UsageMeterValue: Hashable, Sendable {
    /// What is measured ("Week"): read out, not drawn.
    public var name: String
    /// 0…100, or nil when there is no number.
    public var percent: Double?
    public var tone: LevelTone
    /// Old numbers: the lit part is hatched and grey.
    public var stale: Bool
    /// How much of the window has passed, 0…100, for the tick across the bar; nil: no tick.
    public var elapsed: Double?

    public init(name: String, percent: Double?, tone: LevelTone, stale: Bool = false, elapsed: Double? = nil) {
        self.name = name; self.percent = percent; self.tone = tone; self.stale = stale; self.elapsed = elapsed
    }

    /// The lit share, 0…1.
    public var share: CGFloat { MeterNumber.share(percent ?? 0) }

    /// How many of `count` segments are lit: the nearest number, but anything above 0 lights the first (3 % never reads as nothing).
    public func lit(of count: Int) -> Int {
        guard count > 0, share > 0 else { return 0 }
        return share >= 1 ? count : min(count, max(1, Int((share * CGFloat(count)).rounded())))
    }

    /// "38%", with "old numbers" and the window's share when they apply.
    public var spoken: String {
        [percent.flatMap(MeterNumber.said) ?? "no number", stale ? "old numbers" : nil,
         elapsed.flatMap(MeterNumber.said).map { "\($0) of the window gone" }].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The percents the meters are given, drawn and said. One that is no number (0/0, 1/0) is drawn as nothing and never said.
public enum MeterNumber {
    /// 0…1 along a bar.
    public static func share(_ percent: Double) -> CGFloat { percent.isFinite ? CGFloat(min(max(percent, 0), 100)) / 100 : 0 }
    /// 0…1 along a bar for a projection: endless is past the end, and what is no number is at the start (its tick isn't drawn).
    public static func position(_ projected: Double) -> Double { projected.isNaN ? 0 : min(max(projected, 0), 100) / 100 }
    /// "38%", or nil for no number (or one no whole number holds).
    public static func said(_ percent: Double) -> String? { Int(exactly: percent.rounded()).map { "\($0)%" } }
    /// Where a tick `tick` wide has its middle at `share` of a bar `width` wide: inside the bar's ends, also in a bar narrower than it.
    public static func x(_ share: CGFloat, tick: CGFloat, in width: CGFloat) -> CGFloat { min(max(width * share, tick / 2), max(width - tick / 2, tick / 2)) }
}
