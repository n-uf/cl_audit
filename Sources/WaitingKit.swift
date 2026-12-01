// STAND-IN for cl_kit 26.11.12's `Waiting` module, until that tag is vendored: the helper's one log line, the settings
// merge and the list reducer, with the shapes cl_audit builds against. Replaced by `import Waiting` (this file deleted) once
// the kit's signatures land; nothing outside this file knows how the rows are worked out.
//
// How it works (not shown to the user):
// - The helper is a hook in the profile's Claude Code settings.json: Notification (permission_prompt, elicitation_dialog,
//   agent_needs_input, worker_permission_prompt: Claude Code sends it about 6 s after an ask), Stop (a turn finished),
//   UserPromptSubmit and SessionEnd (both clear the session's row). It runs cl_audit's own program, which appends one
//   line per event to the profile's log: the time, the session, its folder, the event and its kind. Never the message,
//   the prompt or anything else Claude Code hands a hook.
// - The reducer turns the log, Claude Code's sessions/<pid>.json status files and the time into the rows: a session that
//   ended, moved on, or waited over an hour has none.

import Foundation

/// Why a session waits.
enum WaitingReason: String, Codable, CaseIterable {
    case permission, question, finished

    /// Needs the person: a permission or a question (finished doesn't count).
    var needsYou: Bool { self != .finished }

    /// The row's words.
    var words: String {
        switch self {
        case .permission: return "Needs permission"
        case .question: return "Question"
        case .finished: return "Finished"
        }
    }

    /// The notification's words ("needs permission", after the profile's name).
    var alertWords: String {
        switch self {
        case .permission: return "needs permission"
        case .question: return "has a question"
        case .finished: return "finished"
        }
    }

    /// A Notification hook's kind, as this reason (nil: a kind that isn't a wait, like idle_prompt or auth_success).
    static func of(notification kind: String) -> WaitingReason? {
        switch kind {
        case "permission_prompt", "worker_permission_prompt": return .permission
        case "elicitation_dialog", "agent_needs_input": return .question
        default: return nil
        }
    }
}

/// One session waiting. The folder is its last name only ("my-app"), never the whole path.
struct WaitingRow: Codable, Equatable, Hashable {
    var session: String
    var folder: String
    var reason: WaitingReason
    var since: Date
    /// The session runs in the Claude app (its status file's entrypoint is claude-desktop): the app notifies a finished turn
    /// itself. nil: not, or not known.
    var desktop: Bool? = nil

    /// The row's one id, session and reason: a repeat replaces, never stacks.
    var key: String { "\(session).\(reason.rawValue)" }
}

/// The helper: the hook's one line, and the lines in settings.json that run it.
enum WaitingHelper {
    /// The flag that marks cl_audit's hook command (how it is found again to remove it).
    static let flag = "--waiting-hook"

    /// The Notification kinds that are a wait.
    static let notificationKinds = ["permission_prompt", "elicitation_dialog", "agent_needs_input", "worker_permission_prompt"]
    /// The events the helper listens to.
    static let events = ["Notification", "Stop", "UserPromptSubmit", "SessionEnd"]

    /// The hook command: `program --waiting-hook log`, each quoted for the shell.
    static func command(program: String, log: String) -> String { "\(quote(program)) \(flag) \(quote(log))" }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// One log line for what Claude Code handed the hook (its JSON on stdin), or nil when it isn't one of ours or can't be
    /// read. Only the session, the folder, the event and the kind: never the message or the prompt.
    static func line(stdin: Data, now: Date = Date()) -> Data? {
        guard stdin.count <= 1 << 20,
              let j = try? JSONSerialization.jsonObject(with: stdin) as? [String: Any],
              let event = j["hook_event_name"] as? String, events.contains(event),
              let session = j["session_id"] as? String, !session.isEmpty, session.count <= 200 else { return nil }
        var out: [String: Any] = ["t": now.timeIntervalSince1970, "s": session, "e": event]
        if let cwd = j["cwd"] as? String, cwd.count <= 4096 { out["c"] = cwd }
        if event == "Notification" {
            guard let kind = j["notification_type"] as? String, notificationKinds.contains(kind) else { return nil }
            out["k"] = kind
        }
        guard var data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) else { return nil }
        data.append(0x0a)
        return data
    }

    // MARK: settings.json

    /// What settings.json says about hooks for this profile.
    enum State: Equatable {
        case off            // no helper of ours
        case on             // ours, for every event
        case partial        // some of ours (an older or hand-edited file): turning it on again fixes it
        case blocked        // disableAllHooks: Claude Code runs none
    }

    /// The state of `settings` (settings.json's bytes; nil or empty: no file).
    static func state(_ settings: Data?) -> State {
        let j = object(settings) ?? [:]
        if j["disableAllHooks"] as? Bool == true { return .blocked }
        let hooks = j["hooks"] as? [String: Any] ?? [:]
        let have = events.filter { e in groups(hooks[e]).contains { ours($0) } }
        return have.isEmpty ? .off : have.count == events.count ? .on : .partial
    }

    /// settings.json with the helper added for every event (ours already there replaced, so `command` is current), the
    /// rest as it was. nil: the file isn't a JSON object (left alone).
    static func merge(_ settings: Data?, command: String) -> Data? {
        guard var j = object(settings) else { return nil }
        var hooks = j["hooks"] as? [String: Any] ?? [:]
        if j["hooks"] != nil, !(j["hooks"] is [String: Any]) { return nil }
        for e in events {
            var list = groups(hooks[e]).filter { !ours($0) }
            var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 10]]]
            if e == "Notification" { group["matcher"] = notificationKinds.joined(separator: "|") }
            list.append(group)
            hooks[e] = list
        }
        j["hooks"] = hooks
        return data(j)
    }

    /// settings.json without the helper (other hooks as they were; an event, or `hooks`, left empty goes). nil: not a JSON
    /// object.
    static func remove(_ settings: Data?) -> Data? {
        guard var j = object(settings) else { return nil }
        guard var hooks = j["hooks"] as? [String: Any] else { return data(j) }
        for e in events where hooks[e] != nil {
            let list = groups(hooks[e]).filter { !ours($0) }
            hooks[e] = list.isEmpty ? nil : list
        }
        j["hooks"] = hooks.isEmpty ? nil : hooks
        return data(j)
    }

    /// The lines merge adds, as JSON, for Details (read only).
    static func lines(command: String) -> String {
        guard let added = merge(Data("{}".utf8), command: command),
              let s = String(data: added, encoding: .utf8) else { return "" }
        return s
    }

    private static func object(_ d: Data?) -> [String: Any]? {
        guard let d, !d.isEmpty, !d.allSatisfy({ $0 == 0x20 || $0 == 0x0a || $0 == 0x09 || $0 == 0x0d }) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
    private static func data(_ j: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
    private static func groups(_ v: Any?) -> [[String: Any]] { (v as? [Any])?.compactMap { $0 as? [String: Any] } ?? [] }
    private static func ours(_ group: [String: Any]) -> Bool {
        ((group["hooks"] as? [Any]) ?? []).contains { (($0 as? [String: Any])?["command"] as? String)?.contains(flag) == true }
    }
}

/// A Claude Code session's status file (sessions/<pid>.json), the fields the reducer goes by.
struct WaitingSession: Equatable {
    var session: String
    var pid: Int32
    var alive: Bool
    var desktop: Bool
    var busy: Bool
    var statusAt: Date?

    /// The status files in `configDir`/sessions (at most 200, each at most 64 KB); `alive` asks whether a pid runs.
    static func read(configDir: String, alive: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> [WaitingSession] {
        let dir = URL(fileURLWithPath: configDir).appendingPathComponent("sessions")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.filter { $0.hasSuffix(".json") }.prefix(200).compactMap { n in
            let u = dir.appendingPathComponent(n)
            guard let size = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int, size <= 65536,
                  let d = try? Data(contentsOf: u) else { return nil }
            return parse(d, alive: alive)
        }
    }

    static func parse(_ d: Data, alive: (Int32) -> Bool) -> WaitingSession? {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let s = j["sessionId"] as? String, !s.isEmpty, let pid = (j["pid"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        let at = (j["statusUpdatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return WaitingSession(session: s, pid: pid, alive: alive(pid), desktop: j["entrypoint"] as? String == "claude-desktop",
                              busy: j["status"] as? String == "busy", statusAt: at)
    }
}

/// The list: the log and the status files, reduced to the rows (the longest waiting first).
enum WaitingList {
    /// A row older than this goes.
    static let expiry: TimeInterval = 3600

    static func reduce(log: Data, sessions: [WaitingSession], now: Date = Date()) -> [WaitingRow] {
        var rows: [String: WaitingRow] = [:]
        for raw in log.split(separator: 0x0a) {
            guard let j = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any],
                  let s = j["s"] as? String, let e = j["e"] as? String, let t = (j["t"] as? NSNumber)?.doubleValue else { continue }
            let at = Date(timeIntervalSince1970: t)
            let folder = (j["c"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            switch e {
            case "Notification":
                guard let reason = (j["k"] as? String).flatMap(WaitingReason.of(notification:)) else { continue }
                if let r = rows[s], r.reason == reason { continue }          // the same wait, asked again: its first time stays
                rows[s] = WaitingRow(session: s, folder: folder, reason: reason, since: at)
            case "Stop":
                rows[s] = WaitingRow(session: s, folder: folder, reason: .finished, since: at)
            case "UserPromptSubmit", "SessionEnd":
                rows[s] = nil
            default: continue
            }
        }
        let bySession = Dictionary(sessions.map { ($0.session, $0) }, uniquingKeysWith: { a, b in a.alive ? a : b })
        return rows.values.compactMap { r -> WaitingRow? in
            guard now.timeIntervalSince(r.since) < expiry else { return nil }
            var r = r
            if let st = bySession[r.session] {
                guard st.alive else { return nil }                          // the session ended
                // moved on: busy again since the wait began (an answered permission, a new turn)
                if st.busy, let at = st.statusAt, at > r.since.addingTimeInterval(1) { return nil }
                r.desktop = st.desktop ? true : nil
            }
            return r
        }
        .sorted { $0.since != $1.since ? $0.since < $1.since : $0.session < $1.session }
    }
}
