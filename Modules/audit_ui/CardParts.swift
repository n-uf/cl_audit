// audit_ui · the dashboard card's parts (the approved UI-fixes sketch, 2026-11-15): what it says in place of its numbers, the plan
// badge with the last refresh, and the two face keys (Sign in…, Switch account).
import AppKit
import CLUI
import SwiftUI

/// What the card says in place of its numbers. The account in use is the Claude app's (a usage-only profile: the one its
/// record names); the card shows numbers only while Claude Code in Terminal on the profile's folder is signed in to that
/// account. Every other state: a one-line heading about Terminal's sign-in, then one sentence saying what to do. Red: the
/// sign-in is on the wrong account or gone. Amber: it's fine but can't be read yet, or a switch waits for the Claude app.
/// (Which one a profile has is the app's to say: UsageNotice.of, Sources/CardParts.swift.)
public struct UsageNotice: Equatable {
    /// `muted`: not a problem to act on (the plan ended): one line in the muted ink, no heading.
    public enum Tone { case red, amber, muted }
    public enum Key { case signIn, refresh, none }
    public let tone: Tone
    public let heading: String
    public let line: String
    public let key: Key
    /// Signed out or expired: no sign-in to show the window or Terminal on, so both wait in ⋯.
    public var signedOut: Bool
    /// The heading is a link (the split by hand: to the profile's Settings ▸ Accounts, at the amber band); no line under it.
    public var link: SettingsLink?
    /// The split by hand: the window key amber (the card's, the Dock panel's).
    public var windowAmber: Bool { link != nil }

    public init(tone: Tone, heading: String, line: String, key: Key, signedOut: Bool = false, link: SettingsLink? = nil) {
        self.tone = tone; self.heading = heading; self.line = line; self.key = key; self.signedOut = signedOut; self.link = link
    }
}

/// The notice in the limits' place: the heading (one line) over the sentence, tinted by its tone. A notice with a link
/// (the split by hand) is its heading alone, as a link (`open`).
public struct UsageNoticeView: View {
    let notice: UsageNotice
    var open: (SettingsLink) -> Void = { _ in }
    @Environment(\.face) private var face

    public init(notice: UsageNotice, open: @escaping (SettingsLink) -> Void = { _ in }) { self.notice = notice; self.open = open }

    public var body: some View {
        let strong: Color = notice.tone == .red ? face.danger : (face.light ? .hex(0xa85f00) : .hex(0xffb24a))
        VStack(alignment: .leading, spacing: 3) {
            if notice.tone == .muted {
                // (no heading: the one muted line, in the ink of the card's other quiet lines)
                Text(notice.line).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            } else if let link = notice.link {
                LineLink(text: notice.heading, color: SplitAmber.link(face)) { open(link) }
            } else {
                Text(notice.heading).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(strong)
                    .lineLimit(1).truncationMode(.middle)
            }
            if notice.tone != .muted, !notice.line.isEmpty {
                Text(notice.line).font(.system(size: 12)).foregroundStyle(strong.opacity(face.light ? 0.85 : 0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where a link opens Settings: a profile's page, scrolled to a section on it (SettingsModel.scrollTo, the section's view
/// carrying the same id). Every surface's link goes through the one open-settings path ("Profile settings…"'s).
public struct SettingsLink: Equatable {
    public let profile: String
    public var section: String?
    /// Settings ▸ the profile ▸ Claude Code ▸ Accounts, at the amber band around the split's two rows.
    public static let splitBand = "accounts-split-band"
    public static func split(_ profile: String) -> SettingsLink { SettingsLink(profile: profile, section: splitBand) }

    public init(profile: String, section: String? = nil) { self.profile = profile; self.section = section }
}

/// A line of text that is a link, in its own colour (the split's amber stays amber), with a " ›" after it: on hover the
/// pointing hand and an underline. The card's, the menu bar row's and the Dock panel's.
public struct LineLink: View {
    let text: String
    let color: Color
    var size: CGFloat = 11.5
    var weight: Font.Weight = .regular
    let action: () -> Void
    @State private var hover = false

    public init(text: String, color: Color, size: CGFloat = 11.5, weight: Font.Weight = .regular, action: @escaping () -> Void) {
        self.text = text; self.color = color; self.size = size; self.weight = weight; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(text + " ›").font(.system(size: size, weight: weight)).foregroundStyle(color).underline(hover, color: color)
                .lineLimit(1).truncationMode(.tail)
        }
        .buttonStyle(.plain)
        .onHover { on in
            hover = on
            if on { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hover { NSCursor.pop(); hover = false } }
        .help("Open Settings ▸ Accounts")
    }
}

/// How old the numbers are, in the app's words for a time read at one moment and said at another (OldNumbers).
public struct AgeWords: Equatable {
    /// "Updated 14:02"
    public let updated: String
    /// "14:02", or "Mon 14:02"
    public let time: String
    /// "12 min ago"
    public let ago: String
    /// "43 min old"
    public let old: String

    public init(updated: String, time: String, ago: String, old: String) {
        self.updated = updated; self.time = time; self.ago = ago; self.old = old
    }
    /// The words for a time read `at`, said `now`: asked each time they are drawn, so they keep up with the clock.
    public typealias Said = (_ at: Date, _ now: Date) -> AgeWords
}

/// The line under the bars (the dashboard card, the Dock icon's panel, the menu bar menu; ProfileShow.numbersLine). Old
/// numbers: the lamp lit amber, then "Numbers from 14:02 · the usage service is busy, next try in 2 min" in BoxNote's
/// caution amber (where there's no face, the panel and the menu, the display's amber for the light or dark appearance). A
/// refresh that failed while the numbers are recent: "Last refresh failed: …" in the muted grey, no lamp.
public struct NumbersLine: View {
    let text: String
    var old = true
    var size: CGFloat = 11
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(text: String, old: Bool = true, size: CGFloat = 11) { self.text = text; self.old = old; self.size = size }

    public var body: some View {
        let c = old ? OldLook.amber(face, scheme) : OldLook.dim(face)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if old { LED(color: c, size: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 } }
            Text(text).font(.system(size: size)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The plan badge: the plan over the last refresh, one fixed size on every card (the longest plan, Enterprise, over the
/// longest time), so it never moves as the minutes tick. Red while a limit is full or the sign-in is wrong or gone, amber
/// while it can't be read yet or a switch waits.
public struct PlanBadge: View {
    /// The plan as the person reads it ("Max"), or "NO PLAN" once it ended.
    let top: String
    let updated: Date?
    var tone: DisplayWindow.Tone = .normal
    /// Old numbers (ProfileShow.old): the small line says how old, "43 MIN OLD", in amber.
    var oldSince: Date? = nil
    /// The plan ended (ProfileShow.planEnded): "SINCE 11 DEC" in place of the last refresh.
    var endedLine: String? = nil
    let age: AgeWords.Said
    @Environment(\.face) private var face

    public static let width: CGFloat = 92
    public static let height: CGFloat = 30

    public init(top: String, updated: Date?, tone: DisplayWindow.Tone = .normal, oldSince: Date? = nil, endedLine: String? = nil,
                age: @escaping AgeWords.Said) {
        self.top = top; self.updated = updated; self.tone = tone; self.oldSince = oldSince; self.endedLine = endedLine; self.age = age
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let c = color, now = ViewClock.now(ctx.date)
            VStack(spacing: 1) {
                Text(top).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(1.4).foregroundStyle(c)
                    .shadow(color: face.displayGlow ? c.opacity(0.75) : .clear, radius: 1.5)
                // when the numbers were read: "Updated 14:02" (its age in the help), "43 min old" in amber once old
                if let endedLine {
                    Text(endedLine).font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .tracking(0.8).foregroundStyle(c.opacity(0.55))
                } else if let at = oldSince {
                    Text(age(at, now).old).font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .tracking(0.8).foregroundStyle(OldLook.displayAmber(light: face.light))
                } else if let at = updated {
                    // within the badge: "Updated Mon 14:02" when it fits, else the time alone ("Mon 14:02")
                    let words = age(at, now)
                    ViewThatFits(in: .horizontal) {
                        Text(words.updated)
                        Text(words.time)
                    }
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .tracking(0.8).foregroundStyle(c.opacity(0.55))
                    .help(words.ago)
                } else {
                    // (before the first reading)
                    Text("reading…").font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .tracking(0.8).foregroundStyle(c.opacity(0.55))
                }
            }
            .textCase(.uppercase).lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 6)
            .frame(width: Self.width, height: Self.height)
            .background(DisplayGlass(radius: 4))
            .clipped()
        }
    }

    private var color: Color {
        switch tone {
        case .warn: return face.light ? .hex(0xb42318) : .hex(0xff8a7a)
        case .amber: return OldLook.displayAmber(light: face.light)
        default: return face.displayText
        }
    }
}

/// A face key in the cl-quick Download key's build: a coloured gradient with fine pinstripes, a light top edge, a dark rim,
/// dark printing. Red: Sign in… (the sign-in is wrong or gone). Orange: Switch account (a limit is full).
public struct FaceKeyStyle: ButtonStyle {
    /// Amber: the window key while the window is on another account than Terminal (the split). Green: Use reset (the week
    /// full, a week reset through Claude Code: WeekReset).
    public enum Tint { case red, orange, amber, green }
    var tint: Tint
    var width: CGFloat? = nil
    /// The key keeps a lamp before its label (the window key: its window open).
    var lamp = false
    /// The card's compact height (the Dock panel's keys row).
    var compact = false

    public init(tint: Tint, width: CGFloat? = nil, lamp: Bool = false, compact: Bool = false) {
        self.tint = tint; self.width = width; self.lamp = lamp; self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        FaceKeyLabel(tint: tint, width: width, pressed: configuration.isPressed, lamp: lamp, compact: compact) { configuration.label }
    }
}

/// The face key's look, also used as a menu's label (Switch account opens a menu).
public struct FaceKeyLabel<L: View>: View {
    let tint: FaceKeyStyle.Tint
    var width: CGFloat? = nil
    var pressed = false
    var lamp = false
    var compact = false
    @ViewBuilder let label: () -> L
    @State private var hover = false

    public init(tint: FaceKeyStyle.Tint, width: CGFloat? = nil, pressed: Bool = false, lamp: Bool = false, compact: Bool = false,
                @ViewBuilder label: @escaping () -> L) {
        self.tint = tint; self.width = width; self.pressed = pressed; self.lamp = lamp; self.compact = compact; self.label = label
    }

    public var body: some View {
        let (top, bottom, rim, ink): (UInt32, UInt32, UInt32, UInt32) = switch tint {
        case .red: (0xf4907f, 0xdc5a4b, 0x5e170d, 0x1f0705)
        case .orange: (0xf4a075, 0xe47b4c, 0x5e240d, 0x1d0b04)
        case .amber: (0xf8cf7a, 0xe3a03a, 0x7a4a0a, 0x2a1a02)
        case .green: (0x8fe3ad, 0x3fbf6e, 0x0f4d26, 0x04210f)
        }
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        // under the full box (`width`): tighter print, and at least the box's width, never narrower than its label
        HStack(spacing: 6) {
            if lamp {
                Circle().fill(Color.hex(0xfff4ee)).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(Color.hex(rim), lineWidth: 1.5))
                    .shadow(color: .white.opacity(0.7), radius: 2.5)
            }
            label()
        }
            .font(.system(size: width == nil ? (compact ? 10 : 11) : 10.5, weight: .semibold)).tracking(width == nil ? 1.1 : 0.6).textCase(.uppercase)
            .foregroundStyle(Color.hex(ink))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, width == nil ? (compact ? 9 : 12) : 8)
            .frame(minWidth: width, minHeight: compact ? 22 : 26, maxHeight: compact ? 22 : 26)
            .background(
                shape.fill(LinearGradient(colors: [.hex(top), .hex(bottom)], startPoint: .top, endPoint: .bottom))
                    .overlay(Pinstripes().clipShape(shape))
                    .overlay(shape.inset(by: 0.5).stroke(Color.white.opacity(0.35), lineWidth: 1).mask(
                        LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center)))
                    .overlay(shape.stroke(Color.hex(rim), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 3.5, y: 2)
                    .shadow(color: !hover ? .clear : tint == .orange ? Color.hex(0xff7a3d).opacity(0.6)
                            : tint == .green ? Color.hex(0x3fbf6e).opacity(0.6) : .clear, radius: 8)
            )
            .brightness(pressed ? -0.06 : (hover ? 0.02 : 0))
            .contentShape(shape)
            .onHover { hover = $0 }
    }
}

/// Fine vertical lines over a face key, as on cl-quick's keys.
private struct Pinstripes: View {
    var body: some View {
        Canvas { ctx, size in
            var x: CGFloat = 0
            while x < size.width {
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.12)))
                ctx.fill(Path(CGRect(x: x + 1, y: 0, width: 1, height: size.height)), with: .color(.black.opacity(0.05)))
                x += 2
            }
        }
        .allowsHitTesting(false)
    }
}
