// audit_ui · "What this does now": after a change to a setting that has no picture of its own, a short plain-language
// note says what the new value does. It floats over the bottom of the settings page, so nothing moves. (Which note a change gets is the
// app's: Sources/SettingNotes.swift.)
import CLUI
import SwiftUI

public struct SettingNote: Identifiable, Equatable {
    public let id = UUID()
    public let title: String
    public let text: String
    public init(title: String, text: String) { self.title = title; self.text = text }
}

/// The note, floating at the bottom of the settings page. It closes after 6 s (not while the pointer is on
/// it), with ×, or when the next note replaces it.
public struct SettingNoteBanner: View {
    let note: SettingNote
    let hover: (Bool) -> Void
    let close: () -> Void
    @Environment(\.face) private var outer

    public init(note: SettingNote, hover: @escaping (Bool) -> Void, close: @escaping () -> Void) { self.note = note; self.hover = hover; self.close = close }

    /// A small raised plate over the page: the title in a display window, the explanation, a close key.
    /// It stays dark on the light Silver face too, like the app's other floating parts.
    public var body: some View {
        let face: FaceTheme = outer.light ? Face.std.theme : outer
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                DisplayWindow(text: note.title)
                Text(note.text).font(.system(size: 12)).foregroundStyle(face.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).frame(width: 6) }
                .buttonStyle(PillButtonStyle(compact: true)).help("Close")
        }
        .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 10)
        .frame(maxWidth: 520)
        .background(RaisedShape(finish: Finish(stops: Finish.stops((0x343437, 0), (0x29292b, 1)), grain: face.module.grain,
                                               hi: .white(0.1), lo: .black(0.4), ring: .black, shadow: .black(0.6), shadowRadius: 18, shadowY: 10),
                                radius: face.moduleRadius == 10 ? 8 : 4))
        .environment(\.face, face)
        .environment(\.colorScheme, .dark)
        .onHover(perform: hover)
        .accessibilityElement(children: .combine)
    }
}
