// SessionsRepointViews: what the pages' parts for a moved session's folder and code show and do (SessionsRepoint.swift,
// CodeChecklist.swift). The parts themselves, FoldersRow, CodeCard and MissingFoldersRow, are audit_ui's (MovedSessionsViews.swift).
//
// The Code-tab entry is written with the window closed: the same quit (only that window) and reopen as a restore, through
// RepointRunner. Undo takes back the last.

import AppKit
import audit_ui
import Combine

extension MovedSession {
    init(_ s: SessionsRepoint.Session, now: String? = nil, done: Bool = false) {
        self.init(id: s.id, title: RepointWords.title(s),
                  was: "was in \(tilde(s.folder))" + (s.worktree.map { " · worktree \(($0 as NSString).lastPathComponent)" } ?? ""), now: now, done: done)
    }
}

// MARK: - Import: Folder not here

extension FoldersRow {
    init(entry: AccountEntry, runner: RestoreRunner, undone: Bool = false) {
        self.init(live: LiveValue([runner]) { Self.value(entry, runner, undone: undone) },
                  pick: { runner.pickFolder($0) }, leave: { runner.setPick($0, nil) })
    }

    private static func value(_ entry: AccountEntry, _ runner: RestoreRunner, undone: Bool) -> FoldersValue {
        let ran = runner.phase == .done || runner.phase == .sidebar || runner.phase == .undone
        let list = runner.folderSessions, listed = 40
        return FoldersValue(
            summary: summary(entry, runner, undone: undone, ran: ran),
            sessions: list.prefix(listed).map { s in
                if let d = runner.repointed?.sessions.first(where: { $0.session == s.id && !$0.undone }) { return MovedSession(s, now: RepointWords.done(d), done: true) }
                return MovedSession(s, now: runner.picks[s.id].map { "→ \(tilde($0))" + (ran ? "" : ": pointed there when it is imported") })
            },
            more: list.count > listed ? "…and \(list.count - listed) more: pick them later under \(entry.name)'s Sessions." : nil,
            note: runner.repointNote, picking: runner.phase == .ready)
    }

    private static func summary(_ entry: AccountEntry, _ runner: RestoreRunner, undone: Bool, ran: Bool) -> String {
        let k = runner.folderSessions.count, sessions = "\(k) \(k == 1 ? "session" : "sessions")"
        if k == 0 { return runner.foldersMissing == 0 ? "none: each session's folder is on this Mac" : "\(runner.foldersMissing): added, shown once that folder exists" }
        if undone { return "\(sessions) whose folder wasn't here: were added, and taken away again" }
        if ran {
            let moved = runner.repointed?.sessions.filter { !$0.undone }.count ?? 0
            return moved == 0 ? "\(k): added; pick each one's folder later under \(entry.name)'s Sessions" : "\(k): \(moved) pointed at the folder you picked" + (k > moved ? "; the rest: pick later under \(entry.name)'s Sessions" : "")
        }
        let picked = runner.picks.count
        return "\(sessions) whose folder isn't on this Mac: added anyway" + (picked > 0 ? "; \(picked) will be pointed at the folder you picked" : ". Pick where each one's folder is here, or later under Sessions")
    }
}

// MARK: - Import: the code checklist

extension CodeValue {
    init(_ list: CodeChecklist.File) {
        self.init(projects: list.projects.map { p in
            let here = SessionsRepoint.folderHere(expand(p.path))
            return .init(name: CodeChecklist.name(p.path), lines: CodeChecklist.lines(p, here: here), commands: CodeChecklist.commands(p, here: here), here: here)
        }, notes: (list.git.map { ["Read without git: \($0), so only the folders are listed."] } ?? []) + (list.notes ?? []).prefix(8),
        read: SessionsBackup.dateWords(list.created))
    }
}

// MARK: - Sessions: imported sessions whose folder isn't here

/// One re-point from the Sessions page: the profile's window closes when an entry is written (only that window, the same quit as a
/// restore), the session is re-pointed, the window opens again. Undo takes back the last one the same way.
@preconcurrency @MainActor
final class RepointRunner: ObservableObject {
    @Published private(set) var sessions: [SessionsRepoint.Session] = []
    @Published private(set) var last: SessionsRepoint.Receipt?
    @Published private(set) var busy = false
    @Published private(set) var note: String?
    private var frozen = false
    let markName = "repoint-" + UUID().uuidString.prefix(8).lowercased()

    func load(_ e: AccountEntry) {
        guard !frozen else { return }
        let t = SessionsRestore.Target(e)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let list = SessionsRepoint.missing(t)
            let last = SessionsRepoint.last(profile: e.id)
            DispatchQueue.main.async { self?.sessions = list; self?.last = last }
        }
    }

    func pick(_ s: SessionsRepoint.Session, entry e: AccountEntry) {
        guard !busy else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false; p.canCreateDirectories = false
        p.title = "Pick the session's folder on this Mac"; p.prompt = "Pick"
        p.message = "Where is \(tilde(s.folder)) on this Mac? \(RepointWords.title(s)) is pointed at the folder you pick."
        guard p.runModal() == .OK, let url = p.url else { return }
        run(e, needsWindow: !s.entries.isEmpty) { t, mark, closed in
            try SessionsRepoint.apply(t, picks: [SessionsRepoint.Pick(session: s.id, folder: url.path)], mark: mark, windowClosed: closed)
        }
    }

    func undo(entry e: AccountEntry) {
        guard !busy, let r = last else { return }
        run(e, needsWindow: r.touchesWindow) { _, _, closed in try SessionsRepoint.undo(r.id, windowClosed: closed) }
    }

    /// The window closed when needed (WindowHold: claimed with this runner's mark, asked to quit, watched for 45 seconds), the work
    /// done off the main thread, the window opened again when it was closed for this.
    private func run(_ e: AccountEntry, needsWindow: Bool,
                     _ work: @escaping @Sendable (SessionsRestore.Target, String, () -> Bool) throws -> SessionsRepoint.Receipt) {
        busy = true; note = nil
        let mark = markName, a = Account(e)
        let h = needsWindow ? WindowHold(e, profile: e.id, run: mark) : nil
        hold = h
        let go: @MainActor @Sendable () -> Void = {
            let t = SessionsRestore.Target(e)
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try work(t, mark, { !ClaudeWindow.isOpen(a) }) }
                DispatchQueue.main.async {
                    h?.finish()
                    self.busy = false
                    switch result {
                    case .success(let r): self.note = r.problems.isEmpty ? nil : PlainWords.stored(r.problems.prefix(3))
                    case .failure(let err): self.note = PlainWords.why(err)
                    }
                    self.load(e)
                }
            }
        }
        guard let h else { go(); return }
        if let why = Flows.blocker(profile: e.id, for: .restoring) { busy = false; note = why; return }
        guard h.claim() else { busy = false; note = "A restore of this Claude window is under way; try again once it ends."; return }
        // (a try before this one asked the window to quit and gave up: if it closed by its own answer since, it was closed for this)
        h.close(askedBefore: quitAsked, closed: { [weak self] in self?.quitAsked = false; go() }, stalled: { [weak self] in
            self?.quitAsked = true
            self?.busy = false
            self?.note = "The window didn't close; it may be asking about work under way. Answer it, then try again. Nothing was changed."
        })
    }
    /// This runner's hold on the window while a re-point that writes an entry runs.
    private var hold: WindowHold?
    /// The last try asked the window to quit and it didn't close in time.
    private var quitAsked = false

    /// Renders only.
    func preview(sessions s: [SessionsRepoint.Session], last l: SessionsRepoint.Receipt? = nil, note n: String? = nil) {
        frozen = true; sessions = s; last = l; note = n
    }
}

extension MissingFoldersRow {
    init(entry: AccountEntry, runner: RepointRunner) {
        self.init(live: LiveValue([runner]) {
            MissingFoldersValue(sessions: runner.sessions.prefix(30).map { MovedSession($0) }, count: runner.sessions.count, last: runner.last.map { l in
                let more = l.sessions.count > 1 ? " (and \(l.sessions.count - 1) more: Undo takes back all of them)" : ""
                return "Last change \(SessionsBackup.dateWords(l.started)): " + (l.sessions.first.map { "\($0.title.map { "“\($0)”" } ?? "a session") \(RepointWords.done($0))" } ?? "nothing") + more
            }, busy: runner.busy, note: runner.note)
        }, profile: entry.id, load: { runner.load(entry) },
        pick: { id in if let s = runner.sessions.first(where: { $0.id == id }) { runner.pick(s, entry: entry) } }, undo: { runner.undo(entry: entry) })
    }
}
