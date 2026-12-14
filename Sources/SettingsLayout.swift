// Settings layout pieces of cl_audit's own: a colour row that wraps, the Claude open dot's choice, the looks and tiles
// pickers, a card's preview strip, and the small pictures some (i) explanations carry. The shared parts (the columns, cards,
// rows, switches and segments) are in SettingsParts.swift.

import cl_ui
import SwiftUI

/// Colour swatches that wrap onto a second line when the column is narrow; optionally a "none" choice first.
struct SwatchRow: View {
    let colors: [TileColor]
    let selected: TileColor?
    var none = false
    let pick: (TileColor?) -> Void

    var body: some View {
        FlowLayout(spacing: 2) {
            if none { NoneSwatch(selected: selected == nil, size: 14).onTapGesture { pick(nil) }.help("No frame") }
            ForEach(colors, id: \.self) { c in
                Swatch(color: c, selected: selected == c, size: 14).onTapGesture { pick(c) }.help(c.title)
            }
        }
    }
}

/// The Claude open dot, picked like a colour: the profile's icon without and with the dot.
struct DotChoice: View {
    @Binding var entry: AccountEntry
    @Environment(\.face) private var face
    var body: some View {
        HStack(spacing: 8) {
            ForEach([false, true], id: \.self) { on in
                Button { entry.windowDot = on } label: {
                    VStack(spacing: 3) {
                        Image(nsImage: tile(on)).resizable().frame(width: 30, height: 30)
                        Text(on ? "while open" : "none").font(.system(size: 10, weight: entry.windowDot == on ? .semibold : .regular))
                            .foregroundStyle(entry.windowDot == on ? face.text : face.muted)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background { if entry.windowDot == on { WellShape(well: face.win, radius: 6) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
    private func tile(_ open: Bool) -> NSImage {
        var m = TileModel(label: entry.label.isEmpty ? "?" : entry.label, fiveHour: 26, weekly: 12, stale: false,
                          style: entry.style, tint: entry.color, frame: entry.frame, fiveHourElapsed: 40, weeklyElapsed: 50, timeGone: entry.timeGone)
        m.windowOpen = open
        return Painter.image(m, pixels: 96)
    }
}

// MARK: - One pattern for every settings card (layout A)
//
// A card: one title with (i), then rows. A row: its label on the left, regular, with (i), in the same width on every
// card (SRow.labelWidth), its value on the right. On/off: SSwitch (the small lamp switch and a few words that follow
// the state). Two or three short words: SSegments beside the label. Longer words or more choices: a pop-up beside the
// label (MenuWell(fill:) with .faceMenuFill()). Pictures: STiles under the label (SRow(stacked:)). At most one grey line
// under a row (SRowLine), saying what the current choice means. A card's preview: one PreviewStrip at its foot.

/// The looks of a large thing (a usage panel, a dashboard card, the widget) under a row's label: the choices as
/// segments and, under them, one large preview of the chosen look, together in one pane. Small things (Dock icon
/// styles, menu bar styles and colours) are tiles instead (STiles).
struct SLooks<Value: Hashable, Preview: View>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    let preview: (Value) -> Preview
    @Environment(\.face) private var face

    init(options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String,
         @ViewBuilder preview: @escaping (Value) -> Preview) {
        self.options = options; self._selection = selection; self.title = title; self.preview = preview
    }

    var body: some View {
        VStack(spacing: 7) {
            PillPicker(options: options, selection: $selection, compact: true, fill: true, title: title)
            preview(selection)
        }
        .padding(7)
        .background(SurfaceShape(surface: face.strip, radius: 7))
    }
}

/// Pictures of small things to pick from (Dock icon styles, menu bar styles and colours), under a row's label, the
/// card's full width: a grid of tiles, each a picture and its name; the chosen one raised like a key, the others in
/// recessed wells. A large thing (a usage panel, a card) gets SLooks instead: its picture would be too small here.
struct STiles<ID: Hashable>: View {
    struct Tile: Identifiable {
        let id: ID
        let title: String
        var help = ""
        var enabled = true
        let picture: AnyView
    }
    let tiles: [Tile]
    let selected: ID
    var minWidth: CGFloat = 92
    var pictureHeight: CGFloat = 34
    let pick: (ID) -> Void
    @Environment(\.face) private var face

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 5)], spacing: 5) {
            ForEach(tiles) { t in
                let on = t.id == selected
                VStack(spacing: 4) {
                    t.picture.frame(height: pictureHeight)
                    Text(t.title).font(.system(size: 10, weight: on ? .semibold : .regular)).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)       // whole, on two lines if it must: never shrunk or cut
                        .foregroundStyle(on ? face.text : face.muted)
                        .cutLabelWatch(t.title, font: .system(size: 10, weight: on ? .semibold : .regular))
                }
                .padding(.horizontal, 4).padding(.vertical, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background {
                    if on { RaisedShape(finish: face.key, radius: 6, pressed: false) } else { WellShape(well: face.win, radius: 6) }
                }
                .opacity(t.enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onTapGesture { if t.enabled { withAnimation(.easeOut(duration: 0.12)) { pick(t.id) } } }
                .help(t.help.isEmpty ? t.title : t.help)
            }
        }
        .padding(.top, 2).padding(.bottom, 4)
    }
}

/// A card's preview, at its foot: "Preview" and what it shows, then the same states left to right (not running or no
/// numbers yet · plenty left · half used · at limit · full), each a picture over its name.
struct PreviewStrip: View {
    struct Item { let title: String; let picture: AnyView }
    let caption: String
    let items: [Item]
    @Environment(\.face) private var face

    /// The states every preview shows, in order, with the 5-hour and weekly levels they're drawn at (nil: no numbers).
    static let states: [(title: String, five: Double?, week: Double?)] =
        [("no numbers", nil, nil), ("plenty left", 12, 20), ("half used", 58, 45), ("at limit", 88, 78), ("full", 100, 64)]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Preview").font(.system(size: 11, weight: .semibold)).foregroundStyle(face.text)
                Text(caption).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    .cutLabelWatch(caption, font: .system(size: 10.5))
            }
            HStack(alignment: .top, spacing: 4) {
                ForEach(items.indices, id: \.self) { i in
                    VStack(spacing: 3) {
                        items[i].picture
                        Text(items[i].title).font(.system(size: 9.5)).foregroundStyle(face.muted).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)       // whole, on two lines if it must
                            .cutLabelWatch(items[i].title, font: .system(size: 9.5))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .faceWindow(radius: 6)
        .padding(.top, 6)
    }
}
