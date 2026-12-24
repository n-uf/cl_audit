// Lights: LEDs, the strip on a latched key, and what pulses while something is under way.

import AppKit
import SwiftUI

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
            .accessibilityHidden(true)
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
        let off = bezel && face.light && !face.highContrast ? Color.hex(0x4a4744) : face.ledOff
        Circle().fill(lit ? color : off).frame(width: size, height: size)
            .shadow(color: lit ? color.opacity(0.85) : .clear, radius: 3)
            .overlay(Circle().fill(Color.clear.shadow(.inner(color: .black(lit ? 0 : 0.5), radius: 0.5, y: 0.5))))
            .overlay {
                // Increased Contrast: a ring in the face's strongest ink, so lit and unlit both show on any key
                if face.highContrast { Circle().stroke(face.ink.ledRing.color, lineWidth: 1).padding(-0.5) }
                else if bezel { Circle().stroke(Color.black.opacity(0.6), lineWidth: 1.5).padding(-0.75) }
            }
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

    /// The pulse, 0…1, at a moment: one breath every 1.1 s.
    static func phase(_ at: Date) -> Double { (sin(at.timeIntervalSinceReferenceDate * 2 * .pi / 1.1) + 1) / 2 }

    var body: some View {
        if still {
            LED(color: color)
        } else if let f = Self.frozen {
            LED(color: color).opacity(0.25 + 0.75 * f)
        } else {
            TimelineView(.animation) { ctx in LED(color: color).opacity(0.25 + 0.75 * Self.phase(ctx.date)) }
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

/// A key's symbol lit like an LED and pulsing while something is under way (the refresh arrow while updating). With Reduce
/// motion it stays lit instead.
public struct PulsingSymbol: View {
    public let name: String
    public var size: CGFloat = 10
    public var color: Color = FaceTheme.ledOn
    @Environment(\.accessibilityReduceMotion) private var still
    public init(name: String, size: CGFloat = 10, color: Color = FaceTheme.ledOn) {
        self.name = name; self.size = size; self.color = color
    }
    private func symbol(_ phase: Double) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.85), radius: 3)
            .opacity(0.3 + 0.7 * phase)
    }
    public var body: some View {
        if still || PulsingLED.frozen != nil {
            symbol(PulsingLED.frozen.flatMap { still ? nil : $0 } ?? 1)
        } else {
            TimelineView(.animation) { ctx in symbol(PulsingLED.phase(ctx.date)) }
        }
    }
}
