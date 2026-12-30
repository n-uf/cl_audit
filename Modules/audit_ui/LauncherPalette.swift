// audit_ui · the launcher palette, over the Dock: the capacity block, a search field, a row per profile with its badge or icon and mini bars, and the
// dashboard's week. What it lists, chooses and opens is the app's (Sources/Launcher.swift, ManagerUI.swift).
import AddressPrivacy
import AppKit
import CLUI
import SwiftUI

public struct PaletteValue {
    /// A limit's level, and the share of its window gone when the bar carries the time-gone mark.
    public struct Level: Equatable {
        public let p: Double?, elapsed: Double?
        public init(_ p: Double?, elapsed: Double?) { self.p = p; self.elapsed = elapsed }
    }
    public struct Full: Equatable {
        public let words: String, help: String
        public init(words: String, help: String) { self.words = words; self.help = help }
    }
    public struct Row: Identifiable {
        public let id: String
        public var name = "", icon: NSImage, light: NSColor?
        /// The profile's badge at the row's left; nil, or the Dock tile style: the Dock icon's picture (`icon`).
        public var identityBadge: IdentityBadgeSpec? = nil
        /// Its Claude window runs; the account, or why there is none, and that it asks for a sign-in.
        public var open = false, subtitle = "", needsSignIn = false
        /// While a limit is full, how long until it's back.
        public var full: Full?
        /// The 5-hour limit (nil: the plan has none) and the week (nil: no plan).
        public var five: Level?, week: Level?
        /// What a click on the row does; nil: it opens the profile's Claude.
        public var help: String?
        public init(id: String, icon: NSImage) { self.id = id; self.icon = icon }
    }
    /// The search field's hint and the keys' line at the foot, as the chosen row takes them.
    public static let claudePrompt = "Open Claude for…", claudeKeys = "click or ↩ desktop · ⌘↩ terminal"
    public var prompt = PaletteValue.claudePrompt, keys = PaletteValue.claudeKeys
    /// The profiles the filter lets through, the chosen one among them, and how many there are in all.
    public var rows: [Row] = [], selected = 0, profiles = 0
    /// Every profile is disabled: the words that say so.
    public var allDisabled: DisabledNote.Words?
    public var query = ""
    /// The capacity block is there: switched on, something to say, and a profile to say it of.
    public var showsBlock = false
    public var face: Face = .std
    public init() {}
}

public struct PaletteActions {
    public var open: (_ id: String) -> Void = { _ in }
    public var select: (_ index: Int) -> Void = { _ in }
    public var setQuery: (String) -> Void = { _ in }
    /// The filter changed: the row to start on is chosen again.
    public var filtered: () -> Void = {}
    public var settings: () -> Void = {}
    /// Where a disabled profile is turned on.
    public var enable: () -> Void = {}
    /// A click on the clear rest under the box.
    public var dismiss: () -> Void = {}
    public init() {}
}

/// A small "open" marker for an account whose Claude desktop window is running.
struct OpenBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(Color.green).frame(width: 5, height: 5)
            Text("open").font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(Color.green)
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(Color.green.opacity(0.14), in: Capsule())
        .help("Its Claude desktop window is running")
    }
}

/// A row's left: the profile's badge in a slot of one width, so the rows' words start level; or the Dock icon's picture.
private struct PaletteRowIdentity: View {
    let row: PaletteValue.Row
    let palette: Face
    @Environment(\.accessibilityReduceMotion) private var still

    private var badge: IdentityBadgeSpec? { row.identityBadge.flatMap { $0.style == .usageTile ? nil : $0 } }

    var body: some View {
        ZStack {
            if let badge {
                IdentityBadgeView(badge).frame(width: 32).face(palette).transition(.opacity)
            } else {
                Image(nsImage: row.icon).resizable().frame(width: 42, height: 42).transition(.opacity)
            }
        }
        .animation(FaceTheme.of(palette).animation(.standard, reduceMotion: still), value: badge == nil)
    }
}

struct MiniLimit: View {
    let tag: String
    let p: Double?
    /// The share of the window gone when the bar carries the time-gone mark (Limit.markElapsed); nil: none.
    var elapsed: Double? = nil

    init(tag: String, p: Double?, elapsed: Double? = nil) { self.tag = tag; self.p = p; self.elapsed = elapsed }

    var body: some View {
        HStack(spacing: 6) {
            Text(tag).font(.caption2.weight(.bold)).foregroundStyle(.secondary).frame(width: 16, alignment: .leading)
            LevelBar(p: p, height: 5).timeGoneMark(elapsed, barHeight: 5)
            Text(LimitWords.percent(p)).font(.system(size: 11.5, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(p == nil ? Color.secondary : Color(nsColor: LimitWords.ink(p, stale: false)))
                .frame(width: 36, alignment: .trailing)
        }
    }
}

/// How tall the palette may be on a short screen. The palette is as tall as its content; where the screen can't hold that, the account
/// rows take what is left after everything else (the capacity block, the search field, the Dashboard card, the footer) and scroll.
enum PaletteSize {
    /// The height of the rows' scrolling area: nil when the whole palette (`natural`, its height with every row) fits in `available`;
    /// else what `available` leaves after what isn't rows (`fixed`: the palette's height with the rows area empty), and never under `least`
    /// (a screen too short even for that has a palette that is cut by the screen's edge, not one without rows).
    static func rowsCap(natural: CGFloat, fixed: CGFloat, available: CGFloat, least: CGFloat = 96) -> CGFloat? {
        guard natural > available else { return nil }
        return max(available - fixed, least)
    }
}

/// The palette's size, measured in the one hosting view that is then the panel's content (nothing is laid out twice, nor in copies).
@preconcurrency @MainActor public enum PaletteFit {
    /// Sets `host`'s view for `available` height and returns the size it takes: as tall as its content, or, on a screen too short for every
    /// row, the rows' scrolling height (`cap`) and everything else (the capacity block, the search field, the Dashboard card, the footer).
    /// `view`: the palette with its rows' scrolling height.
    public static func apply(to host: PanelHostingView<PaletteView>, available: CGFloat, view: (CGFloat?) -> PaletteView) -> (cap: CGFloat?, size: NSSize) {
        host.rootView = view(nil)
        let natural = host.fittingSize
        guard natural.height > available else { return (nil, natural) }
        host.rootView = view(0)
        let fixed = host.fittingSize.height
        let cap = PaletteSize.rowsCap(natural: natural.height, fixed: fixed, available: available) ?? 0
        host.rootView = view(cap)
        return (cap, NSSize(width: natural.width, height: fixed + cap))
    }
}

public struct PaletteView: View {
    @ObservedObject var live: LiveValue<PaletteValue>
    let actions: PaletteActions
    /// The capacity block on top, and the dashboard's week at the foot.
    let block: () -> CapacityLauncherBlock
    let week: () -> DashboardCard
    let privacy: AddressPrivacy
    /// Set when the screen is too short for every row: the height of the rows' scrolling area (the block and the search stay above it).
    public let rowsCap: CGFloat?
    /// The row the pointer chose last: the list doesn't scroll for it.
    @State private var pointerPick: String?
    @Environment(\.accessibilityReduceMotion) private var still

    public init(live: LiveValue<PaletteValue>, actions: PaletteActions, block: @escaping () -> CapacityLauncherBlock, week: @escaping () -> DashboardCard,
                privacy: AddressPrivacy, rowsCap: CGFloat? = nil) {
        self.live = live; self.actions = actions; self.block = block; self.week = week; self.privacy = privacy; self.rowsCap = rowsCap
    }

    public var body: some View { let v = live.value; return palette(v) }

    /// The palette as a picture (`--render-launcher`).
    @MainActor public func picture() -> Data? { WindowPicture.png(self) }

    private func palette(_ v: PaletteValue) -> some View {
        VStack(spacing: 6) {
            if v.showsBlock { block().face(v.face) }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(v.prompt, text: Binding(get: { v.query }, set: { actions.setQuery($0) })).textFieldStyle(.plain)
                    .onChange(of: v.query) { _ in actions.filtered() }
                if v.profiles > 1 { KbdBadge(text: "⌘1–\(min(v.profiles, 9))") }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

            rowsArea(v)

            week().padding(.top, 2)

            HStack(spacing: 10) {
                Text(v.keys).font(.caption2).foregroundStyle(.secondary).lineLimit(1).cutLineWatch(v.keys, font: .caption2)
                    .contentTransition(.opacity).animation(FaceTheme.of(v.face).animation(.standard, reduceMotion: still), value: v.keys)
                Spacer()
                Button(action: actions.settings) { Image(systemName: "gearshape") }.buttonStyle(.plain)
                    .foregroundStyle(.secondary).help("Settings…")
            }
            .padding(.horizontal, 6).padding(.top, 2)
        }
        .padding(10)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.12)))
        // (a click on the box that no control takes is nothing: it doesn't fall through to what is behind it)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture {}
        // The box is as tall as what it holds, at the top of the panel: typing a filter takes rows out of the list, the capacity block and the
        // search field stay where they are, and the panel keeps the size it was opened with (the box doesn't fill it; the rest is clear).
        .frame(maxHeight: .infinity, alignment: .top)
        // A click on that clear rest is a click outside the palette: it closes it, as a click anywhere else does.
        .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: actions.dismiss))
    }

    /// The row a ↑ ↓ or a filter chose, by its id (an index moves when the list changes under it).
    private func selectedID(_ v: PaletteValue) -> String? { v.rows.indices.contains(v.selected) ? v.rows[v.selected].id : nil }

    /// The accounts: as tall as they are, or, on a screen too short for them (`rowsCap`), in a list that scrolls, which follows the chosen row
    /// (↑ ↓). The block above it and the search field stay.
    @ViewBuilder private func rowsArea(_ v: PaletteValue) -> some View {
        if let cap = rowsCap {
            ScrollViewReader { proxy in
                ScrollView(.vertical) { rowsList(v) }
                    .frame(maxHeight: cap)
                    // the chosen row is in sight when the palette opens (the one with the most room may be far down), and follows ↑ ↓ and a
                    // filter; not the pointer (a row it chose is under it already: moving the list under the pointer would choose another)
                    .onAppear { if let id = selectedID(v) { DispatchQueue.main.async { proxy.scrollTo(id) } } }
                    .onChange(of: selectedID(v)) { id in
                        guard let id else { return }
                        if id == pointerPick { return }
                        pointerPick = nil
                        proxy.scrollTo(id)
                    }
            }
        } else {
            rowsList(v)
        }
    }

    private func rowsList(_ v: PaletteValue) -> some View {
        VStack(spacing: 6) {
            if v.rows.isEmpty {
                if let off = v.allDisabled {
                    DisabledNote(words: off, onMaterial: true, open: actions.enable).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 6)
                } else if v.profiles == 0 {
                    Button("Set up cl_audit", action: actions.settings).padding(.vertical, 14)
                } else {
                    Text("No account matches.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 14)
                }
            }
            ForEach(Array(v.rows.enumerated()), id: \.element.id) { i, row in
                HStack(spacing: 10) {
                    PaletteRowIdentity(row: row, palette: v.face)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ProfileLED(light: row.light)
                            Text(row.name).font(.system(size: 13, weight: .semibold)).labelEdgeWatch(row.name)
                            if row.open { OpenBadge() }
                            AccountValue(text: row.subtitle, size: 10, privacy: privacy).font(.caption2).lineLimit(1)
                                .foregroundStyle(row.needsSignIn ? Color.red : Color.secondary)
                                .labelEdgeWatch(row.subtitle)
                            Spacer(minLength: 0)
                            // while a limit is full, one value: how long until it's back
                            if let full = row.full {
                                Text(full.words).font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(nsColor: LevelInk.crimson)).lineLimit(1).fixedSize()
                                    .help(full.help)
                            }
                        }
                        // (no plan: no limits to draw, the tile and the sub-line say so)
                        if let week = row.week {
                            // no 5-hour limit: the week's stays in its column
                            if let five = row.five { MiniLimit(tag: "5h", p: five.p, elapsed: five.elapsed) } else { MiniLimit(tag: "5h", p: nil).hidden() }
                            MiniLimit(tag: "wk", p: week.p, elapsed: week.elapsed)
                        }
                    }
                    if i < 9 { KbdBadge(text: "⌘\(i + 1)") }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10)
                    .fill(i == v.selected ? Color.primary.opacity(0.09) : Color.clear))
                .contentShape(Rectangle())
                .onHover { if $0 { pointerPick = row.id; actions.select(i) } }
                .onTapGesture { actions.open(row.id) }        // one click opens that account's Claude window
                .help(row.help ?? "Open Claude \(row.name)")
            }
        }
    }
}
