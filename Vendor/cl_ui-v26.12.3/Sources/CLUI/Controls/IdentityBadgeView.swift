// The badge that says whose something is.

import SwiftUI

/// Whose something is, in 18 to 22 points: its letters, a ring round them, a symbol, or a small picture of the app's (`tile`), and the
/// provider's marker in the corner where there is one. Its place is the same whatever it shows; the marker hangs 4 pt over the corner
/// and takes no room.
public struct IdentityBadgeView<Tile: View>: View {
    public let spec: IdentityBadgeSpec
    private let tile: Tile?
    @Environment(\.face) private var face
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo: .body) private var hundred: CGFloat = 100

    /// `tile`: what `.usageTile` shows, drawn into the badge's square and cut to its corners. The other styles never show it.
    public init(_ spec: IdentityBadgeSpec, @ViewBuilder tile: () -> Tile) { self.spec = spec; self.tile = tile() }

    fileprivate init(plain spec: IdentityBadgeSpec) { self.spec = spec; tile = nil }

    public var body: some View {
        let l = IdentityBadgeLayout(spec, theme: face, scale: hundred / 100, enabled: enabled, hasTile: tile != nil)
        let shape = RoundedRectangle(cornerRadius: l.radius, style: l.band == nil ? .continuous : .circular)
        ZStack {
            shape.fill(l.fill.color)
            if let band = l.band { Circle().strokeBorder(band.color, lineWidth: l.bandWidth).padding(1) }
            if l.mark == .tile {
                tile.frame(width: l.side, height: l.side).grayscale(muted ? 0.85 : 0).opacity(muted ? 0.55 : 1)
            } else {
                BadgeMark(mark: l.mark, size: l.markSize, ink: l.ink)
            }
        }
        .frame(width: l.side, height: l.side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(l.outline.color, lineWidth: 1) }
        .overlay(alignment: .bottomTrailing) {
            if let p = l.pip {
                BadgeMark(mark: p.mark, size: p.markSize, ink: p.ink)
                    .frame(width: p.side, height: p.side)
                    .background(Circle().fill(p.fill.color))
                    .background(Circle().fill(p.halo.color).padding(-1))
                    .offset(x: p.reach, y: p.reach)
            }
        }
        .animation(face.animation(.quick, reduceMotion: still), value: l)
        .motionless(still)
        .labelEdgeWatch("(a badge)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.spoken)
        .accessibilityValue(muted ? "unavailable" : "")
        .accessibilityAddTraits(.isImage)
    }

    private var muted: Bool { !(spec.enabled && enabled) }
}

extension IdentityBadgeView where Tile == EmptyView {
    /// A badge with no picture of the app's: `.usageTile` shows the letters.
    public init(_ spec: IdentityBadgeSpec) { self.init(plain: spec) }
}

/// Letters or a symbol, in the middle of a badge or of its marker. One fades into the next.
private struct BadgeMark: View {
    let mark: IdentityBadgeLayout.Mark
    let size: CGFloat
    let ink: TokenColor

    var body: some View {
        Group {
            switch mark {
            case .letters(let s): Text(s).font(.system(size: size, weight: .bold)).lineLimit(1).fixedSize()
            case .symbol(let s): Image(systemName: s).font(.system(size: size, weight: .bold))
            case .tile: EmptyView()
            }
        }
        .foregroundStyle(ink.color)
        .id(mark)
        .transition(.opacity)
    }
}
