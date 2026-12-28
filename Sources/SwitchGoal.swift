// SwitchGoal: what a switch went for, as the runner holds it while it runs (SwitchRunner.Goal) and as a receipt says it after. Apart from the
// runner, so that whoever only names the account (AccountResolver) doesn't reach what switches.

import audit_ui
import Foundation
import ProfileCore

/// A switch under way: the account wanted, and the account the folder was on when it began.
struct SwitchGoal: Equatable {
    var standby: String?            // the standby account's id; nil: signing in again on the account in use
    var wantedSeat: Seat?           // nil for an address remembered without a sign-in yet
    var wantedEmail: String
    var from: Seat?
    var started: Date
    /// Signing in again on the account already in use: the folder's account is the same before and after.
    var again: Bool { standby == nil && from != nil }
}

extension AccountSettings {
    /// The account the profile's current switch went for: the runner's goal while it has one going or just ended (nil for a
    /// sign-in again); else (after a restart) the profile's newest switch: when it went to Claude Code's account (`code`,
    /// id `codeAccount`), linked or still open, that account (the finish line: only the Claude app is left); when it is
    /// still open and went to another, that one, by the standby entry it names, else by its account ("didn't finish").
    /// nil otherwise: an older switch never names it, a closed one to another account neither, and a sign-in by hand has
    /// none. A linked switch says it for a day after it was linked (the resolver's split keeps the same day): after that the
    /// Claude app left on the other account is no longer "the finish line" of that switch.
    /// (Values in, a word out: asked on any thread, though it stands with a view's words.)
    nonisolated static func switchTarget(goal: SwitchGoal?, newest: SwitchReceipt?, standby: [StandbyAccount],
                             code: String?, codeAccount: String?, now: Date = Date()) -> String? {
        if let g = goal { return g.standby == nil || g.wantedEmail.isEmpty ? nil : g.wantedEmail }
        guard let r = newest, r.undone == nil, r.leftAsIs == nil else { return nil }
        let linkedLately = r.linkedLately(now: now) ?? false
        if let c = code, let id = codeAccount, AccountID.same(r.to.account, id), linkedLately || r.unfinished { return c }
        guard r.unfinished else { return nil }
        let s = standby.first { $0.id == r.standby } ?? standby.first { s in s.seat.map { r.to.same($0) } ?? false }
        return s.map { $0.seat?.email ?? $0.email }
    }
}
