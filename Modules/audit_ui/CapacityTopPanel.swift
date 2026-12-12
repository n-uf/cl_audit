// audit_ui · the capacity card's compact form, the top panel (docs/design/capacity-widget-sketch.html, "Where it shows on the Dashboard"):
// it sits in the header's empty space between the title and the Dashboard and Settings keys, so the strip below keeps its whole room.
// It prints, from the left: CAPACITY, the total, the week ahead (one full compared plan, now, the known resets), then two short lines (the
// next reset that brings capacity back, and how many are full or how old the numbers are). Short of room it drops parts by priority and
// keeps the total: first the line gets shorter, then the two lines go, then the line, then the label, and last the total alone. A click
// opens the whole card.
import AddressPrivacy
import cl_ui
import SwiftUI

public struct CapacityTopPanel: View {
    @ObservedObject var feed: Feed<CapacityCardValue>
    @ObservedObject var privacy: AddressPrivacy
    let appear: () -> Void
    let disappear: () -> Void
    @State private var open = false
    @Environment(\.face) private var face

    /// The widest the panel gets (the sketch's), however much room the header has.
    public static let widest: CGFloat = 560
    public static let height: CGFloat = 36

    public init(feed: Feed<CapacityCardValue>, privacy: AddressPrivacy, appear: @escaping () -> Void = {}, disappear: @escaping () -> Void = {}) {
        self.feed = feed; self.privacy = privacy; self.appear = appear; self.disappear = disappear
    }

    public var body: some View {
        let v = feed.value
        Group {
            if v.phase != .nothing {
                Button { open = true } label: { shape(v) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(v.phase == .loading ? "Capacity: reading" : v.panel.spoken)
                    .accessibilityHint("Opens the capacity card")
                    .popover(isPresented: $open, arrowEdge: .bottom) {
                        CapacityCard(feed: feed, privacy: privacy)
                            .padding(14).frame(width: 760)
                            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
                            .background(ChassisBackground())
                    }
            }
        }
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
    }

    private func shape(_ v: CapacityCardValue) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(Self.variants.enumerated()), id: \.offset) { _, variant in content(v, variant) }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: Self.widest, minHeight: Self.height, maxHeight: Self.height)
        .background(WellShape(well: face.win, radius: 8))
        .contentShape(Rectangle())
    }

    /// What each step of the shrinking keeps.
    struct Variant { var label: Bool; var spark: CGFloat?; var lines: Bool }
    /// Widest first. The line shortens (220, then 120, then 60) before the two lines go; the label goes last, the total never.
    static let variants: [Variant] = [Variant(label: true, spark: 220, lines: true), Variant(label: true, spark: 120, lines: true),
                                      Variant(label: true, spark: 60, lines: true), Variant(label: true, spark: 120, lines: false),
                                      Variant(label: true, spark: 60, lines: false), Variant(label: true, spark: nil, lines: false),
                                      Variant(label: false, spark: nil, lines: false)]

    private func content(_ v: CapacityCardValue, _ x: Variant) -> some View {
        let p = v.panel
        return HStack(spacing: 10) {
            if x.label { Printed(text: "Capacity", size: 9) }
            if v.phase == .loading {
                Text("reading").font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(1).fixedSize()
            } else if let total = p.total {
                Text(verbatim: total).font(.system(size: 18, weight: .heavy)).monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle(p.caution ? face.caution : face.text)
                if let c = v.chart, let w = x.spark { CapacitySpark(chart: c).frame(minWidth: w, idealWidth: w, maxWidth: x.lines ? .infinity : w).frame(height: 26) }
                if x.lines, p.next != nil || p.second != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if let n = p.next { Text(verbatim: n).foregroundStyle(face.levelGreen) }
                        if let s = p.second { Text(verbatim: s).foregroundStyle(p.caution ? face.caution : face.muted) }
                    }
                    .font(.system(size: 10.5)).monospacedDigit().lineLimit(1).fixedSize()
                }
            } else {
                Text(verbatim: p.message).font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(1).fixedSize()
            }
        }
    }
}
