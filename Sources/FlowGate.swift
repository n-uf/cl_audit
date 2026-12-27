// FlowGate: the one lock every flow that writes or copies sessions takes (a backup, export, restore, import, move or switch), with
// cl_audit's words for it when it can't be taken. On its own, so a flow takes it without reaching the check of what stopped half way
// (Flows.swift), which looks at the flows' receipts.

import Foundation

enum FlowGate {
    /// cl_audit's own lock (switches/.lock), and claude-transplant's: claude-transplant 4.2.1 runs
    /// `/usr/bin/lockf -k -s -w -t 0 <its folder>/lock …` (a flock; -k keeps the file between runs), or perl's flock on the same
    /// file, and makes the folder and the file when they're missing. cl_audit makes them too, so a claude-transplant that starts
    /// meanwhile finds the lock held, even on its first run.
    static let lock = FlowLock(path: SwitchLedger.root.appendingPathComponent(".lock").path,
                               other: (expand("~/Library/Application Support/claude-transplant") as NSString).appendingPathComponent("lock"))

    /// Takes the lock for one restore, import, move or switch, held until `release()`; when it can't be taken, cl_audit's words
    /// (SwitchError.busy).
    static func takeLock() throws -> FlowLock.Held {
        do {
            return try lock.take()
        } catch let busy as FlowLock.Busy {
            switch busy {
            // (the lock doesn't say who holds it: every flow that writes or copies sessions takes it, so it names them all)
            case .held: throw SwitchError.busy("Another backup, export, restore, import, move or switch is under way.")
            case .unopenable: throw SwitchError.busy("Couldn't take cl_audit's lock.")
            case .otherUnopenable: throw SwitchError.busy("Couldn't check claude-transplant's lock.")
            case .otherHeld: throw SwitchError.busy("claude-transplant is moving sessions; wait for it to finish.")
            }
        } catch {
            throw SwitchError.busy("Couldn't take cl_audit's lock.")       // (never the system's own words: they name a path)
        }
    }

    /// Whether one restore, import or move is under way elsewhere (cl_audit's own lock) or claude-transplant is moving
    /// sessions (its lock): the words, or nil. Takes the locks and lets go at once. Taking claude-transplant's flock for
    /// that instant can make a `lockf -t 0` caller that starts in that very moment fail once; it is only a look.
    static func busy() -> String? {
        do { try takeLock().release(); return nil } catch { return PlainWords.why(error) }
    }
}
