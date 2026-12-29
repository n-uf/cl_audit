// The columns of a settings page.

import AppKit
import SwiftUI

/// Hands its content the width of the settings column it's in (SettingsColumns sets it), read where the card is drawn:
/// a card built by a page above the columns can't read the column's environment itself.
public struct InSettingsColumn<Content: View>: View {
    @Environment(\.settingsColumnWidth) private var width
    @ViewBuilder let content: (CGFloat) -> Content
    public init(@ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.content = content
    }
    public var body: some View { content(width) }
}

/// A printed label at the top of a settings column: what its cards are about ("How usage looks").
public struct ColumnHead: View {
    public let text: String
    @Environment(\.face) private var face
    public init(text: String) {
        self.text = text
    }
    /// The LED's orange; on Silver, where that is far too light to read, and in Increased Contrast, the face's link ink (a burnt orange).
    public nonisolated static func ink(_ face: FaceTheme) -> TokenColor { face.highContrast || face.light ? face.ink.link : LampInk.led.opacity(0.9) }

    public var body: some View {
        Text(text).font(.system(size: 9.5, weight: .bold)).tracking(1.6).textCase(.uppercase)
            .foregroundStyle(face.highContrast || face.active ? Self.ink(face).color : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)          // whole, on a second line if it must: never cut or shrunk
            .frame(maxWidth: .infinity, alignment: .leading)
            .cutLabelWatch(text, font: .system(size: 9.5, weight: .bold), tracking: 1.6, uppercase: true)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 4).padding(.top, 2).padding(.bottom, -3)
    }
}

/// Settings cards in groups, a group per column, in reading order: as many columns as fit (each 340–460 pt,
/// never stretched). When there are fewer columns than groups, the later groups stack in the last column, or, for
/// two columns, the `two` arrangement when one is given; with one column everything follows in order. Extra width
/// stays empty rather than widening cards.
public struct SettingsColumns: View {
    public let width: CGFloat
    public let groups: [[AnyView]]
    public var two: [[AnyView]]? = nil

    public init(width: CGFloat, groups: [[AnyView]], two: [[AnyView]]? = nil) {
        self.width = width; self.groups = groups; self.two = two
    }

    static let minColumn: CGFloat = 340
    static let maxColumn: CGFloat = 460
    public static let spacing: CGFloat = 10

    public var body: some View {
        // as many columns as fit, never more than there are groups: the width is shared by the columns in use, so cards
        // grow to 460 pt as the window widens instead of dropping back to 340 when a fourth column would fit
        let n = min(groups.count, max(1, Int(((width + Self.spacing) / (Self.minColumn + Self.spacing)).rounded(.down))))
        let w = min(Self.maxColumn, (width - CGFloat(n - 1) * Self.spacing) / CGFloat(n))
        let cols: [[AnyView]] = n >= groups.count ? groups
            : n == 1 ? [groups.flatMap { $0 }]
            : n == 2 && two != nil ? two!
            : Array(groups.prefix(n - 1)) + [groups.dropFirst(n - 1).flatMap { $0 }]
        HStack(alignment: .top, spacing: Self.spacing) {
            ForEach(cols.indices, id: \.self) { i in
                VStack(spacing: Self.spacing) {
                    ForEach(cols[i].indices, id: \.self) { j in cols[i][j] }
                }
                .frame(width: w)
                .fixedSize(horizontal: false, vertical: true)    // each card keeps its own height
                .environment(\.settingsColumnWidth, w)           // cards with long values stack below SRow.stackBelow
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The width of the settings column a card is in (SettingsColumns sets it; outside one it's unlimited).
private struct SettingsColumnWidthKey: EnvironmentKey { static let defaultValue: CGFloat = .infinity }
extension EnvironmentValues {
    public var settingsColumnWidth: CGFloat {
        get { self[SettingsColumnWidthKey.self] }
        set { self[SettingsColumnWidthKey.self] = newValue }
    }
}
