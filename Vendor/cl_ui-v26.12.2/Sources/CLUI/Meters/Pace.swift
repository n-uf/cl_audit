// Pace: how much of a limit's window has passed, and whether the limit is used faster than time. The app works out the pace; these draw it.

import SwiftUI

/// The thin bar of time gone, above a usage bar: a track and, over it, the share of the window gone, in the face's ink. Neutral at
/// every level, no glow.
public struct PaceBar: View {
    /// 0…100.
    public let elapsed: Double
    public var height: CGFloat
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(elapsed: Double, height: CGFloat = 3) { self.elapsed = elapsed; self.height = height }

    public var body: some View {
        let ink: Color = StaleHatch.onLight(face, scheme) ? .black : .white
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(face.highContrast ? 0.25 : 0.07))
                Capsule().fill(ink.opacity(face.highContrast ? 0.9 : 0.5)).frame(width: g.size.width * MeterNumber.share(elapsed))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time gone")
        .accessibilityValue(spoken)
    }

    var spoken: String { MeterNumber.said(elapsed).map { "\($0) of the window gone" } ?? "no number" }
}

/// A short tick over a usage bar where it will stand at its reset if the present rate holds (put it as the bar's overlay). `projected` is
/// the percent then and may pass 100: past the end the tick sits at the end, and `over` (the app's one rule, shared with its words)
/// turns it red.
public struct PaceTick: View {
    public let projected: Double
    public let barHeight: CGFloat
    public let over: Bool
    public static let width: CGFloat = 2
    /// It stays inside the bar: the tick of time gone is the one that stands proud of it.
    public static func height(forBar barHeight: CGFloat) -> CGFloat { barHeight }
    /// The tick's place along the bar, 0…1; endless is past the end, and what is no number is at the start (its tick isn't drawn).
    public static func position(_ projected: Double) -> Double { projected.isNaN ? 0 : min(max(projected, 0), 100) / 100 }
    /// Its middle along a bar `width` wide, kept inside the bar's ends.
    static func x(_ projected: Double, in width: CGFloat) -> CGFloat { MeterNumber.x(CGFloat(position(projected)), tick: Self.width, in: width) }
    @Environment(\.face) private var face

    public init(projected: Double, barHeight: CGFloat, over: Bool) {
        self.projected = projected; self.barHeight = barHeight; self.over = over
    }

    public var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: 1)
                .fill(over ? (face.highContrast ? face.levelRed : Color.red) : Color.primary.opacity(face.highContrast ? 1 : 0.75))
                .frame(width: Self.width, height: Self.height(forBar: barHeight))
                .shadow(color: .black.opacity(0.35), radius: 1)
                .position(x: Self.x(projected, in: g.size.width), y: g.size.height / 2)
                .opacity(projected.isNaN ? 0 : 1)
        }
        .frame(height: barHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Which side of the clock a limit is on.
public enum PaceTone: String, CaseIterable, Hashable, Sendable {
    case ahead, onPace, spare

    public var words: String {
        switch self {
        case .ahead: return "ahead of pace"
        case .onPace: return "on pace"
        case .spare: return "room to spare"
        }
    }
    /// The sign beside the words in Increased Contrast, so the three never differ by colour alone.
    var symbol: String {
        switch self {
        case .ahead: return "arrow.up.right"
        case .onPace: return "equal"
        case .spare: return "arrow.down.right"
        }
    }
}

/// The pace in words, in a small tinted chip.
public struct PaceBadge: View {
    public let tone: PaceTone
    /// Other words for it; nil: the tone's own.
    public var words: String?
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(_ tone: PaceTone, words: String? = nil) { self.tone = tone; self.words = words }

    private var ink: Color {
        switch tone {
        case .ahead: return face.active || face.highContrast ? face.levelColor(.red) : .red
        case .spare: return face.active || face.highContrast ? face.levelColor(.green) : .green
        case .onPace: return face.active ? face.soft : Color.primary.opacity(0.8)
        }
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: RadiusScale.window, style: .continuous), said = words ?? tone.words
        HStack(spacing: 3) {
            if face.highContrast { Image(systemName: tone.symbol).font(.system(size: 8, weight: .bold)) }
            Text(said).font(.system(size: 10.5, weight: .semibold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(shape.fill(tone == .onPace ? Color.gray.opacity(0.2) : ink.opacity(face.highContrast ? 0 : 0.2)))
        .overlay { if face.highContrast { shape.strokeBorder(ink, lineWidth: 1) } }
        .labelEdgeWatch(said)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
    }
}
