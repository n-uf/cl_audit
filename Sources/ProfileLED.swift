// A profile's own light from its colour (TileColor, the Dock tile's too): what audit_ui's ProfileLED is given.

import AppKit
import audit_ui

extension ProfileLED {
    init(color: TileColor?) { self.init(light: Self.lamp(color).color) }

    /// The light a profile colour gives: its colour and lit, or unlit for none.
    nonisolated static func lamp(_ c: TileColor?) -> (color: NSColor?, lit: Bool) { TileColor.lamp(c) }      // (Painter.swift: the plug-in's too)

    /// A chart's colour per profile (`series`): its own, else a neutral grey among `all` the profiles.
    nonisolated static func series(_ entries: [AccountEntry], among all: [AccountEntry]) -> [String: NSColor] {
        func lights(_ list: [AccountEntry]) -> [(id: String, light: NSColor?)] { list.map { ($0.id, lamp($0.ownColor).color) } }
        return series(lights(entries), among: lights(all))
    }
}
