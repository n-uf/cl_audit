// Settings parts: the shared pieces of every settings page (tiles, cards, rows, fields, switches, segments, the columns),
// gathered unchanged out of Settings.swift and SettingsLayout.swift (L2 of the shared UI design). The look only, like
// Faces.swift.

import AppKit
import SwiftUI

/// A tile in the profile strip: a wide key; the chosen one latched down with its strip lit.
public struct TileKey<Content: View>: View {
    public let selected: Bool
    public var leading: CGFloat = 12
    public var trailing: CGFloat = 12
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    public init(selected: Bool, leading: CGFloat = 12, trailing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.selected = selected; self.leading = leading; self.trailing = trailing; self.content = content()
    }

    public var body: some View {
        content
            .foregroundStyle(face.legend)
            .shadow(color: face.legendShadow, radius: 0, y: face.legendShadowY)
            .padding(.leading, leading).padding(.trailing, trailing)
            .frame(minHeight: 42)
            .background(RaisedShape(finish: selected ? face.keyDown : face.key, radius: 4, pressed: selected))
            .overlay { if selected { LampStrip() } }
            .contentShape(Rectangle())
    }
}

/// A tile's two lines: its name in spaced capitals and a quieter line under it.
public struct TileText: View {
    public let title: String
    public let sub: String
    /// A light before the name (the app's: a profile's ProfileLED); nil for none (the General and New profile tiles).
    public var lamp: AnyView? = nil
    public init(title: String, sub: String, lamp: AnyView? = nil) {
        self.title = title; self.sub = sub; self.lamp = lamp
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let lamp { lamp }
                Text(title).font(.system(size: 10.5, weight: .bold)).tracking(1).textCase(.uppercase).lineLimit(1)
            }
            Text(sub).font(.system(size: 10.5)).opacity(0.65).lineLimit(1)
        }
        .fixedSize()
    }
}

// MARK: - Cards and rows

/// A settings card: a raised module with a printed label, an engraved rule after it, and its rows. An empty title
/// leaves the label out (a page whose heading names it already), and its `info` with it; `line`: one plain sentence under
/// the label, in place of an (i). With `top:` set (a band from the card's top edge, the header inside it), `line` is
/// ignored and the header is drawn as given, an empty title too.
public struct SCard<Content: View>: View {
    public let title: String
    public var info: String? = nil
    public var line: String? = nil
    /// An amber band at the top of the card (the split's, Settings ▸ Accounts): it starts at the card's top edge, inside
    /// its rounded corners, edge to edge, and holds the card's header (its hairline tinted amber, the one line) and then
    /// `top`; what it holds keeps the card's own padding.
    public var top: AnyView? = nil
    @ViewBuilder let content: Content
    @Environment(\.face) private var face
    /// The widest label (with its (i)) among the rows below: their label column (SRow).
    @State private var labelNeed: CGFloat = 0

    public init(title: String, info: String? = nil, line: String? = nil, top: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.info = info; self.line = line; self.top = top; self.content = content()
    }

    /// The rows, sharing one label column.
    private var rows: some View {
        VStack(spacing: 0) { content }
            .environment(\.labelColumnNeed, labelNeed)
            .onPreferenceChange(LabelNeedKey.self) { if $0 != labelNeed { labelNeed = $0 } }
            .transformPreference(LabelNeedKey.self) { $0 = 0 }       // an outer card never sees this card's widest label
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let top {
                VStack(alignment: .leading, spacing: 8) { SectionHeader(title: title, info: info, inBand: true); top }
                    .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TopBandFill(radius: face.moduleRadius))
                rows.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if !title.isEmpty { SectionHeader(title: title, info: info, tight: line != nil) }
                    if let line {
                        Text(line).font(.system(size: 11.5)).foregroundStyle(face.muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
                    }
                    rows
                }
                .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }
}

/// A section's header in a card: the printed title, its (i) and the hairline after it, the section's one line (the row
/// under it starts with no separator of its own: SRow `first`). Inside the split's amber band the title is a light amber
/// and the hairline one amber line, not the engraved pair.
struct SectionHeader: View {
    let title: String
    var info: String? = nil
    var inBand = false
    /// No space under the line: a sentence follows it (SCard `line`).
    var tight = false
    @Environment(\.face) private var face

    var body: some View {
        HStack(spacing: 8) {
            if inBand {
                Text(title).font(.system(size: 9.5, weight: .semibold)).tracking(9.5 * 0.16).textCase(.uppercase)
                    .foregroundStyle(face.light ? Color.hex(0x8a4b00) : Color.hex(0xffe3b0)).lineLimit(1).fixedSize()
            } else {
                Printed(text: title)
            }
            if let info { InfoDot(text: info) }
            if inBand {
                Rectangle().fill(SplitAmber.base.opacity(face.light ? 0.45 : 0.25)).frame(minWidth: 12).frame(height: 1)
            } else {
                EngravedRule(dark: face.light ? .black(0.28) : nil).frame(minWidth: 12)
            }
        }
        .padding(.bottom, inBand ? 2 : tight ? 0 : 4)
    }
}

/// A settings row: the label in a fixed column and the control right after it (never pushed to the card's
/// far edge), or, for wide controls, the label above the control.
extension VerticalAlignment {
    private enum RowLine: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    /// The line a settings row's label lines up with: the middle of its control, or a field's own line when the field
    /// has a message under it.
    public static let rowLine = VerticalAlignment(RowLine.self)
}

/// A settings label is never cut (operator's rule, 2026-12-13). In a card the labels share one column: as wide as the
/// widest label with its (i), never narrower than `labelWidth` and never wider than `labelShare` of the row (but still
/// `labelWidth`). A label wider than that wraps onto a second line, the (i) beside it; the control stays level with its
/// `rowLine`. A row narrower than `autoStackBelow`, or a control that can't get as narrow as the room beside the label
/// (segments, a fixed-width field), puts the control under the label, as `stacked` does.
public struct SRow<Control: View>: View {
    public let label: String
    public var info: String? = nil
    public var first = false
    public var stacked = false
    public var picture: AnyView? = nil        // a small illustration inside the (i)
    @ViewBuilder let control: Control
    @Environment(\.face) private var face
    @Environment(\.labelColumnNeed) private var need

    public init(label: String, info: String? = nil, first: Bool = false, stacked: Bool = false, picture: AnyView? = nil,
                @ViewBuilder control: () -> Control) {
        self.label = label; self.info = info; self.first = first; self.stacked = stacked; self.picture = picture
        self.control = control()
    }

    /// The label column's least width (what "Usage in the Dock" with its (i) needs); a card's column grows past it for a longer label.
    public static var labelWidth: CGFloat { RowMetrics.minColumn }
    /// The most of a row's width the label column takes, past `labelWidth`: a longer label wraps.
    public static var labelShare: CGFloat { RowMetrics.share }
    /// A row narrower than this puts its control under the label.
    public static var autoStackBelow: CGFloat { RowMetrics.narrow }
    /// A card with long values (accounts, paths, the address row) narrower than this stacks its rows, so they show
    /// whole: New profile's Claude Code card and Settings ▸ a profile ▸ Claude Code (one rule for both).
    public static var stackBelow: CGFloat { 480 }

    public var body: some View {
        VStack(spacing: 0) {
            if !first { EngravedRule() }
            if stacked {
                VStack(alignment: .leading, spacing: 6) { watchedTitle; control }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabelRowLayout(need: need) {
                    watchedTitle
                    control
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(alignment: .topLeading) { natural }
            }
        }
    }

    private static var labelFont: Font { .system(size: 12.5) }

    private var title: some View {
        HStack(spacing: 5) {
            Text(label).font(Self.labelFont).foregroundStyle(face.soft)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if let info { InfoDot(text: info, picture: picture) }
        }
    }

    /// The label and its (i), as wide as the column it is offered (so the watch measures the width the label was given, not its
    /// own); the (i) still follows the words.
    private var watchedTitle: some View {
        title.frame(maxWidth: .infinity, alignment: .leading)
            .cutLabelWatch(label, font: Self.labelFont, reserve: info == nil ? 0 : Self.infoWidth)
    }
    private static var infoWidth: CGFloat { 5 + 16 }

    /// What the label needs on one line, with its (i): measured by a hidden copy and handed to the card (LabelNeedKey), rounded
    /// up a point so a 1x display can't wrap the last word.
    private var natural: some View {
        HStack(spacing: 5) {
            Text(label).font(Self.labelFont).fixedSize()
            if info != nil { Color.clear.frame(width: 16, height: 16) }
        }
        .background(GeometryReader { g in Color.clear.preference(key: LabelNeedKey.self, value: g.size.width.rounded(.up) + 1) })
        .hidden()
    }
}

enum RowMetrics {
    static let minColumn: CGFloat = 146
    static let share: CGFloat = 0.5
    static let narrow: CGFloat = 250
    static let gap: CGFloat = 10
    static let stackedGap: CGFloat = 6
}

/// The widest label (with its (i)) among a card's rows, on one line: SCard keeps the largest and hands it to its rows.
struct LabelNeedKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
private struct LabelColumnNeedKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    var labelColumnNeed: CGFloat {
        get { self[LabelColumnNeedKey.self] }
        set { self[LabelColumnNeedKey.self] = newValue }
    }
}

/// One settings row, laid out: the label (first subview) in the shared column and the control (second) after it, level on
/// the control's `rowLine`; or, in a narrow row, the control under the label.
struct LabelRowLayout: Layout {
    var need: CGFloat

    /// The label column's width in a row `width` wide.
    func column(_ width: CGFloat) -> CGFloat {
        min(max(RowMetrics.minColumn, need), max(RowMetrics.minColumn, width * RowMetrics.share))
    }

    /// Where everything goes for one width: measured once, kept in the layout's cache for the pass's other calls.
    struct Plan {
        var label: CGSize; var control: CGSize; var labelY: CGFloat; var controlY: CGFloat; var height: CGFloat
        var column: CGFloat; var controlWidth: CGFloat?; var stacked: Bool
    }
    struct Cache { var width: CGFloat?; var plan: Plan? }
    func makeCache(subviews: Subviews) -> Cache { Cache(width: nil, plan: nil) }

    /// An unspecified or infinite offer is the same thing: the row at its natural width.
    private func finite(_ w: CGFloat?) -> CGFloat? { w.flatMap { $0.isFinite ? $0 : nil } }

    private func plan(width offered: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> Plan {
        let w = finite(offered)
        if let p = cache.plan, cache.width == w { return p }
        let p = measure(width: w, subviews)
        cache.width = w; cache.plan = p
        return p
    }

    /// The control under the label, both the row's width.
    private func stackedPlan(width w: CGFloat, _ subviews: Subviews) -> Plan {
        let proposal = ProposedViewSize(width: w, height: nil)
        let l = subviews[0].sizeThatFits(proposal), c = subviews[1].sizeThatFits(proposal)
        let g = RowMetrics.stackedGap
        return Plan(label: l, control: c, labelY: g, controlY: g + l.height + g, height: g + l.height + g + c.height + g,
                    column: w, controlWidth: w, stacked: true)
    }

    private func measure(width w: CGFloat?, _ subviews: Subviews) -> Plan {
        if let w, w < RowMetrics.narrow { return stackedPlan(width: w, subviews) }
        let col = column(w ?? .infinity)
        let cw = w.map { max(0, $0 - col - RowMetrics.gap) }
        // a control that can't get narrower than the room beside the label (segments, a fixed field) goes under it, whole
        if let cw, subviews[1].sizeThatFits(ProposedViewSize(width: 0, height: nil)).width > cw + 0.5 {
            return stackedPlan(width: w!, subviews)
        }
        let proposal = ProposedViewSize(width: cw, height: nil)
        let l = subviews[0].sizeThatFits(ProposedViewSize(width: col, height: nil))
        let c = subviews[1].sizeThatFits(proposal)
        let line = subviews[1].dimensions(in: proposal)[.rowLine]      // the control's line; the label's middle goes on it
        let labelTop = line - l.height / 2
        let top = min(0, labelTop)
        let bottom = max(c.height, labelTop + l.height)
        return Plan(label: l, control: c, labelY: labelTop - top, controlY: -top, height: bottom - top,
                    column: col, controlWidth: cw, stacked: false)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let p = plan(width: proposal.width, subviews, &cache)
        if let w = finite(proposal.width) { return CGSize(width: w, height: p.height) }
        return CGSize(width: p.column + RowMetrics.gap + p.control.width, height: p.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard subviews.count == 2 else { return }
        let p = plan(width: bounds.width, subviews, &cache)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + p.labelY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: p.column, height: p.label.height))
        let x = p.stacked ? bounds.minX : bounds.minX + p.column + RowMetrics.gap
        subviews[1].place(at: CGPoint(x: x, y: bounds.minY + p.controlY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: p.controlWidth, height: p.control.height))
    }
}

// MARK: - Finding a cut label

/// A settings label drawn so that part of it can't be read: a line lost (a one-line limit, too little height) or a word broken
/// across lines. Nothing here is ever drawn; it is reported through `CutLabelsKey` for a check to read.
public struct CutLabel: Hashable, CustomStringConvertible {
    public let label: String
    /// The width the label was given.
    public let width: CGFloat
    public let reason: String
    public var description: String { "\"\(label)\" at \(Int(width.rounded())) pt: \(reason)" }
}

/// Every cut label below a view (see `View.cutLabelWatch`, `View.collectingCutLabels`).
public struct CutLabelsKey: PreferenceKey {
    public static let defaultValue: [CutLabel] = []
    public static func reduce(value: inout [CutLabel], nextValue: () -> [CutLabel]) { value += nextValue() }
}

private struct ReportsCutLabelsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// A check sets it (`View.collectingCutLabels`) so labels measure themselves; off in the apps, where nothing is measured.
    public var reportsCutLabels: Bool {
        get { self[ReportsCutLabelsKey.self] }
        set { self[ReportsCutLabelsKey.self] = newValue }
    }
}

private struct CutLabelWatch: ViewModifier {
    let text: String
    let font: Font
    let reserve: CGFloat
    @Environment(\.reportsCutLabels) private var on
    /// Only floating-point noise: the hidden copies are laid out in exactly the width the label was offered.
    private static var noise: CGFloat { 0.01 }

    func body(content: Content) -> some View {
        if on { content.background(probe) } else { content }
    }

    /// Hidden copies of the label, measured against the view they sit behind, which is as wide as the label was offered (less
    /// `reserve`, what shares the width: an (i)): the label in that width with no line limit (taller than the view: a line is lost)
    /// and each word on one line (wider than that width: a word is broken).
    private var probe: some View {
        GeometryReader { g in
            let offered = max(1, g.size.width - reserve)
            ZStack(alignment: .topLeading) {
                Text(text).font(font).frame(width: offered, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { h in
                        Color.clear.preference(key: CutLabelsKey.self, value: h.size.height > g.size.height + 0.5
                            ? [CutLabel(label: text, width: offered, reason: "a line is lost")] : [])
                    })
                ForEach(Array(Set(text.split(separator: " ").map(String.init))), id: \.self) { word in
                    Text(word).font(font).fixedSize()
                        .background(GeometryReader { w in
                            Color.clear.preference(key: CutLabelsKey.self, value: w.size.width > offered + Self.noise
                                ? [CutLabel(label: text, width: offered, reason: "the word \"\(word)\" is broken")] : [])
                        })
                }
            }
            .hidden()
        }
    }
}

extension View {
    /// Reports (through `CutLabelsKey`, only while `reportsCutLabels` is on) when this view, a label of `text` in `font`, is
    /// drawn so that part of the text can't be read. Put it on a view as wide as the label was offered (the label's frame, or a
    /// `frame(maxWidth: .infinity, alignment: .leading)` round it), not on the text alone, whose own width is already tight;
    /// `reserve` is the width of what shares that view with the text (an (i) and its gap).
    public func cutLabelWatch(_ text: String, font: Font, reserve: CGFloat = 0) -> some View {
        modifier(CutLabelWatch(text: text, font: font, reserve: reserve))
    }

    /// For a check: turns `reportsCutLabels` on below this view and hands `report` every cut label drawn in it, each time they change.
    public func collectingCutLabels(_ report: @escaping ([CutLabel]) -> Void) -> some View {
        environment(\.reportsCutLabels, true).onPreferenceChange(CutLabelsKey.self, perform: report)
    }
}

/// Hands its content the width of the settings column it's in (SettingsColumns sets it), read where the card is drawn:
/// a card built by a page above the columns can't read the column's environment itself.
public struct InSettingsColumn<Content: View>: View {
    @Environment(\.settingsColumnWidth) private var width
    @ViewBuilder let content: (CGFloat) -> Content
    public init(@ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.content = content
    }
    public var body: some View { content(width) }
}

/// A small text field for settings rows (name, icon label), on an engraved line. Without `commit` every keystroke
/// goes straight to `text`. With it, the edit is kept here until Return or leaving the field, then handed to
/// `commit`, which saves it or returns why it can't; Esc puts the old text back. While an edit isn't saved the line
/// turns into an amber hairline with "Return saves · Esc undoes" under it (the caps clickable), like a validation message;
/// red with the reason when it can't be saved.
public struct SField: View {
    public let placeholder: String
    @Binding public var text: String
    public var width: CGFloat? = 180           // nil: as wide as the value column, so its right edge lines up with the pop-ups
    public var mono = false
    public var transform: (String) -> String = { $0 }
    public var commit: ((String) -> String?)? = nil
    public var cancel: (() -> Void)? = nil
    @State private var draft: String?
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.face) private var face

    public init(placeholder: String, text: Binding<String>, width: CGFloat? = 180, mono: Bool = false,
                transform: @escaping (String) -> String = { $0 }, commit: ((String) -> String?)? = nil, cancel: (() -> Void)? = nil) {
        self.placeholder = placeholder; self._text = text; self.width = width; self.mono = mono
        self.transform = transform; self.commit = commit; self.cancel = cancel
    }

    /// Typed but not saved yet.
    private var pending: Bool { commit != nil && draft != nil && draft != text }
    private var lineColor: Color? { problem != nil ? face.danger : pending ? face.caution : nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField(placeholder, text: Binding(get: { draft ?? text }, set: { v in
                if commit == nil { text = transform(v) } else { draft = transform(v); problem = nil }
            }))
                .textFieldStyle(.plain).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(face.text)
                .focused($focused)
                .onSubmit(finish)
                .onExitCommand(perform: undo)
                .onChange(of: focused) { f in if !f { finish() } }
                .onDisappear(perform: finish)       // leaving the page counts as clicking elsewhere, for this field's profile
                .padding(.vertical, 3)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Rectangle().fill(lineColor ?? (face.light ? Color.black(0.35) : Color.black(0.5))).frame(height: 1)
                        Rectangle().fill(face.light ? Color.white(0.6) : Color.white(0.04)).frame(height: 1)
                    }
                    .offset(y: 2)
                }
                .frame(width: width)
                .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }   // the label stays level with the text
            if let problem {
                Text(problem).font(.system(size: 10.5)).foregroundStyle(face.danger).fixedSize().padding(.top, 2)
            } else if pending {
                HStack(spacing: 4) {
                    KeyCap(text: "Return", color: face.caution, help: "Save it") { finish(); focused = true }
                    Text("saves ·")
                    KeyCap(text: "Esc", color: face.caution, help: "Put the saved text back") { undo(); focused = true }
                    Text("undoes")
                }
                .font(.system(size: 10.5)).foregroundStyle(face.caution).fixedSize().padding(.top, 2)
            }
        }
        .help(problem ?? (commit != nil ? "Return or click elsewhere saves it; Esc puts it back" : ""))
    }

    private func undo() { draft = nil; problem = nil; cancel?() }

    private func finish() {
        guard let commit, let d = draft else { return }
        if d == text { draft = nil; problem = nil; return }
        if let p = commit(d) { problem = p } else { draft = nil; problem = nil }
    }
}

/// A key named in a hint ("Return", "Esc"), drawn as a small key cap in the hint's colour; clicking it does what the
/// key does. It never takes the focus, so clicking it isn't "clicking elsewhere" for the field.
struct KeyCap: View {
    let text: String
    let color: Color
    var help = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(color.opacity(hover ? 0.24 : 0.12)))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(hover ? 1 : 0.55), lineWidth: 0.75))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// The (i) next to a setting: click it for a short explanation in a popover (hover shows it too).
public struct InfoDot: View {
    public let text: String
    public var picture: AnyView? = nil
    @State private var open = false
    @State private var hover = false

    public init(text: String, picture: AnyView? = nil) {
        self.text = text; self.picture = picture
    }

    public var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: open ? "info.circle.fill" : "info.circle")
                .font(.system(size: 10.5))
                .foregroundStyle(hover || open ? Color.secondary : Color.secondary.opacity(0.6))
                .frame(width: 16, height: 16)          // a bigger target than the glyph
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(text)
        .accessibilityLabel("About this setting")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 9) {
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if let picture { picture }
            }
            .frame(width: 260, alignment: .leading).padding(12)
        }
    }
}

/// The one stepper: − and + keys round a display window that is as wide as the widest value the row can show
/// (`values`), so the keys stay put as the value changes, and line up across rows handed the same set. The same gap on
/// both sides of the display; it sits at the start of the value column like every control there.
public struct ValueStepper: View {
    public let text: String
    /// Every value the row can show (or several rows' together, to line their keys up): the display fits the widest.
    public let values: [String]
    public let down: () -> Void
    public let up: () -> Void

    public init(text: String, values: [String], down: @escaping () -> Void, up: @escaping () -> Void) {
        self.text = text; self.values = values; self.down = down; self.up = up
    }

    static let gap: CGFloat = 6

    /// The value the display is sized for: the longest (the display's type is monospaced, so the longest is the widest).
    static func widest(_ values: [String]) -> String { values.max { $0.count < $1.count } ?? "" }

    public var body: some View {
        HStack(spacing: Self.gap) {
            Button(action: down) { Image(systemName: "minus").font(.system(size: 9, weight: .bold)).frame(width: 8) }
                .accessibilityLabel("Less")
            // sized by the widest value (hidden), the value drawn over it at that width
            DisplayWindow(text: Self.widest(values + [text])).hidden()
                .overlay(alignment: .leading) { DisplayWindow(text: text, fill: true) }
            Button(action: up) { Image(systemName: "plus").font(.system(size: 9, weight: .bold)).frame(width: 8) }
                .accessibilityLabel("More")
        }
        .buttonStyle(PillButtonStyle(tint: nil, compact: true))
    }
}

/// Settings cards in groups, a group per column, in reading order: as many columns as fit (each 340–460 pt,
/// never stretched). When there are fewer columns than groups, the later groups stack in the last column, or, for
/// two columns, the `two` arrangement when one is given; with one column everything follows in order. Extra width
/// stays empty rather than widening cards.
/// A printed label at the top of a settings column: what its cards are about ("How usage looks").
public struct ColumnHead: View {
    public let text: String
    @Environment(\.face) private var face
    public init(text: String) {
        self.text = text
    }
    public var body: some View {
        Text(text).font(.system(size: 9.5, weight: .bold)).tracking(1.6).textCase(.uppercase)
            .foregroundStyle(face.active ? FaceTheme.led.opacity(face.light ? 1 : 0.9) : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)          // whole, on a second line if it must: never cut or shrunk
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4).padding(.top, 2).padding(.bottom, -3)
    }
}

public struct SettingsColumns: View {
    public let width: CGFloat
    public let groups: [[AnyView]]
    public var two: [[AnyView]]? = nil

    public init(width: CGFloat, groups: [[AnyView]], two: [[AnyView]]? = nil) {
        self.width = width; self.groups = groups; self.two = two
    }

    static let minColumn: CGFloat = 340
    static let maxColumn: CGFloat = 460
    public static let spacing: CGFloat = 10

    public var body: some View {
        // as many columns as fit, never more than there are groups: the width is shared by the columns in use, so cards
        // grow to 460 pt as the window widens instead of dropping back to 340 when a fourth column would fit
        let n = min(groups.count, max(1, Int(((width + Self.spacing) / (Self.minColumn + Self.spacing)).rounded(.down))))
        let w = min(Self.maxColumn, (width - CGFloat(n - 1) * Self.spacing) / CGFloat(n))
        let cols: [[AnyView]] = n >= groups.count ? groups
            : n == 1 ? [groups.flatMap { $0 }]
            : n == 2 && two != nil ? two!
            : Array(groups.prefix(n - 1)) + [groups.dropFirst(n - 1).flatMap { $0 }]
        HStack(alignment: .top, spacing: Self.spacing) {
            ForEach(cols.indices, id: \.self) { i in
                VStack(spacing: Self.spacing) {
                    ForEach(cols[i].indices, id: \.self) { j in cols[i][j] }
                }
                .frame(width: w)
                .fixedSize(horizontal: false, vertical: true)    // each card keeps its own height
                .environment(\.settingsColumnWidth, w)           // cards with long values stack below SRow.stackBelow
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// The width of the settings column a card is in (SettingsColumns sets it; outside one it's unlimited).
private struct SettingsColumnWidthKey: EnvironmentKey { static let defaultValue: CGFloat = .infinity }
extension EnvironmentValues {
    public var settingsColumnWidth: CGFloat {
        get { self[SettingsColumnWidthKey.self] }
        set { self[SettingsColumnWidthKey.self] = newValue }
    }
}

/// How far a slow switch's change has got: still under way, really done, or failed (why, in one short sentence).
public enum SwitchProgress: Equatable { case working, done, failed(String) }

/// On/off: the lamp switch (LEDSwitchKey), then a few words that follow the state ("shown and alerted" / "left out");
/// no words when both are empty (a label already beside it). Every on/off in cl_audit is this switch. A change shows
/// while it's under way: the LED pulses green turning on, red turning off, and the words say "turning on…" /
/// "turning off…"; clicks wait until it's done. An instant setting pulses once, briefly, as a confirmation. A slow
/// one (`progress`: an app installed or removed, an icon the agent puts up) pulses until the work is really done; if
/// it fails, two red blinks, the switch goes back, and one grey line under it says why.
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
    @State private var why: String?             // the last change failed: why, under the switch
    @Environment(\.face) private var face
    @Environment(\.isEnabled) private var enabled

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
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                // a Toggle, so VoiceOver has a switch; its clicks go through flip()
                Toggle("", isOn: Binding(get: { isOn }, set: { _ in flip() }))
                    .toggleStyle(LEDSwitchStyle(pulse: changingTo.map(FaceTheme.changing(to:)), failing: blinking))
                    .labelsHidden()
                if !(on.isEmpty && off.isEmpty) { words }
            }
            if let reason { Text(reason).font(.system(size: 11)).foregroundStyle(face.muted).lineLimit(1).help(reason) }
        }
        .alignmentGuide(.rowLine) { _ in 11 }          // the middle of the key, with or without the line under it
        .task(id: target) { await follow() }
    }

    @ViewBuilder private var words: some View {
        if let t = changingTo {
            word(t ? "turning on…" : "turning off…")
        } else if isOn, let onShort {
            ViewThatFits(in: .horizontal) { word(on).fixedSize(); word(onShort) }
        } else if !(isOn ? on : off).isEmpty {
            word(isOn ? on : off)
        }
    }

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

/// Two or three short choices beside a row's label: segments in a recessed track, the chosen one raised.
public struct SSegments<Value: Hashable>: View {
    public let options: [Value]
    @Binding public var selection: Value
    public var enabled: (Value) -> Bool = { _ in true }
    public let title: (Value) -> String

    public init(options: [Value], selection: Binding<Value>, enabled: @escaping (Value) -> Bool = { _ in true },
                title: @escaping (Value) -> String) {
        self.options = options; self._selection = selection; self.enabled = enabled; self.title = title
    }

    public var body: some View {
        PillPicker(options: options, selection: Binding(get: { selection }, set: { if enabled($0) { selection = $0 } }),
                   compact: true, fill: true, title: title)
            .frame(maxWidth: .infinity)
            .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }
}

/// At most one grey line under a row, the card's width: what the current choice means.
public struct SRowLine: View {
    public let text: String
    public var color: Color? = nil
    @Environment(\.face) private var face

    public init(text: String, color: Color? = nil) {
        self.text = text; self.color = color
    }

    public var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
    }
}

