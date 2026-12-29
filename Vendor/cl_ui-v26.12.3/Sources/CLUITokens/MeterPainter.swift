// The usage meter drawn straight into a CGContext, for where no SwiftUI is: a Dock tile, a menu bar item, a widget's picture. The same
// bar `UsageMeterBar` draws in a window, from the same tokens, but for its glow: nothing is painted outside the bar except the tick of
// time gone, which stands a little proud of it.

import CoreGraphics
import Foundation

public enum MeterPainter {
    /// Where the bar will stand at its reset if the present rate holds. The app works it out.
    public struct Pace: Hashable, Sendable {
        /// The percent then; may pass 100 (the tick sits at the end).
        public var projected: Double
        /// The limit runs out before its reset: the tick is red.
        public var over: Bool
        public init(projected: Double, over: Bool) { self.projected = projected; self.over = over }
    }

    // MARK: Measures (CLUI's ticks and segments are drawn by them too)

    /// The tick of time gone: how wide it is, and how tall across a bar.
    public static let elapsedWidth: CGFloat = 1.5
    public static func elapsedHeight(forBar h: CGFloat) -> CGFloat { h + (h < 4 ? 3 : 4) }
    /// The tick of the pace, as tall as the bar.
    public static let paceWidth: CGFloat = 2
    /// The room between two segments.
    public static let segmentGap: CGFloat = 3
    /// The dark edge round a tick, so it shows on any fill.
    static let edge: CGFloat = 0.75

    /// The room to leave above and below a bar with a tick of time gone.
    public static func overhang(forBar h: CGFloat) -> CGFloat { (elapsedHeight(forBar: h) - h) / 2 + edge }

    // MARK: Drawing

    /// Draws the meter into `rect` (its bar: see `overhang(forBar:)`). `segments`: separate lamps instead of one bar; they fall back to the
    /// bar where they'd be under a point wide. `segmentTone`: a lamp's colour by its place, 0…100 at its right end. `flipped`: y runs down
    /// in `ctx`, as in a flipped NSView or NSImage. The context is left as it was; no state is kept, so any thread may draw.
    public static func draw(_ value: UsageMeterValue, theme: FaceTheme, in ctx: CGContext, rect: CGRect, segments: Int? = nil, pace: Pace? = nil,
                            flipped: Bool = false, segmentTone: ((Double) -> LevelTone)? = nil) {
        let r = rect.standardized
        guard !r.isNull, !r.isInfinite, r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite, r.width > 0, r.height > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // (everything below has its origin at the bar's top left, y down)
        ctx.concatenate(flipped ? CGAffineTransform(translationX: r.minX, y: r.minY) : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: r.minX, ty: r.maxY))
        ctx.setShouldAntialias(true)

        let bar = Bar(value: value, theme: theme, ctx: ctx, size: r.size)
        if let n = segments, n > 0, (r.width + segmentGap) / CGFloat(n) - segmentGap >= 1 { bar.lamps(n, segmentTone) } else { bar.whole() }
        if let e = value.elapsed, e.isFinite {
            let h = elapsedHeight(forBar: r.height), x = MeterNumber.x(MeterNumber.share(e), tick: elapsedWidth, in: r.width), over = overhang(forBar: r.height)
            ctx.saveGState()
            // (its edge stands proud above and below, never past the bar's ends)
            ctx.clip(to: CGRect(x: 0, y: -over - 1, width: r.width, height: r.height + (over + 1) * 2))
            bar.tick(CGRect(x: x - elapsedWidth / 2, y: (r.height - h) / 2, width: elapsedWidth, height: h), radius: elapsedWidth / 2,
                     color: .white(theme.highContrast ? 1 : 0.9))
            ctx.restoreGState()
        }
        if let p = pace, !p.projected.isNaN {
            let x = MeterNumber.x(CGFloat(MeterNumber.position(p.projected)), tick: paceWidth, in: r.width)
            let ink = p.over ? (theme.highContrast ? theme.ink.levelRed : LevelPalette.color(.red)) : theme.ink.text.opacity(theme.highContrast ? 1 : 0.75)
            // (its edge too stays in the bar)
            ctx.clip(to: CGRect(origin: .zero, size: r.size))
            bar.tick(CGRect(x: x - paceWidth / 2, y: 0, width: paceWidth, height: r.height), radius: min(1, r.height / 2), color: ink)
        }
    }

    /// One drawing of a bar whose top left is the origin, y down.
    private struct Bar {
        let value: UsageMeterValue
        let theme: FaceTheme
        let ctx: CGContext
        let size: CGSize

        func whole() {
            let track = capsule(CGRect(origin: .zero, size: size))
            unlit(track)
            if value.share > 0 {
                let lit = capsule(CGRect(x: 0, y: 0, width: min(max(size.height, size.width * value.share), size.width), height: size.height))
                let c = paint(value.tone)
                if value.stale { hatch.fill(lit, in: ctx) }
                // the fill fades in at its left end; crimson, and Increased Contrast, are drawn whole
                else if value.tone == .crimson || theme.highContrast { fill(lit, c) }
                else { fade(lit, from: c.opacity(0.7), to: c) }
            }
            if theme.highContrast { outline(capsule(CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5))) }
        }

        func lamps(_ n: Int, _ tone: ((Double) -> LevelTone)?) {
            let w = (size.width + segmentGap) / CGFloat(n) - segmentGap, lit = value.lit(of: n)
            for i in 0..<n {
                let r = CGRect(x: CGFloat(i) * (w + segmentGap), y: 0, width: w, height: size.height), shape = rounded(r, 1.5)
                if i >= lit { unlit(shape) }
                else if value.stale { hatch.fill(shape, in: ctx) }
                else {
                    var c = paint(tone?(Double(i + 1) / Double(n) * 100) ?? value.tone)
                    // (a touch deeper on a light plate, as the view's)
                    if theme.light && !theme.highContrast { c.red = max(0, c.red - 0.08); c.green = max(0, c.green - 0.08); c.blue = max(0, c.blue - 0.08) }
                    fill(shape, c)
                }
                if theme.highContrast { outline(rounded(r.insetBy(dx: min(0.5, w / 2), dy: min(0.5, size.height / 2)), 1)) }
            }
        }

        func tick(_ r: CGRect, radius: CGFloat, color: TokenColor) {
            let shape = rounded(r, radius)
            // (only round it, not under it: the tick's own colour stays what it is)
            ctx.addPath(rounded(r.insetBy(dx: -edge, dy: -edge), radius + edge)); ctx.addPath(shape)
            ctx.setFillColor(TokenColor.black(theme.highContrast ? 1 : 0.35).cgColor); ctx.fillPath(using: .evenOdd)
            fill(shape, color)
        }

        // MARK: Its paints

        private var hatch: HatchSpec { .stale(light: theme.light, highContrast: theme.highContrast) }
        private func paint(_ tone: LevelTone) -> TokenColor { theme.highContrast ? theme.ink.level(tone) : LevelPalette.color(tone) }

        /// Sunk into the plate: two slivers of shade under its top edge. (No CGContext shadow: its offset and blur ignore the context's scale.)
        private func unlit(_ shape: CGPath) {
            fill(shape, theme.ink.segOff)
            guard !theme.highContrast else { return }
            ctx.saveGState()
            ctx.addPath(shape); ctx.clip()
            ctx.setFillColor(TokenColor.black(theme.light ? 0.06 : 0.25).cgColor)
            for y in [0.6, 1.2] as [CGFloat] {
                ctx.addPath(shape); ctx.addPath(shape, moved: y); ctx.fillPath(using: .evenOdd)
            }
            ctx.restoreGState()
        }

        private func fill(_ shape: CGPath, _ c: TokenColor) { ctx.setFillColor(c.cgColor); ctx.addPath(shape); ctx.fillPath() }

        private func fade(_ shape: CGPath, from a: TokenColor, to b: TokenColor) {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let g = CGGradient(colorsSpace: space, colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1])
            else { return fill(shape, b) }
            ctx.saveGState()
            ctx.addPath(shape); ctx.clip()
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: shape.boundingBoxOfPath.maxX, y: 0), options: [])
            ctx.restoreGState()
        }

        private func outline(_ shape: CGPath) {
            ctx.setStrokeColor(theme.ink.hairline.cgColor); ctx.setLineWidth(1)
            ctx.addPath(shape); ctx.strokePath()
        }

        private func capsule(_ r: CGRect) -> CGPath { rounded(r, .infinity) }
        private func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
            let r = r.standardized, c = min(radius, r.width / 2, r.height / 2)
            return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
        }
    }
}

private extension CGContext {
    func addPath(_ p: CGPath, moved y: CGFloat) { addPath(p.copy(using: [CGAffineTransform(translationX: 0, y: y)]) ?? p) }
}
