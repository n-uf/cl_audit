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

/// One account: its name (or names, where several profiles share it) on a line of its own, with the plan at the right; under it its own
/// week as a bar and what it adds; under that its reset (or why it isn't counted) and its payment. The name has the row's whole width, so a
/// long name or an address shows whole (a click on a hidden one reads it).
struct CapacityRowView: View {
    let row: CapacityRow
    let blur: Bool
    let odd: Bool
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // (names of a shared account wrap to the next line, whole, instead of being cut; a single one longer than the row is cut at its end)
                WrapLayout(spacing: 0, lineSpacing: 1, rowHeight: 0) {
                    CapacityName(name: row.name, hides: row.nameHides)
                    ForEach(Array(row.others.enumerated()), id: \.offset) { _, o in
                        HStack(spacing: 0) { Text(verbatim: ", "); CapacityName(name: o.name, hides: o.hides) }
                    }
                }
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
                .layoutPriority(1)
                Spacer(minLength: 6)
                Text(verbatim: row.plan).font(.system(size: 10)).foregroundStyle(face.muted).lineLimit(1)
            }
            HStack(spacing: 8) {
                bar.frame(height: 6)
                Text(row.adds).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(face.text)
                    .frame(width: 44, alignment: .trailing)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { CapacityRuns(runs: row.line, blur: blur, size: 10.5); Spacer(minLength: 6); money }
                VStack(alignment: .leading, spacing: 1) { CapacityRuns(runs: row.line, blur: blur, size: 10.5); money }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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

    /// What VoiceOver says: the names as they are said in a sentence, the plan, what it adds, its line and its payment.
    var spoken: String {
        [([CapacityLabel.name(row.name, hides: row.nameHides, blur: blur)] + row.others.map { CapacityLabel.name($0.name, hides: $0.hides, blur: blur) })
            .joined(separator: ", "), row.plan, row.level == nil ? "not counted" : "adds \(row.adds)",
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

/// The card, in the popover the top panel and the first card's short form open: the whole card at the width it needs, on its own chassis.
struct CapacityPopup: View {
    @ObservedObject var feed: Feed<CapacityCardValue>
    @ObservedObject var privacy: AddressPrivacy
    /// A popover doesn't inherit the window's face: the caller's own is handed in.
    let face: FaceTheme

    var body: some View {
        CapacityCard(feed: feed, privacy: privacy)
            .padding(14).frame(width: 760)
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark)
            .background(ChassisBackground())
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
    @State private var open = false
    @Environment(\.face) private var face

    /// `privacy`: the app's setting for hidden addresses (observed: a change redraws every name).
    public init(feed: Feed<CapacityCardValue>, privacy: AddressPrivacy, form: Form = .full) {
        self.feed = feed; self.privacy = privacy; self.form = form
    }

    public var body: some View {
        let v = feed.value
        Group {
            if v.phase != .nothing {
                if form == .full { card(v) } else { short(v) }
            }
        }
    }

    /// The short form, one button: a click opens the whole card.
    private func short(_ v: CapacityCardValue) -> some View {
        Button { open = true } label: {
            ChartCard(title: "Capacity", note: v.phase == .loading ? "reading" : v.note, screen: false) {
                if v.phase == .loading {
                    Text("Working out what is left across your accounts.").font(.system(size: 12)).foregroundStyle(face.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        headline(v, split: true)
                        if let c = v.chart { CapacityChartView(chart: c, blur: privacy.blur, height: 128).padding(8).faceWindow(radius: 6, chart: true) }
                        if !v.needs.isEmpty { CapacityRuns(runs: v.needs, blur: privacy.blur, size: 11.5) }
                        // (only the note about old numbers: the rest is in the whole card)
                        ForEach(Array(v.notes.filter { $0.first?.kind == .caution }.enumerated()), id: \.offset) { _, n in
                            CapacityRuns(runs: n, blur: privacy.blur, size: 11)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // (a button keeps its role and its press: only its label and hint are set, as the top panel does)
        .accessibilityLabel(v.phase == .loading ? "Capacity: reading" : "Capacity. " + v.spoken)
        .accessibilityHint("Opens the whole capacity card")
        .popover(isPresented: $open, arrowEdge: .bottom) { CapacityPopup(feed: feed, privacy: privacy, face: face) }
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
        // (the group is only named: its total, its words, the picture, the notes and each row are elements of their own, said once each)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capacity")
    }

    @ViewBuilder private func accounts(_ v: CapacityCardValue) -> some View {
        if !v.rows.isEmpty { CapacityRows(rows: v.rows, hint: v.rowsHint, caption: v.caption, blur: privacy.blur) }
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

    private func main(_ v: CapacityCardValue) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            headline(v)
            if let c = v.chart { CapacityChartView(chart: c, blur: privacy.blur).padding(10).faceWindow(radius: 6, chart: true) }
            if !v.needs.isEmpty { CapacityRuns(runs: v.needs, blur: privacy.blur, size: 12) }
            ForEach(Array(v.notes.enumerated()), id: \.offset) { _, n in CapacityRuns(runs: n, blur: privacy.blur, size: 11) }
        }
    }
}
