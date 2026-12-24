// Old numbers: the warning triangle, and how old they are.

import AppKit
import SwiftUI

/// An amber warning triangle, rounded, with a dark exclamation mark cut into it: what stands for numbers too old to trust.
public struct StaleIcon: View {
    public var size: CGFloat
    /// What a screen reader says of it.
    public var words: String
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(size: CGFloat = 16, words: String = "Old numbers") { self.size = size; self.words = words }

    /// The amber old numbers are said in, on a light plate or a dark one.
    public static func amber(light: Bool, highContrast: Bool = false) -> TokenColor {
        light ? .hex(highContrast ? 0x6b3700 : 0xa85f00) : .hex(highContrast ? 0xffc04d : 0xffb24a)
    }

    /// The exclamation mark on that amber: white on the dark amber of a light plate, near-black on the bright one.
    public static func markColor(light: Bool) -> TokenColor { light ? .white : .hex(0x1c1c1e) }

    public var body: some View {
        let light = StaleHatch.onLight(face, scheme)
        ZStack {
            Path(Self.triangle()).fill(Self.amber(light: light, highContrast: face.highContrast).color)
            Path(Self.mark()).fill(Self.markColor(light: light).color)
        }
        .frame(width: 16, height: 16)
        .scaleEffect(size / 16)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityAddTraits(.isImage)
    }

    /// The triangle in a 16-point square, y down.
    static func triangle() -> CGPath {
        let p = CGMutablePath()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        p.move(to: at(8, 1.6))
        p.addCurve(to: at(9.15, 2.3), control1: at(8.5, 1.6), control2: at(8.9, 1.85))
        p.addLine(to: at(15.05, 12.6))
        p.addCurve(to: at(13.9, 14.6), control1: at(15.55, 13.5), control2: at(14.9, 14.6))
        p.addLine(to: at(2.1, 14.6))
        p.addCurve(to: at(0.95, 12.6), control1: at(1.1, 14.6), control2: at(0.45, 13.5))
        p.addLine(to: at(6.85, 2.3))
        p.addCurve(to: at(8, 1.6), control1: at(7.1, 1.85), control2: at(7.5, 1.6))
        p.closeSubpath()
        return p
    }

    static func mark() -> CGPath {
        let p = CGMutablePath()
        p.addRoundedRect(in: CGRect(x: 7.1, y: 5.2, width: 1.8, height: 5), cornerWidth: 0.9, cornerHeight: 0.9)
        p.addEllipse(in: CGRect(x: 8 - 1.05, y: 12.2 - 1.05, width: 2.1, height: 2.1))
        return p
    }

    /// The same icon as an AppKit image, for a menu bar item. Not a template: it is amber on any menu bar. Another `amber` may need
    /// another `mark`, the exclamation mark's colour (`markColor(light:)`). `description` is what VoiceOver reads.
    public static func image(amber: TokenColor = StaleIcon.amber(light: false), mark: TokenColor = StaleIcon.markColor(light: false),
                             description: String) -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(amber.cgColor); ctx.addPath(triangle()); ctx.fillPath()
            ctx.setFillColor(mark.cgColor); ctx.addPath(Self.mark()); ctx.fillPath()
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = description
        return img
    }
}

/// How old the numbers are ("3h"), beside the triangle. Three characters wide whatever the age, so nothing beside it moves as "59m"
/// becomes "1h".
public struct StaleAgeBadge: View {
    public let age: String
    public var icon: Bool
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(age: String, icon: Bool = true) { self.age = age; self.icon = icon }

    public var body: some View {
        HStack(spacing: SpaceScale.tight) {
            if icon { StaleIcon(size: 12) }
            Text(age + String(repeating: "\u{00A0}", count: max(0, 3 - age.count)))
                .font(.system(size: 11, weight: .semibold, design: .monospaced)).lineLimit(1).fixedSize()
                .foregroundStyle(StaleIcon.amber(light: StaleHatch.onLight(face, scheme), highContrast: face.highContrast).color)
        }
        .labelEdgeWatch(age)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Old numbers, \(age) old")
    }
}
