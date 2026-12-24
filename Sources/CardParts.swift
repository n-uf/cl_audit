// The dashboard card's parts, the app's side: which notice a profile's card shows in place of its numbers, and the plan badge from a
// profile's plan and last reading. The views are audit_ui's (CardParts.swift).

import audit_ui
import CLUI
import Foundation
import ProfileCore

/// (SwiftUI has a SettingsLink of its own since macOS 14: in the app the name is audit_ui's)
typealias SettingsLink = audit_ui.SettingsLink

extension UsageNotice {
    /// What is wrong with Terminal's sign-in, in one line with no address: on another account, expired, signed out, or (while
    /// there are no numbers) not readable; nil when it is fine. The card's heading, and the menu bar's words (MenuBarRow.signInWords).
    static func signInHeading(_ show: ProfileShow) -> String? {
        let d = show.display
        if d.otherAccount { return "Terminal is signed in to another account" }
        switch d.sign {
        case .expired: return "Terminal's sign-in has expired"
        case .signedOut: return "Terminal is signed out"
        case .unreadable where d.usage == nil: return show.record?.state == "denied" ? "Can't read Terminal's sign-in yet" : "Can't read Terminal's sign-in"
        default: return nil
        }
    }

    /// The notice for the card's profile, from its one value (ProfileShow): the split, the sign-in on another account than
    /// the folder's, another profile's account, expired, signed out, or not readable while there are no numbers. The key is
    /// the value's (Sign in… whenever it has one), to the value's address (ProfileShow.loginAddress).
    static func of(_ row: AccountRow) -> UsageNotice? {
        let show = row.show, d = show.display
        let name = row.entry.name.isEmpty ? "this profile" : row.entry.name
        func signIn(_ address: String?) -> String {
            guard let a = address, a.contains("@") else { return "Sign in to read \(name)'s usage." }
            return "Sign in as \(AddressSettings.words(a)) to read \(name)'s usage."
        }
        let address = show.loginAddress
        let key: Key = d.key != nil ? .signIn : .none
        // (signed out or expired, a split by hand kept from the last reading's account is no sign-in any more: the sign-in's
        // own notice below says it, never "signed in to M"; a switch waiting for the app keeps its notice)
        let signedIn = d.sign != .signedOut && d.sign != .expired
        // (the split by hand only while Settings ▸ Accounts draws its band: Terminal's own row, `codeRow`, is there to link to)
        if d.split != nil, let split = show.splitWords, signedIn || split.switched, split.switched || show.view.codeRow != nil {
            if split.switched {
                let to = AddressSettings.words(split.code)
                return UsageNotice(tone: .amber, heading: SplitUsage.switchingHead(split.code),
                                  line: "Sign the Claude app in to \(to) to finish.", key: key)
            }
            // the split by hand: a warning, not a failure (Terminal's numbers still work): one amber line, a link to the
            // profile's Settings ▸ Accounts at the band, where each account has its key; no key on the card (its keys:
            // Show window, amber, then Terminal and ⋯)
            return UsageNotice(tone: .amber, heading: SplitUsage.windowLine, line: "", key: .none,
                              link: SettingsLink.split(row.entry.id))
        }
        let heading = signInHeading(show) ?? ""
        if d.otherAccount {
            return UsageNotice(tone: .red, heading: heading, line: signIn(address), key: key)
        }
        // the plan ended (the sign-in itself is fine): nothing to read, so no bars; one muted line says why and when it ended
        if show.planEnded, d.sign == .ok {
            return UsageNotice(tone: .muted, heading: "", line: NoPlanWords.limitsLine(show.planEndedSince), key: .none)
        }
        switch d.sign {
        case .expired, .signedOut:
            return UsageNotice(tone: .red, heading: heading, line: signIn(address), key: key, signedOut: true)
        // the sign-in fine but not readable now: the last numbers stay while there are any; the notice only without them
        case .unreadable where d.usage == nil:
            if row.status?.state == "denied" {
                return UsageNotice(tone: .amber, heading: heading,
                                  // `security` refused or timed out (Login.read): no prompt is shown, a locked Keychain is the usual cause
                                  line: "The Keychain didn't hand it over: unlock it, then Refresh now.", key: .refresh)
            }
            return UsageNotice(tone: .amber, heading: heading,
                              line: "Claude Code saved it in a form cl_audit doesn't know.", key: .refresh)
        default:
            return nil
        }
    }
}

extension PlanBadge {
    /// `oldSince`: old numbers (ProfileShow.old), said in amber. `ended`: the plan ended (ProfileShow.planEnded), "NO PLAN" over "SINCE
    /// 11 DEC" in place of the plan and the last refresh.
    init(plan: String?, updated: Date?, tone: DisplayWindow.Tone = .normal, oldSince: Date? = nil, ended: Bool = false, endedSince: Date? = nil) {
        self.init(top: ended ? NoPlanWords.badgeTop : plan.map(Account.planWords) ?? "–", updated: updated, tone: tone, oldSince: oldSince,
                  endedLine: ended ? NoPlanWords.badgeBottom(endedSince) : nil, age: AgeWords.of)
    }
}
