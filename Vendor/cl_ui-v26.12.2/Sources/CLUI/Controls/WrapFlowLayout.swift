// One layout for everything that wraps: chips, swatches, tiles, the parts of a row, the words of a sentence.

import SwiftUI

/// Items one after the other, going on to the next line when the width runs out. The items keep their identity when the line
/// breaks change (a field being typed in isn't remade when the card gets narrower).
public struct WrapFlowLayout: Layout {
    /// Between the items of a line.
    public var spacing: CGFloat
    /// Between lines; nil: `spacing`.
    public var lineSpacing: CGFloat?
    /// Where items shorter than their line stand in it.
    public var alignment: VerticalAlignment
    /// On a line of two or more, the last item sits at the line's far end.
    public var lastToEnd: Bool
    /// The first item has a line to itself, the whole width, and the rest start under it.
    public var firstOwnLine: Bool
    /// At most this many lines (like `lineLimit`): the items that don't fit are left out of the layout, outside its frame: clip it.
    public var maxLines: Int?

    public init(spacing: CGFloat = 8, lineSpacing: CGFloat? = nil, alignment: VerticalAlignment = .center, lastToEnd: Bool = false,
                firstOwnLine: Bool = false, maxLines: Int? = nil) {
        self.spacing = spacing; self.lineSpacing = lineSpacing; self.alignment = alignment; self.lastToEnd = lastToEnd
        self.firstOwnLine = firstOwnLine; self.maxLines = maxLines
    }

    struct Spill: LayoutValueKey { static let defaultValue: CGFloat = 0 }

    /// `reach`: how far the line draws, spills included (what the layout has to be given again, or the line would break elsewhere).
    struct Line: Equatable { var items: [Int] = []; var width: CGFloat = 0; var reach: CGFloat = 0; var height: CGFloat = 0 }

    /// The lines `sizes` make in `width`.
    func lines(_ sizes: [CGSize], spills: [CGFloat] = [], width: CGFloat) -> [Line] {
        var out: [Line] = [], cur = Line()
        for (i, s) in sizes.enumerated() {
            let spill = i < spills.count ? spills[i] : 0
            let add = (cur.items.isEmpty ? 0 : spacing) + s.width
            // (a hair of room: a width handed back to the layout as it was measured must break the lines where they were)
            if !cur.items.isEmpty, cur.width + add + spill > width + 0.01 || (firstOwnLine && i == 1) { out.append(cur); cur = Line() }
            cur.width += (cur.items.isEmpty ? 0 : spacing) + s.width
            cur.reach = max(cur.reach, cur.width + spill)
            cur.height = max(cur.height, s.height)
            cur.items.append(i)
        }
        if !cur.items.isEmpty { out.append(cur) }
        return out
    }

    private func spills(_ s: Subviews) -> [CGFloat] { s.map { $0[Spill.self] } }

    /// Each item's size: its own, or, wider than the width, what it takes at that width: narrower when it wraps itself, and still wider
    /// than the width when it can't (whoever asks how narrow the layout gets, as a settings row does, must hear it).
    private func sizes(_ s: Subviews, width: CGFloat) -> [CGSize] {
        s.indices.map { i in
            let ideal = s[i].sizeThatFits(.unspecified)
            let whole = firstOwnLine && i == 0 && width.isFinite
            guard whole || ideal.width > width else { return ideal }
            let fit = s[i].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: whole ? max(fit.width, width) : fit.width, height: fit.height)
        }
    }

    /// How far the lines shown reach in `width`, and how tall they are together.
    private func measure(_ s: Subviews, width: CGFloat) -> CGSize {
        let shown = lines(sizes(s, width: width), spills: spills(s), width: width).prefix(maxLines ?? .max)
        return CGSize(width: shown.map(\.reach).max() ?? 0,
                      height: shown.map(\.height).reduce(0, +) + CGFloat(max(shown.count - 1, 0)) * (lineSpacing ?? spacing))
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        var size = measure(subviews, width: w)
        // (an item that can't get as narrow as the width makes the layout wider than it, and the lines are placed in that: they may
        // break later there, so their height is measured there too)
        if size.width > w + 0.01 { size.height = measure(subviews, width: size.width).height }
        if lastToEnd && w.isFinite { size.width = max(size.width, w) }
        return size
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let z = sizes(subviews, width: bounds.width)
        var y = bounds.minY
        for (n, line) in lines(z, spills: spills(subviews), width: bounds.width).enumerated() {
            if let m = maxLines, n >= m {
                for i in line.items { subviews[i].place(at: CGPoint(x: bounds.maxX + 400, y: bounds.minY), anchor: .topLeading, proposal: .zero) }
                continue
            }
            var x = bounds.minX
            for (k, i) in line.items.enumerated() {
                let free = line.height - z[i].height
                let dy = alignment == .top ? 0 : alignment == .bottom ? free : free / 2
                let end = lastToEnd && line.items.count > 1 && k == line.items.count - 1
                subviews[i].place(at: CGPoint(x: end ? max(x, bounds.maxX - z[i].width) : x, y: y + dy), anchor: .topLeading, proposal: ProposedViewSize(z[i]))
                x += z[i].width + spacing
            }
            y += line.height + (lineSpacing ?? spacing)
        }
    }
}

extension View {
    /// How far this item draws past its right edge while it needs to (a field's hint under the field): it starts a new line when it
    /// would not fit with it, but it isn't wider for it and doesn't move what follows.
    public func flowSpill(_ width: CGFloat) -> some View { layoutValue(key: WrapFlowLayout.Spill.self, value: width) }
}
