// audit_ui · the small display beside a profile's tile while something of the profile's is under way (a switch, a restore), and a key that
// opens an AppKit menu under itself. What they say and do is the app's.
import AppKit
import CLUI
import SwiftUI

/// What the display beside a tile says: what it's about, small and dim, over the account or the count.
public struct TileDisplayValue: Equatable {
    public var top: String
    public var bottom: String
    public var tone: DisplayWindow.Tone
    /// Nothing runs: its words dark.
    public var unlit: Bool
    /// The first line as bright as the second (it runs now).
    public var topLit: Bool
    public init(top: String, bottom: String, tone: DisplayWindow.Tone = .normal, unlit: Bool = false, topLit: Bool = false) {
        self.top = top; self.bottom = bottom; self.tone = tone; self.unlit = unlit; self.topLit = topLit
    }
}

/// Flush on the right of a profile's tile, only while its Switch page is open, and while its switch waits for the sign-in
/// even with the page closed: "Switch from / ultra-1" (unlit), mint "Switching ● / to ultra-2" while it waits,
/// "Switched to / ultra-2" once there; amber "Signed in as / ultra-3" or "No sign-in / try again"; and the same for a restore or an
/// import. Otherwise the tile stands alone. A click opens its page.
public struct SwitchTileDisplay: View {
    @ObservedObject var live: LiveValue<TileDisplayValue?>
    let open: () -> Void

    public init(live: LiveValue<TileDisplayValue?>, open: @escaping () -> Void) { self.live = live; self.open = open }

    public var body: some View { if let v = live.value { TileDisplayGlass(value: v, action: open) } }
}

/// The display itself: recessed glass flush beside the tile, two lines (what it's about, small and dim; the account).
struct TileDisplayGlass: View {
    let value: TileDisplayValue
    let action: () -> Void
    @Environment(\.face) private var face

    var body: some View {
        let lit: Color = {
            switch value.tone {
            case .mint: return face.light ? .hex(0x0b6b60) : .hex(0xa6fff3)
            case .amber: return face.light ? .hex(0xa85f00) : .hex(0xffb24a)
            case .warn: return face.light ? .hex(0xb42318) : .hex(0xff8a7a)
            case .ok: return face.light ? .hex(0x11743a) : FaceTheme.ledOn
            case .normal: return face.displayText
            }
        }()
        let unlit = value.unlit
        let c = unlit ? face.displayText.opacity(0.30) : lit
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(value.top).font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1.4).textCase(.uppercase)
                    .foregroundStyle(value.topLit && !unlit ? c : c.opacity(unlit ? 1 : 0.45))
                Text(value.bottom).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).tracking(1.2).textCase(.uppercase)
                    .foregroundStyle(c)
                    .shadow(color: unlit || !face.displayGlow ? .clear : c.opacity(0.7), radius: 1.5)
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 14)
            .frame(minWidth: 128, minHeight: 42, alignment: .leading)
            .background(DisplayGlass(radius: 5))
            .offset(y: 1)
        }
        .buttonStyle(.plain)
    }
}

/// Where a MenuPopButton's menu opens: the control's own frame.
private final class MenuAnchor { weak var view: NSView? }

private struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor
    func makeNSView(context: Context) -> NSView { let v = NSView(); anchor.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { anchor.view = v }
}

/// A key that opens an AppKit menu under itself: `pop` opens it from the key's own frame each time it is pressed.
public struct MenuPopButton<Label: View>: View {
    let pop: (NSView) -> Void
    let label: Label
    @State private var anchor = MenuAnchor()

    public init(pop: @escaping (NSView) -> Void, @ViewBuilder label: () -> Label) { self.pop = pop; self.label = label() }

    public var body: some View {
        Button { if let v = anchor.view { pop(v) } } label: { label }
            .background(MenuAnchorView(anchor: anchor))
            // (the SwiftUI Menu this replaces was read as a pop-up button: VoiceOver still says it opens a menu)
            .accessibilityHint("Opens a menu")
    }
}
