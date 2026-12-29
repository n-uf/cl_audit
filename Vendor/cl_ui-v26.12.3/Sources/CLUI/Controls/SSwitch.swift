// A settings switch, its words and its slow changes.

import AppKit
import SwiftUI

/// How far a slow switch's change has got: still under way, really done, or failed (why, in one short sentence).
public enum SwitchProgress: Equatable, Sendable { case working, done, failed(String) }

/// On/off: the lamp switch (LEDSwitchKey), then a few words that follow the state ("shown and alerted" / "left out");
/// no words when both are empty (a label already beside it). Every on/off in the apps is this switch. A change shows
/// while it's under way: the LED pulses green turning on, red turning off, and the words say "turning on…" /
/// "turning off…"; clicks wait until it's done. An instant setting pulses once, briefly, as a confirmation. A slow
/// one (`progress`: an app installed or removed, an icon the agent puts up) pulses until the work is really done; if
/// it fails, two red blinks, the switch goes back, and why stands in the words' place.
public struct SSwitch: View {
    @Binding public var isOn: Bool
    public let on: String
    public let off: String
    /// Shorter "on" words for a narrow column (340 pt), used only when the full ones don't fit.
    public var onShort: String? = nil
    /// A slow change: how far the change to this state, started then, has got; asked every half second. A provider
    /// that undoes a failed change itself leaves the switch nothing to put back. nil: an instant setting.
    public var progress: ((Bool, Date) -> SwitchProgress)? = nil
    /// Offscreen renders only: a moment of a change to draw.
    public var moment: Moment? = nil
    public enum Moment { case changing(to: Bool), failing, failed(why: String) }

    public init(isOn: Binding<Bool>, on: String, off: String, onShort: String? = nil,
                progress: ((Bool, Date) -> SwitchProgress)? = nil, moment: Moment? = nil) {
        self._isOn = isOn; self.on = on; self.off = off; self.onShort = onShort; self.progress = progress; self.moment = moment
    }

    @State private var target: Bool?            // a change under way, to this state
    @State private var since = Date()
    @State private var failing = false          // its two red blinks
    @State private var why: String?             // the last change failed: why, in the words' place
    @Environment(\.settingsRowLabel) private var row
    @Environment(\.face) private var face
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    /// How long a change pulses at least: an instant setting's confirmation.
    static let brief: UInt64 = 600_000_000

    private var changingTo: Bool? {
        if let moment { if case .changing(let t) = moment { return t }; return nil }
        return target
    }
    private var blinking: Bool {
        if let moment { if case .failing = moment { return true }; return false }
        return failing
    }
    private var reason: String? {
        if let moment { if case .failed(let w) = moment { return w }; return nil }
        return target == nil ? why : nil
    }

    public var body: some View {
        HStack(spacing: 8) {
            // a Toggle, so VoiceOver has a switch; its clicks go through flip()
            Toggle("", isOn: Binding(get: { isOn }, set: { _ in flip() }))
                .toggleStyle(LEDSwitchStyle(pulse: changingTo.map(FaceTheme.changing(to:)), failing: blinking))
                .labelsHidden()
                .environment(\.settingsRowLabel, row ?? [on, off].first { !$0.isEmpty })
            if on.isEmpty || off.isEmpty {
                // a state with no words has something of the app's beside the key in their place: no room is kept for them
                if let reason { failure(reason) } else if !(on.isEmpty && off.isEmpty) && !now(on: on).isEmpty { word(now(on: on)) }
            } else {
                Group {
                    if let onShort { ViewThatFits(in: .horizontal) { words(on: on).fixedSize(); words(on: onShort) } } else { words(on: on) }
                }
                .opacity(reason == nil ? 1 : 0)
                // (a change that can fail says why in all the room there is, whichever state it is in, so failing moves nothing)
                .frame(maxWidth: progress == nil && moment == nil ? nil : .infinity, alignment: .leading)
                .overlay(alignment: .leading) { if let reason { failure(reason) } }
                .animation(face.animation(.standard, reduceMotion: still), value: reason)
            }
        }
        .alignmentGuide(.rowLine) { _ in 11 }          // the middle of the key
        .task(id: target) { await follow() }
    }

    /// What it says now: the change under way, or the state's words.
    private func now(on: String) -> String { changingTo.map { $0 ? Self.turningOn : Self.turningOff } ?? (isOn ? on : off) }

    /// The words of the moment, in a place as wide as the widest the switch can say: turning it, waiting for it or failing never
    /// changes the switch's size, so nothing beside or under it moves.
    private func words(on: String) -> some View {
        ZStack(alignment: .leading) { word(on); word(off); word(Self.turningOn); word(Self.turningOff) }
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .leading) { word(now(on: on)) }
    }

    /// Why the last change failed, in the words' place: on two lines when it must, which the row's height already holds; whole in its tooltip.
    private func failure(_ s: String) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(face.highContrast ? face.danger : face.muted).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true).frame(height: 22).help(s)
    }
    private static var turningOn: String { "turning on…" }
    private static var turningOff: String { "turning off…" }

    private func word(_ s: String) -> some View {
        Text(s).font(.system(size: 11.5)).foregroundStyle(face.muted).lineLimit(1).opacity(enabled ? 1 : 0.6)
    }

    private func flip() {
        guard target == nil, !failing, moment == nil else { return }       // a second click while it changes: ignored
        let t = !isOn
        why = nil
        since = Date()
        isOn = t
        target = t
    }

    /// The change under way, followed to its end.
    @MainActor private func follow() async {
        guard let t = target else { return }
        try? await Task.sleep(nanoseconds: Self.brief)
        guard let progress else { target = nil; return }
        while !Task.isCancelled {
            switch progress(t, since) {
            case .done:
                target = nil
                return
            case .failed(let w):
                failing = true
                try? await Task.sleep(nanoseconds: 700_000_000)
                why = w
                let undo = isOn == t                     // the provider may have put it back already
                target = nil                             // (ends this task once it returns)
                failing = false
                if undo { isOn = !t }
                return
            case .working:
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
