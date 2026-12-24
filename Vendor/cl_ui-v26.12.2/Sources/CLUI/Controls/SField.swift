// A line field that commits on Return.

import AppKit
import SwiftUI

/// A small text field for settings rows (name, icon label), on an engraved line. Without `commit` every keystroke
/// goes straight to `text`. With it, the edit is kept here until Return or leaving the field, then handed to
/// `commit`, which saves it or returns why it can't; Esc puts the old text back. While an edit isn't saved the line
/// turns into an amber hairline with "Return saves · Esc undoes" under it (the caps clickable), like a validation message;
/// red with the reason when it can't be saved.
public struct SField: View {
    public let placeholder: String
    @Binding public var text: String
    public var width: CGFloat? = 180           // nil: as wide as the value column, so its right edge lines up with the pop-ups
    public var mono = false
    public var transform: (String) -> String = { $0 }
    public var commit: ((String) -> String?)? = nil
    public var cancel: (() -> Void)? = nil
    @State private var draft: String?
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.face) private var face
    @Environment(\.settingsRowLabel) private var row

    public init(placeholder: String, text: Binding<String>, width: CGFloat? = 180, mono: Bool = false,
                transform: @escaping (String) -> String = { $0 }, commit: ((String) -> String?)? = nil, cancel: (() -> Void)? = nil) {
        self.placeholder = placeholder; self._text = text; self.width = width; self.mono = mono
        self.transform = transform; self.commit = commit; self.cancel = cancel
    }

    /// Typed but not saved yet.
    private var pending: Bool { commit != nil && draft != nil && draft != text }
    private var lineColor: Color? { problem != nil ? face.danger : pending ? face.caution : nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField(placeholder, text: Binding(get: { draft ?? text }, set: { v in
                if commit == nil { text = transform(v) } else { draft = transform(v); problem = nil }
            }))
                .textFieldStyle(.plain).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(face.text)
                .accessibilityLabel(row ?? placeholder)
                .focused($focused)
                .onSubmit(finish)
                .onExitCommand(perform: undo)
                .onChange(of: focused) { f in if !f { finish() } }
                .onDisappear(perform: finish)       // leaving the page counts as clicking elsewhere, for this field's profile
                .padding(.vertical, 3)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Rectangle().fill(lineColor ?? (face.highContrast ? face.hairline : face.light ? Color.black(0.35) : Color.black(0.5))).frame(height: 1)
                        Rectangle().fill(face.highContrast ? Color.clear : face.light ? Color.white(0.6) : Color.white(0.04)).frame(height: 1)
                    }
                    .offset(y: 2)
                }
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
                // (the ring goes round the field and its line, drawn 2 pt under it, so the line still says what it says while the field
                // has the focus, and keeps off the text, which starts at the field's very edge. The field is no larger for it)
                .padding(.horizontal, 3).padding(.bottom, 2)
                .clFocusRing(radius: RadiusScale.key, focused: focused)
                .padding(.horizontal, -3).padding(.bottom, -2)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }   // the label stays level with the text
            if let problem {
                Text(problem).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize().padding(.top, 2)
            } else if pending {
                HStack(spacing: 4) {
                    KeyCap(text: "Return", color: face.caution, help: "Save it") { finish(); focused = true }
                    Text("saves ·")
                    KeyCap(text: "Esc", color: face.caution, help: "Put the saved text back") { undo(); focused = true }
                    Text("undoes")
                }
                .font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize().padding(.top, 2)
            }
        }
        .help(problem ?? (commit != nil ? "Return or click elsewhere saves it; Esc puts it back" : ""))
    }

    private func undo() { draft = nil; problem = nil; cancel?() }

    private func finish() {
        guard let commit, let d = draft else { return }
        if d == text { draft = nil; problem = nil; return }
        if let p = commit(d) { problem = p } else { draft = nil; problem = nil }
    }
}

/// A key named in a hint ("Return", "Esc"), drawn as a small key cap in the hint's colour; clicking it does what the
/// key does. It never takes the focus, so clicking it isn't "clicking elsewhere" for the field.
struct KeyCap: View {
    let text: String
    let color: Color
    var help = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(hover ? 0.24 : 0.12)))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(hover ? 1 : 0.55), lineWidth: 0.75))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .help(help)
    }
}
