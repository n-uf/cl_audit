// A text field in a recessed well.

import AppKit
import SwiftUI

/// How a field is drawn: live, or as a still for a picture (macOS's own field can't be drawn offscreen).
public enum FieldCursor: String, CaseIterable, Sendable {
    /// macOS's field.
    case live
    /// Its text or its prompt, printed in the same well.
    case snapshot
    /// The same, with a caret after the text: a field being typed in.
    case snapshotCaret
}

private struct FieldCursorKey: EnvironmentKey { static let defaultValue: FieldCursor = .live }
extension EnvironmentValues {
    /// Pictures only: how every WellField inside is drawn.
    public var fieldCursor: FieldCursor {
        get { self[FieldCursorKey.self] }
        set { self[FieldCursorKey.self] = newValue }
    }
}

/// A text field drawn as a well, like the pop-ups: the address when signing in to another account. As wide as it's
/// given; Return submits, Esc cancels. Whenever the field isn't being typed in, `standIn` may give a view in its text's
/// place (the app's: an address drawn as its one stand-in while addresses are hidden): the field's own text is
/// not drawn then (never real text under a blur), and a click goes through to the field.
///
/// `secure`: what is typed is drawn as dots (a key being pasted). `look: .window`: the face's own window, light on Silver, in place of the
/// menus' dark recess.
public struct WellField: View {
    public enum Look: Hashable, Sendable {
        /// The dark recess of the pop-ups, on every face.
        case menu
        /// A window of the face, printed in the face's ink.
        case window
    }

    public let placeholder: String
    @Binding public var text: String
    public var width: CGFloat? = nil
    public var size: CGFloat = 12
    public var weight: Font.Weight = .regular
    public var secure = false
    public var look: Look = .menu
    /// Takes the focus when it appears.
    public var takesFocus = true
    /// How it is drawn; nil: as the environment says (live, in an app).
    public var cursor: FieldCursor? = nil
    public var onSubmit: () -> Void = {}
    public var onCancel: () -> Void = {}
    /// The view in the text's place while the field isn't being typed in, or nil for the text itself.
    public var standIn: (String) -> AnyView? = { _ in nil }
    @FocusState private var focused: Bool
    @Environment(\.face) private var face
    @Environment(\.fieldCursor) private var ambient
    @Environment(\.settingsRowLabel) private var row
    @Environment(\.isEnabled) private var enabled

    public init(placeholder: String, text: Binding<String>, width: CGFloat? = nil, size: CGFloat = 12, weight: Font.Weight = .regular,
                secure: Bool = false, look: Look = .menu, takesFocus: Bool = true, cursor: FieldCursor? = nil,
                onSubmit: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}, standIn: @escaping (String) -> AnyView? = { _ in nil }) {
        self.placeholder = placeholder; self._text = text; self.width = width; self.size = size; self.weight = weight
        self.secure = secure; self.look = look; self.takesFocus = takesFocus; self.cursor = cursor
        self.onSubmit = onSubmit; self.onCancel = onCancel; self.standIn = standIn
    }

    /// A field in a window of the face that commits on Return and leaves the focus where it is: a settings page's.
    public init(placeholder: String, text: Binding<String>, width: CGFloat? = nil, size: CGFloat = 13, weight: Font.Weight = .regular,
                secure: Bool = false, onCommit: @escaping () -> Void) {
        self.init(placeholder: placeholder, text: text, width: width, size: size, weight: weight, secure: secure, look: .window,
                  takesFocus: false, onSubmit: onCommit)
    }

    /// The dots a secure text is drawn as.
    static func dots(_ s: String) -> String { String(repeating: "•", count: s.count) }

    private var ink: Color { look == .menu ? face.ink.menuText.color : face.text }
    private var prompt: Color { look == .menu ? face.ink.menuPrompt.color : face.muted }
    private var font: Font { .system(size: size, weight: weight) }

    public var body: some View {
        // What shows in place of the text: the stand-in, when there is one and the field isn't focused.
        let shown = focused ? nil : standIn(text)
        let mode = cursor ?? ambient
        Group {
            if mode == .live { live(hidden: shown != nil) } else { still(caret: mode == .snapshotCaret, hidden: shown != nil) }
        }
        .overlay(alignment: .leading) {
            if let shown {
                shown.font(font).foregroundStyle(ink).allowsHitTesting(false)
            }
        }
        .padding(.horizontal, look == .menu ? 9 : 7).frame(height: look == .menu ? max(22, size + 10) : size + 13)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .background(WellShape(well: look == .menu ? face.menuWell : face.win, radius: 4))
        .opacity(enabled ? 1 : 0.5)
        .clFocusRing(radius: 4, focused: focused || mode == .snapshotCaret)
        .onAppear { if takesFocus && mode == .live { focused = true } }     // (a still has nothing to type in)
    }

    private func live(hidden: Bool) -> some View {
        Group {
            if secure { SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(prompt)) }
            else { TextField("", text: $text, prompt: Text(placeholder).foregroundColor(prompt)) }
        }
        .textFieldStyle(.plain).font(font).foregroundStyle(ink)
        .environment(\.colorScheme, look == .menu || !face.light ? .dark : .light)     // the menus' well is dark on every face: a light caret
        .opacity(hidden ? 0 : 1)
        .accessibilityLabel(row ?? placeholder)
        .accessibilityHidden(hidden)     // (the stand-in speaks for it, never the text)
        .focused($focused)
        .onSubmit(onSubmit)
        .onExitCommand(perform: onCancel)
    }

    private func still(caret: Bool, hidden: Bool) -> some View {
        HStack(spacing: 1) {
            if !text.isEmpty { Text(secure ? Self.dots(text) : text).foregroundStyle(ink) }
            if caret { Rectangle().fill(ink).frame(width: 1, height: size + 2) }
            if text.isEmpty { Text(placeholder).foregroundStyle(prompt) }
        }
        .font(font).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(hidden ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row ?? placeholder)
        .accessibilityHidden(hidden)
    }
}
