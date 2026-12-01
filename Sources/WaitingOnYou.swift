// Waiting on you: a profile's Claude Code sessions that wait for the person (a permission, a question) or have ended a turn
// (finished, paused, stopped), on the card, in the menu bar, as a notification and in Settings ▸ the profile.
//
// cl_kit's ClaudeAuth (26.11.12) has the facts: `Waiting` (the helper script and its hook entries, install and remove in the
// profile's settings.json, whether Claude Code switches such helpers off, and the Board: the log plus Claude Code's session
// files reduced to the rows). Here: the profile's choice, where cl_audit keeps the helper, the logs and the copies, the
// words, and the agent's watch (WaitingWatch: the Board every 3 s, the rows into the record, the notifications). Everything
// that draws reads the record's lines (StatusRecord.waiting), never Claude Code's files.

import ClaudeAuth
import Foundation

/// The profile's choice, saved in the profiles file. nil on the entry: off.
struct WaitingChoice: Codable, Hashable {
    var notify: WaitingNotify = .needsYou
    var sound = true

    init(notify: WaitingNotify = .needsYou, sound: Bool = true) { self.notify = notify; self.sound = sound }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notify = (try? c.decodeIfPresent(WaitingNotify.self, forKey: .notify)) ?? .needsYou
        sound = (try? c.decodeIfPresent(Bool.self, forKey: .sound)) ?? true
    }
    private enum CodingKeys: String, CodingKey { case notify, sound }

    /// Settings' folded line: "on · needs you".
    var summary: String { "on · \(notify.summary)" }
}

/// Which rows notify: none, those that need the person (the default), or those and a turn that ended.
enum WaitingNotify: String, Codable, CaseIterable {
    case off, needsYou, finished

    var title: String {
        switch self {
        case .off: return "Off"
        case .needsYou: return "Needs you"
        case .finished: return "+ Finished"
        }
    }
    var summary: String {
        switch self {
        case .off: return "no notifications"
        case .needsYou: return "needs you"
        case .finished: return "needs you + finished"
        }
    }

    /// This row notifies: a permission or a question unless off; a turn that ended (finished, paused, stopped) only with
    /// + Finished, and never for a session in the Claude app (it tells of a finished turn itself).
    func notifies(_ l: WaitingLine) -> Bool {
        switch self {
        case .off: return false
        case .needsYou: return l.needsYou
        case .finished: return l.needsYou || (l.ended && l.desktop != true)
        }
    }
}

extension WaitingLine {
    /// The kit's row as the record keeps it; `desktop`: the session runs in the Claude app.
    init(_ r: Waiting.Row, desktop: Bool?) {
        self.init(session: r.session, folder: r.folder, reason: r.reason.rawValue, since: r.since, desktop: desktop)
    }

    /// A turn that ended: finished, paused (its background tasks still running) or stopped on an error.
    var ended: Bool { [Waiting.Reason.finished, .paused, .failed].map(\.rawValue).contains(reason) }

    /// The row's words.
    var words: String {
        switch Waiting.Reason(rawValue: reason) {
        case .needsPermission?: return "Needs permission"
        case .question?: return "Question"
        case .finished?: return "Finished"
        case .paused?: return "Paused"
        case .failed?: return "Stopped"
        case nil: return "Waiting"
        }
    }

    /// The notification's words, after the profile's name.
    var alertWords: String {
        switch Waiting.Reason(rawValue: reason) {
        case .needsPermission?: return "needs permission"
        case .question?: return "has a question"
        case .finished?: return "finished"
        case .paused?: return "paused"
        case .failed?: return "stopped"
        case nil: return "waits"
        }
    }

    /// The folder's name, or "a session" when the hook named none.
    var folderWords: String { folder.isEmpty ? "a session" : folder }

    /// How long it has waited: "now", "4 min", "1 h 5 min".
    func age(now: Date = Date()) -> String {
        let m = Int(max(0, now.timeIntervalSince(since)) / 60)
        if m < 1 { return "now" }
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

enum WaitingOnYou {
    /// cl_audit's own folder for it: the helper, the logs, the copies of settings files. Never in a Claude Code folder.
    static var folder: URL { AppPlaces.folder.appendingPathComponent("waiting") }
    /// The helper script (the kit's, written by cl_audit; every profile's entries run this one).
    static var helper: URL { folder.appendingPathComponent("helper.zsh") }
    static func logURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).log") }
    /// The copies of a profile's settings.json kept before each change (the newest 5 per profile).
    static var copies: URL { folder.appendingPathComponent("settings-copies") }

    /// cl_audit's bundle, named in the entries: the helper does nothing once it's gone. The agent is inside it.
    static var app: String {
        if Agent.isAgent, let parent = LegacyCleanup.agentParentApp() { return parent.path }
        return Bundle.main.bundlePath
    }

    /// The profile's Claude Code folder, as the kit takes it.
    static func folder(_ e: AccountEntry) -> AuthFolder { Account(e).authFolder }

    /// What the profile's Claude Code settings say now.
    enum State: Equatable {
        case on
        case off
        /// Claude Code runs no helpers like this one here (disableAllHooks, or an administrator's hooks only).
        case blocked
    }

    static func state(_ id: String, folder f: AuthFolder, app: String = app) -> State {
        if Waiting.hooksOff(folder: f) != nil { return .blocked }
        return Waiting.installed(helper: helper.path, log: logURL(id).path, app: app, folder: f) ? .on : .off
    }

    /// Why it couldn't be turned on or off, in cl_audit's words (never "hooks", never a file's name).
    enum Problem: Error, Equatable {
        case blocked
        case claudeTooOld(found: String?)
        case settings(ClaudeSettings.Refusal)
        case helper

        var words: String {
            switch self {
            case .blocked:
                return "Claude Code's settings for this profile switch off helpers like this one, so cl_audit can't see when a session waits."
            case .claudeTooOld(let found?):
                return "This needs Claude Code \(Waiting.minimumClaude) or later; this profile's is \(Waiting.version(in: found).map { $0.map(String.init).joined(separator: ".") } ?? found)."
            case .claudeTooOld(nil):
                return "Claude Code wasn't found for this profile, or didn't say its version. This needs Claude Code \(Waiting.minimumClaude) or later."
            case .helper:
                return "cl_audit couldn't put its helper in place, so nothing was changed."
            case .settings(let r):
                switch r {
                case .changedMeanwhile: return "Claude Code changed this profile's settings at the same moment, so nothing was changed. Try again."
                case .readOnly, .notOwned: return "This profile's Claude Code settings can't be changed by cl_audit, so nothing was changed."
                case .notJSON, .notObject, .wrongShape, .unsafeEdit:
                    return "This profile's Claude Code settings are written in a way cl_audit doesn't change, so they were left as they are."
                case .link, .hardLink:
                    return "This profile's Claude Code settings are shared with another place, so cl_audit leaves them as they are."
                case .noFolder: return "This profile's Claude Code folder isn't there."
                default: return "This profile's Claude Code settings couldn't be changed, so nothing was changed."
                }
            }
        }
    }

    /// `claude --version` for the profile's folder, as the kit asks it. Blocks: off the main thread.
    static func claudeVersion(_ f: AuthFolder) -> String? {
        guard let claude = ClaudeCLI.find() else { return nil }
        return Waiting.claudeVersion(claude: claude, folder: f, base: ProcessInfo.processInfo.environment)
    }

    /// Turns it on in the profile's Claude Code settings: the helper written, the log made, the entries added after a copy
    /// of the file as it was. Blocks (the version is asked of Claude Code): off the main thread.
    static func turnOn(_ id: String, folder f: AuthFolder, app: String = app, claudeVersion: String?, now: Date = Date()) -> Result<Void, Problem> {
        if Waiting.hooksOff(folder: f) != nil { return .failure(.blocked) }
        guard Waiting.versionOK(claudeVersion) else { return .failure(.claudeTooOld(found: claudeVersion)) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard Waiting.writeHelper(to: helper) else { return .failure(.helper) }
        let log = logURL(id)
        if !FileManager.default.fileExists(atPath: log.path) {
            FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        do {
            try Waiting.install(helper: helper.path, log: log.path, app: app, folder: f, backup: copy(id, "on", now: now),
                                claudeVersion: claudeVersion)
            prune(id)
            return .success(())
        } catch let r as ClaudeSettings.Refusal {
            return .failure(.settings(r))
        } catch let r as Waiting.Refusal {
            if case .claudeTooOld(let found, _) = r { return .failure(.claudeTooOld(found: found)) }
            return .failure(.helper)
        } catch {
            return .failure(.helper)
        }
    }

    /// Takes cl_audit's entries out of the profile's Claude Code settings (a copy kept first); the log, its older part and
    /// its pending marks go. The helper stays for the other profiles.
    static func turnOff(_ id: String, folder f: AuthFolder, now: Date = Date()) -> Result<Void, Problem> {
        let log = logURL(id).path
        defer { for p in [log, log + ".1", Waiting.pending(log)] { try? FileManager.default.removeItem(atPath: p) } }
        do {
            try Waiting.remove(helper: helper.path, folder: f, backup: copy(id, "off", now: now))
            prune(id)
            return .success(())
        } catch let r as ClaudeSettings.Refusal {
            return .failure(.settings(r))
        } catch {
            return .failure(.helper)
        }
    }

    /// Exactly what turning it on adds, for Details (read only).
    static func details(_ id: String, app: String = app) -> String { Waiting.details(helper: helper.path, log: logURL(id).path, app: app) }

    /// Where the copy of the file before a change goes: one name per change (on and off never share one).
    static func copy(_ id: String, _ kind: String, now: Date) -> URL {
        try? FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return copies.appendingPathComponent("\(id)-\(Int(now.timeIntervalSince1970 * 1000))-\(kind).json")
    }

    /// The newest 5 copies kept per profile.
    static func prune(_ id: String) {
        func stamp(_ n: String) -> Int { Int(n.dropFirst(id.count + 1).split(separator: "-").first ?? "") ?? 0 }
        let mine = ((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? [])
            .filter { $0.hasPrefix("\(id)-") && $0.hasSuffix(".json") && stamp($0) > 0 }.sorted { stamp($0) > stamp($1) }
        for old in mine.dropFirst(5) { try? FileManager.default.removeItem(at: copies.appendingPathComponent(old)) }
    }

    /// A count as a badge's words: "9+" beyond nine.
    static func badge(_ n: Int) -> String { n > 9 ? "9+" : "\(n)" }

    /// The session with this pid runs in the Claude app: its sessions/<pid>.json says entrypoint claude-desktop (the agent
    /// only; at most 64 KB, never through a link). Only the entrypoint is looked at.
    static func desktop(pid: Int32, configDir: String) -> Bool {
        let p = URL(fileURLWithPath: configDir).appendingPathComponent("sessions/\(pid).json").path
        let fd = open(p, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard let d = try? h.read(upToCount: 65536), d.count < 65536,
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return false }
        return j["entrypoint"] as? String == "claude-desktop"
    }
}

/// The agent's look at one profile's waits (one per reader): the kit's Board while it's on, its rows as the record's lines,
/// what to notify and what to take back.
struct WaitingWatch {
    /// What one look found.
    struct Step: Equatable {
        var changed = false
        var post: [WaitingLine] = []
        /// The keys of notifications to take back (their rows cleared, or it was switched off).
        var clear: [String] = []
    }

    private(set) var lines: [WaitingLine] = []
    private var board: Waiting.Board?
    private var boardFor: String?
    /// The keys notified and still showing.
    private(set) var notified: Set<String> = []
    private var desktopByPid: [Int32: Bool] = [:]

    /// One look. `choice` nil: off (the board goes, its notifications are taken back).
    mutating func look(log: String, folder: AuthFolder, choice: WaitingChoice?,
                       makeBoard: (String, AuthFolder) -> Waiting.Board = { Waiting.Board(log: $0, folder: $1) },
                       desktop: (Int32) -> Bool) -> Step {
        guard let choice else {
            board = nil; boardFor = nil; desktopByPid = [:]
            let step = Step(changed: !lines.isEmpty, post: [], clear: notified.sorted())
            lines = []; notified = []
            return step
        }
        let key = log + "\n" + folder.path
        if board == nil || boardFor != key { board = makeBoard(log, folder); boardFor = key }
        let u = board!.refresh()
        let pids = Set(u.rows.compactMap(\.pid))
        desktopByPid = desktopByPid.filter { pids.contains($0.key) }
        func line(_ r: Waiting.Row) -> WaitingLine {
            // (whether a session runs in the Claude app matters only for a turn that ended: Finished's notification)
            guard !r.reason.needsYou, let pid = r.pid else { return WaitingLine(r, desktop: nil) }
            if desktopByPid[pid] == nil { desktopByPid[pid] = desktop(pid) }
            return WaitingLine(r, desktop: desktopByPid[pid] == true ? true : nil)
        }
        let next = u.rows.map(line)
        return step(next, arrived: u.arrived.map(line), choice: choice)
    }

    /// The rows now and the ones new to the person (the kit's `arrived`: at launch only those under 2 minutes old): what
    /// the choice notifies of them, and the notifications of rows gone.
    mutating func step(_ next: [WaitingLine], arrived: [WaitingLine], choice: WaitingChoice) -> Step {
        let keys = Set(next.map(\.key))
        let post = arrived.filter { choice.notify.notifies($0) && !notified.contains($0.key) && keys.contains($0.key) }
        let clear = notified.subtracting(keys).sorted()
        notified.subtract(clear)
        notified.formUnion(post.map(\.key))
        let step = Step(changed: next != lines, post: post, clear: clear)
        lines = next
        return step
    }

    /// A notification's id: the profile, the session and the reason (a repeat replaces it, never stacks).
    static func id(_ profile: String, key: String) -> String { "waiting.\(profile).\(key)" }

    /// Its one line: "Claude Main: needs permission · my-app".
    static func title(_ name: String, _ l: WaitingLine) -> String { "Claude \(name): \(l.alertWords) · \(l.folderWords)" }
}
