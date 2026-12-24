// The keyboard focus, drawn the same round every control: a 2 pt ring and, between it and the control, a 1 pt halo, so the ring
// shows on any plate and any key. It is drawn outside the control's frame and takes no room.

import SwiftUI

public struct CLFocusRing: ViewModifier {
    /// The control's own corner radius.
    public var radius: CGFloat
    /// Whether the control has the focus, where the control knows (a field with its own focus state); nil: the ring asks.
    public var focused: Bool?
    @FocusState private var own: Bool
    /// The focus of what this is inside: a key drawn as a plain button's label never has it itself, its button does.
    @Environment(\.isFocused) private var inherited
    @Environment(\.face) private var face
    @Environment(\.controlState) private var state
    @Environment(\.accessibilityReduceMotion) private var still

    public init(radius: CGFloat, focused: Bool? = nil) { self.radius = radius; self.focused = focused }

    /// How far the ring reaches past the control's frame.
    public static let reach: CGFloat = 3

    public func body(content: Content) -> some View {
        if let focused {
            content.overlay { ring(focused) }
        } else {
            content.focused($own).overlay { ring(own || inherited) }
        }
    }

    private func ring(_ has: Bool) -> some View {
        let on = state.map { $0 == .focused } ?? has
        // (a round control's ring is a circle: continuous corners that meet in the middle of a side draw a broken one)
        let style: RoundedCornerStyle = radius >= 8 ? .circular : .continuous
        return ZStack {
            if on {
                RoundedRectangle(cornerRadius: radius + 1, style: style).strokeBorder(face.ink.focusHalo.color, lineWidth: 1).padding(-1)
                RoundedRectangle(cornerRadius: radius + 3, style: style).strokeBorder(face.ink.focusRing.color, lineWidth: 2).padding(-3)
            }
        }
        .animation(face.animation(.quick, reduceMotion: still), value: on)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The look's focus ring round this control. Put it on the control itself (the button, the field), with the control's own radius.
    public func clFocusRing(radius: CGFloat, focused: Bool? = nil) -> some View { modifier(CLFocusRing(radius: radius, focused: focused)) }
}
