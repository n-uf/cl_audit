// ExportPage: the app's side of Settings ▸ a profile ▸ Sessions ▸ Export…: what the page shows of the run (ExportRunner.swift counts and
// makes the file, SessionsExport.swift writes it, ExportWords.swift words the numbers), and what its keys do. The page is audit_ui's
// (ExportPage.swift).

import AppKit
import audit_ui

extension ExportPage {
    init(entry: AccountEntry, model: SettingsModel, runner: ExportRunner, width: CGFloat = 980) {
        var actions = ExportActions()
        actions.refresh = { if runner.previews == nil, runner.phase == .preview { runner.refresh() } }
        actions.leave = { runner.leave() }
        actions.setFrom = { from in
            switch from {
            case .now: runner.source = .now
            case .all: runner.source = .all
            case .backup(let id):
                if let i = Int(id), runner.backups.indices.contains(i) { runner.source = .backup(id: runner.backups[i].m.id, place: runner.backups[i].place) }
            }
        }
        actions.movePreset = { runner.movePreset() }
        actions.notMove = { runner.move = false }
        actions.setSetup = { runner.setup = $0 }
        actions.setProfiles = { runner.profiles = $0 }
        actions.keepKeys = { runner.keys = $0 ? .keep : .leaveOut }
        actions.setImage = { runner.container = $0 ? .image : .zip }
        actions.setPassword = { runner.password = $0 }
        actions.setAgain = { runner.again = $0 }
        actions.start = { runner.start() }
        actions.stop = { runner.stop() }
        actions.tryAgain = { runner.tryAgain() }
        actions.reveal = { if case .done(let o) = runner.phase { NSWorkspace.shared.activateFileViewerSelecting([o.file]) } }
        actions.back = { model.selection = entry.id }
        self.init(live: LiveValue([model, runner]) { ExportValue(entry, runner, severalProfiles: model.accounts.count > 1) }, id: entry.id, actions: actions,
                  side: {
                      SideExportRow(preview: runner.side, kinds: runner.sideKinds, counting: runner.sideCounting,
                                    rewind: runner.phase == .preview ? { runner.rewind = $0 } : nil)
                  }, consent: .audit, width: width)
    }
}

extension ExportValue {
    @preconcurrency @MainActor init(_ entry: AccountEntry, _ runner: ExportRunner, severalProfiles several: Bool) {
        self.init()
        let image = runner.usesImage, keys = runner.keys
        // (the encrypted image keeps an entry's connection settings, and so any keys in them: its counts say so)
        let pv = image ? runner.total?.inImage : runner.total
        func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }

        switch runner.phase {
        case .preview: phase = .preview
        case .working(let what, let f): phase = .working(what, f)
        case .done(let o): phase = .done(sessions: o.sessions, size: SessionsBackup.sizeWords(o.bytes), leftForKeys: o.keysLeftOut); doneLeftOut = ExportWords.notEntriesDone(o)
        case .failed(let why): phase = .failed(why)
        }
        counting = runner.previews == nil; lookedAt = SessionsBackup.sizeWords(runner.scanned)
        name = entry.name.isEmpty ? "this profile" : entry.name; folder = tilde(entry.configDir)
        backups = runner.backups.enumerated().map { ChoiceOption(id: String($0), title: Self.backupWords($1.m, name)) }
        switch runner.source {
        case .now: from = "\(name) as it is now"
        case .all: from = "All profiles"; allProfiles = true
        case .backup(let id, _): from = runner.backups.first { $0.m.id == id }.map { Self.backupWords($0.m, name) } ?? "a backup"
        }
        severalProfiles = several
        isMove = runner.move
        moveWords = ExportWords.moveWords(runner.move); signInsLine = ExportWords.signInsLine
        presetChanged = runner.presetChanged.isEmpty ? nil : runner.presetChanged.joined(separator: " and ")
        code = runner.code.map { c in
            var v = Code()
            v.summary = CodeChecklist.summary(c); v.warnings = CodeChecklist.warnings(c); v.foldersOnly = c.git != nil
            return v
        }
        codeReading = runner.codeCounting || runner.previews == nil

        sessions = pv.map { "\(n($0.sessions, "session", "sessions")), with their sub-agent files · \(SessionsBackup.sizeWords($0.transcriptBytes))" } ?? "counting…"
        if let k = pv?.markersLeftOut(keys), k > 0 {
            markers = "\(k) leftover \(k == 1 ? "marker" : "markers") left out (Claude Code's retention markers whose session isn't in the file)."
        }
        window = pv.map { $0.windowLeftOut ? "left out: the window is open" : "\(n($0.entries, "Code-tab entry", "Code-tab entries")), \(n($0.tasks, "scheduled task", "scheduled tasks"))" } ?? "counting…"
        windowOpen = pv?.windowLeftOut == true && runner.source == .now
        windowNotes = [ExportWords.tasksNote(pv), ExportWords.notEntriesNote(pv)].compactMap { $0 }
        let m = ExportWords.mcpWords(pv, image: image)
        mcp = Words(m.value, caution: m.note, info: runner.move ? nil : ExportWords.mcpInfo(pv, image: image))         // (a move scrubs nothing)
        leftOut = ExportWords.codeTabLeftOut(pv, image: image, move: runner.move)
        setup = ExportWords.setupWords(pv, setup: runner.setup, image: image); setupNotes = ExportWords.setupNotes(pv, setup: runner.setup, image: image)
        offersSetup = pv.map { !$0.setup.isEmpty || !$0.setup.linked.isEmpty } ?? false; includesSetup = runner.setup
        let names = runner.exportedEntries().map(\.name)
        let w = ExportWords.profilesWords(count: names.count, names: names, on: runner.profiles, image: image)
        profiles = Words(w.value, caution: w.note); includesProfiles = runner.profiles

        found = ExportWords.foundWords(pv); foundCount = pv?.keyed ?? 0
        let hits = runner.move ? (runner.side?.hits ?? []) : []
        sideCount = hits.count
        if !hits.isEmpty {
            let list = hits.prefix(6).map { "\($0.what): \($0.kinds.map(\.words).joined(separator: ", "))" }.joined(separator: "; ")
            sideFound = list.prefix(1).uppercased() + list.dropFirst() + (hits.count > 6 ? "; and \(hits.count - 6) more" : "")
                + (keys == .leaveOut ? ". Each line or file that holds one is left out." : ". Kept, in the encrypted disk image.")
        }
        keepsKeys = keys == .keep
        usesImage = image; imageNeeded = runner.imageNeeded
        password = runner.password; again = runner.again; passwordProblem = runner.passwordProblem
        projects = Self.projects(runner.previews ?? [], keys)
        fileName = runner.fileName()
        // (a move's side files are in the file too: their bytes count)
        key = Self.key(pv, keys, setup: runner.setup, side: runner.move ? (runner.side?.bytes ?? 0) : 0); canExport = runner.canExport
        note = runner.note
    }

    /// "Main's backup of 5 Nov 18:40"
    private static func backupWords(_ m: SessionsBackup.Manifest, _ name: String) -> String {
        var s = "\(name)'s backup of \(SessionsBackup.dateWords(m.created))"
        switch m.kind {
        case .beforeSwitch: s += " (before a switch)"
        case .imported: s += " (imported)"
        case .manual: break
        }
        return s
    }

    /// Each project folder: "210 · 3.9 GB · 2 in use, copied up to their last full line", "5 with keys: left out".
    private static func projects(_ list: [SessionsExport.Preview], _ keys: SessionsExport.Keys) -> [Project] {
        list.flatMap { pv in
            pv.projects.map { p in
                let left = keys == .leaveOut ? p.keyed : 0
                var parts: [String] = []
                if p.sessions - left > 0 || p.keyed == 0 { parts.append("\(p.sessions - left) · \(SessionsBackup.sizeWords(p.bytes))") }
                if p.inUse > 0 { parts.append("\(p.inUse) in use, copied up to their last full line") }
                if p.keyed > 0 { parts.append("\(p.keyed) with keys: " + (keys == .leaveOut ? "left out" : "kept")) }
                return Project(title: (list.count > 1 ? pv.name + " · " : "") + p.name, words: parts.joined(separator: " · "), cut: left > 0)
            }
        }
    }

    private static func key(_ pv: SessionsExport.Preview?, _ keys: SessionsExport.Keys, setup: Bool, side: Int64) -> String {
        guard let p = pv else { return "Counting…" }
        let sessions = p.sessionsIn(keys)
        // nothing but the setup goes: the key says so (not "0 entries")
        if sessions == 0, p.entries == 0, setup, !p.setup.isEmpty { return "Export the setup · ≈ \(SessionsBackup.sizeWords(p.setup.bytes))" }
        let what = sessions > 0 ? "\(sessions) \(sessions == 1 ? "session" : "sessions")" : "\(p.entries) \(p.entries == 1 ? "entry" : "entries")"
        return "Export \(what) · ≈ \(SessionsBackup.sizeWords(p.bytesIn(keys) + side))"
    }
}
