// The on/off key with its LED, and a radio choice's mark.

import AppKit
import SwiftUI

/// The on/off switch: a small key with an LED, latched down with the LED green while on.
public struct LEDSwitchStyle: ToggleStyle {
    /// A change under way (SSwitch): the LED pulses in this colour, or blinks red when it failed.
    public var pulse: Color? = nil
    public var failing = false
    public init(pulse: Color? = nil, failing: Bool = false) {
        self.pulse = pulse; self.failing = failing
    }
    public func makeBody(configuration: Configuration) -> some View {
        LEDSwitchKey(on: configuration.isOn, pulse: pulse, failing: failing) { configuration.isOn.toggle() }
    }
}

/// The one on/off key (SSwitch, the dashboard cards' switches, every Toggle with .smallSwitch()). While a change is
/// under way it takes no clicks and its LED pulses: green turning on, red turning off. A failed change blinks red
/// twice. Not faded while busy: it's busy, not unavailable. In a settings row a screen reader calls it by the row's label.
public struct LEDSwitchKey: View {
    public let on: Bool
    /// Working on a change: the colour the LED pulses in (FaceTheme.changing(to:)).
    public var pulse: Color? = nil
    public var failing = false
    public let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.settingsRowLabel) private var row
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    public init(on: Bool, pulse: Color? = nil, failing: Bool = false, action: @escaping () -> Void) {
        self.on = on; self.pulse = pulse; self.failing = failing; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            // held, not pressed: on, the key shows its down face and stays level with everything beside it
            KeyLook(held: on, height: 22, radius: 4, hPad: 0) {
                Group {
                    if failing {
                        FailingLED()
                    } else if let pulse {
                        PulsingLED(color: pulse)
                    } else {
                        LED(color: FaceTheme.ledOn, lit: on)
                    }
                }
                .frame(width: 30)
                // one lamp fades into the next: unlit, lit, pulsing, blinking
                .animation(face.animation(.quick, reduceMotion: still), value: [on, pulse != nil, failing])
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(pulse == nil && !failing)
        .opacity(enabled || pulse != nil || failing ? 1 : 0.45)
        .accessibilityLabel(row ?? "Switch")
        .accessibilityValue(failing ? "didn't change" : pulse != nil ? "changing" : on ? "on" : "off")
        .controlFeedback(radius: 4)
        // (with Reduce motion the key is at once as it will be, whatever the app animates the change with; last, so that the pointer's touch
        // of light and the focus ring are too)
        .motionless(still)
    }
}

/// A radio choice's mark: a small LED, lit orange when chosen.
public struct LEDRadio: View {
    public let on: Bool
    public init(on: Bool) {
        self.on = on
    }
    public var body: some View { LED(color: FaceTheme.led, lit: on, size: 7).frame(width: 12, height: 12) }
}
