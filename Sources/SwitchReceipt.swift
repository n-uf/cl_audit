// SwitchReceipt: the record of one switch as its file has it, one step of it (TransferStep), and what a transfer writes its steps into
// (TransferRecord). Where the receipts are kept, and how they are read and saved, is SwitchLedger's.
//
// Adapted from claude-transplant, Copyright (c) 2026 Vitaliy Hayda, under the MIT License:
//   Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
//   documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
//   rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
//   permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright
//   notice and this permission notice shall be included in all copies or substantial portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
//   WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
//   COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
//   OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

import Foundation
import ProfileCore

// (SeatID, an account and organisation by their ids only, is ProfileCore's: Core/Identity.swift)

/// One step a transfer writes down (the switch's receipt keeps them).
struct TransferStep: Codable, Equatable {
    enum Kind: String, Codable { case entry, tasks, pointer }
    var kind: Kind
    var path: String                // entry: where it's placed; tasks: the task file; pointer: the transcript
    var sha: String?                // SHA-256 of what this step leaves there (pointer: of the bytes appended)
    var parked: String?             // entry: where its original goes; tasks: the backup of the file before
    var original: String?           // entry: where the original was
    var existed = true              // tasks: the file was there before
    var offset: UInt64? = nil       // pointer: where the appended bytes start (nil once unknown)
    var bytes: String? = nil        // pointer: the appended bytes, base64
    var dev: UInt64? = nil          // pointer: the transcript's identity
    var ino: UInt64? = nil
    var done = false                // written down before acting, marked done after
    var refused: Bool? = nil        // tasks: the write was refused (the file had changed) or put back: nothing to undo
}

/// The record a transfer writes its steps and problems into, saved by its caller before and after every step.
protocol TransferRecord {
    var steps: [TransferStep] { get set }
    var problems: [String] { get set }
    var tasksMoved: Int? { get set }
}

/// The record of one switch, in cl_audit's folder (switches/<id>/receipt.json), saved before and after every step.
struct SwitchReceipt: StoredReceipt, Equatable, Sendable {
    var id: String
    var profile: String
    var standby: String
    var dataDir: String
    var from: SeatID
    var to: SeatID
    var started: Date
    var finished: Date?                 // every step done
    var linked: Date?                   // the profile worked on the new account: from then on, the way back was a switch
    var undone: Date?
    var steps: [Step] = []
    var problems: [String] = []
    /// The moved sessions' groups and pins on the old account, noted before the move (SwitchSidebar.swift).
    var sidebar: SidebarPlan?
    /// The backup made right before anything moved (SessionsBackup.swift), by its id; the backup names this switch too.
    /// nil: none (the sessions weren't moved, or the receipt is from before backups).
    var backup: String?
    /// The folder that backup is in (General ▸ Backups at the time): a later change of that folder doesn't lose it.
    var backupPlace: String?
    /// The receipt of the switch this one switched back ("Undo this switch", 26.11.13 and earlier).
    var undoes: String?
    /// The entries a running Claude Code owned, left where they were ("local_<id>.json").
    var held: [String]?
    /// Undo ran but left these as they were (outside the switch's places, changed since, or couldn't be taken away): only
    /// partly undone, and still open for another Undo.
    var left: [String]?
    var partlyUndone: Date?
    /// How many scheduled tasks the tasks' step moved (written down with the step; nil for older receipts).
    var tasksMoved: Int?
    /// How many names shaped like an entry, but not one, were left in place (SessionTransfer.odd; nil: none, or older).
    var leftInPlace: Int?
    /// The switch closed the profile's Claude window for its move (nil: it was closed already, or an older receipt). It stays
    /// closed while the moved sessions aren't linked, and opens again once the switch is settled (SwitchEngine.settled).
    var closedWindow: Bool?
    /// A finish line (SwitchPlan.finishLine): the folder was on `to` before the move, so the folder being on it says nothing
    /// about the move; linkReached never links one that hasn't finished (a stop keeps Undo), the run's own end links it.
    var finishLine: Bool?

    /// What this switch still has moved now: its placed session entries still where it put them, unchanged, and its
    /// scheduled tasks while the new account's task file is still as it wrote it. (Undo takes them back; after a partial
    /// Undo, only what's left counts.)
    func stillMoved() -> (sessions: Int, tasks: Int) {
        let fm = FileManager.default
        let sessions = steps.filter { $0.kind == .entry && $0.done && fm.fileExists(atPath: $0.path) }.count
        // each task file still as this switch wrote it: the tasks are out of the old account (and, once the second is
        // written, in the new one); a stop between the two leaves them in neither, which Undo puts back too
        let asWritten = steps.contains { $0.kind == .tasks && $0.done && SafeRead.whole($0.path).map(SwitchFiles.sha) == $0.sha }
        return (sessions, asWritten ? (tasksMoved ?? 1) : 0)
    }

    /// Something was moved, and the switch was neither linked nor undone: Undo still applies.
    var unfinished: Bool { undone == nil && linked == nil && leftAsIs == nil && !steps.isEmpty }
    /// Linked within the last day (nil: not linked): how long a switch's finish line lasts (AccountSettings.switchTarget,
    /// the resolver's split). A link dated ahead of `now` (the clock was set back) counts only within five minutes of it,
    /// so it never keeps the finish line until the clock catches up.
    func linkedLately(now: Date) -> Bool? { linked.map { (-300 ... 24 * 3600).contains(now.timeIntervalSince($0)) } }
    /// "Leave it as it is": the person closed it as it stands (Undo no longer applies; nothing is moved).
    var leftAsIs: Date?
    var moved: Int { steps.filter { $0.kind == .entry && $0.done }.count }

    typealias Step = TransferStep
}

extension SwitchReceipt: TransferRecord {}
