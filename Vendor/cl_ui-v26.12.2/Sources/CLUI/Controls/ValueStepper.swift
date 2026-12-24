// The stepper.

import AppKit
import SwiftUI

/// The one stepper: − and + keys round a display window that is as wide as the widest value the row can show
/// (`values`), so the keys stay put as the value changes, and line up across rows handed the same set. The same gap on
/// both sides of the display; it sits at the start of the value column like every control there.
public struct ValueStepper: View {
    public let text: String
    /// Every value the row can show (or several rows' together, to line their keys up): the display fits the widest.
    public let values: [String]
    public let down: () -> Void
    public let up: () -> Void
    @Environment(\.settingsRowLabel) private var row

    public init(text: String, values: [String], down: @escaping () -> Void, up: @escaping () -> Void) {
        self.text = text; self.values = values; self.down = down; self.up = up
    }

    static let gap: CGFloat = 6

    /// The value the display is sized for: the longest (the display's type is monospaced, so the longest is the widest).
    static func widest(_ values: [String]) -> String { values.max { $0.count < $1.count } ?? "" }

    public var body: some View {
        HStack(spacing: Self.gap) {
            Button(action: down) { Image(systemName: "minus").font(.system(size: 9, weight: .bold)).frame(width: 8) }
                .accessibilityLabel(row.map { "Less: \($0)" } ?? "Less").accessibilityValue(text)
            // sized by the widest value (hidden), the value drawn over it at that width
            DisplayWindow(text: Self.widest(values + [text])).hidden()
                .overlay(alignment: .leading) { DisplayWindow(text: text, fill: true) }
            Button(action: up) { Image(systemName: "plus").font(.system(size: 9, weight: .bold)).frame(width: 8) }
                .accessibilityLabel(row.map { "More: \($0)" } ?? "More").accessibilityValue(text)
        }
        .buttonStyle(PillButtonStyle(tint: nil, compact: true))
    }
}
