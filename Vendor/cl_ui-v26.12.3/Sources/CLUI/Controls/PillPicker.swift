// Segmented pickers on a recessed track.

import AppKit
import SwiftUI

/// A segmented picker: printed choices on a recessed track, the chosen one a raised key.
public struct PillPicker<Value: Hashable>: View {
    public let options: [Value]
    @Binding public var selection: Value
    public var compact = false
    public var fill = false            // stretch the choices across the width
    /// The legends' size when it isn't the compact or the full one's (9 and 9.5 pt).
    public var size: CGFloat? = nil
    /// Every segment this wide (`equalWidth`) instead of its own title's width.
    public var segmentWidth: CGFloat? = nil
    /// The chosen key eases over to its new place (the settings' tracks); false: it is there at once. With Reduce motion it is
    /// always there at once.
    public var animates = true
    public let title: (Value) -> String
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    public init(options: [Value], selection: Binding<Value>, compact: Bool = false, fill: Bool = false, size: CGFloat? = nil,
                segmentWidth: CGFloat? = nil, animates: Bool = true, title: @escaping (Value) -> String) {
        self.options = options; self._selection = selection; self.compact = compact; self.fill = fill; self.size = size
        self.segmentWidth = segmentWidth; self.animates = animates; self.title = title
    }

    /// The width that suits segments that are all the same: the widest title (in capitals, tracked as they are drawn)
    /// and `padding` at each side.
    public static func equalWidth(_ titles: [String], size: CGFloat, padding: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        let widest = titles.map { ($0.uppercased() as NSString).size(withAttributes: [.font: font, .kern: 1]).width }.max() ?? 0
        return ceil(widest) + 2 * padding
    }

    public var body: some View {
        let font = Font.system(size: size ?? (compact ? 9 : 9.5), weight: .semibold)
        let pad: CGFloat = fill ? 6 : compact ? 8 : 10      // stretched choices share any extra width
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { selection = o } label: {
                    Text(title(o))
                        .font(font).tracking(1).textCase(.uppercase)
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(on ? face.legend : face.trackLegend)
                        .shadow(color: on ? face.legendShadow : .clear, radius: 0, y: face.legendShadowY)
                        .padding(.horizontal, pad)
                        .frame(maxWidth: fill ? .infinity : nil)
                        .frame(width: segmentWidth)
                        .frame(height: compact ? 20 : 22)
                        .cutLineWatch(title(o), font: font, tracking: 1, uppercase: true)
                        .background { if on { RaisedShape(finish: face.key, radius: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .controlFeedback(radius: 3)
            }
        }
        .padding(3)
        .background(WellShape(well: face.track, radius: 5))
        .animation(animates ? face.animation(.quick, reduceMotion: still) : nil, value: selection)
    }
}

/// A choice of a few words (the shortcut, the model, thinking): the words as written on a recessed track, the chosen one
/// a raised key. Each choice is an action, so a choice can do something other than select (Other… records a key).
public struct KeySegments: View {
    public struct Choice: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }
    public let choices: [Choice]
    public let selected: String?
    public let pick: (String) -> Void
    @Environment(\.face) private var face
    @Environment(\.isEnabled) private var enabled

    public init(choices: [Choice], selected: String?, pick: @escaping (String) -> Void) {
        self.choices = choices; self.selected = selected; self.pick = pick
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(choices) { c in
                let on = c.id == selected
                Button { pick(c.id) } label: {
                    Text(c.title)
                        .font(.system(size: 11.5, weight: .semibold)).lineLimit(1).fixedSize()
                        .foregroundStyle(on ? face.legend : face.trackLegend)
                        .shadow(color: on ? face.legendShadow : .clear, radius: 0, y: face.legendShadowY)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .labelEdgeWatch(c.title)
                        .background { if on { RaisedShape(finish: face.key, radius: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .controlFeedback(radius: 3)
            }
        }
        .padding(3)
        .background(WellShape(well: face.track, radius: 5))
        .opacity(enabled ? 1 : 0.5)
        .fixedSize()
        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }
}

/// Two or three short choices beside a row's label: segments in a recessed track, the chosen one raised.
public struct SSegments<Value: Hashable>: View {
    public let options: [Value]
    @Binding public var selection: Value
    public var enabled: (Value) -> Bool = { _ in true }
    public let title: (Value) -> String

    public init(options: [Value], selection: Binding<Value>, enabled: @escaping (Value) -> Bool = { _ in true },
                title: @escaping (Value) -> String) {
        self.options = options; self._selection = selection; self.enabled = enabled; self.title = title
    }

    public var body: some View {
        PillPicker(options: options, selection: Binding(get: { selection }, set: { if enabled($0) { selection = $0 } }),
                   compact: true, fill: true, title: title)
            .frame(maxWidth: .infinity)
            .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }
}
