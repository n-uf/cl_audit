// SessionsRestore: putting a backup of a profile's sessions (SessionsBackup.swift) back. Input is a backup folder and the
// profile it goes to; output is a plan (what would happen, counted from the backup against what is there now, nothing
// written) and a run with its own receipt. It knows nothing of switches, so an unpacked export (SessionsImport.swift: a
// backup of the target profile, kind "imported", its accounts as fingerprints) restores by the same rules: an import's
// entries are all "another account's" (written as a switch would place them), the sessions a scheduled task ran are left
// out with the task's name, and the receipt names the file (Undo last import is Undo this restore on it).
//
// Restore merges and never overwrites:
//
// - it writes only files that don't exist: a new file is made with an exclusive create (or a clone that fails when the
//   name is taken, or a temp file linked into place), never over a file, never through a link. The backup is read through
//   directory descriptors without following a link, and a file in it that isn't a plain file with one link refuses the
//   whole restore; so does anything named like a sign-in (.claude.json, credentials, Keychain, OAuth) or a path that
//   isn't a plain relative one. No sign-in is ever written, and MCP settings and settings.json are never touched here;
// - by session id, across every account folder of the window's Code-tab list: an entry that is there and unchanged is
//   left (counted "back where it was"), one that is there and differs keeps what is there ("changed since", listed), one
//   made after the backup stays, one that was deleted since (the window's own deleted_ marker) stays deleted, and one
//   that is missing is written back, into the folder of the account the profile works on now, never into the folder of
//   an account it no longer uses. An entry that was on another account in the backup is written as a switch would
//   write it (SwitchLedger.placed: the old account's error keys and Remote Control ids off);
// - transcripts the same way, by their path under the Claude Code folder's projects: missing ones come back (cloned from
//   the backup, with the backup's modification time, so Claude Code's own clean-up sees their real age), those there
//   are left, those a running Claude Code session holds are left alone and listed;
// - the Claude window must be closed while its files are written, asked again before every one; if it opens the run
//   stops with what is back kept, and the receipt says so;
// - one run at a time (FlowGate.takeLock: cl_audit's own, and claude-transplant's), and none while a switch of the
//   profile is unfinished;
// - a receipt (restores/<id>/receipt.json) and a journal beside it (journal.jsonl, one line appended before a file is
//   written and one after) say what was put back; Undo takes back exactly that, only files unchanged since, and
//   finishing a stopped run starts from the same receipt. Leave it as it is closes a stopped run's receipt as it stands,
//   writing nothing, for when neither can complete.

import Foundation
import ProfileCore

enum SessionsRestore {
    // MARK: what is restored into, and from

    /// The profile a backup goes to, and the backup (SessionsSupport.swift).
    typealias Target = SessionsTarget
    typealias Backup = SessionsBackupRef

    // MARK: the plan

    /// One file to write: where it is in the backup, where it goes.
    struct Piece: Equatable {
        enum Kind: String, Codable { case entry, tasks, transcript, file, setup, config }
        enum Base { case window, code }
        var kind: Kind
        var rel: [String]                   // the file's path inside the backup
        var base: Base
        var dirs: [String]                  // folders under the base, then the file
        var leaf: String
        var bytes: Int64
        var from: SeatID? = nil             // entry, tasks: the account folder it was in
        var rewrite = false                 // entry: written as a switch would (another account's)
        var exec = false                    // setup: written 0700 (owner-execute) instead of 0600
        var data: Data? = nil               // tasks (an import): what is written, made by the plan (the tasks paused), not the backup's bytes

        var dest: String { dirs.isEmpty ? leaf : dirs.joined(separator: "/") + "/" + leaf }
    }

    struct Plan: Equatable {
        var manifest: SessionsBackup.Manifest?
        var refusal: String?                // the whole restore is refused: nothing would be written
        var notes: [String] = []            // things left out or not possible, one sentence each
        var scope: SeatID?                  // the folder missing entries go to
        var ownScope = false                // the backup has entries from that same folder
        var entries: [Piece] = []
        var tasks: [Piece] = []
        var transcripts: [Piece] = []       // each .jsonl directly in a project's folder
        var files: [Piece] = []             // everything else of Claude Code's: sub-agent files, tool results…
        var backEntries = 0                 // there, unchanged since (also as a switch placed it)
        var backTranscripts = 0             // there, unchanged since
        var grownTranscripts = 0            // there, and longer now (the backup is its first part): left
        var madeAfter = 0                   // entries now that the backup doesn't have
        var madeAfterHere = 0               // of them, in the folder of the account in use
        var changed: [String] = []          // there and different: what is there stays (names for the list)
        var partial: [String] = []          // there, shorter, and the backup's file begins with it: a shorter copy of it, left as it is
        var inUse: [String] = []            // a running Claude Code session holds them: left alone
        var deletedSince: [String] = []     // the window deleted them since: they stay deleted
        var tally = Retention.Tally()       // transcripts to write that Claude Code's own clean-up would delete again (see Retention.swift)
        var retention = Retention()         // what Claude Code's clean-up does here: cleanupPeriodDays, desktopSessionCleanupPeriodDays, managed
        var old: Int { tally.old }          // would be deleted again
        var unsure: Int { tally.unsure }    // how long Claude Code keeps them can't be told (settings.json doesn't say)
        var days: Int? { retention.days }   // cleanupPeriodDays as it applies (30 when not set); nil: unknown
        var otherAccount = 0                // entries to write that were on another account in the backup
        var sidebar: SidebarPlan?
        var checkedRunning = true           // false: whether sessions run couldn't be checked, so none is written
        var isImport = false                // the backup was unpacked from an export (SessionsImport.swift)
        var isMove = false                  // …from a move's file: its entries and task files go back into their own account's folder
        var ownFolders = 0                  // a move: the entries that go into their own account's folder (not the account in use's)
        var taskSessions: [String] = []     // an import leaves out the sessions scheduled tasks ran, with the task's name
        var memoryFiles: [String] = []      // <project>/memory/… files in the backup (Claude Code loads them into every session)
        var memoryLeftOut = false           // an import from another Mac or profile leaves them out unless asked ("Add them")
        var setup = SetupPlan()             // Claude Code's setup in the backup (SessionsRestoreSetup.swift): left out unless asked
        var setupPieces: [Piece] = []       // what "Add them" writes: the files of the units that are new here
        var config = ConfigPlan()           // the window's claude_desktop_config.json (SessionsRestoreWindow.swift): left out unless asked
        var configPieces: [Piece] = []      // what its "Add them" writes: the file, only where the profile has none
        var taskPlan = TaskPlan()           // the scheduled tasks themselves (an import: left out unless asked, and then paused)
        var taskPrompts: [Piece] = []       // the prompts of the tasks the tasks file written brings (scheduled-tasks/<id>/SKILL.md)

        var folderFiles: [Piece] = []       // the window's own folders' files (backlog/, waiting-input/): only where none is
        var folderFilesThere = 0            // …of them, something is there already: left as it is

        var count: Int { entries.count + tasks.count + configPieces.count + folderFiles.count + transcripts.count + files.count + setupPieces.count + taskPrompts.count }
        var windowNeeded: Bool { !entries.isEmpty || !tasks.isEmpty || !configPieces.isEmpty || !folderFiles.isEmpty }
        var written: Int { count }
    }

    /// Which sessions run now, and how fresh a transcript counts as held (SessionsSupport; `runningSessions` is a check's seam).
    static var runningSessions: () -> Set<String>? {
        get { SessionsSupport.runningSessions }
        set { SessionsSupport.runningSessions = newValue }
    }
    static let recent = SessionsSupport.recent

    static func plainName(_ s: String) -> Bool { SessionsSupport.plainName(s) }

    /// A path inside a backup as its names, or nil when it is not a plain relative one.
    static func components(_ rel: String) -> [String]? {
        let c = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return !c.isEmpty && c.allSatisfy(plainName) ? c : nil
    }

    static func plan(_ t: Target, _ b: Backup, foreign: Bool = false, addMemory: Bool = false, addSetup: Bool = false, addConfig: Bool = false, addTasks: Bool = false,
                     now: Date = Date()) -> Plan {
        var p = Plan()
        func refuse(_ why: String) -> Plan {
            p.refusal = why; p.entries = []; p.tasks = []; p.transcripts = []; p.files = []; p.setupPieces = []; p.configPieces = []; p.taskPrompts = []; return p
        }
        guard SessionsBackup.validProfile(b.profile), SessionsBackup.validID(b.id), SessionsBackup.validProfile(t.profile) else {
            return refuse("The profile or backup name isn't a plain one.")
        }
        guard let m = SessionsBackup.load(profile: b.profile, id: b.id, place: b.place) else {
            return refuse("That backup isn't there any more, or its backup.json can't be read.")
        }
        p.manifest = m
        guard foreign || m.profile == t.profile else { return refuse("That backup is another profile's.") }
        guard m.version >= 1, m.version <= SessionsBackup.backupVersion else { return refuse("That backup is from a newer cl_audit; nothing is restored from it.") }
        let open: BackupCAS.Unpacked?
        do { open = try b.unpacked() } catch { return refuse("The backup couldn't be read from compact storage: \(PlainWords.why(error)). Nothing is restored from it.") }
        defer { withExtendedLifetime(open) {} }
        guard let reader = Reader(path: (open?.folder ?? b.own).path) else { return refuse("The backup's folder isn't a plain folder (a link, or gone).") }
        let imported = m.kind.isImport
        p.isImport = imported
        // a move's part (format 4): its window folders are the real account ids, and each entry and task file goes back into its own
        // account's folder when that account is the profile's (a move's import makes the profile with its accounts)
        let move = imported && m.move == true && m.version >= 4
        p.isMove = move
        // memory files tell every session what to do: from ANY import file they stay out unless the operator adds them. (Whether
        // a file "came from this Mac and this profile" is only what the file says, and a forged file says it too: no trust.)
        let skipMemory = imported && !addMemory
        p.memoryLeftOut = skipMemory

        // 1. the backup's own claims: every path plain, no sign-in, every file a plain file with one link
        var seen = Set<String>()
        var windowItems: [(SessionsBackup.Item, [String])] = []
        var folderItems: [(SessionsBackup.Item, [String])] = []      // the window's own folders' files (windowExtra)
        var codeItems: [(SessionsBackup.Item, [String])] = []
        var sidebarItem: SessionsBackup.Item?
        var configItem: SessionsBackup.Item?
        var setupItems: [SessionsBackup.Item] = []
        // the window's own folders' files (backlog/, waiting-input/), listed apart: only this Mac's own backup holds them, at
        // window-extra/<account>/<org>/<folder>/<file> under real ids, each a window file
        for it in m.windowExtra ?? [] {
            guard let c = components(it.path), seen.insert(it.path).inserted, it.role == .window, SessionsBackup.isFolderFile(c), !imported,
                  ClaudeFiles.isUUID(c[1]), ClaudeFiles.isUUID(c[2]), !c.dropFirst().contains(where: SessionsBackup.isSignIn) else {
                return refuse("backup.json names a window file in a place it doesn't keep them (\(PlainWords.noIds(String(it.path.prefix(80))))).")
            }
            folderItems.append((it, c))
        }
        for it in m.items {
            guard let c = components(it.path), seen.insert(it.path).inserted else {
                return refuse("backup.json names a path that isn't a plain one (\(PlainWords.noIds(String(it.path.prefix(80))))); nothing is restored from it.")
            }
            switch it.role {
            case .window:
                // (an export keeps its accounts as fingerprints, never their ids)
                guard c.count == 4, c[0] == "window", ClaudeFiles.isUUID(c[1]) || (imported && !move && Fingerprint.isValid(c[1])),
                      ClaudeFiles.isUUID(c[2]) || (imported && !move && Fingerprint.isValid(c[2])) else {
                    return refuse("backup.json names a window file in a place it doesn't keep them (\(PlainWords.noIds(String(it.path.prefix(80))))).")
                }
                windowItems.append((it, c))
            case .transcript:
                guard c.count >= 3, c[0] == "transcripts" else {
                    return refuse("backup.json names a transcript in a place it doesn't keep them (\(PlainWords.noIds(String(it.path.prefix(80))))).")
                }
                codeItems.append((it, c))
            case .sidebar:
                guard c == ["sidebar", "epitaxyPrefs.json"] else { return refuse("backup.json names a sidebar file in a place it doesn't keep it.") }
                sidebarItem = it
            case .record:
                guard c.first == "records" else { return refuse("backup.json names a record in a place it doesn't keep them.") }
            case .setup:
                // (a version 1 backup has none; the names are the ones a backup carries, no more: a name like settings.local.json or a
                // path under plugins/ is never one of them)
                guard m.version >= 2, c.count >= 2, c[0] == "setup", Setup.pathProblem(Array(c.dropFirst())) == nil, it.sha != nil else {
                    return refuse("backup.json names a setup file in a place, or with a name, a backup doesn't keep them (\(PlainWords.noIds(String(it.path.prefix(80))))); nothing is restored from it.")
                }
                if it.exec == true, !Setup.execAllowed(c.dropFirst().joined(separator: "/")) { return refuse("backup.json marks a file executable that can't be one; nothing is restored from it.") }
                if Setup.unit(of: c.dropFirst().joined(separator: "/")).kind == .task, m.version < 3 {
                    return refuse("backup.json names a setup file in a place, or with a name, a backup doesn't keep them (\(PlainWords.noIds(String(it.path.prefix(80))))); nothing is restored from it.")
                }
                setupItems.append(it)
            case .config:
                guard m.version >= 3, c == ["config", "claude_desktop_config.json"] else { return refuse("backup.json names a window settings file in a place it doesn't keep it.") }
                configItem = it
            }
            // a window file by every part of its path; a transcript's file by its own name, as a backup takes them (its folders are a
            // project's or a session's: a repo called oauth-proxy is the project folder "-…-oauth-proxy")
            let signInNamed = it.role == .window ? c.dropFirst().contains(where: SessionsBackup.isSignIn)
                : it.role == .transcript ? SessionsBackup.isSignIn(c.last ?? "") : false
            if signInNamed {
                return refuse("The backup holds something named like a sign-in (\((c.last ?? "").prefix(40))). A backup never holds one, so nothing is restored from it.")
            }
        }
        // the window's files are small: read once and kept; transcripts can be thousands and big: each checked, then closed at once
        // (each at most 64 MB, all of them at most 512 MB: a window's entries are a few KB each, so a backup that holds more was not
        // made from one, and isn't read into memory)
        var windowData: [String: Data] = [:]
        var windowBytes = 0
        for (_, c) in windowItems {
            guard let f = reader.file(c), let d = read(f.fd, size: f.st.st_size) else {
                return refuse("A file in the backup isn't a plain file with one link, or isn't there (\(c.last ?? "")). Nothing is restored from it.")
            }
            close(f.fd)
            windowBytes += d.count
            guard windowBytes <= 512 << 20 else { return refuse("The backup's window files add up to more than a Claude window keeps (512 MB). Nothing is restored from it.") }
            windowData[c.joined(separator: "/")] = d
        }
        for (_, c) in codeItems + folderItems {
            guard let f = reader.file(c) else { return refuse("A file in the backup isn't a plain file with one link, or isn't there (\(c.last ?? "")). Nothing is restored from it.") }
            close(f.fd)
            // (a window file's own cap, 64 MB: the writer reads it whole; a backup never takes a bigger one of these)
            if SessionsBackup.isFolderFile(c), f.st.st_size > 64 << 20 { return refuse("A file of the window's backlog or waiting input in the backup is over 64 MB; nothing is restored from it.") }
        }

        // 2. the window now
        let nowWindow = t.dataDir.isEmpty ? WindowNow() : WindowNow.read(t.dataDir)
        p.scope = t.inUse
        let scopeID = t.inUse
        var backupNames = Set<String>()
        let win: Tree? = (windowItems.isEmpty && folderItems.isEmpty) || t.dataDir.isEmpty ? nil : Tree(path: t.dataDir)
        if !windowItems.isEmpty || !folderItems.isEmpty {
            let what = windowItems.isEmpty ? "files" : "entries"            // (a backup with the backlog or waiting input alone: its files)
            if t.dataDir.isEmpty {
                p.notes.append("The profile has no Claude window folder, so the window's \(what) aren't restored.")
            } else if scopeID == nil {
                p.notes.append("The profile isn't linked to an account yet, so there is no folder in the window to restore \(what) into; they aren't restored.")
            } else if win == nil {
                p.notes.append("The window's data folder isn't there, so its \(what) aren't restored.")
            }
        }
        var restoredIDs: [(id: String, data: Data, from: SeatID)] = []
        // one session id in two account folders of the backup is one entry: the copy from the account in use comes first
        let ordered = windowItems.sorted { a, b in
            let (x, y) = (a.1[3].lowercased(), b.1[3].lowercased())
            if x != y { return x < y }
            let (ax, ay) = (scopeID.map { SeatID(account: a.1[1], organization: a.1[2]) == $0 } ?? false, scopeID.map { SeatID(account: b.1[1], organization: b.1[2]) == $0 } ?? false)
            if ax != ay { return ax }
            return (a.1[1], a.1[2]) < (b.1[1], b.1[2])
        }
        // the scheduled tasks themselves (SessionsRestoreWindow.swift): a restore puts the account in use's task file back when none is
        // here, as it was; an import adds the file's tasks, paused, only when asked and only where the account in use has no task file
        let addedTasks = planTasks(&p, t, windowItems: windowItems.map { $0.1 }, windowData: windowData, setupItems: setupItems, reader: reader,
                                   imported: imported, add: addTasks, now: nowWindow, scope: scopeID, windowThere: win != nil, move: move)
        // an import leaves out the sessions that scheduled tasks ran, unless their task comes too: a task belongs to its account
        var taskNames: [String: String] = [:]
        if imported {
            for (_, c) in windowItems where c[3] == "scheduled-tasks.json" {
                guard let d = windowData[c.joined(separator: "/")] else { continue }
                for t in taskList(d) {
                    // (a task's real keys: id, displayName, enabled, cronExpression …: it is shown by its displayName)
                    if let id = t["id"] as? String { taskNames[id] = SessionsSupport.oneLine((t["displayName"] as? String) ?? (t["name"] as? String) ?? (t["title"] as? String) ?? id, max: 100) }
                }
            }
        }
        /// The entry's task, when a task ran it and that task isn't added by this import.
        func leftOutTask(_ d: Data) -> String? {
            guard let id = taskID(d), !addedTasks.contains(id) else { return nil }
            return taskOrigin(d, names: taskNames)
        }
        // the Claude Code sessions those entries belong to (their transcript and its folder are left out with them)
        var taskCLI = Set<String>()
        if imported {
            for (_, c) in windowItems where ClaudeFiles.isEntryName(c[3]) {      // entries only: a stray file holds nothing back
                guard let d = windowData[c.joined(separator: "/")], leftOutTask(d) != nil,
                      let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let cli = j["cliSessionId"] as? String, !cli.isEmpty else { continue }
                taskCLI.insert(cli.lowercased())
            }
        }
        var handled = Set<String>()
        for (it, c) in ordered {
            let name = c[3], from = SeatID(account: c[1], organization: c[2])
            if ClaudeFiles.isEntryName(name) {                 // the one entry rule (anything else the window keeps is never written back)
                guard handled.insert(name.lowercased()).inserted else { continue }
                backupNames.insert(name.lowercased())
                let sid = String(name.dropFirst(6).dropLast(5))
                let bdata = windowData[c.joined(separator: "/")] ?? Data()
                if let paths = nowWindow.entries[name.lowercased()] {
                    let placedData = (try? SwitchLedger.placed(bdata)) ?? bdata
                    let same = paths.contains { path in
                        guard let cur = FileManager.default.contents(atPath: path) else { return false }
                        return cur == bdata || sameJSON(cur, placedData)
                    }
                    if same { p.backEntries += 1 } else { p.changed.append(name) }
                } else if nowWindow.deleted.contains(sid.lowercased()) {
                    p.deletedSince.append(name)
                } else if let scope = scopeID, win != nil {
                    if imported, let task = leftOutTask(bdata) {
                        p.taskSessions.append("\(task) · session \(sid.prefix(8))")
                        continue
                    }
                    // (a move: into its own account's folder when that account is the profile's; anything else: the account in use's)
                    let dest = t.folder(for: from, move: move) ?? scope
                    let rewrite = from != dest
                    p.entries.append(Piece(kind: .entry, rel: c, base: .window,
                                           dirs: ["claude-code-sessions", dest.account, dest.organization], leaf: name,
                                           bytes: Int64(it.bytes), from: from, rewrite: rewrite))
                    if move, !rewrite { p.ownFolders += 1 }
                    if rewrite { p.otherAccount += 1 } else { p.ownScope = true }
                    restoredIDs.append((id: "local_" + sid, data: bdata, from: from))
                }
            }
            // (scheduled-tasks.json: planTasks, above.) deleted_ markers and anything else the window keeps are never written back
        }
        // the window's own folders' files (the Code-tab backlog, the waiting input): each put back only into its own account's
        // folder (the account in use's, or another of the profile's accounts whose folder is here: a switch never moves them), and
        // only where nothing is; never through a link (each folder opened as the writer will, without following one)
        if let w = win, scopeID != nil {
            var otherAccount = 0
            var blocked = Set<String>()             // the folders (backlog, waiting-input) that are a link or a file here
            for (it, c) in folderItems.sorted(by: { $0.1.joined(separator: "/") < $1.1.joined(separator: "/") }) {
                let from = SeatID(account: c[1], organization: c[2])
                let ownIsInUse = scopeID.map { from.sameIgnoringCase($0) } ?? false
                let accountDirs = ["claude-code-sessions", c[1], c[2]]
                var ownThere = false
                if !ownIsInUse, t.seats.contains(where: { $0.sameIgnoringCase(from) }), case .dir(let afd) = w.dir(accountDirs, create: false) { close(afd); ownThere = true }
                guard ownIsInUse || ownThere else { otherAccount += 1; continue }
                let dirs = accountDirs + [c[3]]
                switch w.dir(dirs, create: false) {
                case .blocked: blocked.insert(c[3]); continue                       // a link or a file where the folder is: nothing written through it
                case .absent: break
                case .dir(let dfd):
                    var st = stat()
                    let there = fstatat(dfd, c[4], &st, AT_SYMLINK_NOFOLLOW) == 0
                    close(dfd)
                    if there { p.folderFilesThere += 1; continue }                    // something is there: left as it is (counted, as entries are)
                }
                p.folderFiles.append(Piece(kind: .file, rel: c, base: .window, dirs: dirs, leaf: c[4], bytes: Int64(it.bytes), from: from))
            }
            for f in blocked.sorted() {
                p.notes.append("The window's \(f) folder is a link or a file here: its files stay in the backup.")
            }
            if otherAccount > 0 {
                p.notes.append("\(otherAccount == 1 ? "A file" : "\(otherAccount) files") of the window's backlog or waiting input \(otherAccount == 1 ? "belongs" : "belong") to an account this profile doesn't use, or whose folder isn't here: \(otherAccount == 1 ? "it stays" : "they stay") in the backup (each goes back only into its own account's folder).")
            }
        }
        for (name, paths) in nowWindow.entries where !backupNames.contains(name) {
            p.madeAfter += 1
            if let scope = scopeID {
                let dir = SwitchLedger.scopeDir(t.dataDir, scope)
                if paths.contains(where: { ($0 as NSString).deletingLastPathComponent == dir }) { p.madeAfterHere += 1 }
            }
        }
        p.changed.sort(); p.deletedSince.sort()
        p.entries.sort { $0.leaf < $1.leaf }

        // 3. Claude Code's transcripts now
        p.retention = Retention.read(codeDir: t.codeDir)
        if !codeItems.isEmpty {
            planTranscripts(&p, t, codeItems.map { $0.1 }, reader: reader, now: now, skipSessions: taskCLI, skipMemory: skipMemory)
        }

        // 3b. Claude Code's setup (CLAUDE.md, skills, agents …): left out unless asked, never over what is here, never through a link
        // (a scheduled task's prompt is planned with its task, never as setup)
        let plainSetup = setupItems.filter { Setup.unit(of: String($0.path.dropFirst(6))).kind != .task }
        if !plainSetup.isEmpty || m.setupLeftOut != nil || m.secretLeftOut != nil {
            planSetup(&p, t, items: plainSetup, leftOutAtSource: (m.setupLeftOut ?? []).filter { !$0.hasPrefix("scheduled task ") }, reader: reader, add: addSetup)
            // a plain backup's settings.json has its env values blanked (keys kept): the row says so
            p.setup.envBlanked = m.envBlanked == true && plainSetup.contains { $0.path == "setup/settings.json" }
            // and the values the key scan matched (where, never what), and the files left out for holding a key
            p.setup.keysBlanked = plainSetup.contains { $0.path == "setup/settings.json" } ? (m.secretBlanked ?? []) : []
            p.setup.keysLeftOut = m.secretLeftOut ?? []
            p.setup.hooksDropped = plainSetup.contains { $0.path == "setup/settings.json" } ? (m.secretHooksDropped ?? []) : []
            p.setup.rulesDropped = plainSetup.contains { $0.path == "setup/settings.json" } ? (m.secretRulesDropped ?? []) : []
        }

        // 3c. the rest of the window's claude_desktop_config.json (MCP settings): left out unless asked, only where there is none
        if configItem != nil || m.configLeftOut != nil {
            planConfig(&p, t, item: configItem, leftOutAtSource: m.configLeftOut, reader: reader, add: addConfig)
        }

        // 4. the sidebar: where the restored entries sat, from the backup's own records
        if !restoredIDs.isEmpty, sidebarItem != nil, let f = reader.file(["sidebar", "epitaxyPrefs.json"]) {
            defer { close(f.fd) }
            // only the sidebar allowlist's keys are read: an older backup or image kept the whole epitaxyPrefs (folder permission modes too)
            if let prefs = (try? JSONSerialization.jsonObject(with: read(f.fd, size: f.st.st_size) ?? Data())) as? [String: Any] {
                p.sidebar = sidebarPlan(prefs: SessionsBackup.sidebarAllowed(prefs), restored: restoredIDs, imported: imported)
            }
        }
        return p
    }

    /// The name of the scheduled task that ran this session's entry, when the entry says so: the entry's `scheduledTaskId` (the key a
    /// real Code-tab entry carries, taken exactly), looked up in scheduled-tasks.json's `id` for the task's `displayName`, else the
    /// id itself. nil: an ordinary session.
    static func taskOrigin(_ entry: Data, names: [String: String]) -> String? {
        guard let j = (try? JSONSerialization.jsonObject(with: entry)) as? [String: Any],
              let id = j["scheduledTaskId"] as? String, !id.isEmpty else { return nil }
        return names[id] ?? SessionsSupport.oneLine(id, max: 100)
    }

    private static func isMemory(_ rel: [String]) -> Bool { rel.count >= 3 && rel[1] == "memory" }

    private static func planTranscripts(_ p: inout Plan, _ t: Target, _ items: [[String]], reader: Reader, now: Date,
                                        skipSessions: Set<String> = [], skipMemory: Bool = false) {
        p.memoryFiles = items.map { Array($0.dropFirst()) }.filter(isMemory).map { $0.joined(separator: "/") }.sorted()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: t.codeDir, isDirectory: &isDir), isDir.boolValue, let code = Tree(path: t.codeDir) else {
            p.notes.append("The Claude Code folder isn't there, so the transcripts aren't restored.")
            return
        }
        var st = stat()
        if lstat((t.codeDir as NSString).appendingPathComponent("projects"), &st) == 0, (st.st_mode & S_IFMT) != S_IFDIR {
            p.notes.append("projects in the Claude Code folder is a link, not a folder (it may share its history from another): nothing is written through a link, so the transcripts aren't restored.")
            return
        }
        let running = runningSessions()
        if running == nil { p.checkedRunning = false; p.notes.append("It couldn't be checked which Claude Code sessions run, so no missing transcript is written back.") }
        let held = running ?? []
        var blocked = 0
        var markers: [[String]] = []
        // Claude Code's clean-up decides by the transcript as it will be written (the backup's bytes) and its release marker:
        // one already there stays as it is (a restore never writes over it), else the backup's; "<project>/<id>" → its path
        let projectsDir = (t.codeDir as NSString).appendingPathComponent("projects")
        var backupMarkers: [String: [String]] = [:], sessionFolders = Set<String>()
        for c in items {
            let rel = Array(c.dropFirst())
            if rel.count == 2, let id = ExportCommon.markerID(rel[1]) { backupMarkers[rel[0] + "/" + id] = c }
            if rel.count >= 3 { sessionFolders.insert(rel[0] + "/" + rel[1].lowercased()) }
        }
        func facts(_ src: (fd: Int32, st: stat), project: String, leaf: String) -> Retention.Transcript {
            let stem = String(leaf.dropLast(".jsonl".count))
            var isDir: ObjCBool = false
            let folder = sessionFolders.contains(project + "/" + stem.lowercased())
                || (FileManager.default.fileExists(atPath: ((projectsDir as NSString).appendingPathComponent(project) as NSString).appendingPathComponent(stem), isDirectory: &isDir) && isDir.boolValue)
            return Retention.Transcript.read(fd: src.fd, st: src.st, name: leaf, hasFolder: folder) { id in
                let there = ((projectsDir as NSString).appendingPathComponent(project) as NSString).appendingPathComponent(id + Retention.Marker.suffix)
                var st = stat()
                if lstat(there, &st) == 0 { return Retention.Marker.read(path: there) }
                guard let c = backupMarkers[project + "/" + id.lowercased()], let m = reader.file(c) else { return nil }
                defer { close(m.fd) }
                return Retention.Marker.read(fd: m.fd, st: m.st)
            }
        }
        for c in items {
            let rel = Array(c.dropFirst())                                  // <project>/…
            let leaf = rel.last!
            let top = rel.count == 2 && leaf.hasSuffix(".jsonl")
            let session = top ? String(leaf.dropLast(".jsonl".count)).lowercased() : rel.count >= 3 ? rel[1].lowercased() : ""
            let name = rel.joined(separator: "/")
            if skipMemory, isMemory(rel) { continue }                       // left out: listed (memoryFiles), never written
            if !skipSessions.isEmpty, skipSessions.contains(session) { continue }     // a scheduled task's session: transcript and folder stay out
            // Claude Code's retention marker (<session>.desktop-released.json): written only with its transcript, below
            if rel.count == 2, ExportCommon.markerID(leaf) != nil { markers.append(c); continue }
            guard let src = reader.file(c) else { continue }
            defer { close(src.fd) }
            let piece = Piece(kind: top ? .transcript : .file, rel: c, base: .code, dirs: ["projects"] + rel.dropLast(), leaf: leaf, bytes: Int64(src.st.st_size))
            let holds = held.contains(session) || !p.checkedRunning
            func leave() { if top { p.inUse.append(name) } }                // a session's other files go with it, unlisted
            switch code.dir(piece.dirs, create: false) {
            case .blocked:
                if top { blocked += 1 }
            case .absent:
                if holds { leave() } else { add(&p, piece, facts: top ? facts(src, project: rel[0], leaf: leaf) : nil, mtime: src.st.st_mtimespec.tv_sec, now: now) }
            case .dir(let dfd):
                defer { close(dfd) }
                var cur = stat()
                if fstatat(dfd, leaf, &cur, AT_SYMLINK_NOFOLLOW) != 0 {
                    if holds { leave() } else { add(&p, piece, facts: top ? facts(src, project: rel[0], leaf: leaf) : nil, mtime: src.st.st_mtimespec.tv_sec, now: now) }
                    continue
                }
                guard (cur.st_mode & S_IFMT) == S_IFREG else { p.changed.append(name); continue }      // a link or folder where a file goes
                let age = now.timeIntervalSince(Date(timeIntervalSince1970: TimeInterval(cur.st_mtimespec.tv_sec)))
                if held.contains(session) || (top && age < recent) { leave(); continue }
                let fd = openat(dfd, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                guard fd >= 0 else { p.changed.append(name); continue }
                defer { close(fd) }
                var cst = stat()
                guard fstat(fd, &cst) == 0, (cst.st_mode & S_IFMT) == S_IFREG else { p.changed.append(name); continue }
                // same size and the same modification time (a clone keeps the original's): unchanged, without reading GBs again
                let sameStamp = cst.st_size == src.st.st_size && cst.st_mtimespec.tv_sec == src.st.st_mtimespec.tv_sec
                    && cst.st_mtimespec.tv_nsec == src.st.st_mtimespec.tv_nsec
                switch sameStamp ? .same : compare(backup: src.fd, off_t(src.st.st_size), current: fd, off_t(cst.st_size)) {
                case .same: if top { p.backTranscripts += 1 }
                case .grown: if top { p.grownTranscripts += 1; p.backTranscripts += 1 }
                case .different:
                    // the backup's file begins with it: a shorter copy of it (what a crash during a copy from another volume
                    // leaves, among other things; it can't be told which), not something that changed. Left as it is, and said so.
                    if cst.st_size < src.st.st_size, compare(backup: fd, off_t(cst.st_size), current: src.fd, off_t(src.st.st_size)) == .grown {
                        p.partial.append(name)
                    } else { p.changed.append(name) }
                }
            }
        }
        // a marker comes back only when its transcript is written by this run, and never over a marker that is there; Undo then
        // takes both back, as pieces of the same run
        for c in markers {
            let rel = Array(c.dropFirst()), leaf = rel.last!
            guard let id = ExportCommon.markerID(leaf), rel.count == 2,
                  p.transcripts.contains(where: { $0.dirs == ["projects", rel[0]] && $0.leaf.lowercased() == id + ".jsonl" }),
                  let src = reader.file(c) else { continue }
            defer { close(src.fd) }
            let piece = Piece(kind: .file, rel: c, base: .code, dirs: ["projects", rel[0]], leaf: leaf, bytes: Int64(src.st.st_size))
            switch code.dir(piece.dirs, create: false) {
            case .blocked: continue
            case .absent: add(&p, piece, mtime: src.st.st_mtimespec.tv_sec, now: now)
            case .dir(let dfd):
                defer { close(dfd) }
                var cur = stat()
                if fstatat(dfd, leaf, &cur, AT_SYMLINK_NOFOLLOW) != 0 { add(&p, piece, mtime: src.st.st_mtimespec.tv_sec, now: now) }
            }
        }
        p.partial.sort()
        if blocked > 0 {
            p.notes.append("\(blocked) transcript\(blocked == 1 ? "" : "s") would go through a link in a project's folder, so they aren't written back.")
        }
        p.changed = p.changed.sorted()
        p.inUse.sort()
        p.transcripts.sort { $0.leaf < $1.leaf }
    }

    private static func add(_ p: inout Plan, _ piece: Piece, facts: Retention.Transcript? = nil, mtime: Int, now: Date) {
        if piece.kind == .transcript {
            p.transcripts.append(piece)
            // Claude Code's clean-up (Retention.swift): by the transcript's own entrypoint, its release marker and its age
            p.tally.add(facts ?? Retention.Transcript(modified: Date(timeIntervalSince1970: TimeInterval(mtime))), p.retention, now: now)
        } else {
            p.files.append(piece)
        }
    }

    /// The sidebar arrangement of the entries that come back, from the backup's records, scope by scope (an entry keeps
    /// the groups it had on the account it was on).
    /// A group name from an export as the helper session's prompt may carry it: letters, digits, spaces and - _ . , ( ) & ' only,
    /// at most 40 characters; the rest is taken out. "": the group is dropped (its sessions stay ungrouped).
    static func importGroupName(_ s: String) -> String {
        let extra: Set<Character> = ["-", "_", ".", ",", "(", ")", "&", "'"]
        let kept = String(s.filter { $0.isLetter || $0.isNumber || $0 == " " || extra.contains($0) })
        let words = kept.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return String(words.prefix(40)).trimmingCharacters(in: .whitespaces)
    }

    static func sidebarPlan(prefs: [String: Any], restored: [(id: String, data: Data, from: SeatID)], imported: Bool = false) -> SidebarPlan? {
        var merged = SidebarPlan()
        var bySource: [SeatID: [(id: String, data: Data)]] = [:]
        for r in restored { bySource[r.from, default: []].append((r.id, r.data)) }
        for source in bySource.keys.sorted(by: { ($0.account, $0.organization) < ($1.account, $1.organization) }) {
            let list = bySource[source] ?? []
            let moving = list.filter { !SidebarPlan.flag("isArchived", in: $0.data) }.map(\.id)
            let pinned = list.filter { !SidebarPlan.flag("isArchived", in: $0.data) && SidebarPlan.flag("isStarred", in: $0.data) }.map(\.id)
            let one = SidebarPlan.read(prefs: prefs, scope: "\(source.account)/\(source.organization)", moving: moving, pinned: pinned)
            for g in one.groups {
                if let i = merged.groups.firstIndex(where: { $0.id == g.id }) {
                    merged.groups[i].sessions += g.sessions.filter { !merged.groups[i].sessions.contains($0) }
                } else { merged.groups.append(g) }
            }
            merged.pinned += one.pinned.filter { !merged.pinned.contains($0) }
            if let l = one.left { merged.left = (merged.left ?? 0) + l }
        }
        if imported {
            // names from a file that came from elsewhere reach the helper session's prompt: only plain ones do
            merged.groups = merged.groups.compactMap { g in
                var g = g
                g.name = importGroupName(g.name)
                if g.sort != nil, g.sort != "alpha", g.sort != "created" { g.sort = nil }
                return g.name.isEmpty ? nil : g
            }
        }
        merged.restored = true
        return merged.isEmpty ? nil : merged
    }

    // MARK: reading the backup, and what is there now

    /// An open backup folder: files are opened one name at a time without following a link.
    final class Reader {
        private let root: Int32
        init?(path: String) {
            let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard fd >= 0 else { return nil }
            root = fd
        }
        deinit { close(root) }

        /// The file at that path, opened for reading: only when every part is a real folder and the file a plain one with
        /// one hard link. The caller closes it.
        func file(_ rel: [String]) -> (fd: Int32, st: stat)? {
            guard let leaf = rel.last else { return nil }
            var dir = root
            var held: [Int32] = []
            defer { for f in held { close(f) } }
            for c in rel.dropLast() {
                let n = openat(dir, c, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard n >= 0 else { return nil }
                held.append(n); dir = n
            }
            let fd = openat(dir, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_nlink == 1 else { close(fd); return nil }
            return (fd, st)
        }
    }

    /// A folder tree opened by descriptors, and the window's Code-tab list as it is now (SessionsSupport).
    typealias Tree = SessionsSupport.Tree
    typealias WindowNow = SessionsSupport.WindowNow

    /// The Restore page's words for the window's own folders' files to put back: "the Code-tab backlog", or "2 files of the
    /// window's backlog and waiting input" (nil: none).
    static func folderFilesWords(_ p: Plan) -> String? {
        guard !p.folderFiles.isEmpty else { return nil }
        let b = p.folderFiles.filter { $0.rel[3] == "backlog" }.count, w = p.folderFiles.count - b
        var parts: [String] = []
        if b > 0 { parts.append(b == 1 ? "the Code-tab backlog" : "\(b) Code-tab backlog files") }
        if w > 0 { parts.append("\(w) waiting-input \(w == 1 ? "file" : "files")") }
        return parts.joined(separator: " and ")
    }

    static func sameJSON(_ a: Data, _ b: Data) -> Bool { SessionsSupport.sameJSON(a, b) }
    static func read(_ fd: Int32, size: off_t) -> Data? { SessionsSupport.read(fd, size: size) }
    static func sha(fd: Int32) -> String? { SessionsSupport.sha(fd: fd) }

    enum Cmp { case same, grown, different }

    /// Whether the file now is the backup's file (`same`), the backup's file with more after it (`grown`: a transcript
    /// that went on), or something else. Streams both; stops at the first difference.
    static func compare(backup a: Int32, _ asize: off_t, current b: Int32, _ bsize: off_t) -> Cmp {
        guard bsize >= asize else { return .different }
        let chunk = 1 << 20
        var x = [UInt8](repeating: 0, count: chunk), y = [UInt8](repeating: 0, count: chunk)
        var off: off_t = 0
        while off < asize {
            let want = Int(min(off_t(chunk), asize - off))
            let n = pread(a, &x, want, off), m = pread(b, &y, want, off)
            guard n == want, m == want else { return .different }
            if memcmp(x, y, want) != 0 { return .different }
            off += off_t(want)
        }
        return bsize == asize ? .same : .grown
    }

    // MARK: the receipt (RestoreReceipts, SessionsReceipts.swift)

    typealias Receipt = RestoreReceipts.Receipt
    private typealias Event = RestoreReceipts.Event
    static var root: URL { RestoreReceipts.root }
    static var store: ReceiptStore<Receipt> { RestoreReceipts.store }
    static func load(_ id: String) -> Receipt? { RestoreReceipts.load(id) }
    static func receipts() -> [Receipt] { RestoreReceipts.receipts() }
    static func headers() -> [Receipt] { RestoreReceipts.headers() }
    static func unfinished(profile: String? = nil) -> [Receipt] { RestoreReceipts.unfinished(profile: profile) }
    static func receiptID(_ d: Date, _ profile: String) -> String { SessionsSupport.receiptID(d, profile) }
    static func validReceiptID(_ s: String) -> Bool { SessionsSupport.validReceiptID(s) }
    private static func openJournal(_ id: String) -> Journal<Event>? { RestoreReceipts.openJournal(id) }

    // MARK: whether one may start

    // (Why a restore of this profile may not start: RestoreReceipts.restoreBlocker(profile:except:), another restore that
    // stopped half way. A switch of 26.11.13 and earlier that stopped half way no longer blocks: nothing can finish or undo it
    // now, and the Sessions card says what it left where.)

    /// Another restore (or an import's re-point, the default-profile move) that holds this Claude window closed right now
    /// (SwitchMarker), or nil. The restore that asks is not one: its own mark is `restore-<id>` (its runner's name, passed
    /// as `own`) by this process for this profile.
    static func markerBlocker(profile: String, dataDir: String, own: String? = nil) -> String? {
        guard !dataDir.isEmpty, let m = SwitchMarker.current(FolderKey.canonical(dataDir)) else { return nil }
        // exempt: only the mark of the caller itself (each restore runner has its own name, "restore-<id>")
        if let own, m.pid == getpid(), m.profile == profile, m.standby == own { return nil }
        return "A restore of this Claude window is under way (since \(SessionsSupport.dateWords(m.started))). Wait for it, or undo it."
    }

    // MARK: paths of a receipt

    /// The folder a step's path is under: the window's data folder or the Claude Code folder.
    static func base(of path: String, _ r: Receipt) -> String? {
        if !r.dataDir.isEmpty, path.hasPrefix(r.dataDir + "/") { return r.dataDir }
        if !r.codeDir.isEmpty, path.hasPrefix(r.codeDir + "/") { return r.codeDir }
        return nil
    }

    static func relative(_ path: String, under base: String) -> [String]? { SessionsSupport.relative(path, under: base) }

    /// The first 20 characters of a receipt id (when and a random part): what names its temp files.
    static func tag(_ id: String) -> String { String(id.prefix(20)) }

    /// Takes away the temp files this restore made beside the entries it wrote (".restore-<tag>-….tmp"): a crash between
    /// the temp file and its removal leaves one, and the entry then has two links. Only names with that prefix, only
    /// plain files, through the folder's own descriptor.
    static func sweepTemps(_ r: Receipt) {
        let prefix = ".restore-\(tag(r.id))-"
        var seen = Set<String>()
        for s in r.steps where s.inWindow {
            let parent = (s.path as NSString).deletingLastPathComponent
            guard seen.insert(parent).inserted, let b = base(of: s.path, r), let rel = relative(s.path, under: b),
                  let tree = Tree(path: b), case .dir(let pfd) = tree.dir(Array(rel.dropLast()), create: false) else { continue }
            defer { close(pfd) }
            CreateOnly.sweep(pfd, names: (try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? [], prefix: prefix)
        }
    }

    /// A stopped run's steps that were written down but not marked done (a crash between the write and its line): done if
    /// the file there is exactly what the step says (its hash), otherwise not ours, so dropped. What can't be checked
    /// safely stays as it is, not done (Undo takes a not-done step back if the file matches it): a window file while the
    /// window is open (`windowOK` false), and a file with a second link (a temp name that wasn't swept).
    private static func reconcile(_ r: Receipt, journal: Journal<Event>, windowOK: Bool) {
        for s in r.steps where !s.done && s.kind != .dir {
            if !windowOK, s.inWindow { continue }
            func drop() { journal.add(Event(op: "gone", kind: nil, path: s.path, sha: nil, bytes: nil), sync: false) }
            guard let b = base(of: s.path, r), let rel = relative(s.path, under: b), let tree = Tree(path: b),
                  case .dir(let pfd) = tree.dir(Array(rel.dropLast()), create: false) else { drop(); continue }
            defer { close(pfd) }
            let fd = openat(pfd, rel.last!, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { drop(); continue }
            defer { close(fd) }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { drop(); continue }
            if st.st_nlink != 1 { continue }                                    // a second link: can't be told safely, stays not done
            if let want = s.sha, sha(fd: fd) == want {
                journal.add(Event(op: "done", kind: nil, path: s.path, sha: want, bytes: nil), sync: true)
            } else { drop() }
        }
    }

    // MARK: running it

    /// Writes what the plan says, under the switch lock. `windowClosed` is asked before the first window file and before
    /// every one after; `stop` is asked between files. A run that stops (the window opened, the operator stopped it, a
    /// write failed) keeps what is back; its receipt is unfinished until it is finished or undone. `continuing` finishes
    /// an earlier run of the same backup under its receipt (also when nothing is left to write: it is then only closed).
    @discardableResult
    static func run(_ t: Target, _ b: Backup, continuing: String? = nil, foreign: Bool = false, addMemory: Bool = false, addSetup: Bool = false,
                    addConfig: Bool = false, addTasks: Bool = false,
                    mark: String? = nil, windowClosed: () -> Bool, stop: () -> Bool = { false },
                    progress: ((_ done: Int, _ total: Int) -> Void)? = nil,
                    receiptWritten: ((_ id: String) -> Void)? = nil, now: Date = Date()) throws -> Receipt {
        let lock: FlowLock.Held
        do { lock = try FlowGate.takeLock() } catch { throw RestoreError("\(error)") }
        defer { lock.release() }
        if let why = RestoreReceipts.restoreBlocker(profile: t.profile, except: continuing) { throw RestoreError(why) }
        var old: Receipt?
        if let cid = continuing {
            guard let o = load(cid), o.profile == t.profile, o.backup == b.id, o.undone == nil, o.leftAsIs == nil else {
                throw RestoreError("The stopped restore's receipt isn't there, or isn't for this backup.")
            }
            // what the stop left: temp files of ours (only names with this receipt's prefix: always safe to take away, also
            // while the window is open), then the steps without their line (window files only while the window is closed)
            sweepTemps(o)
            if let j = openJournal(cid) { reconcile(o, journal: j, windowOK: !o.windowTouched || windowClosed()) }
            old = load(cid)
        }
        // (one in compact storage stays unpacked from the count to the last file; one that can't be is the plan's to refuse)
        let open = try? b.unpacked()
        defer { withExtendedLifetime(open) {} }
        let p = plan(t, b, foreign: foreign, addMemory: addMemory, addSetup: addSetup, addConfig: addConfig, addTasks: addTasks, now: now)
        if let why = p.refusal { throw RestoreError(why) }
        guard p.manifest != nil else { throw RestoreError("That backup isn't there any more.") }
        if p.count == 0 {
            // a restore stopped after its last write but before it was marked finished: only closed now
            guard var o = old else { throw RestoreError("Nothing to restore: everything in the backup is here already.") }
            o.finished = now; o.stopped = nil; o.planned = o.back
            o.partialCount = p.partial.count
            if o.unchecked > 0 {
                let words = "\(o.unchecked) window \(o.unchecked == 1 ? "file" : "files") couldn't be checked while the window was open: still in the receipt as not done (probably back); Undo takes each back if it is exactly what was written."
                if !o.problems.contains(words) { o.problems.append(words) }
            }
            try store.save(o)
            return load(o.id) ?? o
        }
        if p.windowNeeded {
            if let why = markerBlocker(profile: t.profile, dataDir: t.dataDir, own: mark) { throw RestoreError(why) }
            guard windowClosed() else { throw RestoreError("The profile's Claude window is open; nothing written.") }
        }

        var r: Receipt
        let fresh = old == nil
        if var o = old {
            o.finished = nil; o.stopped = nil
            o.planned = o.back + p.count
            r = o
        } else {
            r = Receipt(id: receiptID(now, t.profile), profile: t.profile, dataDir: t.dataDir, codeDir: t.codeDir, backup: b.id,
                        backupPlace: b.place.path, target: t.inUse, started: now, planned: p.count)
            r.sidebar = p.sidebar
            r.problems += p.notes
            if case .imported(let file)? = p.manifest?.kind { r.importedFrom = file; r.sessionsAdded = p.transcripts.count; r.entriesAdded = p.entries.count }
            r.setupAdded = p.setup.addedNames
            r.configAdded = !p.configPieces.isEmpty
            r.tasksAdded = p.isImport ? p.taskPlan.addedNames : []
            r.tasksAddedCount = p.isImport ? p.taskPlan.addedCount : 0
            r.tasksRisky = p.isImport ? p.taskPlan.addedRisky : 0
        }
        r.changedCount = p.changed.count; r.changed = Array(p.changed.prefix(200)); r.partialCount = p.partial.count
        r.inUseCount = p.inUse.count; r.inUse = Array(p.inUse.prefix(200)); r.deletedCount = p.deletedSince.count
        do { try store.save(r) } catch { throw RestoreError("The restore's receipt couldn't be saved; nothing written.") }
        receiptWritten?(r.id)               // the caller learns the receipt before the first file is written
        guard let journal = openJournal(r.id), let reader = Reader(path: (open?.folder ?? b.own).path) else {
            if fresh { try? FileManager.default.removeItem(at: store.folder(r.id)) }
            throw RestoreError("The restore's receipt couldn't be written; nothing written.")
        }
        func stopped(_ why: String) -> RestoreError {
            r.stopped = why
            if load(r.id)?.steps.isEmpty ?? true, fresh { try? FileManager.default.removeItem(at: store.folder(r.id)) } else { try? store.save(r) }
            return RestoreError(why)
        }
        func gone(_ path: String) { journal.add(Event(op: "gone", kind: nil, path: path, sha: nil, bytes: nil), sync: false) }
        /// Folders the tree made are marked done; each was written down (intent) just before it was made, so a crash between
        /// the two leaves a folder the receipt knows, never an unjournalled one.
        func madeDirs(_ tree: Tree, since n: Int) {
            for d in tree.made[n...] { journal.add(Event(op: "done", kind: nil, path: d, sha: nil, bytes: nil), sync: false) }
        }
        func wire(_ tree: Tree) {
            tree.willMake = { d in journal.add(Event(op: "intent", kind: .dir, path: d, sha: nil, bytes: 0), sync: true) }
            tree.madeFailed = { d in gone(d) }
        }
        let tmpTag = tag(r.id)

        var win: Tree?, code: Tree?
        if p.windowNeeded { win = Tree(path: t.dataDir); if win == nil { throw stopped("The window's data folder isn't there; nothing written.") }; wire(win!) }
        if !p.transcripts.isEmpty || !p.files.isEmpty || !p.setupPieces.isEmpty || !p.taskPrompts.isEmpty { code = Tree(path: t.codeDir); if code == nil { throw stopped("The Claude Code folder isn't there; nothing written.") }; wire(code!) }
        var done = r.back
        let total = r.planned
        progress?(done, total)

        // the window's files first (the window must stay closed), then Claude Code's
        // (claude_desktop_config.json before the entries: it is new here, made whole while the window is closed; the sidebar step later
        // works in the window as it does today)
        for piece in p.configPieces + p.entries + p.tasks + p.folderFiles {
            if stop() { throw stopped("Stopped by you. What is back is kept.") }
            guard windowClosed() else { throw stopped("The profile's Claude window opened during the restore; stopped. What is back is kept.") }
            guard let tree = win, let f = reader.file(piece.rel) else { throw stopped("A file in the backup changed while restoring; stopped. What is back is kept.") }
            defer { close(f.fd) }
            guard var data = piece.data ?? read(f.fd, size: f.st.st_size) else { throw stopped("A file in the backup couldn't be read; stopped. What is back is kept.") }
            if piece.rewrite { data = (try? SwitchLedger.placed(data)) ?? data }
            let before = tree.made.count
            let opened = tree.dir(piece.dirs, create: true)
            madeDirs(tree, since: before)
            guard case .dir(let dfd) = opened else {
                // the window's backlog or waiting input made a link or a file since the plan: that one file is left, the run goes on
                // (the folder's name, unless it is an id: a session's folder under claude-code-sessions is named by the organisation's)
                if piece.kind == .file {
                    let folder = piece.dirs.last.flatMap { UUID(uuidString: $0) == nil ? "\($0)/" : nil } ?? ""
                    r.problems.append("\(folder)\(piece.leaf): its folder is a link or can't be made; left as it is."); continue
                }
                throw stopped("A folder in the window's data is a link or can't be made; stopped. What is back is kept.")
            }
            defer { close(dfd) }
            let path = (t.dataDir as NSString).appendingPathComponent(piece.dest)
            let hash = SwitchLedger.sha(data)
            journal.add(Event(op: "intent", kind: piece.kind == .tasks ? .tasks : piece.kind == .config ? .config : .entry, path: path, sha: hash, bytes: Int64(data.count)), sync: true)
            // a new small file, never over a name that exists: a private temp file beside it (named for this restore, so a
            // leftover is found and taken away: sweepTemps), then linked into place and the temp name removed
            switch CreateOnly.write(data, as: piece.leaf, in: dfd, temp: ".restore-\(tmpTag)-\(UUID().uuidString).tmp", sync: true) {
            case .created: journal.add(Event(op: "done", kind: nil, path: path, sha: nil, bytes: nil), sync: false)
            case .exists: gone(path); r.problems.append("\(piece.leaf) appeared meanwhile; left as it is."); continue
            case .notWhole: gone(path); throw stopped("\(piece.leaf) couldn't be written (couldn't write it whole); stopped. What is back is kept.")
            case .notMade(let why), .failed(let why): gone(path); throw stopped("\(piece.leaf) couldn't be written (\(why)); stopped. What is back is kept.")
            }
            done += 1; progress?(done, total)
        }
        var written = Set<String>()                                 // the transcripts this run made (a marker needs its own among them)
        var settingsCreated = false                                 // setup: this run made settings.json (written before its scripts)
        var skillsStarted = Set<String>(), skillsSkipped = Set<String>()
        for piece in p.transcripts + p.files + p.setupPieces + p.taskPrompts {
            if stop() { throw stopped("Stopped by you. What is back is kept.") }
            // a skill is added whole or not at all: when its first file is about to be written, the folder must still be absent (one that
            // appeared since the plan is "Different here" now: nothing is merged into it)
            if piece.kind == .setup, piece.dirs.count >= 2, piece.dirs[0] == "skills" {
                let skill = piece.dirs[1]
                if skillsSkipped.contains(skill) { done += 1; progress?(done, total); continue }
                if !skillsStarted.contains(skill), let tree = code {
                    var appeared = false
                    if case .dir(let sfd) = tree.dir(["skills"], create: false) {
                        var st = stat(); appeared = fstatat(sfd, skill, &st, AT_SYMLINK_NOFOLLOW) == 0; close(sfd)
                    }
                    if appeared { skillsSkipped.insert(skill); r.problems.append("skill \(skill) appeared meanwhile; left as it is."); done += 1; progress?(done, total); continue }
                    skillsStarted.insert(skill)
                }
            }
            // a retention marker only with its transcript made by this run (the plan saw it planned; it may have appeared since)
            if piece.kind == .file, let id = ExportCommon.markerID(piece.leaf), !written.contains((piece.dirs + [id + ".jsonl"]).joined(separator: "/")) {
                done += 1; progress?(done, total); continue
            }
            guard let tree = code, let f = reader.file(piece.rel) else { throw stopped("A file in the backup changed while restoring; stopped. What is back is kept.") }
            defer { close(f.fd) }
            // the backup file's hash is known before anything is made: the step says what the file must be, so a crash
            // between the clone and its line is still undone (and finished) exactly
            guard let want = sha(fd: f.fd) else { throw stopped("A file in the backup couldn't be read; stopped. What is back is kept.") }
            let before = tree.made.count
            let opened = tree.dir(piece.dirs, create: true)
            madeDirs(tree, since: before)
            guard case .dir(let dfd) = opened else { throw stopped(piece.kind == .setup ? "A folder for Claude Code's setup is a link or can't be made; stopped. What is back is kept." : "A folder under projects is a link or can't be made; stopped. What is back is kept.") }
            defer { close(dfd) }
            let path = (t.codeDir as NSString).appendingPathComponent(piece.dest)
            journal.add(Event(op: "intent", kind: piece.kind == .transcript ? .transcript : piece.kind == .setup ? .setup : .file, path: path, sha: want, bytes: Int64(f.st.st_size)), sync: true)
            // setup is written 0600, or 0700 for a file the manifest marks executable (the descriptor of the clone this run made, nothing
            // else); a script only when this run made the settings.json that names it (else it stays 0600 and is said)
            var exec = piece.exec
            if exec, piece.kind == .setup, Setup.unit(of: piece.rel.dropFirst().joined(separator: "/")).kind == .script, !settingsCreated {
                exec = false
                r.problems.append("\(piece.leaf): not made executable, because settings.json wasn't added by this run: make it executable yourself if a hook should run it.")
            }
            switch cloneNew(from: f.fd, st: f.st, expected: want, dfd, piece.leaf, mode: piece.kind == .setup ? (exec ? 0o700 : 0o600) : nil) {
            case .created(let hash):
                journal.add(Event(op: "done", kind: nil, path: path, sha: hash, bytes: nil), sync: false)
                if piece.kind == .setup, piece.rel == ["setup", "settings.json"] { settingsCreated = true }
                if piece.kind == .transcript { written.insert((piece.dirs + [piece.leaf.lowercased()]).joined(separator: "/")) }
            case .exists: gone(path); r.problems.append("\(piece.leaf) appeared meanwhile; left as it is."); continue
            case .differs:
                // never taken away by name: a running session may have written to it since it was made
                gone(path); r.problems.append("\(piece.leaf): what landed isn't the backup's file; left as it is."); continue
            case .failed(let why): gone(path); throw stopped("\(piece.leaf) couldn't be written (\(why)); stopped. What is back is kept.")
            }
            done += 1; progress?(done, total)
        }
        if p.setupPieces.contains(where: { $0.rel == ["setup", "settings.json"] }) {
            // a hook or status line that points at something that isn't on this Mac (after what this run added): said, not guessed at
            for w in setupMissingPaths(t) where !r.problems.contains(w) { r.problems.append(w) }
        }
        r.finished = Date()
        try store.save(r)
        guard var out = load(r.id) else { return r }
        sweepTemps(out)
        out.problems = r.problems
        return out
    }

    /// A file brought back as a clone (or a real copy) of the backup's, never over one (SessionsSupport).
    typealias Cloned = SessionsSupport.Cloned
    static func cloneNew(from src: Int32, st: stat, expected: String?, _ dir: Int32, _ name: String, mode: mode_t? = nil) -> Cloned {
        SessionsSupport.cloneNew(from: src, st: st, expected: expected, dir, name, mode: mode)
    }

    // MARK: Undo

    /// Takes back exactly what a run put back: each file it made, if it is still the file it made (same bytes; also a file
    /// it had written down but not yet marked, a crash's leftover), and the folders it made, if empty. Anything changed
    /// since stays and is said. Every folder above a file is opened without following a link and the file is taken away
    /// through its folder's descriptor after its inode was checked again. The window must be closed when window files are
    /// among them, and is asked before each: if it opens, the undo stops with what is taken back kept (Undo again).
    @discardableResult
    static func undo(_ id: String, mark: String? = nil, windowClosed: () -> Bool, now: Date = Date()) throws -> Receipt {
        let lock: FlowLock.Held
        do { lock = try FlowGate.takeLock() } catch { throw RestoreError("\(error)") }
        defer { lock.release() }
        guard var r = load(id) else { throw RestoreError("No receipt for that restore.") }
        guard r.undone == nil else { return r }
        // left as it is: closed as it stands, so Undo no longer applies (as a switch left as it is)
        if let left = r.leftAsIs { throw RestoreError("It was left as it is on \(SessionsSupport.dateWords(left)), so Undo no longer applies.") }
        // a default-profile move whose old profile was kept as a standby account or removed: not undone any more
        if let why = DefaultMoveReceipts.undoRefusal(receipt: id) { throw RestoreError(why) }
        if let why = RestoreReceipts.restoreBlocker(profile: r.profile, except: r.id) { throw RestoreError(why) }
        if r.windowTouched {
            if let why = markerBlocker(profile: r.profile, dataDir: r.dataDir, own: mark) { throw RestoreError(why) }
            guard windowClosed() else { throw RestoreError("Quit the profile's Claude window first, then Undo.") }
            sweepTemps(r)
        }
        // a move's side files the import wrote (SessionsSideApply.swift) go first: their history lines and trust name the folders the
        // sessions were pointed at
        if !SideFiles.linked(restore: id).isEmpty {
            do { r.problems += try SideFiles.undoLinked(restore: id, windowClosed: windowClosed) }
            catch { throw RestoreError(PlainWords.why(error)) }
        }
        // the folders an import's sessions were pointed at (SessionsRepoint.swift) are taken back first, so what this restore wrote is
        // where it wrote it again; a session resumed since stays re-pointed (said)
        if !SessionsRepoint.linked(restore: id).isEmpty {
            do { r.problems += try SessionsRepoint.undoLinked(restore: id, windowClosed: windowClosed) }
            catch { throw RestoreError(PlainWords.why(error)) }
        }
        // which Claude Code sessions run: one `ps`, only when transcripts are among what is taken back. If it can't be read,
        // nothing is taken back (a failed look must not turn the undo into a no-op recorded as done).
        // (only for a transcript step that isn't settled and whose file is still there: a fully taken-back restore needs no look)
        var running = Set<String>()
        let needsLook = r.steps.contains { s in
            guard (s.kind == .transcript || s.kind == .file), !s.settled else { return false }
            var st = stat()
            return lstat(s.path, &st) == 0
        }
        if needsLook {
            guard let live = runningSessions() else {
                throw RestoreError("It couldn't be checked which Claude Code sessions run; nothing was taken back. Try again.")
            }
            running = live
        }
        var left = 0                                   // restored transcripts left in place because a session holds them
        var gone: [String: Int] = [:]                  // a folder the receipt wrote into that can't be opened: how many steps it holds
        let journal = openJournal(r.id)                // each step an Undo is done with is written down, so a second Undo skips it
        for step in r.steps.reversed() {
            if step.settled { continue }
            let name = (step.path as NSString).lastPathComponent
            var leaveOpen = false                      // a restored transcript a session holds, or a stop: not settled
            defer { if !leaveOpen { journal?.add(Event(op: "settled", kind: nil, path: step.path, sha: nil, bytes: nil), sync: false) } }
            if step.inWindow, !windowClosed() {
                leaveOpen = true
                r.problems.append("The Claude window opened during the undo; stopped. What is taken back stays so: Undo again once it is closed.")
                try? store.save(r)
                throw RestoreError("The profile's Claude window opened during the undo; stopped. Undo again once it is closed.")
            }
            guard let b = base(of: step.path, r), let rel = relative(step.path, under: b) else {
                r.problems.append("\(name) isn't under the folder this restore wrote into; left as it is."); continue
            }
            // The folder the receipt wrote into is gone (moved, renamed, unplugged): none of its files can be checked, so each
            // is left as it is, and that is said once for the folder, not once per file.
            guard let tree = Tree(path: b) else { gone[b, default: 0] += 1; continue }
            switch tree.dir(Array(rel.dropLast()), create: false) {
            case .absent: continue                                                       // its folder is gone, so it is
            case .blocked: r.problems.append("\(name): a folder above it is a link or can't be opened; left as it is."); continue
            case .dir(let pfd):
                defer { close(pfd) }
                let leaf = rel.last!
                var st = stat()
                guard fstatat(pfd, leaf, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }       // already gone
                if step.kind == .dir {
                    if (st.st_mode & S_IFMT) == S_IFDIR { unlinkat(pfd, leaf, AT_REMOVEDIR) }   // only a folder, and only when empty
                    continue
                }
                guard (st.st_mode & S_IFMT) == S_IFREG, st.st_nlink == 1 else { r.problems.append("\(name) isn't the file this restore made; left as it is."); continue }
                let fd = openat(pfd, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                guard fd >= 0 else { r.problems.append("\(name) couldn't be opened; left as it is."); continue }
                var opened = stat()
                let have = sha(fd: fd)
                let sameFile = fstat(fd, &opened) == 0 && opened.st_ino == st.st_ino && opened.st_dev == st.st_dev
                close(fd)
                guard let expected = step.sha, have == expected, sameFile else { r.problems.append("\(name) changed since; left as it is."); continue }
                // the restore's own in-use rule: a restored transcript a running Claude Code session holds but hasn't written to
                // yet still matches its hash; taking it away would pull the file from under that session. Left, and listed.
                if step.kind == .transcript || step.kind == .file {
                    let top = rel.count == 3 && leaf.hasSuffix(".jsonl")
                    let session = top ? String(leaf.dropLast(".jsonl".count)).lowercased() : rel.count >= 4 ? rel[2].lowercased() : ""
                    let age = now.timeIntervalSince(Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec)))
                    if running.contains(session) || (top && age < recent) {
                        left += 1; leaveOpen = true
                        r.problems.append("\(name): a running Claude Code session holds it (or it was written to a moment ago); left in place.")
                        continue
                    }
                }
                var again = stat()
                guard fstatat(pfd, leaf, &again, AT_SYMLINK_NOFOLLOW) == 0, again.st_ino == st.st_ino, again.st_dev == st.st_dev else {
                    r.problems.append("\(name) changed while it was being taken away; left as it is."); continue
                }
                if unlinkat(pfd, leaf, 0) != 0 { leaveOpen = true; r.problems.append("\(name) couldn't be taken away.") }
            }
        }
        for (folder, n) in gone.sorted(by: { $0.key < $1.key }) {
            r.problems.append(goneWords(folder, files: n))
        }
        // the same line from an earlier try is said once
        var seen = Set<String>()
        r.problems = r.problems.filter { seen.insert($0).inserted }
        r.undoLeft = left
        if left == 0 { r.undone = now }                // otherwise it stays open: Undo again, once the session has ended, takes the rest
        else {
            let words = "\(left) restored \(left == 1 ? "transcript is" : "transcripts are") held by a running Claude Code session: left in place. The receipt stays open; Undo again once it has ended takes the rest."
            if !r.problems.contains(words) { r.problems.append(words) }
        }
        try store.save(r)
        let out = load(id) ?? r
        sweepTemps(out)
        return out
    }

    // MARK: Leave it as it is

    /// "Leave it as it is" on a restore or import that stopped half way (or was only partly undone), as on a switch
    /// (SwitchEngine.leaveAsIs): for when neither Finish nor Undo can complete (its backup is gone, say). Nothing is written,
    /// moved or deleted in the profile's folders: what it wrote stays as it is, and the backup isn't touched now (it is no
    /// longer kept for this receipt, so Retention may take it later). The receipt is closed as it stands, so it no longer
    /// holds up a switch, restore or import of the profile, and Finish and Undo no longer apply to it. The temp files of
    /// ours a stop left beside the window's entries (only names with this receipt's prefix) go, as when a restore
    /// finishes. Under the one lock (refused while a restore, import, move or switch runs), and refused while a page's
    /// restore or Undo holds the window for it. The move to the default profile's own restore is finished or undone with
    /// the move (movesRestore). What stays, in words ("" when there is nothing open to close).
    @discardableResult
    static func leaveAsIs(_ id: String, now: Date = Date()) throws -> String {
        let lock: FlowLock.Held
        do { lock = try FlowGate.takeLock() } catch { throw RestoreError("\(error)") }
        defer { lock.release() }
        guard let r = load(id), r.unfinished else { return "" }
        if movesRestore(id) {
            throw RestoreError("This restore is the move to the default profile's: finish or undo the move in Settings ▸ General.")
        }
        if !r.dataDir.isEmpty, let m = SwitchMarker.current(FolderKey.canonical(r.dataDir)), m.profile == r.profile, m.standby.hasPrefix("restore-") {
            throw RestoreError("A restore of this Claude window is under way (since \(SessionsSupport.dateWords(m.started))). Wait for it to end.")
        }
        try closeAsIs(r, now: now)
        // (no count: unchecked window steps and an earlier partial Undo make any number of files there a guess)
        // the backup is said only when its place can be looked at; a place on a disk that isn't plugged in says nothing
        let what = "Left as it is: what it \(r.importedFrom != nil ? "added" : "put back") stays as it is; nothing is undone"
        guard let there = backupThere(profile: r.profile, backup: r.backup, place: r.backupPlace) else { return what + "." }
        return what + ", and " + (there ? "the backup it read from is no longer kept for it." : "its backup isn't there any more.")
    }

    /// Closes an open receipt as it stands, under the caller's lock (leaveAsIs here, and the default-profile move's own Leave
    /// it as it is, DefaultProfile.leaveAsIs): marked left, and only the temp files of ours a stop left (this receipt's prefix)
    /// go, as when a restore finishes. Nothing else is written, moved or deleted.
    static func closeAsIs(_ r: Receipt, now: Date) throws {
        var r = r
        r.leftAsIs = now
        do { try store.save(r) } catch { throw RestoreError("The receipt couldn't be saved; nothing changed.") }
        sweepTemps(r)
    }

    /// Whether a backup is there, or nil when its place can't be looked at (as prune: its folder for this profile isn't there,
    /// a disk that isn't plugged in, say).
    static func backupThere(profile: String, backup: String, place: String) -> Bool? {
        SessionsBackup.there(profile: profile, id: backup, place: URL(fileURLWithPath: place))
    }

    /// Whether this restore is the move to the default profile's: the one a move's record names, or, for a crash between the
    /// engine's first write and the record's (attachReceipt), the one an open move finds by its backup (DefaultMoveReceipts.restoreFor).
    static func movesRestore(_ id: String) -> Bool {
        DefaultMoveReceipts.record(forReceipt: id) != nil || DefaultMoveReceipts.all().contains { $0.open && DefaultMoveReceipts.restoreFor($0)?.id == id }
    }

    /// What Undo says, once per folder, when the folder a restore wrote into isn't there any more: usually the profile's
    /// Claude Code folder was moved or renamed after the restore (the receipt names the path it had then).
    static func goneWords(_ folder: String, files n: Int) -> String {
        "\(tilde(folder)) isn't there any more (moved, renamed or not plugged in), so the \(n) \(n == 1 ? "file" : "files") this restore put in it couldn't be checked and \(n == 1 ? "was" : "were") left as \(n == 1 ? "it is" : "they are"). If the folder was moved, they are in its new place: delete them there by hand, or move the folder back and Undo again."
    }

    /// The last import of this profile that is finished and not undone (Undo last import, in Settings ▸ the profile ▸
    /// Sessions, opens its page): newest first. One an Undo only half did (a session held some transcripts) still counts.
    static func lastImport(of profile: String) -> Receipt? {
        headers().first { $0.profile == profile && $0.importedFrom != nil && $0.finished != nil && $0.undone == nil && !carriedOver($0) }
    }

    /// An import made into a window's data folder that a default-profile move has since carried over to the usual app (and
    /// that move isn't undone): its own Undo would change only the old folder, so it isn't offered; Undo this move takes the
    /// sessions out of the usual app (SessionsCard says so).
    static func carriedOver(_ r: Receipt) -> Bool {
        guard !r.dataDir.isEmpty else { return false }
        return DefaultMoveReceipts.all().contains {
            $0.profile == r.profile && $0.receipt != nil && $0.undone == nil && !$0.oldDataDir.isEmpty && $0.started > r.started
                && FolderKey.canonical($0.oldDataDir) == FolderKey.canonical(r.dataDir)
        }
    }

    /// How many finished restores of a profile read from this backup and weren't undone: their receipts go with the backup.
    static func finishedRestores(of backup: String, profile: String, place: String) -> Int {
        let here = FolderKey.canonical(place)
        return headers().filter { $0.backup == backup && $0.profile == profile && $0.finished != nil && $0.undone == nil && $0.undoLeft == 0
            && FolderKey.canonical($0.backupPlace) == here }.count
    }

    /// How many restores from this backup an Undo only half did (a session held some of its transcripts): they keep their
    /// receipts, and Undo again can finish them; they don't need the backup.
    static func halfUndoneRestores(of backup: String, profile: String, place: String) -> Int {
        let here = FolderKey.canonical(place)
        return headers().filter { $0.backup == backup && $0.profile == profile && $0.undone == nil && $0.leftAsIs == nil && $0.undoLeft > 0
            && FolderKey.canonical($0.backupPlace) == here }.count
    }

    // MARK: old receipts

    /// The receipts of restores whose backup is gone, or 30 days old (SessionsBackup.pruneRestores, which a backup's own deletion runs
    /// too).
    static func prune(profile: String? = nil, now: Date = Date()) { SessionsBackup.pruneRestores(profile: profile, now: now) }
}

extension SessionsRestore.Target {
    init(_ e: AccountEntry) {
        let s = SessionsBackup.Source(e)
        self.init(profile: e.id, dataDir: s.dataDir, codeDir: s.codeDir, inUse: e.seat.map(SeatID.init), seats: e.seats.map(SeatID.init))
    }
}

extension SessionsRestore.Plan: StagedFiles {
    /// What a re-point asks of the plan (SessionsRepoint.staged).
    var stagedEntries: [[String]] { entries.map(\.rel) }
    var stagedTranscripts: [[String]] { transcripts.map(\.rel) }
}

extension SessionsRestore.Plan {
    /// Restore and Import show the Would be deleted row only when something is to say.
    var showsWouldDelete: Bool { tally.shows }
    /// Keep for 90 days can help: some of the transcripts would be kept by it.
    var canKeepLonger: Bool { tally.canKeepLonger }
    var wouldDeleteWords: String { tally.words(retention) }
}
