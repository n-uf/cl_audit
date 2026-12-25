// audit_ui · the window's top strip, sunken: on the dashboard the profile keys, the one display (how fresh the numbers are, or what's wrong)
// and the refresh key; in Settings whether everything is saved. What the display says and the keys do is the app's (Sources/Launcher.swift).
import AppKit
import CLUI
import SwiftUI

/// The display's words, the dimmer part after them, and what it says on pointing at it.
public struct StripWords: Equatable {
    public enum Tone: Equatable { case normal, amber, red }
    public let text: String, dim: String?, tone: Tone, help: String
    /// A click opens Settings ▸ General, where the reason is.
    public let opens: Bool
    public init(text: String, dim: String?, tone: Tone, help: String, opens: Bool = false) {
        self.text = text; self.dim = dim; self.tone = tone; self.help = help; self.opens = opens
    }
}

public struct TopStripValue: Equatable {
    public struct Key: Equatable {
        /// It waits, lit amber, while cl_audit starts its agent; the numbers are being read.
        public let waiting: Bool, updating: Bool, refreshing: Bool, help: String
        public init(waiting: Bool, updating: Bool, refreshing: Bool, help: String) { self.waiting = waiting; self.updating = updating; self.refreshing = refreshing; self.help = help }
    }
    /// A key for each profile: there is more than one, or no card shows and a key is what brings one back.
    public let keys: Bool
    public let words: StripWords, key: Key
    public init(keys: Bool, words: StripWords, key: Key) { self.keys = keys; self.words = words; self.key = key }
}

/// The dashboard strip's one display: how fresh the numbers are, or what's wrong. It fills the space between the
/// profile keys and the refresh key; long words end in "…" rather than pushing anything.
struct StripDisplay: View {
    let words: StripWords
    let open: () -> Void
    @Environment(\.face) private var face

    private func color(_ t: StripWords.Tone) -> Color {
        switch t {
        case .normal: return face.displayText
        case .amber: return face.light ? .hex(0xa85f00) : .hex(0xffb24a)
        case .red: return face.light ? .hex(0xb42318) : .hex(0xff6b5e)
        }
    }

    var body: some View {
        let w = words, c = color(w.tone)
        let dimColor = w.tone == .normal ? c.opacity(face.light ? 0.45 : 0.4) : c.opacity(0.55)
        let label = HStack(spacing: 8) {
            Text(w.text).foregroundStyle(c)
                .shadow(color: face.displayGlow ? c.opacity(0.75) : .clear, radius: 1.5)
                .shadow(color: face.displayGlow ? c.opacity(0.35) : .clear, radius: 4.5)
                .layoutPriority(1)
            if let d = w.dim { Text(d).foregroundStyle(dimColor) }
        }
        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
        .tracking(10.5 * 0.14)
        .textCase(.uppercase)
        .lineLimit(1).truncationMode(.tail)
        .padding(.horizontal, 12)
        // the same ideal width whatever it says, so the window's layout doesn't jump between one row and two
        .frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity, minHeight: TopStrip.height, maxHeight: TopStrip.height, alignment: .leading)
        .background(DisplayGlass(radius: 4))
        .clipped()
        .help(w.help)
        if w.opens {
            Button(action: open) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

/// The strip's one key: make the numbers current. It refreshes; with the agent down it starts it first (and tries
/// again after three failed starts); paused, it starts it now. While cl_audit starts the agent it waits, lit amber.
struct RefreshKey: View {
    let key: TopStripValue.Key
    let press: () -> Void

    var body: some View {
        let waiting = key.waiting
        Button(action: press) {
            KeyLook(latched: waiting, lamp: waiting ? .hex(0xffb24a) : FaceTheme.led, height: TopStrip.height, hPad: 0) {
                Group {
                    if key.updating { PulsingSymbol(name: "arrow.clockwise") }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                }
                .frame(width: TopStrip.height)
            }
        }
        .buttonStyle(PressableKey())
        .allowsHitTesting(!waiting && !key.refreshing)
        .keyboardShortcut("r", modifiers: .command)
        .help(key.help)
    }
}

/// Which accounts the dashboard shows: "Show" followed by a checkbox per account (several can be on).
/// Drawn as a filter, not as account buttons, so it doesn't look like it opens Claude.
/// Drag a key left or right to change the profiles' order, as the Settings tile bar's tiles: the others move aside, a lit
/// socket shows where it lands, and the drop saves the order with the cards' own save (ProfileOrder.swift). A click
/// still shows or hides the profile: the drag starts only after the pointer has moved 4 pt.
public struct AccountChips: View {
    /// A profile's key: its own light (nil: none), and whether its card shows.
    public struct Chip: Identifiable, Equatable {
        public let id: String, name: String, light: NSColor?, on: Bool
        public init(id: String, name: String, light: NSColor?, on: Bool) { self.id = id; self.name = name; self.light = light; self.on = on }
    }
    @ObservedObject var live: LiveValue<[Chip]>
    let toggle: (_ id: String) -> Void
    /// A key dropped at a place among the profiles.
    let move: (_ id: String, _ to: Int, _ ids: [String]) -> Void
    @GestureState(resetTransaction: ProfileDragGesture.reset) private var drag: ProfileDrag? = nil
    @State private var landing = ProfileDragLanding()
    /// Offscreen renders only: a key shown mid-drag (never saved).
    @MainActor static var renderDrag: ProfileDrag?

    public init(live: LiveValue<[Chip]>, toggle: @escaping (_ id: String) -> Void, move: @escaping (_ id: String, _ to: Int, _ ids: [String]) -> Void) {
        self.live = live; self.toggle = toggle; self.move = move
    }

    @Environment(\.face) private var face

    /// A key per profile; a shown profile's key is latched, its strip lit in the profile's colour.
    public var body: some View {
        let rows = live.value, ids = rows.map(\.id)
        let d = drag ?? Self.renderDrag
        let dragged = d.flatMap { d in rows.firstIndex { $0.id == d.id } }
        ProfileTilesLayout(spacing: 6, dragged: dragged, offset: d?.offset ?? .zero, landing: landing) {
            if dragged != nil { DropSocket(radius: 3).layoutValue(key: ProfileDragSocket.self, value: true).zIndex(-1) }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                key(row)
                    .profileDragItem(lifted: d?.id == row.id, live: drag != nil, scale: 1.03, shadow: 2.5,
                                     gesture: ProfileDragGesture.make(row.id, state: $drag, enabled: rows.count > 1,
                                                                      landing: landing) { id, to in move(id, to, ids) },
                                     overOwnClicks: true) { move(row.id, i + $0, ids) }
            }
        }
        .animation(.easeOut(duration: 0.16), value: d)
    }

    private func key(_ row: Chip) -> some View {
        let on = row.on
        return Button { toggle(row.id) } label: {
            // its strip lit in the profile's own colour; dark with no glow for a profile with none (on a light face the
            // deeper off colour ProfileLED's bezel uses, so it reads as off, not grey-lit)
            let own = ProfileLED.tint(row.light)
            KeyLook(latched: on, lamp: own ?? (face.light ? .hex(0x4a4744) : face.ledOff), lampLit: own != nil,
                    height: TopStrip.height, hPad: 11, squeeze: true) { Text(row.name) }
        }
        .buttonStyle(PressableKey())
        .help(on ? "Hide \(row.name) from the dashboard" : "Show \(row.name) on the dashboard")
    }
}

/// The top row's sunken strip: on the dashboard the profile keys and the Updated display with its refresh key;
/// in Settings whether everything is saved. Every control 26 pt high on one centre line.
public struct TopStrip: View {
    public static let height: CGFloat = 26
    @ObservedObject var live: LiveValue<TopStripValue>
    let chips: () -> AccountChips
    /// On the Settings page: whether everything is saved; nil: the dashboard's strip.
    let status: (() -> SettingsStatus)?
    let saved: LiveValue<Bool>
    /// Narrow window: the strip spans its own row, the display at its right end.
    let fill: Bool
    let refresh: () -> Void
    let openGeneral: () -> Void
    @Environment(\.face) private var face

    public init(live: LiveValue<TopStripValue>, chips: @escaping () -> AccountChips, status: (() -> SettingsStatus)?, saved: LiveValue<Bool>, fill: Bool,
                refresh: @escaping () -> Void, openGeneral: @escaping () -> Void) {
        self.live = live; self.chips = chips; self.status = status; self.saved = saved; self.fill = fill; self.refresh = refresh; self.openGeneral = openGeneral
    }
    private var dashboard: Bool { status == nil }

    public var body: some View {
        HStack(spacing: 6) {
            // the keys take the room first, down to what the display needs; with too little they get narrower, not past the strip
            if dashboard && live.value.keys { chips().layoutPriority(1); StripDivider() }
            if let status {
                if fill { Spacer(minLength: 6) }
                status()
            } else {
                // profile keys | one display | the refresh key
                SavedOrderDisplay(saved: saved, height: Self.height) {   // a card or key dropped
                    StripDisplay(words: live.value.words, open: openGeneral)
                }
                RefreshKey(key: live.value.key, press: refresh)
            }
        }
        .padding(4)
        .frame(maxWidth: fill || dashboard ? .infinity : nil)
        .background(SurfaceShape(surface: face.strip, radius: 6))
        .fixedSize(horizontal: !fill && !dashboard, vertical: true)
    }
}
