// The account book (cl_audit's; it came from cl_kit's ProfileCore, Core/Standby.swift): how long ago, which standby account
// to offer, a profile's account note, and StandbyTidy.apply over the app's profiles. StandbyAccount, Seat and StandbyTidy's
// key and merge stay in the kit.

import Foundation
import ProfileCore

/// The bookkeeping of a profile's accounts that needs nothing but its records (cl_quick's AccountBook): how long ago, and
/// which standby account to pick. Picks are separate functions side by side, one per question an app asks: `best` (which
/// to offer while a limit is full: the least used with room) and `mostRecent` (the one seen most recently); an app adds
/// its own beside them rather than bending one ranking.
enum AccountBook {
    /// "just now", "12 min ago", "3 h ago", "yesterday", "4 days ago", "3 weeks ago".
    static func ago(_ d: Date, now: Date = Date()) -> String {
        // never a trap: a gap that isn't a number, or longer than ~300 years, is said as that much
        let raw = now.timeIntervalSince(d)
        let s = raw.isFinite ? min(max(0, raw), 1e10) : 0
        switch s {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(s / 60)) min ago"
        case ..<86400: return "\(Int(s / 3600)) h ago"
        case ..<(2 * 86400): return "yesterday"
        case ..<(14 * 86400): return "\(Int(s / 86400)) days ago"
        default: return "\(Int(s / (7 * 86400))) weeks ago"
        }
    }

    /// A date read from a saved record, or nil when it isn't one an app could have written: not a number, before 2000,
    /// or later than now plus `ahead` (a day, or a reset up to two months ahead).
    static func sane(_ d: Date?, now: Date = Date(), ahead: TimeInterval = 86400) -> Date? {
        guard let d, d.timeIntervalSinceReferenceDate.isFinite,
              d >= Date(timeIntervalSince1970: 946_684_800), d <= now.addingTimeInterval(ahead) else { return nil }
        return d
    }

    /// The standby accounts in the order a full limit offers them (cl_quick's rule): those not known to be full first, the
    /// least used first by their week as last read (one never read here counts as unknown, after those read), then the most
    /// recently in use; those known to be full last. Only accounts with a seat can be switched to; the others come at the
    /// end, in the profile's order.
    static func offerOrder(_ list: [StandbyAccount], now: Date = Date()) -> [StandbyAccount] {
        list.enumerated().sorted { a, b in
            func rank(_ s: StandbyAccount) -> Int { s.seat == nil ? 2 : s.knownFull(now: now) ? 1 : 0 }
            let (x, y) = (a.element, b.element)
            if rank(x) != rank(y) { return rank(x) < rank(y) }
            // a week that started again since it was read counts as empty
            func used(_ s: StandbyAccount) -> Double {
                guard let w = s.lastWeek else { return 101 }
                return (s.lastWeekResets.map { $0 <= now } ?? false) ? 0 : w
            }
            if used(x) != used(y) { return used(x) < used(y) }
            let (p, q) = (x.lastInUse ?? .distantPast, y.lastInUse ?? .distantPast)
            return p != q ? p > q : a.offset < b.offset
        }.map(\.element)
    }

    /// The one rule for the standby account offered while a limit is full (wherever an app offers one: preselected, in a
    /// list, in an alert): the first in `offerOrder` that has a seat and isn't known to be full, or nil.
    /// An account remembered by its address only (no seat yet) is never the one offered: whether it has room isn't known,
    /// and switching to it moves nothing (only a sign-in), so it is listed, and picked by hand, but never offered first.
    static func best(_ list: [StandbyAccount], now: Date = Date()) -> StandbyAccount? {
        offerOrder(list, now: now).first { $0.seat != nil && !$0.knownFull(now: now) }
    }

    /// Another pick: the standby account seen in use most recently (with a seat), whatever its numbers; ties keep the
    /// list's order. nil when none was ever in use here.
    static func mostRecent(_ list: [StandbyAccount]) -> StandbyAccount? {
        list.enumerated().filter { $0.element.seat != nil && $0.element.lastInUse != nil }
            .max { a, b in a.element.lastInUse! != b.element.lastInUse! ? a.element.lastInUse! < b.element.lastInUse! : a.offset > b.offset }?.element
    }
}

/// What happened to a profile's accounts, kept to be said once: an account that moved between two profiles by signing in
/// to another one's folder, or a tidied list.
struct AccountNote: Codable, Equatable, Hashable {
    /// came / left: an account signed in to another profile's folder. standsBy: an account this profile remembered on
    /// standby was another profile's account in use until now, and stands by there (one account, one standby list).
    /// tidied: the standby list held one seat twice, or the profile's own account in use; it was tidied to one entry per
    /// seat (StandbyTidy), said once.
    /// noCopy: the app's own record of its profiles was rewritten, but the copy it keeps first couldn't be kept.
    enum Kind: String, Codable { case came, left, standsBy, tidied, noCopy }
    var kind: Kind
    var email: String              // the account (an app may show it masked)
    var profile: String            // the other profile's name
    var at: Date

    init(kind: Kind, email: String, profile: String, at: Date) {
        self.kind = kind; self.email = email; self.profile = profile; self.at = at
    }
}

/// What StandbyTidy needs of a profile: its account in use, its name, its standby list and its note.
protocol StandbyHolder {
    var seat: Seat? { get }
    var name: String { get }
    var standby: [StandbyAccount] { get set }
    var accountNote: AccountNote? { get set }
}

extension StandbyTidy {
    /// `recordOrgs`: the organisation each account's own record names (asked only when an entry whose organisation isn't
    /// known meets two or more seats of its account in one profile).
    static func apply<P: StandbyHolder>(_ list: [P], recordOrgs: () -> [String: String] = { [:] }, now: Date = Date())
        -> (accounts: [P], changed: Bool) {
        var out = list
        var orgs: [String: String]?
        var changed = false
        withoutActuallyEscaping(recordOrgs) { recordOrgs in
            // asked once for all the profiles, and only when needed
            let asked: () -> [String: String] = {
                if orgs == nil { orgs = recordOrgs() }
                return orgs ?? [:]
            }
            for i in out.indices {
                // (the kit's tidy of one list: merging nothing new into it gives the list as it must be)
                let kept = StandbyTidy.merge([], into: out[i].standby, inUse: out[i].seat, recordOrgs: asked)
                if kept != out[i].standby {
                    out[i].standby = kept
                    out[i].accountNote = AccountNote(kind: .tidied, email: "", profile: out[i].name, at: now)
                    changed = true
                }
            }
        }
        return (out, changed)
    }
}
