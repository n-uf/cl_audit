// A profile's status record: what a reader last saw for a profile (its numbers, its sign-in state and the account answer),
// and its one codec. Every reader and writer of the record's bytes goes through `StatusCodec`: one shape (sorted keys,
// dates as seconds since 1970) that only ever gains fields (optional ones, left out when empty), so an older app reads a
// newer record during an update and a record from before a field decodes with it empty. Where records are kept, and the
// words for them, are the app's.
//
// What may be shown of a record is Headline's answer (`shown(_:)` applies it); `ProfileDisplay.of(_:)` turns a record into
// the one display value, and `StatusFace` the small picture's data from it.

import Foundation
import ProfileCore

/// What a reader last saw for a profile. No secrets.
struct StatusRecord: Codable, Equatable {
    var loginEmail: String?
    var expectedEmail: String?
    var state: String
    var fiveHour: Double?
    var weekly: Double?
    var updatedAt: Date?
    var renewNote: String?
    var fiveHourResets: Date?
    var weeklyResets: Date?
    var plan: String?
    var source: String? = nil          // where the numbers came from, in the reader's words
    var problem: String? = nil         // why it couldn't update, in the reader's words
    var renewing: Bool? = nil          // renewing the sign-in now
    var scoped: [ScopedLimit]? = nil   // a model's own weekly limit
    var credits: Credits? = nil        // usage credits
    /// When the credits were read from the endpoint (a status line carries them on with this kept): past the bars' grey
    /// threshold they are drawn grey (`creditsOld`). nil: no credits, or a record from before the field.
    var creditsAt: Date? = nil
    var noFiveHour: Bool? = nil        // the plan has no 5-hour limit: its 5-hour row is left out
    /// The folder's Claude Code offers week resets (cl_kit's WeekReset gate, judged by the agent's reader as it writes the
    /// record): what the Dock panel's Use reset key goes by, since a Dock icon never reads .claude.json. Not the week's
    /// reset time (that is `weeklyResets`). nil: not offered, or a record from before the field.
    var offersWeekResets: Bool? = nil
    /// The one answer about the profile's account, written by the reader: every view of the profile shows this.
    var resolved: ResolvedAccount? = nil
    /// The account these numbers were read for, from that very reading (the token's own profile, looked up for the token
    /// the numbers were read with); nil when the reading doesn't say (a status line file) or before it's known.
    var numbersOwner: String? = nil
    /// That account's id, when the reading's lookup gave one (nil in a record from before it): the account answer compares
    /// it with Claude Code's folder account by the id, the one owner rule.
    var numbersAccount: String? = nil
    /// That account's organisation id, when the lookup gave one: one login's personal and Team seats are told apart by it
    /// (nil: not known, never "none").
    var numbersOrganization: String? = nil
    /// The numbers' account couldn't be confirmed (the token's lookup keeps failing): shown as read, with their age, but
    /// never full, alerted, offering a switch or deciding the split.
    var ownerUnconfirmed: Bool? = nil
    /// Waiting on you (Waiting.swift): the profile's Claude Code sessions waiting for the person or finished, the longest
    /// waiting first, as the agent's reader last worked them out. nil: none, off, or a record from before the field.
    var waiting: WaitingLines? = nil
    /// When the agent reads (or tries) next, as its reader set it at this write: old numbers say "next try in 2 min"
    /// (OldNumbers). nil: not known (a record from before the field, or a read waiting on something else).
    var nextTry: Date? = nil
    /// Claude's own service status (ClaudeStatus.swift), as the agent's one poll last got it and every reader wrote it into its
    /// record at this save. nil: not known yet (no good fetch since the agent started), or a record from before the field.
    var claudeStatus: ClaudeStatus? = nil
    /// The paces and the newest jump of the limits (LimitMarks), as the agent's reader last worked them out from its percent
    /// log. nil: none, or a record from before the field.
    var limitMarks: LimitMarks? = nil
    /// The first time the account was seen with no Claude plan (state "noPlan"; its plan ended, or it never had one). nil in
    /// every other state, and in a record from before the field.
    var noPlanSince: Date? = nil
    /// When a limit was observed, for those observed at another time than `updatedAt` (another program measured some of them since):
    /// "5h", "wk", a model's own by ScopedLimit.key. nil: all of them at `updatedAt`, or a record from before the field.
    var limitTimes: [String: Date]? = nil
    /// The numbers are all another program's of this user, measured for the account the folder is signed in to: the reader has none of
    /// its own (its first read isn't in, or its own sign-in is gone). They stand whatever `state` says of the reader's sign-in.
    var numbersShared: Bool? = nil

    init(state: String) { self.state = state }

    /// The account has no plan (the reader's state "noPlan"): signed in, nothing to read. Its limits show nowhere.
    var noPlan: Bool { state == "noPlan" }

    /// The waiting rows (none when off or from before the field).
    var waitingLines: [WaitingLine] { waiting?.lines ?? [] }

    /// The reading's own account: `numbersOwner`, else the sign-in's own address (a record from before `numbersOwner`, or a
    /// status line's numbers, which name none).
    var readingOwner: String? { numbersOwner ?? loginEmail }
    /// `readingOwner`'s account id: only with `numbersOwner` (the sign-in's own address names no id here).
    var readingAccount: String? { numbersOwner == nil ? nil : numbersAccount }
    /// `readingAccount`'s organisation id: only with it.
    var readingOrganization: String? { readingAccount == nil ? nil : numbersOrganization }

    /// The account these numbers were read for: the sign-in's address, else the one its folder names.
    var readFor: String? { (loginEmail ?? expectedEmail).map { $0.lowercased() } }

    /// Read for another account than `email`'s (both known): the numbers are that other account's.
    func readForAnother(than email: String?) -> Bool {
        guard let want = email?.lowercased(), !want.isEmpty, let got = readFor, !got.isEmpty else { return false }
        return got != want
    }

    /// For `email`'s account only. Numbers read for another account (the one a profile was on before a switch, say) are
    /// dropped, so one account's limits never show under another's name; the state and any problem stay.
    func only(for email: String?) -> StatusRecord {
        guard readForAnother(than: email) else { return self }
        var s = self
        s.fiveHour = nil; s.weekly = nil; s.fiveHourResets = nil; s.weeklyResets = nil
        s.scoped = nil; s.credits = nil; s.creditsAt = nil; s.plan = nil; s.updatedAt = nil; s.limitMarks = nil
        s.limitTimes = nil; s.numbersShared = nil
        return s
    }

    /// No numbers at all (the state, the problem and the account answer stay).
    mutating func dropNumbers() {
        fiveHour = nil; weekly = nil; fiveHourResets = nil; weeklyResets = nil
        scoped = nil; credits = nil; creditsAt = nil; limitMarks = nil; limitTimes = nil; numbersShared = nil
    }

    /// The credits were read longer ago than the bars' grey threshold (StatusAges.greyAfter for the profile's read
    /// interval): drawn grey, even under fresh numbers from the status line. A record without the time: not judged here.
    func creditsOld(pollMinutes: Int, now: Date = Date()) -> Bool {
        guard credits != nil, let at = creditsAt else { return false }
        return now.timeIntervalSince(at) > StatusAges.greyAfter(pollMinutes: pollMinutes)
    }

    /// The limits observed longer ago than the bars' grey threshold, by `limitTimes`' keys: drawn grey, even under newer numbers.
    func oldLimits(pollMinutes: Int, now: Date = Date()) -> Set<String> {
        Set((limitTimes ?? [:]).filter { now.timeIntervalSince($0.value) > StatusAges.greyAfter(pollMinutes: pollMinutes) }.keys)
    }

    /// The record without the numbers, the plan or the 5-hour flag, `line` saying why: for a writer that still decides a
    /// clash (an older build's rule, one profile per account). Readers never act on a record's clash (decoded only).
    mutating func dropForClash(_ line: String?) {
        dropNumbers(); noFiveHour = nil; plan = nil
        problem = line
    }

    /// The sign-in needs the person: another account than the folder names, run out, or none.
    var needsLogin: Bool { mismatch || state == "expired" || state == "noLogin" }

    /// The sign-in is on another account than the folder names (both addresses known, any case).
    var mismatch: Bool { loginEmail.flatMap { a in expectedEmail.map { a.lowercased() != $0.lowercased() } } ?? false }

    /// Signed in: not expired and not signed out (an expired sign-in, or none, shows no numbers of the reader's at all).
    var signedIn: Bool { state != "expired" && state != "noLogin" }
    /// The numbers may show as far as the sign-in goes: the reader's own need it, another program's don't.
    var numbersStand: Bool { signedIn || numbersShared == true }

    /// The sign-in as the display takes it.
    var signIn: ProfileDisplay.SignIn {
        state == "expired" ? .expired : state == "noLogin" ? .signedOut : state == "denied" || state == "unreadable" ? .unreadable : .ok
    }

    /// An account is in use: the account answer's lamp, else (a record from before it) a sign-in the reading names.
    var inUse: Bool { resolved?.lit ?? ((loginEmail ?? expectedEmail) != nil) }

    /// What may be shown of the record now, the same rule wherever saved numbers are written, read or merged:
    /// - a limit whose reset time has passed has no percent and no reset (Freshness.current);
    /// - an expired sign-in, or none, shows no numbers at all, even ones read a moment ago; they come back with the next
    ///   good read (another program's, `numbersShared`, stay: this sign-in says nothing about them).
    /// When they were read (`updatedAt`) stays.
    func current(now: Date = Date()) -> StatusRecord {
        var s = self
        (s.fiveHour, s.fiveHourResets) = Freshness.current(s.fiveHour, resets: s.fiveHourResets, now: now)
        (s.weekly, s.weeklyResets) = Freshness.current(s.weekly, resets: s.weeklyResets, now: now)
        s.scoped = s.scoped.map { $0.map { $0.current(now: now) } }
        if !s.numbersStand || s.noPlan { s.dropNumbers() }
        if s.noPlan { s.plan = nil; s.noFiveHour = nil }                  // (the plan is gone: its name, "Max", is the old one's)
        return s
    }

    /// The numbers the record carries, as a Usage (nil without any); `source` names where they came from when the record
    /// doesn't (the caller's words).
    func usage(source: String) -> Usage? {
        guard let at = updatedAt, fiveHour != nil || weekly != nil else { return nil }
        return Usage(fiveHour: fiveHour, fiveHourResets: fiveHourResets, weekly: weekly, weeklyResets: weeklyResets,
                     fetchedAt: at, source: self.source ?? source, scoped: scoped ?? [], credits: credits,
                     noFiveHour: noFiveHour == true)
    }

    // MARK: the headline

    /// Whose the numbers are, as the record says it: the account in use is the Claude app's (only when the account answer
    /// took it from the app), the sign-in's is Claude Code's, and the answer's own comparison of the two (`differs`, made
    /// as the reader read) decides the split.
    var owner: Headline.Owner {
        let reading = readingOwner.map { AccountIdentity(account: nil, email: $0, organization: nil, source: .verified) }
        guard let r = resolved else { return Headline.Owner(reading: reading, unconfirmed: ownerUnconfirmed == true) }
        return r.owner(reading: reading, unconfirmed: ownerUnconfirmed == true)
    }

    /// The headline's answer for this record, with the profile's `ages`.
    func headline(now: Date = Date(), ages: Headline.Ages) -> Headline.Answer {
        Headline.of(owner, signedIn: numbersStand, readAt: updatedAt, now: now, ages: ages)
    }

    /// The record with only what the headline answer lets show. `split` false: Claude Code's own numbers in the split (its
    /// labelled line), every other rule the same.
    func shown(_ a: Headline.Answer, split: Bool = true, now: Date = Date()) -> StatusRecord {
        var out = self
        if !a.readTime { out.updatedAt = nil }
        if !a.plan(split: split) { out.plan = nil }
        // (past hiddenAfter, a caller that keeps dated fulls still keeps a dated full: Headline.Answer.datedFullOnly)
        guard a.numbers(split: split) || a.datedFullOnly(split: split) else { out.dropNumbers(); return out }
        if !a.numbers(split: split) { out.credits = nil }                          // only the dated full limit, nothing else
        // each limit as the answer lets it show: none past its reset, none full unless the numbers may act
        func limit(_ p: Double?, _ resets: Date?) -> (Double?, Date?) {
            a.limit(p, resets: resets, readAt: updatedAt, split: split, now: now).map { ($0.percent, $0.resets) } ?? (nil, nil)
        }
        (out.fiveHour, out.fiveHourResets) = limit(fiveHour, fiveHourResets)
        (out.weekly, out.weeklyResets) = limit(weekly, weeklyResets)
        out.scoped = scoped.map { $0.map { l in let s = limit(l.percent, l.resets); return ScopedLimit(name: l.name, percent: s.0, resets: s.1) } }
        return out
    }
}

/// What the account answer decided, as written into the profile's status record.
struct ResolvedAccount: Codable, Equatable {
    var account: String?            // the active account's id (lower case); nil: none known
    var email: String?              // its address, where one is known on this Mac
    var fromApp: Bool               // the Claude app's sign-in decided it
    var numbersFor: String?         // the account the numbers were read for (Claude Code's): its address, or "account <8>"
    var differs: Bool               // the numbers aren't the active account's
    var line: String?               // the one line of state, in the app's words, or nil
    var lit: Bool                   // an account is in use and its numbers may show
    /// An older build's: another profile's name (one profile per account). Decoded only, never used: an account may be
    /// several profiles' (shared seats), so a record's clash neither hides the split nor changes what shows.
    var clash: String?
    var at: Date
    /// Claude Code's .claude.json is too large to read: its account isn't known (said so, never "signed out").
    var recordTooLarge: Bool? = nil
    /// Claude Code's folder account's id (lower case), where known.
    var codeAccount: String? = nil
    /// Claude Code's account as its rows and lines name it: the folder's address (else the numbers', else "account <8>").
    /// `numbersFor` is only ever the reading's own account; this one is for naming.
    var codeName: String? = nil
    /// The folder has signed in to another account since the numbers were read: they are that reading's, not Claude
    /// Code's now, and nothing shows them until a read for the new account.
    var readStale: Bool? = nil
    /// The split is a switch waiting for the Claude app: the profile's newest switch went to Claude Code's account and the
    /// app is still on the account it left.
    var switchWaits: Bool? = nil
    /// An older build's: the id of the profile `clash` named. Decoded only, never used (shared seats).
    var clashID: String? = nil
    /// Claude Code's folder account's organisation id (lower case), with `codeAccount`: one seat. "": the folder's record
    /// names the seat with no organisation; nil: not known.
    var codeOrganization: String? = nil
    /// The one line is "Usage: Claude Code on <codeName>" (the numbers are another account's than the one in use). Only the
    /// fact is stored, not the sentence: the app builds it when it shows it (after `usageOnPrefix`), so the sentence follows
    /// whether addresses are hidden and the record never holds an address as text. A record from before it holds the sentence
    /// in `line`: `StatusCodec.drawable` turns it into this.
    var codeUsageLine: Bool? = nil
    /// The one line is the split's sentence (the app can't read the account in use's usage: Claude Code's sign-in is on
    /// another account, or a switch waits for the Claude app). Set only on the value a view is shown (never written), and,
    /// like `codeUsageLine`, only the fact is kept: the app builds the sentence from the accounts the record names when it
    /// draws it, so no record holds a sentence with an address in it.
    var splitLine: Bool? = nil

    /// The start of the sentence `codeUsageLine` stands for; an older record holds it whole in `line`.
    static let usageOnPrefix = "Usage: Claude Code on "

    init(account: String?, email: String?, fromApp: Bool, numbersFor: String?, differs: Bool, line: String?, lit: Bool,
                clash: String?, at: Date, recordTooLarge: Bool? = nil, codeAccount: String? = nil, codeName: String? = nil,
                readStale: Bool? = nil, switchWaits: Bool? = nil, clashID: String? = nil, codeOrganization: String? = nil) {
        self.account = account; self.email = email; self.fromApp = fromApp; self.numbersFor = numbersFor; self.differs = differs
        self.line = line; self.lit = lit; self.clash = clash; self.at = at; self.recordTooLarge = recordTooLarge
        self.codeAccount = codeAccount; self.codeName = codeName; self.readStale = readStale; self.switchWaits = switchWaits
        self.clashID = clashID; self.codeOrganization = codeOrganization
    }

    /// Whose the numbers are (Headline.Owner): the app's account in use, when the app decided it; Claude Code's account
    /// (its name, else the numbers'); the label `numbersFor` when it is an address; `reading`: the reading's own account.
    func owner(reading: AccountIdentity?, unconfirmed: Bool) -> Headline.Owner {
        func identity(_ account: String?, _ name: String?) -> AccountIdentity {
            AccountIdentity(account: account, email: name.flatMap { $0.contains("@") ? $0 : nil }, organization: nil, source: .verified)
        }
        let label = numbersFor.flatMap { $0.contains("@") ? identity(nil, $0) : nil }
        return Headline.Owner(inUse: fromApp ? identity(account, email) : nil,
                              signIn: (codeName ?? numbersFor).map { identity(codeAccount, $0) }, reading: reading, label: label,
                              // shared seats: an older record's clash is decoded only, it never hides the split
                              differs: differs, elsewhere: false, switchWaits: switchWaits == true,
                              readStale: readStale == true, unconfirmed: unconfirmed)
    }
}

/// An account whose Claude plan has ended (the record's state "noPlan"), said the same on every surface: nothing is read for
/// it, so no bars, no ring, no numbers and no "reading" anywhere; the day it was first seen (`noPlanSince`) is the one date.
enum NoPlanWords {
    /// After the label, in place of the icon (the menu bar, the Dock icon, the Launcher's tile): "SIDE ended".
    static let ended = "ended"
    /// The plan badge (the card's, the Switch page's): its top, and its bottom with the day.
    static let badgeTop = "NO PLAN"
    /// Under the account row, in place of "Usage service busy · retrying later" (the Dock icon's menu).
    static let underRow = "No plan to read"
    /// The widget's profile, with no bars.
    static let widget = "Plan ended"

    /// "11 Dec": the day, like the app's other short dates.
    static func day(_ d: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM"
        return f.string(from: d)
    }
    /// "SINCE 11 DEC": the badge's bottom (without the day, "NO PLAN" says it alone: "ENDED").
    static func badgeBottom(_ since: Date?, calendar: Calendar = .current) -> String {
        since.map { "SINCE " + day($0, calendar: calendar).uppercased() } ?? "ENDED"
    }
    /// "Plan ended · no Claude plan on this account since 11 Dec": the profile menu's line, in place of "No numbers yet".
    static func menuLine(_ since: Date?, calendar: Calendar = .current) -> String {
        "Plan ended · no Claude plan on this account" + (since.map { " since " + day($0, calendar: calendar) } ?? "")
    }
    /// The limits area's one muted line (the card, the Dock panel).
    static func limitsLine(_ since: Date?, calendar: Calendar = .current) -> String {
        "This account's plan ended" + (since.map { " on " + day($0, calendar: calendar) } ?? "") + ". Its limits come back when it has a plan again."
    }
    /// The Launcher row's sub-line.
    static func launcherLine(_ since: Date?, calendar: Calendar = .current) -> String {
        "Plan ended" + (since.map { " " + day($0, calendar: calendar) } ?? "")
    }
}

extension StatusRecord {
    /// When the account was first seen with no plan: the record's day, only in that state.
    var planEndedSince: Date? { noPlan ? noPlanSince : nil }
}

/// When a profile's numbers were read, said the same on every surface. Fresh: "Updated 14:02 · 12 min ago" (the menu's
/// header; the card's badge "Updated 14:02", the age in its help). A refresh that failed while the numbers are still
/// recent: "Last refresh failed: usage service busy · next try in 2 min", muted. Old (ProfileDisplay's stale tier,
/// StatusAges.greyAfter): "43 min old" and the amber "Numbers from 14:02 · the usage service is busy, next try in 2 min".
enum OldNumbers {
    /// A span in minutes as every age reads it: "43 min", "2 h 10 min"; from 10 hours the hours alone ("14 h"), from a day
    /// the days ("2 d"), so it stays within the card's badge.
    static func span(_ minutes: Int) -> String {
        let m = max(0, minutes)
        return m < 60 ? "\(m) min" : m < 600 ? "\(m / 60) h \(m % 60) min" : m < 1440 ? "\(m / 60) h" : "\(m / 1440) d"
    }

    /// The menu bar icon's age, at most three figures: "48m", from an hour "3h", from a day "2d" (to "99d").
    static func tiny(_ at: Date, now: Date = Date()) -> String {
        let m = max(0, Int(now.timeIntervalSince(at) / 60))
        return m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h" : "\(min(m / 1440, 99))d"
    }

    /// "43 min old": the card's badge, the menu's tag.
    static func age(_ at: Date, now: Date = Date()) -> String { span(Int(now.timeIntervalSince(at) / 60)) + " old" }

    /// "12 min ago", under a minute "just now".
    static func ago(_ at: Date, now: Date = Date()) -> String {
        let m = Int(now.timeIntervalSince(at) / 60)
        return m < 1 ? "just now" : span(m) + " ago"
    }

    /// "Updated 14:02": the card's badge (its age in the help).
    static func updated(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        "Updated " + time(at, now: now, calendar: calendar)
    }

    /// "Updated 14:02 · 12 min ago": the menu's header, the Dock panel's age.
    static func updatedAgo(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        updated(at, now: now, calendar: calendar) + " · " + ago(at, now: now)
    }

    /// "Numbers from 14:02 · the usage service is busy, next try in 2 min"; without a reason, "Numbers from 14:02".
    static func line(from at: Date, state: String, nextTry: Date?, claude: ClaudeStatus? = nil, now: Date = Date(),
                     calendar: Calendar = .current) -> String {
        "Numbers from " + time(at, now: now, calendar: calendar)
            + (reason(state: state, nextTry: nextTry, claude: claude, now: now).map { " · " + $0 } ?? "")
    }

    /// "Last refresh failed: usage service busy · next try in 2 min" while a read failed and the numbers are still recent;
    /// nil when the last read didn't fail (a sign-in state says itself where the numbers go). While Claude reports a problem
    /// with Claude Code, claude.ai or the API (`claude`) and the read failed on the service's side, that is the reason, with the
    /// incident's title, in this one line: "Last refresh failed · Claude reports a problem: Elevated errors on Claude Code · next
    /// try in 2 min".
    static func failedLine(state: String, nextTry: Date?, claude: ClaudeStatus? = nil, now: Date = Date()) -> String? {
        guard state == "rateLimited" || state.hasPrefix("failed") else { return nil }
        let tail = next(nextTry, now: now).map { " · next try in \(span($0))" } ?? ""
        if let said = claudeReason(state, claude, now: now) { return "Last refresh failed · " + said + tail }
        let short = cause(state)?.short
        return "Last refresh failed" + (short.map { ": " + $0 } ?? "") + tail
    }

    /// Why, in plain words, from the record's reading state (FetchState as written), Claude's own status and the agent's next try.
    static func reason(state: String, nextTry: Date?, claude: ClaudeStatus? = nil, now: Date = Date()) -> String? {
        let n = next(nextTry, now: now)
        // (Claude's reason has its own title in it, so the next try follows after " · ", as in the failed line)
        if let said = claudeReason(state, claude, now: now) { return said + (n.map { " · next try in \(span($0))" } ?? "") }
        guard let c = cause(state) else { return n.map { "next read in \(span($0))" } }
        return c.long + (c.retries ? n.map { ", next try in \(span($0))" } ?? "" : "")
    }

    /// Whether `claudeReason` has a reason: a read that failed on the service's side while Claude's status says so.
    static func claudeSays(state: String, claude: ClaudeStatus?, now: Date) -> Bool { claudeReason(state, claude, now: now) != nil }

    /// "Claude reports a problem: Elevated errors on Claude Code": the reason for a read that failed for the service's side (busy,
    /// an HTTP 5xx or an unexpected reply, never a lost connection, a timeout or a sign-in) while Claude's status, fetched in the
    /// last half hour, says Claude Code, claude.ai or the API has a problem. nil otherwise.
    private static func claudeReason(_ state: String, _ claude: ClaudeStatus?, now: Date) -> String? {
        guard serviceSide(state) else { return nil }
        return claude?.failureReason(now: now)
    }

    /// A read that failed on the service's side, the only kind Claude's status may explain: busy (429), an HTTP 5xx (529, overloaded,
    /// included) or a reply that wasn't usage. Never the Mac's own failures (no connection, a timeout, no host, TLS, a captive
    /// portal, the sign-in to ask with gone: their words are the system's) or a 4xx or a sign-in state.
    static func serviceSide(_ state: String) -> Bool {
        if state == "rateLimited" || state == "failed(\"unexpected reply\")" { return true }
        let head = "failed(\"HTTP ", tail = "\")"
        guard state.hasPrefix(head), state.hasSuffix(tail), state.count > head.count + tail.count else { return false }
        let code = state.dropFirst(head.count).dropLast(tail.count)
        return code.count == 3 && code.first == "5" && Int(code) != nil
    }

    /// A state's words: the amber line's sentence, the failed line's short form, and whether a next try belongs after it.
    private static func cause(_ state: String) -> (long: String, short: String?, retries: Bool)? {
        switch state {
        case "rateLimited": return ("the usage service is busy", "usage service busy", true)
        case "expired": return ("the sign-in needs renewing", "sign-in needs renewing", false)
        case "noLogin": return ("no Terminal sign-in", "no Terminal sign-in", false)
        case "denied", "unreadable": return ("the sign-in can't be read yet", "sign-in can't be read yet", false)
        case "failed(\"\(offline)\")": return ("no internet", "no internet", true)
        default: return state.hasPrefix("failed") ? ("the last read failed", nil, true) : nil
        }
    }

    /// Whole minutes to the agent's next try, rounded up (at least 1); nil when it isn't known or is past.
    private static func next(_ nextTry: Date?, now: Date) -> Int? {
        nextTry.flatMap { t in t > now ? max(1, Int((t.timeIntervalSince(now) / 60).rounded(.up))) : nil }
    }

    /// The failure a read without a connection is written as (Reader.finish): "no internet" here.
    static let offline = "offline"

    /// "14:02" today, "Mon 14:02" within the week, else "3 Dec 14:02".
    static func time(_ at: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_GB")
        f.dateFormat = calendar.isDate(at, inSameDayAs: now) ? "HH:mm" : now.timeIntervalSince(at) < 6 * 86400 ? "EEE HH:mm" : "d MMM HH:mm"
        return f.string(from: at)
    }
}

/// How old a profile's numbers may be (Core/README.md), from its read interval in minutes: the one formula for every view.
enum StatusAges {
    /// How old numbers may be and still act (a full limit is full): the read interval, 5 minutes at least, plus a minute for
    /// the read itself (6 minutes by default).
    static func freshFor(pollMinutes: Int) -> TimeInterval { TimeInterval(max(minutes(pollMinutes), 5) * 60 + 60) }
    /// Older than this, numbers are drawn grey: three missed reads, 30 minutes at least.
    static func greyAfter(pollMinutes: Int) -> TimeInterval { max(TimeInterval(minutes(pollMinutes) * 60 * 3), 30 * 60) }
    /// The read interval as the formula takes it: 1 minute to a day (a broken number never overflows).
    static func minutes(_ m: Int) -> Int { min(max(m, 1), 1440) }
    /// The headline's and the display's thresholds: never hidden by age; a last-known full limit is left out.
    /// `splitShowsNumbersOwner`: the caller names the numbers' own account in the split, so the numbers still show there
    /// (Headline.Ages.splitShowsNumbersOwner).
    static func of(pollMinutes: Int, splitShowsNumbersOwner: Bool = false) -> Headline.Ages {
        Headline.Ages(freshFor: freshFor(pollMinutes: pollMinutes), hiddenAfter: nil, datedFullStays: false,
                      greyAfter: greyAfter(pollMinutes: pollMinutes), splitShowsNumbersOwner: splitShowsNumbersOwner)
    }
}

/// Where a limit is heading at its present rate: its percent at the reset (it may pass 100), and when it reaches 100% when
/// that is before the reset (LimitHistory.pace works it out; the bars' tick and words draw it).
struct PaceMark: Codable, Equatable {
    var projected: Double
    var reaches: Date? = nil
    /// The reset it was worked out against: a tick is drawn only for that very reset (the next window has its own rate).
    var resets: Date? = nil

    /// The tick and its words are drawn only for the limit it was worked out for: the limit has a percent, the reset is the
    /// same one (within ten minutes, as Anthropic's wobbles) and still ahead, and the time it fills, if any, is too.
    func holds(percent: Double?, resets now: Date?, at date: Date = Date()) -> Bool {
        guard percent != nil, let mine = resets, let now, now > date, abs(mine.timeIntervalSince(now)) < 600 else { return false }
        return reaches.map { $0 > date } ?? true
    }

    /// Past the end of the bar: the one rule for the tick's red and the words' red.
    var over: Bool { projected >= 100 }
}

/// A project or model among a jump's likely drivers, with its share of the tokens in that time.
struct JumpShare: Codable, Equatable {
    var name: String
    var share: Double
}

/// The newest jump of the week and what likely drove it (LimitHistory.drivers): the percent is Anthropic's and the shares
/// are of this Mac's tokens in that time, so they are an estimate, never an exact split. Names only: no message text.
struct JumpMark: Codable, Equatable {
    var from: Date
    var to: Date
    var fromPercent: Double
    var toPercent: Double
    var projects: [JumpShare]
    var models: [JumpShare]
    /// How many sessions ran in that time; nil: not known.
    var sessions: Int? = nil
    var replies: Int
    var tokens: Int
    /// Usage history was off when it was worked out: there is no one to name, which isn't "no session on this Mac".
    var historyOff: Bool? = nil
    var points: Double { toPercent - fromPercent }
}

/// What the agent works out from the percent log (LimitHistory) for the card: the paces, the jump, and when. A mark
/// older than the numbers' own grey threshold is not drawn. Read tolerantly, like WaitingLines: a field that can't be read
/// is left out, and marks that can't be read at all come out as old ones (`at` long ago, dropped by StatusCodec), never
/// failing the whole record.
struct LimitMarks: Codable, Equatable {
    var at: Date
    var five: PaceMark? = nil
    var week: PaceMark? = nil
    var jump: JumpMark? = nil

    init(at: Date, five: PaceMark? = nil, week: PaceMark? = nil, jump: JumpMark? = nil) {
        self.at = at; self.five = five; self.week = week; self.jump = jump
    }

    private enum Keys: String, CodingKey { case at, five, week, jump }

    init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: Keys.self) else { self.init(at: .distantPast); return }
        self.init(at: (try? c.decode(Date.self, forKey: .at)) ?? .distantPast,
                  five: try? c.decode(PaceMark.self, forKey: .five), week: try? c.decode(PaceMark.self, forKey: .week),
                  jump: try? c.decode(JumpMark.self, forKey: .jump))
    }

    /// The pace of a card limit ("5h", "wk"); none for a model's own limit.
    func pace(for id: String) -> PaceMark? { id == "5h" ? five : id == "wk" ? week : nil }
}

/// One Claude Code session waiting on the person, as the record keeps it: the folder's last name, why, since when. Never
/// a message, a prompt or a whole path.
struct WaitingLine: Codable, Equatable, Hashable {
    var session: String
    var folder: String
    /// cl_kit's Waiting.Reason: "needsPermission", "question", "finished", "paused" or "failed". Another word (a newer
    /// agent's) is kept and drawn as "Waiting", not counted.
    var reason: String
    var since: Date
    /// The session runs in the Claude app. nil: not, or not known.
    var desktop: Bool? = nil

    /// Needs the person: a permission or a question (a turn that ended doesn't count).
    var needsYou: Bool { reason == "needsPermission" || reason == "question" }
    /// Session and reason: the row's one id.
    var key: String { "\(session).\(reason)" }
}

/// The record's waiting rows: an array, read line by line, so one line that can't be read is left out and the others
/// and the rest of the record stay.
struct WaitingLines: Codable, Equatable {
    var lines: [WaitingLine]
    /// At most this many are kept.
    static let cap = 50

    init(_ lines: [WaitingLine]) { self.lines = lines }
    init(from decoder: Decoder) throws {
        lines = ((try? decoder.singleValueContainer().decode([OneLine].self)) ?? []).compactMap(\.line)
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(lines) }

    private struct OneLine: Decodable {
        let line: WaitingLine?
        init(from decoder: Decoder) throws { line = try? WaitingLine(from: decoder) }
    }

    /// The count a badge shows: the lines that need the person.
    var needsYou: Int { lines.filter(\.needsYou).count }
}

/// The one reader and writer of a status record's bytes.
enum StatusCodec {
    /// The record in a file's bytes, or nil when they aren't one. Keys it doesn't know are skipped; keys it knows but the
    /// bytes lack are empty. Only drawable numbers are kept (`drawable`).
    static func decode(_ data: Data) -> StatusRecord? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode(StatusRecord.self, from: data)).map { drawable($0) }
    }

    /// The record with only numbers a view can draw: a percent outside 0–1,000 or a time more than 100 years from `now`
    /// is left out, as if not read. A broken or hostile record then never traps a view (a percent or a countdown made a
    /// whole number).
    static func drawable(_ s: StatusRecord, now: Date = Date()) -> StatusRecord {
        func percent(_ p: Double?) -> Double? { p.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1000 ? $0 : nil } }
        func time(_ d: Date?) -> Date? { d.flatMap { abs($0.timeIntervalSince(now)) < 100 * 365 * 86400 ? $0 : nil } }
        var s = s
        s.fiveHour = percent(s.fiveHour); s.weekly = percent(s.weekly)
        s.fiveHourResets = time(s.fiveHourResets); s.weeklyResets = time(s.weeklyResets); s.updatedAt = time(s.updatedAt)
        s.nextTry = time(s.nextTry)
        s.limitTimes = s.limitTimes?.filter { time($0.value) != nil }
        s.noPlanSince = time(s.noPlanSince)
        s.claudeStatus = s.claudeStatus.flatMap { $0.drawable(now: now) }
        s.scoped = s.scoped?.map { ScopedLimit(name: $0.name, percent: percent($0.percent), resets: time($0.resets)) }
        s.resolved = s.resolved.map(migrated)
        // the marks: only numbers a view can draw (a hostile record never traps one), names kept short
        s.limitMarks = s.limitMarks.flatMap { m in
            func pace(_ p: PaceMark?) -> PaceMark? {
                p.flatMap { $0.projected.isFinite && $0.projected >= 0 && $0.projected <= 100_000 ? PaceMark(projected: $0.projected, reaches: time($0.reaches), resets: time($0.resets)) : nil }
            }
            func shares(_ l: [JumpShare]) -> [JumpShare] {
                l.filter { $0.share.isFinite && $0.share >= 0 && $0.share <= 1 }.prefix(5).map { JumpShare(name: String($0.name.prefix(80)), share: $0.share) }
            }
            guard time(m.at) != nil else { return nil }
            var m = m
            m.five = pace(m.five); m.week = pace(m.week)
            m.jump = m.jump.flatMap { j in
                guard time(j.from) != nil, time(j.to) != nil, percent(j.fromPercent) != nil, percent(j.toPercent) != nil, j.tokens >= 0, j.replies >= 0 else { return nil }
                var j = j; j.projects = shares(j.projects); j.models = shares(j.models)
                return j
            }
            return m
        }
        s.waiting = s.waiting.flatMap { w in
            let ok = w.lines.filter { time($0.since) != nil && $0.session.count <= 200 && $0.folder.count <= 255 }.prefix(WaitingLines.cap)
            return ok.isEmpty ? nil : WaitingLines(Array(ok))
        }
        return s
    }

    /// An older record holds "Usage: Claude Code on <account>" as text, an address in it as it was written: only the fact is
    /// kept, and the app builds the sentence when it shows it, so no address reaches a display value's note (with no name to
    /// build it from, the line is dropped: the reader writes the record again with its next read). `drawable` and
    /// `ProfileDisplay.of` both apply it, so a record that never went through the codec is migrated too.
    static func migrated(_ r: ResolvedAccount) -> ResolvedAccount {
        guard r.line?.hasPrefix(ResolvedAccount.usageOnPrefix) == true else { return r }
        var m = r
        m.line = nil; m.codeUsageLine = r.codeName == nil ? nil : true
        return m
    }

    /// The bytes for a record: sorted keys, dates as seconds since 1970, empty fields left out.
    static func encode(_ s: StatusRecord) -> Data? {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.sortedKeys]
        return try? enc.encode(s)
    }
}

extension ProfileDisplay {
    /// The one display value for a profile's record (nil: no record yet), with its `ages` (StatusAges) at `now`. `source`
    /// names where numbers came from when the record doesn't (the caller's words). A record from before the account answer
    /// has no line for an unconfirmed owner. `lineText` says the account answer's one line (the note) in the app's words: by
    /// default the record's own `line`; an app that builds the sentence from `codeUsageLine` or `splitLine` passes its builder,
    /// since the record holds the fact and never the sentence.
    static func of(_ record: StatusRecord?, ages: Headline.Ages, source: String, now: Date = Date(),
                          lineText: (ResolvedAccount) -> String? = { $0.line }) -> ProfileDisplay {
        guard let raw = record?.current(now: now) else {
            return make(Headline.of(Headline.Owner(), signedIn: true, readAt: nil, now: now, ages: ages), read: nil,
                        sign: .ok, inUse: false, ages: ages, now: now)
        }
        let r = raw.resolved.map(StatusCodec.migrated)
        var d = make(raw.headline(now: now, ages: ages), read: raw.usage(source: source), sign: raw.signIn,
                     // (a record's clash is an older build's, decoded only: no clash is ever shown from it)
                     otherAccount: raw.mismatch, inUse: raw.inUse, clash: nil,
                     note: r.flatMap(lineText), splitTo: r?.email.flatMap { $0.contains("@") ? $0 : nil }, ages: ages, now: now)
        if r == nil, d.line == .unconfirmed { d.line = nil }
        return d
    }
}
