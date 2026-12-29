// Tabs in the look of the site's.

import AppKit
import SwiftUI

/// The look of SegTabs: the cl_audit site's tabs (cl_audit_home src/styles/app.css, .seg / .seg-ind / .stab, dark face),
/// scaled to the keys list's 11.5 pt text. On Silver the same parts, dark print on a light track (`colours(_:)`).
public enum SegTabsLook {
    /// .seg: padding 4, radius 12, background rgba(0,0,0,.22), inset 0 0 0 1px rgba(255,255,255,.06), inset 0 1px 2px rgba(0,0,0,.35)
    public static let trackPadding: CGFloat = 3
    public static let trackRadius: CGFloat = 9
    public static let track = dark.track.color
    public static let trackRing = dark.trackRing.color
    public static let trackInset = dark.trackInset.color
    /// .seg-ind: radius 9, linear-gradient(180deg, rgba(255,255,255,.13), rgba(255,255,255,.08)),
    /// inset 0 1px 0 rgba(255,255,255,.1), 0 1px 3px rgba(0,0,0,.45)
    public static let plateRadius: CGFloat = 7
    public static let plateTop = dark.plateTop.color
    public static let plateBottom = dark.plateBottom.color
    public static let plateEdge = dark.plateEdge.color
    public static let plateShadow = dark.plateShadow.color
    /// .stab: height 34, padding 0 10, 13 px / 500, color #9a9aa0; hover #d4d4d8; selected #fff
    public static let segmentHeight: CGFloat = 24
    public static let segmentPadding: CGFloat = 8
    public static let fontSize: CGFloat = 11.5
    public static let idle = dark.idle.color
    public static let hover = dark.hover.color
    public static let selected = dark.selected.color

    /// What the tabs are drawn in on one face.
    public struct Colours: Hashable, Sendable {
        public let track, trackRing, trackInset: TokenColor
        public let plateTop, plateBottom, plateEdge, plateShadow: TokenColor
        /// The labels: a tab, one under the pointer, the chosen one.
        public let idle, hover, selected: TokenColor
    }
    /// Std and Black: the site's own.
    static let dark = Colours(track: .black(0.22), trackRing: .white(0.06), trackInset: .black(0.35),
                              plateTop: .white(0.13), plateBottom: .white(0.08), plateEdge: .white(0.10), plateShadow: .black(0.45),
                              idle: .hex(0x9a9aa0), hover: .hex(0xd4d4d8), selected: .white)
    /// Silver: a faint recess in the plate, the chosen tab a white plate.
    static let silver = Colours(track: .black(0.07), trackRing: .black(0.16), trackInset: .black(0.22),
                                plateTop: .white(0.95), plateBottom: .white(0.75), plateEdge: .white, plateShadow: .black(0.3),
                                idle: .hex(0x3e3e42), hover: .hex(0x141416), selected: .hex(0x141416))
    /// Increased Contrast: opaque, so the same on every face.
    static let strong = Colours(track: strongTrack, trackRing: strongRing, trackInset: .clear,
                                plateTop: strongPlate, plateBottom: strongPlate, plateEdge: strongPlateRing, plateShadow: .clear,
                                idle: strongIdle, hover: .hex(0xd4d4d8), selected: .white)
    public static func colours(_ face: FaceTheme) -> Colours { face.highContrast ? strong : face.light ? silver : dark }

    // Increased Contrast: an opaque dark track on every face, its idle labels light, the chosen plate outlined
    public static let strongTrack = TokenColor.hex(0x1c1c1e), strongRing = TokenColor.hex(0x98989d)
    public static let strongPlate = TokenColor.hex(0x3a3a3d), strongPlateRing = TokenColor.white
    public static let strongIdle = TokenColor.hex(0xd6d6db)
}

/// Tabs in the look of the cl_audit site's (SegTabsLook): equal segments across the full width on a recessed track, the
/// chosen one a lit plate with its label white, the others grey (lighter under the pointer; on Silver, all darker). Labels as written, in
/// sentence case, no tracking. The plate is on the chosen tab at once: no slide, no animation. The width is the
/// parent's (the track fills it; every segment is at least as wide as the widest label needs, so they stay equal).
public struct SegTabs<Value: Hashable>: View {
    public let options: [Value]
    @Binding public var selection: Value
    public let title: (Value) -> String
    /// What each tab is wrapped in (the app's pointing hand over a tab: it has the cursor machinery, the look has none).
    public var decorate: (AnyView) -> AnyView = { $0 }
    @State private var hovered: Value?
    @Environment(\.face) private var face
    @Environment(\.controlState) private var state

    public init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String,
                decorate: @escaping (AnyView) -> AnyView = { $0 }) {
        self.options = options; self._selection = selection; self.title = title; self.decorate = decorate
    }

    /// A segment's least width: the widest title (medium, at the tab size) and the padding at each side.
    private var segmentMinWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: SegTabsLook.fontSize, weight: .medium)
        let widest = options.map { (title($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return ceil(widest) + 2 * SegTabsLook.segmentPadding
    }

    public var body: some View {
        let minWidth = segmentMinWidth, look = SegTabsLook.colours(face)
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { o in
                let on = o == selection, lit = state.map { $0 == .hover } ?? (hovered == o)
                decorate(AnyView(
                    Button { selection = o } label: {
                        Text(title(o))
                            .font(.system(size: SegTabsLook.fontSize, weight: .medium))
                            .lineLimit(1).fixedSize()
                            .foregroundColor((on ? look.selected : lit ? look.hover : look.idle).color)
                            .frame(minWidth: minWidth, maxWidth: .infinity)
                            .frame(height: SegTabsLook.segmentHeight)
                            .cutLineWatch(title(o), font: .system(size: SegTabsLook.fontSize, weight: .medium))
                            .background { if on { SegPlate(look: look, strong: face.highContrast) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .controlFeedback(radius: SegTabsLook.plateRadius, brightens: false)
                ))
                .onHover { inside in hovered = inside ? o : (hovered == o ? nil : hovered) }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(SegTabsLook.trackPadding)
        .frame(maxWidth: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: SegTabsLook.trackRadius, style: .continuous)
            shape.fill(look.track.color)
                .overlay(shape.strokeBorder(look.trackRing.color, lineWidth: 1))
                .overlay {
                    if !face.highContrast {
                        shape.strokeBorder(LinearGradient(colors: [look.trackInset.color, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)), lineWidth: 1.5)
                    }
                }
        }
    }
}

/// SegTabs' lit plate.
private struct SegPlate: View {
    let look: SegTabsLook.Colours
    /// Its edge all round, not only along the top.
    let strong: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SegTabsLook.plateRadius, style: .continuous)
        if strong {
            shape.fill(look.plateTop.color).overlay(shape.strokeBorder(look.plateEdge.color, lineWidth: 1))
        } else {
            shape.fill(LinearGradient(colors: [look.plateTop.color, look.plateBottom.color], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(LinearGradient(colors: [look.plateEdge.color, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25)), lineWidth: 1))
                .shadow(color: look.plateShadow.color, radius: 1.5, y: 1)
        }
    }
}
