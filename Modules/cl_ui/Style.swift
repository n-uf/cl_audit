// Style: the app's own buttons and segmented pickers, drawn as front-panel parts in the chosen face (Faces.swift)
// instead of macOS's blue accent controls. A button is a key; a tinted one carries an LED in its colour; the one
// primary action (Apply) is the aluminium key with the lit orange slot. A picker is a recessed track with the
// chosen item a raised key.

import AppKit
import SwiftUI

public struct PillButtonStyle: ButtonStyle {
    public var tint: Color? = nil          // nil = plain key; a colour = an LED of that colour on the key
    public var compact = false
    public var primary = false
    public var lit = true                  // false: the LED is there but dark (what it stands for isn't running)
    public var sentence = false            // the words as written ("Switch…"), smaller, instead of spaced capitals

    public init(tint: Color? = nil, compact: Bool = false, primary: Bool = false, lit: Bool = true, sentence: Bool = false) {
        self.tint = tint; self.compact = compact; self.primary = primary; self.lit = lit; self.sentence = sentence
    }

    public func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, tint: tint, compact: compact, primary: primary, lit: lit, sentence: sentence)
    }

    private struct KeyBody: View {
        let configuration: Configuration
        let tint: Color?
        let compact: Bool
        let primary: Bool
        let lit: Bool
        let sentence: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            KeyLook(kind: primary ? .primary : .plain, pressed: configuration.isPressed,
                    height: compact ? 22 : 26, radius: compact ? 3 : 4, hPad: compact ? 9 : 12) {
                HStack(spacing: 6) {
                    // a key that can't be pressed shows its LED dark and grey, no glow (a lit one read as "ready", only paler)
                    if let tint, !primary { LED(color: tint, lit: enabled && lit) }
                    // the key's own capitals and spacing are set outside; the label's own settings win
                    if sentence { configuration.label.textCase(nil).tracking(0).font(.system(size: 11.5, weight: .semibold)) }
                    else { configuration.label }
                }
            }
            .brightness(hover && enabled ? 0.03 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    public static var pill: PillButtonStyle { PillButtonStyle() }
    public static func pill(_ tint: Color?, compact: Bool = false, lit: Bool = true) -> PillButtonStyle {
        PillButtonStyle(tint: tint, compact: compact, lit: lit)
    }
    /// The one primary action on a page (Apply).
    public static func primaryKey(compact: Bool = false) -> PillButtonStyle { PillButtonStyle(compact: compact, primary: true) }
    /// The settings window's keys: short words as written, compact. `next`: the one clear next step (the primary key).
    public static func sentenceKey(next: Bool = false) -> PillButtonStyle { PillButtonStyle(compact: true, primary: next, sentence: true) }
}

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
    /// The chosen key eases over to its new place (the settings' tracks); false: it is there at once.
    public var animates = true
    public let title: (Value) -> String
    @Environment(\.face) private var face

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
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { selection = o } label: {
                    Text(title(o))
                        .font(.system(size: size ?? (compact ? 9 : 9.5), weight: .semibold)).tracking(1).textCase(.uppercase)
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(on ? face.legend : face.trackLegend)
                        .shadow(color: on ? face.legendShadow : .clear, radius: 0, y: face.legendShadowY)
                        .padding(.horizontal, fill ? 6 : compact ? 8 : 10)      // stretched choices share any extra width
                        .frame(maxWidth: fill ? .infinity : nil)
                        .frame(width: segmentWidth)
                        .frame(height: compact ? 20 : 22)
                        .background { if on { RaisedShape(finish: face.key, radius: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(WellShape(well: face.track, radius: 5))
        .animation(animates ? .easeOut(duration: 0.12) : nil, value: selection)
    }
}

/// A choice of a few words (the shortcut, the model, thinking): the words as written on a recessed track, the chosen one
/// a raised key. Each choice is an action, so a choice can do something other than select (Other… records a key).
public struct KeySegments: View {
    public struct Choice: Identifiable {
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
                        .background { if on { RaisedShape(finish: face.key, radius: 3) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(WellShape(well: face.track, radius: 5))
        .opacity(enabled ? 1 : 0.5)
        .fixedSize()
        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }
}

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
                let on = o == selection
                decorate(AnyView(
                    Button { selection = o } label: {
                        Text(title(o))
                            .font(.system(size: SegTabsLook.fontSize, weight: .medium))
                            .lineLimit(1).fixedSize()
                            .foregroundColor(on ? SegTabsLook.selected : hovered == o ? SegTabsLook.hover : SegTabsLook.idle)
                            .frame(minWidth: minWidth, maxWidth: .infinity)
                            .frame(height: SegTabsLook.segmentHeight)
                            .background { if on { SegPlate() } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                ))
                .onHover { inside in hovered = inside ? o : (hovered == o ? nil : hovered) }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(SegTabsLook.trackPadding)
        .frame(maxWidth: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: SegTabsLook.trackRadius, style: .continuous)
            shape.fill(SegTabsLook.track)
                .overlay(shape.strokeBorder(SegTabsLook.trackRing, lineWidth: 1))
                .overlay(shape.strokeBorder(LinearGradient(colors: [SegTabsLook.trackInset, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)), lineWidth: 1.5))
        }
    }
}

/// SegTabs' lit plate.
private struct SegPlate: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SegTabsLook.plateRadius, style: .continuous)
        shape.fill(LinearGradient(colors: [SegTabsLook.plateTop, SegTabsLook.plateBottom], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(LinearGradient(colors: [SegTabsLook.plateEdge, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25)), lineWidth: 1))
            .shadow(color: SegTabsLook.plateShadow, radius: 1.5, y: 1)
    }
}
