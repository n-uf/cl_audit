// ClaudeUsageAsk: the usage numbers asked of Claude Code itself (the reader's second channel, ReaderMachine.askThroughClaude).
//
// When a direct read of Anthropic's usage endpoint fails (busy, a server error, an odd reply), Claude Code, signed in to
// the same folder, is asked for the same numbers: one `claude -p` run with the profile's folder as its config folder (and a
// temporary one as its working folder: never the profile's folder), with one `get_usage`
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

    /// The program for a folder: `claude` with that config folder alone, run in the temporary folder (never the profile's
    /// folder as its working folder), the cleaned traceless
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
    /// (`done`'s second word, `noLimits`: Claude Code answered, successfully, with no limits at all: what it says for a folder
    /// whose account has no plan, and for one with no sign-in. A failed run, no answer or an error answer is not this.)
    static func ask(folder: AuthFolder, now: @escaping () -> Date = Date.init, source: String, stillWanted: @escaping () -> Bool,
                    done: @escaping (Usage?, _ noLimits: Bool) -> Void) {
        queue.async {
            let answer = DispatchQueue.main.sync(execute: stillWanted) ? run(folder: folder, now: now, source: source) : (nil, false)
            DispatchQueue.main.async { done(answer.0, answer.1) }
        }
    }

    /// The same question for a seat known by its ids, asked once among all of this user's programs (UsageExchange.askClaude: the library
    /// starts `claude`, as `program` does, under a lock every one of them takes). On the same queue, with the same `stillWanted`.
    /// `claude`: where it is (off the main thread).
    static func ask(with exchange: UsageExchange, seat: Seat, folder: AuthFolder, claude: @escaping () -> String?,
                    stillWanted: @escaping () -> Bool, done: @escaping (UsageExchange.Asked) -> Void) {
        queue.async {
            var answer = UsageExchange.Asked.nothing
            if DispatchQueue.main.sync(execute: stillWanted), FolderGuard.folderReady(folder.path), let claude = claude() {
                answer = exchange.askClaude(claude, seat: seat, folder: expand(folder.path), limit: timeout)
            }
            DispatchQueue.main.async { done(answer) }
        }
    }

    /// The run itself (blocks up to `timeout` + `grace` and a second: off the main thread).
    private static func run(folder: AuthFolder, now: () -> Date, source: String) -> (Usage?, Bool) {
        guard FolderGuard.folderReady(folder.path), let claude = ClaudeCLI.find() else { return (nil, false) }
        guard let ran = Runs.Runner.run(program(claude: claude, folder: folder, base: ProcessInfo.processInfo.environment)) else { return (nil, false) }
        let usage = UsageParser.fromClaudeCode(ran.output, id: requestID, now: now(), source: source)
        if let usage { note(refusals(in: ran.output), at: usage.fetchedAt) }
        return (usage, usage == nil && UsageParser.claudeCodeSaidNoLimits(ran.output, id: requestID))
    }

    // MARK: limits Claude refuses to go past

    /// The limits the answer says are locked now (`locked_reason`), with its word for why: for the shared record only
    /// (UsageExchange); the app's own numbers don't carry them. The library's rule (agent-usage's `claude::usage::locked_windows`): the
    /// first answer to the request, only a successful one; the two windows, then `limits`, then `model_scoped`, each limit once.
    static func refusals(in output: Data) -> [UsageExchange.Refusal] {
        let answers = output.split(separator: 0x0A).lazy.compactMap { line -> [String: Any]? in
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], o["type"] as? String == "control_response",
                  let r = o["response"] as? [String: Any], r["request_id"] as? String == requestID else { return nil }
            return r
        }
        guard let r = answers.first, r["subtype"] as? String == "success",
              let limits = (r["response"] as? [String: Any])?["rate_limits"] as? [String: Any] else { return [] }
        var out: [UsageExchange.Refusal] = []
        func add(_ id: String, _ scope: String, _ w: [String: Any]) {
            guard !out.contains(where: { $0.id == id && $0.scope == scope }) else { return }
            if let why = (w["locked_reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !why.isEmpty { out.append(.init(id: id, scope: scope, reason: why)) }
            else if UsageCore.bool(w["locked_reason"]) == true { out.append(.init(id: id, scope: scope, reason: nil)) }
        }
        if let w = limits["five_hour"] as? [String: Any] { add("five_hour", "all", w) }
        if let w = limits["seven_day"] as? [String: Any] { add("weekly", "all", w) }
        for w in limits["limits"] as? [[String: Any]] ?? [] {
            let model = (w["scope"] as? [String: Any])?["model"] as? [String: Any]
            switch w["kind"] as? String {
            case "weekly_scoped":
                if let name = model?["display_name"] as? String ?? model?["id"] as? String, let scope = UsageExchange.modelScope(name) { add("weekly", scope, w) }
            case "session": add("five_hour", "all", w)
            case "weekly", "weekly_all": add("weekly", "all", w)
            default: break
            }
        }
        for w in limits["model_scoped"] as? [[String: Any]] ?? [] {
            if let name = w["display_name"] as? String, let scope = UsageExchange.modelScope(name) { add("weekly", scope, w) }
        }
        return out
    }

    /// The last answer's refusals, known by the reading's own time.
    nonisolated(unsafe) private static var last: (at: Date, refusals: [UsageExchange.Refusal])?
    private static let lastLock = NSLock()
    private static func note(_ r: [UsageExchange.Refusal], at: Date) { lastLock.lock(); last = (at, r); lastLock.unlock() }
    static func refusals(at: Date) -> [UsageExchange.Refusal] {
        lastLock.lock(); defer { lastLock.unlock() }
        return last.flatMap { abs($0.at.timeIntervalSince(at)) < 0.001 ? $0.refusals : nil } ?? []
    }
}
