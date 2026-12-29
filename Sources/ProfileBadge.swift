// ProfileBadge: what a profile's identity badge shows (cl_ui's IdentityBadgeView draws it: the dashboard card, the launcher's row,
// Settings), worked out from plain values alone: no store, no preference and no view. The callers hand in what the profile has and the
// style picked (Settings ▸ General ▸ Dashboard cards ▸ Profile icons).

import CLUITokens
import Foundation

enum ProfileBadge {
    /// The tint of a profile with no colour of its own: a neutral grey, never an orange that isn't the profile's.
    static let neutral = TokenColor.hex(0x71717a)

    /// A profile's colour as a badge's tint: the accent's own sRGB values. "By usage" has no one colour, so it takes orange.
    static func tint(_ color: TileColor?) -> TokenColor {
        guard let color else { return neutral }
        return TokenColor((color == .usage ? TileColor.orange : color).color(fiveHour: nil, stale: false))
    }

    /// Whose program a profile is, for the badge's corner: each with a symbol of its own, as two names start alike.
    static func pip(_ provider: ProviderKind) -> IdentityProviderPip {
        switch provider {
        case .claude: return IdentityProviderPip(label: provider.displayName, tint: .hex(0xd97757), glyph: "sparkles")
        case .codex: return IdentityProviderPip(label: provider.displayName, tint: .hex(0x10a37f), glyph: "terminal")
        case .antigravity: return IdentityProviderPip(label: provider.displayName, tint: .hex(0x4285f4), glyph: "paperplane")
        case .unsupported: return IdentityProviderPip(label: provider.displayName, tint: neutral)
        }
    }

    /// The symbol a profile shows with the Symbol style and none picked: the same one for the same id on every run and Mac
    /// (FNV-1a over the id's UTF-8 bytes; Swift's own hashes differ from run to run).
    static func automaticSymbol(id: String) -> String {
        let hash = id.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let all = IdentityBadgeSymbols.all
        return all[Int((hash ^ (hash >> 32)) % UInt64(all.count))]
    }

    /// The badge of a profile. Dock tile picked for all wins; else a symbol picked for the profile is shown as a symbol badge; else the
    /// style picked for all, the Symbol one with the profile's automatic symbol. The letters are the name's, but for an icon label of up
    /// to three letters, which is taken as chosen ones. `providerPip` is drawn only where there are two providers or more.
    static func spec(id: String, name: String, label: String, ownColor: TileColor?, badgeSymbol: String?, globalStyle: IdentityBadgeStyle,
                     size: IdentityBadgeSize = .large, providerPip: IdentityProviderPip? = nil, providers: Int = 1,
                     enabled: Bool = true) -> IdentityBadgeSpec {
        let style: IdentityBadgeStyle, symbol: String?
        if globalStyle == .usageTile {
            (style, symbol) = (.usageTile, nil)
        } else if let picked = IdentityBadgeSymbols.validated(badgeSymbol) {
            (style, symbol) = (.emblem, picked)
        } else {
            (style, symbol) = (globalStyle, globalStyle == .emblem ? automaticSymbol(id: id) : nil)
        }
        let named = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = label.count <= IdentityMonogram.most ? IdentityMonogram.cleaned(label) : nil
        return IdentityBadgeSpec(name: named.isEmpty ? label : named, style: style, tint: tint(ownColor), monogram: chosen, symbol: symbol,
                                 size: size, providerPip: providerPip?.shown(providers: providers), enabled: enabled)
    }
}

extension AccountEntry {
    /// The profile's badge with `style` picked for all profiles; `providers`: how many programs the profiles listed with it
    /// are of (from two on the corner says Claude).
    func identityBadge(style: IdentityBadgeStyle, size: IdentityBadgeSize = .large, providers: Int = 1) -> IdentityBadgeSpec {
        ProfileBadge.spec(id: id, name: name, label: label, ownColor: ownColor, badgeSymbol: badgeSymbol, globalStyle: style,
                          size: size, providerPip: ProfileBadge.pip(.claude), providers: providers, enabled: enabled)
    }
}

extension ToolProfileEntry {
    /// A tool profile's badge, as `AccountEntry.identityBadge`.
    func identityBadge(style: IdentityBadgeStyle, size: IdentityBadgeSize = .large, providers: Int = 1) -> IdentityBadgeSpec {
        ProfileBadge.spec(id: id, name: name, label: label, ownColor: TileColor(rawValue: accent), badgeSymbol: badgeSymbol, globalStyle: style,
                          size: size, providerPip: ProfileBadge.pip(provider), providers: providers, enabled: enabled)
    }
}
