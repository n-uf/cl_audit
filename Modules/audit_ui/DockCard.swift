// audit_ui · Settings ▸ Dashboard ▸ Dock. Written so each part says what it does: one switch with its effect spelled
// out, the Dock as a picture, then the two choices as plain options, and an undo. What the Dock holds and what is done to it is the
// app's (Sources/Dock.swift).
import AppKit
import CLUI
import SwiftUI

/// What the card shows of the Dock.
public struct DockValue: Equatable {
    /// One app in the picture of the Dock.
    public struct Tile: Equatable {
        public let image: NSImage, name: String, marked: Bool
        public init(image: NSImage, name: String, marked: Bool = false) { self.image = image; self.name = name; self.marked = marked }
    }
    /// The Dock as it shows: Finder and the pinned apps, a divider, then running apps that aren't pinned.
    public struct Strip: Equatable {
        public let pinned: [Tile], running: [Tile]
        public init(pinned: [Tile], running: [Tile]) { self.pinned = pinned; self.running = running }
    }
    public struct Choice: Equatable, Identifiable {
        public let id: String, title: String, note: String
        public init(id: String, title: String, note: String) { self.id = id; self.title = title; self.note = note }
    }
    /// The Dock is kept in order.
    public var manage: Bool
    /// The Dock matches the choices; else `differs` says how.
    public var tidy: Bool
    public var differs: String
    /// The Dock now, its marked apps the ones cl_audit keeps in order (matching), or the ones that go (not matching).
    public var now: Strip
    /// How it would be, its marked apps the new ones; nil: it matches.
    public var after: Strip?
    public var claudePins: [Choice]
    public var claudePin: String
    public var icons: [Choice]
    public var icon: String
    /// When the pins were saved, before the first change ("12 Dec, 14:02"); nil: nothing to undo.
    public var saved: String?

    public init(manage: Bool, tidy: Bool, differs: String, now: Strip, after: Strip?, claudePins: [Choice], claudePin: String,
                icons: [Choice], icon: String, saved: String?) {
        self.manage = manage; self.tidy = tidy; self.differs = differs; self.now = now; self.after = after
        self.claudePins = claudePins; self.claudePin = claudePin; self.icons = icons; self.icon = icon; self.saved = saved
    }
}

public struct DockActions {
    let manage: (Bool) -> Void
    /// How far the switch's change got, for its lamp.
    let progress: (_ on: Bool, _ since: Date) -> SwitchProgress
    let arrange: () -> Void
    let pickClaudePin: (String) -> Void
    let pickIcons: (String) -> Void
    let restore: () -> Void

    public init(manage: @escaping (Bool) -> Void, progress: @escaping (_ on: Bool, _ since: Date) -> SwitchProgress, arrange: @escaping () -> Void,
                pickClaudePin: @escaping (String) -> Void, pickIcons: @escaping (String) -> Void, restore: @escaping () -> Void) {
        self.manage = manage; self.progress = progress; self.arrange = arrange; self.pickClaudePin = pickClaudePin
        self.pickIcons = pickIcons; self.restore = restore
    }
}

public struct DockCard: View {
    @ObservedObject var live: LiveValue<DockValue>
    let actions: DockActions
    @State private var tick = 0
    @Environment(\.face) private var face

    public init(live: LiveValue<DockValue>, actions: DockActions) { self.live = live; self.actions = actions }

    public var body: some View {
        let _ = tick
        let v = live.value
        return SCard(title: "Dock") {
            // a normal row (its switch at the value line, like Show emails), then, at the card's full width, the
            // Experimental display, what it does and the warning (the display beside the switch cut its words in a
            // narrow column)
            SRow(label: "Keep in order", first: true) {
                // on: pulses until the Dock really matches (the tidy restarts it); off changes nothing in the Dock
                SSwitch(isOn: Binding(get: { v.manage }, set: { on in
                    actions.manage(on)
                    if on { refreshSoon() }
                }), on: "on", off: "off", progress: actions.progress)
            }
            VStack(alignment: .leading, spacing: 5) {
                DisplayWindow(text: "Experimental", tone: .amber, height: 18, size: 9)
                Text("Pins the profile icons side by side, in profile order, with at most one Claude pin before them. Redone when you add or remove a profile.")
                    .font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9.5)).foregroundStyle(face.caution)
                    Text("Invasive: it rewrites your Dock's pin list and restarts the Dock. “Restore my Dock” puts back the pins saved before the first change.")
                        .font(.system(size: 11)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)

            if v.manage {
                divider
                // The Dock as it is (and as it would be), with its status and the one action.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        LED(color: v.tidy ? FaceTheme.ledOn : FaceTheme.led)
                        Text(v.tidy ? "Your Dock matches these choices" : "Your Dock doesn't match yet").font(.system(size: 12))
                        Spacer(minLength: 6)
                        if !v.tidy {
                            Button("Arrange Dock") { actions.arrange(); refreshSoon() }
                                .buttonStyle(PillButtonStyle(tint: nil, compact: true))
                                .help("Rearranges the pins as chosen below; the Dock restarts once")
                        }
                    }
                    if v.tidy {
                        DockStrip(label: "now", strip: v.now, color: Color(nsColor: LevelInk.green))
                        caption("Your Dock: pinned apps, then running ones after the divider. Outlined: the pins cl_audit keeps in order. Hover an icon for its name.")
                    } else {
                        caption(v.differs, color: face.caution)
                        DockStrip(label: "now", strip: v.now, color: .red)
                        if let after = v.after { DockStrip(label: "after", strip: after, color: Color(nsColor: LevelInk.green)) }
                        caption("Red: pins Arrange Dock removes or moves away. Green: where they go, and new pins. Running apps are shown in launch order; the Dock may order them differently.")
                    }
                }
                .padding(.vertical, 8)

                divider
                choices(title: "Claude pins", options: v.claudePins, selected: v.claudePin) { actions.pickClaudePin($0); refreshSoon() }
                divider
                choices(title: "Profile icons", options: v.icons, selected: v.icon) { actions.pickIcons($0); refreshSoon() }
            }

            if let saved = v.saved {
                divider
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Undo cl_audit's Dock changes").font(.system(size: 12))
                        caption("Puts back your pins as they were on \(saved)")
                    }
                    Spacer(minLength: 6)
                    Button("Restore my Dock") { actions.restore(); refreshSoon() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
                }
                .padding(.vertical, 6)
            }
        }
        .onAppear { tick += 1 }
    }

    private var divider: some View { EngravedRule() }

    private func caption(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 11)).foregroundStyle(color ?? face.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// A small group of radio choices, each with a one-line note.
    private func choices(title: String, options: [DockValue.Choice], selected: String, pick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundStyle(face.muted).padding(.bottom, 2)
            ForEach(options) { o in
                let on = o.id == selected
                Button { pick(o.id) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        LEDRadio(on: on).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(o.title).font(.system(size: 12, weight: on ? .medium : .regular))
                            Text(o.note).font(.system(size: 10.5)).foregroundStyle(face.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }

    /// The Dock rewrites its list as it restarts; look again shortly after.
    private func refreshSoon() {
        tick += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { tick += 1 }
    }
}

/// A row of pinned apps drawn with their real icons; marked ones get a coloured outline.
struct DockStrip: View {
    let label: String
    let strip: DockValue.Strip
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Printed(text: label, size: 8.5).frame(width: 34, alignment: .leading)
            // As the Dock shows it: Finder, the pinned apps, a divider, then running apps that aren't pinned.
            HStack(spacing: 3) {
                ForEach(strip.pinned.indices, id: \.self) { i in tile(strip.pinned[i]) }
                if !strip.running.isEmpty {
                    Rectangle().fill(Color.primary.opacity(0.3)).frame(width: 1, height: 16).padding(.horizontal, 3)
                    ForEach(strip.running.indices, id: \.self) { i in tile(strip.running[i]) }
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .faceWindow(radius: 6)
        }
    }

    private func tile(_ t: DockValue.Tile) -> some View {
        Image(nsImage: t.image)
            .resizable().interpolation(.high).frame(width: 18, height: 18)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(t.marked ? color : .clear, lineWidth: 1.5).padding(-1.5))
            .opacity(t.marked && color == .red ? 0.55 : 1)
            .help(t.name)
    }
}
