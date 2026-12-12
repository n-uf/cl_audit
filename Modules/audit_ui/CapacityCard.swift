// audit_ui · the Dashboard's capacity card (docs/design/capacity-widget-sketch.html, "The Dashboard"): how much is left across every
// account, the timeline, what you use, and one row per account with what it adds. It is the same card in the three places that take
// the whole card (top of the Dashboard, first card, above the usage history) and in the top panel's pop-up; narrow, the account rows go
// under the timeline. It draws the value the app hands in (`Feed<CapacityCardValue>`) and works nothing out; when there is nothing to
// add up it says so in words, never as a number.
import AddressPrivacy
import cl_ui
import SwiftUI

/// A profile's name in a row: a blurred stand-in while it is an address and addresses are hidden (a click shows it), else plain text.
struct CapacityName: View {
    let name: String
    let hides: Bool
    var size: CGFloat = 12.5
    var body: some View {
        if hides { BlurredAddress(address: name, size: size, reserve: false) } else { Text(verbatim: name).lineLimit(1).truncationMode(.tail) }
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

/// One account: its name, its own week as a bar, and what it adds; under it its plan, its reset (or why it isn't counted) and its payment.
struct CapacityRowView: View {
    let row: CapacityRow
    let blur: Bool
    let odd: Bool
    @Environment(\.face) private var face
    static let nameWidth: CGFloat = 66

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                CapacityName(name: row.name, hides: row.nameHides).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
                    .frame(width: Self.nameWidth, alignment: .leading)
                bar.frame(height: 6)
                Text(row.adds).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(face.text)
                    .frame(width: 44, alignment: .trailing)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: row.plan).font(.system(size: 10)).foregroundStyle(face.muted).lineLimit(1)
                    .frame(width: Self.nameWidth, alignment: .leading)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { CapacityRuns(runs: row.line, blur: blur, size: 10.5); Spacer(minLength: 6); money }
                    VStack(alignment: .leading, spacing: 1) { CapacityRuns(runs: row.line, blur: blur, size: 10.5); money }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(odd ? face.text.opacity(face.light ? 0.05 : 0.04) : Color.clear))
        .opacity(row.dim ? 0.62 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var money: some View {
        HStack(spacing: 5) {
            if let tag = row.tag {
                Text(tag.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.6).foregroundStyle(face.caution)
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

    /// What VoiceOver says: the name as it is said in a sentence, the plan, what it adds, its line and its payment.
    var spoken: String {
        [CapacityLabel.name(row.name, hides: row.nameHides, blur: blur), row.plan, row.level == nil ? "not counted" : "adds \(row.adds)",
         CapacityLabel.said(row.line, blur: blur), row.tag ?? "", CapacityLabel.said(row.money, blur: blur)]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// The accounts' list: a header, one row each, and a line saying what the bar and the number mean.
struct CapacityRows: View {
    let rows: [CapacityRow]
    let hint: String
    let caption: String
    let blur: Bool
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Printed(text: "Accounts", size: 9)
                    Spacer(minLength: 8)
                    Text(hint).font(.system(size: 10.5)).foregroundStyle(face.muted).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in CapacityRowView(row: r, blur: blur, odd: i % 2 == 0) }
            }
            .padding(.bottom, 4)
            .faceWindow(radius: 6)
            Text(caption).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

public struct CapacityCard: View {
    @ObservedObject var feed: Feed<CapacityCardValue>
    @ObservedObject var privacy: AddressPrivacy
    let appear: () -> Void
    let disappear: () -> Void
    @Environment(\.face) private var face

    /// `privacy`: the app's setting for hidden addresses (observed: a change redraws every name). `appear` and `disappear` tell the app
    /// that a place showing capacity came on or went off screen (it reads its files only while one is).
    public init(feed: Feed<CapacityCardValue>, privacy: AddressPrivacy, appear: @escaping () -> Void = {}, disappear: @escaping () -> Void = {}) {
        self.feed = feed; self.privacy = privacy; self.appear = appear; self.disappear = disappear
    }

    public var body: some View {
        let v = feed.value
        Group {
            if v.phase != .nothing { card(v) }
        }
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
    }

    private func card(_ v: CapacityCardValue) -> some View {
        ChartCard(title: "Capacity", note: v.phase == .loading ? "reading" : v.note, screen: false) {
            switch v.phase {
            case .loading:
                Text("Working out what is left across your accounts.").font(.system(size: 12)).foregroundStyle(face.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            default:
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        // (ideal 320: the one-line "what you use" sentence must not make the wide form's ideal width its own length)
                        main(v).frame(minWidth: 320, idealWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                        accounts(v).frame(width: 340)
                    }
                    VStack(alignment: .leading, spacing: 12) { main(v); accounts(v) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capacity. " + v.spoken)
    }

    @ViewBuilder private func accounts(_ v: CapacityCardValue) -> some View {
        if !v.rows.isEmpty { CapacityRows(rows: v.rows, hint: v.rowsHint, caption: v.caption, blur: privacy.blur) }
    }

    private func main(_ v: CapacityCardValue) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let total = v.total {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: total).font(.system(size: 40, weight: .heavy)).monospacedDigit().foregroundStyle(face.text).lineLimit(1)
                        .minimumScaleFactor(0.6)
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(v.totalWords.enumerated()), id: \.offset) { _, s in
                            Text(verbatim: s).font(.system(size: 12)).foregroundStyle(face.muted)
                        }
                    }
                }
            } else if let m = v.message {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: m.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
                    Text(verbatim: m.detail).font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let c = v.chart { CapacityChartView(chart: c, blur: privacy.blur).padding(10).faceWindow(radius: 6, chart: true) }
            if !v.needs.isEmpty { CapacityRuns(runs: v.needs, blur: privacy.blur, size: 12) }
            ForEach(Array(v.notes.enumerated()), id: \.offset) { _, n in CapacityRuns(runs: n, blur: privacy.blur, size: 11) }
        }
    }
}
