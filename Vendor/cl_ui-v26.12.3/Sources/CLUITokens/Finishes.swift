// What a surface is made of: its gradient, brushing, bevel, outline and shadow. Values only; CLUI draws them.

import CoreGraphics
import Foundation

/// One stop of a top-to-bottom gradient.
public struct GradientStop: Hashable, Sendable {
    public var color: TokenColor
    public var location: Double
    public init(color: TokenColor, location: Double) { self.color = color; self.location = location }
}

/// Fine brushing: alternating 1 pt light and dark lines.
public struct GrainSpec: Hashable, Sendable {
    public var vertical: Bool
    public var hi: Double
    public var lo: Double

    public init(vertical: Bool, hi: Double, lo: Double) {
        self.vertical = vertical; self.hi = hi; self.lo = lo
    }
}

/// A raised surface: a top-to-bottom gradient, brushing, a bevel (light top edge, dark bottom edge), an outline,
/// a hard bottom edge (keys) and a drop shadow.
public struct Finish: Hashable, Sendable {
    public var stops: [GradientStop]
    public var grain: GrainSpec? = nil
    public var hi: TokenColor = .clear
    public var lo: TokenColor = .clear
    public var ring: TokenColor? = nil
    public var edge: TokenColor? = nil
    public var shadow: TokenColor = .clear
    public var shadowRadius: CGFloat = 0
    public var shadowY: CGFloat = 0

    public init(stops: [GradientStop], grain: GrainSpec? = nil, hi: TokenColor = .clear, lo: TokenColor = .clear, ring: TokenColor? = nil,
                edge: TokenColor? = nil, shadow: TokenColor = .clear, shadowRadius: CGFloat = 0, shadowY: CGFloat = 0) {
        self.stops = stops; self.grain = grain; self.hi = hi; self.lo = lo; self.ring = ring; self.edge = edge
        self.shadow = shadow; self.shadowRadius = shadowRadius; self.shadowY = shadowY
    }

    public static func stops(_ c: (UInt32, Double)...) -> [GradientStop] { c.map { GradientStop(color: .hex($0.0), location: $0.1) } }
}

/// A recess in the plate: its fill, an inner shadow, an inner outline and a light lip under it.
public struct Well: Hashable, Sendable {
    public var stops: [GradientStop]
    public var grain: GrainSpec? = nil
    public var inner: TokenColor = .black(0.75)
    public var innerRadius: CGFloat = 1.5
    public var innerY: CGFloat = 1
    public var ring: TokenColor? = nil        // inside the edge
    public var outerRing: TokenColor? = nil   // around it
    public var lip: TokenColor = .white(0.05)

    public init(stops: [GradientStop], grain: GrainSpec? = nil, inner: TokenColor = .black(0.75), innerRadius: CGFloat = 1.5,
                innerY: CGFloat = 1, ring: TokenColor? = nil, outerRing: TokenColor? = nil, lip: TokenColor = .white(0.05)) {
        self.stops = stops; self.grain = grain; self.inner = inner; self.innerRadius = innerRadius; self.innerY = innerY
        self.ring = ring; self.outerRing = outerRing; self.lip = lip
    }

    public static func flat(_ c: TokenColor) -> [GradientStop] { [GradientStop(color: c, location: 0), GradientStop(color: c, location: 1)] }
}

public enum Surface: Hashable, Sendable {
    case raised(Finish)
    case recessed(Well)
}
