// The face of a key, and the button style of a key that draws itself.

import AppKit
import SwiftUI

public enum KeyKind: String, CaseIterable, Sendable { case plain, page, primary }

/// The face of a key, around any content: up, pressed, or latched (held down, its strip lit).
public struct KeyLook<Content: View>: View {
    public var kind: KeyKind = .plain
    public var pressed = false
    public var latched = false
    public var held = false              // the down face without a strip (an on/off key with its own LED)
    public var lamp: Color = FaceTheme.led
    /// false: a latched key's strip is dark, no glow (a profile key for a profile with no colour of its own).
    public var lampLit = true
    public var height: CGFloat = 24
    public var radius: CGFloat = 3
    public var hPad: CGFloat = 10
    /// true: in a row with too little room the key gets narrower, its legend a touch smaller and then cut short
    /// (the dashboard's profile keys in a narrow window); false: always its legend's width.
    public var squeeze = false
    @ViewBuilder let content: Content
    @Environment(\.face) private var face
    @Environment(\.controlState) private var state
    @Environment(\.accessibilityReduceMotion) private var still

    public init(kind: KeyKind = .plain, pressed: Bool = false, latched: Bool = false, held: Bool = false, lamp: Color = FaceTheme.led,
                lampLit: Bool = true, height: CGFloat = 24, radius: CGFloat = 3, hPad: CGFloat = 10, squeeze: Bool = false,
                @ViewBuilder content: () -> Content) {
        self.kind = kind; self.pressed = pressed; self.latched = latched; self.held = held; self.lamp = lamp; self.lampLit = lampLit
        self.height = height; self.radius = radius; self.hPad = hPad; self.squeeze = squeeze; self.content = content()
    }

    public var body: some View {
        let pressed = pressed || state == .pressed
        let down = pressed || latched || held
        let finishes: (up: Finish, down: Finish) = {
            switch kind {
            case .plain: return (face.key, face.keyDown)
            case .page: return (face.pageKey, face.pageKeyDown)
            case .primary: return (face.primary, face.primary)
            }
        }()
        // only a key being pressed moves; a latched key stays level (its darker face and lit strip say "on"), so keys, displays
        // and strips in a row keep one centre line. Half a point: no control moves further than that, whatever is done to it.
        // The face travels inside the key's outline, which stays put: down or up, a key paints the same pixels.
        let travel: CGFloat = pressed ? 0.5 : 0
        let motion = face.animation(.quick, reduceMotion: still)
        let legend: Color = kind == .primary ? face.ink.primaryLegend.color
            : kind == .page ? (latched && !face.light ? .white : face.pageLegend) : face.legend
        content
            .font(.system(size: 10, weight: .semibold))
            .tracking(1)
            .textCase(.uppercase)
            .lineLimit(1).minimumScaleFactor(squeeze ? 0.8 : 1).truncationMode(.tail)
            .fixedSize(horizontal: !squeeze, vertical: true)
            .foregroundStyle(legend)
            .shadow(color: kind == .primary ? .clear : face.legendShadow, radius: 0, y: face.legendShadowY)
            .padding(.horizontal, hPad)
            .padding(.top, kind == .primary ? 2.5 : 0)     // a latched key's legend stays centred, like its neighbours
            .frame(maxWidth: squeeze ? .infinity : nil)   // a cut-short legend: the key still as wide as its place
            .frame(height: height)
            .labelEdgeWatch("(a key)")
            .overlay {
                // (the strip's glow lights the key, not what is above it: lit or not, up or pressed, a key paints the same pixels)
                let edge = RoundedRectangle(cornerRadius: radius, style: .continuous)
                ZStack {
                    if latched { LampStrip(color: lamp, lit: lampLit).clipShape(edge) }
                    else if kind == .primary { LampStrip(color: lamp).padding(.horizontal, 1).clipShape(edge) }
                }
                .animation(motion, value: latched)
            }
            .offset(y: travel)
            .animation(motion, value: travel)
            // (the hard edge and the shadow are drawn outside the frame)
            .background(RaisedShape(up: finishes.up, down: finishes.down, radius: radius, held: down, travel: travel))
    }
}

/// A plain button whose label draws its own key; it adds the hand cursor area, the pointer's touch of light and the focus ring.
public struct PressableKey: ButtonStyle {
    /// The key's corner radius, for the focus ring.
    public var radius: CGFloat = RadiusScale.key
    public init() {}
    public init(radius: CGFloat) { self.radius = radius }
    public func makeBody(configuration: Configuration) -> some View { Key(configuration: configuration, radius: radius) }

    private struct Key: View {
        let configuration: Configuration
        let radius: CGFloat
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.controlState) private var state
        var body: some View {
            let lit = enabled && (state.map { $0 == .hover } ?? hover)
            configuration.label
                .brightness(configuration.isPressed || state == .pressed ? -0.04 : lit ? 0.03 : 0)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .clFocusRing(radius: radius, focused: focused)
        }
    }
}
