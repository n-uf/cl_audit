// audit_ui · a profile's own light and the colours a profile stands for. The app says which colour a profile has (its accent is the
// Dock tile's too: TileColor); nil is a profile with none of its own.
import AppKit
import CLUI
import SwiftUI

/// A profile's own light, before its name in the Settings tile bar and on its dashboard card: lit in the profile's colour;
/// unlit (dark, no glow) for a profile with no colour of its own (its Dock icon coloured by usage). Told from the in-use
/// lamp (green, on the address line) by its place and its colour.
public struct ProfileLED: View {
    let light: NSColor?
    static let size: CGFloat = 7

    public init(light: NSColor?) { self.light = light }

    /// A key that stands for a profile (its Claude or Open window key): the LED in the profile's own colour, nil for none
    /// (a plain key, never an orange that isn't the profile's).
    public static func tint(_ light: NSColor?) -> Color? { light.map { Color(nsColor: $0) } }
    /// A key whose LED says a state (the card's Open window: lit while the window is open) for a profile with no colour of
    /// its own: a neutral light, so the state still shows.
    static let neutral = Color.hex(0xd4d4d8)

    /// A chart's colour per profile, where a chart needs one (labelled by name): its own colour; a profile with none a
    /// neutral grey, a shade of its own when several have none. The shade follows the profile's id among all profiles with
    /// none (`all`: the whole list, not the chart's shown ones; by id, not by place), so hiding or reordering one doesn't
    /// move the others' greys. Mid
    /// greys, legible on the dark and the light faces; a seventh profile with none repeats the first's. Never an orange
    /// that isn't the profile's.
    nonisolated static let greys: [UInt32] = [0x9ca3af, 0x78716c, 0xa8a29e, 0x71717a, 0x8b8b94, 0xb4b4bc]
    /// `profiles`: the chart's, and `all` of them: each one's id and its own colour (nil: none).
    /// (From any thread: the week's numbers are worked out off the main one.)
    public nonisolated static func series(_ profiles: [(id: String, light: NSColor?)], among all: [(id: String, light: NSColor?)]) -> [String: NSColor] {
        let noColour = all.filter { $0.light == nil }.map(\.id).sorted()
        var out: [String: NSColor] = [:]
        for p in profiles {
            if let c = p.light { out[p.id] = c; continue }
            let i = noColour.firstIndex(of: p.id) ?? noColour.count
            out[p.id] = .hex(greys[i % greys.count])
        }
        return out
    }

    public var body: some View {
        LED(color: light.map { Color(nsColor: $0) } ?? .clear, lit: light != nil, size: Self.size, bezel: true)
            .accessibilityHidden(true)
    }
}
