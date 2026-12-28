// AccountView: what every surface shows of a profile's account, from its status record only: the account in use, the split (the Claude app on
// one account, Claude Code on another) and the one line of state. What the record says is decided in AccountResolver.swift.

import Foundation
import ProfileCore

/// The split's words: the Claude app (the account in use) on one account, Claude Code, whose sign-in reads the numbers, on
/// another. Whether a record is the split is ProfileCore's one rule (Headline.split over the record's owner, which the
/// headline answer and the one value carry); this only says it. Then nothing headline shows Claude Code's numbers as the
/// profile's (Store.status(for:) drops them: no bars, nothing full or red, no countdown, no alert, no switch offer); every
/// surface says the line instead, with one key to log Claude Code in to the app's account. Claude Code's numbers stay only
/// in its own row in Settings ▸ Accounts.
struct SplitUsage: Equatable {
    let app: String                 // the account in use: the Claude app's
    let code: String                // Claude Code's
    /// A switch to Claude Code's account waiting for the Claude app (ResolvedAccount.switchWaits): the app is the one left to
    /// sign in, so there is no key to log Claude Code back in. Otherwise a split by hand.
    var switched = false

    /// The words for record `s` while its headline answer is the split (`split`: the answer's, Headline.split); nil when it
    /// isn't, or the record has no resolver answer to name the accounts.
    static func words(_ s: StatusRecord?, _ split: Headline.Split?) -> SplitUsage? {
        guard let split, let r = s?.resolved else { return nil }
        return of(r, switched: split.switchWaits)
    }

    /// The split of a resolver answer: the app's account and Claude Code's, named as the record names them.
    /// (the split has Claude Code's account by its name or the numbers': Headline.split needs one of them)
    static func of(_ r: ResolvedAccount, switched: Bool) -> SplitUsage {
        SplitUsage(app: r.email ?? r.account.map { "account \($0.prefix(8))" } ?? "the Claude app's account",
                   code: r.codeName ?? r.numbersFor ?? "Claude Code's account", switched: switched)
    }

    /// The split by hand in two names only, the Claude app and Terminal: Settings ▸ Accounts' band headline, and the line on
    /// every surface that says it in full (Claude Code inside the Claude app runs on the app's own sign-in, so the app's
    /// account is the one in use; only Terminal's sign-in, the one cl_audit reads with, is on another). No address: the rows
    /// under it name the accounts. A switch waiting for the app, the card's words on every surface (Settings, menu bar,
    /// widget, Dock panel): "Switching to M@…: one step left. Sign the Claude app in to M@… to finish."
    /// (Main actor, as every word that follows Show emails: the setting is the main thread's.)
    @preconcurrency @MainActor var line: String { line(blur: nil) }
    /// `line` for a given "Show emails" setting (nil: the app's own): what a check hands in.
    @preconcurrency @MainActor func line(blur: Bool?) -> String {
        switched ? "\(Self.switchingHead(code, blur: blur)). Sign the Claude app in to \(AddressSettings.words(code, blur: blur)) to finish."
                 : Self.bandHead
    }
    /// Settings ▸ Accounts' amber band around both rows of the split: its amber headline and the two lines under it.
    static let bandHead = "The Claude app and Terminal are signed in to different accounts."
    static let bandWhy = "cl_audit can read usage only through Terminal's sign-in, so the Claude app's account shows no numbers."
    static let bandFix = "Use the key on either account to put both on the same account."
    /// The one amber line on the dashboard card, the menu bar row and the Dock panel while the split is by hand: a link to
    /// the band.
    static let windowLine = "Claude window on another account"
    /// The keys of the band's two rows: on Terminal's account (it opens the Switch page) and on the Claude app's (Terminal's
    /// own sign-in, the app's address filled in when known).
    static let appSignInKey = "Sign the app in"
    static let terminalSignInKey = "Sign Terminal in"
    /// The Dock panel's compact key in the split: Terminal's sign-in to the window's account.
    static let panelSignInKey = "Sign in"
    /// In place of "Sign Terminal in" while the Claude app's account is known by its id only (no address to sign in to).
    static let appUnknownWords = "Open the Claude window once, so cl_audit learns its account."
    /// The short form where space is short: a switch waiting for the app, its first clause, "Switching to M@…: one step
    /// left"; the split by hand, the line itself (the surfaces short of room draw the amber link in its place).
    @preconcurrency @MainActor var shortLine: String { switched ? Self.switchingHead(code) : line }
    /// The after-switch heading, the same on the card (UsageNotice) and every other surface.
    @preconcurrency @MainActor static func switchingHead(_ to: String, blur: Bool? = nil) -> String {
        "Switching to \(AddressSettings.words(to, blur: blur)): one step left"
    }
    /// Under the line, in place of "No numbers yet": what gives the numbers. Nil while a switch waits for the app (nothing
    /// to sign in to then).
    var numbersHint: String? {
        // (no address in a sentence: "the Claude app's account" names it)
        switched ? nil : "Sign Terminal in to the Claude app's account to see its numbers."
    }
    /// The key: the existing Sign in (Claude Code's own sign-in in Terminal, with the app's address filled in), the Claude
    /// app's row's key in Settings ▸ Accounts. Not a switch. None while a switch waits for the app, and none when the app's
    /// account is known by its id only: the key only ever fills in the app's own address (never Claude Code's), so then
    /// Settings says `appUnknownWords` instead.
    var key: String? { loginEmail.map { _ in Self.terminalSignInKey } }
    /// The address the login fills in: the app's own, when it is known (not while a switch waits for the app).
    var loginEmail: String? { !switched && app.contains("@") ? app : nil }
}

/// What every surface shows of a profile's account, from its status record only (never a file, a log or a seat).
struct AccountView: Equatable {
    var label: String?              // the active account: its address, or "account <8>"; nil: none known
    var numbersOwner: String?       // Claude Code's account, whose numbers they are (or will be, after a switch's first read)
    var lit: Bool                 // the green lamp and "in use"
    /// The active account's id (lower case), from the record; nil for a record from before the resolver.
    var account: String? = nil
    /// The account isn't known because Claude Code's record is too large to read (never shown as "not signed in").
    var recordTooLarge = false
    /// The numbers aren't the active account's: they are Claude Code's, on `numbersOwner`.
    var differs = false
    /// Claude Code's folder account's id (lower case), where the record has it.
    var codeAccount: String? = nil
    /// What the resolver decided: the one line of state is built from it each time it is read (`line`), never kept as text.
    var resolved: ResolvedAccount? = nil
    /// Claude Code's account's organisation (lower case; "" none; nil not known), where the record has it: with
    /// `codeAccount`, one seat (a personal plan and a Team seat share the account id).
    var codeOrganization: String? = nil

    /// The one line of state, built now (AccountView.lineText: an address in it follows Show emails as it is at this read).
    @preconcurrency @MainActor var line: String? { resolved.flatMap { AccountView.lineText($0) } }

    /// The one line of state of answer `r` as a surface says it now: its `line`, else, when the numbers are another account's,
    /// "Usage: Claude Code on" and Claude Code's account (hidden while addresses are hidden: AddressSettings.words). `blur`: a
    /// test override.
    @preconcurrency @MainActor static func lineText(_ r: ResolvedAccount, blur: Bool? = nil) -> String? {
        if let line = r.line { return line }
        // the split's sentence (Store.shown marks it, `splitLine`): built here from the accounts the record names, so no record
        // holds a sentence with an address in it
        if r.splitLine == true { return SplitUsage.of(r, switched: r.switchWaits == true).line(blur: blur) }
        guard r.codeUsageLine == true, let name = r.codeName else { return nil }
        return ResolvedAccount.usageOnPrefix + AddressSettings.words(name, blur: blur)
    }

    static func of(_ s: StatusRecord?) -> AccountView {
        guard let s else { return AccountView(label: nil, numbersOwner: nil, lit: false) }
        if let r = s.resolved {
            return AccountView(label: r.email ?? r.account.map { "account \($0.prefix(8))" }, numbersOwner: r.codeName ?? r.numbersFor,
                               lit: r.lit, account: r.account, recordTooLarge: r.recordTooLarge == true,
                               differs: r.differs, codeAccount: r.codeAccount, resolved: r, codeOrganization: r.codeOrganization)
        }
        // a record from before the resolver (or none written yet): the sign-in it was read for
        let who = s.loginEmail ?? s.expectedEmail
        return AccountView(label: who, numbersOwner: who, lit: who != nil)
    }

    /// "ultra-1": the account in use with no label (showing it, with its lamp, says it's in use).
    @preconcurrency @MainActor var inUseLine: String? { short }
    @preconcurrency @MainActor var short: String? { label.map { AccountNames.short($0) } }

    /// This standby account is the one the record names active (by its id, else its address: the one owner rule, the record
    /// naming no organisation): it is in use, so no list shows it on standby too.
    func isActive(_ s: StandbyAccount) -> Bool {
        AccountIdentity(account: account, email: label.flatMap { $0.contains("@") ? $0 : nil }, organization: nil, source: .guessed)
            .sameAccount(s.identity.withoutOrganization)
    }

    /// Claude Code's account when it isn't the active one (the Claude app is still on another, e.g. right after a switch):
    /// Settings ▸ Accounts gives it a row of its own, with the numbers (they are its). nil when the numbers are the active
    /// account's.
    var codeRow: String? { differs ? numbersOwner : nil }

    /// This seat is Claude Code's account: its id, and its organisation (a personal plan and a Team seat share the id). Fails
    /// closed: with Claude Code's organisation not known there (nil: a seat not known, an older record), only a seat that
    /// names none itself is taken.
    func isCodeSeat(_ s: Seat) -> Bool {
        guard AccountID.same(codeAccount, s.account) else { return false }
        guard let o = codeOrganization else { return (s.organization ?? "").isEmpty }
        return AccountID.sameOrganization(o, s.organization)
    }

    /// Claude Code's own row is this account: by its id first (a row named "account <8>" has no address), else its address
    /// (the one owner rule, the record naming no organisation).
    func isCodeRow(id: String?, email: String?) -> Bool {
        guard let row = codeRow else { return false }
        return AccountIdentity(account: codeAccount, email: row, organization: nil, source: .guessed)
            .sameAccount(AccountIdentity(account: id, email: email, organization: nil, source: .guessed))
    }

    /// The last line of Claude Code's own row. On the account the profile's current switch went for: only the Claude app's
    /// sign-in is left. On another account (the browser signed in as someone else): the switch didn't finish, and how to
    /// finish or take it back. With no switch going (a sign-in by hand): only that Claude Code is on it.
    @preconcurrency @MainActor static func codeRowWords(code: String, target: String?) -> String {
        guard let t = target, !t.isEmpty else { return "Claude Code is on it." }
        guard t.lowercased() != code.lowercased() else { return "Claude Code is on it; sign the Claude app in to finish." }
        let c = AccountNames.short(code), w = AccountNames.short(t)
        return "Claude Code signed in as \(c), not \(w): the switch didn't finish. Sign Claude Code in as \(w) from the Switch page, or Undo it."
    }

    /// A note may call this account "on standby" only when no box shows it as the active account or as Claude Code's (by
    /// its id first, then its address).
    func mayCallStandby(_ email: String, id: String? = nil) -> Bool {
        if let i = id?.lowercased(), let a = account, i == a { return false }
        if isCodeRow(id: id, email: email) { return false }
        let e = email.lowercased()
        return e != label?.lowercased() && e != codeRow?.lowercased()
    }
}

extension AccountEntry {
    /// The profile as every screen lists its accounts: its standby accounts without the one its record names active
    /// (AccountView.isActive), so an account is never shown in use and on standby at once.
    func listed(by v: AccountView) -> AccountEntry {
        var e = self
        e.standby.removeAll { v.isActive($0) }
        return e
    }

    /// Settings ▸ Accounts' standby rows: every account but the active one and Claude Code's while it has its own row
    /// (AccountView.codeRow), so each account of the profile is listed once.
    func standbyRows(by v: AccountView) -> [StandbyAccount] {
        listed(by: v).standby.filter { !v.isCodeRow(id: $0.seat?.account, email: $0.seat?.email ?? $0.email) }
    }

    /// The plan to show under the active account in Settings ▸ Accounts: the record's (the numbers' account) when they are
    /// its own; else, while Claude Code is on another account, the plan the profile remembers for the active one (nil when
    /// none), never Claude Code's.
    func activePlan(_ v: AccountView, recordPlan: String?) -> String? {
        guard v.codeRow != nil else { return recordPlan }
        return standby.first { v.isActive($0) }?.plan
    }
}
