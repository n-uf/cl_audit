// audit_ui · the Dashboard's "Other tools" card: the limits of other AI tools found signed in on this Mac (Codex, Antigravity), read
// only and from this Mac alone. With none there is no card at all: someone who only uses Claude sees Claude only.
//
// The app hands in the rows as words and percents, and says what the two keys do. A tool whose limits can only be had by starting
// its own command is offered first (`offer`), and read after Show limits.
import CLUI
import ProfileCore
import SwiftUI

/// One tool as the card shows it.
public struct OtherProduct: Equatable, Identifiable, Sendable {
    public struct Limit: Equatable, Identifiable, Sendable {
        public let id: String
        /// "5-hour", "Week", "Gemini · 5-hour".
        public var name: String
        /// 0…100 and past it; nil: not known.
        public var percent: Double?
        /// "resets 15:28", or empty.
        public var words: String
        public init(id: String, name: String, percent: Double?, words: String) {
            self.id = id; self.name = name; self.percent = percent; self.words = words
        }
    }
    public let id: String
    public var name: String
    /// "measured 12 min ago": the observation's own time, never the look's.
    public var measured: String
    public var limits: [Limit]
    /// Found, and not read until the person says so.
    public var offer: Bool
    /// Read because the person said so: it can be stopped again.
    public var canStop: Bool

    public init(id: String, name: String, measured: String = "", limits: [Limit] = [], offer: Bool = false, canStop: Bool = false) {
        self.id = id; self.name = name; self.measured = measured; self.limits = limits; self.offer = offer; self.canStop = canStop
    }

    /// A limit's percent in words: "38%", "–" when it isn't known.
    static func percent(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "–" }
    /// The bar's filled part, 0…1.
    static func fill(_ p: Double?) -> Double { min(max((p ?? 0) / 100, 0), 1) }
}

public extension Feed {
    /// A new value the screens move to rather than jump to: what appears, goes or changes size does so smoothly, and what is around it
    /// follows. `still` (Reduce motion): at once.
    func move(to new: Value, still: Bool) {
        withAnimation(still ? nil : .easeInOut(duration: 0.2)) { value = new }
    }
}

public struct OtherProductsCard: View {
    @ObservedObject var feed: Feed<[OtherProduct]>
    let show: (String) -> Void
    let hide: (String) -> Void

    /// `show` reads an offered tool from now on; `hide` takes the offer (or the tool) off the Dashboard.
    public init(feed: Feed<[OtherProduct]>, show: @escaping (String) -> Void, hide: @escaping (String) -> Void) {
        self.feed = feed; self.show = show; self.hide = hide
    }

    public var body: some View {
        if !feed.value.isEmpty {
            ChartCard(title: "Other tools", note: "on this Mac, read only") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(feed.value) { p in
                        OtherProductRow(product: p, show: { show(p.id) }, hide: { hide(p.id) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .transition(.opacity)
        }
    }
}

private struct OtherProductRow: View {
    let product: OtherProduct
    let show: () -> Void
    let hide: () -> Void
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(product.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text).lineLimit(1)
                Spacer(minLength: 8)
                if !product.measured.isEmpty { Text(product.measured).font(.system(size: 11)).foregroundStyle(face.muted).lineLimit(1) }
                if product.canStop {
                    Button("Stop", action: hide).buttonStyle(PillButtonStyle(compact: true)).help("Stop reading its limits and take it off the Dashboard")
                }
            }
            if product.offer {
                // (the words above the keys: the keys keep their place whatever the width)
                Text("Found on this Mac. Its limits come from its own command, which cl_audit runs every 15 minutes once you ask for them.")
                    .font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Show limits", action: show).buttonStyle(PillButtonStyle(compact: true))
                    Button("Not now", action: hide).buttonStyle(PillButtonStyle(compact: true))
                }
            }
            ForEach(product.limits) { OtherLimitRow(limit: $0) }
        }
    }
}

/// A limit's name and bar on one line with its percent, and its reset under the bar's end.
private struct OtherLimitRow: View {
    let limit: OtherProduct.Limit
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    private var tone: Color {
        guard let p = limit.percent else { return face.muted }
        return p >= 95 ? face.danger : p >= 80 ? face.caution : face.soft
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(limit.name).font(.system(size: 11.5)).foregroundStyle(face.soft).lineLimit(1).truncationMode(.middle)
                .frame(width: 150, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(face.muted.opacity(0.25))
                    Capsule().fill(tone).frame(width: g.size.width * OtherProduct.fill(limit.percent))
                        .animation(still ? nil : .easeInOut(duration: 0.25), value: limit.percent)
                }
            }
            .frame(height: 5).frame(minWidth: 60)
            Text(OtherProduct.percent(limit.percent)).font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(face.text)
                .frame(width: 40, alignment: .trailing)
            Text(limit.words).font(.system(size: 11)).foregroundStyle(face.muted).lineLimit(1).frame(width: 104, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit.name): \(OtherProduct.percent(limit.percent)) used\(limit.words.isEmpty ? "" : ", " + limit.words)")
    }
}
