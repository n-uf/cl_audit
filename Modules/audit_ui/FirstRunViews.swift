// audit_ui · "Set up cl_audit", the page a fresh install opens on, and how to get Claude Code, wherever a sign-in needs it.
//
//   1  Claude Code   found (with its version and where), or how to install it, checked again by itself
//   2  Account       ~/.claude when it is signed in (one click: Use), or Sign in… (Claude Code's own browser sign-in
//                    in Terminal, in ~/.claude); the address is optional
//   3  Name          prefilled from the account, a colour, Done
//
// The app says what is found and what was picked, and does what the keys ask (Sources/FirstRun.swift).
import AddressPrivacy
import AppKit
import CLUI
import SwiftUI

// MARK: - Claude Code

/// Whether Claude Code is on this Mac.
public enum ClaudeHere: Equatable {
    /// The first full look isn't done: nothing is known.
    case looking
    /// "Claude Code 2.1.0 · ~/.local/bin/claude"; `path`: where it is, for the help; `fromApp`: the Claude app's own copy.
    case found(line: String, path: String, fromApp: Bool)
    /// Not here; the command that installs it.
    case missing(command: String)
}

public struct ClaudeInstallActions {
    let copyCommand: () -> Void
    let openPage: () -> Void
    /// Looks again now; `done` when it has.
    let checkAgain: (_ done: @escaping () -> Void) -> Void
    public init(copyCommand: @escaping () -> Void, openPage: @escaping () -> Void, checkAgain: @escaping (_ done: @escaping () -> Void) -> Void) {
        self.copyCommand = copyCommand; self.openPage = openPage; self.checkAgain = checkAgain
    }
}

/// "Claude Code isn't installed on this Mac · Install…", wherever a sign-in key needs it.
public struct ClaudeMissingLine: View {
    /// The words while it is known to be missing; nil: it is here, or not looked for yet.
    @ObservedObject var live: LiveValue<String?>
    let install: () -> Void
    /// While this note shows, cl_audit looks again every few seconds (backing off); when it goes, it stops.
    let shown: () -> Void
    let gone: () -> Void
    @Environment(\.face) private var face

    public init(live: LiveValue<String?>, install: @escaping () -> Void, shown: @escaping () -> Void, gone: @escaping () -> Void) {
        self.live = live; self.install = install; self.shown = shown; self.gone = gone
    }

    public var body: some View {
        if let words = live.value {
            let warning = HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(face.caution)
                Text(words + " ·").font(.system(size: 11)).foregroundStyle(face.caution).lineLimit(1).fixedSize()
            }
            let install = Button("Install", action: install)
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            // one line when it fits, else the key under the words (never cut off)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { warning; install }
                VStack(alignment: .leading, spacing: 4) { warning; install }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .onAppear(perform: shown)
            .onDisappear(perform: gone)
        }
    }
}

/// How to get Claude Code, or that it's here: step 1 of the first-run page and the install sheet's content.
public struct ClaudeInstallCard: View {
    @ObservedObject var live: LiveValue<ClaudeHere>
    let actions: ClaudeInstallActions
    var title = "Claude Code"
    @State private var copied = false
    @State private var checking = false
    @Environment(\.face) private var face

    public init(live: LiveValue<ClaudeHere>, actions: ClaudeInstallActions, title: String = "Claude Code") {
        self.live = live; self.actions = actions; self.title = title
    }

    public var body: some View {
        SCard(title: title, info: "cl_audit signs in through Claude Code's own sign-in and reads its usage the way Claude Code does. It looks in the usual places, in the login shell and in the Claude app's own copy, and looks again by itself every few seconds while this is showing.") {
            switch live.value {
            case .found(let line, let path, let fromApp): found(line, path: path, fromApp: fromApp)
            case .looking: looking
            case .missing(let command): missing(command)
            }
        }
    }

    /// Before the first full look is done nothing is known: never "isn't installed" yet.
    private var looking: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Looking for Claude Code…").font(.system(size: 12.5)).foregroundStyle(face.muted)
        }
        .padding(.vertical, 4)
    }

    private func found(_ line: String, path: String, fromApp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(FaceTheme.ledOn).font(.system(size: 14))
                // the Claude app's copy lives in a long path: said as "from the Claude app", the path is in the tooltip
                Text(line)
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(face.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(path)
            }
            if fromApp {
                SRowLine(text: "The Claude app keeps its own copy, and it works for signing in. If you install Claude Code itself later, cl_audit uses that one.")
            }
        }
        .padding(.vertical, 4)
    }

    private func command(_ words: String) -> some View {
        Text(words).font(.system(size: 11, design: .monospaced)).foregroundStyle(face.text)
            .textSelection(.enabled)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(WellShape(well: face.track, radius: 5))
    }

    private var copyKey: some View {
        Button(copied ? "Copied" : "Copy") {
            actions.copyCommand()
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
        }
        .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize()
    }

    private func missing(_ words: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(face.caution).font(.system(size: 13))
                Text("Claude Code isn't on this Mac").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
            }
            Text("Open Terminal, paste this and press Return (it takes a minute). cl_audit notices by itself when it's done.")
                .font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            // the command on one line beside Copy; in a narrow card it wraps whole under no key (never cut off), Copy under it
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { command(words).lineLimit(1).fixedSize(horizontal: true, vertical: false); copyKey }
                VStack(alignment: .leading, spacing: 8) { command(words).fixedSize(horizontal: false, vertical: true); copyKey }
            }
            HStack(spacing: 8) {
                Button("Install page", action: actions.openPage)
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                Button {
                    checking = true
                    actions.checkAgain { checking = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .semibold))
                        Text(checking ? "Checking…" : "Check again")
                    }
                }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(checking)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The install help as a sheet, for a sign-in key somewhere else in Settings.
public struct ClaudeInstallSheet: View {
    @ObservedObject var live: LiveValue<ClaudeHere>
    let actions: ClaudeInstallActions
    let sheetFace: Face
    let close: () -> Void

    public init(live: LiveValue<ClaudeHere>, actions: ClaudeInstallActions, face: Face, close: @escaping () -> Void) {
        self.live = live; self.actions = actions; self.sheetFace = face; self.close = close
    }

    private var here: Bool { if case .found = live.value { return true }; return false }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClaudeInstallCard(live: live, actions: actions, title: "Install Claude Code")
            HStack {
                Spacer()
                Button(here ? "Done" : "Close", action: close)
                    .buttonStyle(.primaryKey(compact: true))
            }
        }
        .padding(16).frame(width: 440)
        .background(ChassisBackground())
        .face(sheetFace)
    }
}

// MARK: - The page

/// What the page shows of the first profile as it is set up.
public struct FirstRunValue: Equatable {
    /// A Claude Code folder that is signed in, offered in step 2; `detail`: "Max · Personal", may be empty.
    public struct Found: Equatable, Identifiable {
        public let path: String, email: String, detail: String
        public var id: String { path }
        public init(path: String, email: String, detail: String) { self.path = path; self.email = email; self.detail = detail }
    }
    /// A colour to pick.
    public struct Colour: Equatable, Identifiable {
        public let id: String, title: String, color: NSColor
        public init(id: String, title: String, color: NSColor) { self.id = id; self.title = title; self.color = color }
    }
    public enum Step: Int { case claudeCode = 1, account, name }

    public var step: Step
    /// Claude Code is here: step 2 can start.
    public var ready: Bool
    /// The account picked, and its folder; nil: none yet.
    public var chosen: Found?
    /// A sign-in is waited for; `asked`: one was started before.
    public var waiting: Bool
    public var asked: Bool
    public var found: [Found]
    /// The address typed, and as a sentence says it ("hidden address" while addresses are hidden).
    public var email: String
    public var emailWords: String
    public var problem: String?
    public var name: String
    public var colours: [Colour]
    public var colour: String
    /// The one line on step 2 when ~/.claude is signed in already, and the one under Sign in….
    public var usesDefaultLine: String
    public var signsIntoDefaultLine: String

    public init(step: Step, ready: Bool, chosen: Found?, waiting: Bool, asked: Bool, found: [Found], email: String, emailWords: String, problem: String?,
                name: String, colours: [Colour], colour: String, usesDefaultLine: String, signsIntoDefaultLine: String) {
        self.step = step; self.ready = ready; self.chosen = chosen; self.waiting = waiting; self.asked = asked; self.found = found
        self.email = email; self.emailWords = emailWords; self.problem = problem; self.name = name; self.colours = colours; self.colour = colour
        self.usesDefaultLine = usesDefaultLine; self.signsIntoDefaultLine = signsIntoDefaultLine
    }
}

public struct FirstRunActions {
    let pick: (_ folder: String) -> Void
    let changeAccount: () -> Void
    let setEmail: (String) -> Void
    let signIn: () -> Void
    let showTerminal: () -> Void
    let cancelSignIn: () -> Void
    let setName: (String) -> Void
    let setColour: (String) -> Void
    /// Done; why it can't, or nil.
    let finish: () -> String?

    public init(pick: @escaping (_ folder: String) -> Void, changeAccount: @escaping () -> Void, setEmail: @escaping (String) -> Void,
                signIn: @escaping () -> Void, showTerminal: @escaping () -> Void, cancelSignIn: @escaping () -> Void,
                setName: @escaping (String) -> Void, setColour: @escaping (String) -> Void, finish: @escaping () -> String?) {
        self.pick = pick; self.changeAccount = changeAccount; self.setEmail = setEmail; self.signIn = signIn; self.showTerminal = showTerminal
        self.cancelSignIn = cancelSignIn; self.setName = setName; self.setColour = setColour; self.finish = finish
    }
}

public struct FirstRunPage: View {
    @ObservedObject var live: LiveValue<FirstRunValue>
    let actions: FirstRunActions
    let claude: LiveValue<ClaudeHere>
    let install: ClaudeInstallActions
    var width: CGFloat = 708
    @Environment(\.face) private var face
    @ObservedObject private var privacy: AddressPrivacy
    @State private var finishing: String?

    public init(live: LiveValue<FirstRunValue>, actions: FirstRunActions, claude: LiveValue<ClaudeHere>, install: ClaudeInstallActions,
                width: CGFloat = 708, privacy: AddressPrivacy) {
        self.live = live; self.actions = actions; self.claude = claude; self.install = install; self.width = width
        self._privacy = ObservedObject(wrappedValue: privacy)
    }

    private var cardWidth: CGFloat { min(520, max(300, width - 32)) }

    public var body: some View {
        let v = live.value
        VStack(alignment: .leading, spacing: 10) {
            Text("Set up cl_audit").font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
            Text("cl_audit shows how much of its limits each Claude account has used. Three steps, about a minute.")
                .font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            DisplayWindow(text: "Step \(v.step.rawValue) of 3", dim: topDim(v), tone: v.step == .claudeCode ? .amber : .normal, height: 24, size: 10)
            ClaudeInstallCard(live: claude, actions: install, title: "1 · Claude Code")
            accountCard(v)
            nameCard(v)
        }
        .frame(width: cardWidth, alignment: .topLeading)
        .environment(\.settingsColumnWidth, cardWidth)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func topDim(_ v: FirstRunValue) -> String {
        switch v.step {
        case .claudeCode: return "· Claude Code"
        case .account: return v.waiting ? "· signing in…" : "· the account"
        case .name: return "· name it"
        }
    }

    // MARK: 2

    private func accountCard(_ v: FirstRunValue) -> some View {
        SCard(title: "2 · Account", info: "The claude.ai account the first profile watches. The first profile is the default one: Claude Code's default folder ~/.claude with the usual Claude app (the one from the Dock or Applications). A signed-in ~/.claude is listed (its address only, never the sign-in). Otherwise Sign in… opens Claude Code's own sign-in in Terminal, in ~/.claude; the browser's claude.ai account decides which account it is. More accounts come later by themselves (the accounts found on this Mac are listed on the profile), and more profiles with New profile, each with its own folder and its own window.") {
            VStack(alignment: .leading, spacing: 8) {
                if !v.ready {
                    Text("Needs Claude Code first (step 1).").font(.system(size: 11.5)).foregroundStyle(face.muted)
                } else if let c = v.chosen {
                    chosen(c)
                } else if v.waiting {
                    waiting(v)
                } else {
                    if v.found.isEmpty {
                        Text("Claude Code isn't signed in to ~/.claude yet.").font(.system(size: 11.5)).foregroundStyle(face.muted)
                        signInRow(v)
                    } else {
                        Text("Found on this Mac").font(.system(size: 11, weight: .semibold)).foregroundStyle(face.muted)
                        ForEach(v.found) { f in foundRow(f) }
                        SRowLine(text: v.usesDefaultLine)
                    }
                }
                if let p = v.problem { Text(p).font(.system(size: 11)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, 4)
            .opacity(v.ready ? 1 : 0.55)
        }
    }

    private func foundRow(_ f: FirstRunValue.Found) -> some View {
        Button { actions.pick(f.path) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    AccountValue(text: f.email, privacy: privacy).font(.system(size: 12.5, weight: .medium)).foregroundStyle(face.text)
                    Text(([f.detail].filter { !$0.isEmpty } + ["in \(f.path)"]).joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(face.muted)
                }
                Spacer(minLength: 6)
                Text("Use").font(.system(size: 11, weight: .semibold)).foregroundStyle(face.soft)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(face.text.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chosen(_ c: FirstRunValue.Found) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(FaceTheme.ledOn).font(.system(size: 14))
            VStack(alignment: .leading, spacing: 1) {
                AccountValue(text: c.email, privacy: privacy).font(.system(size: 12.5, weight: .medium)).foregroundStyle(face.text)
                    .lineLimit(1).truncationMode(.middle)
                Text("in \(c.path)").font(.system(size: 10.5)).foregroundStyle(face.muted)
            }
            Spacer(minLength: 6)
            Button("Change", action: actions.changeAccount).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
        }
    }

    private func signInRow(_ v: FirstRunValue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(v.asked ? "Sign in again" : "Sign in to a Claude account").font(.system(size: 11, weight: .semibold)).foregroundStyle(face.muted)
            HStack(spacing: 6) {
                AddressWellField(placeholder: "Address (optional)", text: Binding(get: { live.value.email }, set: { actions.setEmail($0) }),
                                 onSubmit: actions.signIn, privacy: privacy)
                Button("Sign in", action: actions.signIn)
                    .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize()
            }
            SRowLine(text: v.signsIntoDefaultLine)
            SRowLine(text: "Terminal opens with Claude Code's sign-in; approve in the browser. The address only fills it in: the browser's claude.ai account decides.")
        }
    }

    private func waiting(_ v: FirstRunValue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let state = HStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    LED(color: FaceTheme.ledAmber, lit: Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 2 == 0)
                }
                Text("signing in…").font(.system(size: 12)).foregroundStyle(face.caution).lineLimit(1).fixedSize()
            }
            let keys = HStack(spacing: 6) {
                Button("Show Terminal", action: actions.showTerminal)
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                Button("Cancel", action: actions.cancelSignIn).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            }
            // one line when it fits; in a narrow card the keys go on a line of their own
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { state; Spacer(minLength: 6); keys }
                VStack(alignment: .leading, spacing: 6) { state; keys }
            }
            SRowLine(text: "Finish in the browser\(v.email.isEmpty ? "" : " as \(v.emailWords)"); cl_audit goes on by itself once the account shows up.")
        }
    }

    // MARK: 3

    private func nameCard(_ v: FirstRunValue) -> some View {
        let ready = v.step == .name
        return SCard(title: "3 · Name and colour", info: "What cl_audit calls this profile, and its colour in the dashboard and panels. Both can be changed later in Settings.") {
            VStack(spacing: 0) {
                SRow(label: "Name", first: true, stacked: cardWidth < 400) {
                    SField(placeholder: "e.g. work", text: Binding(get: { live.value.name }, set: { actions.setName($0); finishing = nil }), width: nil)
                        .disabled(!ready)
                }
                SRow(label: "Colour", stacked: cardWidth < 400) {
                    SwatchRow(swatches: v.colours.map { .init(id: $0.id, title: $0.title, color: Color(nsColor: $0.color)) }, selected: v.colour, size: 16) { c in
                        if let c { actions.setColour(c) }
                    }
                    .allowsHitTesting(ready)
                    .padding(.vertical, 6)
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
                }
                HStack(spacing: 8) {
                    if let f = finishing { Text(f).font(.system(size: 11)).foregroundStyle(face.danger).lineLimit(2) }
                    Spacer(minLength: 6)
                    Button("Done") { finishing = actions.finish() }
                        .buttonStyle(.primaryKey(compact: true)).disabled(!ready || v.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.top, 8)
            }
            .opacity(ready ? 1 : 0.55)
        }
    }
}
