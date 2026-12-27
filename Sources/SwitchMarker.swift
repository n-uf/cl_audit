// SwitchMarker: the mark a run puts on one Claude window while it writes that window's files (SwitchEngine.swift says which runs). Apart from
// the engine and from what opens a window (OpenClaude.swift), as both ask it.

import Foundation

/// A run that holds one Claude window (by its data folder) closed while it writes the window's files: a restore, an
/// import's re-point, the default-profile move. Meanwhile no window opener starts that window (Launcher.openClaude: the
/// Dock icon, the menu bar, the agent's rules and reopening after a Claude update), and a second run on it is refused. It
/// holds only while the cl_audit that wrote it runs: the same process id, still running cl_audit's program (a crashed
/// cl_audit whose id another program got holds nothing). Stale marks go at cl_audit's start and on reading. (`standby`
/// names the run: "restore-…", "repoint-…", "default-…"; a switch of 26.11.13 and earlier put a standby account's id there.)
enum SwitchMarker {
    struct Mark: Codable, Equatable { var pid: Int32; var exe: String; var profile: String; var standby: String; var started: Date }

    static func url(_ window: String) -> URL { SwitchLedger.root.appendingPathComponent("active-\(Account.sha8(window)).json") }

    private static func read(_ file: URL) -> Mark? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: file)).flatMap { try? dec.decode(Mark.self, from: $0) }
    }

    /// Whether the cl_audit that wrote a mark still runs.
    static func live(_ m: Mark) -> Bool { Processes.executable(of: m.pid) == m.exe }

    /// The mark on a window, if the cl_audit that wrote it still runs; a stale one is taken away.
    static func current(_ window: String) -> Mark? {
        guard FileManager.default.fileExists(atPath: url(window).path) else { return nil }
        guard let m = read(url(window)), live(m) else { try? FileManager.default.removeItem(at: url(window)); return nil }
        return m
    }

    /// Every mark whose cl_audit still runs, on any window.
    static func all() -> [Mark] {
        ((try? FileManager.default.contentsOfDirectory(at: SwitchLedger.root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("active-") && $0.pathExtension == "json" }.compactMap(read).filter(live)
    }

    /// Takes away every mark whose cl_audit is gone (at cl_audit's start).
    static func sweep() {
        let files = (try? FileManager.default.contentsOfDirectory(at: SwitchLedger.root, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix("active-") && f.pathExtension == "json" {
            if read(f).map(live) != true { try? FileManager.default.removeItem(at: f) }
        }
    }

    /// Marks the window for this run; false when another run on it (another profile or run, or another cl_audit) holds it.
    static func claim(_ window: String, profile: String, standby: String) -> Bool {
        if let m = current(window), m.pid != Darwin.getpid() || m.profile != profile || m.standby != standby { return false }
        guard let exe = Processes.executable(of: Darwin.getpid()) else { return false }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: SwitchLedger.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let d = try? enc.encode(Mark(pid: Darwin.getpid(), exe: exe, profile: profile, standby: standby, started: Date())) else { return false }
        return (try? d.write(to: url(window), options: .atomic)) != nil
    }

    /// Takes this cl_audit's mark off the window.
    /// With `profile` and `standby`, only a mark that is exactly that one: one run finishing never takes away another's
    /// mark, though both are this process's.
    static func release(_ window: String, profile: String? = nil, standby: String? = nil) {
        if let m = read(url(window)) {
            if m.pid != Darwin.getpid(), live(m) { return }
            if let profile, let standby, m.profile != profile || m.standby != standby { return }
        }
        try? FileManager.default.removeItem(at: url(window))
    }

    /// The run that keeps this account's window closed now, if any.
    static func blocking(_ account: Account) -> Mark? { current(Processes.dataDirKey(of: account)) }
    static func blocks(_ account: Account) -> Bool { blocking(account) != nil }
}
