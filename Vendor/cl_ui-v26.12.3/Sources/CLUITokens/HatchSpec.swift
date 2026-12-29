// Old numbers' fill: diagonal stripes, light and dark grey, in place of a level's colour, so a bar reads "don't trust this" and not
// a style. One geometry for the Dock tile, the menus and the panels.

import AppKit
import CoreGraphics

/// Stripes at 45°, half the period wide, on a ground.
public struct HatchSpec: Hashable, Sendable {
    /// A light and a dark stripe across, along the bar.
    public var period: CGFloat
    public var stripe: TokenColor
    public var ground: TokenColor

    public init(period: CGFloat = 8, stripe: TokenColor, ground: TokenColor) {
        self.period = period; self.stripe = stripe; self.ground = ground
    }

    /// The stripes for old numbers, on a dark plate or a light one.
    public static func stale(light: Bool, highContrast: Bool = false, period: CGFloat = 8) -> HatchSpec {
        switch (light, highContrast) {
        case (false, false): return HatchSpec(period: period, stripe: .hex(0xa3a3ad), ground: .hex(0x5e5e66))
        case (true, false): return HatchSpec(period: period, stripe: .hex(0xc6c6cc), ground: .hex(0x7e7e86))
        case (false, true): return HatchSpec(period: period, stripe: .hex(0xf2f2f5), ground: .hex(0x6a6a72))
        case (true, true): return HatchSpec(period: period, stripe: .hex(0xb9b9c0), ground: .hex(0x2e2e33))
        }
    }

    /// Stripes of one colour on a clear ground (a menu bar icon macOS colours itself).
    public static func ink(_ c: TokenColor, period: CGFloat = 8) -> HatchSpec { HatchSpec(period: period, stripe: c, ground: .clear) }

    /// The stripes that cover `r`: each from the left of it (less its height) to past its right.
    public func stripes(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        guard period > 0, !r.isEmpty, !r.isInfinite else { return p }
        var x = r.minX - r.height - period
        while x < r.maxX + period {
            p.addLines(between: [CGPoint(x: x, y: r.minY), CGPoint(x: x + period / 2, y: r.minY),
                                 CGPoint(x: x + period / 2 + r.height, y: r.maxY), CGPoint(x: x + r.height, y: r.maxY)])
            p.closeSubpath()
            x += period
        }
        return p
    }

    /// Fills `path` with the stripes.
    public func fill(_ path: CGPath, in ctx: CGContext) {
        let r = path.boundingBoxOfPath
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.addPath(path); ctx.clip()
        if ground.alpha > 0 { ctx.setFillColor(ground.cgColor); ctx.fill(r) }
        ctx.setFillColor(stripe.cgColor)
        ctx.addPath(stripes(in: r)); ctx.fillPath()
    }

    /// Fills an AppKit path in the context being drawn in.
    public func fill(_ path: NSBezierPath) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = path.bounds
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        path.addClip()
        fill(CGPath(rect: r, transform: nil), in: ctx)
    }

    /// The stripes as a square tile that repeats without a seam.
    public func tile() -> NSImage {
        let spec = self
        return NSImage(size: NSSize(width: period, height: period), flipped: true) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            spec.fill(CGPath(rect: r, transform: nil), in: ctx)
            return true
        }
    }
}
