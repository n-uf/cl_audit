// The level colours, one source for every place a level is drawn: a panel's bars and numbers, and the Dock tile's deeper fills.

import AppKit

/// A level as the look draws it: grey (no level), green, amber, red or crimson (the app maps its own levels to these). Not
/// `none`: a `.none` would be ambiguous with Optional's beside an app's `levelColor(_ p: Double?)`.
public enum LevelTone: String, CaseIterable, Hashable, Sendable { case grey, green, amber, red, crimson }

/// The level colours by where they are drawn.
public enum LevelPalette {
    public enum Role: String, CaseIterable, Sendable {
        /// Bars, dots and numbers on a panel's plate.
        case panel
        /// A whole tile filled with the level: deeper, so white text on it stays readable.
        case tile
    }

    /// Crimson is Display P3, not sRGB: its reference (#eb445b) was sampled from a screenshot, which holds the display's own
    /// values, so this colour shows as #eb445b there.
    public static func color(_ tone: LevelTone, role: Role = .panel) -> TokenColor {
        switch (role, tone) {
        case (.panel, .grey): return .hex(0x6b7280)
        case (.panel, .green): return .hex(0x22c55e)
        case (.panel, .amber): return .hex(0xf59e0b)
        case (.panel, .red): return .hex(0xef4444)
        case (.panel, .crimson): return .p3(0xeb445b)
        case (.tile, .grey): return .hex(0x52525b)
        case (.tile, .green): return .hex(0x16a34a)
        case (.tile, .amber): return .hex(0xd97706)
        case (.tile, .red): return .hex(0xdc2626)
        case (.tile, .crimson): return .p3(0xd6304f)
        }
    }

    /// Increased Contrast: the panel's colours legible as text on a dark or a light plate, the tile's with white text on them.
    public static func highContrast(_ tone: LevelTone, role: Role = .panel, light: Bool = false) -> TokenColor {
        switch (role, light, tone) {
        case (.panel, false, .grey): return .hex(0xb4b9c2)
        case (.panel, false, .green): return .hex(0x4ade80)
        case (.panel, false, .amber): return .hex(0xfbbf24)
        case (.panel, false, .red): return .hex(0xff8a8a)
        case (.panel, false, .crimson): return .p3(0xff86a0)
        case (.panel, true, .grey): return .hex(0x3c4048)
        case (.panel, true, .green): return .hex(0x0a4f22)
        case (.panel, true, .amber): return .hex(0x6b3700)
        case (.panel, true, .red): return .hex(0x8f1109)
        case (.panel, true, .crimson): return .hex(0x7f0a2c)
        case (.tile, _, .grey): return .hex(0x3f3f46)
        case (.tile, _, .green): return .hex(0x0f6b31)
        case (.tile, _, .amber): return .hex(0x8a4600)
        case (.tile, _, .red): return .hex(0xb01818)
        case (.tile, _, .crimson): return .p3(0xa5163a)
        }
    }

    public static func nsColor(_ tone: LevelTone, role: Role = .panel) -> NSColor { color(tone, role: role).nsColor }
    public static func cgColor(_ tone: LevelTone, role: Role = .panel) -> CGColor { color(tone, role: role).cgColor }
}

/// The panel's level colours as AppKit colours (LevelPalette's `.panel` role, by name).
public enum LevelInk {
    public static let green = LevelPalette.nsColor(.green)
    public static let amber = LevelPalette.nsColor(.amber)
    public static let red = LevelPalette.nsColor(.red)
    public static let crimson = LevelPalette.nsColor(.crimson)
    public static let grey = LevelPalette.nsColor(.grey)

    /// A tone's colour.
    public static func color(_ t: LevelTone) -> NSColor {
        switch t {
        case .grey: return grey
        case .green: return green
        case .amber: return amber
        case .red: return red
        case .crimson: return crimson
        }
    }
}
