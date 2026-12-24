// A settings row: the label, never cut, and its control.

import AppKit
import SwiftUI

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
                VStack(alignment: .leading, spacing: 6) { watchedTitle; control.environment(\.settingsRowLabel, label) }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabelRowLayout(need: need) {
                    watchedTitle
                    control.environment(\.settingsRowLabel, label)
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
            if let info { InfoDot(text: info, picture: picture).environment(\.settingsRowLabel, label) }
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
