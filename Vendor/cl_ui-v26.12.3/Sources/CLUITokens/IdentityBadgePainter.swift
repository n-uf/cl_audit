// The identity badge drawn straight into a CGContext, for where no SwiftUI is: a Dock tile, a menu item, a menu bar item, a widget's
// picture. The same badge `IdentityBadgeView` draws in a window, from the same `IdentityBadgeLayout`.

import AppKit
import CoreGraphics
import CoreText

public enum IdentityBadgePainter {
    /// How wide the line is that parts the marker from the badge.
    static let halo: CGFloat = 1

    /// How far the marker, with its line, reaches past the badge's square, to the right and down, in the layout's own points; 0 with none.
    public static func overhang(_ layout: IdentityBadgeLayout) -> CGFloat { layout.pip.map { $0.reach + halo } ?? 0 }

    /// Draws a badge at the size of `rect`: its square is the largest that fits, in the middle, and everything grows with it (a Dock tile's
    /// may be 64 pt). The marker hangs over the square's right and lower edges: leave `overhang(_:)` there, times the square's side over
    /// the layout's.
    ///
    /// `flipped`: y runs down in `ctx`, as in a flipped NSView or NSImage. `tile`: draws the app's own picture into the square it is given, in
    /// the context's own coordinates, for a layout that shows one. The context is left as it was, and what it has set (an alpha, a shadow)
    /// falls on the badge as one picture. No state is kept, so any thread may draw.
    public static func draw(_ layout: IdentityBadgeLayout, in ctx: CGContext, rect: CGRect, flipped: Bool = false, tile: ((CGContext, CGRect) -> Void)? = nil) {
        let r = rect.standardized
        guard !r.isNull, !r.isInfinite, r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite, r.width > 0, r.height > 0 else { return }
        let k = min(r.width, r.height) / layout.side
        let square = CGRect(x: r.midX - layout.side * k / 2, y: r.midY - layout.side * k / 2, width: layout.side * k, height: layout.side * k)
        let over = overhang(layout) * k
        let text = ctx.textMatrix       // (not part of the state that is saved)
        ctx.saveGState()
        defer { ctx.restoreGState(); ctx.textMatrix = text }
        ctx.beginTransparencyLayer(in: CGRect(x: square.minX, y: square.minY - (flipped ? 0 : over), width: square.width + over, height: square.height + over).insetBy(dx: -k, dy: -k), auxiliaryInfo: nil)
        defer { ctx.endTransparencyLayer() }
        // from the badge's points, y down from its top left, to the context's
        let place = flipped ? CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: square.minX, ty: square.minY)
                            : CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: square.minX, ty: square.maxY)
        ctx.setShouldAntialias(true)
        // (a badge's ground isn't the context's: letters smoothed for that would have coloured edges)
        ctx.setShouldSmoothFonts(false); ctx.setShouldSubpixelPositionFonts(true); ctx.setShouldSubpixelQuantizeFonts(false)

        if layout.mark == .tile, let tile { picture(tile, layout, in: ctx, square: square, place: place) }
        ctx.concatenate(place)
        let whole = CGRect(x: 0, y: 0, width: layout.side, height: layout.side)
        if layout.mark != .tile || tile == nil { fill(outline(layout, whole), layout.fill, in: ctx) }
        if let band = layout.band {
            ctx.setStrokeColor(band.cgColor); ctx.setLineWidth(layout.bandWidth)
            ctx.strokeEllipse(in: whole.insetBy(dx: 1 + layout.bandWidth / 2, dy: 1 + layout.bandWidth / 2))
        }
        mark(layout.mark, size: layout.markSize, ink: layout.ink, in: ctx, middle: CGPoint(x: whole.midX, y: whole.midY))
        ctx.setStrokeColor(layout.outline.cgColor); ctx.setLineWidth(1)
        ctx.addPath(outline(layout, whole, inset: 0.5)); ctx.strokePath()

        if let p = layout.pip {
            let r = CGRect(x: layout.side - p.side + p.reach, y: layout.side - p.side + p.reach, width: p.side, height: p.side)
            fill(CGPath(ellipseIn: r.insetBy(dx: -halo, dy: -halo), transform: nil), p.halo, in: ctx)
            fill(CGPath(ellipseIn: r, transform: nil), p.fill, in: ctx)
            mark(p.mark, size: p.markSize, ink: p.ink, in: ctx, middle: CGPoint(x: r.midX, y: r.midY))
        }
    }

    /// Draws what `spec` asks for on a face. (Where its size matters, at a larger text size say, make the layout and draw that.)
    public static func draw(_ spec: IdentityBadgeSpec, theme: FaceTheme, in ctx: CGContext, rect: CGRect, flipped: Bool = false, tile: ((CGContext, CGRect) -> Void)? = nil) {
        draw(IdentityBadgeLayout(spec, theme: theme, hasTile: tile != nil), in: ctx, rect: rect, flipped: flipped, tile: tile)
    }

    /// The badge as an AppKit image, for a menu item or a menu bar item: sharp at any scale, with room for its marker, and lined up by its
    /// square. Not a template: it keeps its colours. VoiceOver reads whose it is.
    public static func image(_ spec: IdentityBadgeSpec, theme: FaceTheme, scale: CGFloat = 1) -> NSImage {
        let l = IdentityBadgeLayout(spec, theme: theme, scale: scale), over = overhang(l)
        let img = NSImage(size: NSSize(width: l.side + over, height: l.side + over), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(l, in: ctx, rect: CGRect(x: 0, y: 0, width: l.side, height: l.side), flipped: true)
            return true
        }
        img.cacheMode = .never      // (drawn anew for each place and scale, never a small picture blown up)
        img.alignmentRect = NSRect(x: 0, y: over, width: l.side, height: l.side)
        img.isTemplate = false
        img.accessibilityDescription = spec.spoken
        return img
    }

    // MARK: - Its parts

    /// The badge's edge, `inset` inside it.
    private static func outline(_ l: IdentityBadgeLayout, _ whole: CGRect, inset: CGFloat = 0) -> CGPath {
        let r = whole.insetBy(dx: inset, dy: inset)
        return l.band != nil ? CGPath(ellipseIn: r, transform: nil) : ContinuousCorners.path(in: r, radius: l.radius - inset)
    }

    private static func fill(_ shape: CGPath, _ c: TokenColor, in ctx: CGContext) { ctx.setFillColor(c.cgColor); ctx.addPath(shape); ctx.fillPath() }

    /// The app's own picture, cut to the badge's corners; nearly grey and faded on a muted one.
    private static func picture(_ tile: (CGContext, CGRect) -> Void, _ l: IdentityBadgeLayout, in ctx: CGContext, square: CGRect, place: CGAffineTransform) {
        var place = place
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.addPath(outline(l, CGRect(x: 0, y: 0, width: l.side, height: l.side)).copy(using: &place) ?? CGPath(rect: square, transform: nil)); ctx.clip()
        ctx.setFillColor(l.fill.cgColor); ctx.fill(square)
        ctx.setAlpha(l.muted ? 0.55 : 1)
        ctx.beginTransparencyLayer(in: square, auxiliaryInfo: nil)
        // (on the badge's own fill, so the grey below has no holes to show in)
        ctx.setFillColor(l.fill.cgColor); ctx.fill(square)
        ctx.saveGState(); tile(ctx, square); ctx.restoreGState()
        if l.muted {
            ctx.setBlendMode(.saturation); ctx.setFillColor(TokenColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.85).cgColor); ctx.fill(square)
        }
        ctx.endTransparencyLayer()
    }

    /// Letters or a symbol, their middle at `middle` (y down).
    private static func mark(_ m: IdentityBadgeLayout.Mark, size: CGFloat, ink: TokenColor, in ctx: CGContext, middle: CGPoint) {
        switch m {
        case .tile: break
        case .letters(let s):
            let font = BadgeLetters.font(size), line = BadgeLetters.line(s, font: font, ink: ink)
            // (capitals and digits: their middle is half way up a capital)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = CGPoint(x: middle.x - BadgeLetters.width(line) / 2, y: middle.y + CTFontGetCapHeight(font) / 2)
            CTLineDraw(line, ctx)
        case .symbol(let name):
            // (made large and drawn down to size: a small one's measures are whole points, and a Dock tile's would be soft)
            let large: CGFloat = 200, look = NSImage.SymbolConfiguration(pointSize: large, weight: .bold, scale: .medium)
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
            let w = image.size.width * size / large, h = image.size.height * size / large
            let r = CGRect(x: middle.x - w / 2, y: middle.y - h / 2, width: w, height: h)
            // the symbol's shape, then the ink wherever it is
            let room = r.insetBy(dx: -1, dy: -1)
            ctx.saveGState()
            ctx.beginTransparencyLayer(in: room, auxiliaryInfo: nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            ctx.setBlendMode(.sourceIn); ctx.setFillColor(ink.cgColor); ctx.fill(room)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }
}

/// A rectangle with the system's continuous corners (SwiftUI's `.continuous`), which neither CoreGraphics nor AppKit draws: each side
/// begins to bend 1.53 radii before its corner.
enum ContinuousCorners {
    private static let start: CGFloat = 1.52866483

    static func path(in r: CGRect, radius: CGFloat) -> CGPath {
        // (no room for the bend: round corners)
        guard radius > 0, radius * start * 2 <= min(r.width, r.height) else {
            let c = max(0, min(radius, r.width / 2, r.height / 2))
            return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
        }
        let p = CGMutablePath()
        // each corner, clockwise: where it is, along the side that comes to it and along the one that leaves it
        let corners: [(at: CGPoint, back: CGVector, on: CGVector)] = [
            (CGPoint(x: r.maxX, y: r.minY), CGVector(dx: -1, dy: 0), CGVector(dx: 0, dy: 1)),
            (CGPoint(x: r.maxX, y: r.maxY), CGVector(dx: 0, dy: -1), CGVector(dx: -1, dy: 0)),
            (CGPoint(x: r.minX, y: r.maxY), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1)),
            (CGPoint(x: r.minX, y: r.minY), CGVector(dx: 0, dy: 1), CGVector(dx: 1, dy: 0)),
        ]
        for (i, c) in corners.enumerated() {
            func at(_ back: CGFloat, _ on: CGFloat) -> CGPoint {
                CGPoint(x: c.at.x + (c.back.dx * back + c.on.dx * on) * radius, y: c.at.y + (c.back.dy * back + c.on.dy * on) * radius)
            }
            if i == 0 { p.move(to: at(start, 0)) } else { p.addLine(to: at(start, 0)) }
            p.addCurve(to: at(0.63149399, 0.07491100), control1: at(1.08849323, 0), control2: at(0.86840689, 0))
            p.addCurve(to: at(0.07491100, 0.63149399), control1: at(0.37282392, 0.16905899), control2: at(0.16905899, 0.37282392))
            p.addCurve(to: at(0, start), control1: at(0, 0.86840689), control2: at(0, 1.08849323))
        }
        p.closeSubpath()
        return p
    }
}
