// audit_ui · a profile's identity badge (cl_ui's IdentityBadgeView) as Settings shows and picks it: the styles' names, the choice for all
// profiles with a preview of it (General ▸ Dashboard cards), and the symbol one profile picks (its page ▸ Profile). The app says what
// is picked and keeps what is chosen (Sources/Dashboard.swift, Sources/AccountSettings.swift).
import AppKit
import CLUI
import SwiftUI

extension IdentityBadgeStyle {
    /// The style's name in Settings ▸ General ▸ Dashboard cards ▸ Profile icons, and in a move's preview.
    public var choiceTitle: String {
        switch self {
        case .monogram: return "Monogram"
        case .ring: return "Ring"
        case .emblem: return "Symbol"
        case .usageTile: return "Dock tile"
        }
    }
}

/// A badge in a place of one size whatever its style, so a change of style moves nothing: the badge, or for Dock tile the picture it
/// stands for (`tile`; none handed in: the letters).
struct BadgeSlot: View {
    let spec: IdentityBadgeSpec
    var tile: NSImage?
    static let side: CGFloat = 32
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    private var picture: NSImage? { spec.style == .usageTile ? tile : nil }

    var body: some View {
        ZStack {
            if let picture {
                // (a disabled profile's picture is muted, as the badge itself is)
                Image(nsImage: picture).resizable().frame(width: Self.side, height: Self.side)
                    .grayscale(spec.enabled ? 0 : 0.85).opacity(spec.enabled ? 1 : 0.55)
                    .animation(face.animation(.standard, reduceMotion: still), value: spec.enabled)
                    .accessibilityLabel(spec.spoken).accessibilityValue(spec.enabled ? "" : "unavailable").transition(.opacity)
            } else {
                IdentityBadgeView(spec).transition(.opacity)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .animation(face.animation(.standard, reduceMotion: still), value: picture != nil)
    }
}

/// Profile icons: the four styles, and three made-up profiles as the chosen one draws them.
struct ProfileIconsChoice: View {
    let style: IdentityBadgeStyle
    /// The samples' Dock tile pictures, in the samples' order (asked for with Dock tile only).
    var tiles: [NSImage] = []
    let pick: (IdentityBadgeStyle) -> Void

    static let samples: [(name: String, tint: TokenColor, symbol: String)] = [
        ("Work", .hex(0xd97757), "briefcase"), ("Personal", .hex(0x3b82f6), "house"), ("Side project", .hex(0x8b5cf6), "bolt"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SSegments(options: IdentityBadgeStyle.allCases, selection: Binding(get: { style }, set: { pick($0) }), title: { $0.choiceTitle })
            HStack(spacing: 10) {
                ForEach(Self.samples.indices, id: \.self) { i in
                    let s = Self.samples[i]
                    BadgeSlot(spec: IdentityBadgeSpec(name: s.name, style: style, tint: s.tint, symbol: s.symbol, size: .large),
                              tile: tiles.indices.contains(i) ? tiles[i] : nil)
                }
            }
        }
        .padding(.top, 2).padding(.bottom, 4)
    }
}

/// The symbol on a profile's badge: Auto, then cl_ui's curated ones, each a key of one size; the chosen one latched.
struct BadgeSymbolPicker: View {
    let selected: String?
    let pick: (String?) -> Void

    static let autoTitle = "Auto"
    static let titles: [String: String] = [
        "briefcase": "Briefcase", "house": "House", "terminal": "Terminal", "sparkles": "Sparkles", "bolt": "Bolt", "testtube.2": "Test tubes",
        "globe": "Globe", "building.2": "Buildings", "wrench": "Wrench", "cpu": "Processor", "star": "Star", "flame": "Flame", "shield": "Shield",
        "leaf": "Leaf", "cube": "Cube", "paperplane": "Paper plane",
    ]
    /// A symbol's name as it is said and shown under the pointer.
    static func title(_ symbol: String?) -> String { symbol.map { titles[$0] ?? $0 } ?? autoTitle }

    var body: some View {
        WrapFlowLayout(spacing: 4) {          // (two lines at a column's least width: none with a key by itself)
            key(nil, width: 42) { Text(Self.autoTitle) }
            ForEach(IdentityBadgeSymbols.all, id: \.self) { s in
                key(s, width: 26) { Image(systemName: s).font(.system(size: 11.5, weight: .semibold)) }
            }
        }
    }

    private func key(_ symbol: String?, width: CGFloat, @ViewBuilder legend: () -> some View) -> some View {
        let on = selected == symbol, content = legend()
        return Button { pick(symbol) } label: {
            KeyLook(latched: on, height: 26, hPad: 0) { content.frame(width: width) }
        }
        .buttonStyle(PressableKey())
        .help(Self.title(symbol))
        .accessibilityLabel("Badge icon \(Self.title(symbol))")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
