// Reading (cl_audit's; it came from cl_kit's ProfileCore): the reader's state words as data (`FetchState`) and a sign-in as
// read, without its token (`SignInRead`), the words ReaderMachine (ReaderMachine.swift) decides with. The usage endpoint's
// answer is its numbers in percent, which replace the last ones (the machine's `usageAnswer`).

import Foundation

/// How a profile's last read went. Kept in the status record as its description ("ok", "rateLimited",
/// "failed(\"HTTP 500\")"), so the case names are data: they must not change.
enum FetchState: Equatable {
    case idle, ok, noLogin, expired, denied, unreadable, rateLimited, failed(String)
    /// The account has no Claude plan (ended, or none): signed in, nothing to read. Written "noPlan"; since when is the record's
    /// `noPlanSince` (the machine's `noPlanSince`).
    case noPlan
}

/// A sign-in as read, without its token: what the reader decides on. The app reads it and keeps the token itself; here it
/// is known by `key`, a short hash the app makes of it (two reads of one token have one key).
enum SignInRead: Equatable {
    case token(key: String, expiresAt: Date?, plan: String?)
    /// No sign-in for the folder: no item, or one Claude Code emptied.
    case notFound
    /// The read was refused or timed out.
    case denied
    /// An item is there, but its text isn't a sign-in in a known form.
    case unreadable

    /// The state a read that gave no token puts the profile in.
    var failure: FetchState {
        switch self {
        case .denied: return .denied
        case .unreadable: return .unreadable
        default: return .noLogin
        }
    }

    /// No sign-in, or one in an unknown form: a sign-in may be on its way (looked for again soon).
    var waits: Bool {
        switch self {
        case .notFound, .unreadable: return true
        default: return false
        }
    }
}
