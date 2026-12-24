// audit_ui · a profile card's two controls: its Claude window (open or quit) and its Dock icon (start or quit), each a switch, or the key that
// fixes a problem. What each says and does is the app's (Sources/Launcher.swift).
import CLUI
import SwiftUI

/// The chips a profile has; neither: usage only.
public struct ProfileControlsValue: Equatable {
    public enum Act: Equatable { case openWindow, quitWindow, showWindow, startIcon, quitIcon }
    public enum Control: Equatable {
        /// A change under way, already where it goes.
        case busy(Bool, help: String)
        case fix(String, help: String?, Act)
        case toggle(Bool, help: String, on: Act, off: Act)
    }
    public struct Chip: Equatable {
        public let sub: String, on: Bool, warn: Bool, control: Control
        public init(_ sub: String, on: Bool, warn: Bool = false, _ control: Control) { self.sub = sub; self.on = on; self.warn = warn; self.control = control }
    }
    public let window: Chip?, dock: Chip?
    public init(window: Chip?, dock: Chip?) { self.window = window; self.dock = dock }
}

/// A profile card's two controls: its Claude window (open or quit) and its Dock icon (start or quit), each a
/// switch. A missing Dock icon app shows Reinstall instead.
public struct ProfileControls: View {
    let v: ProfileControlsValue
    let act: (ProfileControlsValue.Act) -> Void
    @Environment(\.face) private var face

    public init(value: ProfileControlsValue, act: @escaping (ProfileControlsValue.Act) -> Void) { v = value; self.act = act }

    /// A chip's height, the same for every kind (switches, a fix key, usage only).
    static let height: CGFloat = 40

    public var body: some View {
        // side by side, sharing the card's width; one above the other when the card is narrow
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(spacing: 6) { chips }
        }
    }

    /// What the profile has (AccountEntry.runs): its Claude window and its Dock icon, each a switch; usage only, one
    /// display. The usage itself is read by the agent whatever these do.
    @ViewBuilder private var chips: some View {
        if v.window == nil, v.dock == nil { usageOnlyDisplay }
        else {
            if let w = v.window { chip("Claude window", w) }
            if let d = v.dock { chip("Dock icon", d) }
        }
    }

    /// Usage only: no switches, one display that says what the profile includes (nothing of its own is installed).
    private var usageOnlyDisplay: some View {
        // the whole line, or in a narrower card the display's first words, then those alone
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Printed(text: "Profile", size: 8.5)
                DisplayWindow(text: "Usage only", dim: "· not in the Dock · no window", tone: .ok, fill: true)
            }
            HStack(spacing: 8) {
                Printed(text: "Profile", size: 8.5)
                DisplayWindow(text: "Usage only", tone: .ok, fill: true)
            }
            DisplayWindow(text: "Usage only", tone: .ok, fill: true)
        }
        .padding(.leading, 10).padding(.trailing, 7)
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .faceWindow(radius: 6)
        .help("Its usage is read by cl_audit and shows here, in the launcher and in alerts")
    }

    private func fix(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.pill(FaceTheme.led, compact: true)).fixedSize()
    }

    /// A recess in the card: a printed title, the state glowing like a display, and the switch (or a fix key).
    private func chip(_ title: String, _ c: ProfileControlsValue.Chip) -> some View {
        let on = c.on, warn = c.warn, sub = c.sub
        let subColor: Color = warn ? (face.light ? .hex(0xa85f00) : .hex(0xffb24a)) : face.displayText
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Printed(text: title, size: 8.5)
                Text(sub).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).tracking(0.6).textCase(.uppercase)
                    .foregroundStyle(subColor.opacity(on || warn ? 1 : 0.5))
                    .shadow(color: face.displayGlow && (on || warn) ? subColor.opacity(0.6) : .clear, radius: 1.5)
                    .lineLimit(1).truncationMode(.tail)
                    .help(sub)
            }
            Spacer(minLength: 4)
            control(c.control)
        }
        .padding(.leading, 10).padding(.trailing, 7)
        .frame(maxWidth: .infinity, minHeight: Self.height)
        .fixedSize(horizontal: false, vertical: true)
        .faceWindow(radius: 6)
    }

    @ViewBuilder private func control(_ c: ProfileControlsValue.Control) -> some View {
        switch c {
        case .busy(let on, let help): BusySwitch(on: on).help(help)
        case .fix(let title, let help, let to): fix(title) { act(to) }.help(help ?? "")
        case .toggle(let on, let help, let turnOn, let turnOff):
            Toggle("", isOn: Binding(get: { on }, set: { act($0 ? turnOn : turnOff) })).toggleStyle(LEDSwitchStyle()).labelsHidden().help(help)
        }
    }
}

/// The switch while cl_audit waits for a change it started; it takes no clicks.
/// Drawn as the switch key already where it goes, its LED pulsing like every switch's while it changes: green turning
/// on, red turning off, until the agent reports it done (`on` is where it's going).
struct BusySwitch: View {
    let on: Bool
    var body: some View {
        LEDSwitchKey(on: on, pulse: FaceTheme.changing(to: on)) {}
            .allowsHitTesting(false)
            .help("Working on it…")
            .accessibilityLabel("Working")
    }
}
