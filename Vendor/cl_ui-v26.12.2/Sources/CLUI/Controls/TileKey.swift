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

    public init(selected: Bool, leading: CGFloat = 12, trailing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.selected = selected; self.leading = leading; self.trailing = trailing; self.content = content()
    }

    public var body: some View {
        content
            .foregroundStyle(face.legend)
            .shadow(color: face.legendShadow, radius: 0, y: face.legendShadowY)
            .padding(.leading, leading).padding(.trailing, trailing)
            .frame(minHeight: 42)
            .background(RaisedShape(finish: selected ? face.keyDown : face.key, radius: 4, pressed: selected))
            .overlay { if selected { LampStrip() } }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .controlFeedback(radius: 4)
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
    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let lamp { lamp }
                Text(title).font(.system(size: 10.5, weight: .bold)).tracking(1).textCase(.uppercase).lineLimit(1).labelEdgeWatch(title)
            }
            Text(sub).font(.system(size: 10.5)).opacity(face.highContrast ? 0.9 : 0.65).lineLimit(1).labelEdgeWatch(sub)
        }
        .fixedSize()
    }
}
