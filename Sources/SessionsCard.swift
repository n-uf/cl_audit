// SessionsCard: Settings ▸ a profile ▸ Sessions (after the Claude Code card), the app's side. What is kept here (Claude Code's
// transcripts, the Claude window's entries), how long Claude Code keeps its own, and the backups of the profile's
// sessions (SessionsBackup.swift): made by Back up now (up to 26.11.13 also by each switch that moved them), listed here,
// deleted here. A switch of 26.11.13 or earlier that stopped half way is said once, with where it left the sessions.
// Restore… opens the Restore page (RestorePage.swift): a preview first, nothing written until the key is pressed. Where
// backups go and how many are kept: General. Export… (ExportPage.swift) makes the sessions one file for another Mac or for
// keeping; Import… (ImportPage.swift) restores such a file, and Undo last import takes back what the last one added.
// The card itself is audit_ui's (SessionsCard.swift).

import AddressPrivacy
import AppKit
import audit_ui
import Combine

/// What the card has counted and listed, and is busy with, while it shows.
final class SessionsCardState: ObservableObject {
    @Published var kept: SessionsBackup.Kept?                  // nil: still counting
    @Published var backups: [SessionsCard.Listed] = []
    @Published var targets: [String: String] = [:]             // backup id → the account its switch went to, by address (shortened when drawn: `title`)
    /// A switch that stopped half way, not dismissed yet: said, with where its sessions are and Undo it.
    @Published var oldSwitch: SwitchReceipt?
    @Published var retention = Retention()                     // what Claude Code's clean-up does
    @Published var keepProblem: String?
    @Published var working = false
    @Published var problem: String?
    @Published var lastImport: SessionsRestore.Receipt?        // the last import that wasn't undone: Undo last import
    @Published var carriedImport = false                       // an import the default-profile move carried to the usual app
    @Published var exportWords = "Never exported. A file for another Mac or for keeping."
    /// Imported sessions whose folder isn't on this Mac, and the last re-point (Pick folder…, Undo).
    let repoint = RepointRunner()
    private var repointChanges: AnyCancellable?

    init() { repointChanges = repoint.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() } }

    // MARK: doing things, off the main thread

    @MainActor func load(_ e: AccountEntry) async {
        let place = BackupPrefs.placeURL
        let src = SessionsBackup.Source(e)
        kept = SessionsBackup.KeptCache.get(e.id)
        lastImport = await Task.detached(priority: .utility) { SessionsRestore.lastImport(of: e.id) }.value
        carriedImport = await Task.detached(priority: .utility) {
            SessionsRestore.headers().contains { $0.profile == e.id && $0.importedFrom != nil && $0.finished != nil && $0.undone == nil && SessionsRestore.carriedOver($0) }
        }.value
        exportWords = ExportPrefs.words(profile: e.id)
        repoint.load(e)
        let (list, tg, d) = await Task.detached(priority: .utility) { () -> ([SessionsCard.Listed], [String: String], Retention) in
            SessionsImport.sweep(place: place)                 // unpacking and export folders a stopped run left (a day old)
            SessionsRestore.prune(profile: e.id)               // old receipts of finished restores
            let here = SessionsBackup.list(profile: e.id, place: place).map { SessionsCard.Listed(m: $0, place: nil) }
            // backups a receipt names in another place (General ▸ Backups was changed since): listed too, with their place
            let more = SessionsBackup.elsewhere(profile: e.id, place: place).map { SessionsCard.Listed(m: $0.manifest, place: $0.place) }
            let list = (here + more).sorted { $0.m.created != $1.m.created ? $0.m.created > $1.m.created : $0.id > $1.id }
            return (list, SessionsCard.targets(list.map(\.m), for: e), Retention.read(codeDir: e.configDir))
        }.value
        backups = list; targets = tg; retention = d; keepProblem = d.problem
        let unfinished = await Task.detached(priority: .utility) { SwitchEngine.unfinished(profile: e.id) }.value
        oldSwitch = unfinished.first { !SessionsCard.oldSwitchDismissed($0.id) }
        let k = await Task.detached(priority: .utility) { SessionsBackup.kept(src) }.value
        SessionsBackup.KeptCache.set(e.id, k)
        kept = k
    }

    @MainActor func setDays(_ d: Int, _ e: AccountEntry) {
        let dir = e.configDir
        keepProblem = nil
        Task {
            do {
                // read again: the number, and a skip note that the new value may have ended
                retention = try await Task.detached(priority: .utility) { try CodeCleanup.set(d, codeDir: dir); return Retention.read(codeDir: dir) }.value
            } catch { keepProblem = PlainWords.why(error) }               // the file was left as it was: the menu keeps what it showed
        }
    }

    /// Undo it: the receipt's own Undo, off the main thread, with the window closed.
    @MainActor func undoSwitch(_ e: AccountEntry) {
        guard let r = oldSwitch else { return }
        working = true; problem = nil
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try SwitchEngine.undoHolding(r.id, account: Account(e), windowClosed: { !ClaudeWindow.isOpen(Account(e)) }) }
            }.value
            working = false
            switch result {
            case .success(let done):
                // only partly undone: it stays on the card, saying what was left (Undo it again)
                oldSwitch = done.undone == nil ? done : nil
                if !done.problems.isEmpty { problem = PlainWords.stored(done.problems) }
            case .failure(let err): problem = PlainWords.why(err)
            }
        }
    }

    func leaveSwitch() {
        guard let s = oldSwitch, let words = try? SwitchEngine.leaveAsIs(s.id) else { return }
        oldSwitch = nil; problem = words
    }

    func notNow() {
        guard let s = oldSwitch else { return }
        SessionsCard.dismissOldSwitch(s.id); oldSwitch = nil
    }

    @MainActor func backUpNow(_ e: AccountEntry) {
        let src = SessionsBackup.Source(e), open = ClaudeWindow.isOpen(Account(e))
        working = true; problem = nil
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try SessionsBackup.manual(src, window: !open, windowClosed: { !ClaudeWindow.isOpen(Account(e)) }) }
            }.value
            if case .failure(let err) = result {
                var why = PlainWords.why(err)
                while why.hasSuffix(".") { why.removeLast() }
                problem = why.hasPrefix("The ") ? why : "The backup couldn't be made: " + why.prefix(1).lowercased() + why.dropFirst() + "."
            }
            working = false
            await load(e)
        }
    }

    @MainActor func delete(_ l: SessionsCard.Listed, _ e: AccountEntry) {
        let id = l.m.id, profile = e.id, place = l.folder
        problem = nil
        Task {
            let result = await Task.detached(priority: .utility) { Result { try SessionsBackup.delete(profile: profile, id: id, place: place) } }.value
            if case .failure(let err) = result { problem = PlainWords.why(err) }
            await load(e)
        }
    }
}

extension SessionsCard {
    /// One row: a backup, and where it is when a receipt names it in another place than General ▸ Backups' (nil: there). A
    /// backup id can be in both places, so the row's identity is both.
    struct Listed: Identifiable, Equatable {
        var m: SessionsBackup.Manifest
        var place: String?
        var id: String { m.id + "@" + (place ?? "") }
        /// Where it is: General ▸ Backups' folder, or the place a receipt named it in.
        var folder: URL { place.map { URL(fileURLWithPath: $0) } ?? BackupPrefs.placeURL }
    }

    init(entry: AccountEntry, model: SettingsModel) {
        let runner = model.runner(of: entry.id)
        func state(_ o: LiveOwner) -> SessionsCardState { o.object as! SessionsCardState }
        self.init(
            owner: LiveOwner(SessionsCardState()),
            // (a backup's title names the account its switch went to: drawn again when Show emails changes)
            live: LiveValue([model, BackupPrefs.shared, AddressPrivacy.shared, runner]) {},
            value: { Self.value(state($0), entry, model, runner) },
            actions: { o in
                let s = state(o)
                func listed(_ id: String) -> Listed? { s.backups.first { $0.id == id } }
                return SessionsActions(
                    load: { await s.load(entry) }, undoSwitch: { s.undoSwitch(entry) }, leaveSwitch: { s.leaveSwitch() }, notNow: { s.notNow() },
                    setKeepFor: { if let d = Int($0) { s.setDays(d, entry) } },
                    export: { model.showExport(entry.id) }, importFile: { model.showImport(entry.id) },
                    undoLastImport: { if let l = s.lastImport { model.showRestore(RestoreKey(profile: entry.id, backup: l.backup, place: l.backupPlace, resume: l.id)) } },
                    backUpNow: { s.backUpNow(entry) },
                    restore: { if let l = listed($0) { model.showRestore(RestoreKey(profile: entry.id, backup: l.m.id, place: l.folder.path)) } },
                    reveal: { if let l = listed($0) { NSWorkspace.shared.activateFileViewerSelecting([SessionsBackup.folder(profile: l.m.profile, place: l.folder).appendingPathComponent(l.m.id)]) } },
                    deleteWords: { listed($0).map { Self.deleteWords($0, held: s.targets[$0.m.id], profile: entry.id) } ?? "" },
                    delete: { if let l = listed($0) { s.delete(l, entry) } },
                    openGeneral: { model.selection = SettingsModel.dashboardID })
            },
            missingFolders: { MissingFoldersRow(entry: entry, runner: state($0).repoint) })
    }

    private static func value(_ s: SessionsCardState, _ entry: AccountEntry, _ model: SettingsModel, _ runner: SwitchRunner) -> SessionsValue {
        let name = entry.name.isEmpty ? "This profile" : entry.name, prefs = BackupPrefs.shared
        // A switch that stopped half way, to offer Undo it and Leave it as it is: never while that switch itself is still
        // running (the window closing, the move, the sign-in waited for): its receipt is open then, but nothing has stopped.
        // A sign-in again running meanwhile moves nothing: the stopped switch and its Undo stay.
        let stopped = showsStopped(s.oldSwitch, running: runner.isRunning, again: runner.goal?.again == true)
        let days = s.retention.menuDays                         // nil: settings.json's own value can't be told (counted as 30)
        var options = CodeCleanup.choices.map(\.days)
        if let days, !options.contains(days) { options.insert(days, at: 0) }          // set by hand in the file
        let keepFor: SessionsValue.KeepFor = s.retention.managed && s.retention.days != nil ? .managed("\(s.retention.days!) days, set by your organisation")
            : .menu(choices: options.map { ChoiceOption(id: String($0), title: CodeCleanup.words($0)) }, chosen: days.map(String.init) ?? "", title: CodeCleanup.words(days))
        return SessionsValue(
            name: name, plainName: entry.name, stopped: stopped.map { .init(words: oldSwitchWords($0, for: entry), stays: $0.closedWindow == true) },
            kept: keptWords(s), keptInfo: "What \(name) has on this Mac now: " + Retention.keptHereInfo, keepFor: keepFor,
            keepForInfo: Retention.keepForInfo(file: tilde(CodeCleanup.file(entry.configDir))), keepNote: s.retention.keepForNote, keepProblem: s.keepProblem,
            backups: s.backups.map { l in
                .init(id: l.id, title: title(l.m, held: s.targets[l.m.id]), summary: SessionsBackup.summary(l.m) + (l.place.map { " · in \(tilde($0))" } ?? ""))
            },
            place: prefs.placeWords, keepLast: prefs.last, keepDays: prefs.days, export: s.exportWords,
            lastImport: s.lastImport.map { l in
                SessionsBackup.tight("Last import \(SessionsBackup.dateWords(l.started)): ") + ((ImportWords.counts(sessions: l.sessionsAdded, entries: l.entriesAdded) ?? "nothing") + " added") + (l.importedFrom.map { " from \(($0 as NSString).deletingPathExtension)" } ?? "")
            },
            // an import into the old window's data, carried to the usual app by the default-profile move
            importNote: s.lastImport == nil && s.carriedImport ? DefaultProfile.importNote : nil,
            folders: !s.repoint.sessions.isEmpty || s.repoint.last != nil,
            // (the profile's Claude window open: it rewrites its entries from memory, so a copy now could be half way)
            working: s.working, switching: SwitchMarker.blocks(Account(entry)), windowOpen: ClaudeWindow.isOpen(Account(entry)), problem: s.problem,
            loadKey: entry.id + prefs.place + "\(model.switchChanges)", switchPhase: "\(runner.phase)")
    }

    private static func deleteWords(_ l: Listed, held: String?, profile: String) -> String {
        "\(title(l.m, held: held)): \(SessionsBackup.summary(l.m)). The sessions it was made from are not touched."
            + (SessionsRestore.finishedRestores(of: l.m.id, profile: profile, place: l.folder.path) > 0
               ? " A restore from it is finished: its receipt, which Undo this restore needs, goes with the backup, so that restore can't be undone afterwards." : "")
            + (SessionsRestore.halfUndoneRestores(of: l.m.id, profile: profile, place: l.folder.path) > 0
               ? " A restore from it is only partly undone (a running session held some of its transcripts): its receipt stays, and Undo can be tried again; it doesn't need the backup." : "")
    }

    static func showsStopped(_ s: SwitchReceipt?, running: Bool, again: Bool) -> SwitchReceipt? { running && !again ? nil : s }

    // MARK: Kept here

    private static func keptWords(_ s: SessionsCardState) -> String {
        guard let k = s.kept else { return "counting…" }
        var parts = ["\(k.transcripts) in Claude Code", "\(k.entries) in the Claude window" + (k.sidebar > 0 ? " (\(k.sidebar) in the sidebar)" : ""),
                     SessionsBackup.sizeWords(k.bytes)]
        if let o = k.oldest { parts.append(SessionsBackup.tight("since " + since(o))) }
        return parts.joined(separator: " · ") + ". " + s.retention.keptHereWords
    }

    private static func since(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.component(.year, from: d) == Calendar.current.component(.year, from: Date()) ? "d MMM" : "d MMM yyyy"
        return f.string(from: d)
    }

    // MARK: A switch that stopped

    /// A switch that moved sessions and stopped before Claude Code signed in as the new account (or a switch of 26.11.13 and
    /// earlier that stopped half way): some of the window's sessions sit under the account it went to (they show while
    /// the window is signed in to it), their originals set aside in cl_audit's own folder (switches/<id>/parked). Undo it
    /// puts them back from its receipt; the backup made before it is kept from pruning meanwhile.
    static func oldSwitchWords(_ r: SwitchReceipt, for e: AccountEntry) -> String {
        let to = ([e.seat] + e.standby.map(\.seat)).compactMap { $0 }.first { r.to.same($0) }?.email.map(AccountNames.short) ?? "the other account"
        let n = r.moved
        if r.partlyUndone != nil, r.left?.isEmpty == false { return SwitchRunner.partlyWords(r) }
        // a switch that closed the window keeps it closed until it is settled: the Claude app must not run on sessions that aren't linked
        let shows = r.closedWindow == true
            ? "the Claude window stays closed until you Undo it or Leave it as it is (or Claude Code signs in as \(to)). "
            : "\(n == 1 ? "it shows" : "they show") only while the window is signed in to \(to). "
        return "A switch on \(SessionsBackup.dateWords(r.started)) moved \(n) of the Claude window's \(n == 1 ? "sessions" : "sessions") to \(to) and stopped before Claude Code signed in as \(to): " + shows
            + "Undo it puts \(n == 1 ? "it" : "them") back under the account in use"
            + (r.backup != nil ? "; the backup made before it (in the list below) holds them as they were too." : ".")
    }

    private static let dismissedKey = "oldSwitchSeen"
    static func oldSwitchDismissed(_ id: String) -> Bool { (UserDefaults.standard.stringArray(forKey: dismissedKey) ?? []).contains(id) }
    static func dismissOldSwitch(_ id: String) {
        let d = UserDefaults.standard
        d.set(Array(Set((d.stringArray(forKey: dismissedKey) ?? []) + [id])), forKey: dismissedKey)
    }

    // MARK: Backups

    /// A backup's title as the setting names the account its switch went to now ("Before switch to ultra-2", or "… hidden
    /// address"): the address is kept in `targets` and shortened here, when a title is drawn.
    static func title(_ m: SessionsBackup.Manifest, held: String?) -> String {
        SessionsBackup.title(m, target: held.map(AccountNames.short))
    }

    /// For each switch's backup, the account that switch went to (the receipt names it by id; this profile knows both
    /// accounts' addresses): its address, "ultra-2@example.com". Not shortened here: this runs off the main thread, and the
    /// words follow Show emails as it is when they are drawn.
    nonisolated static func targets(_ list: [SessionsBackup.Manifest], for e: AccountEntry) -> [String: String] {
        var out: [String: String] = [:]
        let seats = [e.seat] + e.standby.map(\.seat)
        let emails = [e.seat?.email] + e.standby.map { $0.seat?.email ?? $0.email }
        for m in list {
            guard case .beforeSwitch(let rid) = m.kind, let r = SwitchEngine.store.load(rid),
                  let i = seats.firstIndex(where: { r.to.same($0) }), let email = emails[i] else { continue }
            out[m.id] = email
        }
        return out
    }
}
