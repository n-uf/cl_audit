// Faces: the window's front-panel faceplates, as on the home site (Settings ▸ General ▸ Face).
//   Std     a dark brushed chassis, graphite modules, gunmetal keys, cyan display windows
//   Black   the same parts on a black anodised plate with a horizontal hairline; chamfered modules, sunken key strips
//   Silver  a light brushed silver plate with dark printing, silver keys, white-lit display windows; the window
//           takes the Mac's light appearance
// Views read the chosen face from the environment (`\.face`). The Dock icons and their panels keep their own look.
// The look only (the shared UI design's cl_ui): SwiftUI and AppKit, nothing of the kit's or the app's. The app's own
// pieces sit beside it: FacePrefs (the chosen face, a preference: FacePrefs.swift), ProfileLED (a profile's light:
// ProfileLED.swift), and the level adapter (ProfileCore's Level to LevelTone) and the address stand-ins (FacesApp.swift).

import AppKit
import SwiftUI

public enum Face: String, CaseIterable, Identifiable {
    case std, black, silver
    public var id: String { rawValue }
    public var title: String { self == .std ? "Std" : self == .black ? "Black" : "Silver" }
    public var isLight: Bool { self == .silver }
    public var appearance: NSAppearance? { NSAppearance(named: isLight ? .aqua : .darkAqua) }
    public var theme: FaceTheme { FaceTheme.of(self) }
}

// MARK: - Tokens

/// The five level colours, as tokens: what a usage level is drawn in (green, amber, red, crimson in Display P3, and grey for
/// none). Painter keeps its own copy, since the Dock tile plug-in compiles it and links none of this; a check keeps the two
/// equal.
public enum LevelInk {
    public static let green = NSColor(srgbRed: 0x22/255, green: 0xc5/255, blue: 0x5e/255, alpha: 1)
    public static let amber = NSColor(srgbRed: 0xf5/255, green: 0x9e/255, blue: 0x0b/255, alpha: 1)
    public static let red = NSColor(srgbRed: 0xef/255, green: 0x44/255, blue: 0x44/255, alpha: 1)
    public static let crimson = NSColor(displayP3Red: 0xeb/255, green: 0x44/255, blue: 0x5b/255, alpha: 1)
    public static let grey = NSColor(srgbRed: 0x6b/255, green: 0x72/255, blue: 0x80/255, alpha: 1)

    /// A tone's colour.
    public static func color(_ t: LevelTone) -> NSColor {
        switch t {
        case .grey: return grey
        case .green: return green
        case .amber: return amber
        case .red: return red
        case .crimson: return crimson
        }
    }
}

/// A level as the look draws it: grey (no level), green, amber, red or crimson (the app maps its own levels to these). Not
/// `none`: a `.none` would be ambiguous with Optional's beside an app's `levelColor(_ p: Double?)`.
public enum LevelTone { case grey, green, amber, red, crimson }

extension Color {
    /// 0xRRGGBB in sRGB.
    public static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, opacity: a)
    }
    public static func white(_ a: Double) -> Color { Color.white.opacity(a) }
    public static func black(_ a: Double) -> Color { Color.black.opacity(a) }
}

/// Fine brushing: alternating 1 pt light and dark lines.
public struct GrainSpec: Hashable {
    public var vertical: Bool
    public var hi: Double
    public var lo: Double

    public init(vertical: Bool, hi: Double, lo: Double) {
        self.vertical = vertical; self.hi = hi; self.lo = lo
    }
}

/// A raised surface: a top-to-bottom gradient, brushing, a bevel (light top edge, dark bottom edge), an outline,
/// a hard bottom edge (keys) and a drop shadow.
public struct Finish {
    public var stops: [Gradient.Stop]
    public var grain: GrainSpec? = nil
    public var hi: Color = .clear
    public var lo: Color = .clear
    public var ring: Color? = nil
    public var edge: Color? = nil
    public var shadow: Color = .clear
    public var shadowRadius: CGFloat = 0
    public var shadowY: CGFloat = 0

    public init(stops: [Gradient.Stop], grain: GrainSpec? = nil, hi: Color = .clear, lo: Color = .clear, ring: Color? = nil,
                edge: Color? = nil, shadow: Color = .clear, shadowRadius: CGFloat = 0, shadowY: CGFloat = 0) {
        self.stops = stops; self.grain = grain; self.hi = hi; self.lo = lo; self.ring = ring; self.edge = edge
        self.shadow = shadow; self.shadowRadius = shadowRadius; self.shadowY = shadowY
    }

    public static func stops(_ c: (UInt32, Double)...) -> [Gradient.Stop] { c.map { .init(color: .hex($0.0), location: $0.1) } }
}

/// A recess in the plate: its fill, an inner shadow, an inner outline and a light lip under it.
public struct Well {
    public var stops: [Gradient.Stop]
    public var grain: GrainSpec? = nil
    public var inner: Color = .black(0.75)
    public var innerRadius: CGFloat = 1.5
    public var innerY: CGFloat = 1
    public var ring: Color? = nil        // inside the edge
    public var outerRing: Color? = nil   // around it
    public var lip: Color = .white(0.05)

    public init(stops: [Gradient.Stop], grain: GrainSpec? = nil, inner: Color = .black(0.75), innerRadius: CGFloat = 1.5,
                innerY: CGFloat = 1, ring: Color? = nil, outerRing: Color? = nil, lip: Color = .white(0.05)) {
        self.stops = stops; self.grain = grain; self.inner = inner; self.innerRadius = innerRadius; self.innerY = innerY
        self.ring = ring; self.outerRing = outerRing; self.lip = lip
    }

    public static func flat(_ c: Color) -> [Gradient.Stop] { [.init(color: c, location: 0), .init(color: c, location: 1)] }
}

public enum Surface {
    case raised(Finish)
    case recessed(Well)
}

public struct FaceTheme {
    public let face: Face
    /// False for the default value outside the cl_audit window (the Dock icons' panels keep their own look).
    public var active = true
    public var light: Bool { face.isLight }

    // printing
    public var text: Color
    public var soft: Color
    public var muted: Color
    public var faint: Color
    public var print: Color           // printed uppercase labels
    public var rule: Color            // engraved line, dark part
    public var ruleHi: Color          // and its light lip
    public var link: Color
    public var caution: Color
    public var danger: Color
    public var ok: Color
    public var levelGreen: Color
    public var levelAmber: Color
    public var levelRed: Color
    public var levelCrimson: Color

    // surfaces
    public var chassis: Finish
    public var module: Finish
    public var moduleRadius: CGFloat
    public var strip: Surface         // key strips and the profile strip
    public var win: Well              // content windows inside a module
    public var chart: Well
    public var track: Well
    public var trackLegend: Color
    public var segOff: Color

    // keys
    public var key: Finish
    public var keyDown: Finish
    public var legend: Color
    public var legendShadow: Color
    public var legendShadowY: CGFloat
    public var pageKey: Finish
    public var pageKeyDown: Finish
    public var pageLegend: Color
    public var primary: Finish
    public var ledOff: Color

    // display windows
    public var display: Well
    public var displayText: Color
    public var displayGlow: Bool
    public var displaySheen: Bool

    // menus stay dark recesses in every face
    public var menuFill: Color

    public static let led = Color(.sRGB, red: 1, green: 122 / 255, blue: 61 / 255, opacity: 1)          // the orange LED / strip
    public static let ledOn = Color(.sRGB, red: 74 / 255, green: 222 / 255, blue: 128 / 255, opacity: 1) // a switch that is on
    /// The display's own print, lit full: switching, and the account switched to.
    public static let mint = Color(.sRGB, red: 127 / 255, green: 249 / 255, blue: 234 / 255, opacity: 1)
    public static let glow = Color(.sRGB, red: 127 / 255, green: 249 / 255, blue: 234 / 255, opacity: 1)

    public static let std = FaceTheme.of(.std)

    public static func of(_ face: Face) -> FaceTheme {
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

        var t = FaceTheme(
            face: face,
            text: .hex(0xececee), soft: .hex(0xececee, 0.82), muted: .hex(0x9a9aa0), faint: .hex(0x6e6e74),
            print: .white(0.5), rule: .black(0.45), ruleHi: .white(0.035),
            link: .hex(0xe8a07f), caution: .hex(0xf59e0b), danger: .hex(0xf87171), ok: .hex(0x22c55e),
            levelGreen: Color(nsColor: LevelInk.green), levelAmber: Color(nsColor: LevelInk.amber), levelRed: Color(nsColor: LevelInk.red),
            levelCrimson: Color(nsColor: LevelInk.crimson),
            chassis: Finish(stops: Finish.stops((0x232325, 0), (0x1b1b1d, 0.3), (0x19191b, 1)), grain: GrainSpec(vertical: true, hi: 0.028, lo: 0.035)),
            module: Finish(stops: Finish.stops((0x29292b, 0), (0x222224, 1)), grain: GrainSpec(vertical: true, hi: 0.028, lo: 0.035),
                           hi: .white(0.07), lo: .black(0.35), ring: .hex(0x0c0c0d), shadow: .black(0.25), shadowRadius: 6, shadowY: 4),
            moduleRadius: 10,
            strip: .raised(raisedStrip),
            win: darkWin,
            chart: Well(stops: Well.flat(.hex(0x0e1011))),
            track: Well(stops: Well.flat(.black(0.3)), inner: .black(0.7)),
            trackLegend: .hex(0x9a9aa0),
            segOff: .black(0.38),
            key: gunmetal, keyDown: gunmetalDown, legend: .hex(0xf1f1f0), legendShadow: .black(0.35), legendShadowY: -1,
            pageKey: anodised, pageKeyDown: anodisedDown, pageLegend: .hex(0xe9e9e9),
            primary: aluLight, ledOff: .hex(0x3a3532),
            display: darkDisplay, displayText: FaceTheme.glow, displayGlow: true, displaySheen: true,
            menuFill: .hex(0x121315))

        switch face {
        case .std:
            break
        case .black:
            t.print = .white(0.62)
            t.chassis = Finish(stops: Finish.stops((0x1d1d1f, 0), (0x141416, 0.4), (0x111113, 1)), grain: GrainSpec(vertical: false, hi: 0.025, lo: 0.05))
            t.module = Finish(stops: Finish.stops((0x2b2b2d, 0), (0x1e1e20, 0.6), (0x19191b, 1)), grain: GrainSpec(vertical: false, hi: 0.035, lo: 0.05),
                              hi: .white(0.14), lo: .black(0.6), ring: .hex(0x050505), shadow: .black(0.4), shadowRadius: 8, shadowY: 6)
            t.moduleRadius = 4
            t.strip = .recessed(Well(stops: Finish.stops((0x19191b, 0), (0x121214, 1)), grain: GrainSpec(vertical: false, hi: 0.03, lo: 0.05),
                                     inner: .black(0.75), innerRadius: 1.5, innerY: 1, ring: .black(0.5), lip: .white(0.07)))
            t.win = Well(stops: Well.flat(.black(0.2)), inner: .black(0.55), innerRadius: 1, innerY: 1, ring: .white(0.04), lip: .white(0.06))
            t.chart = t.win
        case .silver:
            t.text = .hex(0x1c1c1e); t.soft = .hex(0x2c2c2f); t.muted = .hex(0x46464b); t.faint = .hex(0x5e5e63)
            t.print = .hex(0x141414, 0.62); t.rule = .black(0.22); t.ruleHi = .white(0.45)
            t.link = .hex(0xa8461a); t.caution = .hex(0x8a4f00); t.danger = .hex(0xb42318); t.ok = .hex(0x11743a)
            t.levelGreen = .hex(0x13803a); t.levelAmber = .hex(0xb25f00); t.levelRed = .hex(0xc0271b)
            t.levelCrimson = .hex(0xa8133e)   // bluish beside levelRed, 6.9:1 on #f6f7f8, 6.4:1 on #eceef0
            t.chassis = Finish(stops: Finish.stops((0xd0d2d3, 0), (0xc2c4c5, 0.45), (0xb9bbbc, 1)), grain: GrainSpec(vertical: false, hi: 0.2, lo: 0.025))
            t.module = Finish(stops: Finish.stops((0xe0e2e3, 0), (0xd0d2d3, 0.55), (0xc6c8c9, 1)), grain: GrainSpec(vertical: false, hi: 0.24, lo: 0.025),
                              hi: .white(0.95), lo: .black(0.18), ring: .black(0.32), shadow: .black(0.16), shadowRadius: 5, shadowY: 3)
            t.moduleRadius = 4
            let silverRecess = Well(stops: Finish.stops((0xa9a9a4, 0), (0xb9b9b4, 1)), grain: GrainSpec(vertical: false, hi: 0.14, lo: 0.03),
                                    inner: .black(0.35), innerRadius: 1.5, innerY: 1, ring: .black(0.12), lip: .white(0.6))
            t.strip = .recessed(silverRecess)
            t.track = silverRecess
            t.trackLegend = .hex(0x3e3e42)
            t.win = Well(stops: Finish.stops((0xf6f7f8, 0), (0xeceef0, 1)), inner: .black(0.12), innerRadius: 2.5, innerY: 3,
                         ring: .black(0.16), lip: .white(0.7))
            t.chart = t.win
            t.segOff = .black(0.11)
            let silver = Finish(stops: Finish.stops((0xededeb, 0), (0xc8c8c3, 1)), grain: GrainSpec(vertical: true, hi: 0.14, lo: 0.03),
                                hi: .white(0.95), lo: .black(0.18), ring: .hex(0x6d6d69), edge: .hex(0x4c4c49),
                                shadow: .black(0.22), shadowRadius: 3, shadowY: 3)
            var silverDown = silver
            silverDown.stops = Finish.stops((0xdadad6, 0), (0xbababa, 1)); silverDown.grain = GrainSpec(vertical: true, hi: 0.12, lo: 0.03)
            silverDown.hi = .white(0.6); silverDown.lo = .black(0.15); silverDown.shadow = .clear
            t.key = silver; t.keyDown = silverDown
            t.legend = .hex(0x232323); t.legendShadow = .white(0.55); t.legendShadowY = 1
            t.pageKey = silver; t.pageKeyDown = silverDown; t.pageLegend = .hex(0x232323)
            t.ledOff = .hex(0x8c8c88)
            t.display = Well(stops: Finish.stops((0xfbfcfc, 0), (0xeef0f1, 1)), inner: .black(0.14), innerRadius: 2, innerY: 2,
                             ring: .black(0.2), lip: .white(0.7))
            t.displayText = .hex(0x1c1e20)
            t.displayGlow = false
            t.displaySheen = false
            t.menuFill = .hex(0x141517)
        }
        return t
    }
}

private struct FaceKey: EnvironmentKey {
    static let defaultValue: FaceTheme = { var t = FaceTheme.of(.std); t.active = false; return t }()
}

extension EnvironmentValues {
    public var face: FaceTheme {
        get { self[FaceKey.self] }
        set { self[FaceKey.self] = newValue }
    }
}

extension View {
    /// The chosen face for everything inside, and the matching light or dark scheme.
    public func face(_ f: Face) -> some View {
        environment(\.face, f.theme).environment(\.colorScheme, f.isLight ? .light : .dark)
    }
}

// MARK: - Drawing

/// Brushing lines, tiled.
struct GrainView: View {
    let spec: GrainSpec
    private static var cache: [GrainSpec: NSImage] = [:]

    var body: some View {
        Image(nsImage: Self.image(spec)).resizable(resizingMode: .tile)
    }

    static func image(_ s: GrainSpec) -> NSImage {
        if let i = cache[s] { return i }
        let size = s.vertical ? NSSize(width: 2, height: 1) : NSSize(width: 1, height: 2)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.white.withAlphaComponent(s.hi).setFill()
            NSRect(x: 0, y: 0, width: 1, height: 1).fill()
            NSColor.black.withAlphaComponent(s.lo).setFill()
            (s.vertical ? NSRect(x: 1, y: 0, width: 1, height: 1) : NSRect(x: 0, y: 1, width: 1, height: 1)).fill()
            return true
        }
        cache[s] = img
        return img
    }
}

/// A raised plate, key or module.
public struct RaisedShape: View {
    public let finish: Finish
    public var radius: CGFloat
    public var pressed = false

    public init(finish: Finish, radius: CGFloat, pressed: Bool = false) {
        self.finish = finish; self.radius = radius; self.pressed = pressed
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let outer = RoundedRectangle(cornerRadius: radius + 1, style: .continuous)
        ZStack {
            if let edge = finish.edge { outer.fill(edge).padding(-1).offset(y: pressed ? 1 : 2) }
            if let ring = finish.ring { outer.fill(ring).padding(-1) }
            shape.fill(LinearGradient(stops: finish.stops, startPoint: .top, endPoint: .bottom))
            if let g = finish.grain { GrainView(spec: g).clipShape(shape) }
            // the bevel: a light top edge and a dark bottom edge, following the corners
            shape.strokeBorder(finish.hi, lineWidth: 1)
                .mask(VStack(spacing: 0) { Rectangle().frame(height: radius + 1); Spacer(minLength: 0) })
            shape.strokeBorder(finish.lo, lineWidth: 1)
                .mask(VStack(spacing: 0) { Spacer(minLength: 0); Rectangle().frame(height: radius + 1) })
        }
        .compositingGroup()
        .shadow(color: finish.shadow, radius: finish.shadowRadius, y: finish.shadowY)
    }
}

/// A recess in the plate.
public struct WellShape: View {
    public let well: Well
    public var radius: CGFloat

    public init(well: Well, radius: CGFloat) {
        self.well = well; self.radius = radius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            WellLip(radius: radius, color: well.lip)
            if let o = well.outerRing { RoundedRectangle(cornerRadius: radius + 1, style: .continuous).fill(o).padding(-1) }
            shape.fill(LinearGradient(stops: well.stops, startPoint: .top, endPoint: .bottom))
            if let g = well.grain { GrainView(spec: g).clipShape(shape) }
            shape.fill(Color.clear.shadow(.inner(color: well.inner, radius: well.innerRadius, y: well.innerY)))
            if let r = well.ring { shape.strokeBorder(r, lineWidth: 1) }
        }
    }
}

/// The light lip under a recess: the sliver its shape shows when lowered by 1 pt, and only that. Filled whole under a
/// translucent well (the windows and tracks of Std and Black), the lip showed through the well's fill and lifted its whole
/// inside to about the plate's own colour; Black's even a touch lighter than the plate. Drawn as the shape and its lowered
/// copy filled even-odd (what only one of them covers: a sliver below, and one along the top edge inside the well), cut to
/// the lower half and 2 pt below the frame (where the sliver lies) so only the sliver below is left. (Path.subtracting needs macOS 14; the app builds for 13.)
struct WellLip: View {
    var radius: CGFloat
    var color: Color
    var body: some View {
        WellLipPath(radius: radius).fill(color, style: FillStyle(eoFill: true))
            .mask(VStack(spacing: 0) { Color.clear; Color.black }.padding(.bottom, -2))     // (the sliver lies below the frame)
    }
}

private struct WellLipPath: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect))
        p.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect.offsetBy(dx: 0, dy: 1)))
        return p
    }
}

public struct SurfaceShape: View {
    public let surface: Surface
    public var radius: CGFloat
    public init(surface: Surface, radius: CGFloat) {
        self.surface = surface; self.radius = radius
    }
    public var body: some View {
        switch surface {
        case .raised(let f): RaisedShape(finish: f, radius: radius)
        case .recessed(let w): WellShape(well: w, radius: radius)
        }
    }
}

/// The orange light strip along the top edge of a latched key (or another colour: a profile's).
public struct LampStrip: View {
    public var color: Color = FaceTheme.led
    /// false: the strip is there but dark (a profile with no colour of its own): no glow.
    public var lit = true
    public init(color: Color = FaceTheme.led, lit: Bool = true) {
        self.color = color; self.lit = lit
    }
    public var body: some View {
        Capsule().fill(color).frame(height: 2)
            .shadow(color: lit ? color.opacity(0.8) : .clear, radius: 1.5)
            .shadow(color: lit ? color.opacity(0.45) : .clear, radius: 4)
            .padding(.horizontal, 5).padding(.top, 3)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }
}

/// A small round LED.
public struct LED: View {
    public let color: Color
    public var lit = true
    public var size: CGFloat = 6
    /// A dark bezel around it (a profile's own light): unlit on a light face it is a deeper off colour, so it reads as
    /// off, not grey-lit.
    public var bezel = false
    @Environment(\.face) private var face
    public init(color: Color, lit: Bool = true, size: CGFloat = 6, bezel: Bool = false) {
        self.color = color; self.lit = lit; self.size = size; self.bezel = bezel
    }
    public var body: some View {
        let off = bezel && face.light ? Color.hex(0x4a4744) : face.ledOff
        Circle().fill(lit ? color : off).frame(width: size, height: size)
            .shadow(color: lit ? color.opacity(0.85) : .clear, radius: 3)
            .overlay(Circle().fill(Color.clear.shadow(.inner(color: .black(lit ? 0 : 0.5), radius: 0.5, y: 0.5))))
            .overlay { if bezel { Circle().stroke(Color.black.opacity(0.6), lineWidth: 1.5).padding(-0.75) } }
    }
}

/// An LED that pulses while something is under way (a switch being applied, the numbers being fetched). With
/// Reduce motion it stays lit instead.
struct PulsingLED: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var still
    /// Offscreen renders only: the pulse at this brightness (0…1) instead of moving.
    static var frozen: Double? = nil

    var body: some View {
        if still {
            LED(color: color)
        } else if let f = Self.frozen {
            LED(color: color).opacity(0.25 + 0.75 * f)
        } else {
            TimelineView(.animation) { ctx in
                let phase = (sin(ctx.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.1) + 1) / 2
                LED(color: color).opacity(0.25 + 0.75 * phase)
            }
        }
    }
}

/// A switch's change that failed: its LED blinks red twice, quickly (lit, with Reduce motion).
struct FailingLED: View {
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if still || PulsingLED.frozen != nil {
            LED(color: FaceTheme.ledRed)
        } else {
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSince(start)
                LED(color: FaceTheme.ledRed, lit: t < 0.68 && Int(t / 0.17) % 2 == 0)
            }
        }
    }
}

/// A key's symbol lit like an LED and pulsing while something is under way (the refresh arrow while updating).
public struct PulsingSymbol: View {
    public let name: String
    public var size: CGFloat = 10
    public var color: Color = FaceTheme.ledOn
    public init(name: String, size: CGFloat = 10, color: Color = FaceTheme.ledOn) {
        self.name = name; self.size = size; self.color = color
    }
    public var body: some View {
        TimelineView(.animation) { ctx in
            let phase = (sin(ctx.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.1) + 1) / 2
            Image(systemName: name).font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
                .shadow(color: color.opacity(0.85), radius: 3)
                .opacity(0.3 + 0.7 * phase)
        }
    }
}

public enum KeyKind { case plain, page, primary }

/// The face of a key, around any content: up, pressed, or latched (held down, its strip lit).
public struct KeyLook<Content: View>: View {
    public var kind: KeyKind = .plain
    public var pressed = false
    public var latched = false
    public var held = false              // the down face without a strip (an on/off key with its own LED)
    public var lamp: Color = FaceTheme.led
    /// false: a latched key's strip is dark, no glow (a profile key for a profile with no colour of its own).
    public var lampLit = true
    public var height: CGFloat = 24
    public var radius: CGFloat = 3
    public var hPad: CGFloat = 10
    /// true: in a row with too little room the key gets narrower, its legend a touch smaller and then cut short
    /// (the dashboard's profile keys in a narrow window); false: always its legend's width.
    public var squeeze = false
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    public init(kind: KeyKind = .plain, pressed: Bool = false, latched: Bool = false, held: Bool = false, lamp: Color = FaceTheme.led,
                lampLit: Bool = true, height: CGFloat = 24, radius: CGFloat = 3, hPad: CGFloat = 10, squeeze: Bool = false,
                @ViewBuilder content: () -> Content) {
        self.kind = kind; self.pressed = pressed; self.latched = latched; self.held = held; self.lamp = lamp; self.lampLit = lampLit
        self.height = height; self.radius = radius; self.hPad = hPad; self.squeeze = squeeze; self.content = content()
    }

    public var body: some View {
        let down = pressed || latched || held
        let finish: Finish = {
            switch kind {
            case .plain: return down ? face.keyDown : face.key
            case .page: return down ? face.pageKeyDown : face.pageKey
            case .primary: return face.primary
            }
        }()
        let legend: Color = kind == .primary ? .hex(0x232323) : kind == .page ? (latched && !face.light ? .white : face.pageLegend) : face.legend
        content
            .font(.system(size: 10, weight: .semibold))
            .tracking(1)
            .textCase(.uppercase)
            .lineLimit(1).minimumScaleFactor(squeeze ? 0.8 : 1).truncationMode(.tail)
            .fixedSize(horizontal: !squeeze, vertical: true)
            .foregroundStyle(legend)
            .shadow(color: kind == .primary ? .clear : face.legendShadow, radius: 0, y: face.legendShadowY)
            .padding(.horizontal, hPad)
            .padding(.top, kind == .primary ? 2.5 : 0)     // a latched key's legend stays centred, like its neighbours
            .frame(maxWidth: squeeze ? .infinity : nil)   // a cut-short legend: the key still as wide as its place
            .frame(height: height)
            .background(RaisedShape(finish: finish, radius: radius, pressed: down))
            .overlay { if latched { LampStrip(color: lamp, lit: lampLit) } else if kind == .primary { LampStrip(color: lamp).padding(.horizontal, 1) } }
            // only a key being pressed moves; a latched key stays level (its darker face and lit strip say "on"),
            // so keys, displays and strips in a row keep one centre line. The hard edge is drawn outside the frame.
            .offset(y: pressed ? 1 : 0)
    }
}

/// A printed label on the plate: small, spaced capitals.
public struct Printed: View {
    public let text: String
    public var size: CGFloat = 9.5
    @Environment(\.face) private var face
    public init(text: String, size: CGFloat = 9.5) {
        self.text = text; self.size = size
    }
    public var body: some View {
        Text(text).font(.system(size: size, weight: .semibold)).tracking(size * 0.16).textCase(.uppercase)
            .foregroundStyle(face.print).lineLimit(1).fixedSize()
    }
}

/// An engraved line: a dark line with a light lip under it.
public struct EngravedRule: View {
    public var dark: Color? = nil
    @Environment(\.face) private var face
    public init(dark: Color? = nil) {
        self.dark = dark
    }
    public var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(dark ?? face.rule).frame(height: 1)
            Rectangle().fill(face.ruleHi).frame(height: 1)
        }
        .frame(height: 2)
    }
}

/// A display window: recessed glass with glowing monospaced capitals (on Silver, lit white with dark printing).
public struct DisplayWindow: View {
    public let text: String
    public var dim: String? = nil
    public var tone: Tone = .normal
    public var height: CGFloat = 22
    public var size: CGFloat = 10
    public var width: CGFloat? = nil       // a fixed width keeps it still while its text changes
    public var fill = false                // take the whole width it's given (still the same whatever the text)
    public var dimTone: Tone? = nil        // the second part in its own colour at full strength (RUNNING · HIDDEN)
    public var black = false               // black glass with light printing on every face (the history totals)
    public var divider = false             // a hairline between the two parts (the split's TERMINAL | APP)
    @Environment(\.face) private var outer

    public init(text: String, dim: String? = nil, tone: Tone = .normal, height: CGFloat = 22, size: CGFloat = 10, width: CGFloat? = nil,
                fill: Bool = false, dimTone: Tone? = nil, black: Bool = false, divider: Bool = false) {
        self.text = text; self.dim = dim; self.tone = tone; self.height = height; self.size = size; self.width = width
        self.fill = fill; self.dimTone = dimTone; self.black = black; self.divider = divider
    }

    /// One meaning each: ok (green) = in use; mint = switching, and the account switched to; amber = waiting or a
    /// warning; warn (red) = something failed.
    public enum Tone { case normal, amber, ok, warn, mint }

    private func toneColor(_ t: Tone) -> Color {
        switch t {
        case .normal: return face.displayText
        case .amber: return face.light ? .hex(0xa85f00) : .hex(0xffb24a)
        case .ok: return face.light ? .hex(0x11743a) : FaceTheme.ledOn
        case .warn: return face.light ? .hex(0xb42318) : .hex(0xff8a7a)
        case .mint: return face.light ? .hex(0x0b6b60) : .hex(0xa6fff3)
        }
    }

    private var face: FaceTheme {
        guard black && outer.light else { return outer }
        var t = Face.std.theme
        t.displayText = .hex(0xeef1f3)
        return t
    }

    public var body: some View {
        let color = toneColor(tone)
        HStack(spacing: 7) {
            Text(text).foregroundStyle(color)
                .shadow(color: face.displayGlow ? color.opacity(black && outer.light ? 0.35 : 0.75) : .clear, radius: 1.5)
                .shadow(color: face.displayGlow && !(black && outer.light) ? color.opacity(0.35) : .clear, radius: 4.5)
            if let dim {
                // two parts of one display (the split's TERMINAL | APP): a hairline between them
                if divider { Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).padding(.vertical, 3) }
                if let dimTone {
                    let c2 = toneColor(dimTone)
                    Text(dim).foregroundStyle(c2).shadow(color: face.displayGlow ? c2.opacity(0.7) : .clear, radius: 1.5)
                } else {
                    Text(dim).foregroundStyle(color.opacity(face.light ? 0.45 : 0.4))
                }
            }
        }
        .font(.system(size: size, weight: .semibold, design: .monospaced))
        .tracking(size * 0.14)
        .textCase(.uppercase)
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 9)
        .frame(width: width, height: height, alignment: .leading)
        .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
        .background(DisplayGlass(radius: 4).environment(\.face, face))
        .clipped()
    }
}

/// A display window switched on: its glass lit solid in the display's mint (127 249 234), dark teal print, the first
/// word a step lighter, a faint glow. As a key ("Switch account", the site's Login badge) or as a readout ("Switching
/// to"). The one colour for switching and the account switched to.
public struct LitDisplay: View {
    public let text: String
    public var height: CGFloat = 18
    public var size: CGFloat = 9.5
    public var action: (() -> Void)? = nil
    @State private var hover = false

    public init(text: String, height: CGFloat = 18, size: CGFloat = 9.5, action: (() -> Void)? = nil) {
        self.text = text; self.height = height; self.size = size; self.action = action
    }

    public var body: some View {
        let words = text.split(separator: " ", maxSplits: 1).map(String.init)
        let face = HStack(spacing: size * 0.5) {
            Text(words.first ?? "").foregroundStyle(Color(.sRGB, red: 4 / 255, green: 48 / 255, blue: 43 / 255, opacity: 0.55))
            if words.count > 1 { Text(words[1]).foregroundStyle(Color.hex(0x04302b)) }
        }
        .font(.system(size: size, weight: .bold, design: .monospaced))
        .tracking(size * 0.12)
        .textCase(.uppercase)
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 8)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(LinearGradient(colors: [.hex(0x8ffbee), .hex(0x6ef0df)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
                .shadow(color: FaceTheme.mint.opacity(0.35), radius: 5)
        )
        .brightness(hover && action != nil ? 0.04 : 0)
        if let action {
            Button(action: action) { face }.buttonStyle(.plain).onHover { hover = $0 }.fixedSize()
        } else {
            face
        }
    }
}

/// The 3 pt lit bar beside a selected account's box, and the faint mint band its row lights across the panel.
struct MintRow: ViewModifier {
    var on: Bool
    var reach: CGFloat = 12                 // how far the band reaches past the box on each side (inside a card's 14 pt)
    var barOffset: CGFloat = 6              // the bar's distance left of the box
    /// The same treatment in red: the account in use whose sign-in is wrong or gone (Settings ▸ Accounts).
    var red = false

    func body(content: Content) -> some View {
        let c: Color = red ? .hex(0xff6b5e) : FaceTheme.mint
        let bar: [Color] = red ? [.hex(0xffd9d4), .hex(0xff6b5e)] : [.hex(0xe2fffa), .hex(0x7ff3e2)]
        return content
            .background(alignment: .leading) {
                if on {
                    LinearGradient(colors: [c.opacity(red ? 0.11 : 0.13), c.opacity(red ? 0.05 : 0.06)], startPoint: .top, endPoint: .bottom)
                        .overlay(alignment: .top) { c.opacity(red ? 0.28 : 0.32).frame(height: 1) }
                        .overlay(alignment: .bottom) { c.opacity(red ? 0.17 : 0.20).frame(height: 1) }
                        .padding(.horizontal, -reach).padding(.vertical, -6)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .leading) {
                if on {
                    Capsule().fill(LinearGradient(colors: bar, startPoint: .leading, endPoint: .trailing))
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .shadow(color: c.opacity(0.8), radius: 2)
                        .shadow(color: c.opacity(0.35), radius: 5)
                        .offset(x: -(barOffset + 3))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    public func mintRow(_ on: Bool, red: Bool = false, reach: CGFloat = 12, barOffset: CGFloat = 6) -> some View {
        modifier(MintRow(on: on, reach: reach, barOffset: barOffset, red: red))
    }
}

/// The split's amber band fill at the top of a panel (SCard's `top`): SplitAmber, from the panel's very top edge, inside its
/// own rounded top corners (`radius`: the panel's), edge to edge; no bar and no top line (the fill meets the panel's edge),
/// its faint lower edge where the panel's own content starts.
struct TopBandFill: View {
    let radius: CGFloat
    var body: some View {
        let c = SplitAmber.base
        LinearGradient(colors: [c.opacity(0.12), c.opacity(0.05)], startPoint: .top, endPoint: .bottom)
            .overlay(alignment: .bottom) { c.opacity(0.18).frame(height: 1) }
            .clipShape(TopRounded(radius: radius))
            .allowsHitTesting(false)
    }
}

/// The split's amber (the Claude app and Terminal on different accounts): a warning, not a failure, since Terminal's
/// numbers still work. The app's warning amber (FaceTheme.caution's #f59e0b) and its lighter print.
public enum SplitAmber {
    /// The band's fill and lines, the header's hairline.
    public static let base = Color.hex(0xf59e0b)
    /// The band's headline.
    public static func headline(_ f: FaceTheme) -> Color { f.light ? .hex(0xa85f00) : .hex(0xfbbf24) }
    /// The band's two lines under it.
    public static func sub(_ f: FaceTheme) -> Color { f.light ? f.muted : .hex(0xb4b1ab) }
    /// The linked line on the card, the menu bar row and the Dock panel.
    public static func link(_ f: FaceTheme) -> Color { f.light ? .hex(0xa85f00) : .hex(0xf5b54a) }
}

/// A rectangle with only its top corners rounded (continuous enough at a panel's 4–10 pt radius): macOS 13 has no
/// UnevenRoundedRectangle.
struct TopRounded: Shape {
    let radius: CGFloat
    func path(in r: CGRect) -> Path {
        let k = min(radius, r.width / 2, r.height)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + k))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + k, y: r.minY), radius: k)
        p.addLine(to: CGPoint(x: r.maxX - k, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + k), radius: k)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// The glass of a display window, for other content too.
public struct DisplayGlass: View {
    public var radius: CGFloat = 4
    @Environment(\.face) private var face
    public init(radius: CGFloat = 4) {
        self.radius = radius
    }
    public var body: some View {
        WellShape(well: face.display, radius: radius)
            .overlay {
                if face.displaySheen {
                    LinearGradient(colors: [.white(0.07), .clear], startPoint: .top, endPoint: .bottom)
                        .mask(VStack(spacing: 0) { Rectangle().frame(maxHeight: .infinity); Color.clear.frame(maxHeight: .infinity) })
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .allowsHitTesting(false)
                }
            }
    }
}

/// The on/off switch: a small key with an LED, latched down with the LED green while on.
public struct LEDSwitchStyle: ToggleStyle {
    /// A change under way (SSwitch): the LED pulses in this colour, or blinks red when it failed.
    public var pulse: Color? = nil
    public var failing = false
    public init(pulse: Color? = nil, failing: Bool = false) {
        self.pulse = pulse; self.failing = failing
    }
    public func makeBody(configuration: Configuration) -> some View {
        LEDSwitchKey(on: configuration.isOn, pulse: pulse, failing: failing) { configuration.isOn.toggle() }
    }
}

/// The one on/off key (SSwitch, the dashboard cards' switches, every Toggle with .smallSwitch()). While a change is
/// under way it takes no clicks and its LED pulses: green turning on, red turning off. A failed change blinks red
/// twice. Not faded while busy: it's busy, not unavailable.
public struct LEDSwitchKey: View {
    public let on: Bool
    /// Working on a change: the colour the LED pulses in (FaceTheme.changing(to:)).
    public var pulse: Color? = nil
    public var failing = false
    public let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    public init(on: Bool, pulse: Color? = nil, failing: Bool = false, action: @escaping () -> Void) {
        self.on = on; self.pulse = pulse; self.failing = failing; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            KeyLook(pressed: on, height: 22, radius: 4, hPad: 0) {
                Group {
                    if failing {
                        FailingLED()
                    } else if let pulse {
                        PulsingLED(color: pulse)
                    } else {
                        LED(color: FaceTheme.ledOn, lit: on)
                    }
                }
                .frame(width: 30)
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(pulse == nil && !failing)
        .opacity(enabled || pulse != nil || failing ? 1 : 0.45)
        .accessibilityValue(failing ? "didn't change" : pulse != nil ? "changing" : on ? "on" : "off")
    }
}

extension FaceTheme {
    /// The amber of an LED waiting on something (a sign-in under way, an expired one).
    public static let ledAmber = Color(.sRGB, red: 1, green: 178 / 255, blue: 74 / 255, opacity: 1)
    /// The red of an LED turning something off, or of a change that failed.
    public static let ledRed = Color(.sRGB, red: 1, green: 86 / 255, blue: 86 / 255, opacity: 1)
    /// The colour a switch's LED pulses in while it changes: green turning on, red turning off.
    public static func changing(to on: Bool) -> Color { on ? ledOn : ledRed }
}

/// A menu's button: a dark recess with the value and small arrows; the list that opens is macOS's own.
public struct MenuWell: View {
    public let text: String
    public var mono = false
    public var tint: Color? = nil          // the value's own colour (the Login pop-up: green signed in, red another account)
    public var icon: String? = nil         // a status sign after the value, inside the well (a warning, a clock)
    public var fill = false                // as wide as it's given (a settings row's value column), arrows at the right end
    /// Where a value too long for its well is cut, as a last resort: at the end, so the start of an account state,
    /// an address or a path stays readable ("not sig…d in yet" or "~/.cl…-main" from a cut in the middle read badly).
    public var truncation: Text.TruncationMode = .tail
    /// A view in the value's place (the app's: an address drawn as its stand-in while addresses are hidden, FacesApp.swift);
    /// the other views of the well, its status sign, stay readable. `text` is then ignored.
    public var standIn: AnyView? = nil
    @Environment(\.face) private var face
    public init(text: String, mono: Bool = false, tint: Color? = nil, icon: String? = nil, fill: Bool = false,
                truncation: Text.TruncationMode = .tail, standIn: AnyView? = nil) {
        self.text = text; self.mono = mono; self.tint = tint; self.icon = icon; self.fill = fill
        self.truncation = truncation; self.standIn = standIn
    }
    public var body: some View {
        HStack(spacing: 7) {
            Group {
                if let standIn { standIn } else { Text(text) }
            }
            .font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12)).lineLimit(1)
            .truncationMode(truncation)
            .foregroundStyle(tint ?? Color.hex(0xececee))
            if fill { Spacer(minLength: 0) }
            if let icon { Image(systemName: icon).font(.system(size: 10)).foregroundStyle(tint ?? Color.hex(0xececee)) }
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .semibold)).opacity(0.8)
        }
        .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
        .foregroundStyle(Color.hex(0xececee))
        .padding(.leading, 9).padding(.trailing, 8)
        .frame(height: 22)
        .background(WellShape(well: Well(stops: Well.flat(face.menuFill), inner: .black(0.75), lip: face.light ? .white(0.6) : .white(0.05)), radius: 4))
        .contentShape(Rectangle())
    }
}

extension View {
    /// A Menu drawn with a MenuWell (or another custom) label.
    public func faceMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }

    /// A face menu whose value may get shorter (with "…") when its column is narrow, instead of pushing the card wider.
    func faceMenuShrinking() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
    }

    /// A face menu as wide as a settings row's value column (its MenuWell drawn with `fill`), so the right edges of
    /// the pop-ups and fields on a card line up.
    public func faceMenuFill() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// A text field drawn as a well, like the pop-ups: the address when signing in to another account. As wide as it's
/// given; Return submits, Esc cancels. Whenever the field isn't being typed in, `standIn` may give a view in its text's
/// place (the app's: an address drawn as its one stand-in with Show emails off, AddressWellField): the field's own text is
/// not drawn then (never real text under a blur), and a click goes through to the field.
public struct WellField: View {
    public let placeholder: String
    @Binding public var text: String
    public var onSubmit: () -> Void = {}
    public var onCancel: () -> Void = {}
    /// The view in the text's place while the field isn't being typed in, or nil for the text itself.
    public var standIn: (String) -> AnyView? = { _ in nil }
    @FocusState private var focused: Bool
    @Environment(\.face) private var face

    public init(placeholder: String, text: Binding<String>, onSubmit: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {},
                standIn: @escaping (String) -> AnyView? = { _ in nil }) {
        self.placeholder = placeholder; self._text = text; self.onSubmit = onSubmit; self.onCancel = onCancel; self.standIn = standIn
    }

    /// What shows in place of the text: the stand-in, when there is one and the field isn't focused.
    private var shown: AnyView? { focused ? nil : standIn(text) }

    public var body: some View {
        let shown = shown
        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Color.white.opacity(0.32)))
            .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.hex(0xececee))
            .environment(\.colorScheme, .dark)             // the well is dark on every face: a light caret
            .opacity(shown != nil ? 0 : 1)
            .accessibilityHidden(shown != nil)     // (the stand-in speaks for it, never the text)
            .overlay(alignment: .leading) {
                if let shown {
                    shown.font(.system(size: 12)).foregroundStyle(Color.hex(0xececee))
                        .allowsHitTesting(false)
                }
            }
            .focused($focused)
            .onSubmit(onSubmit)
            .onExitCommand(perform: onCancel)
            .padding(.horizontal, 9).frame(height: 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WellShape(well: Well(stops: Well.flat(face.menuFill), inner: .black(0.75), lip: face.light ? .white(0.6) : .white(0.05)), radius: 4))
            .onAppear { focused = true }
    }
}

extension View {
    /// A module: the raised plate of a card.
    public func module(padding: CGFloat = 14) -> some View { modifier(ModuleBackground(pad: padding)) }

    /// A content window: a recess in a module.
    public func faceWindow(radius: CGFloat = 6, chart: Bool = false) -> some View { modifier(WindowBackground(radius: radius, chart: chart)) }
}

private struct ModuleBackground: ViewModifier {
    let pad: CGFloat
    @Environment(\.face) private var face
    func body(content: Content) -> some View {
        content.padding(pad).background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }
}

private struct WindowBackground: ViewModifier {
    let radius: CGFloat
    let chart: Bool
    @Environment(\.face) private var face
    func body(content: Content) -> some View {
        content.background(WellShape(well: chart ? face.chart : face.win, radius: radius))
    }
}

/// The window's chassis, filling it under the title bar.
public struct ChassisBackground: View {
    @Environment(\.face) private var face
    public init() {}
    public var body: some View {
        ZStack {
            LinearGradient(stops: face.chassis.stops, startPoint: .top, endPoint: .bottom)
            if let g = face.chassis.grain { GrainView(spec: g) }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Page keys and the face picture

/// Dashboard / Settings: black anodised keys (silver on Silver), the current page latched with the orange strip.
public struct PageKeys<Value: Hashable>: View {
    public let options: [Value]
    @Binding public var selection: Value
    public var height: CGFloat = 28
    public let title: (Value) -> String

    public init(options: [Value], selection: Binding<Value>, height: CGFloat = 28, title: @escaping (Value) -> String) {
        self.options = options; self._selection = selection; self.height = height; self.title = title
    }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { o in
                Button { selection = o } label: {
                    KeyLook(kind: .page, latched: o == selection, height: height, hPad: 13) { Text(title(o)) }
                }
                .buttonStyle(PressableKey())
            }
        }
    }
}

/// A plain button whose label draws its own key; it only adds the hand cursor area.
public struct PressableKey: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.brightness(configuration.isPressed ? -0.04 : 0).contentShape(Rectangle())
    }
}

/// A small picture of a face: its chassis, a key, a display window and a meter.
struct FacePicture: View {
    let face: Face
    var body: some View {
        let t = face.theme
        ZStack(alignment: .topLeading) {
            RaisedShape(finish: Finish(stops: t.module.stops, grain: t.module.grain, hi: t.module.hi, lo: t.module.lo, ring: t.module.ring), radius: 4)
            HStack(spacing: 6) {
                RaisedShape(finish: t.key, radius: 2).frame(width: 30, height: 11)
                DisplayGlass(radius: 2).frame(height: 11)
            }
            .padding(.horizontal, 8).padding(.top, 8)
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1).fill(i < 5 ? t.levelGreen : i < 6 ? t.levelAmber : t.segOff)
                }
            }
            .frame(height: 5).padding(.horizontal, 8).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8)
        }
        .frame(height: 44)
        .environment(\.face, t)
    }
}

/// Settings ▸ General ▸ Face: a picture of each face over its key; the chosen one latched. `chosen` is the app's (its
/// FacePrefs: FacePrefsPicker).
public struct FacePicker: View {
    @Binding public var chosen: Face
    @Environment(\.face) private var face

    public init(chosen: Binding<Face>) {
        self._chosen = chosen
    }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(Face.allCases) { f in
                let on = chosen == f
                Button { chosen = f } label: {
                    VStack(spacing: 7) {
                        FacePicture(face: f)
                        KeyLook(kind: .page, latched: on, height: 22, hPad: 12) { Text(f.title) }
                    }
                    .padding(.horizontal, 7).padding(.top, 7).padding(.bottom, 4)
                    .background { if on { WellShape(well: face.win, radius: 6) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableKey())
                .help(f == .silver ? "Silver: a light face; the window takes the Mac's light appearance" : "\(f.title) face")
            }
        }
    }
}

/// A radio choice's mark: a small LED, lit orange when chosen.
public struct LEDRadio: View {
    public let on: Bool
    public init(on: Bool) {
        self.on = on
    }
    public var body: some View { LED(color: FaceTheme.led, lit: on, size: 7).frame(width: 12, height: 12) }
}

extension FaceTheme {
    /// A level's colour for text: LevelInk's, a little darker on the light Silver plate. (The app's levelColor(_ p:)
    /// maps its usage levels to a tone: FacesApp.swift.)
    public func levelColor(_ tone: LevelTone) -> Color {
        guard active && light else { return Color(nsColor: LevelInk.color(tone)) }
        // the tone in this face's own colours
        switch tone {
        case .crimson: return levelCrimson
        case .red: return levelRed
        case .amber: return levelAmber
        case .green: return levelGreen
        case .grey: return Color(nsColor: LevelInk.grey)
        }
    }

    /// An unlit meter segment or an empty bar: sunk into the plate (outside the window: the panels' own grey).
    public var meterOff: AnyShapeStyle {
        active ? AnyShapeStyle(segOff.shadow(.inner(color: .black(light ? 0.12 : 0.5), radius: 0.6, y: 0.6)))
               : AnyShapeStyle(Color.primary.opacity(0.1))
    }
}

/// A picker drawn as separate keys in a strip, the chosen one latched with its strip lit (the history period).
public struct KeyPicker<Value: Hashable>: View {
    public let options: [Value]
    @Binding public var selection: Value
    public let title: (Value) -> String
    @Environment(\.face) private var face

    public init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) {
        self.options = options; self._selection = selection; self.title = title
    }

    public var body: some View {
        HStack(spacing: 5) {
            ForEach(options, id: \.self) { o in
                Button { selection = o } label: {
                    KeyLook(latched: o == selection, height: 22, hPad: 10) { Text(title(o)) }
                }
                .buttonStyle(PressableKey())
            }
        }
        .padding(4)
        .background(SurfaceShape(surface: face.strip, radius: 6))
    }
}

/// A thin engraved upright line between groups of keys in a strip.
public struct StripDivider: View {
    @Environment(\.face) private var face
    public init() {}
    public var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(face.light ? Color.black(0.28) : Color.black(0.5)).frame(width: 1)
            Rectangle().fill(face.light ? Color.white(0.5) : Color.white(0.07)).frame(width: 1)
        }
        .padding(.vertical, 2).padding(.horizontal, 3)
    }
}

extension View {
    /// Settings that only act on the Dock icon: faded and locked while it's hidden from the Dock.
    func dockOnly(_ hidden: Bool) -> some View {
        disabled(hidden).opacity(hidden ? 0.45 : 1).animation(.easeOut(duration: 0.15), value: hidden)
    }
}
