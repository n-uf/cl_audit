// AppTrash: whether this program lies in a Trash, and the wait for a clean-up's steps. What the agent (AgentTrash.swift) and Uninstall both
// need, on its own, so that the agent has it without the rest of Uninstall.

import Foundation
import os

enum AppTrash {
    /// Whether a path is inside a Trash (the user's, or a volume's).
    static func inTrash(_ path: String) -> Bool { path.contains("/.Trash/") || path.contains("/.Trashes/") }

    /// This program's real place now (macOS follows a moved app; Bundle.main keeps the place it started from).
    static func currentExecutablePath() -> String? { Processes.executable(of: getpid()) }

    /// Blocks until `work` is done. On the main thread its run loop goes on meanwhile, as something in the work may need it: call it there
    /// from the run loop (RunLoop.perform, a timer) or a command line, never inside a block of the main queue, which holds back every other
    /// block of it and so what the work waits for.
    @preconcurrency static func waited<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
        let ended = DispatchGroup()
        ended.enter()
        let out = OSAllocatedUnfairLock<T?>(uncheckedState: nil)
        Task.detached {
            let value = await work()
            let old = out.withLockUnchecked { state in let was = state; state = value; return was }
            withExtendedLifetime(old) {}
            ended.leave()
        }
        if Thread.isMainThread {
            while ended.wait(timeout: .now()) == .timedOut { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        } else { ended.wait() }
        return out.withLockUnchecked { state in let value = state; state = nil; return value }!
    }
}
