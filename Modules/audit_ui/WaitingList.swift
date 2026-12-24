// audit_ui · Waiting on you's list: the card's under the bars, and the menu bar's rows. Everything here draws the rows it is given (the
// profile's Claude Code sessions that wait for the person or ended a turn); what is remembered per profile, open or not and the filter,
// is the app's to keep. A row's click does nothing yet.
import AppKit
import CLUI
import SwiftUI

/// What the list's rules need of a session: whether it needs the person (a permission or a question), and whether its turn ended.
public protocol WaitingEntry {
    var needsYou: Bool { get }
    var ended: Bool { get }
}

/// One session: the folder's last name, the reason in words, since when.
public struct WaitingRow: WaitingEntry, Equatable, Identifiable {
    /// Session and reason: the row's one id.
    public let id: String
    public let folder: String
    public let words: String
    public let needsYou: Bool
    public let ended: Bool
    public let since: Date
    public init(id: String, folder: String, words: String, needsYou: Bool, ended: Bool, since: Date) {
        self.id = id; self.folder = folder; self.words = words; self.needsYou = needsYou; self.ended = ended; self.since = since
    }
    /// How long it has waited, in the app's words ("4 min"), asked each time it is drawn.
    public typealias Age = (_ since: Date, _ now: Date) -> String
}

/// The count of sessions that need you: amber with dark figures, "9+" beyond nine.
struct WaitingBadge: View {
    let count: Int
    var size: CGFloat = 10
    var body: some View {
        Text(WaitingMenu.badge(count)).font(.system(size: size, weight: .bold).monospacedDigit())
            .foregroundStyle(Color.hex(0x2a1600))
            .padding(.horizontal, 5).frame(minWidth: size + 6, minHeight: size + 5)
            .background(Capsule().fill(Color(nsColor: LevelInk.amber)))
            .fixedSize()
    }
}

/// One row: the folder's last name, the reason, how long it has waited.
struct WaitingRowView: View {
    let row: WaitingRow
    let age: String
    var size: CGFloat = 12
    @Environment(\.face) private var face
    var body: some View {
        HStack(spacing: 8) {
            Text(row.folder).font(.system(size: size, weight: .semibold)).foregroundStyle(face.soft)
                .lineLimit(1).truncationMode(.middle)
            Text(row.words).font(.system(size: size - 0.5)).foregroundStyle(row.needsYou ? face.levelAmber : face.muted)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            Text(age).font(.system(size: size - 1).monospacedDigit()).foregroundStyle(face.muted)
                .lineLimit(1).fixedSize()
        }
        .frame(height: WaitingCardList.rowHeight)
    }
}

/// A vertical scroll over the open list's rows (WaitingCardList): the mouse wheel moves it a row a notch, the trackpad a row
/// per row height of its movement, what's left over carried so a slow swipe still steps. Up (a positive delta, as a page
/// scrolls) shows the rows above. nil: the list doesn't move that way (at that end, 3 rows or fewer, a sideways scroll, no
/// movement), so the scroll goes on to the page.
enum WaitingListScroll {
    struct Step: Equatable {
        var top: Int, carry: CGFloat
        init(top: Int, carry: CGFloat) { self.top = top; self.carry = carry }
    }

    static func step(top: Int, count: Int, dx: CGFloat, dy: CGFloat, precise: Bool, carry: CGFloat,
                     window: Int = WaitingCardList.window, row: CGFloat = WaitingCardList.rowHeight) -> Step? {
        let last = max(count - window, 0)
        guard last > 0, dy != 0, abs(dy) >= abs(dx) else { return nil }
        let first = min(max(top, 0), last)
        if dy > 0 ? first == 0 : first == last { return nil }
        guard precise else { return Step(top: first + (dy > 0 ? -1 : 1), carry: 0) }
        // the trackpad: added up (a turn the other way starts afresh), a row per row height of it
        var c = (carry > 0) == (dy > 0) ? carry + dy : dy
        let rows = Int(c / row)
        c -= CGFloat(rows) * row
        let next = min(max(first - rows, 0), last)
        return Step(top: next, carry: next == first - rows ? c : 0)        // (stopped at an end: nothing carried)
    }
}

/// Catches scroll-wheel events over what it covers and nothing else (clicks go through to the rows): `take` says whether it
/// used one; one it didn't goes on up the responder chain, to the dashboard's own scroll.
struct ScrollWheelCatcher: NSViewRepresentable {
    let take: (NSEvent) -> Bool

    final class Catcher: NSView {
        var take: (NSEvent) -> Bool = { _ in false }
        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp?.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }
        override func scrollWheel(with event: NSEvent) {
            if !take(event) { super.scrollWheel(with: event) }
        }
    }

    func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.take = take; return v }
    func updateNSView(_ v: Catcher, context: Context) { v.take = take }
}

/// The card's open list's filter, its second line: every row, the ones that need you (a permission or a question, as the
/// amber count) or the turns that ended (finished, paused, stopped), each in the list's own order. Only while the profile's Notify when is Finished
/// too (with Needs you there's nothing to choose between); remembered per profile, All to begin with.
public enum WaitingFilter: String, CaseIterable {
    case all, needsYou, finished

    public var title: String {
        switch self {
        case .all: return "All"
        case .needsYou: return "Needs you"
        case .finished: return "Finished"
        }
    }
    /// Needs you is the amber count's own rule (needsYou), so the segment's count always equals it; Finished every
    /// turn that ended (finished, paused, stopped), so the two add up to All.
    public func holds(_ l: some WaitingEntry) -> Bool {
        switch self {
        case .all: return true
        case .needsYou: return l.needsYou
        case .finished: return l.ended
        }
    }
    /// Each choice's count, as its segment says it ("Needs you 3").
    public static func counts(_ lines: [some WaitingEntry]) -> [WaitingFilter: Int] {
        Dictionary(uniqueKeysWithValues: allCases.map { f in (f, lines.filter { f.holds($0) }.count) })
    }
    /// The rows the list shows: those the filter holds, in their order; all of them while it doesn't show.
    public static func rows<L: WaitingEntry>(_ lines: [L], _ filter: WaitingFilter, shown: Bool) -> [L] {
        shown ? lines.filter { filter.holds($0) } : lines
    }
    /// The first row of the 3-row window for `top` over so many rows: never past the last full window.
    public static func first(top: Int, count: Int) -> Int { min(max(top, 0), max(count - WaitingCardList.window, 0)) }
}

/// The card's list: collapsed by default to "› WAITING ON YOU" and the count (no rows, no hairline), opened by a click
/// (remembered per profile). Open, with Notify when ▸ Finished too, a filter as its second line (WaitingFilter); then a
/// window of at most 3 of the rows it shows, those that need you first; with more, the up and down keys
/// or a scroll over the rows (WaitingListScroll) move it a row at a time, "1–3 of 5" says where it is, and a fade says there's
/// more that way. The card never grows past 3 rows. Nothing at all with no rows.
public struct WaitingCardList: View {
    /// What is remembered of the profile's list.
    public struct Kept: Equatable {
        public var open: Bool
        public var filter: WaitingFilter
        public init(open: Bool, filter: WaitingFilter) { self.open = open; self.filter = filter }
    }
    let lines: [WaitingRow]
    let now: Date
    let age: WaitingRow.Age
    /// The filter shows (the profile's Notify when is Finished too).
    let filterShown: Bool
    @ObservedObject var kept: LiveValue<Kept>
    let keep: (Kept) -> Void
    /// Renders only: open (or not) whatever is remembered, and the first row shown.
    var forcedOpen: Bool? = nil
    /// Renders only: the filter picked, whatever is remembered.
    var forcedFilter: WaitingFilter? = nil
    @State private var top: Int
    @State private var carry: CGFloat = 0           // a trackpad's movement not yet a row (WaitingListScroll)
    @Environment(\.face) private var face

    nonisolated static let rowHeight: CGFloat = 20
    nonisolated public static let window = 3

    public init(lines: [WaitingRow], now: Date, age: @escaping WaitingRow.Age, filterShown: Bool, kept: LiveValue<Kept>, keep: @escaping (Kept) -> Void,
                forcedOpen: Bool? = nil, forcedFilter: WaitingFilter? = nil, top: Int = 0) {
        self.lines = lines; self.now = now; self.age = age; self.filterShown = filterShown; self.kept = kept; self.keep = keep
        self.forcedOpen = forcedOpen; self.forcedFilter = forcedFilter
        _top = State(initialValue: top)
    }

    private var open: Bool { forcedOpen ?? kept.value.open }
    private var filter: WaitingFilter { forcedFilter ?? kept.value.filter }
    /// The rows the filter shows (all of them without one): the window, the count and the keys go by these.
    private var shown: [WaitingRow] { WaitingFilter.rows(lines, filter, shown: filterShown) }
    private var first: Int { WaitingFilter.first(top: top, count: shown.count) }
    private var more: Bool { shown.count > Self.window }

    public var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                header
                if open && filterShown { filterLine }
                // the ages move on by themselves (a render draws at its own `now`)
                if open { TimelineView(.periodic(from: .now, by: 30)) { ctx in rows(at: forcedOpen == nil ? ctx.date : now) } }
            }
        }
    }

    /// All · Needs you · Finished with their counts, Notify when's own segments; a change shows its rows from the top.
    private var filterLine: some View {
        let counts = WaitingFilter.counts(lines)
        return SSegments(options: WaitingFilter.allCases,
                         selection: Binding(get: { filter }, set: { f in
                             guard f != filter else { return }        // the chosen one again: the window stays where it is
                             if forcedFilter == nil { keep(Kept(open: kept.value.open, filter: f)) }
                             top = 0; carry = 0
                         }),
                         title: { "\($0.title) \(counts[$0] ?? 0)" })
            .padding(.leading, 14)
    }

    private var header: some View {
        HStack(spacing: 6) {
            // the whole line toggles, up to the keys at its end (its empty middle too)
            Button { if forcedOpen == nil { keep(Kept(open: !kept.value.open, filter: kept.value.filter)) } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(face.print)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Printed(text: "Waiting on you")
                    let n = lines.filter(\.needsYou).count
                    if n > 0 { WaitingBadge(count: n) }
                    Spacer(minLength: 4)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the sessions" : "Show the sessions waiting on you")
            if open && more {
                Text("\(first + 1)–\(first + Self.window) of \(shown.count)").font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(face.muted).lineLimit(1).fixedSize()
                step("chevron.up", enabled: first > 0) { top = first - 1 }
                step("chevron.down", enabled: first + Self.window < shown.count) { top = first + 1 }
            }
        }
        .frame(height: 18)
    }

    private func step(_ symbol: String, enabled: Bool, _ go: @escaping () -> Void) -> some View {
        // a small key, the height of the header's line (never a full-size key)
        Button(action: go) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(face.soft)
                .frame(width: 18, height: 14)
                .background(RoundedRectangle(cornerRadius: 3.5).fill(face.soft.opacity(0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .help(symbol == "chevron.up" ? "Show the one above" : "Show the one below")
    }

    private func rows(at time: Date) -> some View {
        let all = shown
        let inWindow = Array(all.dropFirst(first).prefix(Self.window))
        let fadeTop = first > 0, fadeBottom = first + Self.window < all.count
        return VStack(spacing: 0) {
            ForEach(inWindow) { WaitingRowView(row: $0, age: age($0.since, time)) }
        }
        .frame(height: Self.rowHeight * CGFloat(min(all.count, Self.window)), alignment: .top)
        .mask(LinearGradient(stops: [.init(color: fadeTop ? .clear : .black, location: 0),
                                     .init(color: .black, location: fadeTop ? 0.28 : 0),
                                     .init(color: .black, location: fadeBottom ? 0.72 : 1),
                                     .init(color: fadeBottom ? .clear : .black, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .padding(.leading, 14)
        .clipped()
        // a scroll over the rows moves them as the keys do; at an end (or with 3 rows or fewer) it scrolls the page
        .overlay(more ? ScrollWheelCatcher(take: scrolled) : nil)
    }

    private func scrolled(_ e: NSEvent) -> Bool {
        guard let s = WaitingListScroll.step(top: first, count: shown.count, dx: e.scrollingDeltaX, dy: e.scrollingDeltaY,
                                             precise: e.hasPreciseScrollingDeltas, carry: carry) else { carry = 0; return false }
        top = s.top; carry = s.carry
        return true
    }
}

// MARK: - The menu's rows

/// The menu bar menu's header under the Week line: "WAITING ON YOU" and the count.
struct WaitingMenuHeader: View {
    let count: Int
    var body: some View {
        HStack(spacing: 6) {
            Text("Waiting on you").font(.system(size: 10, weight: .semibold)).tracking(1.4).textCase(.uppercase)
                .foregroundStyle(.secondary).lineLimit(1).fixedSize()
            if count > 0 { WaitingBadge(count: count, size: 9.5) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.top, 4).frame(width: WaitingMenu.width, alignment: .leading)
    }
}

/// One row in a menu: the card's row in the menu's own type.
struct WaitingMenuRow: View {
    let row: WaitingRow
    let age: String
    var body: some View {
        HStack(spacing: 8) {
            Text(row.folder).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Text(row.words).font(.system(size: 11.5)).foregroundStyle(row.needsYou ? Color(nsColor: LevelInk.amber) : .secondary)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            Text(age).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14).frame(width: WaitingMenu.width, height: 20, alignment: .leading)
    }
}

/// The rows in a profile's menu (the menu bar's): the header, at most 3 rows, then "N more ›" with the rest.
@preconcurrency @MainActor public enum WaitingMenu {
    static let width: CGFloat = 300

    /// A count as a badge's words: "9+" beyond nine.
    nonisolated public static func badge(_ n: Int) -> String { n > 9 ? "9+" : "\(n)" }

    public static func add(_ rows: [WaitingRow], to menu: NSMenu, now: Date, age: WaitingRow.Age) {
        guard !rows.isEmpty else { return }
        menu.addItem(.separator())
        menu.addItem(item(WaitingMenuHeader(count: rows.filter(\.needsYou).count)))
        for r in rows.prefix(WaitingCardList.window) { menu.addItem(item(WaitingMenuRow(row: r, age: age(r.since, now)))) }
        let rest = rows.dropFirst(WaitingCardList.window)
        guard !rest.isEmpty else { return }
        let more = NSMenuItem(title: "\(rest.count) more", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "\(rest.count) more")
        for r in rest { sub.addItem(item(WaitingMenuRow(row: r, age: age(r.since, now)))) }
        more.submenu = sub
        menu.addItem(more)
    }

    private static func item<V: View>(_ v: V) -> NSMenuItem {
        let host = NSHostingView(rootView: v)
        host.frame.size = host.fittingSize
        let it = NSMenuItem(); it.view = host
        return it
    }
}
