// TrashWatch: whether cl_audit.app has really gone, before anything asks what to do with what belongs to it (Uninstall.swift).
//
// An app that isn't in its place for a moment is usually being updated: the copy there goes and the new one comes, sometimes slowly.
// So a missing app starts a wait of 5 seconds of awake time (CLOCK_UPTIME_RAW: a clock someone sets, a time zone or a sleep moves
// nothing), looked at twice a second, and the wait ends by itself the moment the app is back (an update, Put Back). Only then is the
// person asked, and nothing is moved without their answer.
//
// "In its place" is /Applications and ~/Applications, by the bundle identifier in the copy's own Info.plist. LaunchServices is never
// asked: it knows copies in the Trash, in Downloads and on other disks.

import Foundation

/// The wait, as values in and a word out: no clock and no file of its own.
struct TrashWatch: Equatable {
    /// How long the app must stay away, in nanoseconds of awake time.
    static let wait: UInt64 = 5_000_000_000

    enum Step: Equatable {
        /// The app is there: nothing to do.
        case idle
        /// Away, not yet for long enough.
        case waiting
        /// It came back while it was waited for.
        case back
        /// Away for the whole wait: ask.
        case ask
    }

    /// When it was first seen away; nil: it isn't.
    private(set) var since: UInt64?
    var active: Bool { since != nil }

    mutating func look(gone: Bool, uptime: UInt64) -> Step {
        guard gone else {
            defer { since = nil }
            return since == nil ? .idle : .back
        }
        // (a clock that only ever runs forward: one behind the start is another boot's, and the wait begins again)
        guard let from = since, uptime >= from else { since = uptime; return .waiting }
        return uptime - from >= Self.wait ? .ask : .waiting
    }

    /// Nanoseconds the Mac has been awake since it started.
    static func uptime() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    // MARK: is it in its place

    static var places: [URL] { [Installer.appsFolder] + Installer.oldAppsFolders }

    /// A cl_audit.app stands in one of `folders`: a copy with its bundle identifier under any name, or one of its name that can't be read
    /// yet (being copied there now).
    static func installed(in folders: [URL] = places, bundleID: String = Installer.managerID) -> Bool {
        let fm = FileManager.default
        for folder in folders {
            let usual = folder.appendingPathComponent("cl_audit.app")
            if fm.fileExists(atPath: usual.path), Installer.info(usual).map({ $0["CFBundleIdentifier"] as? String == bundleID }) ?? true { return true }
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            if names.contains(where: { $0.hasSuffix(".app") && Installer.info(folder.appendingPathComponent($0))?["CFBundleIdentifier"] as? String == bundleID }) { return true }
        }
        return false
    }
}

/// The wait at work in the agent or a Dock icon app: looks twice a second from `begin` until the app is back or gone for good. Main
/// thread only.
final class TrashWatcher {
    private var watch = TrashWatch()
    private var timer: Timer?
    private let uptime: () -> UInt64
    private let gone: () -> Bool
    private let back: () -> Void
    private let ask: () -> Void

    /// `back`: it returned, go on as before; `ask`: it stayed away.
    init(uptime: @escaping () -> UInt64 = TrashWatch.uptime, gone: @escaping () -> Bool, back: @escaping () -> Void, ask: @escaping () -> Void) {
        self.uptime = uptime; self.gone = gone; self.back = back; self.ask = ask
    }

    /// Waiting now: whoever holds this reads nothing meanwhile.
    var active: Bool { watch.active }

    /// The first look, and the ones after it while the app is away. Asked again while it waits, it does nothing.
    func begin() {
        guard !active else { return }
        step()
        guard active else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func step() {
        switch watch.look(gone: gone(), uptime: uptime()) {
        case .idle, .waiting: return
        case .back: end(); back()
        case .ask: timer?.invalidate(); timer = nil; ask()       // (still active: nothing is read while the question stands)
        }
    }

    /// The wait is over.
    func end() { timer?.invalidate(); timer = nil; watch = TrashWatch() }
}
