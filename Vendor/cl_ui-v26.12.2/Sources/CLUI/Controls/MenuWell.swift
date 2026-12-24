// A menu's button, drawn as a recess.

import AppKit
import SwiftUI

/// A menu's button: a dark recess with the value and small arrows; the list that opens is macOS's own.
public struct MenuWell: View {
    public let text: String
    public var mono = false
    public var tint: Color? = nil          // the value's own colour (the Login pop-up: green signed in, red another account)
    public var icon: String? = nil         // a status sign after the value, inside the well (a warning, a clock)
    public var fill = false                // as wide as it's given (a settings row's value column), arrows at the right end
    /// Where a value too long for its well is cut, as a last resort: at the end, so the start of an account state,
    /// an address or a path stays readable ("not sig…d in yet" or "~/.cl…-main" from a cut in the middle read badly).
    public var truncation: Text.TruncationMode = .tail
    /// A view in the value's place (the app's: an address drawn as its stand-in while addresses are hidden);
    /// the other views of the well, its status sign, stay readable. `text` is then ignored.
    public var standIn: AnyView? = nil
    @Environment(\.face) private var face
    public init(text: String, mono: Bool = false, tint: Color? = nil, icon: String? = nil, fill: Bool = false,
                truncation: Text.TruncationMode = .tail, standIn: AnyView? = nil) {
        self.text = text; self.mono = mono; self.tint = tint; self.icon = icon; self.fill = fill
        self.truncation = truncation; self.standIn = standIn
    }
    public var body: some View {
        let ink = face.ink.menuText.color
        HStack(spacing: 7) {
            Group {
                if let standIn { standIn } else { Text(text) }
            }
            .font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12)).lineLimit(1)
            .truncationMode(truncation)
            .foregroundStyle(tint ?? ink)
            if fill { Spacer(minLength: 0) }
            if let icon { Image(systemName: icon).font(.system(size: 10)).foregroundStyle(tint ?? ink).accessibilityHidden(true) }
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 7.5, weight: .semibold)).opacity(0.8).accessibilityHidden(true)
        }
        .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
        .foregroundStyle(ink)
        .padding(.leading, 9).padding(.trailing, 8)
        .frame(height: 22)
        .background(WellShape(well: face.menuWell, radius: 4))
        .contentShape(Rectangle())
    }
}

extension View {
    /// A Menu drawn with a MenuWell (or another custom) label.
    public func faceMenu() -> some View { menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().clFocusRing(radius: 4) }

    /// A face menu whose value may get shorter (with "…") when its column is narrow, instead of pushing the card wider.
    func faceMenuShrinking() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true).clFocusRing(radius: 4)
    }

    /// A face menu as wide as a settings row's value column (its MenuWell drawn with `fill`), so the right edges of
    /// the pop-ups and fields on a card line up.
    public func faceMenuFill() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).clFocusRing(radius: 4)
    }
}
