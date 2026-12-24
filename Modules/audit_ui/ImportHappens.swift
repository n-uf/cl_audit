// audit_ui · What happens, for an import: each row counted from the file against what is there. The Import page shows it before the run
// (ImportPage.swift), the Restore page once it runs (RestorePage.swift). What is counted is the app's (Sources/ImportPage.swift).
import CLUI
import SwiftUI

/// The rows of an import's What happens that follow a value of their own (`side`: a move's side files).
public struct ImportRows {
    let setup: () -> SetupRow
    let mcp: () -> McpRow
    let tasks: () -> TasksRow
    let folders: () -> FoldersRow
    let side: () -> SideRows
    public init(setup: @escaping () -> SetupRow, mcp: @escaping () -> McpRow, tasks: @escaping () -> TasksRow, folders: @escaping () -> FoldersRow,
                side: @escaping () -> SideRows) {
        self.setup = setup; self.mcp = mcp; self.tasks = tasks; self.folders = folders; self.side = side
    }
}

/// What an import does to the profile, counted from the file against what is there: in the preview, and the same rows once it runs.
public struct ImportHappens: View {
    @ObservedObject var live: LiveValue<RestoreValue>
    let rows: ImportRows
    /// Memory files of a file from elsewhere: nil on a page that only shows (the choice is made in the preview).
    let memory: ((Bool) -> Void)?
    let keepForDays: (Int) -> Void

    public init(live: LiveValue<RestoreValue>, rows: ImportRows, memory: ((Bool) -> Void)?, keepForDays: @escaping (Int) -> Void) {
        self.live = live; self.rows = rows; self.memory = memory; self.keepForDays = keepForDays
    }

    public var body: some View { ImportHappensCard(v: live.value, rows: rows, memory: memory, keepForDays: keepForDays) }
}

private struct ImportHappensCard: View {
    let v: RestoreValue
    let rows: ImportRows
    let memory: ((Bool) -> Void)?
    let keepForDays: (Int) -> Void
    @Environment(\.face) private var face

    private var name: String { v.name }
    /// After an Undo the card tells what the import had added, not what it will do.
    private var undone: Bool { v.phase == .undone }

    var body: some View {
        let r = v.receipt
        let p = v.plan
        SCard(title: undone ? "What the import had added" : "What happens", info: "Counted from the file against what is there now, by session id across every account folder of the window's Code-tab list (and transcripts by their path under \(v.folder)/projects). Import merges: it only adds what is missing, and it is built not to overwrite, delete or move anything that is there. Sessions that a scheduled task ran come only with their task.") {
            if let why = p?.refusal {
                SRow(label: "Refused", first: true, stacked: true) { Text(why).font(.system(size: 12.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
            } else if let p {
                let differ = (r?.changed ?? p.changed) + p.partial
                SRow(label: "New", first: true, stacked: true) {
                    FlowValue(p.transcripts == 0 && p.entries == 0
                          ? "none: everything in the file is here already"
                          : [p.transcripts == 0 ? nil : counted(p.transcripts, "session", "sessions"),
                             p.otherFiles == 0 ? nil : counted(p.otherFiles, "other file", "other files") + " with them",
                             p.entries == 0 ? nil : counted(p.entries, "Code-tab entry", "Code-tab entries")]
                            .compactMap { $0 }.joined(separator: " · ") + (undone ? ": were added to \(name), and taken away again" : ": added to \(name)"))
                }
                SRow(label: "Already here", stacked: true) {
                    // (a zero part is left out; both zero says so once)
                    FlowValue(ImportWords.counts(sessions: p.backTranscripts, entries: p.backEntries).map { "\($0) with the same content (or longer here): skipped" } ?? "none")
                }
                SRow(label: "Grown on both sides", info: "There, and different from the file's copy: both grew on, or the file's is longer than the one here. \(name)'s copy stays, as it is; the file's copy is only listed (built not to overwrite or complete it).", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(differ.isEmpty ? "none" : "\(differ.count): \(name)'s copy stays, listed")
                        if !differ.isEmpty { FlowNames(list: differ) }
                    }
                }
                SRow(label: "Code-tab entries", stacked: true) {
                    FlowValue(p.entries == 0 ? "none to add: the window stays as it is"
                          : undone ? "\(p.entries): were added to \(v.windowData) while it was closed, and taken away again"
                          : v.phase == .done || v.phase == .sidebar ? "\(p.entries): added to \(v.windowData) while it was closed"
                          : "\(p.entries): into \(v.windowData); \(v.usualApp ? "the usual Claude app" : "that window") closes and opens again")
                }
                if !undone, p.entries > 0 || !p.taskSessions.isEmpty {
                    SRowLine(text: whereWords(p))
                }
                rows.tasks()
                SRow(label: "Scheduled tasks' sessions", info: "A session that a scheduled task ran (the entry's scheduledTaskId) comes in with its task when the task is added. When the task isn't added, the session is left out, with its transcript and the files in its folder, and the task's name is listed.", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(p.taskSessions.isEmpty ? "none left out"
                              : p.taskSessions.count == 1 ? "1 session: left out with its transcript (its task isn't added)"
                              : "\(p.taskSessions.count) sessions: left out with their transcripts (their tasks aren't added)")
                        if !p.taskSessions.isEmpty { FlowNames(list: p.taskSessions) }
                    }
                }
                if !p.memoryFiles.isEmpty {
                    SRow(label: "Memory files", info: "Files a project keeps in its memory folder, which Claude Code loads into every session of that project. A move's file starts with them added, since they belong to the sessions it carries; from any other import file they are left out unless you add them (what a file says about where it came from can be forged, so it earns no trust). A file already there is never replaced either way.", stacked: true) {
                        VStack(alignment: .leading, spacing: 6) {
                            FlowValue(v.addMemory ? "\(p.memoryFiles.count): added with the sessions" : "\(p.memoryFiles.count): left out")
                            if let memory {
                                FlowMenu(text: v.addMemory ? "Add them" : "Leave them out") {
                                    Button("Leave them out") { memory(false) }
                                    Button("Add them") { memory(true) }
                                }
                            }
                            FlowNames(list: p.memoryFiles)
                        }
                    }
                }
                rows.setup()
                rows.mcp()
                rows.folders()
                rows.side()
                if !p.inUse.isEmpty {
                    SRow(label: "In use", stacked: true) { FlowValue("\(counted(p.inUse.count, "transcript", "transcripts")) a running Claude Code session holds: left alone, listed") }
                }
                if p.deletedSince > 0 {
                    SRow(label: "Deleted here", stacked: true) { FlowValue("\(p.deletedSince): the window deleted them here, so they stay deleted") }
                }
                if !undone, let wouldDelete = p.wouldDelete { SRow(label: "Would be deleted", info: p.wouldDeleteInfo, stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        FlowValue(wouldDelete)
                        if p.canKeepLonger, v.phase == .ready {
                            Button("Keep for 90 days") { keepForDays(90) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        }
                        if let f = v.keepFailed { Text(f).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
                    }
                } }
                ForEach(Array(p.notes.enumerated()), id: \.offset) { _, s in SRowLine(text: s, color: face.caution) }
            } else {
                SRow(label: "What happens", first: true, stacked: true) { FlowValue("counting…") }
            }
        }
    }

    private func whereWords(_ p: RestoreValue.Plan) -> String {
        let inUse = v.inUse
        if p.isMove {
            return "A move: each entry goes back into the folder of its own account, so it shows once you sign in there. "
                + (p.otherAccount > 0 ? "\(p.otherAccount) from an account \(name) doesn't have go into \(inUse)'s folder, without their old account's error marks and Remote Control ids." : "")
        }
        return "Entries go into \(v.windowData), in \(inUse)'s folder, where \(name) works now (open it from \(v.usualApp ? "the Dock or Applications" : "\(name)'s Dock icon")). The file's accounts are only fingerprints, so every entry is written as a switch would place it (the old account's error keys and Remote Control ids off)."
    }
}
