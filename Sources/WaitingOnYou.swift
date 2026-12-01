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
import UserNotifications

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
}

/// Which rows notify: none, those that need the person (the default), or those and a turn that ended.
enum WaitingNotify: String, Codable, CaseIterable {
    case off, needsYou, finished

    var title: String {
        switch self {
        case .off: return "Off"
        case .needsYou: return "Needs you"
        case .finished: return "Finished too"
        }
    }

    /// This row notifies: a permission or a question unless off; a turn that ended (finished, paused, stopped) only with
    /// Finished too, and never for a session in the Claude app (it tells of a finished turn itself).
    func notifies(_ l: WaitingLine) -> Bool {
        switch self {
        case .off: return false
        case .needsYou: return l.needsYou
        case .finished: return l.needsYou || (l.ended && l.desktop != true)
        }
    }
}

extension WaitingLine {
    /// The kit's row as the record keeps it; desktop: the session runs in the Claude app (its status file's entrypoint).
    init(_ r: Waiting.Row) {
        self.init(session: r.session, folder: r.folder, reason: r.reason.rawValue, since: r.since,
                  desktop: r.entrypoint == "claude-desktop" ? true : nil)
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

    /// cl_audit's bundle, named in the entries: the helper does nothing once it's gone (the agent's is the app it's inside:
    /// LegacyCleanup.thisApp, the one source for it).
    static var app: String { (LegacyCleanup.thisApp ?? Bundle.main.bundleURL).path }

    /// The profile's Claude Code folder, as the kit takes it.
    static func folder(_ e: AccountEntry) -> AuthFolder { Account(e).authFolder }

    /// What the profile's Claude Code settings say now.
    enum State: Equatable {
        case on
        case off
        /// Claude Code runs no helpers like this one here (disableAllHooks, or an administrator's hooks only).
        case blocked
    }

    /// On only while the entries are there as they'd be added now and the helper they run is there to run.
    static func state(_ id: String, folder f: AuthFolder, app: String = app) -> State {
        if Waiting.hooksOff(folder: f) != nil { return .blocked }
        return Waiting.installed(helper: helper.path, log: logURL(id).path, app: app, folder: f)
            && FileManager.default.isExecutableFile(atPath: helper.path) ? .on : .off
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

    /// Takes cl_audit's entries out of the profile's Claude Code settings (a copy kept first); once they're out, the log, its
    /// older part and its pending marks go. Failed: everything stays as it was (the person may turn it off anyway: `forget`).
    /// The helper stays for the other profiles.
    static func turnOff(_ id: String, folder f: AuthFolder, now: Date = Date()) -> Result<Void, Problem> {
        do {
            try Waiting.remove(helper: helper.path, folder: f, backup: copy(id, "off", now: now))
        } catch let r as ClaudeSettings.Refusal {
            return .failure(.settings(r))
        } catch {
            return .failure(.helper)
        }
        prune(id)
        forget(id)
        return .success(())
    }

    /// The profile's log, its older part and its pending marks removed (turned off, or turned off anyway with its entries
    /// left in the settings: the helper then finds no log of a profile it no longer lists).
    static func forget(_ id: String) {
        let log = logURL(id).path
        for p in [log, log + ".1", Waiting.pending(log)] { try? FileManager.default.removeItem(atPath: p) }
    }

    /// What "Turn off anyway" leaves, in plain words.
    static let leftWords = "Turned off. cl_audit's helper is still in this profile's Claude Code settings, which couldn't be changed: it keeps writing a small note for each wait, which cl_audit no longer reads. Turning this on and off again later takes it out."

    /// Turns it off for a profile that is going (removed, uninstalled) or moved to another folder: its entries out of that
    /// folder's settings when they can be, the log removed either way. Blocks: off the main thread.
    static func cleanUp(_ id: String, folder f: AuthFolder) {
        if case .failure(let p) = turnOff(id, folder: f) {
            agentLog.log("waiting on you: \(id, privacy: .public)'s entries couldn't be taken out (\(String(describing: p), privacy: .public))")
            forget(id)
        }
    }

    /// Exactly what turning it on adds, for Details (read only).
    /// The approval's Details: the change turning it on (or off) would make to the profile's Claude Code settings file, from
    /// the kit's own plan for it (nothing written), as a diff; or why it can't be made, in the sheet's refusal words. Reads
    /// the file: off the main thread.
    static func planned(_ id: String, folder f: AuthFolder, on: Bool, app: String = app, claudeVersion: String?) -> WaitingDetails {
        do {
            let c = on ? try Waiting.planInstall(helper: helper.path, log: logURL(id).path, app: app, folder: f, claudeVersion: claudeVersion)
                       : try Waiting.planRemove(helper: helper.path, folder: f)
            return .diff(SettingsDiff(path: tilde(c.path), before: c.before.map { String(decoding: $0, as: UTF8.self) },
                                      after: String(decoding: c.after, as: UTF8.self)))
        } catch let r as ClaudeSettings.Refusal {
            return .refused(Problem.settings(r).words)
        } catch let r as Waiting.Refusal {
            if case .claudeTooOld(let found, _) = r { return .refused(Problem.claudeTooOld(found: found).words) }
            return .refused(Problem.helper.words)
        } catch {
            return .refused(Problem.helper.words)
        }
    }

    /// Where the copy of the file before a change goes: one name per change (on and off never share one).
    static func copy(_ id: String, _ kind: String, now: Date) -> URL {
        try? FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return copies.appendingPathComponent("\(id)-\(Int(now.timeIntervalSince1970 * 1000))-\(kind).json")
    }

    /// The newest 5 copies kept per profile.
    static func prune(_ id: String) {
        let mine = ((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? [])
            .compactMap { n in copyOf(n).flatMap { $0.id == id ? (n, $0.stamp) : nil } }.sorted { $0.1 > $1.1 }
        for (old, _) in mine.dropFirst(5) { try? FileManager.default.removeItem(at: copies.appendingPathComponent(old)) }
    }

    /// A copy's profile and stamp, from its name "<id>-<ms>-on.json" or "-off.json" (the id may hold dashes itself:
    /// "work-2"'s copies are never "work"'s). nil: not a copy's name.
    static func copyOf(_ name: String) -> (id: String, stamp: Int)? {
        guard let base = [("-on.json"), ("-off.json")].first(where: { name.hasSuffix($0) }).map({ String(name.dropLast($0.count)) }),
              let dash = base.lastIndex(of: "-"), let stamp = Int(base[base.index(after: dash)...]), stamp > 0 else { return nil }
        let id = String(base[..<dash])
        return id.isEmpty ? nil : (id, stamp)
    }

    /// The copies of a profile's settings that are kept (removed with the profile).
    static func removeCopies(_ id: String) {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? [] where copyOf(n)?.id == id {
            try? FileManager.default.removeItem(at: copies.appendingPathComponent(n))
        }
    }

    // MARK: notifications

    /// macOS's notification center exists only for an app bundle; a bare binary (the render tool, a check) that asks it is
    /// stopped by macOS. Such a run has nothing to notify and nothing turned off.
    static var inAppBundle: Bool { Bundle.main.bundleIdentifier != nil }

    /// macOS asked once whether cl_audit may notify (only while it hasn't been answered): at launch when a profile has
    /// Waiting on you's notifications on, right after Allow, and when they're set from Off. The agent posts them as cl_audit.
    static func askNotifications() {
        guard inAppBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { s in
            guard s.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                agentLog.log("cl_audit: notifications \(granted ? "allowed" : "not allowed", privacy: .public) (Waiting on you)")
            }
        }
    }

    /// Notifications for cl_audit are turned off in System Settings (answered no, or switched off since).
    static func notificationsDenied() async -> Bool {
        guard inAppBundle else { return false }
        return await withCheckedContinuation { c in
            UNUserNotificationCenter.current().getNotificationSettings { c.resume(returning: $0.authorizationStatus == .denied) }
        }
    }

    static let deniedWords = "Notifications for cl_audit are off in System Settings ▸ Notifications, so none will show. The list still shows here and in the menu bar."

    /// A count as a badge's words: "9+" beyond nine.
    static func badge(_ n: Int) -> String { n > 9 ? "9+" : "\(n)" }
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
    /// The keys notified and still showing (kept by the reader across agent restarts, so a restart never notifies again).
    private(set) var notified: Set<String> = []

    init(notified: Set<String> = []) { self.notified = notified }

    /// The order the rows show in: the ones that need you first (the longest waiting first), then the turns that ended,
    /// the newest first, so a fresh ask is never behind old finished rows in the 3-row window.
    static func order(_ lines: [WaitingLine]) -> [WaitingLine] {
        let needs = lines.filter(\.needsYou).sorted { $0.since < $1.since }
        let rest = lines.filter { !$0.needsYou }.sorted { $0.since > $1.since }
        return needs + rest
    }

    /// One look. `choice` nil: off (the board goes, its notifications are taken back).
    mutating func look(log: String, folder: AuthFolder, choice: WaitingChoice?,
                       makeBoard: (String, AuthFolder) -> Waiting.Board = { Waiting.Board(log: $0, folder: $1) }) -> Step {
        guard let choice else {
            board = nil; boardFor = nil
            let step = Step(changed: !lines.isEmpty, post: [], clear: notified.sorted())
            lines = []; notified = []
            return step
        }
        let key = log + "\n" + folder.path
        if board == nil || boardFor != key { board = makeBoard(log, folder); boardFor = key }
        let u = board!.refresh()
        return step(Self.order(u.rows.map(WaitingLine.init)), arrived: u.arrived.map(WaitingLine.init), choice: choice)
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

/// What the approval's Details shows: the change as a diff, or why it can't be made.
enum WaitingDetails: Equatable {
    case diff(SettingsDiff)
    case refused(String)
}

/// A file's change shown like `git diff`: its path (home as "~"), then hunks, each an "@@ -a,b +c,d @@" line and its
/// lines with 3 lines of context around the changes: "+" added, "-" removed, " " as it was. Made line by line from the
/// text before (nil: no file yet, every line added) and after, with Swift's CollectionDifference. No change: no hunks.
struct SettingsDiff: Equatable {
    enum Kind: Equatable { case hunk, context, added, removed }
    struct Line: Equatable { var kind: Kind; var text: String }
    let path: String
    let newFile: Bool
    let lines: [Line]
    var isEmpty: Bool { lines.isEmpty }

    /// A text's lines; a last line ending in a newline gives no empty line after it.
    static func split(_ s: String) -> [String] {
        var l = s.components(separatedBy: "\n")
        if l.last == "" { l.removeLast() }
        return l
    }

    init(path: String, before: String?, after: String, context: Int = 3) {
        self.path = path; newFile = before == nil
        let b = Self.split(before ?? ""), a = Self.split(after)
        var gone = Set<Int>(), put = Set<Int>()
        for c in a.difference(from: b) {
            switch c {
            case .remove(let o, _, _): gone.insert(o)
            case .insert(let o, _, _): put.insert(o)
            }
        }
        // the whole script, each line with where it stands on each side (0-based: the next line before and after it)
        struct Op { let kind: Kind; let text: String; let old: Int; let new: Int }
        var ops: [Op] = [], i = 0, j = 0
        while i < b.count || j < a.count {
            if i < b.count, gone.contains(i) { ops.append(Op(kind: .removed, text: b[i], old: i, new: j)); i += 1 }
            else if j < a.count, put.contains(j) { ops.append(Op(kind: .added, text: a[j], old: i, new: j)); j += 1 }
            else if i < b.count, j < a.count { ops.append(Op(kind: .context, text: b[i], old: i, new: j)); i += 1; j += 1 }
            else { break }
        }
        // the hunks: each change with its context, changes closer than twice the context in one hunk
        let changed = ops.indices.filter { ops[$0].kind != .context }
        var out: [Line] = [], k = 0
        while k < changed.count {
            let start = max(changed[k] - context, 0)
            var end = min(changed[k] + context, ops.count - 1)
            while k + 1 < changed.count, changed[k + 1] - context <= end + 1 { k += 1; end = min(changed[k] + context, ops.count - 1) }
            let part = ops[start...end], first = part.first!
            let oldCount = part.filter { $0.kind != .added }.count, newCount = part.filter { $0.kind != .removed }.count
            out.append(Line(kind: .hunk, text: "@@ -\(oldCount == 0 ? first.old : first.old + 1),\(oldCount) +\(newCount == 0 ? first.new : first.new + 1),\(newCount) @@"))
            for o in part { out.append(Line(kind: o.kind, text: (o.kind == .added ? "+" : o.kind == .removed ? "-" : " ") + o.text)) }
            k += 1
        }
        lines = out
    }
}
