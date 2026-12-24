// The one place that asks which macOS this is: what lies behind a window's or a floating panel's content. The faces themselves are drawn
// the same from macOS 13 on.

import SwiftUI

public struct CLWindowChrome: ViewModifier {
    public enum Role: Hashable, Sendable {
        /// A window with a face: its chassis, up under the title bar.
        case window
        /// A floating panel over other windows: glass where macOS has it, its material before.
        case panel(radius: CGFloat)
    }
    public let role: Role
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceTransparency) private var solid
    public init(role: Role = .window) { self.role = role }

    public func body(content: Content) -> some View {
        switch role {
        case .window:
            if #available(macOS 15, *) {
                content.containerBackground(for: .window) { ChassisBackground().environment(\.face, face) }
                    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            } else {
                content.background(ChassisBackground())
            }
        case .panel(let radius):
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if solid || face.highContrast {
                content.background(shape.fill(Color(nsColor: .windowBackgroundColor)))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.5), lineWidth: 1).allowsHitTesting(false))
            } else if #available(macOS 26, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
            }
        }
    }
}

extension View {
    /// The background a window or a floating panel has on this macOS.
    public func clWindowChrome(_ role: CLWindowChrome.Role = .window) -> some View { modifier(CLWindowChrome(role: role)) }
}
