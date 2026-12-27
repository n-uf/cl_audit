// Waiting on you's values: the profile's choice as the profiles file has it, and one waiting session's words (WaitingOnYou.swift has the rest).

import ClaudeHooks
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
