// The Terminal sign-in's health alert (UsageReader.noteSignIn sends it, at the profile's alerts switch): one alert when a
// sign-in seen working is lost in a way that won't come back by itself.
// - Signed out (no sign-in for the folder): always.
// - Expired: only when Anthropic rejected a token that hadn't lapsed, and still did after the sign-in was read again (Claude
//   Code may have swapped it in between), or when cl_audit's own renewal failed. Never the routine lapse of the access token,
//   which an idle profile reaches every few hours and Claude Code renews at its next use.
// Never at the first read: only a change seen. Once it reads again, armed again. Rules here, pure, for the checks.

import Foundation

struct SignInHealth {
    enum Lost: Equatable { case signedOut, expired }

    private(set) var seenWorking = false
    private(set) var alerted = false
    private var rejected: (key: String, read: Date)?

    /// One look at the reader. `rejectedKey`: the kept token's key when Anthropic rejected it before it lapsed (nil when
    /// not rejected, lapsed, or its lapse time isn't known); `signInRead`: when the sign-in was last read; `renewFailed`:
    /// cl_audit's own renewal failed since it last read. The loss to alert, once.
    mutating func look(state: FetchState, rejectedKey: String?, signInRead: Date, renewFailed: Bool) -> Lost? {
        var lost: Lost?
        switch state {
        case .ok:
            seenWorking = true; alerted = false; rejected = nil
            return nil
        case .noLogin:
            lost = .signedOut
        case .expired:
            if renewFailed {
                lost = .expired
            } else if let k = rejectedKey {
                if let r = rejected, r.key == k {
                    if signInRead > r.read { lost = .expired }      // the same token, read again, rejected again
                } else {
                    rejected = (k, signInRead)
                }
            }
        default:
            return nil
        }
        guard let lost, seenWorking, !alerted else { return nil }
        alerted = true
        return lost
    }

    /// "Claude Work's Claude Code sign-in expired" / "Claude Work's Claude Code is signed out".
    static func title(_ name: String, _ lost: Lost) -> String {
        switch lost {
        case .expired: return "Claude \(name)'s Claude Code sign-in expired"
        case .signedOut: return "Claude \(name)'s Claude Code is signed out"
        }
    }

    static let body = "Sign in again from cl_audit to keep reading its usage"
}
