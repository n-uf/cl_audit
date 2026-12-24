// The scales: the few distances, corners, type sizes and movements a panel is made of. New parts take theirs from here.

import CoreGraphics
import Foundation

/// The distances between things, in points.
public enum SpaceScale {
    public static let hair: CGFloat = 2
    public static let tight: CGFloat = 4
    public static let snug: CGFloat = 6
    public static let base: CGFloat = 10
    public static let roomy: CGFloat = 14
    public static let wide: CGFloat = 20
    public static let all: [CGFloat] = [hair, tight, snug, base, roomy, wide]
}

/// Corner radii, in points. A module's own is its face's (`FaceTheme.moduleRadius`).
public enum RadiusScale {
    public static let key: CGFloat = 3
    public static let field: CGFloat = 4
    public static let track: CGFloat = 5
    public static let window: CGFloat = 6
    public static let plate: CGFloat = 10
    public static let all: [CGFloat] = [key, field, track, window, plate]
}

/// Type sizes, each with how small and how large the person's text size may make it. A size grows with the text size up to
/// `most`, where the settings columns still hold every label whole.
public enum TypeScale: String, CaseIterable, Sendable {
    case print, caption, note, body, label, title

    /// The size at the standard text size.
    public var size: CGFloat {
        switch self {
        case .print: return 9.5
        case .caption: return 10.5
        case .note: return 11.5
        case .body: return 12
        case .label: return 12.5
        case .title: return 15
        }
    }
    public var least: CGFloat { max(9, size * 0.9) }
    public var most: CGFloat { (size * 1.35).rounded() }

    /// The size at `factor` times the standard text size (a scaled metric's value over its base), held between `least` and `most`.
    public func scaled(by factor: CGFloat) -> CGFloat { min(max(size * factor, least), most) }
}

/// One movement: how long it takes and its easing (a cubic Bézier's two control points).
public struct MotionCurve: Hashable, Sendable {
    public var duration: Double
    public var c1: CGPoint
    public var c2: CGPoint
    public init(duration: Double, c1: CGPoint, c2: CGPoint) { self.duration = duration; self.c1 = c1; self.c2 = c2 }

    public static func == (a: MotionCurve, b: MotionCurve) -> Bool { a.duration == b.duration && a.c1 == b.c1 && a.c2 == b.c2 }
    public func hash(into h: inout Hasher) { h.combine(duration); h.combine(c1.x); h.combine(c1.y); h.combine(c2.x); h.combine(c2.y) }
}

/// The movements. Always asked for through `animation(_:reduceMotion:)`, which gives none while the person has Reduce motion on.
public enum MotionScale: String, CaseIterable, Sendable {
    /// A key pressed, a choice moving over.
    case quick
    /// A thing appearing, a value changing.
    case standard
    /// A panel or a card changing its shape.
    case slow

    /// Ease out.
    public var curve: MotionCurve {
        MotionCurve(duration: self == .quick ? 0.12 : self == .standard ? 0.2 : 0.32, c1: CGPoint(x: 0, y: 0), c2: CGPoint(x: 0.58, y: 1))
    }

    /// The movement for `step`, or nil (change at once) with Reduce motion.
    public static func animation(_ step: MotionScale, reduceMotion: Bool) -> MotionCurve? { reduceMotion ? nil : step.curve }
}
