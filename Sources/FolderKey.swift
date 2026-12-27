// FolderKey: how a folder's path is spelled (with ~, without the ids in it) and when two spellings are one folder, and a running Claude
// as the pages list it. Pure values: what is running is looked at in Processes.swift, whose folder is whose in FolderRules.swift.

import Foundation

func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }

/// The same path with the home folder written as ~ (how paths are stored in the config file).
func tilde(_ path: String) -> String {
    let home = NSHomeDirectory()
    return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// A path as a sentence may say it: `tilde`, and the account and organisation folders under a window's sessions folder
/// (`claude-code-sessions/<account id>/<organisation id>`, the same in `local-agent-mode-sessions`) left out: they are ids of
/// the account, which nothing shown may hold while addresses are hidden. "…/claude-code-sessions/…/local_x.json".
func tildeNoIds(_ path: String) -> String {
    let kinds = ["claude-code-sessions", "local-agent-mode-sessions"]
    var out: [String] = []
    var kindAt = Int.max                              // where the last such folder is: the two folders after it hold the ids
    for (i, part) in tilde(path).split(separator: "/", omittingEmptySubsequences: false).map(String.init).enumerated() {
        if kinds.contains(part) { kindAt = i }
        if i > kindAt, i <= kindAt &+ 2, UUID(uuidString: part) != nil {
            if out.last != "…" { out.append("…") }    // each id folder is replaced on its own; two in a row read as one
        } else {
            out.append(part)
        }
    }
    return out.joined(separator: "/")
}

// MARK: - Comparing folders

enum FolderKey {
    /// A folder as the file system sees it: ~ expanded, symbolic links resolved, no trailing slash, lower case
    /// (the Mac's disks ignore case by default), so two spellings of one folder compare equal.
    static func canonical(_ path: String) -> String {
        let url = URL(fileURLWithPath: expand(path)).standardizedFileURL.resolvingSymlinksInPath()
        var p = url.path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p.lowercased()
    }

    /// The same folder, or one inside the other ("/" holds every folder).
    static func overlaps(_ a: String, _ b: String) -> Bool {
        let x = canonical(a), y = canonical(b)
        return x == y || x == "/" || y == "/" || x.hasPrefix(y + "/") || y.hasPrefix(x + "/")
    }

    static let standardDataDir = "~/Library/Application Support/Claude"
}

// MARK: - What's running

/// A Claude desktop app or Claude Code session that is running now.
struct ClaudeRun: Identifiable, Equatable, Sendable {
    enum Kind: Equatable { case desktop, codeTab, terminal }
    let id: pid_t
    let kind: Kind
    let folder: String          // data folder (desktop) or Claude Code folder (sessions), with ~; or unknownFolder
    /// A process whose facts, or how it was started, couldn't be read (`Processes.Entry.hidden`): it may be Claude Code or
    /// any other program, on unknownFolder.
    var hidden = false

    /// A Claude Code whose folder couldn't be told (how it was started, or its environment, couldn't be read), or a Claude app
    /// whose arguments couldn't be: it may use any folder, so every folder's check counts it (AccountRemoval.runsUsing).
    static let unknownFolder = "unknown"

    /// Its line in Remove's and Uninstall's "Close Claude first" box.
    var words: String {
        if hidden { return "A process cl_audit can't read (it may be Claude Code)" }
        return (kind == .desktop ? "Claude window" : kind == .codeTab ? "Code tab session" : "Terminal session (type /exit)") + " · " + folder
    }
}
