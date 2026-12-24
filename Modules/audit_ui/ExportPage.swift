// audit_ui · Settings ▸ a profile ▸ Sessions ▸ Export…: a profile's sessions as one file, for another Mac or for keeping. A sibling of the
// Restore page, with the same line at the top and the same keys (FlowParts.swift). Counting and making the file are the app's
// (Sources/ExportRunner.swift, ExportPage.swift, ExportWords.swift).
//
//   Preview      nothing written yet: What (from, Claude Code, Claude window), Keys found (and what to do with them, and the
//                password), Preview (per project folder), the file's name, Cancel and "Export 305 sessions · ≈ 5.5 GB"
//   Exporting    what it is doing and how far; Stop
//   Exported     the file's name and size, Show in Finder, Back to Main's settings
//
// The Save panel asks where; the password is typed into a secure field here, handed to hdiutil on its stdin and cleared
// the moment the export starts. It is never stored or shown again.
import CLUI
import SwiftUI

/// The Export page: what it shows of what would go into the file, and of making it.
public struct ExportValue {
    public enum Phase: Equatable { case preview, working(String, Double), done(sessions: Int, size: String, leftForKeys: Int), failed(String) }

    /// A move's code checklist: the projects in a line, and a warning for each one with work only on this Mac.
    public struct Code: Equatable {
        public var summary = "", warnings: [String] = []
        /// Read without git: only the folders are listed.
        public var foldersOnly = false
        public init() {}
    }
    /// A row's words, and what they leave out or a note that is only information.
    public struct Words: Equatable {
        public var value = "", caution: String?, info: String?
        public init(_ value: String, caution: String? = nil, info: String? = nil) { self.value = value; self.caution = caution; self.info = info }
    }
    /// A project folder: its name, how many sessions and how much; `cut`: some are left out.
    public struct Project: Equatable {
        public let title: String, words: String, cut: Bool
        public init(title: String, words: String, cut: Bool) { self.title = title; self.words = words; self.cut = cut }
    }

    public var phase: Phase = .preview
    /// Nothing is counted yet; how much was looked at so far.
    public var counting = true
    public var lookedAt = ""
    public var name = "", folder = ""
    public var from = "", backups: [ChoiceOption] = []
    public var allProfiles = false, severalProfiles = false
    public var isMove = false
    public var moveWords = "", signInsLine = ""
    /// "From to All profiles and …": the rows the Move preset set otherwise than they were; nil: none.
    public var presetChanged: String?
    public var code: Code?
    public var codeReading = false
    public var sessions = "", markers: String?
    public var window = "", windowNotes: [String] = [], windowOpen = false
    public var mcp = Words("")
    /// The Code-tab files left out, in a line.
    public var leftOut: String?
    public var setup = "", setupNotes: [String] = [], offersSetup = false, includesSetup = true
    public var profiles = Words(""), includesProfiles = false
    public var found = "", foundCount = 0
    /// Keys in a move's side files, in a line.
    public var sideFound: String?, sideCount = 0
    public var keepsKeys = false
    /// The encrypted image (chosen, or needed: `imageNeeded`); else a zip.
    public var usesImage = false, imageNeeded = false
    public var password = "", again = ""
    public var passwordProblem: String?
    public var projects: [Project] = []
    public var fileName = ""
    public var key = "", canExport = false
    /// What the file, once made, left out.
    public var doneLeftOut: String?
    public var note: String?
    public init() {}
}

public struct ExportActions {
    public enum From: Equatable { case now, backup(String), all }
    public var refresh: () -> Void = {}, leave: () -> Void = {}
    public var setFrom: (From) -> Void = { _ in }
    /// Everything a move needs, in one click; not a move after all.
    public var movePreset: () -> Void = {}, notMove: () -> Void = {}
    public var setSetup: (Bool) -> Void = { _ in }, setProfiles: (Bool) -> Void = { _ in }, keepKeys: (Bool) -> Void = { _ in }, setImage: (Bool) -> Void = { _ in }
    public var setPassword: (String) -> Void = { _ in }, setAgain: (String) -> Void = { _ in }
    public var start: () -> Void = {}, stop: () -> Void = {}, tryAgain: () -> Void = {}, reveal: () -> Void = {}
    /// To the profile's settings.
    public var back: () -> Void = {}
    public init() {}
}

public struct ExportPage: View {
    @ObservedObject var live: LiveValue<ExportValue>
    let id: String
    let actions: ExportActions
    /// A move's side files.
    let side: () -> SideExportRow
    let consent: ConsentApp
    let width: CGFloat

    /// `id`: the profile's.
    public init(live: LiveValue<ExportValue>, id: String, actions: ExportActions, side: @escaping () -> SideExportRow, consent: ConsentApp, width: CGFloat) {
        self.live = live; self.id = id; self.actions = actions; self.side = side; self.consent = consent; self.width = width
    }

    public var body: some View {
        ExportPageBody(v: live.value, actions: actions, side: side, consentApp: consent, width: width)
            .task(id: id) { actions.refresh() }
            .onDisappear { actions.leave() }
    }
}

private struct ExportPageBody: View {
    let v: ExportValue
    let actions: ExportActions
    let side: () -> SideExportRow
    let consentApp: ConsentApp
    let width: CGFloat
    @State private var showProjects = false
    @Environment(\.face) private var face
    /// An export (or Move to another Mac) waiting for consent (Experimental.swift): it starts only from the sheet's Continue.
    @State private var consent: ConsentRequest?

    private var name: String { v.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExperimentalPanel(flow: "Export and Move to another Mac", plural: true)
            Text(v.isMove ? "Move to another Mac" : v.allProfiles ? "Export all profiles' sessions" : "Export \(name)'s sessions").font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
            FlowTop(words: topLine, width: width, stacks: false) { topKeys }
            SettingsColumns(width: width, groups: [[AnyView(whatCard), AnyView(keysCard)], [AnyView(previewCard), AnyView(fileCard)]])
        }
        .experimentalConsent($consent, app: consentApp)
    }

    // MARK: the line at the top

    private var topLine: DisplayWords {
        switch v.phase {
        case .preview:
            if v.counting { return DisplayWords(text: "Counting", dim: "· nothing written yet · \(v.lookedAt) looked at", tone: .normal) }
            return DisplayWords(text: "Preview", dim: "· nothing written yet", tone: .normal)
        case .working(let what, let f): return DisplayWords(text: "Exporting ●", dim: "· \(what) · \(Int(f * 100)) %", tone: .mint)
        case .done(let sessions, let size, let left):
            return DisplayWords(text: "Exported", dim: "· \(sessions) sessions · \(size)" + (left > 0 ? " · \(left) left out for keys" : ""), tone: .ok)
        case .failed: return DisplayWords(text: "Stopped", dim: "· nothing left behind", tone: .warn)
        }
    }

    @ViewBuilder private var topKeys: some View {
        switch v.phase {
        case .working: Button("Stop") { actions.stop() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .done:
            Button("Show in Finder") { actions.reveal() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            Button("‹ Back") { actions.back() }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).help("Back to \(name)'s settings")
        case .preview where !v.isMove:
            Button("Move to another Mac") { actions.movePreset() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
        default: EmptyView()
        }
    }

    // MARK: What

    /// A move's Code row: the projects, and a warning for each one with work only on this Mac.
    @ViewBuilder private var codeRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let c = v.code {
                FlowValue(c.summary)
                ForEach(Array(c.warnings.prefix(12).enumerated()), id: \.offset) { _, s in
                    Text(s).font(.system(size: 11)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                if c.warnings.count > 12 { Text("…and \(c.warnings.count - 12) more.").font(.system(size: 10.5)).foregroundStyle(face.muted) }
                if c.foldersOnly {
                    Text("Only the folders are listed: no remote, branch or counts. Check each one yourself before you move.").font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                FlowValue(v.codeReading ? "reading…" : "–")
            }
        }
    }

    private var whatCard: some View {
        SCard(title: "What", info: "An export holds the same things as a backup (the Claude window's Code-tab entries and scheduled tasks, its sidebar records, Claude Code's transcripts and its setup: CLAUDE.md, skills, agents …, and, in an encrypted disk image, the window's MCP settings), from a copy made now or from a backup you choose. Never a sign-in, settings.local.json, a switch's receipt, an address or an account id: accounts appear only as a fingerprint of their id.") {
            SRow(label: "From", first: true) {
                FlowMenu(text: v.from) {
                    Button("\(name) as it is now") { actions.setFrom(.now) }
                    if !v.backups.isEmpty {
                        Divider()
                        ForEach(v.backups) { b in Button(b.title) { actions.setFrom(.backup(b.id)) } }
                    }
                    if v.severalProfiles { Divider(); Button("All profiles") { actions.setFrom(.all) } }
                }
                .disabled(v.phase != .preview)
            }
            SRow(label: "Move", info: "Move to another Mac: everything a new Mac needs in one encrypted disk image: every profile's sessions, Claude Code's setup, the window's MCP settings and scheduled tasks, and cl_audit's own profiles and settings. A move keeps the real account ids and addresses (no fingerprints), because the Claude window files its Code-tab list and scheduled tasks by account: the new Mac puts them back where the window looks once you sign in there. That is why a move is only ever the encrypted image. Sign-ins never travel: you sign in to each account on the new Mac.", stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    FlowValue(v.moveWords)
                    if v.isMove {
                        Text(v.signInsLine).font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        if let changed = v.presetChanged { FlowNote("The Move preset set \(changed). Your Keys found choice is unchanged.") }
                    }
                    FlowMenu(text: v.isMove ? "Move to another Mac" : "Not a move") {
                        Button("Move to another Mac") { actions.movePreset() }
                        Button("Not a move") { actions.notMove() }
                    }
                    .disabled(v.phase != .preview)
                }
            }
            if v.isMove {
                SRow(label: "Code", info: "A move carries the sessions, not the code they ran in. For each project folder of the sessions, cl_audit reads with read-only git (never a fetch, nothing written): where it can be cloned from (any user name, password or token taken out of the address), the branch, the last commit, and how many commits aren't pushed and files aren't committed. That list goes into the encrypted disk image only, and the new Mac's Import page shows it with the commands to copy. Push and commit first: a clone won't have what is only on this Mac.", stacked: true) {
                    codeRow
                }
                side()
            }
            SRow(label: "Claude Code", stacked: true) {
                VStack(alignment: .leading, spacing: 4) {
                    FlowValue(v.sessions)
                    if let m = v.markers {
                        Text(m).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            SRow(label: "Claude window", stacked: true) {
                VStack(alignment: .leading, spacing: 4) {
                    FlowValue(v.window)
                    if v.windowOpen {
                        Text("\(name)'s window is open: close it first, or the Code-tab list and sidebar records are left out.").font(.system(size: 10.5)).foregroundStyle(face.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(v.windowNotes.enumerated()), id: \.offset) { _, s in FlowNote(s) }
                }
            }
            SRow(label: "MCP settings", info: "The MCP servers in the Claude window's claude_desktop_config.json (what each runs, with their env values, headers and arguments), and nothing else of that file: the window's other settings, its permission and consent settings and this Mac's paths among them, never go. The servers can hold tokens no scan recognises, so only the encrypted disk image carries them; a zip leaves them out. Importing leaves them out unless you add them, and adds them only where the profile has no claude_desktop_config.json yet.", stacked: true) {
                VStack(alignment: .leading, spacing: 4) {
                    FlowValue(v.mcp.value)
                    if let note = v.mcp.caution { FlowNote(note, color: face.caution) }
                    if let info = v.mcp.info { FlowNote(info) }
                }
            }
            if let line = v.leftOut {
                SRowLine(text: line, color: face.caution)
            }
            SRow(label: "Claude Code setup", info: "Claude Code's own setup, from \(v.folder): CLAUDE.md and the .md files it includes (its @ lines), skills, agents, commands, output styles, keybindings, settings.json (with the scripts its hooks and status line point to) and the plugin list, so a move to another Mac brings them. Never the plugins themselves, settings.local.json or a sign-in. A link is never followed: a skill that is one, or holds one, is left out and listed. settings.json, its scripts and the plugin marketplaces can hold tokens no scan recognises, so only the encrypted disk image carries them; a zip leaves them out. Importing leaves them out unless you add them.", stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    FlowValue(v.setup)
                    if v.offersSetup { include(v.includesSetup, set: actions.setSetup) }
                    ForEach(Array(v.setupNotes.enumerated()), id: \.offset) { _, s in FlowNote(s, color: face.caution) }
                }
            }
            SRow(label: "cl_audit's profiles", info: "cl_audit's own record of each profile exported: its name, label and look, how it behaves, its place in the order (which the Dock group follows), its Claude Code and window folders, and its accounts with the one in use; and cl_audit's General and backup settings. They name your accounts and their addresses, so only the encrypted disk image carries them. An import makes the profiles that aren't on that Mac and never changes one that is; each made profile needs its sign-ins there, and its Dock icon is a step after the import.", stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    FlowValue(v.profiles.value)
                    include(v.includesProfiles, set: actions.setProfiles)
                    if let note = v.profiles.caution { FlowNote(note, color: face.caution) }
                }
            }
            SRow(label: "Cowork", stacked: true) { FlowValue("left out") }
        }
    }

    /// Goes in, or is left out.
    private func include(_ on: Bool, set: @escaping (Bool) -> Void) -> some View {
        FlowMenu(text: on ? "Include them" : "Leave them out") {
            Button("Include them") { set(true) }
            Button("Leave them out") { set(false) }
        }
        .disabled(v.phase != .preview)
    }

    // MARK: Keys found

    private var keysCard: some View {
        let found = v.foundCount, side = v.sideCount
        return SCard(title: "Keys found", info: "The transcripts are searched for GitHub tokens, AWS access keys, private keys, and Anthropic, OpenAI, Slack, Google, Stripe and npm keys. A session whose files hold one is left out, or, if you say so, kept in an encrypted disk image that needs a password. The keys themselves are never shown or written anywhere. For a move, prompt history, pasted text, plans, task lists, trust and Rewind's copies are searched too.") {
            SRow(label: "Found", first: true, stacked: true) { FlowValue(v.found, color: found > 0 ? face.caution : nil) }
            // a move's side files (prompt history, pasted text, plans, task lists, trust, Rewind): their hits, under the same choice
            if let words = v.sideFound {
                SRow(label: "In side files", stacked: true) { FlowValue(words, color: face.caution) }
            }
            if found > 0 || side > 0 {
                SRow(label: found + side == 1 ? "That 1" : "Those \(found + side)") {
                    FlowMenu(text: v.keepsKeys ? "Keep them" : "Leave them out") {
                        Button("Leave them out") { actions.keepKeys(false) }
                        Button("Keep them: needs a password") { actions.keepKeys(true) }
                    }
                    .disabled(v.phase != .preview)
                }
            }
            SRow(label: "Password", info: "None: a zip, which Finder opens. An encrypted disk image (AES-256) needs the password to open at all. The password is typed here, handed to macOS's hdiutil on its standard input, and never stored, shown again or logged: lose it and the file can't be opened.", stacked: v.usesImage) {
                VStack(alignment: .leading, spacing: 6) {
                    FlowMenu(text: v.usesImage ? "An encrypted disk image" : "None: a zip") {
                        Button("None: a zip") { actions.setImage(false) }.disabled(v.imageNeeded || v.isMove)
                        Button("An encrypted disk image") { actions.setImage(true) }
                    }
                    .disabled(v.phase != .preview || v.imageNeeded || v.isMove)
                    if v.usesImage {
                        WellSecure(placeholder: "Password", text: Binding(get: { v.password }, set: { actions.setPassword($0) }))
                        WellSecure(placeholder: "Again", text: Binding(get: { v.again }, set: { actions.setAgain($0) }))
                        if let why = v.passwordProblem, !(v.password.isEmpty && v.again.isEmpty) {
                            Text(why).font(.system(size: 10.5)).foregroundStyle(face.danger)
                        } else {
                            Text("Not stored anywhere. Lose it and the file can't be opened.").font(.system(size: 10.5)).foregroundStyle(face.muted)
                        }
                    }
                }
            }
            if v.imageNeeded { SRowLine(text: "Keeping keys needs the encrypted disk image.") }
            if v.isMove { SRowLine(text: "A move is always the encrypted disk image, because it holds your accounts' real identifiers and addresses.") }
        }
    }

    // MARK: Preview

    private var previewCard: some View {
        SCard(title: "Preview", info: "Per project folder (read from the folder each transcript ran in): how many sessions, how much, and what is left out or cut. A transcript a running Claude Code session holds is copied up to its last full line.") {
            if !v.counting {
                let lines = v.projects
                ForEach(Array(lines.prefix(showProjects ? 200 : 8).enumerated()), id: \.offset) { i, l in
                    SRow(label: l.title, first: i == 0, stacked: true) { FlowValue(l.words, color: l.cut ? face.caution : nil) }
                }
                if lines.count > 8 {
                    Button(showProjects ? "Show fewer" : "…and \(lines.count - 8) more folders") { showProjects.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(face.muted).padding(.vertical, 4)
                }
                if lines.isEmpty { SRow(label: "Claude Code", first: true, stacked: true) { FlowValue("No sessions in it.") } }
            } else {
                SRow(label: "Folders", first: true, stacked: true) { FlowValue("counting…") }
            }
        }
    }

    // MARK: the file

    @ViewBuilder private var exportKey: some View {
        switch v.phase {
        case .working: Text("exporting…").font(.system(size: 12)).foregroundStyle(face.caution)
        case .done: EmptyView()
        case .failed: Button("Try again") { actions.tryAgain() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
        case .preview: Button(v.key) { consent = ConsentRequest(flow: "Export and Move to another Mac", plural: true) { actions.start() } }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).disabled(!v.canExport).fixedSize()
        }
    }

    private var fileCard: some View {
        SCard(title: "The file", info: "One file made with macOS's own tools (ditto for a zip, hdiutil for the encrypted disk image), so Finder opens it. The Save panel asks where. Accounts appear only as a fingerprint of their id, never an address or a token.") {
            SRow(label: "Name", first: true, stacked: true) {
                Text(v.fileName).font(.system(size: 12, design: .monospaced)).foregroundStyle(face.text).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SRowLine(text: v.isMove
                     ? "One encrypted disk image (AES-256), made with macOS's own hdiutil; Finder asks for the password. Your accounts' real identifiers and addresses are inside it, protected by the password. No sign-in or token is ever put in."
                     : v.usesImage
                     ? "One encrypted disk image (AES-256), made with macOS's own hdiutil; Finder asks for the password. Accounts appear only as a fingerprint of their id, never an address or a token."
                     : "One file, made with macOS's own ditto, so Finder opens it. Accounts appear only as a fingerprint of their id, never an address or a token.")
            if case .working(let what, let f) = v.phase {
                SRowLine(text: "\(what) · \(Int(f * 100)) %", color: FaceTheme.mint)
            }
            if case .failed(let why) = v.phase { SRowLine(text: why, color: face.danger) }
            if let left = v.doneLeftOut { SRowLine(text: left) }
            if let note = v.note { SRowLine(text: note) }
            // Back and the key on one line when they fit; else the key above Back (neither is ever cut off)
            let back = Button(v.phase == .preview ? "Cancel" : "Back") { actions.back() }.buttonStyle(.plain).foregroundStyle(face.muted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { back; Spacer(minLength: 6); exportKey }
                VStack(alignment: .leading, spacing: 10) { exportKey; back }
            }
            .padding(.top, 8)
        }
    }
}
