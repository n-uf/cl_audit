// audit_ui · the settings cards' one layout piece of cl_audit's own, the looks picker.
//
// One pattern for every settings card (layout A), of cl_ui's parts: a card (SCard) is one title with (i), then rows. A row (SRow): its
// label on the left, regular, with (i), in the same width on every card, its value on the right. On/off: SSwitch (the small lamp switch
// and a few words that follow the state). Two or three short words: SSegments beside the label. Longer words or more choices: a pop-up
// beside the label (MenuWell(fill:) with .faceMenuFill()). Pictures of small things: TileGrid under the label (SRow(stacked:)); colours:
// SwatchRow. At most one grey line under a row (SRowLine), saying what the current choice means. A card's preview: one PreviewStrip at
// its foot.
import CLUI
import SwiftUI

/// The looks of a large thing (a usage panel, a dashboard card, the widget) under a row's label: the choices as
/// segments and, under them, one large preview of the chosen look, together in one pane. Small things (Dock icon
/// styles, menu bar styles and colours) are tiles instead (cl_ui's TileGrid).
public struct SLooks<Value: Hashable, Preview: View>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    let preview: (Value) -> Preview
    @Environment(\.face) private var face

    public init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String,
                @ViewBuilder preview: @escaping (Value) -> Preview) {
        self.options = options; self._selection = selection; self.title = title; self.preview = preview
    }

    public var body: some View {
        VStack(spacing: 7) {
            PillPicker(options: options, selection: $selection, compact: true, fill: true, title: title)
            preview(selection)
        }
        .padding(7)
        .background(SurfaceShape(surface: face.strip, radius: 7))
    }
}

/// The "Time gone" row of a surface's look settings (cards, widget, Dock icon): Mark or Bar, in the look picker's own
/// pill picker, right under the picker and only while the look draws time gone.
public struct TimeGoneRow<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    static var label: String { "Time gone" }

    public init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String) {
        self.options = options; self._selection = selection; self.title = title
    }

    public var body: some View {
        SRow(label: Self.label, info: "How much of a limit's window has gone, as the look draws it: Mark is a white tick across the usage bar, Bar a thin bar above it.") {
            PillPicker(options: options, selection: $selection, compact: true, fill: true, title: title)
        }
    }
}
