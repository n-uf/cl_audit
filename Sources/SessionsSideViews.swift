// SessionsSideViews: what the pages' rows for a moved session's side files say (SessionsSide.swift), and what a choice there does. The
// rows, SideRows (Import of a move, Restore of its backup) and SideExportRow (Export ▸ Move to another Mac), are audit_ui's (SideRows.swift).

import audit_ui
import Foundation

extension SideRows {
    init(runner: RestoreRunner, undone: Bool = false, choose: ((SideFiles.Kinds) -> Void)? = nil) {
        self.init(live: LiveValue([runner]) { Self.value(runner, undone: undone, chooses: choose != nil) }, choose: choose.map { choose in { id, add in
            var k = runner.sideKinds
            if let kind = Kind(rawValue: id) { k[keyPath: kind.path] = add }
            choose(k)
        } })
    }

    /// The kinds a file can carry.
    private enum Kind: String {
        case tasks, plans, history, trust, mcp, rewind
        var path: WritableKeyPath<SideFiles.Kinds, Bool> {
            switch self {
            case .tasks: return \.tasks
            case .plans: return \.plans
            case .history: return \.history
            case .trust: return \.trust
            case .mcp: return \.mcp
            case .rewind: return \.rewind
            }
        }
    }

    private static func value(_ runner: RestoreRunner, undone: Bool, chooses: Bool) -> SideValue? {
        guard let p = runner.sidePlan else { return nil }
        let k = runner.sideKinds
        let ran = runner.phase == .done || runner.phase == .sidebar || runner.phase == .undone
        // once it ran: what was written and what waits for a folder, kind by kind (not what was planned)
        let r = ran ? runner.sided : nil
        let gone = undone || r?.undone != nil
        let waits = r?.waiting.filter { $0.pick == nil } ?? []
        let waitLines = waits.reduce(0) { $0 + $1.historyLines }
        let waitTrust = Set(waits.flatMap { $0.trust.filter { $0.trusted || !$0.allowedTools.isEmpty }.map(\.key) }).count

        /// A row's words once the import ran: nil before (the plan's words show), "left out" for a kind that was off.
        func done(_ on: Bool, _ words: String?) -> String? {
            guard ran else { return nil }
            if !on { return "left out" }
            if undone || runner.sided?.undone != nil { return "were added, then taken away by Undo" }
            return words ?? "none added"
        }
        var kinds: [SideValue.Kind] = []
        func row(_ kind: Kind, _ label: String, _ words: String, info: String? = nil) {
            kinds.append(.init(id: kind.rawValue, row: ComingValue(label: label, info: info, parts: [.value(words)]
                + (chooses && runner.phase == .ready ? [.choice(leave: "Leave them out", add: "Add them", adding: k[keyPath: kind.path])] : []))))
        }
        if p.taskLists > 0 {
            row(.tasks, "Task lists", done(k.tasks, r.map { SideWords.after($0.written.taskLists, "task list", "task lists") }) ?? SideWords.row(p.taskLists, "task list", "task lists", bytes: p.taskBytes, on: k.tasks))
        }
        if p.plans > 0 {
            row(.plans, "Plans", done(k.plans, r.map { SideWords.after($0.written.plans, "plan", "plans") }) ?? SideWords.row(p.plans, "plan", "plans", bytes: p.planBytes, on: k.plans))
        }
        if p.historyLines > 0 {
            row(.history, "Prompt history", done(k.history, r.map { SideWords.after($0.written.historyLines, "typed prompt", "typed prompts", waiting: waitLines) })
                ?? SideWords.row(p.historyLines, "typed prompt", "typed prompts", bytes: p.historyBytes + p.pasteBytes, on: k.history) + (p.pastes > 0 ? " · \(SideWords.n(p.pastes, "pasted text", "pasted texts"))" : ""),
                info: "What was typed in these sessions, for the up-arrow in their project. It is added at the end of Claude Code's prompt history file for this profile, each prompt pointed at the session's folder on this Mac, the way Claude Code adds its own so nothing collides, and only while Claude Code isn't running for this profile and its Claude window is closed. A prompt already there isn't added twice. A session whose folder isn't here yet gets its prompts when you pick its folder.")
        }
        if p.trust > 0 {
            row(.trust, "Trust", done(k.trust, r.map { SideWords.after($0.written.trust, "folder", "folders", waiting: waitTrust) })
                ?? SideWords.n(p.trust, "folder", "folders") + ": " + (k.trust ? "trust and allowed tools added where a folder has none" : "left out (Claude Code asks again)")
                   + (p.tools.isEmpty ? "" : " · allowed tools: " + p.tools.prefix(6).joined(separator: ", ") + (p.tools.count > 6 ? " and \(p.tools.count - 6) more" : "")),
                info: "Each project folder's trust and allowed tools from the old Mac. cl_audit adds that folder's entry to Claude Code's settings file for this profile only when it has none (an entry already there wins), changing nothing else in the file, the way Claude Code writes it so nothing collides, and only while Claude Code isn't running here and the window is closed. Never for the top of the disk, /Users or your home folder. Undo takes the entry back while it is still as written.")
        }
        if p.mcpServers > 0 {
            row(.mcp, "Project MCP servers", done(k.mcp, r.map { SideWords.after($0.written.mcp, "folder's servers", "folders' servers") })
                ?? SideWords.n(p.mcpServers, "server", "servers") + ": " + (k.mcp ? "added with the folder's trust" : "left out"),
                info: "MCP servers a project folder kept in Claude Code's settings (what each runs, with the settings each one needs). Like the window's MCP settings, they are left out unless you add them, and then only with that folder's trust, where it has no entry yet.")
        }
        if p.rewindFiles > 0 {
            row(.rewind, "Rewind", done(k.rewind, r.map { SideWords.after($0.written.rewind, "copy", "copies") }) ?? SideWords.row(p.rewindFiles, "copy", "copies", bytes: p.rewindBytes, on: k.rewind),
                info: "Rewind's copies of the files these sessions edited, so Rewind can put them back. Its saved paths are pointed at the folder you pick on this Mac, like the rest of the session.")
        } else if p.rewindOnOldMac > 0 {
            kinds.append(.init(id: "no-rewind", row: ComingValue(label: "Rewind", parts: [.value("not in the file (\(SideWords.size(p.rewindOnOldMac)) on the old Mac): Rewind starts empty for these sessions")])))
        }
        var notes: [SideValue.Note] = []
        if !p.hits.isEmpty {
            notes.append(.init("Keys found on the old Mac: " + p.hits.prefix(4).map { "\($0.what) (\($0.kinds.map(\.words).joined(separator: ", ")))" + ($0.kept ? "" : ": that part is left out") }.joined(separator: "; ")
                               + (p.hits.count > 4 ? "; and \(p.hits.count - 4) more" : "") + ".", caution: true))
        }
        notes += p.leftOut.prefix(4).map { .init($0) }
        if p.leftOut.count > 4 { notes.append(.init("…and \(p.leftOut.count - 4) more left out.")) }
        if gone, r != nil { notes.append(.init("The side files were added, then taken away by Undo.")) }
        if ran, let note = runner.sideNote { notes.append(.init(note, caution: true)) }
        return SideValue(kinds: kinds, notes: notes)
    }
}

extension SideExportRow {
    init(preview: SideFiles.Preview?, kinds: SideFiles.Kinds, counting: Bool = false, rewind: ((Bool) -> Void)? = nil) {
        var files: [ComingValue.Part] = [.value(counting || preview == nil ? "counting…" : SideWords.carried(preview!, kinds: kinds))]
        if let note = preview?.configNote, kinds.trust { files.append(.small(note)) }
        files += (preview?.leftOut ?? []).prefix(3).map { .small($0) }
        let offers = rewind != nil && (preview?.rewindFiles ?? 0) > 0
        self.init(
            files: ComingValue(label: "Side files", info: "What each moved session keeps beside its conversation: its task list, its plan, the prompts typed in it (the up-arrow history, with pasted text) and its project folder's trust and allowed tools, with the folder's MCP servers (left out on the new Mac until added there). They go into the encrypted disk image only. \(SideWords.notCarried)", parts: files),
            rewind: ComingValue(label: "Rewind", info: "Rewind's copies of the files these sessions edited, so Rewind works on the new Mac. They can be hundreds of MB, so a move leaves them out unless you include them; they go into the encrypted disk image only, and Rewind's saved paths are pointed at the folder you pick on the new Mac.",
                                parts: [.value(preview.map { SideWords.rewind($0, on: kinds.rewind) } ?? "counting…")]
                                    + (offers ? [.choice(leave: "Leave them out", add: "Include them", adding: kinds.rewind)] : [])),
            setRewind: rewind)
    }
}
