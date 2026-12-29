// A tile in a strip: a wide key with two lines.

import AppKit
import SwiftUI

/// A tile in the profile strip: a wide key; the chosen one latched down with its strip lit.
public struct TileKey<Content: View>: View {
    public let selected: Bool
    public var leading: CGFloat = 12
    public var trailing: CGFloat = 12
    @ViewBuilder let content: Content
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    public init(selected: Bool, leading: CGFloat = 12, trailing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.selected = selected; self.leading = leading; self.trailing = trailing; self.content = content()
    }

    public var body: some View {
        content
            .foregroundStyle(face.legend)
            .shadow(color: face.legendShadow, radius: 0, y: face.legendShadowY)
            .padding(.leading, leading).padding(.trailing, trailing)
            .frame(minHeight: 42)
            // held, as a latched KeyLook is: the down face inside the same outline, edge and shadow, so a tile paints the same pixels
            // chosen or not
            .background(RaisedShape(up: face.key, down: face.keyDown, radius: 4, held: selected, travel: 0))
            // (the strip's glow lights the tile, not what is above it)
            .overlay { ZStack { if selected { LampStrip().clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)) } }.animation(face.animation(.quick, reduceMotion: still), value: selected) }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .controlFeedback(radius: 4)
            // (last, as on the switch's key: with Reduce motion the light and the focus ring too are at once as they will be)
            .motionless(still)
    }
}

/// A tile's two lines: its name in spaced capitals and a quieter line under it.
public struct TileText: View {
    public let title: String
    public let sub: String
    /// A light before the name (the app's: a profile's light); nil for none (the General and New profile tiles).
    public var lamp: AnyView? = nil
    @Environment(\.face) private var face
    public init(title: String, sub: String, lamp: AnyView? = nil) {
        self.title = title; self.sub = sub; self.lamp = lamp
    }

    /// How strong the second line is: 4.5:1 or more anywhere on a key's face, up and down. Std's and Black's gunmetal leaves the legend
    /// no room to be dimmed: there its size, weight and small letters alone make it the quieter line.
    public nonisolated static func subStrength(_ face: FaceTheme) -> Double { face.highContrast ? 0.9 : face.light ? 0.8 : 1 }

    /// The second line's print on a tile.
    public nonisolated static func subInk(_ face: FaceTheme) -> TokenColor { face.ink.legend.opacity(subStrength(face)) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let lamp { lamp }
                Text(title).font(.system(size: 10.5, weight: .bold)).tracking(1).textCase(.uppercase).lineLimit(1).labelEdgeWatch(title)
            }
            Text(sub).font(.system(size: 10.5)).opacity(Self.subStrength(face)).lineLimit(1).labelEdgeWatch(sub)
        }
        .fixedSize()
    }
}
