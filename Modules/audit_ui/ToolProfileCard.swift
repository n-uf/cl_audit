// audit_ui · a Codex or Antigravity profile's card on the dashboard, in the grid of the Claude cards: its badge, name, program and
// folder, when it was measured, and its limits (or why there are none), with its keys at the foot. It has nothing that is Claude's
// alone. Everything it says is worked out by the app (Sources/ToolRows.swift); the card decides only how it is laid out.
import CLUI
import SwiftUI

public struct ToolCardValue: Equatable {
    public enum Kind: Equatable { case codex, antigravity, unsupported }
    /// The limits of one of the program's groups of models.
    public struct Group: Equatable, Identifiable {
        public let id: String
        /// Its section header; nil: the program has one group.
        public let title: String?
        public let limits: [Limit]
        public init(id: String, title: String?, limits: [Limit]) { self.id = id; self.title = title; self.limits = limits }
    }
    public let id: String
    public var kind: Kind
    public var name = "", provider = "", folder = ""
    public var light: NSColor?
    public var badge: IdentityBadgeSpec?
    /// "Measured 11:38"; nil: nothing read.
    public var measured: String?
    public var groups: [Group] = []
    /// What stands in the limits' place while there are none.
    public var note: String?
    /// How the last read failed.
    public var problem: String?
    /// The program may not be run until the person says so: the card asks.
    public var asksConsent = false
    /// What is left of the program's credits, "12.5 left".
    public var credits: String?
    /// The program can be opened in Terminal.
    public var terminal = false
    public var design: PanelDesign = .segments, timeGone: TimeGoneLook = .mark
    public init(id: String, kind: Kind) { self.id = id; self.kind = kind }
}

public struct ToolCardActions {
    public var settings: () -> Void = {}, terminal: () -> Void = {}, enable: () -> Void = {}, disable: () -> Void = {}
    public init() {}
}

public struct ToolProfileCard: View {
    @ObservedObject var live: LiveValue<ToolCardValue>
    let actions: ToolCardActions

    public init(live: LiveValue<ToolCardValue>, actions: ToolCardActions) { self.live = live; self.actions = actions }

    public var body: some View { ToolCardBody(v: live.value, actions: actions) }

    public static let enableTitle = "Enable reading", disableTitle = "Disable", terminalTitle = "Terminal", settingsTitle = "Settings"
    static let consentWords = "Allow cl_audit to run agy usage --json?"
}

private struct ToolCardBody: View {
    let v: ToolCardValue
    let actions: ToolCardActions
    /// The slots of its row on the dashboard (CardSlots), else nil.
    @Environment(\.cardSlots) private var rowSlots
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                head
                    // on the dashboard: as tall as the row's tallest head, so the first bar starts level (CardSlots.header)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: CardHeaderHeights.self, value: rowSlots == nil ? [:] : [v.id: g.size.height])
                    })
                    .frame(minHeight: rowSlots?.header ?? 0, alignment: .top)
                limits
                if let problem = v.problem { NumbersLine(text: problem, old: false).transition(.opacity) }
            }
            Spacer(minLength: 12)         // cards in a row share one height; the keys stay at the bottom
            keys
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 15).padding(.top, 14).padding(.bottom, 12)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
        .animation(face.animation(.standard, reduceMotion: still), value: v)
    }

    private var head: some View {
        Button(action: actions.settings) {
            HStack(alignment: .top, spacing: 10) {
                // (the size a Claude card's badge has, since the two stand side by side)
                if let badge = v.badge { IdentityBadgeView(badge).frame(minWidth: 32, minHeight: 32) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        ProfileLED(light: v.light)
                        Text(v.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(face.text)
                            .lineLimit(1).truncationMode(.tail).labelEdgeWatch(v.name)
                    }
                    if !v.folder.isEmpty {
                        Text(v.folder).font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(1).truncationMode(.middle)
                    }
                    HStack(spacing: 6) {
                        Text(v.provider).font(.system(size: 10, weight: .semibold)).foregroundStyle(face.soft).lineLimit(1)
                            .cutLineWatch(v.provider, font: .system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(face.muted.opacity(0.16), in: Capsule())
                        if let measured = v.measured {
                            Text(measured).font(.system(size: 10.5)).foregroundStyle(face.muted).lineLimit(1)
                                .cutLineWatch(measured, font: .system(size: 10.5))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Settings for \(v.name)")
    }

    @ViewBuilder private var limits: some View {
        if v.asksConsent {
            consent.transition(.opacity)
        } else if !v.groups.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(v.groups) { group($0) }
                if let credits = v.credits { creditsRow(credits) }
            }
            .transition(.opacity)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let note = v.note { said(note) }
                if let credits = v.credits { creditsRow(credits) }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder private func group(_ g: ToolCardValue.Group) -> some View {
        if let title = g.title {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(face.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cutLabelWatch(title, font: .system(size: 11.5, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                // (a section's bars are its own: no slots of the row, which a header would push apart)
                CardLimits(limits: g.limits, design: v.design, fullBox: false, look: v.timeGone).environment(\.cardSlots, nil)
            }
        } else {
            CardLimits(limits: g.limits, design: v.design, look: v.timeGone)
        }
    }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 9) {
            (Text("Allow ") + mono("cl_audit") + Text(" to run ") + mono("agy usage --json") + Text("?"))
                .font(.system(size: 12.5)).foregroundStyle(face.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cutLabelWatch(ToolProfileCard.consentWords, font: .system(size: 12.5))
            HStack(spacing: 8) {
                Button(action: actions.enable) { Text(ToolProfileCard.enableTitle).labelEdgeWatch(ToolProfileCard.enableTitle) }
                    .buttonStyle(.pill(.green, compact: true))
                Button(action: actions.disable) { Text(ToolProfileCard.disableTitle).labelEdgeWatch(ToolProfileCard.disableTitle) }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true))
            }
        }
    }

    private func mono(_ s: String) -> Text { Text(s).font(.system(size: 11.5, design: .monospaced)) }

    private func said(_ words: String) -> some View {
        Text(words).font(.system(size: 12.5)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cutLabelWatch(words, font: .system(size: 12.5))
    }

    private func creditsRow(_ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Credits").font(.system(size: 12, weight: .semibold)).foregroundStyle(face.text).lineLimit(1).labelEdgeWatch("Credits")
            Spacer(minLength: 8)
            Text(words).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(face.soft).lineLimit(1)
                .cutLineWatch(words, font: .system(size: 12, weight: .semibold, design: .rounded))
        }
        .accessibilityElement(children: .combine)
    }

    private var keys: some View {
        HStack(spacing: 7) {
            if v.terminal {
                Button(action: actions.terminal) { Text(ToolProfileCard.terminalTitle).labelEdgeWatch(ToolProfileCard.terminalTitle) }
                    .buttonStyle(.pill)
                    .help("\(v.provider) in Terminal, on this profile's folder")
            }
            Button(action: actions.settings) { Text(ToolProfileCard.settingsTitle).labelEdgeWatch(ToolProfileCard.settingsTitle) }
                .buttonStyle(.pill)
                .help("Settings for \(v.name)")
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .cardSlotMark(rowSlots.map { _ in "keys:" + v.id })
    }
}
