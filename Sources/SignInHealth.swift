// The Terminal sign-in's health alert (UsageReader.noteSignIn sends it, at the profile's alerts switch): one alert when a
// sign-in seen working is lost in a way that won't come back by itself.
// - Gone (no sign-in for the folder): when two reads `retry` apart both find none (not the moment of a /login, nor a
//   profile being removed).
// - Expired: only when Anthropic rejected a token that hadn't lapsed, and still did after the sign-in was read again (Claude
//   Code may have swapped it in between), or when two of cl_audit's own renewals in a row failed while the Mac was online.
//   Never the routine lapse of the access token, which an idle profile reaches every few hours and Claude Code renews at
//   its next use.
// Never at the first read: only a change seen. Once it reads again, armed again. Rules here, pure, for the checks.

import Foundation
import Network
import os

struct SignInHealth {
    enum Lost: Equatable { case signedOut, expired }

    private(set) var seenWorking = false
    private(set) var alerted = false
    private var rejected: (key: String, read: Date)?
    private var missingSince: Date?

    /// One look at the reader. `rejectedKey`: the kept token's key when Anthropic rejected it before it lapsed (nil when
    /// not rejected, lapsed, or its lapse time isn't known); `signInRead`: when the sign-in was last read; `renewFailed`:
    /// cl_audit's own renewals failed, twice in a row while online, since it last read; `retry`: how far apart two reads
    /// that find no sign-in must be. The loss to alert, once.
    mutating func look(state: FetchState, rejectedKey: String?, signInRead: Date, renewFailed: Bool, retry: TimeInterval) -> Lost? {
        var lost: Lost?
        switch state {
        case .ok:
            seenWorking = true; alerted = false; rejected = nil; missingSince = nil
            return nil
        case .noLogin:
            if let first = missingSince {
                if signInRead.timeIntervalSince(first) >= retry - 1 { lost = .signedOut }
            } else {
                missingSince = signInRead
            }
        case .expired:
            missingSince = nil                                    // (a sign-in is there)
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

    /// "Claude Work's Terminal sign-in expired" / "Claude Work's Terminal sign-in is gone".
    static func title(_ name: String, _ lost: Lost) -> String {
        switch lost {
        case .expired: return "Claude \(name)'s Terminal sign-in expired"
        case .signedOut: return "Claude \(name)'s Terminal sign-in is gone"
        }
    }

    static let body = "Sign in again from cl_audit to keep reading its usage"
}

/// Whether the Mac is online now, as the system's network path says it (started at first use; until its first word, not
/// online).
enum Online {
    private static let monitor: OSAllocatedUnfairLock<NWPathMonitor> = {
        let m = NWPathMonitor()
        m.start(queue: DispatchQueue(label: "cl_audit.online", qos: .utility))
        return OSAllocatedUnfairLock(uncheckedState: m)
    }()
    // (the path is read outside the lock)
    static var now: Bool { monitor.withLockUnchecked { $0 }.currentPath.status == .satisfied }
}
