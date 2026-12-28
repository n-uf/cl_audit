// What's running, for the pages that want Claude closed first (New profile, Remove, Uninstall): the watch over the Claude apps and Claude
// Code sessions of this Mac, and the look a click makes. (How folders are compared: FolderKey.swift; whose folder is whose: FolderRules.swift.)

import AppKit
import os

enum ClaudeRuns {
    /// Quits the Claude desktop apps (their Code-tab sessions end with them).
    static func quitDesktopApps() { ClaudeWindow.quitAll() }
}

/// A delete's or set-up's click-time look (Remove, Uninstall, New profile): one at a time, and called off by Cancel, Esc or
/// leaving the page. Its answer acts only while this gate still holds that very look, so a look that lands after a cancel,
/// or a second click's, never deletes or makes a folder.
@preconcurrency @MainActor
final class ClickGate: ObservableObject {
    @Published private(set) var token: UUID?

    /// A look is under way (the click's button is disabled meanwhile).
    var busy: Bool { token != nil }

    /// Calls the look under way off: when it lands, its answer does nothing.
    func cancel() { if token != nil { token = nil } }

    /// Starts a look made now through `monitor`; `act` gets its answer (nil: couldn't check) only if this gate still holds
    /// that look when it lands. False, with nothing started, while one is under way already.
    @discardableResult
    @preconcurrency func look(_ monitor: RunsMonitor, then act: @escaping @MainActor @Sendable ([ClaudeRun]?) -> Void) -> Bool {
        guard token == nil else { return false }
        let t = UUID()
        token = t
        monitor.refresh { [weak self] fresh in
            guard let self, self.token == t else { return }
            self.token = nil
            act(fresh)
        }
        return true
    }
}

/// Watches what's running every 2 s while the new-account page, Remove or Uninstall is open. `checked`: the last look read
/// which Claude runs. `failed`: it couldn't (the process table couldn't be read): `runs` is then empty and nothing may take
/// that for "none runs"; each page refuses to delete or set up a folder and says `failedWords`.
@preconcurrency @MainActor
final class RunsMonitor: ObservableObject {
    @Published private(set) var runs: [ClaudeRun] = []
    @Published private(set) var checked = false
    @Published private(set) var failed = false
    private var timer: Timer?
    /// This user's Claude Code folders (the profiles'), for another user's `claude` (Processes.codeRunList).
    private var folders: [String] = []

    nonisolated static let failedWords = "cl_audit couldn't check which Claude is running"

    func start(folders: [String] = []) {
        self.folders = folders
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    func stop() { timer?.invalidate(); timer = nil }

    /// Offscreen renders: what counts as running, instead of this Mac's real Claude processes.
    nonisolated static var preview: [ClaudeRun]? {
        get { previewHeld.withLock { $0 } }
        set { previewHeld.withLock { $0 = newValue } }
    }
    private nonisolated static let previewHeld = OSAllocatedUnfairLock<[ClaudeRun]?>(initialState: nil)

    /// The look started last: an older look's answer, landing after it, is dropped (`apply`), so a stale "none runs" never
    /// overwrites a newer "couldn't check".
    private var generation = 0

    /// A new look's number (the newest from now on).
    func begin() -> Int { generation += 1; return generation }

    /// Looks again, off the main thread. `done`, on the main thread, gets this look's own answer (nil: couldn't check): what a
    /// delete or set-up decides on when it is clicked, never a look up to 2 s old.
    @preconcurrency func refresh(_ done: (@MainActor @Sendable ([ClaudeRun]?) -> Void)? = nil) {
        let folders = self.folders, g = begin()
        DispatchQueue.global(qos: done == nil ? .utility : .userInitiated).async {
            let r = Self.preview ?? Processes.claudeRuns(folders: folders)
            DispatchQueue.main.async { self.apply(r, generation: g); done?(r) }
        }
    }

    /// One look's answer: nil (it couldn't be checked) leaves nothing listed and `checked` false. With `generation`, only the
    /// newest look's answer is taken.
    func apply(_ r: [ClaudeRun]?, generation g: Int? = nil) {
        if let g, g != generation { return }
        guard let r else {
            if !runs.isEmpty { runs = [] }
            checked = false; failed = true
            return
        }
        if r != runs { runs = r }
        checked = true; failed = false
    }
}
