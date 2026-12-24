// The settings cards' pieces, the app's side: the profiles' colours as cl_ui's swatches, and the states every icon preview shows.
// The pieces themselves are cl_ui's (cards, rows, SwatchRow, TileGrid, PreviewStrip …) and audit_ui's (SettingsLayout.swift).

import AppKit
import CLUI

extension SwatchRow where ID == TileColor {
    /// The profile colours to pick from, by usage as the levels round the circle. `none`: the crossed circle first (no frame).
    init(colors: [TileColor], selected: TileColor?, none: Bool = false, size: CGFloat = 14, pick: @escaping (TileColor?) -> Void) {
        self.init(swatches: colors.map { c in
            Swatch(id: c, title: c.title, colors: c.swatch.map { TokenColor($0).color })
        }, selected: selected, none: none ? "No frame" : nil, size: size, pick: pick)
    }
}

extension TileColor {
    /// The colours its swatch shows: one, or the levels' for by usage.
    var swatch: [NSColor] {
        self == .usage ? [Painter.green, Painter.amber, Painter.red, Painter.crimson] : [color(fiveHour: nil, stale: false)]
    }
}

/// The states every icon preview shows (PreviewStrip), in order, with the 5-hour and weekly levels they're drawn at (nil: no numbers).
enum PreviewStates {
    static let all: [(title: String, five: Double?, week: Double?)] =
        [("no numbers", nil, nil), ("plenty left", 12, 20), ("half used", 58, 45), ("at limit", 88, 78), ("full", 100, 64)]
}
