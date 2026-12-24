// The settings cards' pieces, the app's side: the profiles' colours to pick from, and the states every icon preview shows.
// The pieces themselves are cl_ui's (cards, rows, SwatchRow, TileGrid, PreviewStrip …) and audit_ui's (SettingsLayout.swift, ColourOption.swift).

import AppKit
import audit_ui

extension ColourOption {
    /// A profile colour, by usage as the levels round the circle.
    init(_ c: TileColor) { self.init(id: c.rawValue, title: c.title, colors: c.swatch) }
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
