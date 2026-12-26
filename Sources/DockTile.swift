import Darwin
import Foundation
import ProfileCore

// The Dock tile plug-in's shared parts (DockTile/Plugin.swift is the plug-in): its name in an app, the class name each
// profile's copy registers, and its heartbeat and log in the agent's folder (docktile/<id>.beat, docktile/<id>.log).
// The heartbeat is the file the plug-in writes each time the Dock draws a profile's tile through it.
// The plug-in and the Dock icon host compile this file on their own (scripts/dock-programs.sh): Foundation, ProfileCore, AppPlaces and the
// agent's lease (AuditIPC.swift) only. The plug-in opens no socket: it looks at the lease and posts notices.

enum DockTile {
    /// The plug-in bundle in cl_audit.app's PlugIns (unused there: cl_audit.app names no Dock tile plug-in) and in each
    /// Dock icon app's, which does (Installer.install).
    static let bundleName = "Dock Tile.docktileplugin"
    /// The plug-in's own class, which every copy carries; macOS creates the subclass the copy registers (className).
    static let baseClass = "ClAuditDockTileBase"

    /// The class a profile's copy registers and its Info.plist names: one per profile and build, so copies loaded into one
    /// Dock process never answer for each other (and a new build's copy is never the old one's class).
    static func className(_ id: String, build: String) -> String {
        "ClAuditDockTile_" + Data(id.utf8).map { String(format: "%02x", $0) }.joined() + "_" + build
    }

    /// A profile id as a file name may carry it, else nil: the plug-in reads it from a copy's Info.plist and names its
    /// heartbeat and log by it. Any letters (Store.newID keeps a name's own, "café" included); never a folder step, a
    /// hidden name, a control character or more than 200 bytes.
    static func plainID(_ id: String) -> String? {
        !id.isEmpty && id.utf8.count <= 200 && !id.hasPrefix(".") && !id.contains("/")
            && !id.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) ? id : nil
    }

    static var folder: URL { AppPlaces.folder.appendingPathComponent("docktile") }
    static func beatURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).beat") }
    static func logURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).log") }

    /// A profile's heartbeat, log and window word go with its Dock icon app (or the profile): an old heartbeat would
    /// otherwise read as the Dock drawing a new copy's tile.
    static func forget(_ id: String) {
        guard plainID(id) != nil else { return }
        for u in [beatURL(id), logURL(id), logURL(id).appendingPathExtension("1"), windowURL(id)] { try? FileManager.default.removeItem(at: u) }
    }

    // (the heartbeat's reading, the agent's rule and the app's bridges: DockTileApps.swift)

    // MARK: the window dot

    /// Whether the profile's Claude window runs, as the agent last saw it ("1" or "0" in docktile/<id>.window): the
    /// plug-in draws the open dot from it (the agent reads; the plug-in only draws). The agent posts `windowNote` (the
    /// profile's id) when it changes.
    static func windowURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).window") }
    static let windowNote = NoticeNames.app("docktile-window")

    /// The agent's word on the window (a capped read: the plug-in reads it in the Dock's process). No word: closed.
    static func windowOpen(_ id: String) -> Bool {
        SafeRead.whole(windowURL(id).path, max: 16).map { String(decoding: $0, as: UTF8.self).hasPrefix("1") } ?? false
    }

    /// The agent's write, only when it changed, with the notice.
    static func setWindowOpen(_ id: String, _ open: Bool) {
        guard windowOpen(id) != open || !FileManager.default.fileExists(atPath: windowURL(id).path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data((open ? "1" : "0").utf8).write(to: windowURL(id), options: .atomic)
        DistributedNotificationCenter.default().postNotificationName(windowNote, object: id, userInfo: nil, deliverImmediately: true)
    }
}

// (the Dock icon's right-click menu, the app's and the tile's: DockTileMenu, Sources/DockMenu.swift)

extension DockTile {
    /// The Dock tile plug-in's menu asks the agent (DockTileMenu.object).
    static let menuNote = NoticeNames.app("docktile-menu")

    /// The agent runs and listens: it holds its lease (AuditAgentLease), which goes the moment it ends and while cl_audit is in the Trash,
    /// and its mark doesn't say it is paused after crashes (it hears nothing then). With no lease file, an agent from before the lease: its
    /// mark was written within three of its beats (a few seconds' clock step allowed). A look at a lock and a capped read, nothing written:
    /// the plug-in asks it in the Dock's process, where it can't look at other processes.
    static func agentRuns(now: Date = Date()) -> Bool {
        let held = AuditAgentLease.state(at: AuditIPCPath.defaultLease())
        if held == false { return false }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        let mark = SafeRead.whole(AppPlaces.agentMarkURL.path, max: SafeRead.recordMax).flatMap { try? dec.decode(MarkBeat.self, from: $0) }
        if held == true { return mark?.pausedUntil.map { $0 <= now } ?? true }
        guard let m = mark else { return false }
        let age = now.timeIntervalSince(m.beat)
        // (5: SurfaceSnapshot.clockSkew, as far ahead as any observation may be. The number, not its name: naming it would link the snapshot and all
        // it is made of into the Dock tile plug-in. Checks/docktile holds the two together)
        return age >= -5 && age < AppPlaces.agentBeatSeconds * 3 && (m.pausedUntil.map { $0 <= now } ?? true)
    }

    /// The two fields of the agent's mark (AgentMark, Agent.swift) this asks, by AgentMark's own names: when it last beat, and
    /// until when it waits after crashes. Checks/docktile writes an AgentMark and reads it back through this.
    private struct MarkBeat: Decodable { var beat: Date; var pausedUntil: Date? }
}

extension AuditIPCPath {
    /// The agent's lease file, beside its mark.
    static func defaultLease() -> URL { AppPlaces.folder.appendingPathComponent("agent.lease") }
}

extension AuditAgentLease {
    /// Whether an agent holds the lease at `url`; nil: there is no lease file (only an agent from before the lease has run, or none).
    /// One look, at one open file: no socket, nothing written, no link followed. Whatever is there and isn't a lease file of this user's in
    /// a folder of this user's (a link, one that leads nowhere too) is false, never nil: it doesn't bring the mark back in.
    static func state(at url: URL) -> Bool? {
        guard url.isFileURL, let path = try? AuditIPCPath(url.path) else { return nil }
        let folder: AuditIPCDirectory
        do { folder = try AuditIPCDirectory(path: path.directory, access: .existing) }
        catch AuditIPCError.system(_, Darwin.ENOENT) { return nil }
        catch { return false }
        // (the folder stays open until the file is, and its closing says nothing over the reason)
        let (fd, why) = withExtendedLifetime(folder) {
            let fd = Darwin.openat(folder.fd, path.name, Darwin.O_RDONLY | Darwin.O_NOFOLLOW | Darwin.O_CLOEXEC | Darwin.O_NONBLOCK)
            return (fd, fd < 0 ? Darwin.errno : 0)
        }
        guard fd >= 0 else { return why == Darwin.ENOENT ? nil : false }
        defer { _ = Darwin.close(fd) }
        var st = Darwin.stat()
        guard Darwin.fstat(fd, &st) == 0, st.st_mode & Darwin.S_IFMT == Darwin.S_IFREG, st.st_uid == Darwin.geteuid() else { return false }
        // (a shared lock: only the agent's own, which is exclusive, refuses it, never another tile that looks at the same moment. The one call
        // without its module's name: `Darwin.flock` is the struct of that name, and Swift has no way to say the function's)
        if flock(fd, Darwin.LOCK_SH | Darwin.LOCK_NB) == 0 {
            _ = flock(fd, Darwin.LOCK_UN)
            return false
        }
        return Darwin.errno == Darwin.EWOULDBLOCK
    }
}

// (the heartbeat's reading, TileTracker and the bridges from AccountEntry: DockTileApps.swift)
