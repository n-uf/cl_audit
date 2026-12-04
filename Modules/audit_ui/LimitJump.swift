// audit_ui · "what used my limit": the card's one line about the week's newest jump, and the drivers it opens.
//
// The percent comes from Anthropic and the tokens from Claude Code's session files, so they never match exactly: the drivers
// are the projects and models that ran while the bar rose, with their share of this Mac's tokens in that time, always shown
// with the caveat. Nothing here reads anything: the app hands in the words and the shares.
import AppKit
import SwiftUI

/// What the line and its drivers say, all as words and shares (the app builds it from the record's jump).
public struct LimitJumpInfo: Equatable {
    public struct Share: Equatable {
        public var name: String
        public var share: Double          // 0…1 of the tokens in that time
        public init(name: String, share: Double) { self.name = name; self.share = share }
    }

    /// "+15 points since 13:10 · atlas · 3 sessions · Opus 5.5": the line under the bars.
    public var headline: String
    /// "The week rose 15 points"
    public var title: String
    /// "Thu 13:10 – 14:20"
    public var when: String
    /// "62% → 77%"
    public var change: String
    public var projects: [Share]
    public var models: [Share]
    /// "3 sessions ran in that time", nil when not known.
    public var sessions: String?
    /// Usage history is off: nothing was looked at, so there is no one to name (not "no session on this Mac").
    public var historyOff: Bool
    /// LimitDrivers.caveat: shown whenever the drivers are.
    public var caveat: String

    /// The drivers as a screen reader says them (and as they are announced when a row is chosen).
    public var spoken: String {
        if historyOff { return "\(title). Usage history is off, so cl_audit can't say what ran." }
        func list(_ s: [Share]) -> String { s.map { "\($0.name), about \(Int((min(max($0.share, 0), 1) * 100).rounded())) percent" }.joined(separator: "; ") }
        var parts = ["\(title). \(when), \(change)."]
        if projects.isEmpty && models.isEmpty { parts.append("No session on this Mac in that time.") }
        if !projects.isEmpty { parts.append("Projects: " + list(projects) + ".") }
        if !models.isEmpty { parts.append("Models: " + list(models) + ".") }
        if let s = sessions { parts.append(s + ".") }
        return parts.joined(separator: " ")
    }

    public init(headline: String, title: String, when: String, change: String, projects: [Share], models: [Share],
                sessions: String?, historyOff: Bool = false, caveat: String) {
        self.headline = headline; self.title = title; self.when = when; self.change = change
        self.projects = projects; self.models = models; self.sessions = sessions; self.historyOff = historyOff; self.caveat = caveat
    }
}

/// The card's line under the limits: the newest jump and what likely drove it, a link in the card's own colour with " ›";
/// on hover the pointing hand and an underline. A click opens the usage history on the Limit card, at that jump (`open`).
public struct LimitJumpLine: View {
    let info: LimitJumpInfo
    let color: Color
    /// nil: there is no history to open (Usage history is off): the drivers open in a popover beside the line instead.
    let open: (() -> Void)?
    @State private var popover = false
    @State private var hover = false

    public init(info: LimitJumpInfo, color: Color, open: (() -> Void)?) {
        self.info = info
        self.color = color
        self.open = open
    }

    public var body: some View {
        Button { if let open { open() } else { popover.toggle() } } label: {
            Text(info.headline + " ›").font(.system(size: 11)).foregroundStyle(color).underline(hover, color: color)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { on in
            hover = on
            if on { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hover { NSCursor.pop(); hover = false } }
        .popover(isPresented: $popover, arrowEdge: .bottom) { LimitDriversView(info: info) }
        .help(open == nil ? "What the week's jump was" : "What likely used it: open the usage history at this jump")
        .accessibilityLabel(info.headline)
        .accessibilityHint(open == nil ? "Shows the jump" : "Opens the usage history at this jump")
    }
}

/// A jump's likely drivers: when, how far the bar moved, the projects and models by their share of the tokens, and the
/// caveat that it is an estimate.
public struct LimitDriversView: View {
    let info: LimitJumpInfo

    public init(info: LimitJumpInfo) { self.info = info }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 13, weight: .semibold))
                Text(info.when + " · " + info.change).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if info.historyOff {
                Text("Usage history is off, so cl_audit can't say what ran.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if info.projects.isEmpty && info.models.isEmpty {
                Text("No session on this Mac in that time: claude.ai, the Claude app or another Mac.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                group("Projects", info.projects)
                group("Models", info.models)
                if let s = info.sessions { Text(s).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            Text(info.caveat).font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
    }

    @ViewBuilder private func group(_ title: String, _ rows: [LimitJumpInfo.Share]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(title.uppercased()).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(rows.indices, id: \.self) { i in
                    let r = rows[i]
                    HStack(spacing: 8) {
                        Text(r.name).font(.system(size: 11.5)).lineLimit(1).truncationMode(.tail)
                            .frame(width: 110, alignment: .leading)
                        GeometryReader { g in
                            Capsule().fill(Color.primary.opacity(0.1))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.accentColor.opacity(0.8)).frame(width: max(3, g.size.width * min(max(r.share, 0), 1)))
                                }
                        }
                        .frame(height: 5)
                        // (≈: a share of the tokens, never "used 15%")
                        Text("≈ " + Self.percent(r.share)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    // (one thing to a screen reader: the name and its share, not three loose pieces)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(r.name), about \(Self.percent(r.share)) of the tokens")
                }
            }
        }
    }

    static func percent(_ share: Double) -> String { "\(Int((min(max(share, 0), 1) * 100).rounded()))%" }
}
