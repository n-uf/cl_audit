// audit_ui · Settings ▸ a profile ▸ Sessions (after the Claude Code card). What is kept here (Claude Code's transcripts, the Claude
// window's entries), how long Claude Code keeps its own, and the backups of the profile's sessions, listed and deleted here. A switch of
// 26.11.13 or earlier that stopped half way is said once, with where it left the sessions. Export makes the sessions one file for another
// Mac or for keeping; Import restores such a file. What is counted, listed and done is the app's (Sources/SessionsCard.swift).
import CLUI
import SwiftUI

/// What the card shows of a profile's sessions.
public struct SessionsValue: Equatable {
    /// A switch that stopped half way.
    public struct Stopped: Equatable {
        public let words: String
        /// It keeps the window closed until it is settled: it can't be put off.
        public let stays: Bool
        public init(words: String, stays: Bool) { self.words = words; self.stays = stays }
    }
    /// How long Claude Code keeps its own: the menu, or the period an organisation set.
    public enum KeepFor: Equatable {
        case managed(String)
        case menu(choices: [ChoiceOption], chosen: String, title: String)
    }
    /// One backup in the list.
    public struct Backup: Equatable, Identifiable {
        public let id: String, title: String, summary: String
        public init(id: String, title: String, summary: String) { self.id = id; self.title = title; self.summary = summary }
    }

    /// The profile's name as a sentence starts with it ("This profile" without one), and as it is.
    public var name: String
    public var plainName: String
    public var stopped: Stopped?
    public var kept: String
    public var keptInfo: String
    public var keepFor: KeepFor
    public var keepForInfo: String
    public var keepNote: String?
    public var keepProblem: String?
    public var backups: [Backup]
    /// Where backups go, how many of each profile are kept and for how long.
    public var place: String
    public var keepLast: Int
    public var keepDays: Int
    public var export: String
    /// The last import, which can be undone; else a note about one carried over by the default-profile move.
    public var lastImport: String?
    public var importNote: String?
    /// Imported sessions wait for a folder, or one was pointed at its folder.
    public var folders: Bool
    /// Something runs: its keys wait. `switching`: a restore of the profile is under way. `windowOpen`: its Claude window is open.
    public var working: Bool
    public var switching: Bool
    public var windowOpen: Bool
    public var problem: String?
    /// What the lists are read again for when it changes (another profile, another place, a switch).
    public var loadKey: String
    /// Where the profile's switch is: the lists are read again when it moves on.
    public var switchPhase: String

    public init(name: String, plainName: String, stopped: Stopped?, kept: String, keptInfo: String, keepFor: KeepFor, keepForInfo: String, keepNote: String?,
                keepProblem: String?, backups: [Backup], place: String, keepLast: Int, keepDays: Int, export: String, lastImport: String?, importNote: String?,
                folders: Bool, working: Bool, switching: Bool, windowOpen: Bool, problem: String?, loadKey: String, switchPhase: String) {
        self.name = name; self.plainName = plainName; self.stopped = stopped; self.kept = kept; self.keptInfo = keptInfo; self.keepFor = keepFor
        self.keepForInfo = keepForInfo; self.keepNote = keepNote; self.keepProblem = keepProblem; self.backups = backups; self.place = place
        self.keepLast = keepLast; self.keepDays = keepDays; self.export = export; self.lastImport = lastImport; self.importNote = importNote
        self.folders = folders; self.working = working; self.switching = switching; self.windowOpen = windowOpen; self.problem = problem
        self.loadKey = loadKey; self.switchPhase = switchPhase
    }
}

/// What the card's keys do. A backup is named by its row's id.
public struct SessionsActions {
    let load: () async -> Void
    let undoSwitch: () -> Void
    let leaveSwitch: () -> Void
    let notNow: () -> Void
    let setKeepFor: (String) -> Void
    let export: () -> Void
    let importFile: () -> Void
    let undoLastImport: () -> Void
    let backUpNow: () -> Void
    let restore: (String) -> Void
    let reveal: (String) -> Void
    /// What deleting it means, for the question; and doing it.
    let deleteWords: (String) -> String
    let delete: (String) -> Void
    let openGeneral: () -> Void

    public init(load: @escaping () async -> Void, undoSwitch: @escaping () -> Void, leaveSwitch: @escaping () -> Void, notNow: @escaping () -> Void,
                setKeepFor: @escaping (String) -> Void, export: @escaping () -> Void, importFile: @escaping () -> Void, undoLastImport: @escaping () -> Void,
                backUpNow: @escaping () -> Void, restore: @escaping (String) -> Void, reveal: @escaping (String) -> Void,
                deleteWords: @escaping (String) -> String, delete: @escaping (String) -> Void, openGeneral: @escaping () -> Void) {
        self.load = load; self.undoSwitch = undoSwitch; self.leaveSwitch = leaveSwitch; self.notNow = notNow; self.setKeepFor = setKeepFor
        self.export = export; self.importFile = importFile; self.undoLastImport = undoLastImport; self.backUpNow = backUpNow; self.restore = restore
        self.reveal = reveal; self.deleteWords = deleteWords; self.delete = delete; self.openGeneral = openGeneral
    }
}

public struct SessionsCard: View {
    /// What the card has counted and listed, kept while it shows.
    @StateObject private var owner: LiveOwner
    /// What else its words follow (the settings' model, General ▸ Backups, Show emails, the profile's switch).
    @ObservedObject var live: LiveValue<Void>
    let value: (LiveOwner) -> SessionsValue
    let actions: (LiveOwner) -> SessionsActions
    let missingFolders: (LiveOwner) -> MissingFoldersRow
    @Environment(\.face) private var face

    @State private var boxHeights: [String: CGFloat] = [:]         // each backup box's measured height, by row id (the scroller's)
    @FocusState private var focusedBackup: String?                 // "<row id> restore" / "<row id> more": scrolled into view
    @State private var deleting: String?                           // Delete… asks first

    public init(owner: @autoclosure @escaping () -> LiveOwner, live: LiveValue<Void>, value: @escaping (LiveOwner) -> SessionsValue,
                actions: @escaping (LiveOwner) -> SessionsActions, missingFolders: @escaping (LiveOwner) -> MissingFoldersRow) {
        self._owner = StateObject(wrappedValue: owner()); self.live = live; self.value = value; self.actions = actions; self.missingFolders = missingFolders
    }

    public var body: some View {
        let v = value(owner), actions = actions(owner), name = v.name
        SCard(title: "Sessions", info: "\(name)'s sessions: Claude Code's transcripts (claude --resume) and the Claude window's Code-tab list. A switch of account moves the window's Code-tab list and scheduled tasks to the new account, inside this profile's folder; the transcripts stay where they are. Backups are quick copies on this Mac, made by each switch that moves sessions and by Back up now; Restore… puts back what is missing, merged, and is built not to overwrite anything. Chats and Projects on claude.ai belong to each account and aren't here.") {
            if let s = v.stopped {
                SRow(label: "A switch stopped", first: true, stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        note(s.words)
                        HStack(spacing: 8) {
                            Button("Undo it", action: actions.undoSwitch)
                                .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize().disabled(v.windowOpen || v.working)
                            // closes it as it stands: nothing moves, and the next switch is no longer held up
                            Button("Leave it as it is", action: actions.leaveSwitch)
                                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.working)
                            // (one that keeps the window closed stays in view: the window waits for it)
                            if !s.stays {
                                Button("Not now", action: actions.notNow)
                                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            }
                        }
                        if v.windowOpen { note("Quit \(name)'s Claude window first: Undo puts its sessions back while it's closed.") }
                    }
                }
            }
            SRow(label: "Kept here", info: v.keptInfo, first: v.stopped == nil, stacked: true) {
                text(v.kept)
            }
            SRow(label: "Keep for", info: v.keepForInfo, stacked: true) {
                VStack(alignment: .leading, spacing: 4) {
                    switch v.keepFor {
                    case .managed(let words): text(words)
                    case .menu(let choices, let chosen, let title): keepForMenu(choices, chosen: chosen, title: title, working: v.working, set: actions.setKeepFor)
                    }
                    if let p = v.keepProblem { note(p, color: face.danger) }
                    if let n = v.keepNote { note(n) }
                }
            }
            SRow(label: "Backups", info: "Quick copies of \(name)'s sessions: the window's Code-tab list with its scheduled tasks and sidebar records, cl_audit's records and, usually, Claude Code's transcripts. Clones, so they take seconds and share space with the originals. Never a sign-in. Kept in \(v.place).", stacked: true) {
                backupsList(v, actions)
            }
            SRow(label: "Export", info: "\(name)'s sessions as one file, for another Mac or for keeping: a zip (Finder opens it), or an encrypted disk image when it keeps transcripts that hold keys. Made from a fresh copy or from a backup, with accounts as fingerprints only (never an address, an id or a sign-in). The same format as a backup, so Import restores it by the same rules.", stacked: true) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button("Export", action: actions.export).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        .help("Preview what an export would hold. Nothing is written until you press Export and the Save panel says where")
                    text(v.export)
                }
            }
            SRow(label: "Import", info: "Puts an export's sessions into \(name): the file is checked and unpacked as a backup first, then restored from: the same rules as Restore. It only adds what is missing and is built not to overwrite anything. An export of \(name), of another profile or of another Mac. Undo last import is meant to take back what it added; it may not bring everything back.", stacked: true) {
                importRow(v, actions)
            }
            if v.folders {
                SRow(label: "Folder not here", info: "Imported sessions whose folder isn't on this Mac: Claude Code lists a session only where its folder is, and the Code tab won't run it. Clone or copy the code first, then use Pick folder…. Its saved chat moves to the folder named for the new place, the folder paths inside it and in its Code-tab entry are updated (nothing else changes), and a worktree that isn't here is dropped so it runs in the project folder. The window closes for a moment when an entry changes. A moved session's prompt history and trust that waited for its folder are added then. Undo takes back the last change, those included (a session you have resumed since stays where it is, and Undo says so).", stacked: true) {
                    missingFolders(owner)
                }
            }
        }
        .task(id: v.loadKey) { await actions.load() }
        // the profile's switch ends (or starts): the stopped-switch row follows it, and the receipts are looked at again
        .onChange(of: v.switchPhase) { _ in Task { await actions.load() } }
        .alert("Delete this backup?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let l = deleting { deleting = nil; actions.delete(l) } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text(deleting.map(actions.deleteWords) ?? "")
        }
    }

    private func keepForMenu(_ choices: [ChoiceOption], chosen: String, title: String, working: Bool, set: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(choices) { d in
                if d.id == chosen { Toggle(d.title, isOn: .constant(true)) }       // drawn with the menu's own tick
                else { Button(d.title) { set(d.id) } }
            }
        } label: { MenuWell(text: title, fill: true) }
        .faceMenuFill()
        .disabled(working)
    }

    private func importRow(_ v: SessionsValue, _ actions: SessionsActions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button("Import", action: actions.importFile).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Choose an export (a .zip or .dmg) and preview what it would add. Nothing is written until you press Close and import, and it is built not to overwrite anything")
                text("From an export of this profile, another profile or another Mac.")
            }
            if let n = v.importNote { note(n) }
            if let l = v.lastImport {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button("Undo last import", action: actions.undoLastImport)
                        .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        .help("Opens the import's page, where Undo this import is meant to take back what it added")
                    text(l)
                }
            }
        }
    }

    // MARK: Backups

    private func backupsList(_ v: SessionsValue, _ actions: SessionsActions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if v.backups.isEmpty {
                text("None yet. Back up now makes one.")
            } else {
                backupsScroller(v.backups, actions)
            }
            HStack(spacing: 8) {
                Button(v.working ? "Backing up…" : "Back up now", action: actions.backUpNow)
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.working || v.switching)
            }
            if v.switching {
                note("A restore of \(v.plainName) is under way: back up once it ends.")
            } else if v.windowOpen {
                note("\(v.plainName)'s window is open: close it first, or the Code-tab list and sidebar records are left out.")
            }
            if let problem = v.problem { note(problem, color: face.danger) }
            closingLine(v, open: actions.openGeneral)
        }
    }

    /// The boxes, newest on top, in an inset well that shows at most `shownBoxes` of them and scrolls for the rest, so the
    /// card never grows past that; fewer, and it is as tall as they are. Keyboard focus on a box's Restore or ⋯ scrolls it
    /// into view.
    private func backupsScroller(_ backups: [SessionsValue.Backup], _ actions: SessionsActions) -> some View {
        let more = backups.count > Self.shownBoxes
        let height = Self.listHeight(backups.prefix(Self.shownBoxes).map { boxHeights[$0.id] ?? Self.boxEstimate }, spacing: 8)
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(backups) { l in
                        row(l, actions)
                            .background(GeometryReader { g in Color.clear.preference(key: BackupBoxHeights.self, value: [l.id: g.size.height]) })
                            .id(l.id)
                    }
                }
                .padding(.trailing, more ? 12 : 0)            // room for the scroller, so it never covers ⋯
                .onPreferenceChange(BackupBoxHeights.self) { boxHeights = $0 }
            }
            .scrollIndicators(more ? .visible : .never)
            .frame(height: height)
            .padding(5)
            .background(WellShape(well: face.win, radius: 9))
            .onChange(of: focusedBackup) { f in
                guard let f, let id = f.split(separator: " ").first.map(String.init) else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    /// How many backup boxes show before the list scrolls, and a box's height before it is measured.
    public static let shownBoxes = 3
    static let boxEstimate: CGFloat = 52

    /// The scroller's height: the boxes it shows (at most `shownBoxes`, measured) and the gaps between them.
    public static func listHeight(_ heights: [CGFloat], spacing: CGFloat) -> CGFloat {
        let shown = heights.prefix(shownBoxes)
        return shown.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
    }

    private func row(_ l: SessionsValue.Backup, _ actions: SessionsActions) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(l.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(l.summary).font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Restore") { actions.restore(l.id) }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                .help("Preview what a restore would do. Nothing is written until you press Close and restore, and it is built not to overwrite anything")
                .focused($focusedBackup, equals: l.id + " restore")
            Menu {
                Button("Show in Finder") { actions.reveal(l.id) }
                Divider()
                Button("Delete…") { deleting = l.id }
            } label: {
                KeyLook(height: 22, radius: 3, hPad: 0) { Image(systemName: "ellipsis").font(.system(size: 10, weight: .semibold)).frame(width: 24) }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Show in Finder, Delete…")
            .focused($focusedBackup, equals: l.id + " more")
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(face.text.opacity(0.05)))
    }

    /// "The last 3 are kept, and any under 30 days; where they go and how many: General."
    private func closingLine(_ v: SessionsValue, open: @escaping () -> Void) -> some View {
        var a = AttributedString("The last \(v.keepLast) are kept, and any under \(v.keepDays) days; where they go and how many: ")
        var g = AttributedString("General")
        g.link = URL(string: "cl-audit-settings://general")
        a += g + AttributedString(".")
        return Text(a).font(.system(size: 10.5)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                guard url.absoluteString == "cl-audit-settings://general" else { return .systemAction }
                open()
                return .handled
            })
    }

    private func text(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Each backup box's height, by row id: the Backups scroller is as tall as its first boxes (SessionsCard.listHeight).
private struct BackupBoxHeights: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}
