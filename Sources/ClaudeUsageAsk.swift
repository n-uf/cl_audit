// ClaudeUsageAsk: the usage numbers asked of Claude Code itself (the reader's second channel, ReaderMachine.askThroughClaude).
//
// When a direct read of Anthropic's usage endpoint fails (busy, a server error, an odd reply), Claude Code, signed in to
// the same folder, is asked for the same numbers: one `claude -p` run with the profile's folder as its config folder (and a
// temporary one as its working folder, so it records no project in the profile's .claude.json), with one `get_usage`
// control request on its input, which is closed. Nothing is sent to a model, nothing is kept (no session, no transcript, no tools, no
// MCP servers, no settings files, no slash commands, no hooks: settings that can hold them are never loaded and
// `disableAllHooks` is passed as well), and no token of cl_audit's is involved: Claude Code uses the folder's own sign-in.
// The run is stopped after `timeout`, killed by its own process (and its group) when it doesn't end. At most one run at a
// time across all profiles (`queue`). Single-app code, so it lives here, not in the vendored kit.

import ClaudeAuth
import Foundation
import ProfileCore
import Runs

enum ClaudeUsageAsk {
    /// The control request's id, and the one line written to the run's input.
    static let requestID = "u1"
    static let input = Data(("{\"type\":\"control_request\",\"request_id\":\"\(requestID)\",\"request\":"
                             + "{\"subtype\":\"get_usage\",\"skip_behaviors\":true}}\n").utf8)

    /// `claude`'s arguments: stream-json in and out, nothing kept, nothing loaded, no tools, and no hooks, whatever the
    /// folder's settings, the plugins or a project would run.
    static let arguments = ["-p", "--strict-mcp-config", "--no-session-persistence", "--input-format", "stream-json",
                            "--output-format", "stream-json", "--verbose", "--tools", "", "--setting-sources", "",
                            "--disable-slash-commands", "--settings", "{\"disableAllHooks\":true}"]

    /// A run is stopped after this long (and killed a moment after that).
    static let timeout: TimeInterval = 30
    static let grace: TimeInterval = 1.5
    /// The most it may print (bytes): the answer is a few kilobytes.
    static let outputCap = 4 << 20

    /// One run at a time, across every profile.
    private static let queue = DispatchQueue(label: "local.usage-n-uf.claude-usage", qos: .utility)

    /// The program for a folder: `claude` with that config folder alone, run in the temporary folder (never the profile's:
    /// Claude Code would note the working folder as a project in the record the watch reads), the cleaned traceless
    /// environment (Runs' allow-list; never a key, a token or another provider), the one request as its input. Pure, for the
    /// checks.
    static func program(claude: String, folder: AuthFolder, base: [String: String]) -> Runs.Program {
        Runs.Program(claude, arguments, environment: folder.environment(base, claude: claude, traceless: true), folder: .temporary,
                input: input, timeout: timeout, grace: grace, killAfterGrace: true, keepOutput: true, outputCap: outputCap,
                ownGroup: true)
    }

    /// Asks Claude Code on `folder`; `done` gets the numbers, or nil (the ask no longer wanted, no `claude`, the folder not
    /// there, it didn't end in time, it said no or gave no numbers), on the main thread. The run is on a queue of its own,
    /// behind any other. `stillWanted` is asked on the main thread just before the run would start (a reader removed or
    /// its folder or account moved on while the ask waited): when it says no, nothing is started and `done` gets nil.
    static func ask(folder: AuthFolder, now: @escaping () -> Date = Date.init, source: String, stillWanted: @escaping () -> Bool,
                    done: @escaping (Usage?) -> Void) {
        queue.async {
            let usage = DispatchQueue.main.sync(execute: stillWanted) ? run(folder: folder, now: now, source: source) : nil
            DispatchQueue.main.async { done(usage) }
        }
    }

    /// The run itself (blocks up to `timeout` + `grace` and a second: off the main thread).
    private static func run(folder: AuthFolder, now: () -> Date, source: String) -> Usage? {
        guard FolderGuard.folderReady(folder.path), let claude = ClaudeCLI.find() else { return nil }
        guard let ran = Runs.Runner.run(program(claude: claude, folder: folder, base: ProcessInfo.processInfo.environment)) else { return nil }
        return UsageParser.fromClaudeCode(ran.output, id: requestID, now: now(), source: source)
    }
}
