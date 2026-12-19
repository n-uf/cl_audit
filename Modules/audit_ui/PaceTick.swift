// audit_ui · the pace tick: where a limit's bar will stand at its reset if the present rate holds.
import SwiftUI

/// A short tick (the bar's height and 2 pt) over a limit's bar (put it as the bar's overlay, the bar's own height). `projected` is the percent at the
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

    /// The tick's height over a bar `barHeight` high: only just proud of it, so it is the short tick beside time gone's tall one
    /// (TimeGoneMark, 8 pt over the bar) when a bar carries both.
    public static func height(forBar barHeight: CGFloat) -> CGFloat { barHeight + 2 }

    public var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: 1)
                .fill(over ? Color.red : Color.primary.opacity(0.75))
                .frame(width: 2.5, height: Self.height(forBar: barHeight))
                .shadow(color: .black.opacity(0.35), radius: 1)
                // (kept inside the bar's ends, so the tick at 100% is not cut off by the card)
                .position(x: min(max(g.size.width * Self.position(projected), 1.5), g.size.width - 1.5), y: g.size.height / 2)
        }
        .frame(height: barHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
