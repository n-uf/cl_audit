// The states of a control: hover, pressed, focused and disabled, as each control draws them, and a way for a picture or a check to
// ask for one without a pointer or a keyboard.

import SwiftUI

/// A state a control can be drawn in.
public enum CLControlState: String, CaseIterable, Sendable { case idle, hover, pressed, focused, disabled }

private struct ControlStateKey: EnvironmentKey { static let defaultValue: CLControlState? = nil }
extension EnvironmentValues {
    /// Pictures and checks only: the state every control inside is drawn in. nil (the apps): the state it is really in.
    public var controlState: CLControlState? {
        get { self[ControlStateKey.self] }
        set { self[ControlStateKey.self] = newValue }
    }
}

extension View {
    /// Pictures and checks only: draws every control inside in one state. In an app a control follows the pointer and the keyboard.
    public func controlState(_ s: CLControlState?) -> some View { environment(\.controlState, s).disabled(s == .disabled) }
}

/// What a plain button of the look adds: a touch lighter under the pointer, and the focus ring.
struct ControlFeedback: ViewModifier {
    let radius: CGFloat
    var brightens = true
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlState) private var state

    func body(content: Content) -> some View {
        let lit = enabled && brightens && (state == nil ? hover : state == .hover)
        content
            .brightness(lit ? 0.03 : state == .pressed ? -0.04 : 0)
            .onHover { hover = $0 }
            .clFocusRing(radius: radius)
    }
}

extension View {
    func controlFeedback(radius: CGFloat, brightens: Bool = true) -> some View { modifier(ControlFeedback(radius: radius, brightens: brightens)) }
}
