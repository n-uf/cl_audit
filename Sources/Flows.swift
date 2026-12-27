// Flows: cl_audit's side of SafeFiles (SafeFiles.swift), what the data-moving flows share: the one lock they take, with
// cl_audit's words for it (FlowGate.swift, where the flows below this take it), and what stopped half way on a profile, as every
// flow's start check sees it (a restore's own: RestoreReceipts.restoreBlocker, the same words). Each flow keeps its
// receipts in its own ReceiptStore (a switch: switches/, a restore or import: restores/, a re-point: repoints/, side files:
// sides/, a move import: moves/, the move to the default profile: default-moves/), and none of them may start another on top
// of one that is open: the later Undo or Finish would meet files it didn't write.
//
// Who holds whom back:
//   - a restore or import (and its Undo, and the folder pick that follows it) waits for another restore or import of the
//     profile that stopped half way: its words stay as they were; one left as it is (SessionsRestore.leaveAsIs, the
//     Restore page) holds nothing back any more, for a switch either;
//   - a switch waits for a restore or import of the profile that stopped half way, and for the move to the default profile
//     when the profile is the new default or the one it came from, and says which one and where to finish or undo it; a
//     move left as it is (DefaultProfile.leaveAsIs, its card "The move stopped") holds nothing back any more;
//   - a switch that stopped half way holds no restore or import back (an old one can't be finished or undone, and a new
//     one has its own Undo and Leave it as it is on the Sessions card): the Switch page says it on its own, with the words
//     for signing in as the account it went for, so this check leaves it out;
//   - the move's own restore is not held back by the move's record (the record is open while its restore runs); the restore
//     receipt it wrote is what holds the others back;
//   - a re-point's receipt has no Finish and no Undo from a page until it is finished, so it holds nothing back; a window
//     held closed for one is the window marker's business (SwitchMarker).
// Export only reads, so it asks nothing.

import Foundation

enum Flows {
    // MARK: one writer at a time (FlowGate)

    static var lock: FlowLock { FlowGate.lock }
    static func takeLock() throws -> FlowLock.Held { try FlowGate.takeLock() }
    static func busy() -> String? { FlowGate.busy() }

    // MARK: what stopped half way

    /// The flow that asks.
    enum Asking {
        case switching                  // an account switch (the Switch page, SwitchEngine.run under its lock)
        case restoring                  // a restore, an import, their Undo, the folder pick, the default-profile move's restore
    }

    /// Why a flow of this profile may not start, or nil. `except`: the receipt of the restore the caller is itself finishing
    /// or undoing.
    static func blocker(profile: String, except id: String? = nil, for flow: Asking) -> String? {
        switch flow {
        case .restoring:
            return RestoreReceipts.restoreBlocker(profile: profile, except: id)
        case .switching:
            if let m = DefaultMoveReceipts.unfinished(involving: profile) {
                return "The move to the default profile stopped half way on \(SessionsSupport.dateWords(m.started)). "
                    + "Finish it or undo it first, in Settings ▸ General: its card “The move stopped” has the button."
            }
            guard let r = RestoreReceipts.halfWay(profile: profile, except: id) else { return nil }
            let imp = r.importedFrom != nil
            return "\(imp ? "An import" : "A restore") of this profile stopped half way on \(SessionsSupport.dateWords(r.started)). "
                + "Finish it or undo it first: once you leave the Switch page, the profile's tile in Settings opens its page."
        }
    }
}
