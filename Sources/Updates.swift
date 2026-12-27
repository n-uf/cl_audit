// Updates: whether a newer cl_audit has been released, said quietly in Settings. Nothing is downloaded or installed: the badge opens the
// release's page in the browser.
//
// The check is cl_kit's (AppLifecycle's UpdateChecker, cl_quick's too): while cl_audit is open, a little after its launch and then about
// once a day, it asks GitHub for the latest release (GET https://api.github.com/repos/n-uf/cl_audit/releases/latest), anonymously: no
// token, no cookies, only a generic User-Agent, "cl_audit". A tag newer than the app's own version is told of on Settings ▸ General ▸
// About and in the Settings display. No release yet, GitHub's rate limit or no network shows nothing. About ▸ Updates turns it off; off
// makes no request at all and shows nothing.
//
// It keeps two things in updates.json in cl_audit's folder: when it last asked and the newest release seen (version and page). That is one
// write of the app's like any other: it goes through AppGate, so once Uninstall stops the writers nothing is asked or written, and a folder
// that is gone is never made again.

import AppKit
import AppLifecycle
import audit_ui
import Foundation
import os

/// The app's one update check. Main thread (`@unchecked Sendable`: what changes is touched there alone, but for `on`, which has its lock).
/// It looks until `stop`, or until nothing holds it.
final class AppUpdates: ObservableObject, @unchecked Sendable {
    static let repository = UpdateChecker.Repository("n-uf/cl_audit")!
    static let key = "checkForUpdates"
    static var file: URL { Store.folder.appendingPathComponent("updates.json") }

#if CL_AUDIT_CHECKS
    /// A check build asks nobody and keeps nothing, unless a check puts one of its own here.
    static var shared: AppUpdates {
        get { sharedHeld.withLockUnchecked { $0 } }
        set {
            let old = sharedHeld.withLockUnchecked { held -> AppUpdates in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let sharedHeld = OSAllocatedUnfairLock<AppUpdates>(
        uncheckedState: AppUpdates(current: "?", file: nil, isOn: true, gate: LifecycleGate(), ask: { _ in .none }))
#else
    static let shared = AppUpdates(current: DashboardSettings.bundleVersion.version, file: file, isOn: UserDefaults.standard.object(forKey: key) as? Bool ?? true,
                                   gate: AppGate.writers, keep: { UserDefaults.standard.set($0, forKey: key) }, ask: UpdateChecker.github)
#endif

    private let checker: UpdateChecker
    private let gate: LifecycleGate
    private let on: OSAllocatedUnfairLock<Bool>
    private let keep: (Bool) -> Void
    private let browser: (URL) -> Void
    @Published private var known: UpdateChecker.Update?
    private var running: Task<Void, Never>?, asking: Task<Void, Never>?

    /// `gate`: the app's writers'. `keep`: the setting was changed. `ask`: GitHub, or a check's stand-in (there is no default: a check can't
    /// reach the network by leaving it out). `now` and `browser` are for the checks.
    init(current: String, file: URL?, isOn: Bool, gate: LifecycleGate, keep: @escaping (Bool) -> Void = { _ in },
         ask: @escaping @Sendable (UpdateChecker.Repository) async -> UpdateChecker.Answer, now: @escaping @Sendable () -> Date = { Date() },
         browser: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        let on = OSAllocatedUnfairLock(initialState: isOn)
        self.on = on; self.gate = gate; self.keep = keep; self.browser = browser
        checker = UpdateChecker(repository: Self.repository, current: current, file: file, enabled: { on.withLock { $0 } }, ask: ask, now: now)
    }

    /// About ▸ Updates. Turned on, what was known shows again, and GitHub is asked if a day has passed.
    var isOn: Bool {
        get { on.withLock { $0 } }
        set {
            guard newValue != isOn else { return }
            objectWillChange.send()
            on.withLock { $0 = newValue }
            keep(newValue)
            asking?.cancel()     // (off: the one under way is given up at once)
            guard newValue, running != nil else { return }
            let checker = checker, gate = gate
            asking = Task { [weak self] in
                // (given up by turning it off, even if it is on again by now: what it brings is old, and a newer one is asking)
                guard let update = try? await gate.write({ await checker.checkIfDue() }), !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard !Task.isCancelled, self?.isOn == true else { return }
                    self?.known = update
                }
            }
        }
    }

    /// The newer release to tell of, or nil: none known, not newer than this one, or the check is off.
    var available: UpdateChecker.Update? { isOn ? known : nil }

    /// Its page on GitHub, in the browser.
    func openPage() { if let u = available { browser(u.page) } }

    /// Looks a little after a launch, then once an hour whether a day has passed: one write of the app's, which ends when the gate closes.
    func start(firstAfter delay: TimeInterval = .random(in: 45...90)) {
        guard running == nil else { return }
        // (the task runs until it is cancelled, so it holds the checker alone: holding this too, neither would ever go)
        let checker = checker, gate = gate
        running = Task { [weak self] in
            try? await gate.write { [weak self] in
                await checker.run(firstAfter: delay) { [weak self] update in Task { @MainActor [weak self] in self?.known = update } }
            }
        }
    }
    func stop() { running?.cancel(); asking?.cancel(); running = nil; asking = nil }
    deinit { running?.cancel(); asking?.cancel() }
}
