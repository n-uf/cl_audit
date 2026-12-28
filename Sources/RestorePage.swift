// RestorePage: the app's side of restoring a backup of a profile's sessions (Settings ▸ a profile ▸ Sessions ▸ Restore…): what the page
// shows of the run (RestoreRunner.swift runs it, SessionsRestore.swift writes the files), and what its keys do. The page is audit_ui's
// (RestorePage.swift); an import shows there too, once it runs (ImportPage.swift).

import AddressPrivacy
import audit_ui
import Foundation

extension RestorePage {
    init(entry: AccountEntry, key: RestoreKey, model: SettingsModel, runner: RestoreRunner, width: CGFloat = 980) {
        var actions = RestoreActions()
        actions.refresh = { runner.refresh() }
        actions.start = { runner.start() }
        actions.cancel = { runner.cancel() }
        actions.stop = { runner.stop() }
        actions.undo = { runner.undo() }
        actions.leaveAsIs = { runner.leaveAsIs() }
        actions.arrangeSidebar = { runner.arrangeSidebar() }
        actions.finishPage = { runner.finishPage() }
        actions.keepForDays = { runner.keepForDays($0) }
        actions.back = { model.selection = entry.id }
        self.init(
            // (it names the account in use and the backup's: drawn again when Show emails changes)
            live: LiveValue([model, runner, AddressPrivacy.shared]) { RestoreValue(entry, runner, addMemory: key.addMemory) }, id: key.id, actions: actions,
            rows: RestoreRows(setup: { SetupRow(entry: entry, runner: runner, imported: false, choose: { runner.setSetup($0) }) },
                              mcp: { McpRow(entry: entry, runner: runner, imported: false, choose: { runner.setConfig($0) }) },
                              tasks: { TasksRow(entry: entry, runner: runner) }),
            importing: { ImportHappens(entry: entry, runner: runner, addMemory: key.addMemory) }, consent: .audit, width: width)
    }
}

extension RestoreValue {
    /// The run as it is now (RestoreRunner), for the profile it writes into.
    @preconcurrency @MainActor init(_ entry: AccountEntry, _ runner: RestoreRunner, addMemory: Bool) {
        self.init()
        phase = Phase(runner.phase)
        name = entry.name.isEmpty ? "this profile" : entry.name
        inUse = AccountNames.short(entry.seat?.email ?? "its account")
        folder = entry.configDir; window = entry.windowWordsCap; windowData = entry.windowDataWords
        usualApp = entry.desktop == .standard; hasWindow = entry.claudeWindow
        isImport = runner.isImport
        file = runner.importFile ?? "a file"
        backup = runner.manifest.map { SessionsBackup.title($0, target: RestoreRunner.targetWord($0, for: entry)) } ?? "a backup"
        if case .beforeSwitch? = runner.manifest?.kind { fromSwitch = true }
        plan = runner.plan.map { Plan($0, folder: entry.configDir, imported: runner.isImport) }
        receipt = runner.receipt.map { Receipt($0) }
        notYet = runner.notYet.map { FirstThing(title: $0.title, words: $0.words) }
        progress = runner.progress
        undoing = runner.undoing
        closesWindow = runner.closesWindow; windowForPicks = runner.windowForPicks; undoClosesWindow = runner.undoClosesWindow
        let arranges = runner.receipt?.sidebar ?? runner.plan?.sidebar
        sidebar = arranges.map { Sidebar($0) }
        importArrangement = ImportWords.arrangement(arranges, hasEntries: runner.plan?.entries.isEmpty == false)
        sidebarOpened = runner.sidebarOpened; sidebarMissed = runner.sidebarMissed
        canLeave = runner.canLeave
        note = runner.note; keepFailed = runner.keepFailed
        self.addMemory = addMemory
    }
}

extension RestoreValue.Phase {
    init(_ p: RestoreRunner.Phase) {
        switch p {
        case .ready: self = .ready
        case .closing: self = .closing
        case .writing: self = .writing
        case .undoing: self = .undoing
        case .sidebar: self = .sidebar
        case .done: self = .done
        case .stopped(let why): self = .stopped(why)
        case .failed(let why): self = .failed(why)
        case .undone: self = .undone
        case .left: self = .left
        }
    }
}

extension RestoreValue.Plan {
    init(_ p: SessionsRestore.Plan, folder: String, imported: Bool) {
        self.init()
        refusal = p.refusal; count = p.count; isMove = p.isMove; windowNeeded = p.windowNeeded
        entries = p.entries.count; transcripts = p.transcripts.count; otherFiles = p.files.count
        tasksFile = !p.tasks.isEmpty; prompts = p.taskPrompts.count; mcpSettings = !p.configPieces.isEmpty
        folderFiles = SessionsRestore.folderFilesWords(p)
        backEntries = p.backEntries; backTranscripts = p.backTranscripts
        madeAfter = p.madeAfter; madeAfterHere = p.madeAfterHere
        otherAccount = p.otherAccount; deletedSince = p.deletedSince.count
        changed = p.changed; inUse = p.inUse; partial = p.partial; taskSessions = p.taskSessions; memoryFiles = p.memoryFiles
        if p.showsWouldDelete { wouldDelete = p.wouldDeleteWords }
        wouldDeleteInfo = p.retention.wouldDeleteInfo(file: tilde(CodeCleanup.file(folder)), comes: imported ? "comes in" : "comes back")
        canKeepLonger = p.canKeepLonger
        notes = p.notes
    }
}

extension RestoreValue.Receipt {
    init(_ r: SessionsRestore.Receipt) {
        self.init()
        back = r.back; planned = r.planned
        changed = r.changed; inUse = r.inUse
        changedCount = r.changedCount; inUseCount = r.inUseCount; partialCount = r.partialCount; deletedCount = r.deletedCount; unchecked = r.unchecked
        undone = r.undone != nil; undoLeft = r.undoLeft
        sessionsAdded = r.sessionsAdded; entriesAdded = r.entriesAdded
        inWindow = r.steps.contains { $0.inWindow }
    }
}

extension RestoreValue.Sidebar {
    init(_ p: SidebarPlan) {
        self.init()
        filed = p.filed; groups = p.groups.count; pinned = p.pinned.count; isEmpty = p.isEmpty
    }
}

// (what stands beside a profile's tile while a restore of it runs, or one stopped half way, is SwitchView.swift's to say)
