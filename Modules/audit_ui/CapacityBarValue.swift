// audit_ui · Capacity in the menu bar (docs/design/capacity-widget-sketch.html, "The menu bar"): the plain value the menu bar item, its menu and
// the line in each profile's own menu draw, and the words they say. A value is worked out by the app from one moment's model
// (Sources/CapacityBar.swift); the time that passes after it is made is handled here, by `now`, with no new reading: a countdown, a reset
// that has passed, a reading that turned old. Nothing in a value reads a file, a setting or an address by itself: a name comes with the
// app's word on whether it is an address, and the item in the bar has no account name at all.
import Foundation

/// A weekly reset that brings capacity back: when, how much, and whose.
public struct CapacityBarReset: Equatable, Sendable {
    public var at: Date
    /// "Sat 09:00": the weekday and the time, in the Mac's own clock (CapacityWords.moment).
    public var moment: String
    /// "+95%": what it brings back, as the item says it.
    public var amount: String
    /// "95%": the same, as a sentence says it ("Work brings back 95%").
    public var back: String
    public var name: String
    public var nameHides: Bool

    public init(at: Date, moment: String, amount: String, back: String, name: String, nameHides: Bool) {
        self.at = at; self.moment = moment; self.amount = amount; self.back = back; self.name = name; self.nameHides = nameHides
    }
}

/// What the capacity item shows at one moment's model.
public struct CapacityBarValue: Equatable, Sendable {
    /// `quiet`: something is left, and not little. `lit`: less than the level in Settings is left. `allFull`: every account counted is
    /// full (nothing to bring back). `nothing`: no account can be counted (no plan, no reading, signed out): no number.
    public enum State: Equatable, Sendable { case quiet, lit, allFull, nothing }

    public var state: State
    /// "188%"; "–" when there is nothing to add up.
    public var total: String
    public var counted: Int
    public var full: Int
    /// How many accounts there are, counted or not.
    public var accounts: Int
    /// The gauge: what is left of everything there'd be with every counted account full (0…1), and a tick at one full week of the compared
    /// plan (nil when that is the gauge's whole length or more).
    public var fill: Double
    public var tick: Double?
    /// The oldest reading counted, when any is old (nil otherwise).
    public var oldestRead: Date?
    /// "an Ultra week".
    public var unit: String
    /// The level it lights up below, in percent (the item's settings).
    public var level: Int
    /// The next reset that brings something back, and the one after it; nil: none (a full account's reset brings nothing).
    public var next: CapacityBarReset?
    public var after: CapacityBarReset?
    /// The compact timeline (for the item's menu only; nil for the bar).
    public var chart: CapacityChart?
    /// Why there is nothing to add up, in the card's short words.
    public var message: String
    /// With nothing to add up: there is nothing the item could usefully say either (no account has a plan, every plan has ended), so it
    /// is not up in the bar at all. Other reasons (no reading yet, signed out) keep the dash: something to wait for or to do.
    public var silent: Bool

    public init(state: State, total: String, counted: Int, full: Int, accounts: Int, fill: Double, tick: Double?, oldestRead: Date? = nil, unit: String,
                level: Int, next: CapacityBarReset? = nil, after: CapacityBarReset? = nil, chart: CapacityChart? = nil, message: String = "",
                silent: Bool = false) {
        self.state = state; self.total = total; self.counted = counted; self.full = full; self.accounts = accounts; self.fill = fill; self.tick = tick
        self.oldestRead = oldestRead; self.unit = unit; self.level = level; self.next = next; self.after = after; self.chart = chart; self.message = message
        self.silent = silent
    }

    /// What the item says before the first model is made (the agent has just started): the empty gauge and a dash, with the reason. It is
    /// drawn at once, so the status item is made up and placed by macOS in its round like every profile's.
    public static let reading = CapacityBarValue(state: .nothing, total: "–", counted: 0, full: 0, accounts: 0, fill: 0, tick: nil, unit: "",
                                                 level: 30, message: "Reading usage")

    /// Some counted number is old (a reading older than the model's limit).
    public var old: Bool { oldestRead != nil }
    /// Accounts the total leaves out.
    public var missing: Int { max(0, accounts - counted) }

    // MARK: time passing

    /// The resets still to come at `now`, in order: a reset that has passed (no new reading yet) is not counted down to.
    public func upcoming(now: Date) -> [CapacityBarReset] { [next, after].compactMap { $0 }.filter { $0.at > now } }

    /// What the item draws at `now`: equal for two moments means nothing needs drawing again.
    public struct Drawn: Equatable {
        public var state: State
        public var total: String
        /// "Sat 09:00", or "in 1 d 6 h" while it is lit; nil: no reset to say.
        public var tail: String?
        public var amount: String?
        public var fill: Double
        public var tick: Double?
        public var old: Bool
    }

    public func drawn(now: Date) -> Drawn {
        let r = state == .quiet || state == .lit ? upcoming(now: now).first : nil
        let tail = r.map { state == .lit ? "in " + CapacityBarWords.countdown($0.at, now: now) : $0.moment }
        return Drawn(state: state, total: total, tail: tail, amount: r?.amount, fill: fill, tick: tick, old: old)
    }

    // MARK: words

    /// "3 of 5 full", "all 5 full", "full" (one account, full), "1 account": how many accounts are full.
    public var fullWords: String {
        if counted > 1 { return state == .allFull ? "all \(counted) full" : "\(full) of \(counted) full" }
        return full == 1 ? "full" : "1 account"
    }

    /// The menu's header, at the right: "188% left · 3 of 5 full", "310% · all full".
    public var headline: String {
        switch state {
        case .nothing: return message
        case .allFull: return total + " · " + fullWords
        case .quiet, .lit: return total + " left · " + fullWords
        }
    }

    /// What the item and its menu say to VoiceOver and as a tooltip: one plain sentence, never a name, whatever the Show emails setting.
    public func spoken(now: Date) -> String { sentence(now: now, naming: nil) }

    /// The same for the item's menu row, where an account may be named: `name` says how a name is said (a hidden address as its words).
    /// The bar's own sentence never names one.
    func menuSpoken(now: Date, name: @escaping (CapacityBarReset) -> String) -> String { sentence(now: now, naming: name) }

    private func sentence(now: Date, naming: ((CapacityBarReset) -> String)?) -> String {
        if state == .nothing { return "Capacity: " + (message.isEmpty ? "nothing to add up" : message) + "." }
        var s = "Capacity: \(total) of \(unit)"
        s += state == .allFull ? ", \(fullWords)" : " left, \(fullWords)"
        if state == .lit { s += ", less than \(level)% left" }
        if let at = oldestRead { s += ", oldest reading \(CapacityWords.ago(at, now: now))" }
        if missing > 0 { s += ", \(missing) not counted" }
        s += "."
        if state == .allFull {
            s += " Every account is full: no reset brings anything back."
        } else if let r = upcoming(now: now).first {
            let who = naming.map { " from " + $0(r) } ?? ""
            s += state == .lit
                ? " Next reset in \(CapacityBarWords.spokenCountdown(r.at, now: now)) brings back \(r.back)\(who)."
                : " Next reset \(r.moment) brings back \(r.back)\(who)."
        }
        return s
    }
}

public enum CapacityBarWords {
    /// "42 min", "5 h 09 min", "1 d 6 h", "9 days": how long to a moment. The figures keep their length where they can (minutes are two
    /// figures after an hour), so the item doesn't change its width as the minutes go.
    public static func countdown(_ d: Date, now: Date) -> String {
        let m = minutes(d, now: now)
        if m < 60 { return "\(m) min" }
        if m < 24 * 60 { return "\(m / 60) h " + (m % 60 < 10 ? "0" : "") + "\(m % 60) min" }
        if m < 8 * 24 * 60 { return "\(m / 1440) d \(m % 1440 / 60) h" }
        return "\(m / 1440) days"
    }

    /// The same for the ear: "1 day 6 hours", "5 hours 9 minutes", "42 minutes".
    public static func spokenCountdown(_ d: Date, now: Date) -> String {
        let m = minutes(d, now: now)
        func n(_ v: Int, _ unit: String) -> String { "\(v) \(unit)" + (v == 1 ? "" : "s") }
        if m < 60 { return n(m, "minute") }
        if m < 24 * 60 { return n(m / 60, "hour") + (m % 60 == 0 ? "" : " " + n(m % 60, "minute")) }
        if m < 8 * 24 * 60 { return n(m / 1440, "day") + (m % 1440 / 60 == 0 ? "" : " " + n(m % 1440 / 60, "hour")) }
        return n(m / 1440, "day")
    }

    /// Whole minutes to a moment, rounded up (30 seconds is 1 min; the moment itself is 0).
    static func minutes(_ d: Date, now: Date) -> Int { max(0, Int((d.timeIntervalSince(now) / 60).rounded(.up))) }
}
