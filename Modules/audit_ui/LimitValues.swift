// audit_ui · one limit as the panels, the cards and the menus show it, its words and its colour, and the slots a row of dashboard
// cards keeps level. Values only: the app fills them in from a profile's one value or a record.
import AppKit
import CLUI
import ProfileCore
import SwiftUI

/// How a profile's usage panel (and the dashboard's cards) draw the limits: LimitsView. Kept in the profile and the preferences by its
/// raw value.
public enum PanelDesign: String, Codable, CaseIterable, Identifiable {
    case glow, rings, numbers, segments, pace
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .glow: return "Glow bars"
        case .rings: return "Twin rings"
        case .numbers: return "Big numbers"
        case .segments: return "Segmented"
        case .pace: return "Pace bars"
        }
    }
    /// Short name for the segmented pickers.
    public var shortTitle: String {
        switch self {
        case .glow: return "Glow"
        case .rings: return "Rings"
        case .numbers: return "Numbers"
        case .segments: return "Segments"
        case .pace: return "Pace"
        }
    }
    /// The looks of the cards and the widget that draw time gone: Pace and Segments.
    public var drawsTimeGone: Bool { self == .pace || self == .segments }
}

/// How a look draws how much of a limit's window has gone: the white tick across the usage bar, or a thin neutral bar above it.
public enum TimeGoneLook: Equatable { case mark, bar }

/// How much of a limit's window has already passed, in %, from its reset time.
public func windowElapsed(_ resets: Date?, _ window: TimeInterval) -> Double? {
    guard let resets else { return nil }
    return min(max(1 - resets.timeIntervalSince(ViewClock.now()) / window, 0), 1) * 100
}

/// Where a limit is heading at its present rate: the percent it will have at the reset, and when it fills if it does before.
public struct LimitForecast: Equatable {
    public var projected: Double
    public var reaches: Date?
    /// The reset it was worked out against: a tick is drawn only for that very reset (the next window has its own rate).
    public var resets: Date?
    /// Past the end of the bar: the one rule for the tick's red and the words' red.
    public var over: Bool

    public init(projected: Double, reaches: Date?, resets: Date?, over: Bool) {
        self.projected = projected; self.reaches = reaches; self.resets = resets; self.over = over
    }

    /// The tick and its words are drawn only for the limit the pace was worked out for: the limit has a percent, the reset is the
    /// same one (within ten minutes, as Anthropic's wobbles) and still ahead, and the time it fills, if any, is too.
    public func holds(percent: Double?, resets now: Date?, at date: Date = Date()) -> Bool {
        guard percent != nil, let mine = resets, let now, now > date, abs(mine.timeIntervalSince(now)) < 600 else { return false }
        return reaches.map { $0 > date } ?? true
    }
}

/// One limit as the panels show it.
public struct Limit: Identifiable, Equatable {
    public let id: String
    public let title: String          // "5-hour session"
    public let name: String           // "5-hour"
    public let p: Double?
    public let resets: Date?
    public let window: TimeInterval   // length of the limit's window
    /// Old numbers (the panel's, ProfileDisplay's grey tier): every level colour in grey (the bar, the segments, the ring,
    /// the percentage), so no grey bar stands beside a red or amber number.
    public var stale: Bool
    /// Where the limit is heading at its present rate (from the record): the bar's tick and the words under it. nil: no rate yet, or a
    /// model's own limit.
    public var pace: LimitForecast?

    public init(id: String, title: String, name: String, p: Double?, resets: Date?, window: TimeInterval, stale: Bool = false, pace: LimitForecast? = nil) {
        self.id = id; self.title = title; self.name = name; self.p = p; self.resets = resets; self.window = window
        self.stale = stale; self.pace = pace
    }

    /// The pace as it may be drawn now (LimitForecast.holds): it outlives neither its reset nor the moment it named.
    public var livePace: LimitForecast? { pace.flatMap { $0.holds(percent: p, resets: resets) ? $0 : nil } }

    /// How much of the window has already passed, in %, from the reset time.
    public var elapsed: Double? { windowElapsed(resets, window) }
    /// The share of the window gone, when this limit's bar carries the time-gone mark (TimeGoneMarkRule: none for old numbers, a
    /// full limit, no reset time or the window's first percent); nil: no mark.
    public var markElapsed: Double? { TimeGoneMarkRule.elapsed(percent: p, elapsed: elapsed, stale: stale) }
    var color: Color { Color(nsColor: LimitWords.ink(p, stale: stale)) }
    var frac: CGFloat { CGFloat(min(max(p ?? 0, 0), 100)) / 100 }
}

/// A limit's number, colour and pace in words.
public enum LimitWords {
    /// "38%", or "–" for no number.
    public static func percent(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "–" }

    /// A limit's colour: its level (ProfileCore's Level: crimson from the 95 the person reads), in the panels' colours.
    static func ink(_ p: Double?, stale: Bool) -> NSColor { LevelInk.color(LevelTone(Level.of(p, stale: stale))) }

    /// The time in the person's own format ("14:20", or "2:20 PM"), with the weekday ("Thu 14:20") when it isn't `now`'s day.
    public static func clock(_ d: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(d, inSameDayAs: now) { return d.formatted(time) }
        time = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).hour().minute()
        return d.formatted(time)
    }

    /// The words under a limit's bar for its pace: "100% by Fri 06:20" when it fills before the reset, "100% at reset" when it
    /// gets there only at the reset, "≈61% at reset" when it won't. `over` is the mark's own rule (LimitForecast.over), the same as
    /// the tick's red.
    public static func pace(_ m: LimitForecast, now: Date = Date()) -> (words: String, over: Bool) {
        if m.over { return (m.reaches.map { "100% by \(clock($0, now: now))" } ?? "100% at reset", true) }
        return ("≈\(Int(min(m.projected, 99.4).rounded()))% at reset", false)
    }
}

/// Spans and times as the panels say them.
public enum DetailsFormat {
    /// "4 h 12 min" until the reset.
    public static func short(_ d: Date, now: Date = ViewClock.now()) -> String {
        let m = max(0, Int(d.timeIntervalSince(now) / 60))
        return m < 60 ? "\(m) min" : m < 48 * 60 ? "\(m / 60) h \(m % 60) min" : "\(m / 1440) days"
    }

    public static func ago(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) h \(m % 60) min ago"
    }

    /// "in 2 h 10 min · 21:40" (or "· Mon 09:00" when it isn't today).
    public static func until(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: Date()) ? "HH:mm" : "EEE HH:mm"
        let m = max(0, Int(d.timeIntervalSinceNow / 60))
        let left = m < 60 ? "\(m) min" : m < 48 * 60 ? "\(m / 60) h \(m % 60) min" : "\(m / 1440) days"
        return "in \(left) · \(f.string(from: d))"
    }
}

// MARK: - Levels as the look's tones

extension LevelTone {
    /// ProfileCore's level as the look draws it.
    public init(_ level: Level) {
        switch level {
        case .none: self = .grey
        case .green: self = .green
        case .amber: self = .amber
        case .red: self = .red
        case .crimson: self = .crimson
        }
    }
}

extension FaceTheme {
    /// A usage level's colour for text: the panels', a little darker on the light Silver plate.
    public func levelColor(_ p: Double?) -> Color { levelColor(LevelTone(Level.of(p))) }
}

// MARK: - The slots of a row of dashboard cards

/// A dashboard row's limit slots: every card in a visual row gets the same, so their bars and keys line up. In order: the
/// strip (ProfileControls, one height for every kind), then one slot per limit, Credits counting as one, as many as the
/// card in the row with the most; a card with fewer leaves the rest blank. Every slot is as tall as the tallest thing a
/// card in the row puts in one (a bar row, the Credits bar, a full limit's row). Only the dashboard's cards have them;
/// the Dock icon's panel, the Switch page and the widget don't.
public struct CardSlots: Equatable {
    /// The limit slots.
    public var count: Int
    /// Some card in the row has the Credits bar, or a full limit's rows (beside the WEEK FULL box): a slot holds one.
    public var credits: Bool
    public var fullRows: Bool
    /// The head and the strip under it (icon, name, account and its note line; the switches, stacked in a narrow card), as
    /// tall as the row's tallest (its own as measured, CardHeaderHeights), so slot 1 starts level.
    public var header: CGFloat
    /// The card it's for (the render's marks).
    public var card: String

    public init(count: Int, credits: Bool = false, fullRows: Bool = false, header: CGFloat = 0, card: String = "") {
        self.count = count; self.credits = credits; self.fullRows = fullRows; self.header = header; self.card = card
    }

    /// Every card, the slots of its row: the cards in rows of `cols`, in order. One card per row has its own, so no
    /// blank slots.
    /// `lead`: the capacity card holds the first place of the first row, so that row has one account card fewer (none when a row holds one).
    public static func rows(_ cards: [CardSlots], cols: Int, lead: Bool = false) -> [CardSlots] {
        let cols = max(1, cols)
        var rows: [ArraySlice<CardSlots>] = []
        var start = 0
        if lead { rows.append(cards[0..<min(cols - 1, cards.count)]); start = min(cols - 1, cards.count) }
        while start < cards.count { rows.append(cards[start..<min(start + cols, cards.count)]); start += cols }
        return rows.flatMap { row in
            row.map { c in
                CardSlots(count: row.map(\.count).max() ?? 0, credits: row.contains { $0.credits },
                          fullRows: row.contains { $0.fullRows }, header: row.map(\.header).max() ?? 0, card: c.card)
            }
        }
    }

    /// Slots, for a card style that draws its limits in rows; the rings and the big numbers put them side by side.
    public func on(_ design: PanelDesign) -> CardSlots? { design == .glow || design == .segments || design == .pace ? self : nil }
    /// The space between slots: the style's own between its bar rows (LimitsView).
    public static func spacing(_ design: PanelDesign) -> CGFloat { design == .glow ? 8 : 9 }
    /// The dashboard's cards' coordinate space, for the slots' marks.
    public static let space = "cardSlots"
    /// Offscreen renders only: the slots and keys mark where they are (CardSlotMarks), so the render can check a row.
    nonisolated(unsafe) public static var marks = false
}

/// Where each slot and each card's keys are, in the dashboard's cards (CardSlots.space): card id → tops, and
/// "keys:" + id → the keys' top. Only the render reads it, to check that a row lines up.
public struct CardSlotMarks: PreferenceKey {
    public static let defaultValue: [String: [CGFloat]] = [:]
    public static func reduce(value: inout [String: [CGFloat]], nextValue: () -> [String: [CGFloat]]) {
        value.merge(nextValue()) { $0 + $1 }
    }
}

/// Each dashboard card's head and strip as it draws them (card id → height), for its row's CardSlots.header.
public struct CardHeaderHeights: PreferenceKey {
    public static let defaultValue: [String: CGFloat] = [:]
    public static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { max($0, $1) }
    }
}

private struct CardSlotsKey: EnvironmentKey { static let defaultValue: CardSlots? = nil }
extension EnvironmentValues {
    /// The slots of a dashboard card's row (ProfileCards); nil everywhere else.
    public var cardSlots: CardSlots? {
        get { self[CardSlotsKey.self] }
        set { self[CardSlotsKey.self] = newValue }
    }
}

extension View {
    /// Marks this view's top for CardSlotMarks under `key`, in the render only (CardSlots.marks); nothing without a key.
    @ViewBuilder public func cardSlotMark(_ key: String?) -> some View {
        if let key, CardSlots.marks {
            background(GeometryReader { g in
                Color.clear.preference(key: CardSlotMarks.self, value: [key: [g.frame(in: .named(CardSlots.space)).minY]])
            })
        } else { self }
    }
}
