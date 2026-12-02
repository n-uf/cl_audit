// Faces: the window's front-panel faceplates, as on the home site (Settings ▸ General ▸ Face).
//   Std     a dark brushed chassis, graphite modules, gunmetal keys, cyan display windows
//   Black   the same parts on a black anodised plate with a horizontal hairline; chamfered modules, sunken key strips
//   Silver  a light brushed silver plate with dark printing, silver keys, white-lit display windows; the window
//           takes the Mac's light appearance
// Views read the chosen face from the environment (`\.face`). The Dock icons and their panels keep their own look.

import AddressPrivacy
import AppKit
import ProfileCore
import SwiftUI

enum Face: String, CaseIterable, Identifiable {
    case std, black, silver
    var id: String { rawValue }
    var title: String { self == .std ? "Std" : self == .black ? "Black" : "Silver" }
    var isLight: Bool { self == .silver }
    var appearance: NSAppearance? { NSAppearance(named: isLight ? .aqua : .darkAqua) }
    var theme: FaceTheme { FaceTheme.of(self) }
}

/// The chosen face, app-wide, kept with the other preferences.
final class FacePrefs: ObservableObject {
    static let shared = FacePrefs()
    private let d = UserDefaults.standard
    /// The cl_audit window, so a light face also gives it the light appearance (sheets, menus, popovers).
    weak var window: NSWindow? { didSet { apply() } }

    @Published var face: Face { didSet { d.set(face.rawValue, forKey: "face"); apply() } }

    private init() { face = Face(rawValue: d.string(forKey: "face") ?? "") ?? .std }

    func apply() { window?.appearance = face.appearance }
}

// MARK: - Tokens

extension Color {
    /// 0xRRGGBB in sRGB.
    static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, opacity: a)
    }
    static func white(_ a: Double) -> Color { Color.white.opacity(a) }
    static func black(_ a: Double) -> Color { Color.black.opacity(a) }
}

/// Fine brushing: alternating 1 pt light and dark lines.
struct GrainSpec: Hashable {
    var vertical: Bool
    var hi: Double
    var lo: Double
}

/// A raised surface: a top-to-bottom gradient, brushing, a bevel (light top edge, dark bottom edge), an outline,
/// a hard bottom edge (keys) and a drop shadow.
struct Finish {
    var stops: [Gradient.Stop]
    var grain: GrainSpec? = nil
    var hi: Color = .clear
    var lo: Color = .clear
    var ring: Color? = nil
    var edge: Color? = nil
    var shadow: Color = .clear
    var shadowRadius: CGFloat = 0
    var shadowY: CGFloat = 0

    static func stops(_ c: (UInt32, Double)...) -> [Gradient.Stop] { c.map { .init(color: .hex($0.0), location: $0.1) } }
}

/// A recess in the plate: its fill, an inner shadow, an inner outline and a light lip under it.
struct Well {
    var stops: [Gradient.Stop]
    var grain: GrainSpec? = nil
    var inner: Color = .black(0.75)
    var innerRadius: CGFloat = 1.5
    var innerY: CGFloat = 1
    var ring: Color? = nil        // inside the edge
    var outerRing: Color? = nil   // around it
    var lip: Color = .white(0.05)

    static func flat(_ c: Color) -> [Gradient.Stop] { [.init(color: c, location: 0), .init(color: c, location: 1)] }
}

enum Surface {
    case raised(Finish)
    case recessed(Well)
}

struct FaceTheme {
    let face: Face
    /// False for the default value outside the cl_audit window (the Dock icons' panels keep their own look).
    var active = true
    var light: Bool { face.isLight }

    // printing
    var text: Color
    var soft: Color
    var muted: Color
    var faint: Color
    var print: Color           // printed uppercase labels
    var rule: Color            // engraved line, dark part
    var ruleHi: Color          // and its light lip
    var link: Color
    var caution: Color
    var danger: Color
    var ok: Color
    var levelGreen: Color
    var levelAmber: Color
    var levelRed: Color
    var levelCrimson: Color

    // surfaces
    var chassis: Finish
    var module: Finish
    var moduleRadius: CGFloat
    var strip: Surface         // key strips and the profile strip
    var win: Well              // content windows inside a module
    var chart: Well
    var track: Well
    var trackLegend: Color
    var segOff: Color

    // keys
    var key: Finish
    var keyDown: Finish
    var legend: Color
    var legendShadow: Color
    var legendShadowY: CGFloat
    var pageKey: Finish
    var pageKeyDown: Finish
    var pageLegend: Color
    var primary: Finish
    var ledOff: Color

    // display windows
    var display: Well
    var displayText: Color
    var displayGlow: Bool
    var displaySheen: Bool

    // menus stay dark recesses in every face
    var menuFill: Color

    static let led = Color(.sRGB, red: 1, green: 122 / 255, blue: 61 / 255, opacity: 1)          // the orange LED / strip
    static let ledOn = Color(.sRGB, red: 74 / 255, green: 222 / 255, blue: 128 / 255, opacity: 1) // a switch that is on
    /// The display's own print, lit full: switching, and the account switched to.
    static let mint = Color(.sRGB, red: 127 / 255, green: 249 / 255, blue: 234 / 255, opacity: 1)
    static let glow = Color(.sRGB, red: 127 / 255, green: 249 / 255, blue: 234 / 255, opacity: 1)

    static let std = FaceTheme.of(.std)

    static func of(_ face: Face) -> FaceTheme {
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
            levelGreen: Color(nsColor: Painter.green), levelAmber: Color(nsColor: Painter.amber), levelRed: Color(nsColor: Painter.red),
            levelCrimson: Color(nsColor: Painter.crimson),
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
    var face: FaceTheme {
        get { self[FaceKey.self] }
        set { self[FaceKey.self] = newValue }
    }
}

extension View {
    /// The chosen face for everything inside, and the matching light or dark scheme.
    func face(_ f: Face) -> some View {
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
struct RaisedShape: View {
    let finish: Finish
    var radius: CGFloat
    var pressed = false

    var body: some View {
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
struct WellShape: View {
    let well: Well
    var radius: CGFloat

    var body: some View {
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

struct SurfaceShape: View {
    let surface: Surface
    var radius: CGFloat
    var body: some View {
        switch surface {
        case .raised(let f): RaisedShape(finish: f, radius: radius)
        case .recessed(let w): WellShape(well: w, radius: radius)
        }
    }
}

/// The orange light strip along the top edge of a latched key (or another colour: a profile's).
struct LampStrip: View {
    var color: Color = FaceTheme.led
    /// false: the strip is there but dark (a profile with no colour of its own): no glow.
    var lit = true
    var body: some View {
        Capsule().fill(color).frame(height: 2)
            .shadow(color: lit ? color.opacity(0.8) : .clear, radius: 1.5)
            .shadow(color: lit ? color.opacity(0.45) : .clear, radius: 4)
            .padding(.horizontal, 5).padding(.top, 3)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }
}

/// A small round LED.
struct LED: View {
    let color: Color
    var lit = true
    var size: CGFloat = 6
    /// A dark bezel around it (a profile's own light): unlit on a light face it is a deeper off colour, so it reads as
    /// off, not grey-lit.
    var bezel = false
    @Environment(\.face) private var face
    var body: some View {
        let off = bezel && face.light ? Color.hex(0x4a4744) : face.ledOff
        Circle().fill(lit ? color : off).frame(width: size, height: size)
            .shadow(color: lit ? color.opacity(0.85) : .clear, radius: 3)
            .overlay(Circle().fill(Color.clear.shadow(.inner(color: .black(lit ? 0 : 0.5), radius: 0.5, y: 0.5))))
            .overlay { if bezel { Circle().stroke(Color.black.opacity(0.6), lineWidth: 1.5).padding(-0.75) } }
    }
}

/// A profile's own light, before its name in the Settings tile bar and on its dashboard card: lit in the profile's colour;
/// unlit (dark, no glow) for a profile with no colour of its own (its Dock icon coloured by usage). Told from the in-use
/// lamp (green, on the address line) by its place and its colour.
struct ProfileLED: View {
    let color: TileColor?
    static let size: CGFloat = 7

    /// A key that stands for a profile (its Claude or Open window key): the LED in the profile's own colour, nil for none
    /// (a plain key, never an orange that isn't the profile's).
    static func keyTint(_ c: TileColor?) -> Color? { lamp(c).color.map { Color(nsColor: $0) } }
    /// A key whose LED says a state (the card's Open window: lit while the window is open) for a profile with no colour of
    /// its own: a neutral light, so the state still shows.
    static let neutral = Color.hex(0xd4d4d8)

    /// A chart's colour per profile, where a chart needs one (labelled by name): its own colour; a profile with none a
    /// neutral grey, a shade of its own when several have none. The shade follows the profile's id among all profiles with
    /// none (`all`: the whole list, not the chart's shown ones; by id, not by place), so hiding or reordering one doesn't
    /// move the others' greys. Mid
    /// greys, legible on the dark and the light faces; a seventh profile with none repeats the first's. Never an orange
    /// that isn't the profile's.
    static let greys: [UInt32] = [0x9ca3af, 0x78716c, 0xa8a29e, 0x71717a, 0x8b8b94, 0xb4b4bc]
    static func seriesColors(_ entries: [AccountEntry], among all: [AccountEntry]) -> [String: Color] {
        let noColour = all.filter { $0.ownColor == nil }.map(\.id).sorted()
        var out: [String: Color] = [:]
        for e in entries {
            if let c = keyTint(e.ownColor) { out[e.id] = c; continue }
            let i = noColour.firstIndex(of: e.id) ?? noColour.count
            out[e.id] = Color(nsColor: TileColor.hex(greys[i % greys.count]))
        }
        return out
    }

    /// The light a profile colour gives: its colour and lit, or unlit for none.
    static func lamp(_ c: TileColor?) -> (color: NSColor?, lit: Bool) { TileColor.lamp(c) }      // (Painter.swift: the plug-in's too)

    var body: some View {
        let l = Self.lamp(color)
        LED(color: l.color.map { Color(nsColor: $0) } ?? .clear, lit: l.lit, size: Self.size, bezel: true)
            .accessibilityHidden(true)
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
struct PulsingSymbol: View {
    let name: String
    var size: CGFloat = 10
    var color: Color = FaceTheme.ledOn
    var body: some View {
        TimelineView(.animation) { ctx in
            let phase = (sin(ctx.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.1) + 1) / 2
            Image(systemName: name).font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
                .shadow(color: color.opacity(0.85), radius: 3)
                .opacity(0.3 + 0.7 * phase)
        }
    }
}

enum KeyKind { case plain, page, primary }

/// The face of a key, around any content: up, pressed, or latched (held down, its strip lit).
struct KeyLook<Content: View>: View {
    var kind: KeyKind = .plain
    var pressed = false
    var latched = false
    var held = false              // the down face without a strip (an on/off key with its own LED)
    var lamp: Color = FaceTheme.led
    /// false: a latched key's strip is dark, no glow (a profile key for a profile with no colour of its own).
    var lampLit = true
    var height: CGFloat = 24
    var radius: CGFloat = 3
    var hPad: CGFloat = 10
    /// true: in a row with too little room the key gets narrower, its legend a touch smaller and then cut short
    /// (the dashboard's profile keys in a narrow window); false: always its legend's width.
    var squeeze = false
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    var body: some View {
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
struct Printed: View {
    let text: String
    var size: CGFloat = 9.5
    @Environment(\.face) private var face
    var body: some View {
        Text(text).font(.system(size: size, weight: .semibold)).tracking(size * 0.16).textCase(.uppercase)
            .foregroundStyle(face.print).lineLimit(1).fixedSize()
    }
}

/// An engraved line: a dark line with a light lip under it.
struct EngravedRule: View {
    var dark: Color? = nil
    @Environment(\.face) private var face
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(dark ?? face.rule).frame(height: 1)
            Rectangle().fill(face.ruleHi).frame(height: 1)
        }
        .frame(height: 2)
    }
}

/// A display window: recessed glass with glowing monospaced capitals (on Silver, lit white with dark printing).
struct DisplayWindow: View {
    let text: String
    var dim: String? = nil
    var tone: Tone = .normal
    var height: CGFloat = 22
    var size: CGFloat = 10
    var width: CGFloat? = nil       // a fixed width keeps it still while its text changes
    var fill = false                // take the whole width it's given (still the same whatever the text)
    var dimTone: Tone? = nil        // the second part in its own colour at full strength (RUNNING · HIDDEN)
    var black = false               // black glass with light printing on every face (the history totals)
    var divider = false             // a hairline between the two parts (the split's TERMINAL | APP)
    @Environment(\.face) private var outer

    /// One meaning each: ok (green) = in use; mint = switching, and the account switched to; amber = waiting or a
    /// warning; warn (red) = something failed.
    enum Tone { case normal, amber, ok, warn, mint }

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

    var body: some View {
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
struct LitDisplay: View {
    let text: String
    var height: CGFloat = 18
    var size: CGFloat = 9.5
    var action: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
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
    func mintRow(_ on: Bool, red: Bool = false, reach: CGFloat = 12, barOffset: CGFloat = 6) -> some View {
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
enum SplitAmber {
    /// The band's fill and lines, the header's hairline.
    static let base = Color.hex(0xf59e0b)
    /// The band's headline.
    static func headline(_ f: FaceTheme) -> Color { f.light ? .hex(0xa85f00) : .hex(0xfbbf24) }
    /// The band's two lines under it.
    static func sub(_ f: FaceTheme) -> Color { f.light ? f.muted : .hex(0xb4b1ab) }
    /// The linked line on the card, the menu bar row and the Dock panel.
    static func link(_ f: FaceTheme) -> Color { f.light ? .hex(0xa85f00) : .hex(0xf5b54a) }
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
struct DisplayGlass: View {
    var radius: CGFloat = 4
    @Environment(\.face) private var face
    var body: some View {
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
struct LEDSwitchStyle: ToggleStyle {
    /// A change under way (SSwitch): the LED pulses in this colour, or blinks red when it failed.
    var pulse: Color? = nil
    var failing = false
    func makeBody(configuration: Configuration) -> some View {
        LEDSwitchKey(on: configuration.isOn, pulse: pulse, failing: failing) { configuration.isOn.toggle() }
    }
}

/// The one on/off key (SSwitch, the dashboard cards' switches, every Toggle with .smallSwitch()). While a change is
/// under way it takes no clicks and its LED pulses: green turning on, red turning off. A failed change blinks red
/// twice. Not faded while busy: it's busy, not unavailable.
struct LEDSwitchKey: View {
    let on: Bool
    /// Working on a change: the colour the LED pulses in (FaceTheme.changing(to:)).
    var pulse: Color? = nil
    var failing = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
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
    static let ledAmber = Color(.sRGB, red: 1, green: 178 / 255, blue: 74 / 255, opacity: 1)
    /// The red of an LED turning something off, or of a change that failed.
    static let ledRed = Color(.sRGB, red: 1, green: 86 / 255, blue: 86 / 255, opacity: 1)
    /// The colour a switch's LED pulses in while it changes: green turning on, red turning off.
    static func changing(to on: Bool) -> Color { on ? ledOn : ledRed }
}

/// A menu's button: a dark recess with the value and small arrows; the list that opens is macOS's own.
struct MenuWell: View {
    let text: String
    var mono = false
    var tint: Color? = nil          // the value's own colour (the Login pop-up: green signed in, red another account)
    var icon: String? = nil         // a status sign after the value, inside the well (a warning, a clock)
    var fill = false                // as wide as it's given (a settings row's value column), arrows at the right end
    /// Where a value too long for its well is cut, as a last resort: at the end, so the start of an account state,
    /// an address or a path stays readable ("not sig…d in yet" or "~/.cl…-main" from a cut in the middle read badly).
    var truncation: Text.TruncationMode = .tail
    /// The value is this REAL address (or an account id): while addresses are hidden it is drawn as AddressPrivacy's blurred
    /// stand-in (the address only while the pointer is on it) and read as "hidden address"; the other views of the well, its
    /// status sign, stay readable. `text` is then ignored.
    var address: String? = nil
    @Environment(\.face) private var face
    var body: some View {
        HStack(spacing: 7) {
            Group {
                if let address { BlurredAddress(address: address, size: 12) } else { Text(text) }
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
    func faceMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize() }

    /// A face menu whose value may get shorter (with "…") when its column is narrow, instead of pushing the card wider.
    func faceMenuShrinking() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
    }

    /// A face menu as wide as a settings row's value column (its MenuWell drawn with `fill`), so the right edges of
    /// the pop-ups and fields on a card line up.
    func faceMenuFill() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// A text field drawn as a well, like the pop-ups: the address when signing in to another account. As wide as it's
/// given; Return submits, Esc cancels. With Show emails off, an address in it is drawn as the one stand-in (BlurredAddress)
/// whenever the field isn't being typed in: the field's own text is not drawn then (never real text under a blur), and a
/// click goes through to the field.
struct WellField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    @FocusState private var focused: Bool
    @ObservedObject private var privacy = AddressPrivacy.shared
    @Environment(\.face) private var face

    /// The stand-in shows in place of the text: an address, Show emails off, not focused.
    private var standIn: Bool { !focused && privacy.blur && AddressSettings.hides(text) }

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Color.white.opacity(0.32)))
            .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.hex(0xececee))
            .environment(\.colorScheme, .dark)             // the well is dark on every face: a light caret
            .opacity(standIn ? 0 : 1)
            .accessibilityHidden(standIn)          // (the stand-in speaks "hidden address" for it, never the text)
            .overlay(alignment: .leading) {
                if standIn {
                    BlurredAddress(address: text, size: 12).font(.system(size: 12)).foregroundStyle(Color.hex(0xececee))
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
    func module(padding: CGFloat = 14) -> some View { modifier(ModuleBackground(pad: padding)) }

    /// A content window: a recess in a module.
    func faceWindow(radius: CGFloat = 6, chart: Bool = false) -> some View { modifier(WindowBackground(radius: radius, chart: chart)) }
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
struct ChassisBackground: View {
    @Environment(\.face) private var face
    var body: some View {
        ZStack {
            LinearGradient(stops: face.chassis.stops, startPoint: .top, endPoint: .bottom)
            if let g = face.chassis.grain { GrainView(spec: g) }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Page keys and the face picture

/// Dashboard / Settings: black anodised keys (silver on Silver), the current page latched with the orange strip.
struct PageKeys<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    var height: CGFloat = 28
    let title: (Value) -> String

    var body: some View {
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
struct PressableKey: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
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

/// Settings ▸ General ▸ Face: a picture of each face over its key; the chosen one latched.
struct FacePicker: View {
    @ObservedObject private var prefs = FacePrefs.shared
    @Environment(\.face) private var face

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Face.allCases) { f in
                let on = prefs.face == f
                Button { prefs.face = f } label: {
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
struct LEDRadio: View {
    let on: Bool
    var body: some View { LED(color: FaceTheme.led, lit: on, size: 7).frame(width: 12, height: 12) }
}

extension FaceTheme {
    /// A usage level's colour for text: Painter's, a little darker on the light Silver plate.
    func levelColor(_ p: Double?) -> Color {
        guard active && light else { return Color(nsColor: Painter.color(p, stale: false)) }
        // the level (ProfileCore's Level) in this face's own colours
        switch Level.of(p) {
        case .crimson: return levelCrimson
        case .red: return levelRed
        case .amber: return levelAmber
        case .green: return levelGreen
        case .none: return Color(nsColor: Painter.color(p, stale: false))
        }
    }

    /// An unlit meter segment or an empty bar: sunk into the plate (outside the window: the panels' own grey).
    var meterOff: AnyShapeStyle {
        active ? AnyShapeStyle(segOff.shadow(.inner(color: .black(light ? 0.12 : 0.5), radius: 0.6, y: 0.6)))
               : AnyShapeStyle(Color.primary.opacity(0.1))
    }
}

/// A picker drawn as separate keys in a strip, the chosen one latched with its strip lit (the history period).
struct KeyPicker<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Environment(\.face) private var face

    var body: some View {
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
struct StripDivider: View {
    @Environment(\.face) private var face
    var body: some View {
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
