// Waiting on you's views (WaitingOnYou.swift has the logic, over cl_kit's Waiting): the card's list under the bars, the menu bar's rows, and Settings ▸
// the profile's card (open, like the other cards) with its approval. Everything here draws the record's lines (StatusRecord.waiting) and the
// profile's choice; none of it reads Claude Code's files. A row's click does nothing yet.

import AppKit
import ClaudeAuth
import ClaudeHooks
import CLUI
import SwiftUI

/// The count of sessions that need you: amber with dark figures, "9+" beyond nine.
struct WaitingBadge: View {
    let count: Int
    var size: CGFloat = 10
    var body: some View {
        Text(WaitingOnYou.badge(count)).font(.system(size: size, weight: .bold).monospacedDigit())
            .foregroundStyle(Color.hex(0x2a1600))
            .padding(.horizontal, 5).frame(minWidth: size + 6, minHeight: size + 5)
            .background(Capsule().fill(Color(nsColor: Painter.amber)))
            .fixedSize()
    }
}

/// One row: the folder's last name, the reason, how long it has waited.
struct WaitingRowView: View {
    let line: WaitingLine
    let now: Date
    var size: CGFloat = 12
    @Environment(\.face) private var face
    var body: some View {
        HStack(spacing: 8) {
            Text(line.folderWords).font(.system(size: size, weight: .semibold)).foregroundStyle(face.soft)
                .lineLimit(1).truncationMode(.middle)
            Text(line.words).font(.system(size: size - 0.5)).foregroundStyle(line.needsYou ? face.levelAmber : face.muted)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            Text(line.age(now: now)).font(.system(size: size - 1).monospacedDigit()).foregroundStyle(face.muted)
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
    struct Step: Equatable { var top: Int; var carry: CGFloat }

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
enum WaitingFilter: String, CaseIterable {
    case all, needsYou, finished

    var title: String {
        switch self {
        case .all: return "All"
        case .needsYou: return "Needs you"
        case .finished: return "Finished"
        }
    }
    /// Needs you is the amber count's own rule (WaitingLine.needsYou), so the segment's count always equals it; Finished every
    /// turn that ended (WaitingLine.ended: finished, paused, stopped), so the two add up to All.
    func holds(_ l: WaitingLine) -> Bool {
        switch self {
        case .all: return true
        case .needsYou: return l.needsYou
        case .finished: return l.ended
        }
    }
    /// The filter shows: with Notify when ▸ Finished too, whatever its counts (a 0 too); never with Needs you or Off.
    static func shown(_ notify: WaitingNotify?) -> Bool { notify == .finished }
    /// Each choice's count, as its segment says it ("Needs you 3").
    static func counts(_ lines: [WaitingLine]) -> [WaitingFilter: Int] {
        Dictionary(uniqueKeysWithValues: allCases.map { f in (f, lines.filter(f.holds).count) })
    }
    /// The rows the list shows: those the filter holds, in their order; all of them while it doesn't show.
    static func rows(_ lines: [WaitingLine], _ filter: WaitingFilter, shown: Bool) -> [WaitingLine] {
        shown ? lines.filter(filter.holds) : lines
    }
    /// The first row of the 3-row window for `top` over so many rows: never past the last full window.
    static func first(top: Int, count: Int) -> Int { min(max(top, 0), max(count - WaitingCardList.window, 0)) }
}

/// The card's list: collapsed by default to "› WAITING ON YOU" and the count (no rows, no hairline), opened by a click
/// (remembered per profile). Open, with Notify when ▸ Finished too, a filter as its second line (WaitingFilter); then a
/// window of at most 3 of the rows it shows, those that need you first (WaitingWatch.order); with more, the up and down keys
/// or a scroll over the rows (WaitingListScroll) move it a row at a time, "1–3 of 5" says where it is, and a fade says there's
/// more that way. The card never grows past 3 rows. Nothing at all with no rows.
struct WaitingCardList: View {
    let lines: [WaitingLine]
    let now: Date
    /// The profile's Notify when: the filter shows with Finished too only.
    var notify: WaitingNotify? = nil
    /// Renders only: open (or not) whatever is remembered, and the first row shown.
    var forcedOpen: Bool? = nil
    /// Renders only: the filter picked, whatever is remembered.
    var forcedFilter: WaitingFilter? = nil
    @AppStorage private var remembered: Bool
    @AppStorage private var filterPicked: String
    @State private var top: Int
    @State private var carry: CGFloat = 0           // a trackpad's movement not yet a row (WaitingListScroll)
    @Environment(\.face) private var face

    static let rowHeight: CGFloat = 20

    /// A removed profile's list: whether it was open, and its filter.
    static func forget(_ profile: String, in d: UserDefaults = .standard) {
        d.removeObject(forKey: "waitingOpen.\(profile)")
        d.removeObject(forKey: "waitingFilter.\(profile)")
    }
    static let window = 3

    init(lines: [WaitingLine], profile: String, now: Date, notify: WaitingNotify? = nil, forcedOpen: Bool? = nil,
         forcedFilter: WaitingFilter? = nil, top: Int = 0) {
        self.lines = lines; self.now = now; self.notify = notify; self.forcedOpen = forcedOpen; self.forcedFilter = forcedFilter
        _remembered = AppStorage(wrappedValue: false, "waitingOpen.\(profile)")
        _filterPicked = AppStorage(wrappedValue: WaitingFilter.all.rawValue, "waitingFilter.\(profile)")
        _top = State(initialValue: top)
    }

    private var open: Bool { forcedOpen ?? remembered }
    private var filterShown: Bool { WaitingFilter.shown(notify) }
    private var filter: WaitingFilter { forcedFilter ?? WaitingFilter(rawValue: filterPicked) ?? .all }
    /// The rows the filter shows (all of them without one): the window, the count and the keys go by these.
    private var shown: [WaitingLine] { WaitingFilter.rows(lines, filter, shown: filterShown) }
    private var first: Int { WaitingFilter.first(top: top, count: shown.count) }
    private var more: Bool { shown.count > Self.window }

    var body: some View {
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
                             if forcedFilter == nil { filterPicked = f.rawValue }
                             top = 0; carry = 0
                         }),
                         title: { "\($0.title) \(counts[$0] ?? 0)" })
            .padding(.leading, 14)
    }

    private var header: some View {
        HStack(spacing: 6) {
            // the whole line toggles, up to the keys at its end (its empty middle too)
            Button { if forcedOpen == nil { remembered.toggle() } } label: {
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
            ForEach(inWindow, id: \.key) { WaitingRowView(line: $0, now: time) }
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

/// The menu bar menu's header under the Week line: "WAITING ON YOU" and the count.
struct WaitingMenuHeader: View {
    let count: Int
    @Environment(\.face) private var face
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
    let line: WaitingLine
    let now: Date
    var body: some View {
        HStack(spacing: 8) {
            Text(line.folderWords).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Text(line.words).font(.system(size: 11.5)).foregroundStyle(line.needsYou ? Color(nsColor: Painter.amber) : .secondary)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            Text(line.age(now: now)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14).frame(width: WaitingMenu.width, height: 20, alignment: .leading)
    }
}

/// The rows in a profile's menu (the menu bar's): the header, at most 3 rows, then "N more ›" with the rest.
enum WaitingMenu {
    static let width: CGFloat = 300

    static func add(_ lines: [WaitingLine], to menu: NSMenu, now: Date = Date()) {
        guard !lines.isEmpty else { return }
        menu.addItem(.separator())
        menu.addItem(item(WaitingMenuHeader(count: lines.filter(\.needsYou).count)))
        for l in lines.prefix(WaitingCardList.window) { menu.addItem(item(WaitingMenuRow(line: l, now: now))) }
        let rest = lines.dropFirst(WaitingCardList.window)
        guard !rest.isEmpty else { return }
        let more = NSMenuItem(title: "\(rest.count) more", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "\(rest.count) more")
        for l in rest { sub.addItem(item(WaitingMenuRow(line: l, now: now))) }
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

// MARK: Settings ▸ the profile

/// Settings ▸ the profile ▸ WAITING ON YOU, built like the Claude window card (SCard, always open): one row per setting,
/// its switch first, and while it's on the Notify when and Sound rows. Turning it on asks first (WaitingApproval);
/// turning it off too.
struct WaitingCard: View {
    @Binding var entry: AccountEntry
    /// Renders only: the settings' state as given (never read from a folder).
    var renderState: WaitingOnYou.State? = nil
    @State private var asking: WaitingApproval.Ask?
    @State private var problem: String?
    @State private var working = false           // turning it on or off (Claude Code's version is asked first)
    @State private var read: WaitingOnYou.State?  // the settings' state, read off the main thread
    @State private var stamp = 0                 // bumped after a change: the state is read again
    @State private var version: String?          // Claude Code's version, asked before the approval shows
    @State private var offFailed = false         // turning off couldn't change the settings: "Turn off anyway" offered
    @State private var left: String?             // what "Turn off anyway" left, said once
    @State private var denied: Bool              // notifications for cl_audit are off in System Settings
    @State private var planned: WaitingDetails?   // the approval's Details: the change to the settings file, read first
    @State private var planRun = 0                // bumped by each flip: a plan read for an earlier one is dropped
    @Environment(\.face) private var face
    @Environment(\.settingsColumnWidth) private var columnWidth

    /// Notify when's three segments fit beside the label from this column width; narrower, under it (like the Folder rows).
    static let notifyFits: CGFloat = 400

    init(entry: Binding<AccountEntry>, renderState: WaitingOnYou.State? = nil, renderDenied: Bool = false) {
        _entry = entry; self.renderState = renderState
        _denied = State(initialValue: renderDenied)
    }

    private var helper: WaitingOnYou.State { renderState ?? read ?? (on ? .on : .off) }
    private var on: Bool { entry.waiting != nil }

    static let blockedWords = WaitingOnYou.Problem.blocked.words
    static let coverWords = "Sessions on this Mac that have waited 6 s or more. Cloud and SSH sessions aren't shown."

    var body: some View {
        card
        .sheet(item: $asking) { ask in
            WaitingApproval(ask: ask, profile: entry.name, details: planned, answer: { yes in answer(ask, yes) })
        }
        .task(id: "\(stamp) \(entry.configDir) \(on) \(entry.waiting?.notify.rawValue ?? "")") {
            guard renderState == nil else { return }
            let id = entry.id, f = WaitingOnYou.folder(entry)
            read = await Task.detached { WaitingOnYou.state(id, folder: f) }.value
            denied = await WaitingOnYou.notificationsDenied()
        }
    }

    /// The card as Settings ▸ CLAUDE WINDOW is built (windowCard): SCard, the switch's row first, SRowLine notes under it,
    /// the rows a setting has while it's on; the rows' own narrow rule, nothing of its own.
    private var card: some View {
        SCard(title: "Waiting on you", info: "This profile's Claude Code sessions that wait for you, listed under its usage on the card and in the menu bar menu, with a Mac notification if you want one. Turning it on adds a small helper to this profile's Claude Code settings; turning it off takes it out.") {
            SRow(label: "Waiting on you", info: Self.switchInfo, first: true) {
                HStack(spacing: 8) {
                    SSwitch(isOn: Binding(get: { on }, set: { want in flip(want) }), on: "on", off: "off")
                        .disabled(working)
                    if working { ProgressView().controlSize(.small) }
                }
            }
            if helper == .blocked {
                SRowLine(text: Self.blockedWords, color: face.levelAmber)
            } else if on, helper != .on {
                SRowLine(text: "cl_audit's helper isn't in this profile's Claude Code settings any more. Turn this off and on to add it again.",
                         color: face.levelAmber)
            }
            if let problem { SRowLine(text: problem, color: face.danger) }
            if offFailed {
                Button("Turn off anyway") { turnOffAnyway() }
                    .buttonStyle(.pill(.red, compact: true)).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
            }
            if let left { SRowLine(text: left) }
            if let choice = entry.waiting, helper != .blocked {
                // the shape of the menu bar card's Label and When full rows: the label and (i), the segments beside them,
                // or under them in a narrow column
                SRow(label: "Notify when", info: Self.notifyInfo, stacked: columnWidth < Self.notifyFits) {
                    SSegments(options: WaitingNotify.allCases, selection: Binding(get: { choice.notify }, set: { n in
                        // set from Off: macOS asks whether cl_audit may notify, if it hasn't been answered
                        if choice.notify == .off, n != .off { WaitingOnYou.askNotifications() }
                        entry.waiting?.notify = n
                    }), title: { $0.title })
                }
                if denied, choice.notify != .off { SRowLine(text: WaitingOnYou.deniedWords, color: face.levelAmber) }
                if choice.notify != .off {
                    SRow(label: "Sound", info: "Plays the alert sound with the Mac notification.") {
                        SSwitch(isOn: Binding(get: { choice.sound }, set: { s in entry.waiting?.sound = s }),
                                on: "with the alert sound", off: "silent")
                    }
                }
            }
        }
    }

    /// The switch row's (i): what it lists, where, and what isn't covered.
    static let switchInfo = "Lists this profile's Claude Code sessions that need your OK or an answer, under its usage on the card and in the menu bar menu. " + coverWords
    /// Notify when's (i), in plain words.
    static let notifyInfo = "A Mac notification when a session in this profile needs your OK or an answer. Finished too: also when one finishes its turn, pauses or stops. Off: listed only, no notification."

    private func flip(_ want: Bool) {
        problem = nil; left = nil; offFailed = false
        guard want != on else { return }
        let id = entry.id, f = WaitingOnYou.folder(entry)
        planned = nil
        planRun += 1
        let run = planRun
        guard want else {
            // the sheet shows at once; its Details (the removal, as a diff) follows when read, unless the sheet was
            // answered and another flip started meanwhile
            asking = .turnOff
            Task {
                let p = await Task.detached { WaitingOnYou.planned(id, folder: f, on: false, claudeVersion: nil) }.value
                if run == planRun, asking == .turnOff { planned = p }
            }
            return
        }
        if helper == .blocked { asking = .blocked; return }
        // Claude Code's version first (read only): an older one is told so plainly, with no Allow to press; then the change
        // it would make, for Details
        working = true
        Task {
            let v = await Task.detached { WaitingOnYou.claudeVersion(f) }.value
            guard Waiting.versionOK(v) else { working = false; problem = WaitingOnYou.Problem.claudeTooOld(found: v).words; return }
            let p = await Task.detached { WaitingOnYou.planned(id, folder: f, on: true, claudeVersion: v) }.value
            guard run == planRun else { return }
            planned = p
            working = false
            version = v
            asking = .turnOn
        }
    }

    /// Allow (or Turn off): done off the main thread, then the switch follows.
    private func answer(_ ask: WaitingApproval.Ask, _ yes: Bool) {
        asking = nil
        guard yes, ask != .blocked else { return }
        let id = entry.id, f = WaitingOnYou.folder(entry), app = WaitingOnYou.app, v = version
        working = true
        Task {
            let result: Result<Void, WaitingOnYou.Problem> = await Task.detached {
                ask == .turnOn ? WaitingOnYou.turnOn(id, folder: f, app: app, claudeVersion: v) : WaitingOnYou.turnOff(id, folder: f)
            }.value
            working = false
            switch result {
            case .success where ask == .turnOn:
                entry.waiting = WaitingChoice()
                WaitingOnYou.askNotifications()          // macOS asks now, if cl_audit hasn't been answered yet
            case .success:
                entry.waiting = nil
            case .failure(.blocked):
                asking = .blocked
            case .failure(let p) where ask == .turnOn:
                problem = p.words
            case .failure(let p):
                problem = "cl_audit's helper couldn't be taken out of this profile's Claude Code settings. \(p.words)"
                offFailed = true
            }
            stamp += 1
        }
    }

    /// The settings couldn't be changed: cl_audit stops listing the profile's sessions and says what's left.
    private func turnOffAnyway() {
        let id = entry.id
        DispatchQueue.global(qos: .userInitiated).async { WaitingOnYou.forget(id) }
        entry.waiting = nil
        offFailed = false; problem = nil
        left = WaitingOnYou.leftWords
        stamp += 1
    }
}

/// The approval: two sentences, Cancel and Allow, the exact change behind a collapsed Details (read only). Turning it off
/// says so in plain words; with Claude Code's helpers switched off, why it can't be turned on, and Close.
struct WaitingApproval: View {
    enum Ask: String, Identifiable { case turnOn, turnOff, blocked; var id: String { rawValue } }
    let ask: Ask
    let profile: String
    /// The change to the profile's Claude Code settings file (or why it can't be made); nil: not read yet.
    let details: WaitingDetails?
    let answer: (Bool) -> Void
    /// Renders only: Details open.
    var detailsOpen = false
    @State private var showDetails = false
    @Environment(\.face) private var face

    var title: String {
        switch ask {
        case .turnOn: return "Turn on Waiting on you for Claude \(profile)?"
        case .turnOff: return "Turn off Waiting on you for Claude \(profile)?"
        case .blocked: return "Claude Code has helpers switched off here"
        }
    }
    var words: String {
        switch ask {
        case .turnOn:
            return "cl_audit adds a small helper to Claude Code for this profile so it can tell when a session waits for you. Your own settings stay as they are; turning this off removes it."
        case .turnOff:
            return "cl_audit takes its helper out of Claude Code for this profile. Your own settings stay as they are."
        case .blocked:
            return "\(WaitingCard.blockedWords) cl_audit leaves that setting as it is."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            Text(words).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ask != .blocked {
                // a click anywhere on the line opens it, not only on its chevron
                FoldLine(title: "Details", open: Binding(get: { showDetails || detailsOpen }, set: { showDetails = $0 }))
                if showDetails || detailsOpen {
                    // lines kept whole, like git diff in a terminal: a long one scrolls sideways
                    ScrollView([.vertical, .horizontal]) {
                        detailsBody.padding(8)
                    }
                    .frame(maxHeight: 190)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                }
            }
            HStack {
                Spacer()
                if ask == .blocked {
                    Button("Close") { answer(false) }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { answer(false) }.keyboardShortcut(.cancelAction)
                    Button(ask == .turnOn ? "Allow" : "Turn off") { answer(true) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: Self.width)
    }

    static let width: CGFloat = 420
    /// Details' text width inside its box (the sheet less its padding and the box's): words wrap to it, and each diff
    /// line's tint runs at least this wide, further with a longer line.
    static let detailsWidth: CGFloat = width - 40 - 16

    /// Like `git diff`: the file's path, "@@" lines, added lines on a green tint and removed ones on a red tint (the face's
    /// level colours), the rest plain; or why the change can't be made; or, while it's read, a short wait.
    @ViewBuilder private var detailsBody: some View {
        let mono = Font.system(size: 10.5, design: .monospaced)
        switch details {
        case nil:
            Text("Reading this profile's Claude Code settings…").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: Self.detailsWidth, alignment: .leading)
        case .refused(let why)?:
            Text(why).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.detailsWidth, alignment: .leading)
        case .diff(let d)?:
            VStack(alignment: .leading, spacing: 0) {
                Text(d.path + (d.newFile ? " (a new file)" : "")).font(mono.weight(.semibold)).fixedSize().padding(.bottom, 4)
                if d.isEmpty {
                    Text(ask == .turnOn ? "No change: it is there already." : "Nothing to change.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ForEach(Array(d.lines.enumerated()), id: \.offset) { _, l in
                    Text(l.text).font(mono)
                        .foregroundStyle(l.kind == .hunk ? Color.secondary : Color.primary)
                        .fixedSize()                                    // never wrapped under the +/- column
                        .padding(.horizontal, 3)
                        .frame(minWidth: Self.detailsWidth, maxWidth: .infinity, alignment: .leading)
                        .background(l.kind == .added ? face.levelGreen.opacity(0.22) : l.kind == .removed ? face.levelRed.opacity(0.22) : .clear)
                }
            }
            .fixedSize(horizontal: true, vertical: false)                // as wide as the longest line, every tint that wide
            .textSelection(.enabled)
        }
    }
}

/// A fold's line: its chevron (turned a quarter when open) and title, the whole line one plain button that opens and
/// closes it, not only its chevron.
struct FoldLine: View {
    let title: String
    @Binding var open: Bool

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(title).font(.system(size: 12))
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(open ? [.isSelected] : [])
    }
}
