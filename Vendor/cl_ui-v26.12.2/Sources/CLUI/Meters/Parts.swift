// A provider's chip, a page with nothing on it yet, and one line of a health check.

import SwiftUI

/// Whose numbers these are: a small sign and a name.
public struct ProviderChip: View {
    public let name: String
    /// An SF Symbol, or nil for a dot in `tint`.
    public var symbol: String?
    public var tint: Color?
    @Environment(\.face) private var face

    public init(name: String, symbol: String? = nil, tint: Color? = nil) { self.name = name; self.symbol = symbol; self.tint = tint }

    public var body: some View {
        HStack(spacing: 5) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(face.highContrast ? face.text : tint ?? face.muted) }
                else { LED(color: tint ?? FaceTheme.led, lit: tint != nil, size: 5) }
            }
            .frame(width: 10)
            Text(name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(face.soft).lineLimit(1).fixedSize()
        }
        .padding(.leading, 6).padding(.trailing, 8).frame(height: 18)
        .background(WellShape(well: face.win, radius: 9))
        .labelEdgeWatch(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }
}

/// A page or a card with nothing to show yet: what belongs here, and the one thing that would fill it.
public struct EmptyStateView<Action: View>: View {
    public let symbol: String
    public let title: String
    public var message: String?
    @ViewBuilder let action: Action
    @Environment(\.face) private var face

    public init(symbol: String, title: String, message: String? = nil, @ViewBuilder action: () -> Action) {
        self.symbol = symbol; self.title = title; self.message = message; self.action = action()
    }

    public var body: some View {
        VStack(spacing: SpaceScale.base) {
            Image(systemName: symbol).font(.system(size: 24, weight: .light)).foregroundStyle(face.muted).accessibilityHidden(true)
            VStack(spacing: SpaceScale.tight) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(face.text)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                    .cutLabelWatch(title, font: .system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let message {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            action
        }
        .padding(.vertical, SpaceScale.wide).padding(.horizontal, SpaceScale.roomy)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyStateView where Action == EmptyView {
    public init(symbol: String, title: String, message: String? = nil) { self.init(symbol: symbol, title: title, message: message) { EmptyView() } }
}

/// One line of a health check: what was looked at, how it is, and what was found. A row keeps its height while it is being checked.
public struct DoctorRow: View {
    public enum Status: String, CaseIterable, Hashable, Sendable {
        case ok, caution, problem, unknown, checking
        var symbol: String {
            switch self {
            case .ok: return "checkmark.circle.fill"
            case .caution: return "exclamationmark.triangle.fill"
            case .problem: return "xmark.octagon.fill"
            case .unknown: return "questionmark.circle"
            case .checking: return "arrow.triangle.2.circlepath"
            }
        }
        var spoken: String {
            switch self {
            case .ok: return "fine"
            case .caution: return "worth a look"
            case .problem: return "a problem"
            case .unknown: return "not known"
            case .checking: return "checking"
            }
        }
    }
    public let label: String
    public let status: Status
    public var detail: String?
    public var first: Bool
    @Environment(\.face) private var face

    public init(label: String, status: Status, detail: String? = nil, first: Bool = false) {
        self.label = label; self.status = status; self.detail = detail; self.first = first
    }

    private var ink: Color {
        switch status {
        case .ok: return face.ok
        case .caution: return face.caution
        case .problem: return face.danger
        case .unknown, .checking: return face.muted
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !first { EngravedRule() }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Group {
                    if status == .checking { PulsingSymbol(name: status.symbol, size: 11, color: ink) }
                    else { Image(systemName: status.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink) }
                }
                .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 12.5)).foregroundStyle(face.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cutLabelWatch(label, font: .system(size: 12.5))
                    if let detail {
                        Text(detail).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, 7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue([status.spoken, detail].compactMap { $0 }.joined(separator: ". "))
    }
}
