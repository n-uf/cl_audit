// Waiting on you: a profile's Claude Code sessions that wait for the person (a permission, a question) or have finished
// a turn, on the card, in the menu bar, as a notification and in Settings ▸ the profile.
//
// The helper (a hook in the profile's Claude Code settings.json, added only after the person's Allow) runs cl_audit's own
// program with --waiting-hook, which appends one line per event to the profile's log here (AppPlaces.folder/waiting/<id>.log).
// The agent's reader reads the log and Claude Code's status files every 3 s (WaitingWatch), reduces them to the rows (the
// kit's WaitingList) and writes them into the profile's record; everything that draws reads the record, never Claude Code's
// files. Notifications are the agent's too (WaitingAlerts).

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

/// Which waits notify: none, those that need the person (the default), or those and a finished turn.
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

    /// This row notifies: a permission or a question unless off; a finished turn only with + Finished, and never for a session
    /// in the Claude app (it notifies a finished turn itself).
    func notifies(_ r: WaitingRow) -> Bool {
        switch self {
        case .off: return false
        case .needsYou: return r.reason.needsYou
        case .finished: return r.reason.needsYou || r.desktop != true
        }
    }
}

extension WaitingLine {
    /// The kit's row as the record keeps it.
    init(_ r: WaitingRow) { self.init(session: r.session, folder: r.folder, reason: r.reason.rawValue, since: r.since, desktop: r.desktop) }

    /// The row's words: "Needs permission", "Question", "Finished" (a newer agent's word: "Waiting").
    var words: String { WaitingReason(rawValue: reason)?.words ?? "Waiting" }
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

extension WaitingLines {
    /// The kit's rows as the record keeps them (nil: none), the longest waiting first, at most `cap`.
    static func of(_ rows: [WaitingRow]) -> WaitingLines? { rows.isEmpty ? nil : WaitingLines(rows.prefix(cap).map(WaitingLine.init)) }
}

enum Waiting {
    /// The logs' folder: cl_audit's own, never a Claude Code folder.
    static var folder: URL { AppPlaces.folder.appendingPathComponent("waiting") }
    static func logURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).log") }
    /// The copies of settings.json kept before each change (the newest few per profile).
    static var copies: URL { folder.appendingPathComponent("settings-copies") }

    /// The profile's Claude Code settings file.
    static func settingsURL(configDir: String) -> URL { URL(fileURLWithPath: configDir).appendingPathComponent("settings.json") }

    /// settings.json at most this big is read.
    static let settingsCap = 1 << 20

    static func settings(configDir: String) -> Data? {
        let u = settingsURL(configDir: configDir)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int, size <= settingsCap else { return nil }
        return try? Data(contentsOf: u)
    }

    /// What the profile's Claude Code settings say about the helper.
    static func state(configDir: String) -> WaitingHelper.State { WaitingHelper.state(settings(configDir: configDir)) }

    /// The hook command for profile `id`: this program (cl_audit's own, in /Applications) with the profile's log.
    static func command(_ id: String, program: String = Bundle.main.executablePath ?? "") -> String {
        WaitingHelper.command(program: program, log: logURL(id).path)
    }

    enum Change: Error, Equatable {
        case blocked            // disableAllHooks: left as it is
        case unreadable         // settings.json isn't a JSON object, or too big: left as it is
        case notWritten(String)
    }

    /// Adds the helper to the profile's settings.json (a copy of the file as it was kept first), and makes its log.
    static func turnOn(_ id: String, configDir: String, program: String = Bundle.main.executablePath ?? "") -> Result<Void, Change> {
        let u = settingsURL(configDir: configDir)
        let old = FileManager.default.fileExists(atPath: u.path) ? settings(configDir: configDir) : Data()
        guard let old else { return .failure(.unreadable) }
        if WaitingHelper.state(old) == .blocked { return .failure(.blocked) }
        guard let new = WaitingHelper.merge(old, command: command(id, program: program)) else { return .failure(.unreadable) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL(id).path) {
            FileManager.default.createFile(atPath: logURL(id).path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        return write(new, over: old, to: u, id: id)
    }

    /// Takes the helper out of the profile's settings.json (a copy kept first); the log goes.
    static func turnOff(_ id: String, configDir: String) -> Result<Void, Change> {
        defer { try? FileManager.default.removeItem(at: logURL(id)) }
        let u = settingsURL(configDir: configDir)
        guard FileManager.default.fileExists(atPath: u.path) else { return .success(()) }
        guard let old = settings(configDir: configDir), let new = WaitingHelper.remove(old) else { return .failure(.unreadable) }
        // (nothing of ours there: the file isn't rewritten)
        guard WaitingHelper.state(old) != .off else { return .success(()) }
        return write(new, over: old, to: u, id: id)
    }

    private static func write(_ new: Data, over old: Data, to u: URL, id: String) -> Result<Void, Change> {
        guard new != old else { return .success(()) }
        if !old.isEmpty { keepCopy(old, id: id) }
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            let mode = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int
            try new.write(to: u, options: .atomic)
            if let mode { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: u.path) }
            return .success(())
        } catch {
            return .failure(.notWritten(error.localizedDescription))
        }
    }

    /// The file as it was, kept before a change: the newest 5 per profile.
    static func keepCopy(_ data: Data, id: String, now: Date = Date()) {
        try? FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        let name = "\(id)-\(Int(now.timeIntervalSince1970 * 1000)).json"
        FileManager.default.createFile(atPath: copies.appendingPathComponent(name).path, contents: data,
                                       attributes: [.posixPermissions: 0o600])
        let mine = ((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? [])
            .filter { $0.hasPrefix("\(id)-") && $0.hasSuffix(".json") }.sorted { stamp($0) > stamp($1) }
        for old in mine.dropFirst(5) { try? FileManager.default.removeItem(at: copies.appendingPathComponent(old)) }
    }
    private static func stamp(_ name: String) -> Int {
        Int(name.split(separator: "-").last.map { $0.replacingOccurrences(of: ".json", with: "") } ?? "") ?? 0
    }

    /// The hook's work (main.swift's --waiting-hook): one line appended to `log`, only a log of ours (a .log file in
    /// cl_audit's waiting folder, never through a link). Never fails Claude Code: whatever happens, the caller exits 0.
    static func hook(stdin: Data, log: String, now: Date = Date(), home: URL = folder) {
        let path = URL(fileURLWithPath: log).standardizedFileURL
        guard path.pathExtension == "log", path.deletingLastPathComponent().path == home.standardizedFileURL.path,
              let line = WaitingHelper.line(stdin: stdin, now: now) else { return }
        let fd = open(path.path, O_WRONLY | O_APPEND | O_NOFOLLOW)      // made by Allow; gone after Turn off
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = line.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, line.count) }
    }

    // MARK: words

    /// A count as a badge's words: "9+" beyond nine.
    static func badge(_ n: Int) -> String { n > 9 ? "9+" : "\(n)" }

    /// The folder's name for a row, or "a session" when the hook named none.
    static func folderWords(_ r: WaitingRow) -> String { r.folder.isEmpty ? "a session" : r.folder }
}

/// The agent's look at one profile's waits (one per reader): the log when it changed, the status files while there are rows.
struct WaitingWatch {
    private(set) var rows: [WaitingRow] = []
    private var stamp: (size: Int, modified: Date)?
    private var log = Data()
    private var lastFull = Date.distantPast

    /// The log at most this big is read; past it, the agent trims it to the last hour.
    static let logCap = 256 * 1024

    /// One look. True when the rows changed. `on`: the profile has it switched on (off: no rows).
    mutating func look(id: String, configDir: String, on: Bool, now: Date = Date(),
                       sessions: (String) -> [WaitingSession] = { WaitingSession.read(configDir: $0) }) -> Bool {
        guard on else {
            stamp = nil; log = Data()
            defer { rows = [] }
            return !rows.isEmpty
        }
        let u = Waiting.logURL(id)
        let a = try? FileManager.default.attributesOfItem(atPath: u.path)
        let now_ = (size: a?[.size] as? Int ?? 0, modified: a?[.modificationDate] as? Date ?? .distantPast)
        let changed = stamp.map { $0.size != now_.size || $0.modified != now_.modified } ?? true
        // the log changed, or rows to judge again (their sessions, their age), or a minute since the last full look
        guard changed || !rows.isEmpty || now.timeIntervalSince(lastFull) > 60 else { return false }
        if changed {
            stamp = now_
            if now_.size > Self.logCap { Self.trim(u, now: now) ; stamp = nil }
            log = (try? Data(contentsOf: u)).map { $0.count > Self.logCap ? Data($0.suffix(Self.logCap)) : $0 } ?? Data()
        }
        lastFull = now
        let next = WaitingList.reduce(log: log, sessions: log.isEmpty ? [] : sessions(configDir), now: now)
        defer { rows = next }
        return next != rows
    }

    /// Keeps the log's last hour (written whole; a line the hook appends at that moment may be lost, never half kept).
    static func trim(_ u: URL, now: Date) {
        guard let d = try? Data(contentsOf: u) else { return }
        let keep = d.split(separator: 0x0a).filter { raw in
            guard let j = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any],
                  let t = (j["t"] as? NSNumber)?.doubleValue else { return false }
            return now.timeIntervalSince1970 - t < WaitingList.expiry
        }.suffix(2000)
        var out = Data(); keep.forEach { out.append(contentsOf: $0); out.append(0x0a) }
        try? out.write(to: u, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }
}

/// When the agent notifies: a row new since the last look that the profile's choice notifies and that started under 2
/// minutes ago (rows found at launch older than that show silently); a notification goes when its row clears.
struct WaitingAlerts {
    /// The rows notified (their keys) and still waiting.
    private(set) var shown: Set<String> = []
    /// Keys judged already: each row is notified at most once.
    private var seen: Set<String> = []

    static let fresh: TimeInterval = 120

    mutating func step(_ rows: [WaitingRow], choice: WaitingChoice?, now: Date = Date()) -> (post: [WaitingRow], clear: [String]) {
        let keys = Set(rows.map(\.key))
        let clear = shown.subtracting(keys).sorted()
        shown.formIntersection(keys); seen.formIntersection(keys)
        var post: [WaitingRow] = []
        for r in rows where !seen.contains(r.key) {
            seen.insert(r.key)
            guard let c = choice, c.notify.notifies(r), now.timeIntervalSince(r.since) < Self.fresh else { continue }
            post.append(r); shown.insert(r.key)
        }
        return (post, clear)
    }

    /// A notification's id: the profile, the session and the reason (a repeat replaces it, never stacks).
    static func id(_ profile: String, _ r: WaitingRow) -> String { "waiting.\(profile).\(r.key)" }
    static func id(_ profile: String, key: String) -> String { "waiting.\(profile).\(key)" }

    /// Its one line: "Claude Main: needs permission · my-app".
    static func title(_ name: String, _ r: WaitingRow) -> String { "Claude \(name): \(r.reason.alertWords) · \(Waiting.folderWords(r))" }
}
