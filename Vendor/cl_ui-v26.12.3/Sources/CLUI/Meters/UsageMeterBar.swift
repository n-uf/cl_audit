// How much of a limit is used, as a bar: a `UsageMeterValue` in, no rule of its own. The app says the level; the bar never works it out.
// (Where no SwiftUI is, `MeterPainter` draws the same bar.)

import SwiftUI

public struct UsageMeterBar: View {
    public enum Style: Hashable, Sendable {
        /// One bar, its fill rounded.
        case solid
        /// Separate lamps, in the bar's tone.
        case segments(Int)
    }
    public let value: UsageMeterValue
    public var style: Style
    public var height: CGFloat
    public var glow: Bool
    /// The colour of a segment by its place, 0…100 at its right end (a bar whose lamps go from green to red); nil: all in the tone.
    public var segmentTone: ((Double) -> LevelTone)?
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(_ value: UsageMeterValue, style: Style = .solid, height: CGFloat = 6, glow: Bool = true, segmentTone: ((Double) -> LevelTone)? = nil) {
        self.value = value; self.style = style; self.height = height; self.glow = glow; self.segmentTone = segmentTone
    }

    private func paint(_ tone: LevelTone) -> Color { face.highContrast ? face.levelColor(tone) : LevelPalette.color(tone).color }

    public var body: some View {
        Group {
            switch style {
            case .solid: solid
            case .segments(let n): segments(max(1, n))
            }
        }
        .frame(height: height)
        .overlay { if let e = value.elapsed, e.isFinite { ElapsedTick(elapsed: e, barHeight: height) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.name)
        .accessibilityValue(value.spoken)
    }

    private var solid: some View {
        GeometryReader { g in
            let w = max(height, g.size.width * value.share), c = paint(value.tone)
            ZStack(alignment: .leading) {
                Capsule().fill(face.meterOff)
                if value.share > 0 && value.stale {
                    Capsule().fill(StaleHatch.paint(face, scheme)).frame(width: w)
                } else if value.share > 0 {
                    // the fill fades in at its left end; crimson, and Increased Contrast, are drawn whole
                    Capsule()
                        .fill(LinearGradient(colors: [c.opacity(value.tone == .crimson || face.highContrast ? 1 : 0.7), c], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w)
                        .shadow(color: glow && !face.highContrast ? c.opacity(0.5) : .clear, radius: 4)
                }
                if face.highContrast { Capsule().strokeBorder(face.hairline, lineWidth: 1) }
            }
        }
    }

    private func segments(_ count: Int) -> some View {
        let lit = value.lit(of: count)
        return HStack(spacing: MeterPainter.segmentGap) {
            ForEach(0..<count, id: \.self) { i in
                let c = paint(segmentTone?(Double(i + 1) / Double(count) * 100) ?? value.tone)
                let on = i < lit, plain = value.stale || face.highContrast, onLight = face.active && face.light
                let shape = RoundedRectangle(cornerRadius: face.active ? 1.5 : 2)
                shape.fill(on ? (value.stale ? AnyShapeStyle(StaleHatch.paint(face, scheme)) : AnyShapeStyle(c)) : face.meterOff)
                    .brightness(on && !plain && onLight ? -0.08 : 0)
                    .shadow(color: on && glow && !plain && !onLight ? c.opacity(0.5) : .clear, radius: 2.5)
                    .overlay { if face.highContrast { shape.strokeBorder(face.hairline, lineWidth: 1) } }
            }
        }
    }
}

/// The white tick of time gone across a bar: 1.5 pt wide, a little proud of it above and below, with a soft dark edge so it shows on any
/// plate.
struct ElapsedTick: View {
    let elapsed: Double
    let barHeight: CGFloat
    static let width = MeterPainter.elapsedWidth
    static func height(forBar h: CGFloat) -> CGFloat { MeterPainter.elapsedHeight(forBar: h) }
    /// Its place along a bar `width` wide, kept inside the bar's ends.
    static func x(_ elapsed: Double, in width: CGFloat) -> CGFloat { MeterNumber.x(MeterNumber.share(elapsed), tick: Self.width, in: width) }
    @Environment(\.face) private var face

    var body: some View {
        GeometryReader { g in
            Capsule().fill(Color.white.opacity(face.highContrast ? 1 : 0.9))
                .frame(width: Self.width, height: Self.height(forBar: barHeight))
                .background { if face.highContrast { Capsule().stroke(Color.black, lineWidth: 1.5) } }
                .shadow(color: .black.opacity(0.35), radius: 0.75)
                .position(x: Self.x(elapsed, in: g.size.width), y: g.size.height / 2)
        }
        .frame(height: barHeight)
        .compositingGroup()
        .clipShape(HorizontalBarClip())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Clips horizontally to the bar's `[0, width]` bounds while preserving the tick's vertical overhang, stroke, and shadow.
private struct HorizontalBarClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - 8, width: rect.width, height: rect.height + 16))
    }
}
