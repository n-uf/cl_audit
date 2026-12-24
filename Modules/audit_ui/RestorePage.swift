// audit_ui · restoring a backup of a profile's sessions (Settings ▸ a profile ▸ Sessions ▸ Restore…), from the preview to Restored or the
// way out, and an import once it runs. A sibling of the Switch page, with the same building blocks (FlowParts.swift): the line at the top
// says how far it got, every card stays while it runs. What it counts and writes is the app's (Sources/RestorePage.swift).
//
//   Preview      nothing written yet · nothing is ever overwritten: What happens (counted from the backup against what
//                is there now), Stays as it is, Sidebar, Steps
//   Restoring    step 2 of 3 · 52 of 86 back · Stop, keep what's back
//   Restored     86 back · nothing overwritten · 3 listed · Undo this restore, Back to Main's settings
//   Stopped      52 of 86 back · kept · Undo this restore, Leave it as it is (closed as it stands), Finish restoring
//   Not yet      one thing first · nothing written: a restore that stopped half way, another restore/import/move, or
//                claude-transplant moving sessions
//
// Display colours, as on the Switch page: green = in use / done, mint = under way, amber = waiting or a warning, red = failed.
import CLUI
import SwiftUI

/// A restore, or an import once it runs: what the page shows of it.
public struct RestoreValue {
    public enum Phase: Equatable { case ready, closing, writing, undoing, sidebar, done, stopped(String), failed(String), undone, left }

    /// What the backup or the file would do, counted against what is here.
    public struct Plan {
        /// Why the whole run is refused; nil: it isn't.
        public var refusal: String?
        public var count = 0
        /// A move from another Mac: the real accounts are in it.
        public var isMove = false
        public var windowNeeded = true
        public var entries = 0, transcripts = 0, otherFiles = 0
        public var tasksFile = false, prompts = 0, mcpSettings = false
        public var folderFiles: String?
        public var backEntries = 0, backTranscripts = 0
        public var madeAfter = 0, madeAfterHere = 0
        public var otherAccount = 0, deletedSince = 0
        public var changed: [String] = [], inUse: [String] = [], partial: [String] = [], taskSessions: [String] = [], memoryFiles: [String] = []
        /// What Claude Code's clean-up would delete of it; nil: nothing worth saying.
        public var wouldDelete: String?
        public var wouldDeleteInfo = ""
        public var canKeepLonger = false
        public var notes: [String] = []
        public init() {}
    }

    /// What the run wrote down as it went.
    public struct Receipt {
        /// The files it wrote (folders aside).
        public var back = 0
        public var planned: Int?
        public var changed: [String] = [], inUse: [String] = []
        public var changedCount = 0, inUseCount = 0, partialCount = 0, deletedCount = 0, unchecked = 0
        public var undone = false
        /// Files an Undo left, since a session holds them.
        public var undoLeft = 0
        public var sessionsAdded = 0, entriesAdded = 0
        /// One of the files it wrote is the window's.
        public var inWindow = false
        public init() {}
    }

    /// The sidebar's groups and pins that come with it.
    public struct Sidebar: Equatable {
        public var filed = 0, groups = 0, pinned = 0
        public var isEmpty = true
        public init() {}
    }

    public var phase: Phase = .ready
    public var name = ""
    /// The account in use, short.
    public var inUse = ""
    /// The profile's Claude Code folder, and the words for its window and the window's data.
    public var folder = "", window = "", windowData = ""
    /// The profile's window is the usual Claude app; it has one at all.
    public var usualApp = false, hasWindow = true
    /// The backup is an export's, unpacked: an import (the same page and steps, other words); the file's name.
    public var isImport = false
    public var file = "a file"
    public var backup = "a backup"
    /// The backup was made before a switch.
    public var fromSwitch = false
    public var plan: Plan?
    public var receipt: Receipt?
    public var notYet: FirstThing?
    public var progress: (done: Int, total: Int) = (0, 0)
    public var undoing = false
    /// The window closes for it, for its Undo (nil: not known), or only for a folder that was picked.
    public var closesWindow = true, windowForPicks = false
    public var undoClosesWindow: Bool?
    public var sidebar: Sidebar?
    /// The Sidebar card's words for an import.
    public var importArrangement = ""
    public var sidebarOpened = false, sidebarMissed = false
    public var canLeave = false
    public var note: String?
    public var keepFailed: String?
    /// An import's memory files are added.
    public var addMemory = false
    public init() {}
}

public struct RestoreActions {
    public var refresh: () -> Void = {}
    public var start: () -> Void = {}
    public var cancel: () -> Void = {}
    public var stop: () -> Void = {}
    public var undo: () -> Void = {}
    public var leaveAsIs: () -> Void = {}
    public var arrangeSidebar: () -> Void = {}
    public var finishPage: () -> Void = {}
    public var keepForDays: (Int) -> Void = { _ in }
    /// To the profile's settings.
    public var back: () -> Void = {}
    public init() {}
}

/// The rows of What happens that follow a value of their own.
public struct RestoreRows {
    let setup: () -> SetupRow
    let mcp: () -> McpRow
    let tasks: () -> TasksRow
    public init(setup: @escaping () -> SetupRow, mcp: @escaping () -> McpRow, tasks: @escaping () -> TasksRow) {
        self.setup = setup; self.mcp = mcp; self.tasks = tasks
    }
}

public struct RestorePage: View {
    @ObservedObject var live: LiveValue<RestoreValue>
    let id: String
    let actions: RestoreActions
    let rows: RestoreRows
    /// An import's What happens, once it runs.
    let importing: () -> ImportHappens
    let consent: ConsentApp
    let width: CGFloat

    /// `id`: the backup's (a page is counted again for another one).
    public init(live: LiveValue<RestoreValue>, id: String, actions: RestoreActions, rows: RestoreRows, importing: @escaping () -> ImportHappens,
                consent: ConsentApp, width: CGFloat) {
        self.live = live; self.id = id; self.actions = actions; self.rows = rows; self.importing = importing; self.consent = consent; self.width = width
    }

    public var body: some View {
        RestorePageBody(v: live.value, actions: actions, rows: rows, importing: importing, consentApp: consent, width: width)
            .task(id: id) { actions.refresh() }
    }
}

private struct RestorePageBody: View {
    let v: RestoreValue
    let actions: RestoreActions
    let rows: RestoreRows
    let importing: () -> ImportHappens
    let consentApp: ConsentApp
    let width: CGFloat
    @Environment(\.face) private var face
    /// A restore (or import) waiting for consent (Experimental.swift): it starts only from the sheet's Continue.
    @State private var consent: ConsentRequest?
    private var flow: String { imp ? "Import" : "Restoring a backup" }

    private var name: String { v.name }
    private var inUse: String { v.inUse }
    private var plan: RestoreValue.Plan? { v.plan }
    private var count: Int { plan?.count ?? 0 }
    /// Undo this restore is under way (its window closing, or taking back): the steps say so.
    private var undoMode: Bool { v.phase == .undoing || (v.phase == .closing && v.undoing) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExperimentalPanel(flow: flow)
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
            FlowTop(words: topLine, width: width) { topKeys }
            SettingsColumns(width: width, groups: [[AnyView(happensCard), AnyView(staysCard), AnyView(sidebarCard)],
                                                  [v.notYet != nil && v.phase == .ready ? AnyView(firstCard) : AnyView(stepsCard)]])
        }
        .experimentalConsent($consent, app: consentApp)
    }

    private var imp: Bool { v.isImport }
    private var fileWords: String { v.file }

    private var title: String {
        if imp {
            switch v.phase {
            case .done, .sidebar: return "Imported into \(name) from \(fileWords)"
            case .undone: return "Undid the import into \(name)"
            case .left: return "Left the import into \(name) as it is"
            default: return "Import into \(name) from \(fileWords)"
            }
        }
        switch v.phase {
        case .done, .sidebar: return "Restored Claude \(name) from \(v.backup)"
        case .undone: return "Undid the restore of Claude \(name)"
        case .left: return "Left the restore of Claude \(name) as it is"
        default: return "Restore Claude \(name) from \(v.backup)"
        }
    }

    // MARK: the line at the top

    private var topLine: DisplayWords {
        let r = v.receipt
        switch v.phase {
        case .ready:
            if plan?.refusal != nil { return DisplayWords(text: "Refused", dim: "· nothing written", tone: .warn) }
            if v.notYet != nil { return DisplayWords(text: "Not yet", dim: "· one thing first · nothing written", tone: .amber) }
            return DisplayWords(text: "Preview", dim: "· nothing written yet · built not to overwrite", tone: .normal)
        case .closing:
            return v.undoing ? DisplayWords(text: "Undoing ●", dim: "· the window closes", tone: .mint) : DisplayWords(text: imp ? "Importing ●" : "Restoring ●", dim: "· step 1 of 3 · the window closes", tone: .mint)
        case .undoing: return DisplayWords(text: "Undoing ●", dim: "· taking back what it put back", tone: .mint)
        case .writing: return DisplayWords(text: imp ? "Importing ●" : "Restoring ●", dim: "· step 2 of 3 · \(v.progress.done) of \(v.progress.total) \(imp ? "files added" : "back")", tone: .mint)
        case .sidebar:
            if v.sidebarMissed { return DisplayWords(text: imp ? "Imported" : "Restored", dim: "· step 3 of 3 · the sidebar session didn't open", tone: .warn) }
            return DisplayWords(text: imp ? "Importing ●" : "Restoring ●", dim: "· step 3 of 3 · the sidebar", tone: .mint)
        case .done:
            // an Undo that left restored transcripts a session holds: said from the receipt, so it survives a relaunch
            if let r, !r.undone, r.undoLeft > 0 { return DisplayWords(text: "Partly undone", dim: "· \(r.undoLeft) left · Undo again once the session has ended", tone: .amber) }
            let listed = (r?.changedCount ?? 0) + (r?.inUseCount ?? 0)
            let added = ImportWords.counts(sessions: r?.sessionsAdded ?? 0, entries: r?.entriesAdded ?? 0) ?? "\(r?.back ?? 0) files"
            return DisplayWords(text: imp ? "Imported" : "Restored", dim: "· " + (imp ? "\(added) added" : "\(r?.back ?? 0) back") + " · nothing overwritten" + (listed > 0 ? " · \(listed) listed" : "")
                       + ((r?.unchecked ?? 0) > 0 ? " · \(r?.unchecked ?? 0) not checked" : ""), tone: (r?.unchecked ?? 0) > 0 ? .amber : .ok)
        case .stopped:
            let t = r?.planned ?? v.progress.total
            return DisplayWords(text: "Stopped", dim: "· \(r?.back ?? 0) of \(t) \(imp ? "files added" : "back") · kept", tone: .amber)
        case .failed: return DisplayWords(text: "Stopped", dim: "· nothing written", tone: .warn)
        case .undone:
            let taken = r?.back ?? 0
            let what = imp ? ImportWords.counts(sessions: r?.sessionsAdded ?? 0, entries: r?.entriesAdded ?? 0).map { " (\($0))" } ?? "" : ""
            return DisplayWords(text: "Undone", dim: "· \(taken)\(imp ? (taken == 1 ? " file" : " files") : "") taken away\(what)", tone: .normal)
        case .left:
            return DisplayWords(text: "Left as it is", dim: "· what \(imp ? "it added" : "came back") stays · nothing undone", tone: .normal)
        }
    }

    @ViewBuilder private var topKeys: some View {
        switch v.phase {
        case .closing:
            Button("Cancel") { actions.cancel() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .writing:
            Button("Stop, keep what's back") { actions.stop() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .undoing:
            EmptyView()
        case .sidebar:
            Button(imp ? "Undo this import" : "Undo this restore") { actions.undo() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
        case .done:
            Button(imp ? "Undo this import" : "Undo this restore") { actions.undo() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            Button("‹ Back") { actions.back() }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).help("Back to \(name)'s settings")
        case .stopped:
            Button(imp ? "Undo this import" : "Undo this restore") { actions.undo() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            // closes it as it stands, as a stopped switch's (the Sessions card): nothing is written or undone, and the next
            // switch, restore or import of the profile is no longer held up (for when Finish and Undo can't complete)
            if v.canLeave {
                Button("Leave it as it is") { actions.leaveAsIs() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            }
            // also with nothing left to write: a restore stopped after its last file is only marked finished
            Button("Finish \(imp ? "importing" : "restoring")\(count > 0 ? " \(count)" : "")") { consent = ConsentRequest(flow: flow) { actions.start() } }
                .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).disabled(plan == nil || v.notYet != nil)
        case .undone, .left:
            Button("‹ Back") { actions.back() }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).help("Back to \(name)'s settings")
        case .ready, .failed:
            EmptyView()
        }
    }

    // MARK: What happens: counted from the backup against what is there now

    @ViewBuilder private var happensCard: some View {
        if imp { importing() } else { restoreHappensCard }
    }

    private var restoreHappensCard: some View {
        // while running or done, the lists are the receipt's (what was found when the run started)
        let r = v.receipt
        let changed = r?.changed ?? plan?.changed ?? []
        let held = r?.inUse ?? plan?.inUse ?? []
        return SCard(title: "What happens", info: "Counted from the backup against what is there now, by session id across every account folder of the window's Code-tab list (and transcripts by their path under \(v.folder)/projects). Restore merges: it only writes what is missing, and it is built not to overwrite, delete or move anything that is there.") {
            if let why = plan?.refusal {
                SRow(label: "Refused", first: true, stacked: true) { Text(why).font(.system(size: 12.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
            } else if let p = plan {
                SRow(label: "Back where it was", first: true, stacked: true) {
                    // (only what there is: no "0 entries" line)
                    let back = [p.backEntries > 0 ? counted(p.backEntries, "entry", "entries") + (v.fromSwitch ? " the switch moved" : "") : nil,
                                p.backTranscripts > 0 ? counted(p.backTranscripts, "transcript", "transcripts") : nil].compactMap { $0 }
                    FlowValue(back.isEmpty ? "none" : back.joined(separator: " · ") + ", unchanged since (nothing to do)")
                }
                SRow(label: "Missing, restored", stacked: true) {
                    FlowValue(missingWords(p))
                }
                if p.entries > 0 || p.tasksFile {
                    SRowLine(text: whereWords(p))
                }
                SRow(label: "Made after it", stacked: true) {
                    FlowValue(p.madeAfter == 0 ? "none" : "\(counted(p.madeAfter, "session", "sessions"))\(p.madeAfterHere == p.madeAfter ? " on \(inUse)" : ""): kept")
                }
                SRow(label: "Changed since", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(changed.isEmpty ? "none" : "\(changed.count): this copy kept, listed (kept, not overwritten)")
                        if !changed.isEmpty { FlowNames(list: changed) }
                    }
                }
                rows.setup()
                // (this Mac's own backups keep no MCP settings: the row shows only for a backup an import staged; Stays as it is says why)
                rows.mcp()
                rows.tasks()
                SRow(label: "In use", info: "A Claude Code session is seen by its id on a process's command line (--resume <id>, --session-id <id>). A session resumed from its own picker or with --continue isn't named there, so a missing transcript of such a session is not seen as held and is written back. A transcript that is already there is never written to either way; one changed in the last two minutes is only listed here.", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(held.isEmpty ? "none" : "\(counted(held.count, "transcript", "transcripts")) a running Claude Code session holds: left alone, listed")
                        if !held.isEmpty { FlowNames(list: held) }
                    }
                }
                if !p.partial.isEmpty || (r?.partialCount ?? 0) > 0 {
                    SRow(label: "Shorter copy", info: "The file there is a shorter copy of the backup's file: the backup's file begins with it. A crash during a copy from another volume leaves that, but it can't be told what cut it short. It is left as it is, never completed or replaced; delete it and restore again to bring the whole file back.", stacked: true) {
                        FlowValue("\(counted(max(p.partial.count, r?.partialCount ?? 0), "file", "files")): a shorter copy of the backup's file, left as it is")
                    }
                }
                if p.deletedSince > 0 || (r?.deletedCount ?? 0) > 0 {
                    SRow(label: "Deleted since", stacked: true) {
                        FlowValue("\(max(p.deletedSince, r?.deletedCount ?? 0)): the window deleted them, so they stay deleted")
                    }
                }
                if let wouldDelete = p.wouldDelete {
                    SRow(label: "Would be deleted", info: p.wouldDeleteInfo, stacked: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            FlowValue(wouldDelete)
                            if p.canKeepLonger, v.phase == .ready {
                                Button("Keep for 90 days") { actions.keepForDays(90) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            }
                            if let f = v.keepFailed { Text(f).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }
                ForEach(Array(p.notes.enumerated()), id: \.offset) { _, s in SRowLine(text: s, color: face.caution) }
            } else {
                SRow(label: "What happens", first: true, stacked: true) { FlowValue("counting…") }
            }
        }
    }

    private func missingWords(_ p: RestoreValue.Plan) -> String {
        var parts: [String] = []
        parts.append(counted(p.entries, "entry", "entries"))
        parts.append(counted(p.transcripts, "transcript", "transcripts"))
        if p.tasksFile { parts.append("the scheduled tasks file" + (p.prompts == 0 ? "" : " with \(counted(p.prompts, "prompt", "prompts"))")) }
        if p.mcpSettings { parts.append("the window's MCP settings") }
        if let w = p.folderFiles { parts.append(w) }
        if p.otherFiles > 0 { parts.append(counted(p.otherFiles, "other file", "other files") + " with the transcripts") }
        return p.count == 0 ? "none: everything in the backup is here" : parts.joined(separator: " · ")
    }

    private func whereWords(_ p: RestoreValue.Plan) -> String {
        var s = "Entries go into \(v.windowData), in \(inUse)'s folder, where \(name) works now; never into the folder of an account it no longer uses. Open it from \(v.usualApp ? "the Dock or Applications" : "\(name)'s Dock icon")."
        if p.otherAccount > 0 { s += " \(counted(p.otherAccount, "was", "were")) on another account in the backup: written without their old account's error marks and Remote Control ids." }
        return s
    }

    // MARK: Stays as it is, Sidebar

    private var staysCard: some View {
        SCard(title: "Stays as it is", info: "Restore only adds what is missing. The account, the sign-ins and claude.ai are not part of it; a file that is here (MCP settings, settings.json, a task file) is built not to be replaced or merged into.") {
            if imp, plan?.isMove == true {
                // (as the Import page says it for a move)
                SRow(label: "Account", first: true) { FlowValue("\(name) keeps the accounts it has; the import doesn't change them") }
                SRow(label: "Sign-ins") { FlowValue("Never travel: sign in again on this Mac") }
            } else {
                SRow(label: "Account", first: true) { FlowValue("\(name) stays on \(inUse): a switch changes that") }
                SRow(label: "Sign-ins") { FlowValue(imp ? "Never in an export, never written" : "Never in a backup, never written") }
            }
            SRow(label: "MCP") { FlowValue(imp ? "Yours stay; the file's are added only if none is here and you pick Add them"
                                          : "Not in this Mac's backups: the window's MCP settings travel only in the encrypted export. Yours stay as they are") }
            SRow(label: "settings.json") { FlowValue("Yours stay; one is added only if none is here and you pick Add them") }
            SRow(label: "Scheduled tasks") { FlowValue(imp ? "A task file that is here stays as it is; the file's tasks come only if you picked Add them, paused" : "A task file that is there stays as it is; only a missing one comes back") }
            SRow(label: "claude.ai") { FlowValue("Chats and Projects") }
        }
    }

    private var sidebarCard: some View {
        SCard(title: "Sidebar", info: "The window keeps its sidebar's groups, order and pins per account, and claude.ai syncs them. The backup has the window's own records of them. Restored sessions come back ungrouped; one Return in a helper session puts them in their groups and pins them again, with the app's own sidebar tools.") {
            SRow(label: "Arrangement", first: true, stacked: true) { FlowValue(arrangementWords) }
            SRow(label: "Window's cache", stacked: true) { FlowValue("off: claude.ai's copy wins at sign-in") }
        }
    }

    private var arrangementWords: String {
        guard plan != nil else { return "counting…" }
        if imp { return v.importArrangement }
        guard let p = v.sidebar, !p.isEmpty else {
            return (plan?.entries ?? 0) > 0 ? "Nothing to arrange: none of the restored sessions sat in a group or was pinned" : "Nothing to arrange: no session comes back"
        }
        var what: [String] = []
        if p.filed > 0 { what.append("\(counted(p.filed, "session goes", "sessions go")) back in \(counted(p.groups, "group", "groups"))") }
        if p.pinned > 0 { what.append("\(counted(p.pinned, "session is", "sessions are")) pinned again") }
        return "From the backup's sidebar records: \(what.joined(separator: "; ")). One Return in the helper session."
    }

    // MARK: Steps

    private func state(_ i: Int) -> FlowStepState {
        switch v.phase {
        case .ready: return .pending
        case .undone: return .done                                   // what the Undo did, as done steps
        case .closing: return i == 1 ? .now : .pending
        case .writing, .undoing: return i == 1 ? .done : i == 2 ? .now : .pending
        case .sidebar: return i < 3 ? .done : v.sidebarMissed ? .failed : .waiting
        case .done: return i == 3 && v.sidebar?.isEmpty == false && !v.sidebarOpened ? .waiting : .done
        case .stopped: return i == 1 ? .done : i == 2 ? .waiting : .pending
        case .left: return i == 1 ? .done : .pending                // what is back stays; nothing more comes
        case .failed: return i == 1 ? .failed : .pending
        }
    }

    private var stepsCard: some View {
        let w = v.window
        let back = v.receipt?.back ?? 0
        let undoneNow = v.phase == .undone
        // after an Undo the plan is the old one (or none): the receipt says whether window files were among what it took away
        // (an Undo under way, too: its steps are the receipt's, not the preview's)
        // (the runner knows when its own Undo closed the window for a re-point or shared files too: RestoreRunner.undo)
        let needsWindow = undoneNow || undoMode ? (v.undoClosesWindow ?? v.receipt?.inWindow ?? true) : (plan.map { _ in v.closesWindow } ?? true)
        // the window opens at the end when it was closed, or for the sidebar step (RestoreRunner.finish); otherwise it isn't touched
        let opens = needsWindow || (v.sidebar != nil && v.hasWindow)
        // (the window closes only for a picked folder: that session's Code-tab entry changes)
        let forPicks = !undoneNow && !(plan?.windowNeeded ?? true) && v.windowForPicks
        let verb = imp ? "added" : "put back"
        let grown = v.receipt?.changedCount ?? 0
        return SCard(title: "Steps", info: "What \(imp ? "importing" : "restoring") does, in order. A receipt in cl_audit's folder keeps what was \(verb) as it goes: if the Mac stops, cl_audit offers to finish it, and Undo this \(imp ? "import" : "restore") is meant to take that back; it may not bring everything back.") {
            VStack(alignment: .leading, spacing: 0) {
                step(1, needsWindow ? (state(1) == .done ? "\(w) closed" : "\(w) closes") : "The window stays as it is",
                     forPicks ? "Only that window, for about half a minute (a picked folder changes the session's Code-tab entry)."
                     : needsWindow ? "Only that window, for about half a minute; your other Claude windows stay open."
                                 : "Nothing in the window \(imp ? "comes in" : "comes back"), so it needn't close.")
                step(2, undoMode ? "What it \(verb) is taken away" : undoneNow ? "What it \(verb) was taken away"
                        : v.phase == .left ? "What it \(verb) stays as it is"
                        : state(2) == .done ? (imp ? "What's listed was added" : "What's listed came back") : (imp ? "What's listed is added" : "What's listed comes back"),
                     undoMode ? "Each file is checked against its receipt line first; one that changed since stays."
                     : undoneNow ? (imp ? (ImportWords.counts(sessions: v.receipt?.sessionsAdded ?? 0, entries: v.receipt?.entriesAdded ?? 0).map { "\($0) taken away. " } ?? "") : "")
                                    + "Each file was checked against its receipt line first; one that changed since stayed."
                     : state(2) == .done && grown > 0
                        ? (imp ? "\(grown) grown on both sides: \(name)'s copy stayed as it was." : "\(grown) changed since stayed as they were.")
                        : "Merged by the rules on the left; nothing overwritten.",
                     check: stepTwoCheck(back))
                step(3, undoMode ? (needsWindow ? "The window opens again" : "The window stays as it is")
                        : undoneNow ? (needsWindow ? "The window is open again" : "The window stayed as it was")
                        : !opens ? "The window stays as it is"
                        : state(3) == .done ? "The window is open; the sidebar, as before" : "The window opens; the sidebar, as before",
                     undoMode ? "Only what the receipt names was taken back; anything changed since stays."
                     : undoneNow ? ""            // (step 2 has said what was taken away: nothing is repeated here)
                     : v.sidebar?.isEmpty == false ? "Press Return in the session that opens, so the sidebar is arranged as before." : "Nothing to arrange.")
            }
            keys.padding(.top, 8)
            if let line = statusLine { SRowLine(text: line, color: { if case .failed = v.phase { return face.danger }; return nil }()) }
            if !footnote.isEmpty { SRowLine(text: footnote).padding(.top, 8) }
        }
    }

    private var footnote: String {
        switch v.phase {
        case .ready: return "It keeps a receipt as it goes: if the Mac stops, the next start of cl_audit offers to finish it first."
        case .done, .sidebar: return imp ? "Undo this import is meant to take back what it added; it may not bring everything back. Undo last import, under \(name)'s Sessions, does the same later."
                                          : "Undo this restore is meant to take back what it put back; it may not bring everything back."
        default: return ""
        }
    }

    private func stepTwoCheck(_ back: Int) -> DisplayWords? {
        // an import's sessions and entries are named each, never both called "sessions"; files are files
        let r = v.receipt
        let added = imp ? (ImportWords.counts(sessions: r?.sessionsAdded ?? 0, entries: r?.entriesAdded ?? 0) ?? "\(back) \(back == 1 ? "file" : "files")") : "\(back)"
        switch v.phase {
        case .writing: return DisplayWords(text: "\(v.progress.done) of \(v.progress.total)\(imp ? " files" : "") · nothing overwritten", tone: .mint)
        // (short: a display never wraps, and one wider than the column pushes its card out of it; "nothing overwritten" is said above)
        case .done, .sidebar: return DisplayWords(text: imp ? "\(added) added ✓" : "\(back) back · 0 overwritten ✓", tone: .ok)
        case .stopped: return DisplayWords(text: imp ? "\(back) \(back == 1 ? "file" : "files") added · kept" : "\(back) back · kept", tone: .amber)
        case .left: return DisplayWords(text: "left as it is · nothing undone", tone: .normal)
        case .undone:
            let taken = r?.back ?? 0
            return DisplayWords(text: imp ? "\(taken) \(taken == 1 ? "file" : "files") taken away ✓" : "\(taken) taken away ✓", tone: .ok)
        default: return nil
        }
    }

    private var statusLine: String? {
        switch v.phase {
        case .failed(let why): return why
        case .stopped(let why): return v.note == nil || v.note == why ? why : "\(why) \(v.note ?? "")"
        default: return v.note
        }
    }

    @ViewBuilder private var keys: some View {
        HStack(spacing: 10) {
            switch v.phase {
            case .ready, .failed:
                Button("Back") { actions.back() }.buttonStyle(.plain).foregroundStyle(face.muted)
                Spacer(minLength: 6)
                restoreKey
            case .closing, .writing, .undoing:
                Button("Cancel") { actions.cancel() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true)).disabled(v.phase != .closing)
                Spacer(minLength: 6)
                Text(v.phase == .closing ? "closing the window…" : v.phase == .undoing ? "taking back…" : imp ? "importing…" : "restoring…").font(.system(size: 12)).foregroundStyle(face.caution)
            case .sidebar:
                Spacer(minLength: 6)
                Button(v.sidebarOpened ? "Open it again" : "Open the session") { actions.arrangeSidebar() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
                Button("Done") { actions.finishPage() }.buttonStyle(.pill(FaceTheme.ledOn, compact: true))
            case .done:
                if v.sidebar?.isEmpty == false, !v.sidebarOpened {
                    Spacer(minLength: 6)
                    Button("Arrange the sidebar") { actions.arrangeSidebar() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
                }
            case .stopped, .undone, .left:
                EmptyView()
            }
        }
    }

    private var restoreKey: some View {
        let ok = plan != nil && plan?.refusal == nil && count > 0 && v.notYet == nil
        let needsWindow = plan.map { _ in v.closesWindow } ?? true
        let verb = imp ? "import" : "restore"
        return Button(plan == nil ? "Counting…" : count == 0 && plan?.refusal == nil ? "Nothing to \(verb)" : needsWindow ? "Close and \(verb) \(count)" : "\(verb.capitalized) \(count)") { consent = ConsentRequest(flow: flow) { actions.start() } }
            .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).disabled(!ok)
    }

    // MARK: Not yet: one thing first

    private var firstCard: some View {
        let nyt = v.notYet
        return SCard(title: "First", info: "A restore waits for what is under way: a restore that stopped half way, another backup, export, restore, import, move or switch, and claude-transplant while it moves sessions. Nothing is written until then.") {
            if let nyt { FirstThingRow(first: nyt) }
            HStack(spacing: 10) {
                Button("Back") { actions.back() }.buttonStyle(.plain).foregroundStyle(face.muted)
                Spacer(minLength: 6)
                restoreKey
            }
            .padding(.top, 8)
            SRowLine(text: "One restore, import or move at a time, and none while claude-transplant is moving sessions.")
        }
    }

    private func step(_ i: Int, _ title: String, _ detail: String, check: DisplayWords? = nil) -> some View {
        FlowStep(number: i, state: state(i), title: title, detail: detail, check: check)
    }
}
