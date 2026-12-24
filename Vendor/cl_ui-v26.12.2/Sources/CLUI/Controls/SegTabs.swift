// Tabs in the look of the site's.

import AppKit
import SwiftUI

/// The look of SegTabs: the cl_audit site's tabs (cl_audit_home src/styles/app.css, .seg / .seg-ind / .stab, dark face),
/// scaled to the keys list's 11.5 pt text.
public enum SegTabsLook {
    /// .seg: padding 4, radius 12, background rgba(0,0,0,.22), inset 0 0 0 1px rgba(255,255,255,.06), inset 0 1px 2px rgba(0,0,0,.35)
    public static let trackPadding: CGFloat = 3
    public static let trackRadius: CGFloat = 9
    public static let track = Color.black.opacity(0.22)
    public static let trackRing = Color.white.opacity(0.06)
    public static let trackInset = Color.black.opacity(0.35)
    /// .seg-ind: radius 9, linear-gradient(180deg, rgba(255,255,255,.13), rgba(255,255,255,.08)),
    /// inset 0 1px 0 rgba(255,255,255,.1), 0 1px 3px rgba(0,0,0,.45)
    public static let plateRadius: CGFloat = 7
    public static let plateTop = Color.white.opacity(0.13)
    public static let plateBottom = Color.white.opacity(0.08)
    public static let plateEdge = Color.white.opacity(0.10)
    public static let plateShadow = Color.black.opacity(0.45)
    /// .stab: height 34, padding 0 10, 13 px / 500, color #9a9aa0; hover #d4d4d8; selected #fff
    public static let segmentHeight: CGFloat = 24
    public static let segmentPadding: CGFloat = 8
    public static let fontSize: CGFloat = 11.5
    public static let idle = Color(red: 0x9A / 255, green: 0x9A / 255, blue: 0xA0 / 255)
    public static let hover = Color(red: 0xD4 / 255, green: 0xD4 / 255, blue: 0xD8 / 255)
    public static let selected = Color.white

    // Increased Contrast: an opaque dark track on every face, its idle labels light, the chosen plate outlined
    public static let strongTrack = TokenColor.hex(0x1c1c1e), strongRing = TokenColor.hex(0x98989d)
    public static let strongPlate = TokenColor.hex(0x3a3a3d), strongPlateRing = TokenColor.white
    public static let strongIdle = TokenColor.hex(0xd6d6db)
}

/// Tabs in the look of the cl_audit site's (SegTabsLook): equal segments across the full width on a recessed track, the
/// chosen one a lit plate with its label white, the others grey (lighter under the pointer). Labels as written, in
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
        let minWidth = segmentMinWidth
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { o in
                let on = o == selection, lit = state.map { $0 == .hover } ?? (hovered == o)
                decorate(AnyView(
                    Button { selection = o } label: {
                        Text(title(o))
                            .font(.system(size: SegTabsLook.fontSize, weight: .medium))
                            .lineLimit(1).fixedSize()
                            .foregroundColor(on ? SegTabsLook.selected : lit ? SegTabsLook.hover : face.highContrast ? SegTabsLook.strongIdle.color : SegTabsLook.idle)
                            .frame(minWidth: minWidth, maxWidth: .infinity)
                            .frame(height: SegTabsLook.segmentHeight)
                            .cutLineWatch(title(o), font: .system(size: SegTabsLook.fontSize, weight: .medium))
                            .background { if on { SegPlate(strong: face.highContrast) } }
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
            if face.highContrast {
                shape.fill(SegTabsLook.strongTrack.color).overlay(shape.strokeBorder(SegTabsLook.strongRing.color, lineWidth: 1))
            } else {
                shape.fill(SegTabsLook.track)
                    .overlay(shape.strokeBorder(SegTabsLook.trackRing, lineWidth: 1))
                    .overlay(shape.strokeBorder(LinearGradient(colors: [SegTabsLook.trackInset, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)), lineWidth: 1.5))
            }
        }
    }
}

/// SegTabs' lit plate.
private struct SegPlate: View {
    var strong = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SegTabsLook.plateRadius, style: .continuous)
        if strong {
            shape.fill(SegTabsLook.strongPlate.color).overlay(shape.strokeBorder(SegTabsLook.strongPlateRing.color, lineWidth: 1))
        } else {
            shape.fill(LinearGradient(colors: [SegTabsLook.plateTop, SegTabsLook.plateBottom], startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(LinearGradient(colors: [SegTabsLook.plateEdge, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25)), lineWidth: 1))
                .shadow(color: SegTabsLook.plateShadow, radius: 1.5, y: 1)
        }
    }
}
