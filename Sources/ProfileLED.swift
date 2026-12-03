// A profile's own light and the colours a profile stands for: cl_audit's own (they read AccountEntry and TileColor), beside
// the look in Faces.swift.

import AppKit
import ProfileCore
import cl_ui
import SwiftUI

/// A profile's own light, before its name in the Settings tile bar and on its dashboard card: lit in the profile's colour;
/// unlit (dark, no glow) for a profile with no colour of its own (its Dock icon coloured by usage). Told from the in-use
/// lamp (green, on the address line) by its place and its colour.
struct ProfileLED: View {
    let color: TileColor?
    static let size: CGFloat = 7

    /// A key that stands for a profile (its Claude or Open window key): the LED in the profile's own colour, nil for none
    /// (a plain key, never an orange that isn't the profile's).
    static func keyTint(_ c: TileColor?) -> Color? { lamp(c).color.map { Color(nsColor: $0) } }
    /// A key whose LED says a state (the card's Open window: lit while the window is open) for a profile with no colour of
    /// its own: a neutral light, so the state still shows.
    static let neutral = Color.hex(0xd4d4d8)

    /// A chart's colour per profile, where a chart needs one (labelled by name): its own colour; a profile with none a
    /// neutral grey, a shade of its own when several have none. The shade follows the profile's id among all profiles with
    /// none (`all`: the whole list, not the chart's shown ones; by id, not by place), so hiding or reordering one doesn't
    /// move the others' greys. Mid
    /// greys, legible on the dark and the light faces; a seventh profile with none repeats the first's. Never an orange
    /// that isn't the profile's.
    static let greys: [UInt32] = [0x9ca3af, 0x78716c, 0xa8a29e, 0x71717a, 0x8b8b94, 0xb4b4bc]
    static func seriesColors(_ entries: [AccountEntry], among all: [AccountEntry]) -> [String: Color] {
        let noColour = all.filter { $0.ownColor == nil }.map(\.id).sorted()
        var out: [String: Color] = [:]
        for e in entries {
            if let c = keyTint(e.ownColor) { out[e.id] = c; continue }
            let i = noColour.firstIndex(of: e.id) ?? noColour.count
            out[e.id] = Color(nsColor: TileColor.hex(greys[i % greys.count]))
        }
        return out
    }

    /// The light a profile colour gives: its colour and lit, or unlit for none.
    static func lamp(_ c: TileColor?) -> (color: NSColor?, lit: Bool) { TileColor.lamp(c) }      // (Painter.swift: the plug-in's too)

    var body: some View {
        let l = Self.lamp(color)
        LED(color: l.color.map { Color(nsColor: $0) } ?? .clear, lit: l.lit, size: Self.size, bezel: true)
            .accessibilityHidden(true)
    }
}
