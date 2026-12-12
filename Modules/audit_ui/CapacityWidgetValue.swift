// audit_ui · the Capacity widget's values (docs/design/capacity-widget-sketch.html, "The widget"): what the agent works out and keeps in
// one small file, and what the widget draws from it. The file holds what is DRAWN: numbers, dates, ticks and short labels, in
// moments ("frames"). Nothing here is raw data: no address (a name that is one is already said as "hidden address" when Show emails
// is off), no account id, no organisation id, nothing from a sign-in.
//
// Time moves while the app doesn't: the agent works the model out for a series of moments after the reading (the next minutes, the
// time a reading turns old, each reset, each plan's end, the month's end), each with the model's own arithmetic as of that moment,
// and the widget shows the frame in force at each of its entries. So a week that has reset with no new reading is the card's "not
// counted" and no number made up, and an old reading says it is old. The words that only need the moment (how long ago, what comes
// next, "nothing left now") are made here from the dates, at the moment drawn.
//
// Foundation only: the file's bytes in and out (`CapacityWidgetFile`), no file read here (the app and the widget do that).
import Foundation

public enum CapacityWidgetSize: Equatable { case small, medium, large }

/// One moment of the widget: either the numbers, or the words that say there is nothing to add up.
public struct CapacityWidgetFrame: Codable, Equatable {
    public enum Kind: String, Codable, Equatable {
        /// The numbers.
        case ready
        /// Nothing to add up: `message` says why.
        case message
    }

    /// Whether what is left covers the pace.
    public enum Cover: String, Codable, Equatable {
        /// Covered to every reset in the next days.
        case toEveryReset
        /// Covered for the whole of the next seven days (no reset brings capacity back).
        case sevenDays
        /// Runs out at `shortFrom`.
        case short
        /// No pace to go by.
        case unknown
    }

    /// One counted account's week: what is left of its own, and whether its plan is the compared one (drawn wider).
    public struct Cell: Codable, Equatable {
        public var level: Double?
        public var wide: Bool
        public init(level: Double?, wide: Bool) { self.level = level; self.wide = wide }
    }

    /// An account left out of the total, and why, in the card's words.
    public struct NotCounted: Codable, Equatable {
        public var name: String
        public var reason: String
        public init(name: String, reason: String) { self.name = name; self.reason = reason }
    }

    /// What changes next: a reset that brings capacity back, or a plan's end.
    public struct Change: Codable, Equatable {
        public var at: Date
        public var name: String
        /// Percent of the compared plan's week: positive for what comes back, negative (or 0) for what leaves.
        public var amount: Double
        public var end: Bool
        public init(at: Date, name: String, amount: Double, end: Bool) { self.at = at; self.name = name; self.amount = amount; self.end = end }
    }

    /// This month's spend: any moment of the month, the plans' prices and the credits.
    public struct Spend: Codable, Equatable {
        public var month: Date
        public var plans: Double
        public var credits: Double
        /// How many plans have no price set (they are not in `plans`).
        public var unpriced: Int
        public init(month: Date, plans: Double, credits: Double, unpriced: Int = 0) {
            self.month = month; self.plans = plans; self.credits = credits; self.unpriced = unpriced
        }
        public var total: Double { plans + credits }
    }

    /// A payment to come.
    public struct Renewal: Codable, Equatable {
        public var at: Date
        public var name: String
        public var price: Double?
        /// The day is an estimate (the same day of the month as the plan's start), not a typed one.
        public var estimated: Bool
        public init(at: Date, name: String, price: Double?, estimated: Bool = false) {
            self.at = at; self.name = name; self.price = price; self.estimated = estimated
        }
    }

    /// The moment this frame is true from.
    public var at: Date
    public var kind: Kind

    // MARK: nothing to add up
    /// The words (`.message`): the card's title and detail.
    public var message: CapacityMessage?
    /// The same, short, for the small widget.
    public var short: String

    // MARK: the numbers (`.ready`)
    /// The compared plan: "Ultra".
    public var unit: String
    /// What is left now, and what there'd be when every counted account is full, in percent of the compared plan's week.
    public var total: Double
    public var ceiling: Double
    /// Counted accounts that are full (nothing used this week), the counted ones, and all the accounts.
    public var full: Int
    public var counted: Int
    public var accounts: Int
    public var cells: [Cell]
    /// When the oldest reading of the counted accounts was made, and how old a reading may be before it says it is old.
    public var readAt: Date?
    public var staleAfter: Double
    public var notCounted: [NotCounted]
    /// What you use, in percent of the compared plan's week a week, from how many of the accounts; or why it isn't known.
    public var paceWeek: Double?
    public var paceFrom: Int?
    public var paceOf: Int?
    public var paceWhy: String?
    public var cover: Cover
    public var shortFrom: Date?
    public var changes: [Change]
    public var chart: CapacityChart?
    public var spend: Spend?
    public var renewals: [Renewal]

    public init(at: Date, kind: Kind = .ready) {
        self.at = at; self.kind = kind
        message = nil; short = ""
        unit = "Ultra"; total = 0; ceiling = 0; full = 0; counted = 0; accounts = 0; cells = []; readAt = nil; staleAfter = 1800
        notCounted = []; paceWeek = nil; paceFrom = nil; paceOf = nil; paceWhy = nil; cover = .unknown; shortFrom = nil
        changes = []; chart = nil; spend = nil; renewals = []
    }

    // MARK: the words that need the moment

    /// "3 of 5 full", "1 account", "all 2 full", with "· 1 not counted" after it.
    public var fullWords: String {
        let allFull = counted > 0 && full == counted
        var s = counted == 1 ? "1 account" + (allFull ? " · full" : "") : allFull ? "all \(counted) full" : "\(full) of \(counted) full"
        if accounts > counted { s += " · \(accounts - counted) not counted" }
        return s
    }

    /// The words under the big number, one per line: "of an Ultra week left", "of 310% when all are full" (or what is true when
    /// all of them are full).
    public var totalWords: [String] {
        let allFull = counted > 0 && full == counted
        let missing = accounts - counted
        let first = "of \(CapacityWords.week(of: unit)) left"
        let second = allFull ? (missing > 0 ? "nothing used in the counted \(counted == 1 ? "account" : "accounts")" : "nothing used yet this week")
                             : "of \(CapacityWords.percent(ceiling)) when \(counted == 1 ? "it is" : "all are") full"
        return [first, second]
    }

    /// Whether the oldest reading is old at `now`.
    public func isStale(now: Date) -> Bool { readAt.map { now.timeIntervalSince($0) > staleAfter } ?? false }

    /// "read 5 h ago" once the oldest reading is old at `now` (the medium and small widgets' say-so), else nil.
    public func staleWords(now: Date) -> String? {
        guard isStale(now: now), let at = readAt else { return nil }
        return "read " + CapacityWords.ago(at, now: now)
    }

    /// "5 accounts · read 2 min ago", "3 accounts · oldest read 3 h ago", "2 accounts · no reading yet".
    public func note(now: Date) -> String {
        let n = accounts == 1 ? "1 account" : "\(accounts) accounts"
        let read = readAt.map { (isStale(now: now) ? "oldest read " : "read ") + CapacityWords.ago($0, now: now) } ?? "no reading yet"
        return n + " · " + read
    }

    /// The next changes that are still to come at `now`, at most `limit`.
    public func coming(now: Date, limit: Int = 3) -> [Change] { Array(changes.filter { $0.at > now }.prefix(limit)) }

    /// The card's needs line without the money: "You use 175% a week · covered to every reset".
    public func needs(now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> [CapacityRun] {
        var out: [CapacityRun] = []
        if let w = paceWeek {
            out += [CapacityRun("You use "), CapacityRun(CapacityWords.percent(w), .strong), CapacityRun(" a week")]
            if let a = paceFrom, let of = paceOf, a < of { out.append(CapacityRun(" (from \(a) of \(of) accounts)", .muted)) }
        } else if let why = paceWhy {
            out.append(CapacityRun(why, .muted))
        }
        switch cover {
        case .toEveryReset: out += [CapacityRun(" · "), CapacityRun("covered to every reset", .good)]
        case .sevenDays: out += [CapacityRun(" · "), CapacityRun("covered for 7 days", .good)]
        case .short:
            if let from = shortFrom {
                out += [CapacityRun(" · "), CapacityRun(from.timeIntervalSince(now) <= 60 ? "nothing left now" : "runs out " + CapacityWords.moment(from, calendar: calendar, locale: locale), .caution)]
            }
        case .unknown: break
        }
        return out
    }

    /// The short verdict of the medium and small widgets: "Covered", "Short from Sun 20:00", "Nothing left now"; nil with no pace.
    public func verdict(now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> (words: String, covered: Bool)? {
        switch cover {
        case .toEveryReset, .sevenDays: return (cover == .toEveryReset ? "Covered to every reset" : "Covered for 7 days", true)
        case .short:
            guard let from = shortFrom else { return nil }
            return (from.timeIntervalSince(now) <= 60 ? "Nothing left now" : "Short from " + CapacityWords.moment(from, calendar: calendar, locale: locale), false)
        case .unknown: return nil
        }
    }

    /// "Dec: $540 + $12 credits"; nil when nothing is spent.
    public func spendWords(calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String? {
        guard let s = spend, s.plans > 0 || s.credits > 0 || s.unpriced > 0 else { return nil }
        var parts: [String] = []
        if s.plans > 0 { parts.append(CapacityWords.money(s.plans)) }
        if s.credits > 0 { parts.append(CapacityWords.money(s.credits) + " credits") }
        var out = parts.isEmpty ? "" : CapacityWords.monthShort(s.month, calendar: calendar, locale: locale) + ": " + parts.joined(separator: " + ")
        // a plan with no price isn't in the total: said, as the launcher's block says it
        if s.unpriced > 0 { out += (out.isEmpty ? "" : " · ") + "\(s.unpriced) not priced" }
        return out
    }

    /// "Dec $552 · 1 not priced · next pay Tue 15 est.": the month's total, plans with no price, and the next payment still to come at `now`.
    public func spendShort(now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String? {
        var parts: [String] = []
        if let s = spend, s.total > 0 {
            parts.append(CapacityWords.monthShort(s.month, calendar: calendar, locale: locale) + " " + CapacityWords.money(s.total))
        }
        if let s = spend, s.unpriced > 0 { parts.append("\(s.unpriced) not priced") }
        if let next = renewals.first(where: { $0.at > now }) {
            parts.append("next pay " + CapacityWords.weekdayDate(next.at, calendar: calendar, locale: locale) + (next.estimated ? " est." : ""))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Lab 21 Dec · Work 22 Dec": the payments after the timeline's edge, still to come at `now`.
    public func thenRenews(now: Date, limit: Int = 2, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String? {
        let edge = chart?.to ?? now
        let later = renewals.filter { $0.at > now && $0.at > edge }.prefix(limit)
        guard !later.isEmpty else { return nil }
        return "Then renews: " + later.map { $0.name + " " + CapacityWords.day($0.at, now: now, calendar: calendar, locale: locale) + ($0.estimated ? " est." : "") }.joined(separator: " · ")
    }

    /// What VoiceOver says: no names.
    public func spoken(now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        if kind == .message { return "Capacity: " + (message?.title ?? short) + "." }
        var s = "Capacity: \(CapacityWords.percent(total)) \(totalWords[0]), \(fullWords.replacingOccurrences(of: " · ", with: ", "))."
        if let old = staleWords(now: now) { s += " The numbers are old: " + old + "." }
        if let v = verdict(now: now, calendar: calendar, locale: locale) { s += " " + v.words + "." }
        if let c = coming(now: now, limit: 1).first {
            s += " Next change: " + (c.end && c.amount == 0 ? "a plan ends " : CapacityWords.change(c.amount) + " ") + CapacityWords.moment(c.at, calendar: calendar, locale: locale) + "."
        }
        return s
    }
}

/// The file: a version, when it was written and the frames, oldest first.
public struct CapacityWidgetFile: Codable, Equatable {
    /// The shape this build writes and reads. A file of another version is "Open cl_audit" to the widget, never a guess.
    public static let currentVersion = 1
    /// The widget's kind: how the agent's request for a redraw and the widget name it alike.
    public static let widgetKind = "local.usage-n-uf.capacity"
    /// A file larger than this is not read (the widget reads only what it expects).
    public static let maxBytes = 512 * 1024

    public var version: Int
    public var written: Date
    public var frames: [CapacityWidgetFrame]

    public init(written: Date, frames: [CapacityWidgetFrame]) { version = Self.currentVersion; self.written = written; self.frames = frames }

    /// What reading the bytes gave.
    public enum Decoded: Equatable {
        case file(CapacityWidgetFile)
        /// A version this build doesn't know.
        case unknownVersion
        /// Not a file of ours (garbled, empty, too large).
        case unreadable
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        // whole seconds: a date is never a long fraction, so two files of the same moments are the same bytes
        e.dateEncodingStrategy = .custom { d, enc in var c = enc.singleValueContainer(); try c.encode(Int(d.timeIntervalSince1970.rounded())) }
        return e
    }
    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in Date(timeIntervalSince1970: Double(try dec.singleValueContainer().decode(Int.self))) }
        return d
    }

    public func encoded() -> Data? { try? Self.encoder().encode(self) }

    private struct Head: Decodable { var version: Int }

    public static func decode(_ data: Data) -> Decoded {
        guard data.count <= maxBytes, let head = try? decoder().decode(Head.self, from: data) else { return .unreadable }
        guard head.version == currentVersion else { return .unknownVersion }
        guard let file = try? decoder().decode(CapacityWidgetFile.self, from: data), !file.frames.isEmpty else { return .unreadable }
        return .file(file)
    }

    /// The frame in force at `now`: the last one from a moment at or before it (the first one when `now` is before all of them).
    public func frame(at now: Date) -> CapacityWidgetFrame? { frames.last { $0.at <= now } ?? frames.first }

    /// What the widget's timeline holds from `now`: an entry now, every five minutes for half an hour and every quarter of an hour to
    /// two hours after, and one at each frame's moment, each with the frame in force then.
    public func entries(from now: Date, horizon: TimeInterval = 2 * 3600) -> [(date: Date, frame: CapacityWidgetFrame)] {
        var dates: [Date] = [now]
        var t = 5.0 * 60
        while t <= horizon { dates.append(now.addingTimeInterval(t)); t += t < 30 * 60 ? 5 * 60 : 15 * 60 }
        dates += frames.map(\.at).filter { $0 > now && $0 <= now.addingTimeInterval(horizon) }
        dates.sort()
        var out: [(Date, CapacityWidgetFrame)] = []
        for d in dates {
            if let last = out.last, d.timeIntervalSince(last.0) < 1 { continue }
            if let f = frame(at: d) { out.append((d, f)) }
        }
        return out
    }
}
