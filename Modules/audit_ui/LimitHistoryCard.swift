// audit_ui · the usage history's Limit card (docs/design/what-used-my-limit-sketch.html, A and B): the week's jumps, newest
// first, and beside the chosen one what likely ran then. The card's jump line opens it on that jump.
//
// Always an estimate: the percent is Anthropic's, the tokens are this Mac's session files'. A row says what ran while the bar
// rose; it never says "atlas used 15%". The app hands in the rows as words.
import AppKit
import cl_ui
import SwiftUI

/// One jump of the week as a row of the card: when, how far the bar moved, what ran, and the drivers behind it.
public struct LimitStepRow: Identifiable, Equatable {
    public let id: String
    /// "Thu 13:10 – 14:20"
    public var when: String
    /// "+15"
    public var points: String
    /// "atlas · 3 sessions · Opus 5.5", or that no session on this Mac ran.
    public var summary: String
    /// "≈ 9.2M" tokens; empty when nothing ran here.
    public var tokens: String
    public var info: LimitJumpInfo

    public init(id: String, when: String, points: String, summary: String, tokens: String, info: LimitJumpInfo) {
        self.id = id; self.when = when; self.points = points; self.summary = summary; self.tokens = tokens; self.info = info
    }
}

/// A profile the card can show.
public struct LimitProfileChoice: Equatable, Identifiable {
    public let id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct LimitHistoryCard: View {
    let profile: String
    let profiles: [LimitProfileChoice]
    let profileID: String?
    let rows: [LimitStepRow]
    let selected: String?
    /// The percent log and the session files are being read.
    let loading: Bool
    let select: (String) -> Void
    let choose: (String) -> Void
    @Environment(\.face) private var face

    /// `profiles` with more than one shows a key to pick the profile (the percent belongs to its account: one at a time).
    public init(profile: String, profiles: [LimitProfileChoice] = [], profileID: String? = nil, rows: [LimitStepRow], selected: String?,
                loading: Bool, select: @escaping (String) -> Void, choose: @escaping (String) -> Void = { _ in }) {
        self.profile = profile; self.profiles = profiles; self.profileID = profileID; self.rows = rows; self.selected = selected
        self.loading = loading; self.select = select; self.choose = choose
    }

    public var body: some View {
        ChartCard(title: "Limit", note: profile.isEmpty ? "the week, from cl_audit's reads" : "\(profile) · the week, from cl_audit's reads") {
            VStack(alignment: .leading, spacing: 10) {
                if profiles.count > 1 {
                    KeyPicker(options: profiles.map(\.id), selection: Binding(get: { profileID ?? profiles[0].id }, set: choose)) { id in
                        profiles.first { $0.id == id }?.name ?? id
                    }
                    .fixedSize()
                }
                if rows.isEmpty {
                    Text(loading ? "Reading…" : "No jump of 5 points or more yet. cl_audit keeps the week's percent from the day it began reading it.")
                        .font(.system(size: 12)).foregroundStyle(face.muted).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        table
                        if let row = rows.first(where: { $0.id == selected }) { LimitDriversView(info: row.info) }
                    }
                }
            }
        }
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                head("When", 118); head("Week", 40); head("What ran on this Mac", nil); head("Tokens", 56, trailing: true)
            }
            .padding(.horizontal, 8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(rows) { r in
                Button { select(r.id); Self.announce(r.info.spoken) } label: {
                    HStack(spacing: 10) {
                        Text(r.when).frame(width: 118, alignment: .leading)
                        Text(r.points).monospacedDigit().fontWeight(.semibold).frame(width: 40, alignment: .leading)
                        Text(r.summary).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                        Text(r.tokens).monospacedDigit().foregroundStyle(face.muted).frame(width: 56, alignment: .trailing)
                    }
                    .font(.system(size: 11.5)).foregroundStyle(face.text)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(r.id == selected ? Color.accentColor.opacity(0.22) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.spoken(r))
                .accessibilityAddTraits(r.id == selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func head(_ s: String, _ w: CGFloat?, trailing: Bool = false) -> some View {
        Text(s.uppercased()).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(face.muted)
            .frame(width: w, alignment: trailing ? .trailing : .leading).frame(maxWidth: w == nil ? .infinity : nil, alignment: .leading)
    }

    /// A row as a screen reader says it: when, the points, what ran and the tokens.
    static func spoken(_ r: LimitStepRow) -> String {
        "\(r.when), the week rose \(r.points) points. \(r.summary)" + (r.tokens.isEmpty ? "" : ", about \(r.tokens.replacingOccurrences(of: "≈ ", with: "")) tokens")
    }

    /// Choosing a row says its drivers, since they appear beside the table.
    static func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
