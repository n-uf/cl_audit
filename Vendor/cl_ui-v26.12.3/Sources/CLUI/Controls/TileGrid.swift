// Pictures to pick from: a grid of tiles, a row of colours, a pair of small pictures, and a card's preview strip.

import SwiftUI

/// Pictures of small things to pick from (icon styles, colours), under a row's label, the card's full width: each a picture and its
/// name; the chosen one raised like a key, the others in recessed wells.
public struct TileGrid<ID: Hashable>: View {
    public struct Tile: Identifiable {
        public let id: ID
        public let title: String
        public var help: String
        public var enabled: Bool
        public let picture: AnyView
        public init(id: ID, title: String, help: String = "", enabled: Bool = true, picture: AnyView) {
            self.id = id; self.title = title; self.help = help; self.enabled = enabled; self.picture = picture
        }
    }
    public let tiles: [Tile]
    public let selected: ID?
    public var minWidth: CGFloat
    public var pictureHeight: CGFloat
    public let pick: (ID) -> Void
    @Environment(\.face) private var face

    public init(tiles: [Tile], selected: ID?, minWidth: CGFloat = 92, pictureHeight: CGFloat = 34, pick: @escaping (ID) -> Void) {
        self.tiles = tiles; self.selected = selected; self.minWidth = minWidth; self.pictureHeight = pictureHeight; self.pick = pick
    }

    public var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 5)], spacing: 5) {
            ForEach(tiles) { t in
                let on = t.id == selected
                Button { pick(t.id) } label: {
                    VStack(spacing: SpaceScale.tight) {
                        t.picture.frame(height: pictureHeight).accessibilityHidden(true)
                        TileCaption(title: t.title, chosen: on)
                    }
                    .padding(.horizontal, 4).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background {
                        if on { RaisedShape(finish: face.key, radius: 6) } else { WellShape(well: face.win, radius: 6) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!t.enabled)
                .opacity(t.enabled ? 1 : 0.4)
                .help(t.help.isEmpty ? t.title : t.help)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .controlFeedback(radius: 6)
            }
        }
        .padding(.top, 2).padding(.bottom, 4)
    }
}

/// The name under a picture: whole, on two lines when it must, and the same size whichever is chosen. A hidden semibold copy, the
/// widest it gets, decides the wrapping for both weights.
struct TileCaption: View {
    let title: String
    let chosen: Bool
    var size: CGFloat = 10
    @Environment(\.face) private var face

    var body: some View {
        let semibold = Font.system(size: size, weight: .semibold)
        Text(title).font(semibold).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .hidden()
            .overlay(alignment: .top) {
                Text(title).font(.system(size: size, weight: chosen ? .semibold : .regular)).multilineTextAlignment(.center)
                    .foregroundStyle(chosen ? face.text : face.muted)
            }
            .frame(maxWidth: .infinity)
            .cutLabelWatch(title, font: semibold)
    }
}

/// Colour swatches that wrap onto a second line when the column is narrow; optionally a "none" choice first.
public struct SwatchRow<ID: Hashable>: View {
    public struct Swatch: Identifiable {
        public let id: ID
        public let title: String
        /// One colour, or several round the circle (a colour that follows something).
        public let colors: [Color]
        public init(id: ID, title: String, colors: [Color]) { self.id = id; self.title = title; self.colors = colors }
        public init(id: ID, title: String, color: Color) { self.init(id: id, title: title, colors: [color]) }
    }
    public let swatches: [Swatch]
    public let selected: ID?
    /// The words of the "none" choice; nil: there is none.
    public var none: String?
    public var size: CGFloat
    public let pick: (ID?) -> Void
    @Environment(\.face) private var face

    public init(swatches: [Swatch], selected: ID?, none: String? = nil, size: CGFloat = 14, pick: @escaping (ID?) -> Void) {
        self.swatches = swatches; self.selected = selected; self.none = none; self.size = size; self.pick = pick
    }

    public var body: some View {
        WrapFlowLayout(spacing: 2) {
            if let none {
                dot(none, on: selected == nil, tap: { pick(nil) }) {
                    ZStack {
                        Circle().stroke(face.active ? face.muted : .secondary, lineWidth: 1.5)
                        Rectangle().fill(face.danger).frame(width: 1.5, height: size + 2).rotationEffect(.degrees(45))
                    }
                    .clipShape(Circle())
                }
            }
            ForEach(swatches) { s in
                dot(s.title, on: selected == s.id, tap: { pick(s.id) }) {
                    Circle().fill(AngularGradient(colors: s.colors + [s.colors.first ?? .clear], center: .center))
                        .overlay(Circle().stroke(face.highContrast ? face.hairline : Color.black(0.45), lineWidth: 1))
                }
            }
        }
    }

    /// One dot in its place; the chosen one has a ring lit in the LED's orange, a little apart from the colour.
    private func dot<V: View>(_ title: String, on: Bool, tap: @escaping () -> Void, @ViewBuilder _ picture: () -> V) -> some View {
        Button(action: tap) {
            picture().frame(width: size, height: size)
                .overlay {
                    if on {
                        Circle().stroke(face.highContrast ? face.text : FaceTheme.led, lineWidth: 1.5).padding(-3.5)
                            .shadow(color: FaceTheme.led.opacity(face.highContrast ? 0 : 0.55), radius: 3)
                    }
                }
                .padding(5)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .controlFeedback(radius: size / 2 + 5)
    }
}

/// A choice shown as small pictures side by side (an icon without and with its dot), each over its name; the chosen one in a window.
public struct DotChoice<Value: Hashable>: View {
    public struct Option: Identifiable {
        public let id: Value
        public let title: String
        public let picture: AnyView
        public init(id: Value, title: String, picture: AnyView) { self.id = id; self.title = title; self.picture = picture }
    }
    public let options: [Option]
    @Binding public var selection: Value
    @Environment(\.face) private var face

    public init(options: [Option], selection: Binding<Value>) { self.options = options; self._selection = selection }

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(options) { o in
                let on = o.id == selection
                Button { selection = o.id } label: {
                    VStack(spacing: 3) {
                        o.picture.frame(width: 30, height: 30).accessibilityHidden(true)
                        TileCaption(title: o.title, chosen: on).fixedSize()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background { if on { WellShape(well: face.win, radius: 6) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(o.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .controlFeedback(radius: 6)
            }
        }
    }
}

/// A card's preview, at its foot: "Preview" and what it shows, then the same thing in each of its states, left to right, each a
/// picture over its name.
public struct PreviewStrip: View {
    public struct Item {
        public let title: String
        public let picture: AnyView
        public init(title: String, picture: AnyView) { self.title = title; self.picture = picture }
    }
    public let caption: String
    public let items: [Item]
    @Environment(\.face) private var face

    public init(caption: String, items: [Item]) { self.caption = caption; self.items = items }

    public var body: some View {
        VStack(alignment: .leading, spacing: SpaceScale.snug) {
            HStack(alignment: .firstTextBaseline, spacing: SpaceScale.snug) {
                Text("Preview").font(.system(size: 11, weight: .semibold)).foregroundStyle(face.text).fixedSize()
                Text(caption).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cutLabelWatch(caption, font: .system(size: 10.5))
            }
            HStack(alignment: .top, spacing: SpaceScale.tight) {
                ForEach(items.indices, id: \.self) { i in
                    VStack(spacing: 3) {
                        items[i].picture.accessibilityHidden(true)
                        Text(items[i].title).font(.system(size: 9.5)).foregroundStyle(face.muted).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)       // whole, on two lines if it must
                            .frame(maxWidth: .infinity)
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
