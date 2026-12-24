// audit_ui · Settings ▸ General ▸ App icon: the designs of the cl_audit app's own icon to pick from. The app draws every picture (its
// AppIcon) and keeps the choice; the picker shows them and says what was picked.
import AppKit
import CLUI
import SwiftUI

/// What the picker shows: the designs, and, for the chosen one, its own choices or how it looks at Dock sizes.
public struct AppIconChoices: Equatable {
    /// One picture to pick, with its name.
    public struct Choice: Equatable, Identifiable {
        public let id: String
        public let title: String
        public let picture: NSImage
        public init(id: String, title: String, picture: NSImage) { self.id = id; self.title = title; self.picture = picture }
    }
    /// One row of a design's own choices ("Plate"): each drawn as the icon it gives.
    public struct Row: Equatable, Identifiable {
        public let id: String
        public let label: String
        public let choices: [Choice]
        public let chosen: String
        public init(id: String, label: String, choices: [Choice], chosen: String) {
            self.id = id; self.label = label; self.choices = choices; self.chosen = chosen
        }
    }
    /// The chosen design at one of the Dock's sizes, in points.
    public struct Sized: Equatable, Identifiable {
        public let points: Int
        public let picture: NSImage
        public var id: Int { points }
        public init(points: Int, picture: NSImage) { self.points = points; self.picture = picture }
    }
    public var designs: [Choice]
    public var chosen: String
    /// The chosen design's own choices; empty: it has none, and `sizes` shows it instead.
    public var rows: [Row]
    public var sizes: [Sized]

    public init(designs: [Choice], chosen: String, rows: [Row], sizes: [Sized]) {
        self.designs = designs; self.chosen = chosen; self.rows = rows; self.sizes = sizes
    }
}

/// The designs in rows like the profiles' Icon gallery; the chosen one opens into a
/// lane under its row — Front panel's choices (each drawn as the icon it gives), or the icon at Dock sizes.
public struct AppIconPicker: View {
    @ObservedObject var live: LiveValue<AppIconChoices>
    /// A design was picked, by its id.
    let pick: (String) -> Void
    /// A choice in one of the design's rows was picked: the row's id and the choice's.
    let pickInRow: (_ row: String, _ choice: String) -> Void
    @Environment(\.face) private var face
    static let labelWidth: CGFloat = 50
    /// "Monogram" in semibold 9 pt is about 49 pt wide: the tile and its padding.
    static let tileMinWidth: CGFloat = 56

    public init(live: LiveValue<AppIconChoices>, pick: @escaping (String) -> Void, pickInRow: @escaping (_ row: String, _ choice: String) -> Void) {
        self.live = live; self.pick = pick; self.pickInRow = pickInRow
    }

    /// The six designs in one sunken row (the chosen one raised), then, in one pane, Front panel's choices as label
    /// rows, or how the chosen design looks at Dock sizes.
    public var body: some View {
        let value = live.value
        VStack(alignment: .leading, spacing: 8) {
            // a tile is at least as wide as its longest name ("Monogram", never broken): a narrow card puts the rest on a second row
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileMinWidth), spacing: 2)], spacing: 2) {
                ForEach(value.designs) { tile($0, on: $0.id == value.chosen) }
            }
                .padding(4)
                .faceWindow(radius: 6)
            lane(value)
                .padding(.horizontal, 9).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SurfaceShape(surface: face.strip, radius: 7))
        }
    }

    private func tile(_ s: AppIconChoices.Choice, on: Bool) -> some View {
        VStack(spacing: 3) {
            Image(nsImage: s.picture).resizable().frame(width: 36, height: 36)
            TileName(title: s.title, chosen: on, size: 9)       // whole, on two lines if it must, the same height chosen or not
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.vertical, 5).padding(.horizontal, 1)
        .background { if on { RaisedShape(finish: face.key, radius: 5, pressed: false) } }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { pick(s.id) } }
        .help("\(s.title) app icon")
    }

    @ViewBuilder private func lane(_ value: AppIconChoices) -> some View {
        if !value.rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) { ForEach(value.rows) { optionRow($0) } }
        } else {
            HStack(alignment: .center, spacing: 8) {
                Text("Dock sizes").font(.system(size: 11, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    .frame(width: Self.labelWidth + 14, alignment: .leading)
                    .cutLabelWatch("Dock sizes", font: .system(size: 11, weight: .semibold))
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(value.sizes) { s in
                        Image(nsImage: s.picture).resizable().frame(width: CGFloat(s.points), height: CGFloat(s.points))
                    }
                }
            }
        }
    }

    /// One of Front panel's choices: its label on the left, the choices after it (wrapping in a narrow column).
    private func optionRow(_ row: AppIconChoices.Row) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(row.label).font(.system(size: 11, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.labelWidth, alignment: .leading)
                .cutLabelWatch(row.label, font: .system(size: 11, weight: .semibold))
            WrapFlowLayout(spacing: 2, alignment: .top) {
                ForEach(row.choices) { o in
                    let on = row.chosen == o.id
                    VStack(spacing: 2) {
                        Image(nsImage: o.picture).resizable().frame(width: 26, height: 26)
                        Text(o.title).font(.system(size: 9, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? face.text : face.muted).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 3).padding(.vertical, 3)
                    .background { if on { RaisedShape(finish: face.key, radius: 5, pressed: false) } }
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { pickInRow(row.id, o.id) } }
                    .help("\(row.label): \(o.title)")
                }
            }
        }
    }
}
