// A profile as its headline surfaces show it (ProfileCore step 3a: the menu bar icon with its row and menu, the Dock icon
// with its face, its menu and its panel; step 3b: the dashboard card and the palette's row): ProfileCore's one "what to
// show" value (ProfileDisplay), made once from the profile's status record, and cl_audit's words for it. The surfaces draw
// this and decide nothing themselves: not whether the numbers show, how old they are, what is full, the lamp, the key, the
// line or the split.

import Foundation
import ProfileCore
import audit_ui

extension ClaudeStatus.Notice {
    /// The tone the module's views draw it in.
    var tone: ClaudeStatusTone { kind == .outage ? .outage : kind == .resolved ? .resolved : .problem }
}

struct ProfileShow {
    let entry: AccountEntry
    /// The one value.
    let display: ProfileDisplay
    /// The record as the headline surfaces read it (Store.status(for:)): its plan, problem, renew note and addresses.
    let record: StatusRecord?
    /// The account's names: the active account for the account line, and the standby lists without it.
    let view: AccountView
    /// The split's words (SplitUsage), only while the display says the split.
    let splitWords: SplitUsage?

    /// The value for `raw`, the record as read (Store.status(_:)), at `now`.
    @preconcurrency @MainActor static func of(_ e: AccountEntry, raw read: StatusRecord?, now: Date = Date()) -> ProfileShow {
        let raw = read?.current(now: now)
        let ages = Store.ages(e, resolved: raw?.resolved)       // (in the split, Terminal's numbers only when the record names them)               // (Store.status(_:) has done it already; once more changes nothing)
        let shown = raw.map { Store.shown($0, for: e, now: now) }
        guard let raw else {
            let d = ProfileDisplay.make(Headline.of(Headline.Owner(), signedIn: true, readAt: nil, now: now, ages: ages), read: nil,
                                        sign: .ok, inUse: false, ages: ages, now: now)
            return ProfileShow(entry: e, display: d, record: nil, view: AccountView.of(nil), splitWords: nil)
        }
        let sign: ProfileDisplay.SignIn = raw.state == "expired" ? .expired : raw.state == "noLogin" ? .signedOut
            : raw.state == "denied" || raw.state == "unreadable" ? .unreadable : .ok
        let view = AccountView.of(shown)
        let r = raw.resolved
        var d = ProfileDisplay.make(raw.headline(now: now, ages: ages), read: Usage.of(raw), sign: sign, otherAccount: raw.mismatch,
                                    inUse: view.lit, note: r.flatMap { AccountView.lineText($0) }, splitTo: r?.email.flatMap { $0.contains("@") ? $0 : nil }, ages: ages, now: now)
        // a record from before the resolver has no line to say it in (Store.shown neither): no "account not confirmed" there
        if r == nil, d.line == .unconfirmed { d.line = nil }
        return ProfileShow(entry: e, display: d, record: shown, view: view, splitWords: SplitUsage.words(raw, d.split))
    }

    /// The profile's value now, from its saved record.
    @preconcurrency @MainActor static func load(_ e: AccountEntry, now: Date = Date()) -> ProfileShow { of(e, raw: Store.status(e.id), now: now) }

    var usage: Usage? { display.usage }

    /// The credits were read longer ago than the bars' grey threshold for this profile's read interval: the Credits bar
    /// drawn grey, even under fresh numbers (StatusRecord.creditsOld).
    func creditsOld(now: Date = Date()) -> Bool { record?.creditsOld(pollMinutes: entry.pollMinutes, now: now) ?? false }

    /// The limits observed longer ago than that threshold while others were seen since ("5h", "wk", a model's own key): their bars grey.
    func oldLimits(now: Date = Date()) -> Set<String> { record?.oldLimits(pollMinutes: entry.pollMinutes, now: now) ?? [] }

    /// Old numbers (the stale tier) said plainly: when they're from ("43 min old" is OldNumbers.age of it) and the amber
    /// line with the time and why. nil while the numbers aren't old.
    func old(now: Date = Date()) -> (at: Date, line: String)? {
        guard display.tier == .stale, let r = record, let at = r.updatedAt else { return nil }
        return (at, OldNumbers.line(from: at, state: r.state, nextTry: r.nextTry, claude: claudeStatus, now: now))
    }

    /// Claude's own status for this profile's record, while Settings ▸ General ▸ Privacy ▸ Claude's status is on.
    var claudeStatus: ClaudeStatus? { ClaudeStatusSetting.on ? record?.claudeStatus : nil }

    /// What the card, the menu and the icon say about Claude's own status: nil when nothing is reported, the feed can't be read
    /// or the setting is off (ClaudeStatus.notice).
    func claudeNotice(now: Date = Date()) -> ClaudeStatus.Notice? { claudeStatus?.notice(now: now) }

    /// The line under the bars carries the incident already (a failed read's reason while Claude reports a problem): the line
    /// says it once, so the standalone incident line is left out.
    func numbersLineSaysClaude(now: Date = Date()) -> Bool {
        guard let r = record, numbersLine(now: now) != nil else { return false }
        return OldNumbers.claudeSays(state: r.state, claude: claudeStatus, now: now)
    }

    /// The incident line of its own: the notice, except where a failed read's line already says it (one line, not two).
    func claudeLine(now: Date = Date()) -> ClaudeStatus.Notice? {
        guard let n = claudeNotice(now: now), !(n.hasMark && numbersLineSaysClaude(now: now)) else { return nil }
        return n
    }

    /// The line under the bars: old numbers' amber line (`old` true), else, while a refresh failed and the numbers are still
    /// recent, the muted "Last refresh failed: …"; nil with no numbers or nothing to say.
    func numbersLine(now: Date = Date()) -> (text: String, old: Bool)? {
        if let o = old(now: now) { return (o.line, true) }
        guard usage != nil, let r = record, let f = OldNumbers.failedLine(state: r.state, nextTry: r.nextTry, claude: claudeStatus, now: now) else { return nil }
        return (f, false)
    }
    var needsLogin: Bool { display.needsLogin }

    /// No numbers, and Terminal's sign-in is what brings them back (signed out, expired, on another account): the menu bar icon
    /// says "sign in" in place of empty bars. Not a plan that ended (signing in changes nothing there).
    var waitsForSignIn: Bool { usage == nil && needsLogin && !planEnded }

    /// The account's Claude plan ended (the record's state "noPlan"): every surface says so in place of numbers, "reading" and
    /// the busy words (NoPlanWords), with the day it was first seen.
    var planEnded: Bool { record?.noPlan == true }
    var planEndedSince: Date? { record?.planEndedSince }

    /// The one line of state; `short` where room is short (the menu bar row, the Dock panel: the split's two short lines).
    @preconcurrency @MainActor func lineWords(short: Bool) -> String? {
        switch display.line {
        case .none: return nil
        case .unconfirmed: return Store.unconfirmedWords
        // (signed out or expired: a split by hand's "signed in to M" names the last reading's account, no sign-in now; the
        // age line and the key say it instead. A switch waiting for the app keeps its words: they stay true)
        case .split:
            if display.sign == .signedOut || display.sign == .expired, splitWords?.switched != true { return nil }
            return (short ? splitWords?.shortLine : splitWords?.line) ?? record?.resolved.flatMap { AccountView.lineText($0) }
        case .given(let s):
            // "Usage: Claude Code on <address>": `display` holds the sentence as it was when the value was made, so it is built
            // again now from the record's fact (Show emails may have changed since); any other given line has no address
            if let r = record?.resolved, r.line == nil, r.codeUsageLine == true, let now = AccountView.lineText(r) { return now }
            return s
        }
    }

    /// Under the line when there are no numbers, in place of "No numbers yet": in the split, what gives the numbers.
    var numbersHint: String? { splitWords?.numbersHint }

    /// The Dock panel's age line when the sign-in is why there are no numbers ("Sign-in expired", "Signed out"), else nil.
    var noNumbersWords: String? {
        if display.none == .expired { return "Sign-in expired" }
        if display.none == .signedOut { return "Signed out" }
        if planEnded { return NoPlanWords.widget }            // ("Plan ended": the age line's words, never "Reading usage…")
        // with no read time to show: in the split the numbers read are never this account's, and a reading for another
        // account than the folder's isn't either (its line says the way back), so never "Reading usage…" for good
        if display.readAt == nil, display.none == .split || display.none == .otherReading { return "Not read for this account" }
        return nil
    }

    /// The plan every surface shows beside the account in use (the card's badge and its ticked row, the Switch page's
    /// in-use box, the Dock panel and the Dock menu's title): the record's.
    var plan: String? { record?.plan }

    /// The address a Sign in fills in: in the split only the app's own (nil: none filled in, never Claude Code's); else the
    /// folder's. Every Sign in takes it here (the menus, the card, Settings ▸ Accounts' in-use box).
    var loginAddress: String? {
        if display.split != nil { return splitWords?.loginEmail }
        return record?.expectedEmail
    }
}
