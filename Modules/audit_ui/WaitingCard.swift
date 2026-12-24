// audit_ui · Settings ▸ the profile ▸ WAITING ON YOU, built like the Claude window card (SCard, always open): one row per setting,
// its switch first, and while it's on the Notify when and Sound rows. Turning it on asks first (WaitingApproval);
// turning it off too. What the profile's Claude Code settings hold, and what changes in them, is the app's (Sources/WaitingViews.swift).
import AppKit
import CLUI
import SwiftUI

/// What the card shows.
public struct WaitingValue: Equatable {
    /// The helper in the profile's Claude Code settings.
    public enum Helper: Equatable {
        case fine
        /// Claude Code runs no helpers like this one here, in words: it can't be turned on.
        case blocked(String)
        /// It is on, but the helper isn't there any more.
        case missing
    }
    public var profile: String
    public var on: Bool
    /// Turning it on or off.
    public var working: Bool
    public var helper: Helper
    public var problem: String?
    /// Turning off couldn't change the settings: "Turn off anyway" offered; and what that left, said once.
    public var offFailed: Bool
    public var left: String?
    /// Notify when: its choices, the one chosen (nil: it is off, no choice), and whether that one notifies at all.
    public var notifies: [ChoiceOption]
    public var notify: String?
    public var silent: Bool
    public var sound: Bool
    /// Notifications for cl_audit are off in System Settings, in words; nil: they aren't.
    public var denied: String?
    /// The approval asked for; nil: none. `change`: what its Details show, once read.
    public var asking: WaitingApproval.Ask?
    public var change: WaitingApproval.Change?
    public var blockedWords: String
    /// What the settings are read again for when it changes.
    public var readKey: String

    public init(profile: String, on: Bool, working: Bool, helper: Helper, problem: String?, offFailed: Bool, left: String?, notifies: [ChoiceOption],
                notify: String?, silent: Bool, sound: Bool, denied: String?, asking: WaitingApproval.Ask?, change: WaitingApproval.Change?,
                blockedWords: String, readKey: String) {
        self.profile = profile; self.on = on; self.working = working; self.helper = helper; self.problem = problem; self.offFailed = offFailed
        self.left = left; self.notifies = notifies; self.notify = notify; self.silent = silent; self.sound = sound; self.denied = denied
        self.asking = asking; self.change = change; self.blockedWords = blockedWords; self.readKey = readKey
    }
}

public struct WaitingActions {
    let read: () async -> Void
    let flip: (Bool) -> Void
    /// The approval answered; or put away with no answer.
    let answer: (WaitingApproval.Ask, Bool) -> Void
    let putAway: () -> Void
    let turnOffAnyway: () -> Void
    let setNotify: (String) -> Void
    let setSound: (Bool) -> Void
    public init(read: @escaping () async -> Void, flip: @escaping (Bool) -> Void, answer: @escaping (WaitingApproval.Ask, Bool) -> Void,
                putAway: @escaping () -> Void, turnOffAnyway: @escaping () -> Void, setNotify: @escaping (String) -> Void, setSound: @escaping (Bool) -> Void) {
        self.read = read; self.flip = flip; self.answer = answer; self.putAway = putAway; self.turnOffAnyway = turnOffAnyway
        self.setNotify = setNotify; self.setSound = setSound
    }
}

public struct WaitingCard: View {
    @StateObject private var owner: LiveOwner
    let value: (LiveOwner) -> WaitingValue
    let actions: (LiveOwner) -> WaitingActions
    @Environment(\.face) private var face
    @Environment(\.settingsColumnWidth) private var columnWidth

    /// Notify when's three segments fit beside the label from this column width; narrower, under it (like the Folder rows).
    static let notifyFits: CGFloat = 400

    public init(owner: @autoclosure @escaping () -> LiveOwner, value: @escaping (LiveOwner) -> WaitingValue, actions: @escaping (LiveOwner) -> WaitingActions) {
        self._owner = StateObject(wrappedValue: owner()); self.value = value; self.actions = actions
    }

    static let coverWords = "Sessions on this Mac that have waited 6 s or more. Cloud and SSH sessions aren't shown."
    /// The switch row's (i): what it lists, where, and what isn't covered.
    static let switchInfo = "Lists this profile's Claude Code sessions that need your OK or an answer, under its usage on the card and in the menu bar menu. " + coverWords
    /// Notify when's (i), in plain words.
    static let notifyInfo = "A Mac notification when a session in this profile needs your OK or an answer. Finished too: also when one finishes its turn, pauses or stops. Off: listed only, no notification."

    public var body: some View {
        let v = value(owner), actions = actions(owner)
        card(v, actions)
            .sheet(item: Binding(get: { v.asking }, set: { if $0 == nil { actions.putAway() } })) { ask in
                WaitingApproval(ask: ask, profile: v.profile, blockedWords: v.blockedWords, change: v.change, answer: { yes in actions.answer(ask, yes) })
            }
            .task(id: v.readKey) { await actions.read() }
    }

    /// The card as Settings ▸ CLAUDE WINDOW is built (windowCard): SCard, the switch's row first, SRowLine notes under it,
    /// the rows a setting has while it's on; the rows' own narrow rule, nothing of its own.
    private func card(_ v: WaitingValue, _ actions: WaitingActions) -> some View {
        SCard(title: "Waiting on you", info: "This profile's Claude Code sessions that wait for you, listed under its usage on the card and in the menu bar menu, with a Mac notification if you want one. Turning it on adds a small helper to this profile's Claude Code settings; turning it off takes it out.") {
            SRow(label: "Waiting on you", info: Self.switchInfo, first: true) {
                HStack(spacing: 8) {
                    SSwitch(isOn: Binding(get: { v.on }, set: { actions.flip($0) }), on: "on", off: "off")
                        .disabled(v.working)
                    if v.working { ProgressView().controlSize(.small) }
                }
            }
            switch v.helper {
            case .blocked(let words): SRowLine(text: words, color: face.levelAmber)
            case .missing:
                SRowLine(text: "cl_audit's helper isn't in this profile's Claude Code settings any more. Turn this off and on to add it again.",
                         color: face.levelAmber)
            case .fine: EmptyView()
            }
            if let problem = v.problem { SRowLine(text: problem, color: face.danger) }
            if v.offFailed {
                Button("Turn off anyway", action: actions.turnOffAnyway)
                    .buttonStyle(.pill(.red, compact: true)).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
            }
            if let left = v.left { SRowLine(text: left) }
            if let notify = v.notify, !blocked(v) {
                // the shape of the menu bar card's Label and When full rows: the label and (i), the segments beside them,
                // or under them in a narrow column
                SRow(label: "Notify when", info: Self.notifyInfo, stacked: columnWidth < Self.notifyFits) {
                    SSegments(options: v.notifies.map(\.id), selection: Binding(get: { notify }, set: { actions.setNotify($0) }),
                              title: { id in v.notifies.first { $0.id == id }?.title ?? "" })
                }
                if let denied = v.denied, !v.silent { SRowLine(text: denied, color: face.levelAmber) }
                if !v.silent {
                    SRow(label: "Sound", info: "Plays the alert sound with the Mac notification.") {
                        SSwitch(isOn: Binding(get: { v.sound }, set: { actions.setSound($0) }), on: "with the alert sound", off: "silent")
                    }
                }
            }
        }
    }

    private func blocked(_ v: WaitingValue) -> Bool { if case .blocked = v.helper { return true }; return false }
}

/// The approval: two sentences, Cancel and Allow, the exact change behind a collapsed Details (read only). Turning it off
/// says so in plain words; with Claude Code's helpers switched off, why it can't be turned on, and Close.
public struct WaitingApproval: View {
    public enum Ask: String, Identifiable { case turnOn, turnOff, blocked; public var id: String { rawValue } }
    /// The change to the profile's Claude Code settings file, or why it can't be made.
    public enum Change: Equatable {
        public enum Kind: Equatable { case hunk, added, removed, plain }
        public struct Line: Equatable {
            public let text: String, kind: Kind
            public init(text: String, kind: Kind) { self.text = text; self.kind = kind }
        }
        /// The file's name line ("… (a new file)") and its lines; none: nothing changes.
        case diff(file: String, lines: [Line])
        case refused(String)
    }
    let ask: Ask
    let profile: String
    let blockedWords: String
    /// nil: not read yet.
    let change: Change?
    let answer: (Bool) -> Void
    /// Renders only: Details open.
    var detailsOpen = false
    @State private var showDetails = false
    @Environment(\.face) private var face

    public init(ask: Ask, profile: String, blockedWords: String, change: Change?, answer: @escaping (Bool) -> Void, detailsOpen: Bool = false) {
        self.ask = ask; self.profile = profile; self.blockedWords = blockedWords; self.change = change; self.answer = answer; self.detailsOpen = detailsOpen
    }

    var title: String {
        switch ask {
        case .turnOn: return "Turn on Waiting on you for Claude \(profile)?"
        case .turnOff: return "Turn off Waiting on you for Claude \(profile)?"
        case .blocked: return "Claude Code has helpers switched off here"
        }
    }
    var words: String {
        switch ask {
        case .turnOn:
            return "cl_audit adds a small helper to Claude Code for this profile so it can tell when a session waits for you. Your own settings stay as they are; turning this off removes it."
        case .turnOff:
            return "cl_audit takes its helper out of Claude Code for this profile. Your own settings stay as they are."
        case .blocked:
            return "\(blockedWords) cl_audit leaves that setting as it is."
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(words).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ask != .blocked {
                // a click anywhere on the line opens it, not only on its chevron
                FoldLine(title: "Details", open: Binding(get: { showDetails || detailsOpen }, set: { showDetails = $0 }))
                if showDetails || detailsOpen {
                    // lines kept whole, like git diff in a terminal: a long one scrolls sideways
                    ScrollView([.vertical, .horizontal]) {
                        detailsBody.padding(8)
                    }
                    .frame(maxHeight: 190)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                }
            }
            HStack {
                Spacer()
                if ask == .blocked {
                    Button("Close") { answer(false) }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { answer(false) }.keyboardShortcut(.cancelAction)
                    Button(ask == .turnOn ? "Allow" : "Turn off") { answer(true) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: Self.width)
    }

    static let width: CGFloat = 420
    /// Details' text width inside its box (the sheet less its padding and the box's): words wrap to it, and each diff
    /// line's tint runs at least this wide, further with a longer line.
    static let detailsWidth: CGFloat = width - 40 - 16

    /// Like `git diff`: the file's path, "@@" lines, added lines on a green tint and removed ones on a red tint (the face's
    /// level colours), the rest plain; or why the change can't be made; or, while it's read, a short wait.
    @ViewBuilder private var detailsBody: some View {
        let mono = Font.system(size: 10.5, design: .monospaced)
        switch change {
        case nil:
            Text("Reading this profile's Claude Code settings…").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: Self.detailsWidth, alignment: .leading)
        case .refused(let why)?:
            Text(why).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.detailsWidth, alignment: .leading)
        case .diff(let file, let lines)?:
            VStack(alignment: .leading, spacing: 0) {
                Text(file).font(mono.weight(.semibold)).fixedSize().padding(.bottom, 4)
                if lines.isEmpty {
                    Text(ask == .turnOn ? "No change: it is there already." : "Nothing to change.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l.text).font(mono)
                        .foregroundStyle(l.kind == .hunk ? Color.secondary : Color.primary)
                        .fixedSize()                                    // never wrapped under the +/- column
                        .padding(.horizontal, 3)
                        .frame(minWidth: Self.detailsWidth, maxWidth: .infinity, alignment: .leading)
                        .background(l.kind == .added ? face.levelGreen.opacity(0.22) : l.kind == .removed ? face.levelRed.opacity(0.22) : .clear)
                }
            }
            .fixedSize(horizontal: true, vertical: false)                // as wide as the longest line, every tint that wide
            .textSelection(.enabled)
        }
    }
}

/// A fold's line: its chevron (turned a quarter when open) and title, the whole line one plain button that opens and
/// closes it, not only its chevron.
struct FoldLine: View {
    let title: String
    @Binding var open: Bool

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(title).font(.system(size: 12))
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(open ? [.isSelected] : [])
    }
}
