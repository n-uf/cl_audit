// A small badge that says whose something is, on three channels: a colour, letters or a symbol, and a marker in its corner for the
// provider. Values only: what is asked for (`IdentityBadgeSpec`) and what is drawn for it on a face (`IdentityBadgeLayout`). CLUI
// draws it as a view (`IdentityBadgeView`), `IdentityBadgePainter` into a CGContext, both from the layout.

import CoreGraphics
import CoreText
import Foundation

/// How a badge shows whose it is.
public enum IdentityBadgeStyle: String, Codable, CaseIterable, Sendable {
    /// One to three letters on the colour: what a badge is unless something else is asked for.
    case monogram
    /// The letters on glass, the colour a ring round them.
    case ring
    /// One of the curated symbols on the colour (`IdentityBadgeSymbols`); the letters when it is none of them.
    case emblem
    /// A small picture of the app's own (its usage, say); the letters when it gives none.
    case usageTile

    public static let standard = IdentityBadgeStyle.monogram
}

/// How large a badge is at the standard text size, in points.
public enum IdentityBadgeSize: String, Codable, CaseIterable, Sendable {
    case small, regular, large

    public var side: CGFloat {
        switch self {
        case .small: return 18
        case .regular: return 20
        case .large: return 22
        }
    }
    /// The smallest and the largest the person's text size may make it.
    public var least: CGFloat { Self.small.side }
    public var most: CGFloat { (side * 1.35).rounded() }

    /// The side at `factor` times the standard text size, in whole points, held between `least` and `most`.
    public func scaled(by factor: CGFloat) -> CGFloat { min(max((side * factor).rounded(), least), most) }
}

/// The symbols an emblem may show: sixteen, each in the system since macOS 13 or before.
public enum IdentityBadgeSymbols {
    public static let all: [String] = [
        "briefcase", "house", "terminal", "sparkles", "bolt", "testtube.2", "globe", "building.2",
        "wrench", "cpu", "star", "flame", "shield", "leaf", "cube", "paperplane",
    ]
    private static let known = Set(all)

    public static func contains(_ symbol: String) -> Bool { known.contains(symbol) }
    /// The symbol if it is one of the sixteen, else nil.
    public static func validated(_ symbol: String?) -> String? { symbol.flatMap { known.contains($0) ? $0 : nil } }
}

/// The one to three letters that stand for a name.
public enum IdentityMonogram {
    public static let most = 3
    /// What stands for a name with no letter and no digit in it.
    public static let unknown = "?"

    /// The first letters of the first three words, or the first two letters of a single word, in capitals: "Personal" PE, "Work
    /// laptop" WL. Of an address, only what is before the @ counts. The same name always gives the same letters.
    public static func derived(from name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let spaced = trimmed.contains { $0.isWhitespace }
        let own = spaced ? trimmed[...] : trimmed.split(separator: "@").first ?? ""
        let words = own.filter { !"'’".contains($0) }.split { !Self.counts($0) }
        guard let first = words.first else { return unknown }
        return capitals(words.count == 1 ? String(first.prefix(2)) : String(words.prefix(most).compactMap(\.first)))
    }

    /// Letters somebody chose, as they are shown: letters and digits, capitals, three at most. nil when nothing is left.
    public static func cleaned(_ chosen: String?) -> String? {
        let kept = capitals((chosen ?? "").filter(counts))
        return kept.isEmpty ? nil : kept
    }

    private static func counts(_ c: Character) -> Bool { c.isLetter || c.isNumber }
    private static func capitals(_ s: String) -> String { String(s.uppercased().prefix(most)) }
}

/// The marker in a badge's corner: whose service this is. Worth its place only where there is more than one (`shown(providers:)`).
public struct IdentityProviderPip: Hashable, Codable, Sendable {
    /// The provider's name, for a screen reader.
    public var label: String
    public var tint: TokenColor
    /// One of `IdentityBadgeSymbols`, or a letter (of a longer word, its first). nil: the name's first letter. Give one where two
    /// providers' names start alike: the colour alone must not tell them apart.
    public var glyph: String?

    public init(label: String, tint: TokenColor, glyph: String? = nil) { self.label = label; self.tint = tint; self.glyph = glyph }

    /// The marker where there are two providers or more, else nil.
    public func shown(providers: Int) -> IdentityProviderPip? { providers >= 2 ? self : nil }

    /// What is drawn in it.
    public var mark: IdentityBadgeLayout.Mark {
        if let s = IdentityBadgeSymbols.validated(glyph) { return .symbol(s) }
        return .letters(String((IdentityMonogram.cleaned(glyph) ?? IdentityMonogram.derived(from: label)).prefix(1)))
    }
}

/// A badge as an app asks for it.
public struct IdentityBadgeSpec: Hashable, Codable, Sendable {
    /// Whose it is: read by a screen reader, and where the letters come from.
    public var name: String
    public var style: IdentityBadgeStyle
    public var tint: TokenColor
    /// Letters to show instead of the name's own.
    public var monogram: String?
    /// The emblem's symbol, one of `IdentityBadgeSymbols`.
    public var symbol: String?
    public var size: IdentityBadgeSize
    /// The provider's marker; nil: none is drawn.
    public var providerPip: IdentityProviderPip?
    /// false: muted, for a profile that is off. (A badge in a disabled view is muted too.)
    public var enabled: Bool

    public init(name: String, style: IdentityBadgeStyle = .standard, tint: TokenColor, monogram: String? = nil, symbol: String? = nil,
                size: IdentityBadgeSize = .regular, providerPip: IdentityProviderPip? = nil, enabled: Bool = true) {
        self.name = name; self.style = style; self.tint = tint; self.monogram = monogram; self.symbol = symbol
        self.size = size; self.providerPip = providerPip; self.enabled = enabled
    }

    public var letters: String { IdentityMonogram.cleaned(monogram) ?? IdentityMonogram.derived(from: name) }
    /// What a screen reader says: the name, then the provider where it is marked.
    public var spoken: String {
        let own = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = (providerPip?.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return [own.isEmpty ? letters : own, provider].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A badge as it is drawn on a face: its measures in points and its colours, every one opaque. The same spec, face and scale always give
/// the same layout. Letters and symbols are at 4.5:1 or more on what they are drawn on, muted ones too.
public struct IdentityBadgeLayout: Hashable, Sendable {
    public enum Mark: Hashable, Sendable {
        case letters(String)
        case symbol(String)
        /// The app's own picture.
        case tile
    }

    public let mark: Mark
    public let side: CGFloat
    /// The corners; half the side for a ring.
    public let radius: CGFloat
    /// The letters' or the symbol's size.
    public let markSize: CGFloat
    public let fill: TokenColor
    public let ink: TokenColor
    /// The ring in the badge's colour, and how wide it is; nil but for `.ring`.
    public let band: TokenColor?
    public let bandWidth: CGFloat
    /// The line round the badge, inside its edge: stronger in Increased Contrast.
    public let outline: TokenColor
    /// The corner marker; nil: none.
    public let pip: Pip?
    /// The badge is off. Its colours say so already; the app's own picture (`.tile`) is still to be faded.
    public let muted: Bool

    public struct Pip: Hashable, Sendable {
        public let mark: Mark
        public let side: CGFloat
        /// How far it reaches past the badge's corner, to the right and down.
        public let reach: CGFloat
        public let markSize: CGFloat
        public let fill: TokenColor
        public let ink: TokenColor
        /// The line that parts it from the badge.
        public let halo: TokenColor
    }

    /// `scale`: the person's text size over the standard one. `enabled`: whether the view it is in is. `hasTile`: the app gives a picture.
    public init(_ spec: IdentityBadgeSpec, theme: FaceTheme, scale: CGFloat = 1, enabled: Bool = true, hasTile: Bool = false) {
        let on = spec.enabled && enabled, side = spec.size.scaled(by: scale), ring = spec.style == .ring
        // the display's glass: opaque on every face, so what is behind the badge never matters
        let glass = theme.display.stops.last?.color ?? .black
        /// A colour solid, or a hint of it on the glass when muted (weak enough that the muted ink is read on it whatever the colour);
        /// and what is read on it.
        func painted(_ c: TokenColor) -> (fill: TokenColor, ink: TokenColor) {
            guard on else { return (c.opacity(0.13).over(glass), theme.ink.muted) }
            let solid = c.alpha < 1 ? c.over(glass) : c
            return (solid, .solidInk(on: solid))
        }

        switch spec.style {
        case .usageTile where hasTile: mark = .tile
        case .emblem: mark = IdentityBadgeSymbols.validated(spec.symbol).map(Mark.symbol) ?? .letters(spec.letters)
        case .monogram, .ring, .usageTile: mark = .letters(spec.letters)
        }

        muted = !on
        self.side = side
        radius = ring ? side / 2 : (side * 0.26).rounded()
        bandWidth = ring ? max(1.5, side * 0.1) : 0
        // (inside a ring only the square in its middle is free)
        markSize = Self.size(of: mark, side: side, room: ring ? side * 0.54 : side - 4)
        if ring {
            fill = glass; ink = on ? theme.ink.text : theme.ink.muted
            band = spec.tint.opacity(on ? 1 : 0.4).over(glass)
        } else {
            (fill, ink) = painted(spec.tint); band = nil
        }
        // (the band lies inside the line, so the line is over the fill on every style)
        outline = theme.ink.hairline.over(fill)
        pip = spec.providerPip.map { p in
            // (small enough, and far enough out, to leave the letters whole)
            let c = painted(p.tint), s = max(9, (side * 0.45).rounded())
            return Pip(mark: p.mark, side: s, reach: 4, markSize: Self.size(of: p.mark, side: s, room: s - 2.5),
                       fill: c.fill, ink: c.ink, halo: theme.highContrast ? theme.ink.hairline.over(glass) : glass)
        }
    }

    /// The size at which a mark fits: letters by how many there are, smaller still where they are wide.
    private static func size(of mark: Mark, side: CGFloat, room: CGFloat) -> CGFloat {
        switch mark {
        case .tile: return 0
        case .symbol: return min(side * 0.52, room * 0.8)
        case .letters(let s):
            let share: CGFloat = s.count <= 1 ? 0.6 : s.count == 2 ? 0.48 : 0.4
            let wide = BadgeLetters.width(BadgeLetters.line(s, font: BadgeLetters.font(100))) / 100
            return min(side * share, wide > 0 ? room / wide : side)
        }
    }
}

/// A badge's letters as CoreText sets them, in the system's bold. A font and a line may be made on any thread, so a layout may be too;
/// nothing is shared or kept here.
enum BadgeLetters {
    static func font(_ size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    static func line(_ s: String, font: CTFont, ink: TokenColor = .black) -> CTLine {
        let look: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): ink.cgColor]
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: look))
    }

    /// How far a line reaches along its baseline.
    static func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }
}
