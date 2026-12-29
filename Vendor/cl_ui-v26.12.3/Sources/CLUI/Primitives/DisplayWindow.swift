// Display windows: recessed glass with glowing capitals, and one switched on.

import AppKit
import SwiftUI

/// A display window: recessed glass with glowing monospaced capitals (on Silver, lit white with dark printing).
public struct DisplayWindow: View {
    public let text: String
    public var dim: String? = nil
    public var tone: Tone = .normal
    public var height: CGFloat = 22
    public var size: CGFloat = 10
    public var width: CGFloat? = nil       // a fixed width keeps it still while its text changes
    public var fill = false                // take the whole width it's given (still the same whatever the text)
    public var dimTone: Tone? = nil        // the second part in its own colour at full strength (RUNNING · HIDDEN)
    public var black = false               // black glass with light printing on every face (the history totals)
    public var divider = false             // a hairline between the two parts (the split's TERMINAL | APP)
    @Environment(\.face) private var outer

    public init(text: String, dim: String? = nil, tone: Tone = .normal, height: CGFloat = 22, size: CGFloat = 10, width: CGFloat? = nil,
                fill: Bool = false, dimTone: Tone? = nil, black: Bool = false, divider: Bool = false) {
        self.text = text; self.dim = dim; self.tone = tone; self.height = height; self.size = size; self.width = width
        self.fill = fill; self.dimTone = dimTone; self.black = black; self.divider = divider
    }

    /// One meaning each: ok (green) = in use; mint = switching, and the account switched to; amber = waiting or a
    /// warning; warn (red) = something failed.
    public enum Tone: String, CaseIterable, Sendable {
        case normal, amber, ok, warn, mint

        /// The print on this face's glass.
        public func ink(_ face: FaceTheme) -> TokenColor {
            switch self {
            case .normal: return face.ink.displayText
            case .amber: return face.light ? .hex(face.highContrast ? 0x7a4400 : 0x9c5800) : .hex(0xffb24a)
            case .ok: return face.light ? .hex(0x11743a) : LampInk.ledOn
            case .warn: return face.light ? .hex(0xb42318) : .hex(0xff8a7a)
            case .mint: return face.light ? .hex(0x0b6b60) : .hex(0xa6fff3)
            }
        }

        /// The print of a second part with no tone of its own: this one, weaker, and still 4.5:1 or more on the glass.
        public func dimInk(_ face: FaceTheme) -> TokenColor { ink(face).opacity(DisplayWindow.dimStrength(face, tone: self)) }
    }

    /// How strong the second part's print is. The tones' inks are nearer to the glass than the plain one, so they are dimmed less, on
    /// Silver hardly at all.
    public nonisolated static func dimStrength(_ face: FaceTheme, tone: Tone = .normal) -> Double {
        if tone == .normal { return face.highContrast ? 0.78 : face.light ? 0.63 : 0.52 }
        return face.light ? (face.highContrast ? 0.9 : 0.98) : face.highContrast ? 0.78 : 0.74
    }

    private var face: FaceTheme {
        guard black && outer.light else { return outer }
        var t = FaceTheme.of(.std, highContrast: outer.highContrast)
        t.ink.displayText = .hex(0xeef1f3)
        return t
    }

    public var body: some View {
        let color = tone.ink(face).color
        HStack(spacing: 7) {
            Text(text).foregroundStyle(color)
                .shadow(color: face.displayGlow ? color.opacity(black && outer.light ? 0.35 : 0.75) : .clear, radius: 1.5)
                .shadow(color: face.displayGlow && !(black && outer.light) ? color.opacity(0.35) : .clear, radius: 4.5)
            if let dim {
                // two parts of one display (the split's TERMINAL | APP): a hairline between them
                if divider { Rectangle().fill(face.highContrast ? face.hairline : Color.white.opacity(0.12)).frame(width: 1).padding(.vertical, 3) }
                if let dimTone {
                    let c2 = dimTone.ink(face).color
                    Text(dim).foregroundStyle(c2).shadow(color: face.displayGlow ? c2.opacity(0.7) : .clear, radius: 1.5)
                } else {
                    Text(dim).foregroundStyle(tone.dimInk(face).color)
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
        .accessibilityElement(children: .combine)
    }
}

/// A display window switched on: its glass lit solid in the display's mint (127 249 234), dark teal print, the first
/// word a step lighter, a faint glow. As a key ("Switch account", the site's Login badge) or as a readout ("Switching
/// to"). The one colour for switching and the account switched to.
public struct LitDisplay: View {
    public let text: String
    public var height: CGFloat = 18
    public var size: CGFloat = 9.5
    public var action: (() -> Void)? = nil
    @State private var hover = false
    @Environment(\.face) private var theme
    @Environment(\.controlState) private var state

    public init(text: String, height: CGFloat = 18, size: CGFloat = 9.5, action: (() -> Void)? = nil) {
        self.text = text; self.height = height; self.size = size; self.action = action
    }

    public var body: some View {
        let words = text.split(separator: " ", maxSplits: 1).map(String.init)
        let lit = state.map { $0 == .hover } ?? hover
        let face = HStack(spacing: size * 0.5) {
            Text(words.first ?? "").foregroundStyle(Color(.sRGB, red: 4 / 255, green: 48 / 255, blue: 43 / 255, opacity: theme.highContrast ? 1 : 0.55))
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
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.black.opacity(theme.highContrast ? 0.85 : 0.55), lineWidth: 1))
                .shadow(color: FaceTheme.mint.opacity(0.35), radius: 5)
        )
        .brightness(action == nil ? 0 : lit ? 0.04 : state == .pressed ? -0.04 : 0)
        .labelEdgeWatch(text)
        if let action {
            Button(action: action) { face }.buttonStyle(.plain).onHover { hover = $0 }.fixedSize().accessibilityLabel(text).clFocusRing(radius: 3)
        } else {
            face.accessibilityElement(children: .ignore).accessibilityLabel(text)
        }
    }
}
