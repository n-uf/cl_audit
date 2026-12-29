// What must hold for every control in every look. Each audit gives back what is wrong, in words: nothing wrong is an empty list. The
// tests assert that and the bench prints it, so both judge by the same rules.

import AppKit
import cl_ui
import SwiftUI

@MainActor public enum Audits {
    // MARK: Cut labels

    public static func cutLabels(_ stage: Stage, _ v: Variant) -> [String] {
        (stage.frames.count > 40 ? [] : ["\(v): only \(stage.frames.count) labels are watched"]) + stage.cut.map { "\(v): \($0)" }
    }

    // MARK: Screen reader

    /// Roles a person can act on.
    static let interactive: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXTextField", "AXPopUpButton", "AXMenuButton", "AXSlider", "AXSwitch", "AXTabButton", "AXLink"]

    public static func accessibility(_ stage: Stage, _ v: Variant) -> [String] {
        let all = stage.elements, acts = all.filter { interactive.contains($0.role) }
        var bad: [String] = []
        for e in acts where e.label.trimmingCharacters(in: .whitespaces).isEmpty { bad.append("\(v): a \(e.role) with no label (value \"\(e.value)\")") }
        for e in acts where ["AXCheckBox", "AXSwitch"].contains(e.role) && e.value.isEmpty { bad.append("\(v): the switch \"\(e.label)\" says no value") }
        for e in all where e.role == "AXImage" && e.label.isEmpty { bad.append("\(v): a picture with no words") }
        // nothing vacuous: the sheet's controls are there to be judged
        for (role, least) in [("AXButton", 40), ("AXCheckBox", 2), ("AXTextField", 2)] {
            let n = acts.filter { $0.role == role }.count
            if n < least { bad.append("\(v): \(n) elements of role \(role), at least \(least) expected") }
        }
        let labels = Set(all.map(\.label))
        for must in ["Show the service's status problems", "About Show the service's status problems", "Less: Every", "More: Every", "Silver face", "Teal", "Bars", "Switch account", "Week",
                     "Old numbers, 3h old", "Warning: Signed out", "Name, e.g. Personal", "ahead of pace"] where !labels.contains(must) {
            bad.append("\(v): nothing is called \"\(must)\"")
        }
        // a chosen one says so: one in each picker, and each chip that is on
        for chosen in ["Settings", "Week", "Black", "Large", "Command", "Keys", "Black face", "Teal", "Twin rings", "while open", "Mornings"]
        where !acts.contains(where: { $0.label == chosen && $0.selected }) { bad.append("\(v): \"\(chosen)\" is chosen and doesn't say so") }
        return bad
    }

    // MARK: Contrast

    /// What a gradient's stops look like over an opaque ground.
    static func seen(_ stops: [GradientStop], over ground: TokenColor = .black) -> [TokenColor] { stops.map { $0.color.over(ground) } }
    static func seen(_ s: Surface, over ground: TokenColor) -> [TokenColor] {
        switch s {
        case .raised(let f): return seen(f.stops, over: ground)
        case .recessed(let w): return seen(w.stops, over: ground)
        }
    }

    /// An ink, what it is printed on, and the ratio it must reach.
    typealias Pair = (what: String, ink: TokenColor, on: [TokenColor], least: Double)

    /// Every ink of words on a face and what it is printed on: 4.5, with Increased Contrast and without.
    static func words(_ t: FaceTheme) -> [Pair] {
        let i = t.ink
        let plate = seen(t.module.stops), chassis = seen(t.chassis.stops)
        let under = plate.last ?? .black
        let win = seen(t.win.stops, over: under), track = seen(t.track.stops, over: under), glass = seen(t.display.stops, over: under)
        let key = seen(t.key.stops), down = seen(t.keyDown.stops), page = seen(t.pageKey.stops), pageDown = seen(t.pageKeyDown.stops), primary = seen(t.primary.stops)
        var p: [(String, TokenColor, [TokenColor])] = []
        for (name, ink) in [("text", i.text), ("soft", i.soft), ("muted", i.muted), ("faint", i.faint), ("print", i.print), ("link", i.link), ("caution", i.caution),
                            ("danger", i.danger), ("ok", i.ok)] { p.append((name, ink, plate + chassis + win)) }
        for tone in LevelTone.allCases { p.append(("level \(tone)", i.level(tone), plate + chassis + win)) }
        p.append(("legend", i.legend, key + down))
        p.append(("a tile's second line", TileText.subInk(t), key + down))
        p.append(("page legend", i.pageLegend, page + pageDown))
        p.append(("primary legend", i.primaryLegend, primary))
        p.append(("track legend", i.trackLegend, track))
        p.append(("menu text", i.menuText, [i.menuFill]))
        p.append(("menu prompt", i.menuPrompt, [i.menuFill]))
        for tone in DisplayWindow.Tone.allCases { p.append(("display \(tone)", tone.ink(t), glass)) }
        for tone in DisplayWindow.Tone.allCases { p.append(("display \(tone), second part", tone.dimInk(t), glass)) }
        p.append(("stale words", StaleIcon.amber(light: t.light, highContrast: t.highContrast), plate + win))
        p.append(("column heading", ColumnHead.ink(t), plate + chassis + win))
        let tabs = SegTabsLook.colours(t), tabTrack = (plate + chassis + win).map { tabs.track.over($0) }
        p.append(("tab", tabs.idle, tabTrack))
        p.append(("tab under the pointer", tabs.hover, tabTrack))
        p.append(("chosen tab", tabs.selected, tabTrack.flatMap { [tabs.plateTop.over($0), tabs.plateBottom.over($0)] }))
        for b in badges(t) { p.append((b.what, b.layout.ink, [b.layout.fill])); if let pip = b.layout.pip { p.append(("\(b.what), its marker", pip.ink, [pip.fill])) } }
        return p.map { (what: $0.0, ink: $0.1, on: $0.2, least: 4.5) }
    }

    /// A badge in every style and accent colour, as it is and muted, each with a provider's marker in that colour. (An app's own picture is
    /// not judged: `.usageTile` is the letters here.)
    static func badges(_ t: FaceTheme) -> [(what: String, layout: IdentityBadgeLayout)] {
        IdentityBadgeStyle.allCases.flatMap { style in Samples.accents.indices.flatMap { n in [true, false].map { on in
            let c = Samples.accents[n]
            let spec = IdentityBadgeSpec(name: "Sample", style: style, tint: c, symbol: "cube", providerPip: IdentityProviderPip(label: "First", tint: c), enabled: on)
            return ("badge \(style.rawValue), accent \(n)\(on ? "" : ", muted")", IdentityBadgeLayout(spec, theme: t))
        } } }
    }

    /// Increased Contrast's every pair: the words, and 3 for the parts of a control.
    static func pairs(_ t: FaceTheme) -> [Pair] {
        let i = t.ink
        let plate = seen(t.module.stops), chassis = seen(t.chassis.stops)
        let under = plate.last ?? .black
        let win = seen(t.win.stops, over: under), track = seen(t.track.stops, over: under)
        let strip = seen(t.strip, over: under)
        let key = seen(t.key.stops), down = seen(t.keyDown.stops)
        var p: [(String, TokenColor, [TokenColor], Double)] = []
        for tone in LevelTone.allCases {
            p.append(("tile \(tone), white on it", .white, [LevelPalette.highContrast(tone, role: .tile)], 4.5))
            // a meter's lit part beside its unlit part
            p.append(("meter \(tone)", i.level(tone), (plate + win).map { i.segOff.over($0) }, 3))
        }
        // the outlines of controls against what is round them
        for (name, ring) in [("key", t.key.ring), ("key down", t.keyDown.ring), ("page key", t.pageKey.ring), ("page key down", t.pageKeyDown.ring), ("primary key", t.primary.ring)] {
            p.append(("\(name) outline", ring ?? .clear, plate + chassis + strip, 3))
        }
        p.append(("chosen segment outline", t.key.ring ?? .clear, track, 3))
        p.append(("module outline", t.module.ring ?? .clear, chassis, 3))
        for (name, ring, ground) in [("window", t.win.ring, plate), ("track", t.track.ring, plate), ("display", t.display.ring, plate), ("window inside", t.win.ring, win), ("track inside", t.track.ring, track)] {
            p.append(("\(name) outline", ring ?? .clear, ground, 3))
        }
        p.append(("rule", i.rule, plate, 3))
        // a lamp: lit against unlit, and the unlit one's ring on its key
        p.append(("lamp on against off", LampInk.ledOn, [i.ledOff], 3))
        p.append(("lamp ring", i.ledRing, key + down, 3))
        // the focus ring on every plate, and against the halo that parts it from the control
        p.append(("focus ring", i.focusRing, plate + chassis + win + track + strip, 3))
        p.append(("focus halo", i.focusRing, plate.map { i.focusHalo.over($0) }, 3))
        // the tabs, the same on every face (their words: `words`)
        p.append(("chosen tab outline", SegTabsLook.strongPlateRing, [SegTabsLook.strongTrack], 3))
        // a badge's line against what is round it
        for b in badges(t) { p.append(("\(b.what), its outline", b.layout.outline, plate + chassis + win, 3)) }
        // stripes
        let h = HatchSpec.stale(light: t.light, highContrast: true)
        p.append(("stripes", h.stripe, [h.ground], 2))
        return words(t) + p.map { (what: $0.0, ink: $0.1, on: $0.2, least: $0.3) }
    }

    /// The pairs that fall short of their ratio, on the worst of their grounds.
    private static func short(_ pairs: [Pair], on face: Face) -> [String] {
        pairs.compactMap { p in
            let worst = p.on.map { p.ink.contrast(on: $0) }.min() ?? 0
            return worst < p.least ? "\(face.rawValue): \(p.what) is \(String(format: "%.2f", worst)):1, at least \(p.least) needed" : nil
        }
    }

    /// A face as it is without Increased Contrast: every ink of words reaches 4.5:1 (WCAG AA). Outlines and lamps are not judged here.
    public static func wordContrast(_ face: Face) -> [String] { short(words(FaceTheme.of(face)), on: face) }

    /// Increased Contrast on a face: every pair reaches its ratio, every outline is at least 32% strong, and no plate is brushed.
    public static func contrast(_ face: Face) -> [String] { contrast(FaceTheme.of(face, highContrast: true)) }

    public static func contrast(_ t: FaceTheme) -> [String] {
        let face = t.face
        var bad = short(pairs(t), on: face)
        var lines: [(String, TokenColor?)] = [("rule", t.ink.rule), ("hairline", t.ink.hairline), ("window", t.win.ring), ("track", t.track.ring), ("chart", t.chart.ring), ("display", t.display.ring)]
        var grains: [(String, GrainSpec?)] = [("track", t.track.grain), ("window", t.win.grain), ("chart", t.chart.grain), ("display", t.display.grain)]
        for (name, f) in [("chassis", t.chassis), ("module", t.module), ("key", t.key), ("key down", t.keyDown), ("page key", t.pageKey), ("page key down", t.pageKeyDown), ("primary", t.primary)] {
            lines.append((name, f.ring)); grains.append((name, f.grain))
        }
        switch t.strip {
        case .raised(let f): lines.append(("strip", f.ring)); grains.append(("strip", f.grain))
        case .recessed(let w): lines.append(("strip", w.ring)); grains.append(("strip", w.grain))
        }
        for (name, c) in lines where (c?.alpha ?? 0) < 0.32 { bad.append("\(face.rawValue): the \(name) outline is \(Int((c?.alpha ?? 0) * 100))% strong, at least 32% needed") }
        for (name, g) in grains where g != nil { bad.append("\(face.rawValue): the \(name) is brushed behind its text") }
        return bad
    }
}
