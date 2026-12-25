// audit_ui · how a disabled profile looks (Settings ▸ a profile ▸ Profile ▸ Enabled off): dimmed where it stands in Settings, with a
// badge on its tile, and nothing moved; and what the Dashboard and the launcher say while every profile is disabled.
import CLUI
import SwiftUI

/// What belongs to a profile that is off: dimmed in its place, its controls at rest. Its size and what is beside it never change.
struct RestingLook: ViewModifier {
    let resting: Bool
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    /// How much is left of it (its controls dim a little more by themselves; more is left with Increase contrast, where it has to stay readable).
    static func strength(_ face: FaceTheme) -> Double { face.highContrast ? 0.8 : 0.65 }

    func body(content: Content) -> some View {
        content
            .disabled(resting)
            .opacity(resting ? Self.strength(face) : 1)
            .animation(face.animation(.standard, reduceMotion: still), value: resting)
    }
}

extension View {
    func resting(_ on: Bool) -> some View { modifier(RestingLook(resting: on)) }
}

/// "Disabled" on a profile's tile, in the place of its second line.
struct DisabledBadge: View {
    static let word = "Disabled"
    @Environment(\.face) private var face

    var body: some View {
        Text(Self.word).font(.system(size: 9, weight: .semibold)).lineLimit(1).labelEdgeWatch(Self.word)
            .foregroundStyle(face.legend)
            .padding(.horizontal, 5).frame(height: 13)
            .background(Capsule().fill(face.legend.opacity(face.highContrast ? 0 : 0.14)))
            .overlay(Capsule().strokeBorder(face.legend.opacity(face.highContrast ? 1 : 0.35), lineWidth: 1))
            .fixedSize()
    }
}

/// A profile's two lines on its tile. Disabled, the badge takes the second line's place: both looks are always laid out, the one that
/// isn't meant unseen, so the tile is as wide either way and the ones after it stay where they are.
struct ProfileTileText: View {
    let name: String, sub: String, light: NSColor?, disabled: Bool
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            TileText(title: name, sub: sub, lamp: AnyView(ProfileLED(light: light)))
                .opacity(disabled ? 0 : 1).accessibilityHidden(disabled)
            TileText(title: name, sub: " ", lamp: AnyView(ProfileLED(light: light)))
                .opacity(disabled ? RestingLook.strength(face) : 0).accessibilityHidden(!disabled)
            DisabledBadge()
                .opacity(disabled ? 1 : 0).accessibilityHidden(!disabled)
        }
        .animation(face.animation(.standard, reduceMotion: still), value: disabled)
    }
}

/// Every profile is disabled: said calmly, with the one key that leads to where they are turned on.
public struct DisabledNote: View {
    public struct Words: Equatable {
        public let title: String, detail: String
        public init(title: String, detail: String) { self.title = title; self.detail = detail }
    }
    static let key = "Open Settings"
    let words: Words
    /// On the launcher's system material, in the Mac's own colours; else on the window's face.
    let onMaterial: Bool
    let open: () -> Void
    @Environment(\.face) private var face

    public init(words: Words, onMaterial: Bool = false, open: @escaping () -> Void) { self.words = words; self.onMaterial = onMaterial; self.open = open }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(words.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(onMaterial ? Color.primary : face.text).accessibilityAddTraits(.isHeader)
            Text(words.detail).font(.system(size: 11.5)).foregroundStyle(onMaterial ? Color.secondary : face.muted)
            if onMaterial { Button(Self.key, action: open).fixedSize() }
            else { Button(Self.key, action: open).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 460, alignment: .leading)
        .padding(.vertical, 6)
    }
}
