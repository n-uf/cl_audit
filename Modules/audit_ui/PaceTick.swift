// audit_ui · the pace tick: where a limit's bar will stand at its reset if the present rate holds.
import SwiftUI

/// A short tick (the bar's own height, 2 pt wide, no overhang) over a limit's bar (put it as the bar's overlay, the bar's own height). `projected` is the percent at the
/// reset at the present rate and may pass 100: past the end the tick sits at the end and turns red (the bar fills before
/// the reset); short of it the tick is a neutral mark that says there is room to spare. A projection, not a promise.
public struct PaceTick: View {
    let projected: Double
    let barHeight: CGFloat
    /// Past the end: the app's one rule (PaceMark.over), shared with the words under the bar, so the two never disagree.
    let over: Bool

    public init(projected: Double, barHeight: CGFloat, over: Bool) {
        self.projected = projected
        self.barHeight = barHeight
        self.over = over
    }

    /// The tick's place along the bar, 0…1.
    static func position(_ projected: Double) -> Double { min(max(projected, 0), 100) / 100 }

    /// The tick's width.
    public static let width: CGFloat = 2

    /// The tick's height over a bar `barHeight` high: the bar's own, staying inside it, so it is the tick that stays in the bar beside
    /// time gone's, which stands 2 pt proud (TimeGoneMark), when a bar carries both.
    public static func height(forBar barHeight: CGFloat) -> CGFloat { barHeight }

    public var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: 1)
                .fill(over ? Color.red : Color.primary.opacity(0.75))
                .frame(width: Self.width, height: Self.height(forBar: barHeight))
                .shadow(color: .black.opacity(0.35), radius: 1)
                // (kept inside the bar's ends, so the tick at 100% is not cut off by the card)
                .position(x: min(max(g.size.width * Self.position(projected), Self.width / 2), g.size.width - Self.width / 2), y: g.size.height / 2)
        }
        .frame(height: barHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
