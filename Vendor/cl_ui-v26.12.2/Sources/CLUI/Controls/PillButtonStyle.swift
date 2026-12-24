// Buttons drawn as keys.

import AppKit
import SwiftUI

public struct PillButtonStyle: ButtonStyle {
    public var tint: Color? = nil          // nil = plain key; a colour = an LED of that colour on the key
    public var compact = false
    public var primary = false
    public var lit = true                  // false: the LED is there but dark (what it stands for isn't running)
    public var sentence = false            // the words as written ("Switch…"), smaller, instead of spaced capitals

    public init(tint: Color? = nil, compact: Bool = false, primary: Bool = false, lit: Bool = true, sentence: Bool = false) {
        self.tint = tint; self.compact = compact; self.primary = primary; self.lit = lit; self.sentence = sentence
    }

    public func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, tint: tint, compact: compact, primary: primary, lit: lit, sentence: sentence)
    }

    private struct KeyBody: View {
        let configuration: Configuration
        let tint: Color?
        let compact: Bool
        let primary: Bool
        let lit: Bool
        let sentence: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.controlState) private var state

        var body: some View {
            KeyLook(kind: primary ? .primary : .plain, pressed: configuration.isPressed,
                    height: compact ? 22 : 26, radius: compact ? 3 : 4, hPad: compact ? 9 : 12) {
                HStack(spacing: 6) {
                    // a key that can't be pressed shows its LED dark and grey, no glow (a lit one read as "ready", only paler)
                    if let tint, !primary { LED(color: tint, lit: enabled && lit) }
                    // the key's own capitals and spacing are set outside; the label's own settings win
                    if sentence { configuration.label.textCase(nil).tracking(0).font(.system(size: 11.5, weight: .semibold)) }
                    else { configuration.label }
                }
            }
            .brightness((state.map { $0 == .hover } ?? hover) && enabled ? 0.03 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .clFocusRing(radius: compact ? 3 : 4, focused: focused)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    public static var pill: PillButtonStyle { PillButtonStyle() }
    public static func pill(_ tint: Color?, compact: Bool = false, lit: Bool = true) -> PillButtonStyle {
        PillButtonStyle(tint: tint, compact: compact, lit: lit)
    }
    /// The one primary action on a page (Apply).
    public static func primaryKey(compact: Bool = false) -> PillButtonStyle { PillButtonStyle(compact: compact, primary: true) }
    /// The settings window's keys: short words as written, compact. `next`: the one clear next step (the primary key).
    public static func sentenceKey(next: Bool = false) -> PillButtonStyle { PillButtonStyle(compact: true, primary: next, sentence: true) }
}
