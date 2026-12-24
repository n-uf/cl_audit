// audit_ui · Settings ▸ a profile ▸ Sessions ▸ Import…: an export read back in. A sibling of the Restore page (RestorePage.swift), with the
// same building blocks (FlowParts.swift); checking, unpacking and writing are the app's (Sources/ImportRunner.swift, ImportPage.swift).
//
//   Choose       no file yet: Choose… (an Open panel for a .zip or .dmg), Into
//   Password     an encrypted disk image asks for its password (typed into a secure field, handed to hdiutil on stdin)
//   Reading      the file is checked and unpacked (nothing is written into a profile)
//   Refused      the whole import is refused, and says why: nothing written
//   Preview      nothing written yet · nothing is ever overwritten: From, What happens, Stays as it is; "Close and import N"
//   then         the Restore page's own steps take over (Importing ●, Imported, Undo this import)
import CLUI
import SwiftUI

/// The Import page before the run: what the page shows of the file and of what it would do.
public struct ImportValue {
    public enum Phase: Equatable {
        case choose, password(why: String?), opening(String), refused(String), ready
        /// The password field shows.
        var asksPassword: Bool { if case .password = self { return true }; return false }
    }

    /// cl_audit's own profiles and settings in the file (a move): what making them would do here.
    public struct Move: Equatable {
        public var profiles = "", profileNotes: [String] = []
        /// There are profiles to make, and settings to take.
        public var makes = false, takes = false
        public var settings = "", settingLines: [String] = []
        /// The key's words as things are chosen; nil: nothing to do. `makeKey`: with the profiles made.
        public var key: String?, makeKey: String?
        public init() {}
    }

    public var phase: Phase = .choose
    /// The profile it goes into, the account in use there, and the words for its window.
    public var name = "", inUse = "", window = ""
    /// The file as chosen ("cl_audit Work 2026-10-30.zip · made on another Mac · …"); nil: none yet.
    public var file: String?
    /// Goes up with every file chosen, the same one again too (`file` says the same words for two files of one name).
    public var selection = 0
    /// The profiles in the file and the one chosen; the profiles here, by id.
    public var parts: [String] = [], part = 0
    public var profiles: [ChoiceOption] = []
    /// The file's own profile for this part, here and not the one chosen.
    public var suggested: ChoiceOption?
    public var isMove = false
    public var move: Move?
    /// What making the profiles did, and that a change of them is under way.
    public var moved: String?, moveNote: String?, moveBusy = false
    public var makeProfiles = true, takeSettings = false
    /// The preview is counted against the profile (its card shows).
    public var counted = false
    /// The plan's own words: refused, how many files, sessions and entries.
    public var refused = false
    public var count: Int?
    public var sessions = 0, entries = 0
    public var windowNeeded: Bool?
    public var windowForPicks = false
    public var notYet: FirstThing?
    public var arrangement = ""
    public var canImport = false, waitsForProfiles = false
    public var note: String?
    /// Profiles the import made are here: what is left to do for them shows.
    public var hasSteps = false
    public var code: CodeValue?
    public init() {}
}

public struct ImportActions {
    public var refresh: () -> Void = {}, leave: () -> Void = {}
    public var chooseFile: () -> Void = {}, cancelOpening: () -> Void = {}
    /// Opens the encrypted image with the password typed.
    public var open: (_ password: String) -> Void = { _ in }
    public var setPart: (Int) -> Void = { _ in }, setInto: (String) -> Void = { _ in }
    public var setMakeProfiles: (Bool) -> Void = { _ in }, setTakeSettings: (Bool) -> Void = { _ in }
    public var applyMove: () -> Void = {}, undoMove: () -> Void = {}
    public var commit: () -> Void = {}
    /// To the profile's settings.
    public var back: () -> Void = {}
    public init() {}
}

/// The Import page: a file chosen, read and counted; then the Restore page's own steps take over.
public struct ImportPage: View {
    @ObservedObject var live: LiveValue<ImportValue>
    let id: String
    let actions: ImportActions
    /// What happens, once it is counted; the Restore page while it runs; what is left to do for the profiles it made.
    let happens: () -> ImportHappens?
    let running: () -> RestorePage?
    let steps: () -> MoveSteps
    let consent: ConsentApp
    let width: CGFloat

    /// `id`: the profile's.
    public init(live: LiveValue<ImportValue>, id: String, actions: ImportActions, happens: @escaping () -> ImportHappens?,
                running: @escaping () -> RestorePage?, steps: @escaping () -> MoveSteps, consent: ConsentApp, width: CGFloat) {
        self.live = live; self.id = id; self.actions = actions; self.happens = happens; self.running = running; self.steps = steps
        self.consent = consent; self.width = width
    }

    public var body: some View {
        let v = live.value
        if let page = running() {
            VStack(alignment: .leading, spacing: 12) {
                // (its Experimental panel is the restore page's own, first: "Import …")
                page
                // a move: what is left to do on this Mac for each profile the import made (sign-ins, the Dock, the tasks)
                if v.hasSteps { steps() }
                // a move: the code its sessions ran in, as a checklist (cl_audit never runs git here)
                if let code = v.code { CodeCard(value: code) }
            }
        } else {
            ImportPreview(v: v, actions: actions, happens: happens, steps: steps, consentApp: consent, width: width)
                .task(id: id) { actions.refresh() }
                .onDisappear { actions.leave() }
        }
    }
}

private struct ImportPreview: View {
    let v: ImportValue
    let actions: ImportActions
    let happens: () -> ImportHappens?
    let steps: () -> MoveSteps
    let consentApp: ConsentApp
    let width: CGFloat
    /// Typed here, handed over with Open the image, and emptied the moment it is.
    @State private var password = ""
    /// An import (or a move's profiles) waiting for consent (Experimental.swift): it starts only from the sheet's Continue.
    @State private var consent: ConsentRequest?
    @Environment(\.face) private var face

    private var name: String { v.name }
    private var isOpening: Bool { if case .opening = v.phase { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExperimentalPanel(flow: "Import")
            Text(v.isMove ? "Move from another Mac" : "Import into \(name)").font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
            topBar
            // (a move: its card; once its profiles are made, what is left to do for them, at once, not only after the sessions)
            let next: [AnyView] = v.hasSteps ? [AnyView(steps())] : []
            let first: [AnyView] = v.move != nil || v.moved != nil ? [AnyView(fromCard), AnyView(moveCard)] + next + [AnyView(happensCard)] : [AnyView(fromCard), AnyView(happensCard)]
            let code: [AnyView] = v.code.map { [AnyView(CodeCard(value: $0))] } ?? []
            SettingsColumns(width: width, groups: [first, code + [AnyView(staysCard), AnyView(sidebarCard), AnyView(footerCard)]])
        }
        .experimentalConsent($consent, app: consentApp)
        // (another file, or the same one chosen again: its own password; and none stays typed once the page no longer asks for one)
        .onChange(of: v.selection) { _ in password = "" }
        .onChange(of: v.phase) { if !$0.asksPassword { password = "" } }
        .onDisappear { password = "" }
    }

    // MARK: the line at the top

    private var topBar: some View {
        let t = topLine
        return DisplayWindow(text: t.text, dim: DisplayWindow.narrowed(t.dim, width: width), tone: t.tone, height: 24, size: 10).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var topLine: DisplayWords {
        switch v.phase {
        case .choose: return DisplayWords(text: "Import", dim: "· choose a file · nothing written", tone: .normal)
        case .password(let why): return why == nil ? DisplayWords(text: "Password", dim: "· an encrypted disk image · nothing written", tone: .amber) : DisplayWords(text: "Password", dim: "· not right · nothing written", tone: .warn)
        case .opening(let s): return DisplayWords(text: "Reading ●", dim: "· \(s) · nothing written into \(name)", tone: .mint)
        case .refused: return DisplayWords(text: "Refused", dim: "· nothing written", tone: .warn)
        case .ready:
            if v.refused { return DisplayWords(text: "Refused", dim: "· nothing written", tone: .warn) }
            if v.notYet != nil { return DisplayWords(text: "Not yet", dim: "· one thing first · nothing written", tone: .amber) }
            return DisplayWords(text: "Preview", dim: "· nothing written yet · built not to overwrite", tone: .normal)
        }
    }

    // MARK: From

    private var fromCard: some View {
        SCard(title: "From", info: "An export made by Export… in Settings ▸ a profile ▸ Sessions: a .zip, or an encrypted .dmg that asks for its password. The file is treated as untrusted: it is read by its directory before anything is unpacked, unpacked into a private folder, and refused as a whole, with nothing written into a profile, if anything in it is not exactly what an export is (a link, a path outside its folder, a sign-in, a file its manifest doesn't name, a size that differs, a newer format).") {
            SRow(label: "File", first: true, stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    if let w = v.file { FlowValue(w) }
                    HStack(spacing: 8) {
                        Button(v.file == nil ? "Choose" : "Choose another") { actions.chooseFile() }
                            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(isOpening)
                        if isOpening { Button("Cancel") { actions.cancelOpening() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true)).fixedSize() }
                    }
                }
            }
            if case .password(let why) = v.phase {
                SRow(label: "Password", info: "Typed here, handed to macOS's hdiutil on its standard input, and never stored, shown again or logged.", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        WellSecure(placeholder: "The image's password", text: $password)
                        if let why { Text(why).font(.system(size: 10.5)).foregroundStyle(face.danger) }
                        Button("Open the image") { let typed = password; password = ""; actions.open(typed) }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize().disabled(password.isEmpty)
                    }
                }
            }
            if case .refused(let why) = v.phase {
                SRow(label: "Refused", stacked: true) { Text(why).font(.system(size: 12.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
                SRowLine(text: "Nothing was written into any profile, and nothing of the file is left unpacked. A file that isn't exactly an export is refused whole rather than guessed at.")
            }
            if v.parts.count > 1 {
                SRow(label: "Profile in the file") {
                    FlowMenu(text: v.parts[min(v.part, v.parts.count - 1)]) {
                        ForEach(v.parts.indices, id: \.self) { i in Button(v.parts[i]) { actions.setPart(i) } }
                    }
                    .disabled(isOpening)
                }
            }
            SRow(label: "Into") {
                FlowMenu(text: name) {
                    ForEach(v.profiles) { p in Button(p.title) { actions.setInto(p.id) } }
                }
                .disabled(isOpening)
            }
            // a move: the part's own profile is offered, never chosen for the person
            if let s = v.suggested {
                VStack(alignment: .leading, spacing: 6) {
                    FlowNote("This part is \(s.title)'s in the file, and \(s.title) is here: its sessions belong there.")
                    Button("Into \(s.title)") { actions.setInto(s.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                }
                .padding(.vertical, 4)
            }
            SRowLine(text: "The file is unpacked as a backup of \(name) first, then restored from: the same rules as Restore.")
        }
    }

    // MARK: cl_audit's profiles and settings (a move)

    private var moveCard: some View {
        SCard(title: "cl_audit's profiles", info: "The file holds cl_audit's own record of its profiles (name, look, Dock place, accounts and the one in use) and its General and backup settings. Import makes the profiles that aren't here and is built not to change one that is. A profile counts as already here when it has one of the file's accounts (or, for a file with no accounts, the same name). A made profile works in folders of its own, whatever the file says. It is made with its accounts, looks and settings, but not signed in: after the import, sign in to each account (Accounts ▸ Sign in with another account…). No Dock icon yet: you put it in the Dock after the import. Nothing runs. Your settings stay unless you take the file's; a backups folder that isn't on this Mac is never taken. Undo import takes back the profiles it made.") {
            if v.isMove {
                SRowLine(text: "A move from another Mac: the file keeps the real accounts, so the entries and tasks go back under them.")
            }
            if let moved = v.moved {
                SRow(label: "Done", first: true, stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(moved)
                        FlowNote("They aren't signed in and have no Dock icon yet: what to do next for each is listed below.")
                        Button("Undo import") { actions.undoMove() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.moveBusy)
                            .help("Take back the profiles it made")
                    }
                }
            } else if let p = v.move {
                SRow(label: "Profiles", first: true, stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(p.profiles)
                        if p.makes {
                            FlowMenu(text: v.makeProfiles ? "Make them" : "Leave them out") {
                                Button("Make them") { actions.setMakeProfiles(true) }
                                Button("Leave them out") { actions.setMakeProfiles(false) }
                            }
                        }
                        ForEach(Array(p.profileNotes.enumerated()), id: \.offset) { _, s in FlowNote(s) }
                    }
                }
                SRow(label: "Settings", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(p.settings)
                        if p.takes {
                            FlowMenu(text: v.takeSettings ? "Take the file's" : "Keep this Mac's") {
                                Button("Keep this Mac's") { actions.setTakeSettings(false) }
                                Button("Take the file's") { actions.setTakeSettings(true) }
                            }
                        }
                        ForEach(Array(p.settingLines.prefix(20).enumerated()), id: \.offset) { _, s in FlowNote(s) }
                    }
                }
                if let key = p.key {
                    Button(key) { consent = ConsentRequest(flow: "Import") { actions.applyMove() } }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        .disabled(v.moveBusy)
                    FlowNote("Do this first. Then the page offers the part's own profile for Into, and Close and import puts its sessions there.")
                }
            }
            if let n = v.moveNote { SRowLine(text: n, color: face.caution) }
        }
    }

    // MARK: What happens, Stays as it is

    private var happensCard: some View {
        Group {
            if v.counted, v.phase == .ready, let card = happens() {
                card
            } else {
                SCard(title: "What happens", info: "Counted from the file against what is there now, once the file is read.") {
                    SRow(label: "Nothing yet", first: true, stacked: true) {
                        FlowValue({ switch v.phase { case .opening: return "reading the file…"; case .refused: return "the file was refused"; default: return "choose a file first" } }())
                    }
                }
            }
        }
    }

    private var sidebarCard: some View {
        SCard(title: "Sidebar", info: "The window keeps its sidebar's groups, order and pins per account. The file has the records of the groups its sessions sat in; one Return in a helper session files the imported sessions in groups of those names and pins them again. A group name from a file is cleaned first (letters, digits, spaces and - _ . , ( ) & ' only, at most 40 characters), since it reaches that session's prompt.") {
            SRow(label: "Groups", first: true, stacked: true) {
                FlowValue(v.counted ? v.arrangement : "counting…")
            }
        }
    }

    private var staysCard: some View {
        SCard(title: "Stays as it is", info: "Import only adds what is missing. The account, the sign-ins and claude.ai are not part of it; a file that is here (MCP settings, settings.json, a task file) is built not to be replaced or merged into.") {
            if v.isMove {
                SRow(label: "Account", first: true) { FlowValue("\(name) keeps the accounts it has; the import doesn't change them") }
                SRow(label: "Sign-ins") { FlowValue("Never travel: sign in again on this Mac") }
            } else {
                SRow(label: "Account", first: true) { FlowValue("\(name) stays on \(v.inUse): a switch changes that") }
                SRow(label: "Sign-ins") { FlowValue("Never in an export, never written") }
            }
            SRow(label: "MCP") { FlowValue("Yours stay; the file's are added only if none is here and you pick Add them") }
            SRow(label: "settings.json") { FlowValue("Yours stay; one is added only if none is here and you pick Add them") }
            SRow(label: "Scheduled tasks") { FlowValue("A task file that is here stays as it is; the file's tasks come only if you pick Add them, paused") }
            SRow(label: "claude.ai") { FlowValue("Chats and Projects") }
        }
    }

    // MARK: Cancel, Close and import

    private var importLabel: String {
        guard let count = v.count else { return "Close and import" }
        if v.refused { return "Refused" }
        if count == 0 { return "Nothing to import" }
        // the key says the larger part only; the other is a small line under it (a long key pushes its card out of its column)
        let what = v.sessions > 0 ? ImportWords.counts(sessions: v.sessions, entries: 0)
            : ImportWords.counts(sessions: 0, entries: v.entries) ?? counted(count, "file", "files")
        return (v.windowNeeded == true || v.windowForPicks ? "Close and import " : "Import ") + (what ?? "")
    }

    /// "and 12 Code-tab entries", under the key when the import has both.
    private var importAlso: String? {
        guard v.canImport, v.sessions > 0, v.entries > 0 else { return nil }
        return "and \(v.entries) Code-tab \(v.entries == 1 ? "entry" : "entries")"
    }

    private var footerCard: some View {
        SCard(title: v.notYet != nil ? "First" : "Steps", info: "Import closes only the target profile's Claude window (about half a minute) when entries come in, adds what is missing with a receipt kept as it goes (Stop, keep what's back), opens the window again and arranges the sidebar with one Return, as Restore does. Undo last import, under the profile's Sessions, is meant to take back what it added; it may not bring everything back.") {
            if let first = v.notYet {
                FirstThingRow(first: first)
            } else {
                let forPicks = v.windowNeeded == false && v.windowForPicks
                FlowStep(number: 1, state: .pending, title: "\(v.window) closes", detail: forPicks ? "Only that window, for about half a minute (a picked folder changes the session's Code-tab entry)."
                        : v.windowNeeded == false ? "Nothing in the window comes in, so it needn't close." : "Only that window, about half a minute; your other Claude windows stay open.")
                FlowStep(number: 2, state: .pending, title: "What's listed is added", detail: "Merged by the rules on the left; nothing overwritten.")
                FlowStep(number: 3, state: .pending, title: "The window opens; the sidebar, as before", detail: "Press Return in the session that opens.")
            }
            if let note = v.note { SRowLine(text: note, color: face.danger) }
            // a move whose profiles aren't made yet: the key waits, and says why
            if v.waitsForProfiles, let p = v.move {
                SRowLine(text: "Make the profiles first (\(p.makeKey ?? "Make the profiles")), or pick Leave them out. Otherwise these sessions go into \(name).",
                         color: face.caution)
            }
            // Cancel and the key on one line when they fit; else the key above Cancel (neither is ever cut off)
            let cancel = Button("Cancel") { actions.back() }.buttonStyle(.plain).foregroundStyle(face.muted)
            let key = Button(importLabel) { consent = ConsentRequest(flow: "Import") { actions.commit() } }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).disabled(!v.canImport).fixedSize()
            // the small line "and 12 Code-tab entries" belongs to the key: right under it, on the key's trailing edge beside Cancel,
            // directly under it when the key sits above Cancel
            let also = importAlso.map { Text($0).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize() }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    cancel; Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 3) { key; also }
                }
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) { key; also }
                    cancel
                }
            }
            .padding(.top, 8)
            SRowLine(text: "Undo last import, under \(name)'s Sessions afterwards, removes what it added (a session you have resumed since stays where it is, and Undo says so).").padding(.top, 6)
        }
    }
}

// MARK: - a move's done page: what is left to do on this Mac

/// Under the import's own steps, for each profile the import made: the accounts to sign in to (sign-ins never travel), its Dock icon
/// (a step the person takes: nothing put it in the Dock), and its scheduled tasks, which came paused.
public struct MoveSteps: View {
    /// A profile the import made: what is left to do for it.
    public struct Made: Equatable, Identifiable {
        public let id: String, name: String, steps: [String]
        /// It was in the Dock on the other Mac and isn't here yet.
        public let addsToDock: Bool
        public init(id: String, name: String, steps: [String], addsToDock: Bool) { self.id = id; self.name = name; self.steps = steps; self.addsToDock = addsToDock }
    }
    public struct Value: Equatable {
        public var made: [Made]
        /// A change of the Dock is under way.
        public var dockBusy: Bool
        /// The sessions' import runs or ran: Undo import for the profiles shows here (before it, the profiles card has the same key).
        public var undoes: Bool
        public var busy: Bool
        public var note: String?
        public init(made: [Made], dockBusy: Bool, undoes: Bool, busy: Bool, note: String?) {
            self.made = made; self.dockBusy = dockBusy; self.undoes = undoes; self.busy = busy; self.note = note
        }
    }
    @ObservedObject var live: LiveValue<Value>
    let addToDock: (_ profile: String) -> Void
    let undo: () -> Void
    @Environment(\.face) private var face

    public init(live: LiveValue<Value>, addToDock: @escaping (_ profile: String) -> Void, undo: @escaping () -> Void) {
        self.live = live; self.addToDock = addToDock; self.undo = undo
    }

    public var body: some View {
        let v = live.value
        SCard(title: "On this Mac, next", info: "A profile made by the import is made with its accounts, looks and settings, but not signed in: sign in to each account with Settings ▸ the profile ▸ Claude Code ▸ Accounts ▸ Sign in with another account…. No Dock icon yet: you put it in the Dock (Settings ▸ the profile ▸ Dock icon ▸ Usage in the Dock). Its scheduled tasks come paused: turn each on in its Claude window, under Scheduled tasks, once it is signed in. Its sessions: Settings ▸ the profile ▸ Sessions ▸ Import…, the same file.") {
            ForEach(Array(v.made.enumerated()), id: \.offset) { i, m in
                SRow(label: m.name, first: i == 0, stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(m.steps.enumerated()), id: \.offset) { _, s in
                            Text(s).font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if m.addsToDock {
                            Button("Add to Dock") { addToDock(m.id) }
                                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.dockBusy)
                                .help("Put \(m.name) in the Dock")
                        }
                    }
                }
            }
            // (before the sessions are imported, the profiles card above has the same key)
            if v.undoes {
                SRow(label: "Undo", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Undo this import (above) first; then this takes back the profiles it made, their empty folders and the settings it took.")
                            .font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        Button("Undo import") { undo() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.busy)
                            .help("Take back the profiles it made")
                        if let n = v.note { Text(n).font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
        }
    }
}
