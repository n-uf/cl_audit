// One line of news over a page or a card: what happened, and at most one thing to do about it.

import SwiftUI

/// A banner in one of four tones. The tone is a sign and a colour, never the colour alone.
public struct StatusBanner<Action: View>: View {
    public enum Tone: String, CaseIterable, Sendable {
        case info, ok, caution, danger
        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .ok: return "checkmark.circle.fill"
            case .caution: return "exclamationmark.triangle.fill"
            case .danger: return "xmark.octagon.fill"
            }
        }
        /// What a screen reader says before the words.
        var spoken: String {
            switch self {
            case .info: return "Note"
            case .ok: return "Done"
            case .caution: return "Warning"
            case .danger: return "Problem"
            }
        }
    }

    public let tone: Tone
    public let title: String
    public var detail: String? = nil
    @ViewBuilder let action: Action
    @Environment(\.face) private var face

    public init(tone: Tone, title: String, detail: String? = nil, @ViewBuilder action: () -> Action) {
        self.tone = tone; self.title = title; self.detail = detail; self.action = action()
    }

    private var ink: TokenColor {
        switch tone {
        case .info: return face.ink.muted
        case .ok: return face.ink.ok
        case .caution: return face.ink.caution
        case .danger: return face.ink.danger
        }
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: RadiusScale.window, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: tone.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(face.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cutLabelWatch(title, font: .system(size: 12, weight: .semibold))
                if let detail {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(face.highContrast ? face.text : face.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([tone.spoken + ": " + title, detail].compactMap { $0 }.joined(separator: ". "))
            action
        }
        .padding(.horizontal, SpaceScale.base).padding(.vertical, 8)
        .background {
            shape.fill(ink.opacity(face.highContrast ? 0.06 : 0.12).color)
                .overlay(shape.strokeBorder(ink.opacity(face.highContrast ? 1 : 0.38).color, lineWidth: 1))
        }
    }
}

extension StatusBanner where Action == EmptyView {
    public init(tone: Tone, title: String, detail: String? = nil) { self.init(tone: tone, title: title, detail: detail) { EmptyView() } }
}
