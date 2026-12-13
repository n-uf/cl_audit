// audit_ui · the capacity item's picture in the menu bar (docs/design/capacity-widget-sketch.html, "The menu bar"): a gauge, the total now, then
// the next reset that brings capacity back and how much ("188% · Sat 09:00 +95%"), or, below the level in Settings, the countdown instead
// ("7% · in 1 d 6 h +95%") on a lit plate. It is drawn the way the profiles' icons are (MenuBarGlyph): an image whose drawing is done each time the
// menu bar draws it, so the ink follows the bar (white on a dark one, black on a light one) and the item reads on both.
//
// The gauge is what is left of everything there'd be with every account full, with a blue tick at one full week of the compared plan; it is red
// when lit. Lit is not told by colour alone: the plate has an outline, and the words change from a weekday to a countdown. Old numbers are told by a
// "~" before the total (and amber ink). All figures are monospaced digits, so the item doesn't change its width as the minutes go.
//
// A value in, an image out: it knows no setting and no name (the account that brings the next reset is in the item's menu, never in the bar).
import AppKit

public enum CapacityBarGlyph {
    public static let height: CGFloat = 18
    static let gaugeWidth: CGFloat = 24, gaugeHeight: CGFloat = 7

    /// The item's picture at `now`. `dark`: nil draws for the menu bar it is shown in; true or false for a dark or light bar (previews).
    public static func image(_ v: CapacityBarValue, now: Date, dark: Bool? = nil) -> NSImage {
        let d = v.drawn(now: now)
        let width = ceil(draw(d, dark: dark, measure: true))
        let img = NSImage(size: NSSize(width: max(width, 8), height: height), flipped: false) { _ in
            _ = draw(d, dark: dark, measure: false)
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = v.spoken(now: now)
        return img
    }

    /// How wide the picture is (for the checks: it must not change with the minutes).
    public static func width(_ v: CapacityBarValue, now: Date) -> CGFloat { ceil(draw(v.drawn(now: now), dark: true, measure: true)) }

    // MARK: colours

    private static func pick(_ dark: Bool?, dark d: NSColor, light l: NSColor) -> NSColor {
        if let dark { return dark ? d : l }
        return NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l }
    }
    private static func ink(_ dark: Bool?) -> NSColor { dark.map { $0 ? NSColor.white : NSColor.black } ?? NSColor.labelColor }
    /// The blue of the 100% line (the timeline's own, lighter on a dark bar and deeper on a light one).
    private static func blue(_ dark: Bool?) -> NSColor {
        pick(dark, dark: NSColor(red: 0x38 / 255, green: 0xbd / 255, blue: 0xf8 / 255, alpha: 1), light: NSColor(red: 0x0a / 255, green: 0x6a / 255, blue: 0xa1 / 255, alpha: 1))
    }
    private static func red(_ dark: Bool?) -> NSColor {
        pick(dark, dark: NSColor(red: 0xff / 255, green: 0x5a / 255, blue: 0x52 / 255, alpha: 1), light: NSColor(red: 0xc6 / 255, green: 0x28 / 255, blue: 0x28 / 255, alpha: 1))
    }
    private static func green(_ dark: Bool?) -> NSColor {
        pick(dark, dark: NSColor(red: 0x34 / 255, green: 0xd3 / 255, blue: 0x99 / 255, alpha: 1), light: NSColor(red: 0x0f / 255, green: 0x76 / 255, blue: 0x3d / 255, alpha: 1))
    }
    private static func amber(_ dark: Bool?) -> NSColor {
        pick(dark, dark: NSColor(red: 0xfb / 255, green: 0xb0 / 255, blue: 0x40 / 255, alpha: 1), light: NSColor(red: 0xa1 / 255, green: 0x5c / 255, blue: 0x00 / 255, alpha: 1))
    }

    // MARK: drawing

    private static func text(_ s: String, weight: NSFont.Weight, colour: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: weight), .foregroundColor: colour])
    }

    /// Draws the item (or only measures it); returns its width.
    @discardableResult
    private static func draw(_ d: CapacityBarValue.Drawn, dark: Bool?, measure: Bool) -> CGFloat {
        let pad: CGFloat = 7
        let lit = d.state == .lit
        let mid = height / 2
        var x: CGFloat = 0
        func put(_ s: NSAttributedString, gapAfter: CGFloat = 0) {
            let size = s.size()
            if !measure { s.draw(at: NSPoint(x: x, y: mid - size.height / 2)) }
            x += ceil(size.width) + gapAfter
        }
        // the plate is drawn first, once the width is known: a pass to measure, a pass to draw
        let total = ink(dark)
        let plate: CGFloat = measure ? 0 : widthOf(d)
        if !measure {
            let r = NSRect(x: 0.5, y: 0.5, width: plate - 1, height: height - 1)
            let p = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
            if lit {
                blue(dark).withAlphaComponent(0.22).setFill(); p.fill()
                blue(dark).withAlphaComponent(0.8).setStroke(); p.lineWidth = 1; p.stroke()
            } else {
                total.withAlphaComponent(0.08).setFill(); p.fill()
            }
        }
        x = pad
        // the gauge
        if !measure {
            let g = NSRect(x: x, y: mid - gaugeHeight / 2, width: gaugeWidth, height: gaugeHeight)
            let track = NSBezierPath(roundedRect: g, xRadius: 2, yRadius: 2)
            total.withAlphaComponent(0.28).setFill(); track.fill()
            if d.fill > 0 {
                NSGraphicsContext.saveGraphicsState()
                track.addClip()
                (lit ? red(dark) : total.withAlphaComponent(0.9)).setFill()
                NSRect(x: g.minX, y: g.minY, width: max(2, gaugeWidth * CGFloat(min(max(d.fill, 0), 1))), height: g.height).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            if let t = d.tick {
                // (a halo in the bar's own colour round the blue: on a light bar the fill is dark ink, and a blue line on it alone is lost)
                let tx = g.minX + gaugeWidth * CGFloat(min(max(t, 0), 1))
                pick(dark, dark: .black, light: .white).setFill()
                NSRect(x: tx - 1.75, y: g.minY - 2, width: 3.5, height: g.height + 4).fill()
                blue(dark).setFill()
                NSRect(x: tx - 0.75, y: g.minY - 1.5, width: 1.5, height: g.height + 3).fill()
            }
        }
        x += gaugeWidth + 6
        // the total ("~" before it while some number is old: amber ink as well, so the mark is not the colour alone)
        let totalColour = d.old ? amber(dark) : total
        put(text((d.old ? "~" : "") + d.total, weight: .semibold, colour: d.state == .nothing ? total.withAlphaComponent(0.6) : totalColour))
        if let tail = d.tail {
            put(text(" · ", weight: .regular, colour: total.withAlphaComponent(0.45)))
            put(text(tail, weight: lit ? .semibold : .medium, colour: total.withAlphaComponent(0.92)))
            if let a = d.amount { put(text(" " + a, weight: .semibold, colour: green(dark))) }
        }
        return x + pad
    }

    /// The width the item draws at (a measuring pass).
    private static func widthOf(_ d: CapacityBarValue.Drawn) -> CGFloat { ceil(draw(d, dark: true, measure: true)) }
}
