// Every control of the look, as an app would use it, in groups short enough to look at. The sample words are made up.

import cl_ui
import SwiftUI

public struct Sample {
    public let name: String
    public let view: @MainActor () -> AnyView
    init<V: View>(_ name: String, @ViewBuilder _ view: @escaping @MainActor () -> V) { self.name = name; self.view = { AnyView(view()) } }
}

private func picture(_ symbol: String) -> AnyView { AnyView(Image(systemName: symbol).font(.system(size: 18))) }

@MainActor public enum Samples {
    /// All of them down one sheet.
    public static func sheet() -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 14) {
            ForEach(all.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 8) { all[i].view() }
            }
        }
        .padding(14))
    }

    public static let all: [Sample] = [
        Sample("keys") {
            WrapFlowLayout(spacing: 8, lineSpacing: 10) {
                Button("Plain") {}.buttonStyle(.pill)
                Button("Green") {}.buttonStyle(.pill(FaceTheme.ledOn))
                Button("Compact") {}.buttonStyle(.pill(nil, compact: true))
                Button("Apply") {}.buttonStyle(.primaryKey())
                Button("Switch…") {}.buttonStyle(.sentenceKey())
                LitDisplay(text: "Switch account") {}
                KbdBadge(text: "⌘K")
            }
            PageKeys(options: ["Dashboard", "Settings"], selection: .constant("Settings"), title: { $0 })
            KeyPicker(options: ["Day", "Week", "Month"], selection: .constant("Week"), title: { $0 })
            WrapChips(items: [("Mornings", true), ("Evenings", false), ("Weekends", true), ("Holidays", false)]) { _ in }
        },
        Sample("pickers") {
            PillPicker(options: ["Std", "Black", "Silver"], selection: .constant("Black"), title: { $0 })
            PillPicker(options: ["Small", "Medium", "Large"], selection: .constant("Large"), compact: true, fill: true, title: { $0 })
            KeySegments(choices: [.init(id: "a", title: "Option"), .init(id: "b", title: "Command"), .init(id: "c", title: "Other…")], selected: "b") { _ in }
            SegTabs(options: ["Chat", "Keys", "Models"], selection: .constant("Keys"), title: { $0 })
            FacePicker(chosen: .constant(.black))
        },
        Sample("tiles") {
            WrapFlowLayout(spacing: 8) {
                Button {} label: { TileKey(selected: true) { TileText(title: "Personal", sub: "signed in") } }.buttonStyle(.plain)
                Button {} label: { TileKey(selected: false) { TileText(title: "Work", sub: "not signed in yet") } }.buttonStyle(.plain)
            }
            ColumnHead(text: "How usage looks in the Dock, the menu bar and on the dashboard")
        },
        Sample("rows") {
            SCard(title: "Alerts, sounds and everything else this profile can tell you about", info: "What this card is about.") {
                SRow(label: "Show the service's status problems", info: "A dot on each profile.", first: true) { SSwitch(isOn: .constant(true), on: "shown and alerted", off: "left out") }
                SRow(label: "Choice") { SSegments(options: ["On", "Off"], selection: .constant("On"), title: { $0 }) }
                SRowLine(text: "What the current choice means, in one grey line.")
                SRow(label: "Every") { ValueStepper(text: "30 min", values: ["5 min", "30 min", "1 hour"], down: {}, up: {}) }
                SRow(label: "A label so long that it has to go on to a second line", info: "Whole, with its (i) beside it.") {
                    Menu { Button("One") {} } label: { MenuWell(text: "Sample value", fill: true) }.faceMenuFill()
                }
                SRow(label: "Name") { SField(placeholder: "Name", text: .constant("Sample"), width: nil) }
                SRow(label: "Notifications", stacked: true) { SSegments(options: ["Banner", "Sound", "None"], selection: .constant("Sound"), title: { $0 }) }
            }
            SCard(title: "Two accounts", top: AnyView(Text("One here, another there.").font(.system(size: 11.5)))) {
                SRow(label: "Slow", first: true) { SSwitch(isOn: .constant(false), on: "on", off: "off", moment: .failed(why: "The app could not be removed, since it is open")) }
            }
        },
        Sample("fields") {
            WellField(placeholder: "name@example.com", text: .constant("sample@example.com"), takesFocus: false, cursor: .snapshot)
            WellField(placeholder: "Paste the key", text: .constant("sample-key"), secure: true, takesFocus: false, cursor: .snapshot)
            WellField(placeholder: "Name, e.g. Personal", text: .constant(""), look: .window, takesFocus: false, cursor: .snapshot)
            WellField(placeholder: "Live", text: .constant("Live"), takesFocus: false)
        },
        Sample("pictures") {
            SCard(title: "Pictures") {
                TileGrid(tiles: [.init(id: 0, title: "Bars", picture: picture("chart.bar.fill")), .init(id: 1, title: "Twin rings", picture: picture("circle.circle")),
                                 .init(id: 2, title: "Number and week bar", picture: picture("number")), .init(id: 3, title: "Unavailable", enabled: false, picture: picture("nosign"))],
                         selected: 1) { _ in }
                SRow(label: "Colour", first: true, stacked: true) { SwatchRow(swatches: [.init(id: "o", title: "Orange", color: .hex(0xd97757)), .init(id: "t", title: "Teal", color: .hex(0x14b8a6)),
                                     .init(id: "u", title: "By usage", colors: [.green, .orange, .red])], selected: "t", none: "No frame") { _ in } }
                SRow(label: "Dot") { DotChoice(options: [.init(id: false, title: "none", picture: picture("app")), .init(id: true, title: "while open", picture: picture("app.badge"))], selection: .constant(true)) }
                PreviewStrip(caption: "this icon as the numbers change", items: ["no numbers", "plenty left", "half used", "at limit", "full"].map { .init(title: $0, picture: picture("gauge")) })
            }
        },
        Sample("news") {
            ForEach(StatusBanner<EmptyView>.Tone.allCases, id: \.self) { t in
                StatusBanner(tone: t, title: "What happened, in a sentence that may need two lines", detail: "And one more line about it.")
            }
            StatusBanner(tone: .caution, title: "Signed out") { Button("Sign in…") {}.buttonStyle(.sentenceKey()) }
            SCard(title: "Health") {
                ForEach(DoctorRow.Status.allCases, id: \.self) { s in
                    DoctorRow(label: "Whether the helper is running and may show itself", status: s, detail: "Looked at just now", first: s == .ok)
                }
            }
            EmptyStateView(symbol: "tray", title: "No profiles yet", message: "A profile keeps one account's settings together.") {
                Button("New profile") {}.buttonStyle(.primaryKey())
            }
        },
        Sample("meters") {
            SCard(title: "Meters") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(LevelTone.allCases, id: \.self) { t in
                        UsageMeterBar(UsageMeterValue(name: "Week", percent: 62, tone: t, elapsed: 40), height: 7)
                    }
                    UsageMeterBar(UsageMeterValue(name: "Week", percent: 62, tone: .amber, stale: true), height: 9)
                    UsageMeterBar(UsageMeterValue(name: "5-hour", percent: 88, tone: .red), style: .segments(12), height: 9,
                                  segmentTone: { $0 > 80 ? .red : $0 > 50 ? .amber : .green })
                    UsageMeterBar(UsageMeterValue(name: "5-hour", percent: 58, tone: .amber, stale: true), style: .segments(12), height: 9)
                    VStack(spacing: 3) {
                        PaceBar(elapsed: 31)
                        UsageMeterBar(UsageMeterValue(name: "Week", percent: 45, tone: .green), height: 7).overlay { PaceTick(projected: 78, barHeight: 7, over: false) }
                    }
                    WrapFlowLayout(spacing: 6) {
                        PaceBadge(.ahead); PaceBadge(.onPace); PaceBadge(.spare); StaleAgeBadge(age: "3h"); StaleIcon()
                        ProviderChip(name: "First", symbol: "sparkle"); ProviderChip(name: "Second", tint: FaceTheme.ledOn)
                    }
                }
                .padding(.vertical, 8)
            }
        },
        Sample("lights") {
            WrapFlowLayout(spacing: 8) {
                DisplayWindow(text: "Terminal", dim: "app", divider: true); DisplayWindow(text: "In use", tone: .ok); DisplayWindow(text: "Failed", tone: .warn)
                DisplayWindow(text: "Black glass", black: true); LEDRadio(on: true); LEDRadio(on: false)
                LEDSwitchKey(on: true) {}; LEDSwitchKey(on: false) {}
            }
        },
        Sample("badges") {
            WrapFlowLayout(spacing: 10) {
                ForEach(badges.indices, id: \.self) { i in badge(badges[i]) }
                ForEach(accents.indices, id: \.self) { i in badge(IdentityBadgeSpec(name: "Sample \(i)", tint: accents[i])) }
            }
        },
    ]

    /// The colours an app offers for a person's own things: ten, in hue order.
    public static let accents: [TokenColor] = [.hex(0xd97757), .hex(0xeab308), .hex(0x84cc16), .hex(0x14b8a6), .hex(0x06b6d4), .hex(0x3b82f6), .hex(0x6366f1),
                                               .hex(0x8b5cf6), .hex(0xd946ef), .hex(0xec4899)]
    public static let pip = IdentityProviderPip(label: "First", tint: .hex(0x14b8a6), glyph: "sparkles")

    /// A badge in every style: as it is, with a provider's marker, and muted.
    public static let badges: [IdentityBadgeSpec] = IdentityBadgeStyle.allCases.flatMap { style in
        [(nil, true), (pip, true), (pip, false)].map { (pip: IdentityProviderPip?, on: Bool) in
            IdentityBadgeSpec(name: "Work laptop", style: style, tint: .hex(0x6366f1), symbol: "terminal", providerPip: pip, enabled: on)
        }
    }

    /// A badge; one that shows the app's own picture has a small meter for it.
    public static func badge(_ spec: IdentityBadgeSpec) -> AnyView {
        AnyView(IdentityBadgeView(spec) {
            VStack(spacing: 2) {
                ForEach([0.9, 0.5], id: \.self) { share in
                    Capsule().fill(Color.white(0.25)).frame(width: 12, height: 3)
                        .overlay(alignment: .leading) { Capsule().fill(FaceTheme.ledOn).frame(width: 12 * share) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.hex(0x101214))
        })
    }
}
