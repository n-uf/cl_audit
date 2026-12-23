// audit_ui · the Dashboard's capacity card (docs/design/capacity-widget-sketch.html, "The Dashboard"): how much is left across every
// account, the timeline, what you use, and one row per account with what it adds. It is the same card in the three places that take
// the whole card (top of the Dashboard, first card, above the usage history) and in the top panel's pop-up; narrow, the account rows go
// under the timeline. It draws the value the app hands in (`Feed<CapacityCardValue>`) and works nothing out; when there is nothing to
// add up it says so in words, never as a number.
import AddressPrivacy
import CLUI
import ProfileCore
import SwiftUI

/// Whether a name in the list is on show now (a hidden address a click has shown): its row lets it take the bar's room while it is.
private struct CapacityNameShownKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// A profile's name in a row: a blurred stand-in while it is an address and addresses are hidden (a click shows it), else plain text.
/// Its tooltip is the whole name, whenever the name may be read (not hidden, or shown by a click): a name cut at the column can be read
/// there. A hidden address has none, and nothing of it is anywhere but under the blur.
/// (`seen` follows the same clicks and the pointer's leaving as the kit's own reveal does, to tell the row that the address is on show:
/// the kit's view keeps its state to itself)
struct CapacityName: View {
    let name: String
    let hides: Bool
    var size: CGFloat = 12.5
    @Environment(\.capacityPrivacy) private var privacy

    var body: some View {
        if hides {
            // (no setting handed in, as in the billing panel: the kit's view alone)
            if let privacy { CapacityHiddenName(name: name, size: size, privacy: privacy) } else { BlurredAddress(address: name, size: size, reserve: false) }
        } else {
            Text(verbatim: name).lineLimit(1).truncationMode(.tail).help(name)
        }
    }
}

/// A name that is an address: the kit's blurred view, and, beside it, whether it is on show (see CapacityName).
private struct CapacityHiddenName: View {
    let name: String
    let size: CGFloat
    @ObservedObject var privacy: AddressPrivacy
    @State private var seen = AddressRevealGate()

    var body: some View {
        let shown = privacy.blur && seen.isOn(at: privacy.hoverEnded)
        BlurredAddress(address: name, size: size, reserve: false)
            // (a click counts only while the blur is on, as the kit's own view takes clicks only then; any change of the setting
            // starts the gate over, as the kit's does, so a click made while addresses were shown never reveals one once hidden)
            .simultaneousGesture(TapGesture().onEnded { if privacy.blur { seen.click() } })
            .onHover { inside in if !inside { seen.pointerLeft() } }
            .onChange(of: privacy.hoverEnded) { seen.sync($0) }
            .onChange(of: privacy.blur) { _ in seen.reset() }
            .onChange(of: name) { _ in seen.reset() }
            .onDisappear { seen.reset() }
            .help(shown || !privacy.blur ? name : "")
            // (on macOS the tooltip is also the accessibility help: a reveal never changes what is spoken)
            .accessibilityHint("")
            .preference(key: CapacityNameShownKey.self, value: shown)
    }
}

private struct CapacityPrivacyKey: EnvironmentKey { static let defaultValue: AddressPrivacy? = nil }
extension EnvironmentValues {
    /// The app's setting for hidden addresses, as the card was handed it: the names in its rows follow it.
    var capacityPrivacy: AddressPrivacy? {
        get { self[CapacityPrivacyKey.self] }
        set { self[CapacityPrivacyKey.self] = newValue }
    }
}

private struct CapacityOpenRowKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// The account whose fields are open from the start (`CapacityCard.inPopup(opening:)`, for the pictures); nil in the app.
    var capacityOpenRow: String? {
        get { self[CapacityOpenRowKey.self] }
        set { self[CapacityOpenRowKey.self] = newValue }
    }
}

/// An account's names as its row shows them: the first profile's, then the others on the account, a hidden address as its stand-in.
/// (names of a shared account wrap to the next line, whole, instead of being cut; a single one longer than the row is cut at its end)
struct CapacityNames: View {
    let row: CapacityRow
    @Environment(\.face) private var face

    var body: some View {
        WrapLayout(spacing: 0, lineSpacing: 1, rowHeight: 0) {
            CapacityName(name: row.name, hides: row.nameHides)
            ForEach(Array(row.others.enumerated()), id: \.offset) { _, o in
                HStack(spacing: 0) { Text(verbatim: ", "); CapacityName(name: o.name, hides: o.hides) }
            }
        }
        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
    }
}

/// What a click on an account's payment opens: its name as the row shows it (a hidden address stays its stand-in), its plan, and the
/// billing fields of Settings ▸ General ▸ Billing (`BillingFields`: the same view, the same source, so a change shows in every
/// place at once). A popover doesn't inherit the window's face: the row's own is handed in.
public struct CapacityBillingPanel: View {
    let row: CapacityRow
    let billing: BillingSource
    let face: FaceTheme

    public init(row: CapacityRow, billing: BillingSource, face: FaceTheme) { self.row = row; self.billing = billing; self.face = face }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CapacityNames(row: row).layoutPriority(1)
                Spacer(minLength: 6)
                if !row.plan.isEmpty { Text(verbatim: row.plan).font(.system(size: 10)).foregroundStyle(face.muted).lineLimit(1) }
            }
            BillingFields(key: row.key)
        }
        .padding(14).frame(width: 300, alignment: .leading)
        .billing(billing)
        .background(ChassisBackground())
        .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
}

extension CapacityRun.Kind {
    func color(_ face: FaceTheme) -> Color? {
        switch self {
        case .plain, .name: return nil
        case .strong: return face.text
        case .good: return face.levelGreen
        case .caution: return face.caution
        case .muted: return face.muted
        }
    }
}

/// A sentence made of runs: strong, green, amber or muted pieces, a name among them as it is said in a sentence.
struct CapacityRuns: View {
    let runs: [CapacityRun]
    let blur: Bool
    var size: CGFloat = 11.5
    @Environment(\.face) private var face

    var body: some View {
        runs.reduce(Text(verbatim: "")) { acc, r in
            var piece = Text(verbatim: CapacityLabel.said([r], blur: blur))
            switch r.kind {
            case .strong: piece = piece.fontWeight(.semibold)
            case .name: piece = piece.fontWeight(.medium)
            default: break
            }
            return acc + piece.foregroundColor(r.kind.color(face) ?? face.soft)
        }
        .font(.system(size: size))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// How wide the widest name in the list is (each row reports its own, the list takes the greatest): the names' column, so every bar starts
/// at the same place.
private struct CapacityNameWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// One account, on two lines. First: its name (or names, where several profiles share it) in the list's name column, its own week as a
/// bar, and what it adds in a column of its own, at the right. Under it: the plan and its reset (or why it isn't counted) at the left,
/// its payment at the right. A name longer than the column is cut at its end; VoiceOver reads it whole.
///
/// The payment ("Renews 22 Dec est. · $200", "CANCELLED ends 18 Dec") of an account with billing fields (`row.editable`, when the app hands
/// in the Billing source) is a button: it opens the account's three fields, the same ones as Settings ▸ General ▸ Billing, in a small
/// popover under it; `inline`: under the row instead (inside the card's own popover, where a popover of a popover isn't relied on).
/// The row is one element for VoiceOver, read once; its action "Edit billing" does what the click does.
struct CapacityRowView: View {
    let row: CapacityRow
    let blur: Bool
    let odd: Bool
    var billing: BillingSource? = nil
    var inline = false
    /// The names' column, from the list (nil: not measured yet, the names take what they need).
    var nameWidth: CGFloat? = nil
    /// The row takes all the height it is given, its two lines in the middle of it (the wide card's list, which fills the column's height).
    var fills = false
    @State private var open = false
    @State private var hover = false
    @State private var nameShown = false
    @Environment(\.face) private var face
    @Environment(\.capacityOpenRow) private var openAtStart

    private var canEdit: Bool { row.editable && billing != nil && (row.tag != nil || !row.money.isEmpty) }

    /// The first line's height: the names' and the number's line, the bar in the middle of it.
    private static let lineHeight: CGFloat = 15
    private static let barHeight: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top, spacing: 8) {
                    CapacityNames(row: row)
                        // (the names' own width, measured where nobody sees it: the list's column is the widest of them)
                        .background(alignment: .topLeading) {
                            CapacityNames(row: row).fixedSize().opacity(0).allowsHitTesting(false).accessibilityHidden(true)
                                .background(GeometryReader { g in Color.clear.preference(key: CapacityNameWidthKey.self, value: ceil(g.size.width) + 1) })
                        }
                        // (a name on show takes the bar's room, whole: the bar gives way to its least)
                        .frame(width: nameShown ? nil : nameWidth, alignment: .topLeading)
                        .onPreferenceChange(CapacityNameShownKey.self) { nameShown = $0 }
                    bar.frame(minWidth: 40).frame(height: Self.barHeight).padding(.top, (Self.lineHeight - Self.barHeight) / 2)
                    Text(row.adds).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(face.text)
                        .frame(width: 44, height: Self.lineHeight, alignment: .trailing)
                }
                // (the plan and the line, and the payment: side by side when they fit, else one under the other; the same two views either
                // way, so the payment's popover stays open when an edit makes its text longer or shorter)
                WrapLayout(spacing: 8, lineSpacing: 1, lastToEnd: true, rowHeight: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if !row.plan.isEmpty {
                            Text(verbatim: row.plan).font(.system(size: 10)).foregroundStyle(face.muted).lineLimit(1).fixedSize()
                            Text(verbatim: "·").font(.system(size: 10)).foregroundStyle(face.muted)
                        }
                        CapacityRuns(runs: row.line, blur: blur, size: 10.5)
                    }
                    payment
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityActions { if canEdit { Button("Edit billing") { open.toggle() } } }
            // (outside the one element above: its fields are for VoiceOver and the keyboard as they are)
            if inline, open, canEdit, let billing { BillingFields(key: row.key).billing(billing).padding(.top, 2) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxHeight: fills ? .infinity : nil, alignment: .center)
        .background(RoundedRectangle(cornerRadius: 5).fill(odd ? face.text.opacity(face.light ? 0.05 : 0.04) : Color.clear))
        .opacity(row.dim ? 0.62 : 1)
        // (an account that has no fields any more: what was open closes, and stays closed if the fields come back)
        .onChange(of: canEdit) { if !$0 { open = false } }
        .onAppear { if openAtStart == row.key { open = true } }
    }

    /// The payment: plain text, or, with fields to edit, a button on the text only (the pointing hand and a light ground on hover; the
    /// text keeps its look).
    @ViewBuilder private var payment: some View {
        if canEdit, let billing {
            Button { open.toggle() } label: {
                money
                    .background { RoundedRectangle(cornerRadius: 3).fill(face.text.opacity(hover || open ? 0.1 : 0)).padding(.horizontal, -3).padding(.vertical, -1) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { on in
                hover = on
                if on { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if hover { NSCursor.pop(); hover = false } }
            .help("Edit billing")
            .popover(isPresented: Binding(get: { open && !inline }, set: { open = $0 }), arrowEdge: .bottom) {
                CapacityBillingPanel(row: row, billing: billing, face: face)
            }
        } else {
            money
        }
    }

    private var money: some View {
        HStack(spacing: 5) {
            if let tag = row.tag {
                // (fixed: the row's layout sizes it first and offers it that width again, and tracked text is cut at its own width)
                Text(tag.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.6).foregroundStyle(face.caution).fixedSize()
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(face.caution.opacity(0.15)))
            }
            if !row.money.isEmpty { CapacityRuns(runs: row.money, blur: blur, size: 10.5) }
        }
    }

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(face.meterOff)
                if let l = row.level, l > 0 { Capsule().fill(face.text.opacity(0.85)).frame(width: max(6, g.size.width * CGFloat(min(l, 1)))) }
            }
        }
    }

    /// What VoiceOver says: the names as they are said in a sentence, the plan, what it adds, its line and its payment.
    var spoken: String {
        [([CapacityLabel.name(row.name, hides: row.nameHides, blur: blur)] + row.others.map { CapacityLabel.name($0.name, hides: $0.hides, blur: blur) })
            .joined(separator: ", "), row.plan, row.level == nil ? "not counted" : "adds \(row.adds)",
         CapacityLabel.said(row.line, blur: blur), row.tag ?? "", CapacityLabel.said(row.money, blur: blur)]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The accounts' list: a header (with an (i) that says what the bar and the number mean) and one row each. The rows' names share one
/// column, the widest name's up to `nameCap(listWidth:)`, so every bar starts at the same place.
struct CapacityRows: View {
    let rows: [CapacityRow]
    let hint: String
    /// What the (i) says: what the bar and the number mean, and the size of each plan.
    let caption: String
    let blur: Bool
    /// The Billing source the payments' fields read and write; nil: the payments are plain text.
    var billing: BillingSource? = nil
    /// The fields open under their row (inside the card's own popover) and not in a popover of their own.
    var inline = false
    /// The list takes all the height it is given, so it ends where the column beside it does: its rows grow a little (at most
    /// `CapacityList.rowGrowth` pt each) and the rest is the list's own ground under the last row.
    var fills = false
    @State private var widest: CGFloat = 0
    @State private var listWidth: CGFloat = 0
    @Environment(\.face) private var face

    /// The most a name's column takes (110 pt, or two fifths of the list where it is wider than the wide card's column): a longer name is
    /// cut at its end.
    static func nameCap(listWidth: CGFloat) -> CGFloat { max(110, listWidth * 0.4) }
    private var nameColumn: CGFloat? { widest > 0 ? min(widest, Self.nameCap(listWidth: listWidth)) : nil }

    var body: some View {
        CapacityList(fills: fills) {
            HStack(alignment: .center, spacing: 6) {
                Printed(text: "Accounts", size: 9)
                // (in the card's own popover it is a tooltip only: a popover of a popover isn't relied on)
                CapacityInfoMark(text: caption, popover: !inline)
                Spacer(minLength: 8)
                Text(hint).font(.system(size: 10.5)).foregroundStyle(face.muted).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                CapacityRowView(row: r, blur: blur, odd: i % 2 == 0, billing: billing, inline: inline, nameWidth: nameColumn, fills: fills)
            }
        }
        .padding(.bottom, 4)
        .faceWindow(radius: 6)
        .background(GeometryReader { g in Color.clear.onAppear { listWidth = g.size.width }.onChange(of: g.size.width) { listWidth = $0 } })
        .onPreferenceChange(CapacityNameWidthKey.self) { widest = $0 }
    }
}

/// The (i) of the list's header: what the bar and the number mean. The look of cl_ui's InfoDot (the info glyph, a tooltip, a popover on a
/// click), with words of its own for VoiceOver; `popover: false`: the glyph and its tooltip only, and VoiceOver reads the text as its value.
struct CapacityInfoMark: View {
    let text: String
    var popover = true
    @State private var open = false
    @State private var hover = false

    /// What VoiceOver calls it.
    static let label = "What the bar and the number mean"

    var body: some View {
        if popover {
            Button { open.toggle() } label: { glyph }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .help(text)
                .accessibilityLabel(Self.label)
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        .frame(width: 260, alignment: .leading).padding(12)
                }
        } else {
            glyph.help(text).accessibilityElement(children: .ignore).accessibilityLabel(Self.label).accessibilityValue(text)
        }
    }

    private var glyph: some View {
        Image(systemName: open ? "info.circle.fill" : "info.circle")
            .font(.system(size: 10.5))
            .foregroundStyle(hover || open ? Color.secondary : Color.secondary.opacity(0.6))
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
    }
}

/// The list: its header, then one row each, 2 pt apart. With `fills` it takes the height it is given, and its rows share what it has over
/// their own, each growing at most `rowGrowth` pt (a list of one or two accounts doesn't stretch its rows to the column's height: the rest
/// is the list's own ground, under the last row). The height asked of it is passed on only with `fills`.
struct CapacityList: Layout {
    var fills: Bool
    static let rowGrowth: CGFloat = 24
    private static let gap: CGFloat = 2

    private func sizes(_ width: CGFloat?, _ subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
    }

    private func natural(_ s: [CGSize]) -> CGFloat { s.map(\.height).reduce(0, +) + Self.gap * CGFloat(max(s.count - 1, 0)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let s = sizes(width, subviews)
        let given = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(width: width ?? s.map(\.width).max() ?? 0, height: fills ? max(natural(s), given) : natural(s))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let s = sizes(bounds.width, subviews)
        let rows = s.count - 1
        let grow = fills && rows > 0 ? min(Self.rowGrowth, max(bounds.height - natural(s), 0) / CGFloat(rows)) : 0
        var y = bounds.minY
        for (i, sub) in subviews.enumerated() {
            let h = s[i].height + (i == 0 ? 0 : grow)
            sub.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: h))
            y += h + Self.gap
        }
    }
}

/// The wide card's two columns: the first takes the width left over, the second its own; both are as tall as the taller of the two, and each
/// is offered that height (the first column's timeline, and the second's list, take what they are given beyond their own height, each up
/// to its own limit: where one is the shorter by more, its column simply ends earlier). The height asked of it is never passed on: with no
/// room given, they are exactly as tall as they need.
struct CapacityColumns: Layout {
    var spacing: CGFloat

    private func sizes(_ proposal: ProposedViewSize, _ subviews: Subviews) -> (left: CGSize, right: CGSize)? {
        guard subviews.count == 2 else { return nil }
        let rightIdeal = subviews[1].sizeThatFits(.unspecified)
        let right = subviews[1].sizeThatFits(ProposedViewSize(width: rightIdeal.width, height: nil))
        let leftWidth = proposal.width.map { max($0 - spacing - right.width, 0) }
        return (subviews[0].sizeThatFits(ProposedViewSize(width: leftWidth, height: nil)), right)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let s = sizes(proposal, subviews) else { return subviews.first?.sizeThatFits(proposal) ?? .zero }
        return CGSize(width: s.left.width + spacing + s.right.width, height: max(s.left.height, s.right.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let s = sizes(ProposedViewSize(width: bounds.width, height: nil), subviews) else {
            subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
            return
        }
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: max(bounds.width - spacing - s.right.width, 0), height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.maxX - s.right.width, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: s.right.width, height: bounds.height))
    }
}

/// The card, in the popover the top panel and the first card's short form open: the whole card at the width it needs, on its own chassis.
struct CapacityPopup: View {
    @ObservedObject var feed: Feed<CapacityCardValue>
    @ObservedObject var privacy: AddressPrivacy
    let billing: BillingSource?
    /// A popover doesn't inherit the window's face: the caller's own is handed in.
    let face: FaceTheme

    var body: some View {
        // (the payments' fields open under their row here: a popover of a popover isn't relied on)
        CapacityCard(feed: feed, privacy: privacy, billing: billing, inline: true)
            .padding(14).frame(width: 760)
            // (the chassis goes before the environment: a background modifier outside it would draw in the default dark face)
            .background(ChassisBackground())
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
    }
}

public struct CapacityCard: View {
    /// The whole card (timeline, what you use, every note and the list of accounts), or the short form for the first place of the cards' grid:
    /// the total with its two lines, a lower timeline, what you use and the one note about old numbers, about as tall as an account's card,
    /// and a click opens the whole card in the same popover as the top panel.
    public enum Form { case full, short }

    @ObservedObject var feed: Feed<CapacityCardValue>
    @ObservedObject var privacy: AddressPrivacy
    let form: Form
    let billing: BillingSource?
    /// Inside the card's own popover: the payments' fields open under their row.
    let inline: Bool
    @State private var open = false
    @Environment(\.face) private var face

    /// `privacy`: the app's setting for hidden addresses (observed: a change redraws every name).
    /// `billing`: the one Billing source (`CapacityBilling.source`): with it, an account's payment opens its billing fields in place; without
    /// it the payments are plain text.
    public init(feed: Feed<CapacityCardValue>, privacy: AddressPrivacy, billing: BillingSource? = nil, form: Form = .full) {
        self.init(feed: feed, privacy: privacy, billing: billing, form: form, inline: false)
    }

    init(feed: Feed<CapacityCardValue>, privacy: AddressPrivacy, billing: BillingSource?, form: Form = .full, inline: Bool) {
        self.feed = feed; self.privacy = privacy; self.form = form; self.billing = billing; self.inline = inline
    }

    /// The whole card as its popover draws it (the payments' fields open under their row, not in a popover of their own), with the fields of
    /// the account `key` already open: for the pictures.
    public func inPopup(opening key: String? = nil) -> some View {
        CapacityCard(feed: feed, privacy: privacy, billing: billing, form: .full, inline: true).environment(\.capacityOpenRow, key)
    }

    public var body: some View {
        let v = feed.value
        Group {
            if v.phase != .nothing {
                if form == .full { card(v) } else { short(v) }
            }
        }
        .environment(\.capacityPrivacy, privacy)
    }

    /// The short form, one button: a click opens the whole card.
    private func short(_ v: CapacityCardValue) -> some View {
        Button { open = true } label: {
            // (a card of the grid's row: it ends where its neighbours do, whatever they are. Its content takes the height it is given,
            // from the top: the chart up to its limit, and what is left falls below the notes, inside the card)
            ChartCard(title: "Capacity", note: v.phase == .loading ? "reading" : v.note, screen: false) {
                if v.phase == .loading {
                    Text("Working out what is left across your accounts.").font(.system(size: 12)).foregroundStyle(face.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        headline(v, split: true)
                        if let c = v.chart { CapacityChartView(chart: c, blur: privacy.blur, height: 128, grows: true).padding(8).faceWindow(radius: 6, chart: true) }
                        if !v.needs.isEmpty { CapacityRuns(runs: v.needs, blur: privacy.blur, size: 11.5) }
                        // (only the note about old numbers: the rest is in the whole card)
                        ForEach(Array(v.notes.filter { $0.first?.kind == .caution }.enumerated()), id: \.offset) { _, n in
                            CapacityRuns(runs: n, blur: privacy.blur, size: 11)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // (a button keeps its role and its press: only its label and hint are set, as the top panel does)
        .accessibilityLabel(v.phase == .loading ? "Capacity: reading" : "Capacity. " + v.spoken)
        .accessibilityHint("Opens the whole capacity card")
        .popover(isPresented: $open, arrowEdge: .bottom) { CapacityPopup(feed: feed, privacy: privacy, billing: billing, face: face) }
    }

    private func card(_ v: CapacityCardValue) -> some View {
        ChartCard(title: "Capacity", note: v.phase == .loading ? "reading" : v.note, screen: false) {
            switch v.phase {
            case .loading:
                Text("Working out what is left across your accounts.").font(.system(size: 12)).foregroundStyle(face.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            default:
                ViewThatFits(in: .horizontal) {
                    // (side by side: both columns end at the same height: the timeline takes what the list leaves, the list's rows what the
                    // timeline's column leaves)
                    CapacityColumns(spacing: 18) {
                        // (ideal 320: the one-line "what you use" sentence must not make the wide form's ideal width its own length)
                        main(v, grows: true).frame(minWidth: 320, idealWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                        accounts(v, fills: true).frame(width: 340)
                    }
                    VStack(alignment: .leading, spacing: 12) { main(v); accounts(v) }
                }
            }
        }
        // (the group is only named: its total, its words, the picture, the notes and each row are elements of their own, said once each)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capacity")
    }

    @ViewBuilder private func accounts(_ v: CapacityCardValue, fills: Bool = false) -> some View {
        if !v.rows.isEmpty { CapacityRows(rows: v.rows, hint: v.rowsHint, caption: v.caption, blur: privacy.blur, billing: billing, inline: inline, fills: fills) }
    }

    /// The total with its two lines, or in its place the words for why there is none.
    @ViewBuilder private func headline(_ v: CapacityCardValue, split: Bool = false) -> some View {
        if let total = v.total {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: total).font(.system(size: 40, weight: .heavy)).monospacedDigit().foregroundStyle(face.text).lineLimit(1)
                    .minimumScaleFactor(0.6)
                VStack(alignment: .leading, spacing: 1) {
                    // (the short form is narrow: each part of the header line has a line of its own, so a phrase isn't broken across two)
                    ForEach(Array((split ? v.totalWords.flatMap { $0.components(separatedBy: " · ") } : v.totalWords).enumerated()), id: \.offset) { _, s in
                        Text(verbatim: s).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } else if let m = v.message {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: m.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
                Text(verbatim: m.detail).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// `grows`: the timeline takes the height the column is given beyond what it needs (its own height is the least).
    private func main(_ v: CapacityCardValue, grows: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            headline(v)
            if let c = v.chart { CapacityChartView(chart: c, blur: privacy.blur, grows: grows).padding(10).faceWindow(radius: 6, chart: true) }
            if !v.needs.isEmpty { CapacityRuns(runs: v.needs, blur: privacy.blur, size: 12) }
            ForEach(Array(v.notes.enumerated()), id: \.offset) { _, n in CapacityRuns(runs: n, blur: privacy.blur, size: 11) }
        }
    }
}
