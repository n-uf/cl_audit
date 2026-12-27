// SessionsPathRules: which folder a profile's session belongs to, whether that folder is on this Mac, how its recorded paths map to another
// one, and how a member of a JSON object is written anew with every other byte as it was. A re-point (SessionsRepoint) and a moved session's
// side files (SessionsSideApply.swift) both go by these; nothing here writes a file, and it names neither of them.

import Foundation
import os

enum SessionsPathRules {
    /// A check's seam: whether a folder is on this Mac (a real folder).
    static var folderHere: (String) -> Bool {
        get { folderHereHeld.withLockUnchecked { $0 } }
        set {
            let old = folderHereHeld.withLockUnchecked { held -> (String) -> Bool in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let folderHereHeld = OSAllocatedUnfairLock<(String) -> Bool>(uncheckedState: { path in
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    })

    // MARK: paths

    static func inside(_ p: String, _ folder: String) -> Bool { p == folder || p.hasPrefix(folder == "/" ? "/" : folder + "/") }

    /// The worktree folder a recorded cwd is in (<project>/.claude/worktrees/<name>), or nil.
    static func worktreeFolder(of cwd: String) -> String? {
        guard let r = cwd.range(of: "/.claude/worktrees/") else { return nil }
        let rest = cwd[r.upperBound...]
        guard let name = rest.split(separator: "/").first, !name.isEmpty else { return nil }
        return String(cwd[..<r.upperBound]) + name
    }

    /// How a session's recorded paths are mapped to the picked folder: a path in a dropped worktree becomes the picked folder; a path in
    /// the old project folder keeps its place under the picked one; anything else stays (nil). A path that isn't clean is never used.
    static func mapper(folder: String, picked: String, dropped: [String]) -> (String) -> String? {
        return { v in
            guard SessionsSupport.clean(v) else { return nil }
            if dropped.contains(where: { inside(v, $0) }) { return picked }
            guard inside(v, folder) else { return nil }
            let rest = v.dropFirst(folder == "/" ? 0 : folder.count)
            return rest.isEmpty ? picked : (picked == "/" ? String(rest) : picked + rest)
        }
    }

    // MARK: what a session is

    struct Session: Equatable, Identifiable {
        var id: String                      // Claude Code's session id, lower case
        var title: String?                  // the Code-tab entry's title, one plain line
        var project: String                 // the transcript's folder name under projects
        var transcript: String              // where the transcript is (absolute)
        var recorded: String                // the cwd its transcript names first
        var folder: String                  // its project folder: the entry's originCwd, else the recorded cwd without a worktree's tail
        var worktree: String?               // the entry's worktreePath, or the recorded cwd's worktree
        var entries: [String] = []          // the Code-tab entries that run it (absolute paths)
        var here: Bool                      // the folder is on this Mac
    }

    static func session(id: String, project: String, transcript: String, entries: [(path: String, facts: SessionsSupport.EntryFacts)]) -> Session? {
        guard let rec = SessionsSupport.recordedCwd(transcript) else { return nil }
        let origin = entries.compactMap(\.facts.originCwd).first
        let folder = origin ?? SessionsSupport.projectFolder(of: rec)
        let wt = entries.compactMap(\.facts.worktreePath).first ?? worktreeFolder(of: rec)
        return Session(id: id, title: entries.compactMap(\.facts.title).first, project: project, transcript: transcript, recorded: rec, folder: folder,
                       worktree: wt, entries: entries.map(\.path), here: folderHere(folder))
    }

    /// The Code-tab entries of a window's data folder, by the session they run (links never followed).
    static func entries(dataDir: String) -> [String: [(path: String, facts: SessionsSupport.EntryFacts)]] {
        guard !dataDir.isEmpty else { return [:] }
        var out: [String: [(path: String, facts: SessionsSupport.EntryFacts)]] = [:]
        let w = SessionsSupport.WindowNow.read(dataDir)
        for (_, paths) in w.entries {
            for p in paths {
                guard let d = SafeFiles.readPlain(p, max: SessionsSupport.maxEntry), let f = SessionsSupport.entryFacts(d) else { continue }
                out[f.cli, default: []].append((p, f))
            }
        }
        return out
    }

    /// Where a session's transcript is under `projects` (a plain file, never a link), with its folder's name there; nil when it isn't.
    static func locate(_ id: String, projects: String) -> (project: String, path: String)? {
        let fm = FileManager.default
        for p in ((try? fm.contentsOfDirectory(atPath: projects)) ?? []).sorted() where SessionsSupport.plainName(p) && !p.hasPrefix(".") {
            let path = (projects as NSString).appendingPathComponent(p) + "/" + id + ".jsonl"
            var st = stat()
            if lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG { return (p, path) }
        }
        return nil
    }

    // MARK: a JSON object's members

    /// A JSON string as it is written (slashes as they are).
    static func jsonString(_ s: String) -> [UInt8]? {
        guard let d = try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes]), d.count >= 2 else { return nil }
        return Array(d.dropFirst().dropLast())
    }

    /// The object with its members set or dropped, every other byte as it was; nil: it isn't a UTF-8 JSON object, or the result isn't one.
    /// `set` keys that aren't there are added at the end.
    static func edited(_ d: Data, set: [(String, String)], drop: Set<String>) -> Data? {
        let b = [UInt8](d)
        guard let members = EntryConnections.top(b) else { return nil }
        var values: [String: [UInt8]] = [:]
        for (k, v) in set { guard let e = jsonString(v) else { return nil }; values[k] = e }
        var pieces: [[UInt8]] = []
        var seen = Set<String>()
        for m in members {
            if drop.contains(m.key) { continue }
            if let v = values[m.key] { pieces.append(Array(b[m.start..<m.value]) + v); seen.insert(m.key) }
            else { pieces.append(Array(b[m.start..<m.end])) }
        }
        for (k, _) in set where !seen.contains(k) {
            guard let key = jsonString(k), let v = values[k] else { return nil }
            pieces.append(key + Array(":".utf8) + v)
        }
        let sep: [UInt8] = members.count >= 2 ? Array(b[members[0].end..<members[1].start]) : [0x2C]
        var out: [UInt8]
        if members.isEmpty {
            guard let close = b.lastIndex(of: 0x7D) else { return nil }
            out = Array(b[0..<close])
            for (n, p) in pieces.enumerated() { if n > 0 { out += [0x2C] }; out += p }
            out += b[close...]
        } else {
            out = Array(b[0..<members[0].start])
            for (n, p) in pieces.enumerated() { if n > 0 { out += sep }; out += p }
            out += b[members[members.count - 1].end...]
        }
        let r = Data(out)
        guard (try? JSONSerialization.jsonObject(with: r)) is [String: Any] else { return nil }
        return r
    }
}
