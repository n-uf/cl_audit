// The cl_ui gallery: every main control of the look, drawn in each face (Std, Black, Silver) into PNGs, to look at in seconds
// without building an app. It imports cl_ui only (what it can't reach here, the library doesn't offer an app), takes the
// folder to write into as its one argument, and draws offscreen the way the app's render checks do: a hosting view in a
// borderless window that is never shown. Run it with `Checks/run.sh gallery` (pictures in Checks/.work/gallery/out).
//
// One picture per control per face: <nn>-<control>-<face>.png. The sample words are made up.

import AppKit
import cl_ui
import SwiftUI

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

/// A sheet of one control in one face: the face's chassis behind it, the face's environment inside.
@MainActor func snapshot<V: View>(_ name: String, face: Face, width: CGFloat = 460, @ViewBuilder _ content: () -> V) {
    let sheet = VStack(alignment: .leading, spacing: 14) { content() }
        .padding(16)
        .frame(width: width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(ChassisBackground())
        .face(face)
    _ = NSApplication.shared
    let host = NSHostingView(rootView: sheet)
    host.frame = NSRect(x: 0, y: 0, width: width, height: 2000)
    let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = host
    win.appearance = face.appearance
    host.layoutSubtreeIfNeeded()
    let size = host.fittingSize
    host.frame = NSRect(x: 0, y: 0, width: width, height: max(size.height, 40))
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + "/\(name)-\(face.rawValue).png"))
    print("\(name)-\(face.rawValue)")
}

/// A caption in small print above a row of samples.
struct Caption: View {
    let text: String
    var body: some View { Printed(text: text) }
}

/// The level colours: each tone as LevelInk's colour and as the face draws it for text.
struct LevelColours: View {
    @Environment(\.face) private var face
    let tones: [(String, LevelTone)] = [("grey", .grey), ("green", .green), ("amber", .amber), ("red", .red), ("crimson", .crimson)]
    var body: some View {
        HStack(spacing: 10) {
            ForEach(tones.indices, id: \.self) { i in
                let (name, tone) = tones[i]
                VStack(spacing: 4) {
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: LevelInk.color(tone))).frame(width: 22, height: 22)
                        RoundedRectangle(cornerRadius: 3).fill(face.levelColor(tone)).frame(width: 22, height: 22)
                    }
                    Text(name).font(.system(size: 9.5)).foregroundStyle(face.muted)
                }
            }
        }
    }
}

/// Meter segments in the face's colours: lit green and amber, unlit sunk into the plate.
struct Meter: View {
    @Environment(\.face) private var face
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<12, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i < 5 ? AnyShapeStyle(face.levelGreen) : i < 7 ? AnyShapeStyle(face.levelAmber) : face.meterOff)
                    .frame(width: 14, height: 8)
            }
        }
    }
}

@MainActor func gallery() {
    for face in Face.allCases {
        snapshot("01-led", face: face) {
            Caption(text: "LED: lit, unlit, sizes, bezel")
            HStack(spacing: 12) {
                LED(color: FaceTheme.led); LED(color: FaceTheme.led, lit: false)
                LED(color: FaceTheme.ledOn); LED(color: FaceTheme.ledOn, lit: false)
                LED(color: FaceTheme.ledAmber); LED(color: FaceTheme.ledRed)
                LED(color: FaceTheme.mint, size: 9); LED(color: FaceTheme.ledOn, size: 4)
                LED(color: .hex(0x38bdf8), bezel: true); LED(color: .hex(0x38bdf8), lit: false, bezel: true)
            }
            HStack(spacing: 12) {
                LEDRadio(on: true); LEDRadio(on: false)
                LEDSwitchKey(on: true) {}; LEDSwitchKey(on: false) {}
            }
        }

        snapshot("02-keylook", face: face) {
            Caption(text: "KeyLook: plain, pressed, latched, page")
            HStack(spacing: 8) {
                KeyLook { Text("Plain") }
                KeyLook(pressed: true) { Text("Pressed") }
                KeyLook(latched: true) { Text("Latched") }
                KeyLook(held: true) { Text("Held") }
            }
            HStack(spacing: 8) {
                KeyLook(kind: .page) { Text("Page") }
                KeyLook(kind: .page, latched: true) { Text("Page on") }
                KeyLook(kind: .primary) { Text("Apply") }
                KeyLook(latched: true, lamp: .hex(0x38bdf8)) { Text("Blue") }
            }
            Caption(text: "PageKeys, KeyPicker, StripDivider")
            PageKeys(options: ["Dashboard", "Settings"], selection: .constant("Settings"), title: { $0 })
            HStack(spacing: 8) {
                KeyPicker(options: ["Day", "Week", "Month"], selection: .constant("Week"), title: { $0 })
                StripDivider().frame(height: 22)
            }
        }

        snapshot("03-pillbutton", face: face) {
            Caption(text: "PillButtonStyle: tinted, primary, sentence")
            HStack(spacing: 8) {
                Button("Plain") {}.buttonStyle(.pill)
                Button("Green") {}.buttonStyle(.pill(FaceTheme.ledOn))
                Button("Unlit") {}.buttonStyle(.pill(FaceTheme.ledOn, lit: false))
                Button("Compact") {}.buttonStyle(.pill(nil, compact: true))
            }
            HStack(spacing: 8) {
                Button("Apply") {}.buttonStyle(.primaryKey())
                Button("Apply") {}.buttonStyle(.primaryKey(compact: true))
                Button("Disabled") {}.buttonStyle(.pill).disabled(true)
                Button("Disabled") {}.buttonStyle(.pill(FaceTheme.ledOn)).disabled(true)
            }
            HStack(spacing: 8) {
                Button("Switch…") {}.buttonStyle(.sentenceKey())
                Button("Next step") {}.buttonStyle(.sentenceKey(next: true))
            }
        }

        snapshot("04-pillpicker", face: face) {
            Caption(text: "PillPicker: compact, fill, size, equal width")
            PillPicker(options: ["a", "b", "c"], selection: .constant("b"), title: { $0.uppercased() })
            PillPicker(options: ["Std", "Black", "Silver"], selection: .constant("Black"), compact: true, title: { $0 })
            PillPicker(options: ["Std", "Black", "Silver"], selection: .constant("Std"), compact: true, fill: true, title: { $0 })
            PillPicker(options: ["Small", "Medium", "Large"], selection: .constant("Medium"), size: 11, title: { $0 })
            let titles = ["Short", "A longer one", "Mid"]
            PillPicker(options: titles, selection: .constant("Mid"), compact: true, size: 9,
                       segmentWidth: PillPicker<String>.equalWidth(titles, size: 9, padding: 8), animates: false, title: { $0 })
        }

        snapshot("05-sswitch", face: face) {
            Caption(text: "SSwitch: on, off, no words, short, failed")
            SSwitch(isOn: .constant(true), on: "shown and alerted", off: "left out")
            SSwitch(isOn: .constant(false), on: "shown and alerted", off: "left out")
            SSwitch(isOn: .constant(true), on: "", off: "")
            SSwitch(isOn: .constant(true), on: "a long phrase that may not fit a narrow column", off: "off", onShort: "on")
            SSwitch(isOn: .constant(false), on: "on", off: "off", moment: .failed(why: "The app could not be removed"))
        }

        snapshot("06-ssegments", face: face) {
            Caption(text: "SSegments: two and three choices, one unavailable")
            SSegments(options: ["On", "Off"], selection: .constant("On"), title: { $0 })
            SSegments(options: ["System", "Std", "Black"], selection: .constant("Std"), title: { $0 })
            SSegments(options: ["One", "Two", "Three"], selection: .constant("One"), enabled: { $0 != "Three" }, title: { $0 })
        }

        snapshot("07-srow-in-scard", face: face, width: 400) {
            SCard(title: "Sample card", info: "What this card is about.") {
                SRow(label: "Switch", info: "An on/off setting.", first: true) { SSwitch(isOn: .constant(true), on: "on", off: "off") }
                SRow(label: "Choice") { SSegments(options: ["A", "B"], selection: .constant("A"), title: { $0 }) }
                SRowLine(text: "What the current choice means, in one grey line.")
                SRow(label: "Menu") { MenuWell(text: "Sample value", fill: true) }
                SRow(label: "Field") { SField(placeholder: "Name", text: .constant("Sample"), width: nil) }
                SRow(label: "Stacked wide control", stacked: true) { MenuWell(text: "~/Sample/folder/path", mono: true, fill: true) }
            }
            SCard(title: "With a sentence", line: "One plain sentence under the label.") {
                SRow(label: "Switch", first: true) { SSwitch(isOn: .constant(false), on: "on", off: "off") }
            }
        }

        snapshot("07b-srow-long-labels", face: face, width: 460) { LongLabelCards() }
        snapshot("07c-srow-long-labels-narrow", face: face, width: 372) { LongLabelCards() }

        snapshot("08-menuwell", face: face) {
            Caption(text: "MenuWell: plain, mono, tint, icon, fill, stand-in")
            HStack(spacing: 8) {
                MenuWell(text: "Sample")
                MenuWell(text: "~/sample/path", mono: true)
                MenuWell(text: "Signed in", tint: FaceTheme.ledOn)
                MenuWell(text: "Other account", tint: FaceTheme.ledRed, icon: "exclamationmark.triangle")
            }
            MenuWell(text: "Fills the width it's given", fill: true)
            MenuWell(text: "", standIn: AnyView(Text("•••••@•••••").foregroundStyle(.secondary)))
        }

        snapshot("09-wellfield", face: face) {
            Caption(text: "WellField: text, placeholder, stand-in")
            WellField(placeholder: "name@example.com", text: .constant("sample@example.com"))
            WellField(placeholder: "name@example.com", text: .constant(""))
            WellField(placeholder: "name@example.com", text: .constant("sample@example.com"),
                      standIn: { _ in AnyView(Text("•••••@•••••")) })
        }

        snapshot("09b-wellfield-kinds", face: face) {
            Caption(text: "WellField: secure, a window of the face, a still with its caret")
            WellField(placeholder: "Paste the key", text: .constant("sample-key"), secure: true, takesFocus: false, cursor: .snapshot)
            WellField(placeholder: "Name", text: .constant("Personal"), size: 16, weight: .semibold, onCommit: {}).environment(\.fieldCursor, .snapshot)
            WellField(placeholder: "Name", text: .constant("Pers"), look: .window, takesFocus: false, cursor: .snapshotCaret)
        }

        snapshot("10-displaywindow", face: face) {
            Caption(text: "DisplayWindow: tones, dim, divider, black")
            HStack(spacing: 8) {
                DisplayWindow(text: "Normal"); DisplayWindow(text: "Amber", tone: .amber); DisplayWindow(text: "In use", tone: .ok)
            }
            HStack(spacing: 8) {
                DisplayWindow(text: "Failed", tone: .warn); DisplayWindow(text: "Switching", tone: .mint)
                DisplayWindow(text: "Running", dim: "hidden")
            }
            HStack(spacing: 8) {
                DisplayWindow(text: "Terminal", dim: "app", divider: true)
                DisplayWindow(text: "Running", dim: "hidden", dimTone: .amber)
                DisplayWindow(text: "Black glass", black: true)
            }
            DisplayWindow(text: "Fill", fill: true)
            LitDisplay(text: "Switch account")
            HStack(spacing: 8) {
                DisplayGlass(radius: 4).frame(width: 60, height: 22)
                Text("DisplayGlass").foregroundStyle(.secondary)
            }
        }

        snapshot("11-valuestepper", face: face) {
            Caption(text: "ValueStepper")
            HStack(spacing: 24) {
                ValueStepper(text: "5", values: ["1", "5", "10"], down: {}, up: {})
                ValueStepper(text: "30 min", values: ["5 min", "30 min", "1 hour"], down: {}, up: {})
            }
        }

        snapshot("12-keysegments", face: face) {
            Caption(text: "KeySegments")
            KeySegments(choices: [.init(id: "a", title: "Option"), .init(id: "b", title: "Command"), .init(id: "c", title: "Other…")],
                        selected: "b", pick: { _ in })
            KeySegments(choices: [.init(id: "a", title: "Auto"), .init(id: "b", title: "Fast")], selected: nil, pick: { _ in })
            KeySegments(choices: [.init(id: "a", title: "Disabled"), .init(id: "b", title: "Choice")], selected: "a", pick: { _ in })
                .disabled(true)
        }

        snapshot("13-segtabs", face: face) {
            Caption(text: "SegTabs (the site's tabs; dark print on Silver)")
            SegTabs(options: ["Chat", "Keys", "Models"], selection: .constant("Keys"), title: { $0 })
            SegTabs(options: ["One", "Two"], selection: .constant("One"), title: { $0 })
        }

        snapshot("14-levels", face: face) {
            Caption(text: "Level colours: LevelInk, then the face's")
            LevelColours()
            Meter()
            Caption(text: "Printed, EngravedRule, FacePicker, SplitAmber")
            EngravedRule()
            HStack(spacing: 8) {
                Text("Muted").foregroundStyle(face.theme.muted); Text("Faint").foregroundStyle(face.theme.faint)
                Text("Link").foregroundStyle(face.theme.link); Text("Caution").foregroundStyle(face.theme.caution)
                Text("Danger").foregroundStyle(face.theme.danger); Text("Ok").foregroundStyle(face.theme.ok)
            }
            .font(.system(size: 11))
            FacePicker(chosen: .constant(face))
        }

        snapshot("15-focus", face: face) {
            Caption(text: "CLFocusRing: keys, a switch, segments, a field, a line field")
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Button("Apply") {}.buttonStyle(.primaryKey())
                    Button("Plain") {}.buttonStyle(.pill)
                    LEDSwitchKey(on: true) {}
                    InfoDot(text: "What it is about.")
                }
                PillPicker(options: ["Std", "Black"], selection: .constant("Black"), title: { $0 })
                WellField(placeholder: "Name", text: .constant("Sample"), takesFocus: false, cursor: .snapshot)
                SField(placeholder: "Name", text: .constant("Sample"))
            }
            .controlState(.focused)
        }

        snapshot("16-meters", face: face) {
            Caption(text: "UsageMeterBar: a level, old numbers, segments")
            UsageMeterBar(UsageMeterValue(name: "Week", percent: 62, tone: .amber, elapsed: 40), height: 7)
            UsageMeterBar(UsageMeterValue(name: "Week", percent: 97, tone: .crimson), height: 7)
            UsageMeterBar(UsageMeterValue(name: "Week", percent: 62, tone: .amber, stale: true), height: 9)
            UsageMeterBar(UsageMeterValue(name: "5-hour", percent: 58, tone: .amber), style: .segments(12), height: 9)
            Caption(text: "PaceBar over a bar with PaceTick")
            VStack(spacing: 3) {
                PaceBar(elapsed: 31)
                UsageMeterBar(UsageMeterValue(name: "Week", percent: 45, tone: .green), height: 7).overlay { PaceTick(projected: 78, barHeight: 7, over: false) }
            }
            Caption(text: "PaceBadge, StaleAgeBadge, StaleIcon, ProviderChip, KbdBadge")
            HStack(spacing: 6) { PaceBadge(.ahead); PaceBadge(.onPace); PaceBadge(.spare) }
            HStack(spacing: 6) {
                StaleAgeBadge(age: "3h"); StaleIcon()
                ProviderChip(name: "First", symbol: "sparkle"); ProviderChip(name: "Second", tint: FaceTheme.ledOn); KbdBadge(text: "⌘K")
            }
        }

        snapshot("17-news", face: face) {
            StatusBanner(tone: .info, title: "A note")
            StatusBanner(tone: .ok, title: "Done", detail: "And one more line about it.")
            StatusBanner(tone: .caution, title: "Signed out") { Button("Sign in…") {}.buttonStyle(.sentenceKey()) }
            StatusBanner(tone: .danger, title: "Something failed")
            SCard(title: "Health") {
                DoctorRow(label: "The helper is running", status: .ok, detail: "Looked at just now", first: true)
                DoctorRow(label: "It may show itself", status: .caution)
                DoctorRow(label: "The folder can be read", status: .problem, detail: "Not allowed")
            }
            EmptyStateView(symbol: "tray", title: "No profiles yet", message: "A profile keeps one account's settings together.")
        }

        snapshot("18-pictures", face: face) {
            SCard(title: "TileGrid, SwatchRow, DotChoice, PreviewStrip") {
                TileGrid(tiles: (0..<4).map { .init(id: $0, title: ["Bars", "Twin rings", "Number and week bar", "None"][$0], picture: symbol(["chart.bar.fill", "circle.circle", "number", "nosign"][$0])) },
                         selected: 1) { _ in }
                SRow(label: "Colour") {
                    SwatchRow(swatches: [.init(id: 0, title: "Orange", color: .hex(0xd97757)), .init(id: 1, title: "Teal", color: .hex(0x14b8a6))], selected: 1, none: "None") { _ in }
                }
                SRow(label: "Dot") {
                    DotChoice(options: [.init(id: false, title: "none", picture: symbol("app")), .init(id: true, title: "while open", picture: symbol("app.badge"))], selection: .constant(true))
                }
                PreviewStrip(caption: "as the numbers change", items: ["no numbers", "half used", "full"].map { .init(title: $0, picture: symbol("gauge")) })
            }
            WrapChips(items: [("Mornings", true), ("Evenings", false), ("Weekends", true)]) { _ in }
        }

        snapshot("19-badges", face: face) {
            let accents: [UInt32] = [0xd97757, 0xeab308, 0x84cc16, 0x14b8a6, 0x06b6d4, 0x3b82f6, 0x6366f1, 0x8b5cf6, 0xd946ef, 0xec4899]
            let pip = IdentityProviderPip(label: "First", tint: .hex(0xeab308), glyph: "sparkles")
            ForEach(IdentityBadgeStyle.allCases, id: \.self) { style in
                Caption(text: "IdentityBadgeView: \(style.rawValue)")
                HStack(spacing: 10) {
                    ForEach(accents.indices, id: \.self) { i in
                        Badge(spec: IdentityBadgeSpec(name: ["Personal", "Work laptop", "One two three"][i % 3], style: style, tint: .hex(accents[i]), symbol: IdentityBadgeSymbols.all[i],
                                                      size: IdentityBadgeSize.allCases[i % 3], providerPip: i % 2 == 0 ? pip : nil))
                    }
                    Badge(spec: IdentityBadgeSpec(name: "Off", style: style, tint: .hex(0x6366f1), symbol: "house", providerPip: pip, enabled: false))
                }
            }
            Caption(text: "The curated symbols")
            HStack(spacing: 6) {
                ForEach(IdentityBadgeSymbols.all, id: \.self) { s in Badge(spec: IdentityBadgeSpec(name: s, style: .emblem, tint: .hex(0x3b82f6), symbol: s)) }
            }
        }
    }
}

/// A badge whose own picture, where its style asks for one, is two small bars.
struct Badge: View {
    let spec: IdentityBadgeSpec
    var body: some View {
        IdentityBadgeView(spec) {
            VStack(spacing: 2) {
                Capsule().fill(FaceTheme.ledOn).frame(width: 12, height: 3)
                Capsule().fill(FaceTheme.ledAmber).frame(width: 12, height: 3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.hex(0x101214))
        }
    }
}

@MainActor func symbol(_ name: String) -> AnyView { AnyView(Image(systemName: name).font(.system(size: 18))) }

/// Rows whose labels are longer than the old 146 pt column: one card of them, and one with a label wider than any share of the row.
struct LongLabelCards: View {
    var body: some View {
        SCard(title: "Long labels", info: "Every label shows whole.") {
            SRow(label: "Show Claude's status problems", info: "An incident on the status page puts a dot on each profile.", first: true) {
                SSwitch(isOn: .constant(true), on: "shown and alerted", off: "left out")
            }
            SRow(label: "Choice") { SSegments(options: ["A", "B"], selection: .constant("A"), title: { $0 }) }
            SRow(label: "A label so long that it has to wrap onto a second line", info: "Wrapped, with its (i) beside it.") {
                MenuWell(text: "Sample value", fill: true)
            }
            SRow(label: "Usage in the Dock") { SSwitch(isOn: .constant(false), on: "on", off: "off") }
        }
    }
}

/// A cut label found where one must be, and none where none is: the detector draws nothing and reports through CutLabelsKey.
final class CutBox { var found: [CutLabel] = [] }

@MainActor func cutLabels<V: View>(_ content: V, width: CGFloat, face: Face) -> [CutLabel] {
    let box = CutBox()
    let root = content.frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        .face(face).collectingCutLabels { box.found = $0 }
    _ = NSApplication.shared
    let host = NSHostingView(rootView: root)
    host.frame = NSRect(x: 0, y: 0, width: width, height: 2000)
    let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    return box.found
}

@MainActor func cutCheck() -> Bool {
    var ok = true
    func expect(_ pass: Bool, _ what: String) { print((pass ? "ok: " : "FAIL: ") + what); if !pass { ok = false } }
    for face in Face.allCases {
        for w in [460.0, 372.0, 340.0] {
            let cut = cutLabels(LongLabelCards(), width: w, face: face)
            expect(cut.isEmpty, "no label cut in the long-label card, \(face.rawValue) at \(Int(w)) pt\(cut.isEmpty ? "" : ": \(cut)")")
        }
        // the detector sees a cut: a one-line limit in a narrow column, and a word wider than its column
        let limited = cutLabels(Text("Show Claude's status problems").font(.system(size: 12.5)).lineLimit(1).frame(width: 100, alignment: .leading)
            .cutLabelWatch("Show Claude's status problems", font: .system(size: 12.5)), width: 200, face: face)
        expect(!limited.isEmpty, "a one-line limit that cuts a label is reported, \(face.rawValue)")
        let broken = cutLabels(Text("Notifications").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true).frame(width: 40, alignment: .leading)
            .cutLabelWatch("Notifications", font: .system(size: 12.5)), width: 200, face: face)
        expect(!broken.isEmpty, "a word wider than its column is reported, \(face.rawValue)")
        let whole = cutLabels(Text("Whole label").font(.system(size: 12.5)).frame(width: 200, alignment: .leading)
            .cutLabelWatch("Whole label", font: .system(size: 12.5)), width: 200, face: face)
        expect(whole.isEmpty, "a label that shows whole is not reported, \(face.rawValue)")
        // a cut of a point or two (the label is offered a hair less than it needs) is found too, and its twin that fits is not
        let long = "Show Claude's status problems"
        let need = (long as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5)]).width
        let hair = cutLabels(Text(long).font(.system(size: 12.5)).lineLimit(1).frame(width: need - 2, alignment: .leading)
            .cutLabelWatch(long, font: .system(size: 12.5)), width: 300, face: face)
        expect(!hair.isEmpty, "a label cut by two points is reported, \(face.rawValue)")
        let fits = cutLabels(Text(long).font(.system(size: 12.5)).lineLimit(1).frame(width: need + 2, alignment: .leading)
            .cutLabelWatch(long, font: .system(size: 12.5)), width: 300, face: face)
        expect(fits.isEmpty, "a label offered two points more than it needs is not reported, \(face.rawValue)")
    }
    return ok
}

MainActor.assumeIsolated { gallery() }
let cutOk = MainActor.assumeIsolated { cutCheck() }
print("done")
exit(cutOk ? 0 : 1)
