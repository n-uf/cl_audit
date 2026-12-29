// The tokens as SwiftUI reads them: each ink as a `Color`, each gradient as its stops, and the face in the environment.

import AppKit
import CLUITokens
import SwiftUI

// MARK: - Colours

extension TokenColor {
    public var color: Color {
        Color(space == .displayP3 ? .displayP3 : .sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
    /// A SwiftUI colour as a token (as it is now: a dynamic one resolves).
    public init(_ c: Color) { self.init(NSColor(c)) }
}

extension Color {
    /// 0xRRGGBB in sRGB.
    public static func hex(_ v: UInt32, _ a: Double = 1) -> Color { TokenColor.hex(v, a).color }
    public static func white(_ a: Double) -> Color { Color.white.opacity(a) }
    public static func black(_ a: Double) -> Color { Color.black.opacity(a) }
}

extension Array where Element == GradientStop {
    /// The stops a SwiftUI gradient takes.
    public var gradient: [Gradient.Stop] { map { .init(color: $0.color.color, location: $0.location) } }
}

extension Well {
    /// A flat fill of a SwiftUI colour (`face.menuFill`); a literal takes the token's own `flat`.
    @_disfavoredOverload
    public static func flat(_ c: Color) -> [GradientStop] { flat(TokenColor(c)) }
}

// MARK: - The face's inks, as colours

extension FaceTheme {
    public var text: Color { get { ink.text.color } set { ink.text = TokenColor(newValue) } }
    public var soft: Color { get { ink.soft.color } set { ink.soft = TokenColor(newValue) } }
    public var muted: Color { get { ink.muted.color } set { ink.muted = TokenColor(newValue) } }
    public var faint: Color { get { ink.faint.color } set { ink.faint = TokenColor(newValue) } }
    /// Printed uppercase labels.
    public var print: Color { get { ink.print.color } set { ink.print = TokenColor(newValue) } }
    /// An engraved line's dark part, and its light lip.
    public var rule: Color { get { ink.rule.color } set { ink.rule = TokenColor(newValue) } }
    public var ruleHi: Color { get { ink.ruleHi.color } set { ink.ruleHi = TokenColor(newValue) } }
    /// The outline that parts a control from its plate.
    public var hairline: Color { ink.hairline.color }
    public var link: Color { get { ink.link.color } set { ink.link = TokenColor(newValue) } }
    public var caution: Color { get { ink.caution.color } set { ink.caution = TokenColor(newValue) } }
    public var danger: Color { get { ink.danger.color } set { ink.danger = TokenColor(newValue) } }
    public var ok: Color { get { ink.ok.color } set { ink.ok = TokenColor(newValue) } }
    public var levelGreen: Color { get { ink.levelGreen.color } set { ink.levelGreen = TokenColor(newValue) } }
    public var levelAmber: Color { get { ink.levelAmber.color } set { ink.levelAmber = TokenColor(newValue) } }
    public var levelRed: Color { get { ink.levelRed.color } set { ink.levelRed = TokenColor(newValue) } }
    public var levelCrimson: Color { get { ink.levelCrimson.color } set { ink.levelCrimson = TokenColor(newValue) } }
    public var trackLegend: Color { get { ink.trackLegend.color } set { ink.trackLegend = TokenColor(newValue) } }
    public var segOff: Color { get { ink.segOff.color } set { ink.segOff = TokenColor(newValue) } }
    public var legend: Color { get { ink.legend.color } set { ink.legend = TokenColor(newValue) } }
    public var legendShadow: Color { get { ink.legendShadow.color } set { ink.legendShadow = TokenColor(newValue) } }
    public var pageLegend: Color { get { ink.pageLegend.color } set { ink.pageLegend = TokenColor(newValue) } }
    public var ledOff: Color { get { ink.ledOff.color } set { ink.ledOff = TokenColor(newValue) } }
    public var displayText: Color { get { ink.displayText.color } set { ink.displayText = TokenColor(newValue) } }
    /// Menus stay dark recesses in every face.
    public var menuFill: Color { get { ink.menuFill.color } set { ink.menuFill = TokenColor(newValue) } }

    /// The orange LED and strip.
    public static let led = LampInk.led.color
    /// A switch that is on.
    public static let ledOn = LampInk.ledOn.color
    /// The display's own print, lit full: switching, and the account switched to.
    public static let mint = LampInk.mint.color
    public static let glow = LampInk.mint.color
    /// The amber of an LED waiting on something (a sign-in under way, an expired one).
    public static let ledAmber = LampInk.ledAmber.color
    /// The red of an LED turning something off, or of a change that failed.
    public static let ledRed = LampInk.ledRed.color
    /// The colour a switch's LED pulses in while it changes: green turning on, red turning off.
    public static func changing(to on: Bool) -> Color { on ? ledOn : ledRed }

    /// A level's colour for text: the face's ink, which reads on its plates (stronger in Increased Contrast); outside a window
    /// with a face, LevelInk's. (An app maps its usage levels to a tone.)
    public func levelColor(_ tone: LevelTone) -> Color {
        guard highContrast || active else { return LevelPalette.color(tone).color }
        return ink.level(tone).color
    }

    /// An unlit meter segment or an empty bar: sunk into the plate (outside the window: the panels' own grey).
    public var meterOff: AnyShapeStyle {
        if highContrast { return AnyShapeStyle(segOff) }
        return active ? AnyShapeStyle(segOff.shadow(.inner(color: .black(light ? 0.12 : 0.5), radius: 0.6, y: 0.6)))
                      : AnyShapeStyle(Color.primary.opacity(0.1))
    }

    /// The dark recess of a menu or a field.
    var menuWell: Well {
        Well(stops: Well.flat(ink.menuFill), inner: .black(0.75), ring: highContrast ? ink.hairline.opacity(light ? 0 : 1) : nil,
             lip: highContrast ? .clear : light ? .white(0.6) : .white(0.05))
    }
}

// MARK: - Movement

extension Animation {
    /// A token's movement.
    public init(_ c: MotionCurve) { self = .timingCurve(c.c1.x, c.c1.y, c.c2.x, c.c2.y, duration: c.duration) }
}

extension FaceTheme {
    /// The one way a part of the look moves: the scale's movement, or nil (change at once) with Reduce motion.
    public func animation(_ step: MotionScale, reduceMotion: Bool) -> Animation? {
        MotionScale.animation(step, reduceMotion: reduceMotion).map { Animation($0) }
    }
}

extension View {
    /// With Reduce motion (`still`) nothing inside moves or fades, not even when the app makes the change in a `withAnimation` of its
    /// own, which `animation(_:reduceMotion:)` can't see.
    func motionless(_ still: Bool) -> some View {
        transaction { if still { $0.animation = nil; $0.disablesAnimations = true } }
    }
}

// MARK: - Environment

private struct FaceKey: EnvironmentKey {
    static let defaultValue: FaceTheme = { var t = FaceTheme.of(.std); t.active = false; return t }()
}

extension EnvironmentValues {
    public var face: FaceTheme {
        get { self[FaceKey.self] }
        set { self[FaceKey.self] = newValue }
    }
}

private struct FaceModifier: ViewModifier {
    let face: Face
    let highContrast: Bool?
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content
            .environment(\.face, FaceTheme.of(face, highContrast: highContrast ?? (contrast == .increased)))
            .environment(\.colorScheme, face.isLight ? .light : .dark)
    }
}

extension View {
    /// The chosen face for everything inside, and the matching light or dark scheme. `highContrast`: nil follows the person's
    /// Increase contrast setting; a check or a picture sets it.
    public func face(_ f: Face, highContrast: Bool? = nil) -> some View { modifier(FaceModifier(face: f, highContrast: highContrast)) }
}
