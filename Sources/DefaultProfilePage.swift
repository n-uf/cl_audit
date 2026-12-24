// The page of "Make the default profile the one Claude opens directly" and the card that offers it, the app's side: what audit_ui's
// views (DefaultProfilePage.swift) show of the move (DefaultProfile.swift, DefaultProfileRunner.swift), and what their keys do.

import AppKit
import audit_ui

extension DefaultProfileCard {
    init(model: SettingsModel) {
        self.init(live: LiveValue([model]) { Self.offer(model) }, actions: Actions(
            show: { model.showDefaultProfile() },
            notNow: { DefaultProfile.dismissed = true; model.objectWillChange.send() },
            openRestore: { if let r = DefaultProfile.unfinished(), let rc = Self.receipt(r) { model.showRestore(finishing: rc) } },
            putBack: { if let r = DefaultProfile.unfinished() { model.defaultMoveUndone(r.id) } },
            leave: { if let r = DefaultProfile.unfinished() { model.defaultMoveLeft(r.id) } }))
    }

    private static func offer(_ model: SettingsModel) -> DefaultProfileOffer? {
        // a move that stopped part way comes first: its files are written, and only its restore can finish or undo them
        if let r = DefaultProfile.unfinished() { return .unfinished(back: receipt(r)?.back) }
        guard let s = DefaultProfile.situation(model.accounts) else { return nil }
        return DefaultProfile.dismissed ? .quiet(name: s.old.name) : .offer(name: s.old.name, title: DefaultProfile.title, why: DefaultProfile.why(s))
    }

    /// The restore of a move that stopped, while it isn't undone.
    private static func receipt(_ r: DefaultProfile.Record) -> SessionsRestore.Receipt? {
        DefaultProfile.restoreFor(r).flatMap { $0.undone == nil ? SessionsRestore.load($0.id) : nil }
    }
}

extension DefaultMoveCounts {
    init(_ p: DefaultProfile.Preview) {
        self.init(entries: p.entries, tasks: p.tasks, groups: p.groups, inUsual: p.inUsual, same: p.same, clash: p.clash, transcripts: p.transcripts,
                  wouldDelete: p.tally.shows ? p.tally.words(p.retention, keepHint: false, moving: true) : nil,
                  wouldDeleteInfo: p.retention.wouldDeleteInfo(file: tilde(CodeCleanup.file("~/.claude")), comes: "moves", moving: true))
    }
}

extension DefaultProfilePage {
    /// `counts`, `importCarried`: renders only.
    init(model: SettingsModel, runner: DefaultProfileRunner, width: CGFloat = 980, counts: DefaultProfile.Preview? = nil, importCarried: Bool? = nil) {
        self.init(live: LiveValue([model, runner]) { Self.value(runner) }, actions: DefaultMoveActions(
            start: { runner.start() },
            notNow: { DefaultProfile.dismissed = true; model.selection = model.homeSelection },
            showTerminal: { _ = Installer.run("/usr/bin/open", ["-a", "Terminal"]) },
            cancel: { runner.cancel() },
            showRestore: { if let k = runner.inner?.key { model.showRestore(k) } },
            undo: { runner.undo() },
            back: { model.selection = runner.phase == .done ? runner.targetID ?? model.homeSelection : model.homeSelection },
            keepOld: { runner.keepOldAsStandby() },
            removeOld: { runner.removeOld() },
            count: {
                let old = runner.situation.old, other = runner.situation.kind == .otherFolder
                return DefaultMoveCounts(await Task.detached(priority: .utility) { () -> DefaultProfile.Preview in
                    DefaultProfile.preview(oldDataDir: Account(old).claudeUserDataDir ?? "", seat: old.seat,
                                           oldCodeDir: other ? Account(old).configDir : nil)
                }.value)
            },
            carried: {
                let dir = Account(runner.situation.old).claudeUserDataDir ?? "", since = runner.record?.started ?? Date()
                return await Task.detached(priority: .utility) {
                    !dir.isEmpty && SessionsRestore.headers().contains {
                        $0.importedFrom != nil && $0.finished != nil && $0.undone == nil && $0.started < since
                            && FolderKey.canonical($0.dataDir) == FolderKey.canonical(dir)
                    }
                }.value
            }), consent: .audit, width: width, counts: counts.map { DefaultMoveCounts($0) }, importCarried: importCarried)
    }

    private static func value(_ runner: DefaultProfileRunner) -> DefaultMoveValue {
        let s = runner.situation
        let phase: DefaultMoveValue.Phase
        switch runner.phase {
        case .ready: phase = .ready
        case .signingIn: phase = .signingIn
        case .closing: phase = .closing
        case .backingUp: phase = .backingUp
        case .moving: phase = .moving
        case .done: phase = .done
        case .failed(let why): phase = .failed(why)
        case .undone: phase = .undone
        }
        let halt: DefaultMoveValue.Halt?
        switch runner.inner?.phase {
        case .stopped?: halt = .stopped
        case .undoing?: halt = .undoing
        case .left?: halt = .left
        default: halt = nil
        }
        let files: (done: Int, total: Int) = runner.inner?.progress ?? (0, 0)
        return DefaultMoveValue(
            phase: phase, halt: halt, windowOnly: s.kind == .windowOnly, name: s.old.name.isEmpty ? "the profile" : s.old.name,
            target: runner.target?.name, title: DefaultProfile.title, why: DefaultProfile.why(s, done: phase == .done), steps: DefaultProfile.steps(s),
            settings: DefaultProfile.settingsAfter(s.old), filesDone: files.done, filesTotal: files.total,
            written: runner.inner?.receipt.map { DefaultMoveValue.Written(back: $0.back, changed: $0.changedCount, inUse: $0.inUseCount) },
            // (what is said, and can be done, only once it is done)
            note: runner.note, undoRefused: phase == .done ? runner.undoRefused : nil, nothingToMove: runner.nothingToMove,
            hasRestore: runner.inner?.key != nil, oldDone: runner.oldDone, canKeepOld: phase == .done && runner.canKeepOldAsStandby,
            importNote: DefaultProfile.importNote)
    }
}

extension OwnWindowMark {
    init() { self.init(words: DesktopMode.ownMark) }
}
