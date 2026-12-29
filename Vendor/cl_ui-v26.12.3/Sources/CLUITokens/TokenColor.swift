// A colour as a plain value: what every token is written in. No SwiftUI here, so a Dock tile plug-in can link these tokens and
// draw with them; CLUI turns one into a SwiftUI `Color` (`TokenColor.color`).

import AppKit
import CoreGraphics

/// A colour in sRGB or Display P3, with its opacity. Equal values are equal colours.
public struct TokenColor: Hashable, Codable, Sendable {
    public enum Space: String, Hashable, Codable, Sendable { case sRGB, displayP3 }

    public var space: Space
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(_ space: Space = .sRGB, red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.space = space; self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    /// An AppKit colour, as it is now (a dynamic one resolves to the appearance being drawn in).
    public init(_ c: NSColor) {
        let s = c.usingColorSpace(.sRGB) ?? .black
        self.init(red: s.redComponent, green: s.greenComponent, blue: s.blueComponent, alpha: s.alphaComponent)
    }

    /// 0xRRGGBB in sRGB.
    public static func hex(_ v: UInt32, _ a: Double = 1) -> TokenColor {
        TokenColor(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, alpha: a)
    }
    /// 0xRRGGBB in Display P3.
    public static func p3(_ v: UInt32, _ a: Double = 1) -> TokenColor {
        var c = hex(v, a); c.space = .displayP3; return c
    }
    public static let white = TokenColor(red: 1, green: 1, blue: 1)
    public static let black = TokenColor(red: 0, green: 0, blue: 0)
    public static let clear = TokenColor(red: 0, green: 0, blue: 0, alpha: 0)
    public static func white(_ a: Double) -> TokenColor { white.opacity(a) }
    public static func black(_ a: Double) -> TokenColor { black.opacity(a) }

    /// The same colour, its opacity multiplied by `a`.
    public func opacity(_ a: Double) -> TokenColor { var c = self; c.alpha = alpha * a; return c }

    public var nsColor: NSColor {
        switch space {
        case .sRGB: return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
        case .displayP3: return NSColor(displayP3Red: red, green: green, blue: blue, alpha: alpha)
        }
    }
    public var cgColor: CGColor { nsColor.cgColor }
}

// MARK: - Contrast

extension TokenColor {
    private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private static func encoded(_ v: Double) -> Double {
        let c = min(max(v, 0), 1)
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    /// The colour in sRGB (a Display P3 one outside it is held at its edge).
    public var inSRGB: TokenColor {
        guard space == .displayP3 else { return self }
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        return TokenColor(red: Self.encoded(1.2249 * r - 0.2247 * g), green: Self.encoded(-0.0420 * r + 1.0419 * g),
                          blue: Self.encoded(-0.0197 * r - 0.0786 * g + 1.0979 * b), alpha: alpha)
    }

    /// This colour painted over an opaque `ground`: what shows.
    public func over(_ ground: TokenColor) -> TokenColor {
        let a = inSRGB, b = ground.inSRGB
        func mix(_ x: Double, _ y: Double) -> Double { x * alpha + y * (1 - alpha) }
        return TokenColor(red: mix(a.red, b.red), green: mix(a.green, b.green), blue: mix(a.blue, b.blue))
    }

    /// WCAG's relative luminance (the opacity ignored).
    public var luminance: Double {
        let c = inSRGB
        return 0.2126 * Self.linear(c.red) + 0.7152 * Self.linear(c.green) + 0.0722 * Self.linear(c.blue)
    }

    /// WCAG's contrast ratio, 1…21, of this colour drawn on an opaque `ground`.
    public func contrast(on ground: TokenColor) -> Double {
        let a = over(ground).luminance, b = ground.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The solid ink for words on an opaque `fill`, a badge's say: `.black` or `.white`, whichever contrasts more (black on a tie).
    /// The better of the two is never under 4.5:1, whatever the fill.
    public static func solidInk(on fill: TokenColor) -> TokenColor {
        black.contrast(on: fill) >= white.contrast(on: fill) ? black : white
    }
}

// MARK: - Hex helpers

extension NSColor {
    /// 0xRRGGBB in sRGB.
    public static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor { TokenColor.hex(v, Double(a)).nsColor }
}

extension CGColor {
    /// 0xRRGGBB in sRGB.
    public static func hex(_ v: UInt32, _ a: CGFloat = 1) -> CGColor { TokenColor.hex(v, Double(a)).cgColor }
}
