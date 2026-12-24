// audit_ui · the pages' parts for a moved session's folder and code.
//
//   FoldersRow        Import (and Restore of an imported backup): the sessions whose folder isn't on this Mac, each with "Pick its folder on
//                     this Mac…"; the picks are re-pointed right after the import. Once it ran: what each re-point did.
//   CodeCard          Import of a move: the code checklist per project (clone source, path, branch, what wasn't pushed or committed on the
//                     old Mac) with the commands as text to copy. cl_audit never runs git on this Mac.
//   MissingFoldersRow Settings ▸ a profile ▸ Sessions: imported sessions whose folder isn't on this Mac, each with "Pick folder…", so the
//                     code can be cloned first and the session pointed at it afterwards. Undo takes back the last.
//
// What they list and what a pick does is the app's (Sources/SessionsRepointViews.swift).
import AppKit
import CLUI
import SwiftUI

/// A session whose folder isn't on this Mac.
public struct MovedSession: Equatable, Identifiable {
    public let id: String
    public let title: String
    /// "was in ~/code/atlas · worktree fix"
    public let was: String
    /// What pointing it at a folder did or will do ("→ ~/code/atlas: pointed there when it is imported"); nil: no folder picked.
    public var now: String?
    /// It was pointed there already.
    public var done: Bool
    public init(id: String, title: String, was: String, now: String? = nil, done: Bool = false) {
        self.id = id; self.title = title; self.was = was; self.now = now; self.done = done
    }
}

// MARK: - Import: Folder not here

public struct FoldersValue: Equatable {
    public var summary: String
    public var sessions: [MovedSession]
    /// "…and 12 more: pick them later …"; nil: all are listed.
    public var more: String?
    public var note: String?
    /// Before the run: a folder can be picked.
    public var picking: Bool
    public init(summary: String, sessions: [MovedSession], more: String?, note: String?, picking: Bool) {
        self.summary = summary; self.sessions = sessions; self.more = more; self.note = note; self.picking = picking
    }
}

public struct FoldersRow: View {
    @ObservedObject var live: LiveValue<FoldersValue>
    let pick: (_ session: String) -> Void
    let leave: (_ session: String) -> Void
    @Environment(\.face) private var face

    public init(live: LiveValue<FoldersValue>, pick: @escaping (_ session: String) -> Void, leave: @escaping (_ session: String) -> Void) {
        self.live = live; self.pick = pick; self.leave = leave
    }

    public var body: some View {
        let v = live.value
        SRow(label: "Folder not here", info: "Claude Code files a session under the folder it ran in, and the Code tab runs it there. A session whose folder isn't on this Mac (not cloned yet, or cloned somewhere else) is added anyway; pick where its folder is on this Mac and the session is pointed there right after the import: its saved chat moves to the folder named for the new place, the folder paths inside it and in its Code-tab entry are updated (nothing else changes), and a worktree that isn't here is dropped so it runs in the project folder. The profile's Claude window closes for a moment while an entry changes. Undo this import takes that back too (a session you have resumed since stays where it is, and Undo says so). You can also leave it and pick later, once the code is here, under the profile's Sessions.", stacked: true) {
            VStack(alignment: .leading, spacing: 6) {
                Text(v.summary).font(.system(size: 12.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(v.sessions) { item($0, picking: v.picking) }
                if let more = v.more { line(more) }
                if let note = v.note { line(note, face.caution) }
            }
        }
    }

    private func item(_ s: MovedSession, picking: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(s.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(face.text).lineLimit(1).truncationMode(.tail)
            line(s.was)
            if let now = s.now {
                line(now, face.soft)
                if !s.done, picking {
                    HStack(spacing: 8) {
                        Button("Change") { pick(s.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        Button("Leave it") { leave(s.id) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(face.muted).fixedSize()
                    }
                }
            } else if picking {
                Button("Pick folder") { pick(s.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Pick its folder on this Mac")
            }
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(face.text.opacity(0.05)))
    }

    private func line(_ s: String, _ color: Color? = nil) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Import: the code checklist

public struct CodeValue: Equatable {
    public struct Project: Equatable {
        public let name: String
        /// The first line says where it was; the others what to look at.
        public let lines: [String]
        /// To copy; none when there is nothing to run.
        public let commands: [String]
        /// Its folder is on this Mac.
        public let here: Bool
        public init(name: String, lines: [String], commands: [String], here: Bool) { self.name = name; self.lines = lines; self.commands = commands; self.here = here }
    }
    public let projects: [Project]
    public let notes: [String]
    /// When it was read on the old Mac.
    public let read: String
    public init(projects: [Project], notes: [String], read: String) { self.projects = projects; self.notes = notes; self.read = read }
}

public struct CodeCard: View {
    let value: CodeValue
    @Environment(\.face) private var face

    public init(value: CodeValue) { self.value = value }

    public var body: some View {
        SCard(title: "Code", info: "A move carries the sessions, not the code they ran in. On the old Mac, cl_audit read each project with read-only git: where to clone it from (any user name, password or token taken out of the address), the branch and latest commit, and how many commits weren't pushed and files weren't committed there. It travels only in the encrypted disk image. cl_audit never runs git on this Mac: the commands are here for you to copy. Clone first or after: once a folder is here, point its sessions at it (Pick folder…).") {
            if value.projects.isEmpty {
                SRow(label: "Projects", first: true, stacked: true) {
                    Text("none: the sessions named no folder").font(.system(size: 12.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(Array(value.projects.enumerated()), id: \.offset) { i, p in
                SRow(label: p.name, first: i == 0, stacked: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(p.lines.enumerated()), id: \.offset) { k, s in
                            Text(s).font(.system(size: k == 0 ? 12 : 11)).foregroundStyle(k == 0 ? face.soft : face.caution)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !p.commands.isEmpty {
                            commands(p.commands)
                            if !p.here {
                                Text("Clone it into the folder you picked, or pick the folder you cloned it to.").font(.system(size: 10.5)).foregroundStyle(face.muted)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
            ForEach(Array(value.notes.enumerated()), id: \.offset) { _, s in SRowLine(text: s, color: face.caution) }
            SRowLine(text: "Read on the old Mac on \(value.read). cl_audit runs nothing here: copy the commands into Terminal yourself.")
        }
    }

    private func commands(_ cmds: [String]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(cmds.enumerated()), id: \.offset) { _, c in
                    Text(c).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(face.text).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cmds.joined(separator: "\n"), forType: .string)
            }
            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            .help("Copies the commands; cl_audit doesn't run them")
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(face.text.opacity(0.05)))
    }
}

// MARK: - Sessions: imported sessions whose folder isn't here

public struct MissingFoldersValue: Equatable {
    public var sessions: [MovedSession]
    /// How many there are, listed or not.
    public var count: Int
    /// The last change, which Undo takes back; nil: none.
    public var last: String?
    public var busy: Bool
    public var note: String?
    public init(sessions: [MovedSession], count: Int, last: String?, busy: Bool, note: String?) {
        self.sessions = sessions; self.count = count; self.last = last; self.busy = busy; self.note = note
    }
}

public struct MissingFoldersRow: View {
    @ObservedObject var live: LiveValue<MissingFoldersValue>
    /// The profile whose sessions these are: read again when it is another one.
    let profile: String
    let load: () -> Void
    let pick: (_ session: String) -> Void
    let undo: () -> Void
    @Environment(\.face) private var face

    public init(live: LiveValue<MissingFoldersValue>, profile: String, load: @escaping () -> Void, pick: @escaping (_ session: String) -> Void,
                undo: @escaping () -> Void) {
        self.live = live; self.profile = profile; self.load = load; self.pick = pick; self.undo = undo
    }

    public var body: some View {
        let v = live.value
        VStack(alignment: .leading, spacing: 8) {
            if v.count == 0 {
                text("Every imported session's folder is on this Mac.")
            } else {
                text("\(v.count) imported \(v.count == 1 ? "session's folder isn't" : "sessions' folders aren't") on this Mac. Clone or copy the code first, then point each session at it.")
            }
            ForEach(v.sessions) { s in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(face.text).lineLimit(1).truncationMode(.tail)
                        Text(s.was).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Pick folder") { pick(s.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.busy)
                        .help("Pick its folder on this Mac")
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(face.text.opacity(0.05)))
            }
            if v.count > v.sessions.count { note("…and \(v.count - v.sessions.count) more.") }
            if let last = v.last {
                let undo = Button("Undo", action: undo).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(v.busy)
                let words = text(last)
                // (Undo beside the words when they have room, under them in a narrow column)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { undo; words.frame(minWidth: 300) }
                    VStack(alignment: .leading, spacing: 6) { words; undo }
                }
            }
            if v.busy { note("Working… the window closes only if a Code-tab entry changes.") }
            if let n = v.note { note(n, color: face.caution) }
        }
        .task(id: profile) { load() }
    }

    private func text(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func note(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}
