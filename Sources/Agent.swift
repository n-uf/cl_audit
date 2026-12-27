// The cl_audit agent: a small helper inside cl_audit.app (Contents/Library/LoginItems/cl_audit Agent.app), and cl_audit's
// one login item. It has no window and no Dock icon. Its program is its own (Agent/AgentMain.swift): the sources it needs of
// the app's and no more (scripts/agent-program.sh), under the name the launcher starts, UsageDock. What only the app's
// program can do (alerts, widgets, Uninstall) it runs that one for, by its command-line modes (main.swift).
//
// It reads the usage for every enabled profile (one UsageReader each, Reader.swift, on the profile's own interval), checks the
// account, renews the sign-in and sends every alert, as "cl_audit". It saves what it sees to status/<id>.json, which
// the Dock icons and the cl_audit window only read, and writes an "alive" mark, usage-n-uf/agent.json, every 30 s,
// so the window can tell "nothing is reading" from "Anthropic didn't answer". While it runs and listens it holds a lease
// (AuditAgentLease, usage-n-uf/agent.lease), which goes the moment it ends, and answers the Dock icon apps on a socket
// (AuditIPCServer). Nothing that quits a Dock icon or a Claude window stops it; launchd starts it at login and again after
// a crash.
//
// Here: what the agent is to everyone else (its mark, whether it runs, starting it again). What it does is AgentDelegate.swift's.

import Foundation
import ProfileCore
import ServiceManagement
import os

let agentLog = Logger(subsystem: "local.usage-n-uf", category: "agent")

/// The agent's "alive" mark. No secrets, no e-mail addresses. The Dock tile plug-in reads two of its fields by their names,
/// `beat` and `pausedUntil` (DockTile.agentRuns' MarkBeat): rename neither without it (Checks/docktile writes this mark).
struct AgentMark: Codable, Equatable {
    var pid: Int32
    var started: Date
    var beat: Date
    var version: String
    var build: String
    var path: String
    var profiles: Int? = nil          // how many profiles it reads
    var failing: [String]? = nil      // profiles Anthropic didn't answer for the last time
    var pollRange: [Int]? = nil       // the shortest and longest refresh interval, in minutes
    var pausedUntil: Date? = nil      // it crashed several times in a row and waits before reading again
    var actions: [String: AgentAction]? = nil   // what it's doing for a profile now (Opening and closing)
    var stamp: String? = nil          // its program's fingerprint (an update with the same build number differs here)
    var menuBar: [String]? = nil      // the profiles whose menu bar icon is up (In the menu bar's switch waits for it)
}

enum Agent {
    /// Its own bundle id, outside "local.usage-n-uf.<profile id>", so it's never taken for a Dock icon app or for a
    /// removed profile's leftovers.
    static let bundleID = ManagerOpen.agentID
    static let appName = "cl_audit Agent.app"
    static let beatSeconds = AppPlaces.agentBeatSeconds
    static var markURL: URL { AppPlaces.agentMarkURL }

    /// This process is the agent.
    static var isAgent: Bool { ProcessRole.isAgent }

    /// The helper inside a cl_audit.app.
    static func helperURL(in app: URL = Bundle.main.bundleURL) -> URL {
        app.appendingPathComponent("Contents/Library/LoginItems/\(appName)")
    }

    /// A launch agent (Contents/Library/LaunchAgents in cl_audit.app) that runs the helper: launchd starts it at
    /// login and again after a crash.
    static let plistName = "\(bundleID).plist"
    static var service: SMAppService { SMAppService.agent(plistName: plistName) }

    static func statusText(_ s: SMAppService.Status) -> String {
        switch s {
        case .notRegistered: return "not registered"
        case .enabled: return "enabled"
        case .requiresApproval: return "requires approval"
        case .notFound: return "not found"
        @unknown default: return "unknown (\(s.rawValue))"
        }
    }

    // MARK: the mark

    static func readMark() -> AgentMark? {
        guard let data = try? Data(contentsOf: markURL) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(AgentMark.self, from: data)
    }

    static func writeMark(_ m: AgentMark) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(m) else { return }
        try? FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        try? data.write(to: markURL, options: .atomic)
    }

    /// The mark's process still runs, and is the agent: it holds the lease. Where that can't say it, by the mark being fresh (at most three
    /// beats old): an agent paused after crashes, which is up with no lease, and one from before the lease (no lease file).
    static func isAlive(_ m: AgentMark?) -> Bool {
        guard let m, kill(m.pid, 0) == 0 else { return false }
        if m.pausedUntil == nil, let held = AuditAgentLease.state(at: AuditIPCPath.defaultLease()) { return held }
        return Date().timeIntervalSince(m.beat) < beatSeconds * 3
    }

    // MARK: cl_audit's side

    /// The build of a cl_audit.app on disk (CFBundleVersion).
    static func build(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    /// Run by cl_audit when it starts and after an install (blocks up to ~25 s, so off the main thread): registers the
    /// agent once (macOS then starts it now and at every login), and restarts it when it runs an older build than
    /// this cl_audit.app holds. An update changes only the agent, not the launcher launchd starts, so a restart is
    /// enough. Only if the launcher itself changed (a new compiler) does macOS refuse it: then it's registered
    /// again, which shows macOS's "background item added" notice once.
    @discardableResult
    static func ensureRunning() -> String {
        let app = Bundle.main.bundleURL
        guard FileManager.default.fileExists(atPath: helperURL(in: app).path), let want = build(of: app) else {
            return "agent: none in this build"
        }
        var log = "agent: \(statusText(service.status))"
        defer { agentLog.log("\(log, privacy: .public)") }
        clearDownloadMark(app)
        if service.status != .enabled {
            log += register() ? " → registered" : " → couldn't register"
            log += waitForMark(build: want) ? ", build \(want) running" : ", build \(want) didn't start"
            return log
        }
        let stamp = Installer.buildStamp(helperURL(in: app))
        if let m = readMark(), m.build == want, m.stamp.map({ $0 == stamp }) ?? true, isAlive(m) { return log + " · build \(want) running" }
        log += isAlive(readMark()) ? " · running build \(readMark()?.build ?? "?"), restarting for \(want)" : " · not running, starting"
        restart()
        if waitForMark(build: want) { return log + " → build \(want) running" }
        // macOS knows a program it may start by its exact hash: let Launch Services see this copy, give the
        // background-item records a moment to catch up, then register again.
        log += " → refused; registering again"
        Installer.run(Installer.lsregister, ["-f", app.path])
        Thread.sleep(forTimeInterval: 10)
        try? service.unregister()
        Thread.sleep(forTimeInterval: 2)
        log += register() && waitForMark(build: want) ? " → build \(want) running" : " → build \(want) didn't start"
        return log
    }

    /// A downloaded cl_audit carries macOS's download mark on every file in it, the agent's too. You allowed cl_audit
    /// itself when you first opened it; launchd starts the agent's launcher directly, so the mark is taken off the
    /// agent's parts here (as for the Dock icon copies). The code signature doesn't cover it and stays valid.
    static func clearDownloadMark(_ app: URL) {
        for part in ["Contents/Helpers", "Contents/Library"] {
            let u = app.appendingPathComponent(part)
            guard FileManager.default.fileExists(atPath: u.path) else { continue }
            Installer.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", u.path])
        }
    }

    private static func register() -> Bool {
        do { try service.register(); return true }
        catch { agentLog.error("agent: couldn't register: \(error.localizedDescription, privacy: .public)"); return false }
    }

    /// The background item goes for good, asked from outside cl_audit's own program (the agent itself, a Dock icon app): macOS lets only
    /// that program unregister it, so the copy at `app` (in the Trash, say) is run for just that. Where there is none, or it can't run,
    /// launchd is told to drop the job until the next login. The caller leaves right after: from the agent this ends its own job.
    static func unregister(inside app: URL?) {
        if Bundle.main.bundleIdentifier == Installer.managerID { try? service.unregister(); return }
        if let app, Installer.run(app.appendingPathComponent("Contents/MacOS/UsageDock").path, ["--agent-unregister"], timeout: 10) == 0 { return }
        agentLog.error("agent: couldn't unregister the background item; its job is dropped instead")
        Installer.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(bundleID)"], timeout: 2)
    }

    /// Waits up to `seconds` for a fresh mark from `build`.
    static func waitForMark(build: String, seconds: TimeInterval = 12) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if let m = readMark(), m.build == build, isAlive(m) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return false
    }

    /// launchd stops and starts the agent's job (it keeps the agent's label = its bundle id). Marked as planned, so
    /// the agent doesn't count it as a crash.
    static func restart() {
        UserDefaults(suiteName: bundleID)?.set(Date(), forKey: "plannedRestart")
        // launchctl can wait for ever on a job that couldn't start (after cl_audit was in the Trash, say)
        Installer.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(bundleID)"], timeout: 10)
    }

    /// Posted when the agent starts or ends something it shows on the dashboard (its mark's actions).
    static let actionsChangedNote = NoticeNames.app("agent-actions")

    /// What the agent is doing, for the window's main display.
    enum Health: Equatable {
        case reading(profiles: Int, minPoll: Int, maxPoll: Int)
        case failing(Int)             // Anthropic didn't answer for this many profiles
        case paused(until: Date)      // crashed several times in a row
        case stopped
    }

    static func health(_ m: AgentMark? = readMark()) -> Health {
        guard let m, isAlive(m) else { return .stopped }
        if let p = m.pausedUntil, p > Date() { return .paused(until: p) }
        if let f = m.failing, !f.isEmpty { return .failing(f.count) }
        let r = m.pollRange ?? []
        return .reading(profiles: m.profiles ?? 0, minPoll: r.first ?? 5, maxPoll: r.last ?? 5)
    }
}
