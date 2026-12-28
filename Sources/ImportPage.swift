// ImportPage: the app's side of Settings ▸ a profile ▸ Sessions ▸ Import…: what the page shows of the file and of the run
// (ImportRunner.swift reads the file, SessionsImport.swift checks and unpacks it, SessionsRestore.swift writes), and what its keys do.
// The page is audit_ui's (ImportPage.swift, ImportHappens.swift).

import AddressPrivacy
import audit_ui
import Foundation

extension ImportWords {
    /// The Sidebar card's words for an import: the groups it will create are named (plain names only: letters, digits,
    /// spaces and a few marks, at most 40 characters; the file's own are cleaned before they get here).
    static func arrangement(_ p: SidebarPlan?, hasEntries: Bool) -> String {
        guard let p, !p.isEmpty else {
            return hasEntries ? "Nothing to arrange: none of the imported sessions sat in a group or was pinned" : "Nothing to arrange: no session comes in"
        }
        var what: [String] = []
        if p.filed > 0 {
            let names = p.groups.filter { !$0.sessions.isEmpty }.map { "“\($0.name)”" }.joined(separator: ", ")
            what.append("\(p.filed) \(p.filed == 1 ? "session goes" : "sessions go") in the \(p.groups.count == 1 ? "group" : "groups") the import creates: \(names)")
        }
        if !p.pinned.isEmpty { what.append("\(p.pinned.count) \(p.pinned.count == 1 ? "session is" : "sessions are") pinned") }
        return "From the file's sidebar records: \(what.joined(separator: "; ")). One Return in the helper session."
    }
}

/// What a choice in an import's What happens does (nil on a page that only shows them): memory files, Claude Code's setup, the window's
/// MCP settings, the scheduled tasks, a move's side files.
struct ImportChoices {
    let memory: (Bool) -> Void
    let setup: (Bool) -> Void
    let config: (Bool) -> Void
    let tasks: (Bool) -> Void
    let side: (SideFiles.Kinds) -> Void
}

extension ImportHappens {
    init(entry: AccountEntry, runner: RestoreRunner, addMemory: Bool, choices: ImportChoices? = nil) {
        func undone() -> Bool { runner.phase == .undone }
        // (it names the account in use: drawn again when Show emails changes)
        self.init(live: LiveValue([runner, AddressPrivacy.shared]) { RestoreValue(entry, runner, addMemory: addMemory) },
                  rows: ImportRows(setup: { SetupRow(entry: entry, runner: runner, imported: true, choose: choices?.setup) },
                                   mcp: { McpRow(entry: entry, runner: runner, imported: true, choose: choices?.config) },
                                   tasks: { TasksRow(entry: entry, runner: runner, choose: choices?.tasks) },
                                   folders: { FoldersRow(entry: entry, runner: runner, undone: undone()) },
                                   side: { SideRows(runner: runner, undone: undone(), choose: choices?.side) }),
                  memory: choices?.memory, keepForDays: { runner.keepForDays($0) })
    }
}

extension ImportPage {
    init(entry: AccountEntry, model: SettingsModel, runner: ImportRunner, width: CGFloat = 980) {
        /// The profile it goes into: the one chosen, else the page's.
        func target() -> AccountEntry { runner.intoEntry ?? entry }
        var actions = ImportActions()
        actions.refresh = { runner.refresh() }
        actions.leave = { runner.leave() }
        actions.chooseFile = { runner.chooseFile() }
        actions.cancelOpening = { runner.cancelOpening() }
        actions.open = { runner.password = $0; runner.open() }
        actions.setPart = { runner.setPart($0) }
        actions.setInto = { runner.setInto($0) }
        actions.setMakeProfiles = { runner.makeProfiles = $0 }
        actions.setTakeSettings = { runner.takeSettings = $0 }
        actions.applyMove = { runner.applyMove() }
        actions.undoMove = { runner.undoMove() }
        actions.commit = { runner.commit() }
        actions.back = { model.selection = entry.id }
        self.init(
            // (it names accounts: drawn again when Show emails changes)
            live: LiveValue([model, runner, AddressPrivacy.shared]) { ImportValue(target(), runner) }, id: entry.id, actions: actions,
            happens: {
                runner.counting.map { c in
                    ImportHappens(entry: target(), runner: c, addMemory: runner.addMemory, choices: ImportChoices(
                        memory: { runner.setMemory($0) }, setup: { runner.setSetup($0) }, config: { runner.setConfig($0) }, tasks: { runner.setTasks($0) },
                        side: { runner.setSide($0) }))
                }
            },
            running: {
                guard case .running(let key) = runner.phase, let e = runner.intoEntry else { return nil }
                return RestorePage(entry: e, key: key, model: model, runner: model.restoreRunner(key), width: width)
            },
            steps: { MoveSteps(model: model, runner: runner) }, consent: .audit, width: width)
    }
}

extension ImportValue {
    @preconcurrency @MainActor init(_ target: AccountEntry, _ runner: ImportRunner) {
        self.init()
        switch runner.phase {
        case .choose: phase = .choose
        case .password(let why): phase = .password(why: why)
        case .opening(let what): phase = .opening(what)
        case .refused(let why): phase = .refused(why)
        case .ready, .running: phase = .ready               // (running: the Restore page's own steps show, not this one)
        }
        name = target.name.isEmpty ? "this profile" : target.name
        inUse = AccountNames.short(target.seat?.email ?? "its account")
        window = target.windowWordsCap
        file = runner.fileWords; selection = runner.selection
        parts = runner.opened?.parts.map(\.name) ?? []; part = runner.partIndex
        profiles = runner.profiles.map { ChoiceOption(id: $0.id, title: $0.name.isEmpty ? $0.id : $0.name) }
        suggested = runner.suggestedInto.map { ChoiceOption(id: $0.id, title: $0.name) }
        isMove = runner.opened?.move == true
        move = runner.movePlan.map { Move($0, runner) }
        moved = runner.moved.flatMap { $0.undone == nil ? MoveWords.done($0) : nil }
        moveNote = runner.moveNote; moveBusy = runner.moveBusy
        makeProfiles = runner.makeProfiles; takeSettings = runner.takeSettings
        counted = runner.counting != nil
        refused = runner.plan?.refusal != nil; count = runner.plan?.count
        sessions = runner.sessionCount; entries = runner.entryCount
        windowNeeded = runner.plan?.windowNeeded; windowForPicks = runner.counting?.windowForPicks == true
        notYet = runner.notYet.map { FirstThing(title: $0.title, words: $0.words) }
        arrangement = ImportWords.arrangement(runner.plan?.sidebar, hasEntries: runner.entryCount > 0)
        canImport = runner.canImport; waitsForProfiles = runner.waitsForProfiles
        note = runner.note
        hasSteps = !runner.madeProfiles.isEmpty
        code = runner.checklist.map { CodeValue($0) }
    }
}

extension ImportValue.Move {
    @preconcurrency @MainActor init(_ p: SessionsMove.Plan, _ runner: ImportRunner) {
        self.init()
        profiles = MoveWords.profiles(p); profileNotes = MoveWords.profileNotes(p)
        makes = !p.create.isEmpty; takes = !p.takeable.isEmpty
        settings = MoveWords.settings(p, take: runner.takeSettings); settingLines = MoveWords.settingLines(p)
        key = MoveWords.key(p, take: runner.takeSettings, create: runner.makeProfiles)
        makeKey = MoveWords.key(p, take: runner.takeSettings, create: true)
    }
}

extension MoveSteps {
    init(model: SettingsModel, runner: ImportRunner) {
        // (its steps name the accounts to sign in to: drawn again when Show emails changes)
        self.init(live: LiveValue([model, runner, AddressPrivacy.shared]) {
            Value(made: runner.madeProfiles.map { m in
                Made(id: m.id, name: m.name, steps: MoveWords.steps(m, tasks: Self.tasks(m.id, model, runner)),
                     addsToDock: m.inDock && model.accounts.contains { $0.id == m.id && $0.enabled && $0.iconHidden })
            }, dockBusy: model.dockRestarting != nil, undoes: runner.isRunning, busy: runner.moveBusy, note: runner.moveNote)
        }, addToDock: { model.setUsageInDock($0, true) }, undo: { runner.undoMove() })
    }

    /// How many tasks this import added to the profile (paused): only the profile it is importing into knows yet.
    private static func tasks(_ id: String, _ model: SettingsModel, _ runner: ImportRunner) -> Int {
        guard case .running(let key) = runner.phase, key.profile == id else { return 0 }
        return model.restoreRunner(key).receipt?.tasksAddedCount ?? 0
    }
}
