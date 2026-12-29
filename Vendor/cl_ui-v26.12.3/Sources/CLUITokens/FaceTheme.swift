// What each part of a face is drawn with, as values. A SwiftUI view reads `theme.text` and the like (CLUI adds them as `Color`s); an
// AppKit drawing reads the same colours from `theme.ink`.

import CoreGraphics
import Foundation

/// The colours things are printed and lit in on one face.
public struct FaceInk: Hashable, Sendable {
    public var text: TokenColor
    public var soft: TokenColor
    public var muted: TokenColor
    public var faint: TokenColor
    /// Printed uppercase labels.
    public var print: TokenColor
    /// An engraved line's dark part, and its light lip.
    public var rule: TokenColor
    public var ruleHi: TokenColor
    /// The outline that parts a control or a window from its plate, where the face draws one.
    public var hairline: TokenColor
    public var link: TokenColor
    public var caution: TokenColor
    public var danger: TokenColor
    public var ok: TokenColor
    public var levelGrey: TokenColor
    public var levelGreen: TokenColor
    public var levelAmber: TokenColor
    public var levelRed: TokenColor
    public var levelCrimson: TokenColor
    public var trackLegend: TokenColor
    /// An unlit meter segment.
    public var segOff: TokenColor
    /// Legends on keys, and the shadow that seats them.
    public var legend: TokenColor
    public var legendShadow: TokenColor
    public var pageLegend: TokenColor
    public var primaryLegend: TokenColor
    /// An LED that isn't lit, and the ring round every LED (clear but in Increased Contrast).
    public var ledOff: TokenColor
    public var ledRing: TokenColor
    public var displayText: TokenColor
    /// Menus and fields stay dark recesses in every face.
    public var menuFill: TokenColor
    public var menuText: TokenColor
    public var menuPrompt: TokenColor
    /// The keyboard focus: a ring round the control, and the halo that parts them.
    public var focusRing: TokenColor
    public var focusHalo: TokenColor

    /// A level's colour for text on this face.
    public func level(_ tone: LevelTone) -> TokenColor {
        switch tone {
        case .grey: return levelGrey
        case .green: return levelGreen
        case .amber: return levelAmber
        case .red: return levelRed
        case .crimson: return levelCrimson
        }
    }
}

/// The colours of lights: the same on every face.
public enum LampInk {
    /// The orange LED and strip.
    public static let led = TokenColor(red: 1, green: 122 / 255, blue: 61 / 255)
    /// A switch that is on.
    public static let ledOn = TokenColor(red: 74 / 255, green: 222 / 255, blue: 128 / 255)
    /// Waiting on something (a sign-in under way, an expired one).
    public static let ledAmber = TokenColor(red: 1, green: 178 / 255, blue: 74 / 255)
    /// Turning something off, or a change that failed.
    public static let ledRed = TokenColor(red: 1, green: 86 / 255, blue: 86 / 255)
    /// The display's own print, lit full.
    public static let mint = TokenColor(red: 127 / 255, green: 249 / 255, blue: 234 / 255)
}

/// One face's look. Every view reads it from the environment, so a copy is small: the tokens themselves (some 6 KB) are behind one
/// reference, shared by all copies of a face and copied only when one is changed. Held inline, they were copied field by field into
/// every view's code and made the library five times its size.
public struct FaceTheme: Hashable, Sendable {
    public let face: Face
    /// Drawn for Increased Contrast: every hairline and outline at 32% or more, no brushing behind text, text at 4.5:1 or more and
    /// controls at 3:1 or more against what they sit on.
    public let highContrast: Bool
    /// False for the default value outside a window with a face (the Dock icons' panels keep their own look).
    public var active = true
    public var light: Bool { face.isLight }

    private final class Store: Sendable {
        let parts: FaceParts
        init(_ parts: FaceParts) { self.parts = parts }
    }
    private var store: Store
    private var parts: FaceParts {
        get { store.parts }
        set { store = Store(newValue) }
    }

    public var ink: FaceInk { get { store.parts.ink } set { parts.ink = newValue } }

    // surfaces
    public var chassis: Finish { get { store.parts.chassis } set { parts.chassis = newValue } }
    public var module: Finish { get { store.parts.module } set { parts.module = newValue } }
    public var moduleRadius: CGFloat { get { store.parts.moduleRadius } set { parts.moduleRadius = newValue } }
    /// Key strips and the profile strip.
    public var strip: Surface { get { store.parts.strip } set { parts.strip = newValue } }
    /// Content windows inside a module.
    public var win: Well { get { store.parts.win } set { parts.win = newValue } }
    public var chart: Well { get { store.parts.chart } set { parts.chart = newValue } }
    public var track: Well { get { store.parts.track } set { parts.track = newValue } }

    // keys
    public var key: Finish { get { store.parts.key } set { parts.key = newValue } }
    public var keyDown: Finish { get { store.parts.keyDown } set { parts.keyDown = newValue } }
    public var legendShadowY: CGFloat { get { store.parts.legendShadowY } set { parts.legendShadowY = newValue } }
    public var pageKey: Finish { get { store.parts.pageKey } set { parts.pageKey = newValue } }
    public var pageKeyDown: Finish { get { store.parts.pageKeyDown } set { parts.pageKeyDown = newValue } }
    public var primary: Finish { get { store.parts.primary } set { parts.primary = newValue } }

    // display windows
    public var display: Well { get { store.parts.display } set { parts.display = newValue } }
    public var displayGlow: Bool { get { store.parts.displayGlow } set { parts.displayGlow = newValue } }
    public var displaySheen: Bool { get { store.parts.displaySheen } set { parts.displaySheen = newValue } }

    private init(_ face: Face, highContrast: Bool) {
        self.face = face; self.highContrast = highContrast
        var p = FaceParts.normal(face)
        if highContrast { p.raiseContrast() }
        store = Store(p)
    }

    public static func == (a: FaceTheme, b: FaceTheme) -> Bool {
        a.face == b.face && a.highContrast == b.highContrast && a.active == b.active && (a.store === b.store || a.store.parts == b.store.parts)
    }
    /// (the face, its contrast and `active` alone: themes that differ only in a changed token are told apart by ==)
    public func hash(into h: inout Hasher) { h.combine(face); h.combine(highContrast); h.combine(active) }

    private static let normals = Face.allCases.map { FaceTheme($0, highContrast: false) }
    private static let strong = Face.allCases.map { FaceTheme($0, highContrast: true) }

    public static let std = FaceTheme.of(.std)

    /// A face's tokens. `highContrast`: the person has Increase contrast on (SwiftUI's `colorSchemeContrast`, AppKit's
    /// `accessibilityDisplayShouldIncreaseContrast`); the caller reads it, a token never does.
    public static func of(_ face: Face, highContrast: Bool = false) -> FaceTheme {
        (highContrast ? strong : normals).first { $0.face == face }!     // (one of each, made once)
    }
}

/// Everything a face is drawn with.
struct FaceParts: Hashable, Sendable {
    let face: Face
    var light: Bool { face.isLight }
    var ink: FaceInk
    var chassis: Finish
    var module: Finish
    var moduleRadius: CGFloat
    var strip: Surface
    var win: Well
    var chart: Well
    var track: Well
    var key: Finish
    var keyDown: Finish
    var legendShadowY: CGFloat
    var pageKey: Finish
    var pageKeyDown: Finish
    var primary: Finish
    var display: Well
    var displayGlow: Bool
    var displaySheen: Bool

    static func normal(_ face: Face) -> FaceParts {
        let gunmetal = Finish(stops: Finish.stops((0x74746f, 0), (0x52524e, 1)), grain: GrainSpec(vertical: true, hi: 0.06, lo: 0.06),
                              hi: .white(0.28), lo: .black(0.35), ring: .hex(0x2e2e2c), edge: .hex(0x121211),
                              shadow: .black(0.45), shadowRadius: 3.5, shadowY: 3)
        var gunmetalDown = gunmetal
        gunmetalDown.stops = Finish.stops((0x6a6a65, 0), (0x4a4a46, 1)); gunmetalDown.grain = GrainSpec(vertical: true, hi: 0.05, lo: 0.06)
        gunmetalDown.hi = .white(0.2); gunmetalDown.lo = .black(0.3); gunmetalDown.shadowRadius = 2; gunmetalDown.shadowY = 2
        let anodised = Finish(stops: Finish.stops((0x3b3b3e, 0), (0x1d1d1f, 1)), grain: GrainSpec(vertical: true, hi: 0.035, lo: 0.05),
                              hi: .white(0.14), lo: .black(0.6), ring: .black, edge: .black,
                              shadow: .black(0.5), shadowRadius: 3.5, shadowY: 3)
        var anodisedDown = anodised
        anodisedDown.hi = .white(0.08); anodisedDown.shadowRadius = 2; anodisedDown.shadowY = 2
        let aluLight = Finish(stops: Finish.stops((0xe4e4e0, 0), (0xbdbdb8, 1)), grain: GrainSpec(vertical: true, hi: 0.12, lo: 0.035),
                              hi: .white(0.8), lo: .black(0.25), ring: .hex(0x1a1a1a), edge: .hex(0x111111),
                              shadow: .black(0.35), shadowRadius: 3, shadowY: 2)
        let darkWin = Well(stops: Well.flat(.black(0.27)))
        let darkDisplay = Well(stops: Finish.stops((0x030607, 0), (0x0a1113, 0.7), (0x0c1517, 1)), inner: .black(0.9), innerRadius: 1.5, innerY: 1,
                               ring: .white(0.035), outerRing: .black(0.55), lip: .white(0.07))
        let raisedStrip = Finish(stops: Finish.stops((0x3a3a3d, 0), (0x2c2c2f, 1)), grain: GrainSpec(vertical: true, hi: 0.028, lo: 0.035),
                                 hi: .white(0.1), lo: .black(0.4), ring: .hex(0x0b0b0c), shadow: .black(0.3), shadowRadius: 6, shadowY: 4)

        var t = FaceParts(
            face: face,
            ink: FaceInk(
                text: .hex(0xececee), soft: .hex(0xececee, 0.82), muted: .hex(0x9a9aa0), faint: .hex(0x929298),
                print: .white(0.5), rule: .black(0.45), ruleHi: .white(0.035), hairline: .black(0.5),
                link: .hex(0xe8a07f), caution: .hex(0xf59e0b), danger: .hex(0xf87171), ok: .hex(0x22c55e),
                // (grey, red and crimson a step lighter than the palette's fills: as words they need 4.5:1 on the plate)
                levelGrey: .hex(0x8d95a3), levelGreen: LevelPalette.color(.green), levelAmber: LevelPalette.color(.amber),
                levelRed: .hex(0xfa6464), levelCrimson: .hex(0xff5c85),
                trackLegend: .hex(0x9a9aa0), segOff: .black(0.38),
                legend: .hex(0xfcfcfb), legendShadow: .black(0.35), pageLegend: .hex(0xe9e9e9), primaryLegend: .hex(0x232323),
                ledOff: .hex(0x3a3532), ledRing: .clear, displayText: LampInk.mint,
                menuFill: .hex(0x121315), menuText: .hex(0xececee), menuPrompt: .white(0.48),
                focusRing: .white, focusHalo: .black(0.9)),
            chassis: Finish(stops: Finish.stops((0x232325, 0), (0x1b1b1d, 0.3), (0x19191b, 1)), grain: GrainSpec(vertical: true, hi: 0.028, lo: 0.035)),
            module: Finish(stops: Finish.stops((0x29292b, 0), (0x222224, 1)), grain: GrainSpec(vertical: true, hi: 0.028, lo: 0.035),
                           hi: .white(0.07), lo: .black(0.35), ring: .hex(0x0c0c0d), shadow: .black(0.25), shadowRadius: 6, shadowY: 4),
            moduleRadius: 10,
            strip: .raised(raisedStrip),
            win: darkWin,
            chart: Well(stops: Well.flat(.hex(0x0e1011))),
            track: Well(stops: Well.flat(.black(0.3)), inner: .black(0.7)),
            key: gunmetal, keyDown: gunmetalDown, legendShadowY: -1,
            pageKey: anodised, pageKeyDown: anodisedDown, primary: aluLight,
            display: darkDisplay, displayGlow: true, displaySheen: true)

        switch face {
        case .std:
            break
        case .black:
            t.ink.print = .white(0.62)
            t.chassis = Finish(stops: Finish.stops((0x1d1d1f, 0), (0x141416, 0.4), (0x111113, 1)), grain: GrainSpec(vertical: false, hi: 0.025, lo: 0.05))
            t.module = Finish(stops: Finish.stops((0x2b2b2d, 0), (0x1e1e20, 0.6), (0x19191b, 1)), grain: GrainSpec(vertical: false, hi: 0.035, lo: 0.05),
                              hi: .white(0.14), lo: .black(0.6), ring: .hex(0x050505), shadow: .black(0.4), shadowRadius: 8, shadowY: 6)
            t.moduleRadius = 4
            t.strip = .recessed(Well(stops: Finish.stops((0x19191b, 0), (0x121214, 1)), grain: GrainSpec(vertical: false, hi: 0.03, lo: 0.05),
                                     inner: .black(0.75), innerRadius: 1.5, innerY: 1, ring: .black(0.5), lip: .white(0.07)))
            t.win = Well(stops: Well.flat(.black(0.2)), inner: .black(0.55), innerRadius: 1, innerY: 1, ring: .white(0.04), lip: .white(0.06))
            t.chart = t.win
        case .silver:
            // every ink of words reaches 4.5:1 on the darkest thing it is printed on, the chassis' foot (#b9bbbc)
            t.ink.text = .hex(0x1c1c1e); t.ink.soft = .hex(0x2c2c2f); t.ink.muted = .hex(0x46464b); t.ink.faint = .hex(0x4a4a4f)
            t.ink.print = .hex(0x141414, 0.68); t.ink.rule = .black(0.22); t.ink.ruleHi = .white(0.45); t.ink.hairline = .black(0.35)
            t.ink.link = .hex(0x7c3210); t.ink.caution = .hex(0x6e3e00); t.ink.danger = .hex(0x911b12); t.ink.ok = .hex(0x0b5529)
            t.ink.levelGrey = .hex(0x454a54); t.ink.levelGreen = .hex(0x0c5528); t.ink.levelAmber = .hex(0x733b00)
            t.ink.levelRed = .hex(0x911a10)
            t.ink.levelCrimson = .hex(0x8c0f34)   // bluish beside levelRed
            t.chassis = Finish(stops: Finish.stops((0xd0d2d3, 0), (0xc2c4c5, 0.45), (0xb9bbbc, 1)), grain: GrainSpec(vertical: false, hi: 0.2, lo: 0.025))
            t.module = Finish(stops: Finish.stops((0xe0e2e3, 0), (0xd0d2d3, 0.55), (0xc6c8c9, 1)), grain: GrainSpec(vertical: false, hi: 0.24, lo: 0.025),
                              hi: .white(0.95), lo: .black(0.18), ring: .black(0.32), shadow: .black(0.16), shadowRadius: 5, shadowY: 3)
            t.moduleRadius = 4
            let silverRecess = Well(stops: Finish.stops((0xa9a9a4, 0), (0xb9b9b4, 1)), grain: GrainSpec(vertical: false, hi: 0.14, lo: 0.03),
                                    inner: .black(0.35), innerRadius: 1.5, innerY: 1, ring: .black(0.12), lip: .white(0.6))
            t.strip = .recessed(silverRecess)
            t.track = silverRecess
            t.ink.trackLegend = .hex(0x3e3e42)
            t.win = Well(stops: Finish.stops((0xf6f7f8, 0), (0xeceef0, 1)), inner: .black(0.12), innerRadius: 2.5, innerY: 3,
                         ring: .black(0.16), lip: .white(0.7))
            t.chart = t.win
            t.ink.segOff = .black(0.11)
            let silver = Finish(stops: Finish.stops((0xededeb, 0), (0xc8c8c3, 1)), grain: GrainSpec(vertical: true, hi: 0.14, lo: 0.03),
                                hi: .white(0.95), lo: .black(0.18), ring: .hex(0x6d6d69), edge: .hex(0x4c4c49),
                                shadow: .black(0.22), shadowRadius: 3, shadowY: 3)
            var silverDown = silver
            silverDown.stops = Finish.stops((0xdadad6, 0), (0xbababa, 1)); silverDown.grain = GrainSpec(vertical: true, hi: 0.12, lo: 0.03)
            silverDown.hi = .white(0.6); silverDown.lo = .black(0.15); silverDown.shadow = .clear
            t.key = silver; t.keyDown = silverDown
            t.ink.legend = .hex(0x232323); t.ink.legendShadow = .white(0.55); t.legendShadowY = 1
            t.pageKey = silver; t.pageKeyDown = silverDown; t.ink.pageLegend = .hex(0x232323)
            t.ink.ledOff = .hex(0x8c8c88)
            t.display = Well(stops: Finish.stops((0xfbfcfc, 0), (0xeef0f1, 1)), inner: .black(0.14), innerRadius: 2, innerY: 2,
                             ring: .black(0.2), lip: .white(0.7))
            t.ink.displayText = .hex(0x1c1e20)
            t.displayGlow = false
            t.displaySheen = false
            t.ink.menuFill = .hex(0x141517)
            t.ink.focusRing = .hex(0x003a9b); t.ink.focusHalo = .white(0.95)
        }
        return t
    }
}

// MARK: - Increased Contrast

extension FaceParts {
    /// The same face with stronger outlines, plain plates and darker (on Silver) or lighter print.
    mutating func raiseContrast() {
        let line: TokenColor = light ? .black(0.62) : .white(0.5)
        ink.hairline = line
        ink.rule = line; ink.ruleHi = .clear
        ink.legendShadow = .clear
        ink.levelGrey = LevelPalette.highContrast(.grey, light: light)
        ink.levelGreen = LevelPalette.highContrast(.green, light: light)
        ink.levelAmber = LevelPalette.highContrast(.amber, light: light)
        ink.levelRed = LevelPalette.highContrast(.red, light: light)
        ink.levelCrimson = LevelPalette.highContrast(.crimson, light: light)
        ink.menuText = .white; ink.menuPrompt = .white(0.72)
        displayGlow = false; displaySheen = false

        func plate(_ stops: [GradientStop], _ from: Finish, ring: TokenColor, edge: TokenColor? = nil) -> Finish {
            var f = from
            f.stops = stops; f.grain = nil; f.ring = ring
            if from.edge != nil { f.edge = edge ?? ring }
            f.hi = light ? .white(0.9) : .white(0.12); f.lo = light ? .clear : .black(0.35)
            return f
        }
        func recess(_ c: UInt32) -> Well {
            Well(stops: Well.flat(.hex(c)), inner: .clear, ring: line, lip: .clear)
        }

        if light {
            ink.text = .black; ink.soft = .hex(0x111113); ink.muted = .hex(0x2a2a2e); ink.faint = .hex(0x36363b)
            ink.print = .hex(0x1a1a1c); ink.link = .hex(0x6e2a0a)
            ink.caution = .hex(0x5c3300); ink.danger = .hex(0x8a1109); ink.ok = .hex(0x07461f)
            ink.trackLegend = .hex(0x1c1c1e); ink.segOff = .black(0.16)
            ink.legend = .black; ink.pageLegend = .black; ink.primaryLegend = .black
            ink.ledOff = .hex(0x2a2725); ink.ledRing = .hex(0x2a2725)
            ink.displayText = .black
            chassis = plate(Finish.stops((0xdcdddf, 0), (0xcfd0d2, 1)), chassis, ring: line)
            module = plate(Finish.stops((0xf2f3f4, 0), (0xe4e5e6, 1)), module, ring: .hex(0x5a5a5e))
            strip = .recessed(recess(0xd8d8d5)); track = recess(0xd8d8d5)
            win = recess(0xffffff); chart = win; display = recess(0xffffff)
            key = plate(Finish.stops((0xffffff, 0), (0xe6e6e3, 1)), key, ring: .hex(0x3c3c3a), edge: .hex(0x2a2a28))
            keyDown = plate(Finish.stops((0xc6c6c2, 0), (0xb4b4b0, 1)), keyDown, ring: .hex(0x2a2a28), edge: .hex(0x1a1a18))
            pageKey = key; pageKeyDown = keyDown
            primary = plate(Finish.stops((0xffffff, 0), (0xe6e6e3, 1)), primary, ring: .black, edge: .black)
        } else {
            ink.text = .white; ink.soft = .hex(0xf4f4f6); ink.muted = .hex(0xcdcdd3); ink.faint = .hex(0xb8b8bf)
            ink.print = .hex(0xe0e0e4); ink.link = .hex(0xffb796)
            ink.caution = .hex(0xffc04d); ink.danger = .hex(0xffa0a0); ink.ok = .hex(0x5be08c)
            ink.trackLegend = .hex(0xd6d6db); ink.segOff = .white(0.14)
            ink.legend = .white; ink.pageLegend = .white; ink.primaryLegend = .black
            ink.ledOff = .hex(0x141210); ink.ledRing = .hex(0xd0d0cc)
            chassis = plate(face == .black ? Finish.stops((0x0f0f10, 0), (0x060607, 1)) : Finish.stops((0x1b1b1d, 0), (0x151517, 1)), chassis, ring: line)
            module = plate(face == .black ? Finish.stops((0x1a1a1c, 0), (0x101012, 1)) : Finish.stops((0x262628, 0), (0x1e1e20, 1)), module, ring: .hex(0x98989d))
            strip = .recessed(recess(0x0b0b0c)); track = recess(0x0b0b0c)
            win = recess(0x0b0b0c); chart = win; display = recess(0x000000)
            key = plate(Finish.stops((0x4a4a47, 0), (0x343432, 1)), key, ring: .hex(0xb0b0ac), edge: .hex(0x9a9a96))
            keyDown = plate(Finish.stops((0x2c2c2a, 0), (0x1e1e1d, 1)), keyDown, ring: .hex(0xd0d0cc), edge: .hex(0xb0b0ac))
            pageKey = plate(Finish.stops((0x323235, 0), (0x1a1a1d, 1)), pageKey, ring: .hex(0xa4a4aa), edge: .hex(0x909096))
            pageKeyDown = plate(Finish.stops((0x1c1c1e, 0), (0x101012, 1)), pageKeyDown, ring: .hex(0xd0d0d4), edge: .hex(0xa4a4aa))
            primary = plate(Finish.stops((0xffffff, 0), (0xdcdcd8, 1)), primary, ring: .white, edge: .hex(0xb0b0ac))
        }
    }
}
