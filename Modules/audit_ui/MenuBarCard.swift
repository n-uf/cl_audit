// audit_ui · Settings ▸ a profile ▸ Menu bar. The icon itself is drawn by the app (Sources/MenuBarItems.swift, MenuBarGlyph), which hands in
// its pictures; what the choices mean and what changing one does are the app's too (Sources/MenuBar.swift).
import AppKit
import CLUI
import SwiftUI

/// A choice of a look, shown as a picture: its words, and what it means on pointing at it.
public struct LookOption: Equatable, Identifiable {
    public let id: String, title: String, help: String
    public init(id: String, title: String, help: String = "") { self.id = id; self.title = title; self.help = help }
}

/// How the icon looks: each choice an id of the options beside it (MenuBarCardValue).
public struct MenuBarChoices: Equatable {
    public var style: String, colours: String, whenFull: String
    /// The profile's label before its icon.
    public var label: Bool
    public init(style: String, colours: String, whenFull: String, label: Bool) { self.style = style; self.colours = colours; self.whenFull = whenFull; self.label = label }
}

public struct MenuBarCardValue: Equatable {
    public var on: Bool
    public var look: MenuBarChoices
    public var styles: [LookOption], colours: [LookOption], whenFulls: [LookOption]
    /// The one choice of When full there is with these colours (a full limit can't turn crimson in the system's); nil: any.
    public var countdownOnly: String?
    /// What the card says about the icon and its menu: a Claude profile's unless another is given.
    public var info: String
    public static let claudeInfo = "An icon for this profile in the menu bar, like its Dock icon: drawn by the cl_audit agent, so it works with or without the Dock icon. Its menu has the limits, Open Claude window, Refresh now and Profile settings. The icons stand in the order of the profiles in Settings, left to right, and that order wins over a ⌘-drag in the menu bar."
    public init(on: Bool, look: MenuBarChoices, styles: [LookOption], colours: [LookOption], whenFulls: [LookOption], countdownOnly: String?,
                info: String = MenuBarCardValue.claudeInfo) {
        self.on = on; self.look = look; self.styles = styles; self.colours = colours; self.whenFulls = whenFulls; self.countdownOnly = countdownOnly
        self.info = info
    }
}

/// A profile's settings ▸ Menu bar, in the one pattern of every card: its switch first (off, the card folds to it),
/// Style and Colours as tiles drawn the way your menu bar is now, Label and When full as segments, and the preview
/// strip at the foot, from "no numbers" to "full".
public struct MenuBarCard: View {
    /// The Mac's look now (the menu bar follows it), told again when it or the accent colour changes.
    @StateObject private var owner: LiveOwner
    let value: MenuBarCardValue
    let dark: (LiveOwner) -> Bool
    /// The icon in a look at these levels, on a dark or light bar.
    let glyph: (_ look: MenuBarChoices, _ five: Double?, _ week: Double?, _ full: String?, _ dark: Bool) -> NSImage
    let setOn: (Bool) -> Void
    let progress: (_ on: Bool, _ since: Date) -> SwitchProgress
    let choose: (MenuBarChoices) -> Void

    public init(owner: @autoclosure @escaping () -> LiveOwner, value: MenuBarCardValue, dark: @escaping (LiveOwner) -> Bool,
                glyph: @escaping (_ look: MenuBarChoices, _ five: Double?, _ week: Double?, _ full: String?, _ dark: Bool) -> NSImage,
                setOn: @escaping (Bool) -> Void, progress: @escaping (_ on: Bool, _ since: Date) -> SwitchProgress, choose: @escaping (MenuBarChoices) -> Void) {
        self._owner = StateObject(wrappedValue: owner()); self.value = value; self.dark = dark; self.glyph = glyph
        self.setOn = setOn; self.progress = progress; self.choose = choose
    }

    nonisolated static let title = "Menu bar"

    /// The previews: the profile as its limits fill up.
    static let lane: [(title: String, five: Double?, week: Double?, full: String?)] =
        [("no numbers yet", nil, nil, nil), ("plenty left", 12, 20, nil), ("half used", 55, 48, nil),
         ("at limit", 88, 72, nil), ("full", 100, 64, "1h 42m")]

    private var look: MenuBarChoices { value.look }
    private func set(_ change: (inout MenuBarChoices) -> Void) {
        var l = look; change(&l)
        withAnimation(.easeOut(duration: 0.12)) { choose(l) }
    }

    /// A piece of menu bar with the icon on it.
    /// shrink: the preview strip, five side by side, may scale the icon down (never up) to fit its column; with a label
    /// or a countdown they're wider than a column's fifth.
    private func bar(_ img: NSImage, dark: Bool, shrink: Bool = false) -> some View {
        Group {
            if shrink {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: img.size.width, maxHeight: img.size.height)
            } else {
                Image(nsImage: img).fixedSize()
            }
        }
            .padding(.horizontal, shrink ? 4 : 7).frame(maxWidth: shrink ? .infinity : nil).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(dark ? Color(white: 0.13) : Color(white: 0.93)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(dark ? Color.white.opacity(0.09) : Color.black.opacity(0.12)))
    }

    enum LabelChoice: String, Identifiable { case none, label; var id: String { rawValue } }

    /// A look with one choice changed, drawn at sample levels in your menu bar: a tile's picture.
    private func tilePicture(_ dark: Bool, _ change: (inout MenuBarChoices) -> Void) -> AnyView {
        var l = look; change(&l)
        return AnyView(bar(glyph(l, 55, 77, nil, dark), dark: dark, shrink: true))
    }

    public var body: some View {
        let dark = self.dark(owner)
        SCard(title: Self.title, info: value.info) {
            SRow(label: "In the menu bar", info: "On: an icon for this profile in the menu bar. Off: none; the usage is read either way.", first: true) {
                SSwitch(isOn: Binding(get: { value.on }, set: { setOn($0) }), on: "shows the usage", off: "no icon",
                        progress: progress)
            }
            if value.on {
                SRow(label: "Style", info: "How the icon draws the usage: two bars (the 5-hour limit over the week), a ring (the week outside, the 5-hour limit inside), with or without the fuller limit as a number, or just numbers.", stacked: true) {
                    TileGrid(tiles: value.styles.map { st in
                        .init(id: st.id, title: st.title, help: st.help, picture: tilePicture(dark) { $0.style = st.id })
                    }, selected: look.style, minWidth: 96, pictureHeight: 24) { st in set { $0.style = st } }
                }
                SRow(label: "Colours", info: "Levels: green, amber, red, then crimson from 95 % as the limits fill up. System: the menu bar's own colour, like Apple's icons (a full limit shows by its countdown, as macOS doesn't colour these icons). Accent: your Mac's accent colour, following it when it changes. Profile colour: this profile's colour.", stacked: true) {
                    TileGrid(tiles: value.colours.map { c in
                        .init(id: c.id, title: c.title, help: c.help, picture: tilePicture(dark) { $0.colours = c.id })
                    }, selected: look.colours, minWidth: 96, pictureHeight: 24) { c in set { $0.colours = c } }
                }
                SRow(label: "Label", info: "The profile's label before its icon (\"MAIN\"), or none.") {
                    SSegments(options: [LabelChoice.none, .label],
                              selection: Binding(get: { look.label ? .label : .none }, set: { v in set { $0.label = v == .label } }),
                              title: { $0 == .label ? "Profile label" : "None" })
                }
                SRow(label: "When full", info: "While a full limit holds the profile back: its countdown beside the icon (\"1h 42m\"), or the icon in crimson only. With the System colours it's always the countdown.") {
                    SSegments(options: value.whenFulls.map(\.id),
                              selection: Binding(get: { value.countdownOnly ?? look.whenFull }, set: { v in set { $0.whenFull = v } }),
                              enabled: { value.countdownOnly == nil || $0 == value.countdownOnly }, title: { id in value.whenFulls.first { $0.id == id }?.title ?? "" })
                }
                if value.countdownOnly != nil { SRowLine(text: "System colours can't turn crimson: a full limit shows its countdown.") }
                PreviewStrip(caption: "your menu bar (\(dark ? "dark" : "light")), then as the limit fills up",
                             items: Self.lane.map { s in
                                 .init(title: s.title, picture: AnyView(bar(glyph(look, s.five, s.week, s.full, dark), dark: dark, shrink: true)))
                             })
            }
        }
    }
}
