// audit_ui · Capacity on top of the launcher (docs/design/capacity-widget-sketch.html, "The launcher"): the block above the search field of the
// palette a click on the Dock icon opens. "Capacity", the total with its words ("188% of an Ultra week · 3 of 5 full"), the timeline in its
// compact form with the 100% line, and one line: what you use a week and whether it is covered, with the month's total and the next renewal at
// the right. The whole block is one button: a click opens the Dashboard at its capacity card.
//
// It draws the value the app hands in (`Feed<CapacityLauncherValue>`, worked out beside the card's from the same model) and works nothing out.
// It takes no keyboard focus: the palette's keys (arrows, Return, type to filter, ⌘1…9) stay with the search field. A state with no total says
// its short words, as the top panel does ("reading", "No account with a plan"). A name in it (the account that renews next) is said as
// "hidden address" while emails are hidden, in the words, the label and the tooltip alike.
import AddressPrivacy
import CLUI
import ProfileCore
import SwiftUI

/// What the launcher's block shows, at one moment.
public struct CapacityLauncherValue: Equatable {
    /// `loading`: not read yet ("reading"); `nothing`: no profile, no block; `ready`: a total, or the short words for why there is none.
    public var phase: CapacityCardValue.Phase
    /// "188%"; nil: nothing to add up (`message` says why).
    public var total: String?
    /// After the total: "of an Ultra week · 3 of 5 full", and "· read 3 h ago" in the caution colour when the numbers are old.
    public var words: [CapacityRun]
    /// The short words when there is no total ("No account with a plan").
    public var message: String
    /// The timeline, without the row of payments (the line under it says the next one).
    public var chart: CapacityChart?
    /// "You use 175% a week · covered".
    public var use: [CapacityRun]
    /// "Dec $552 · Test renews 15 Dec": the month's total and the next renewal.
    public var month: [CapacityRun]
    /// The numbers are old: the total is drawn in the caution colour.
    public var caution: Bool
    /// What VoiceOver says: no names.
    public var spoken: String

    public init(phase: CapacityCardValue.Phase = .loading, total: String? = nil, words: [CapacityRun] = [], message: String = "",
                chart: CapacityChart? = nil, use: [CapacityRun] = [], month: [CapacityRun] = [], caution: Bool = false, spoken: String = "") {
        self.phase = phase; self.total = total; self.words = words; self.message = message; self.chart = chart; self.use = use
        self.month = month; self.caution = caution; self.spoken = spoken
    }

    /// There is a block to draw.
    public var isShown: Bool { phase != .nothing }
}

public struct CapacityLauncherBlock: View {
    @ObservedObject var feed: Feed<CapacityLauncherValue>
    @ObservedObject var privacy: AddressPrivacy
    let open: () -> Void
    @Environment(\.face) private var face

    /// The one sentence for the tooltip and for VoiceOver's hint (VoiceOver reads a tooltip as a hint too: two wordings would be read twice). No
    /// name in it.
    public static let hint = "Opens the Dashboard at its capacity card"
    public static let tip = hint
    /// The timeline's height: the sketch's, 332 × 104, at the palette's width.
    public static let chartHeight: CGFloat = 118

    public init(feed: Feed<CapacityLauncherValue>, privacy: AddressPrivacy, open: @escaping () -> Void) {
        self.feed = feed; self.privacy = privacy; self.open = open
    }

    /// What VoiceOver says of the block (one button).
    public static func label(_ v: CapacityLauncherValue) -> String { v.phase == .loading ? "Capacity: reading" : v.spoken }

    public var body: some View {
        let v = feed.value
        Group {
            if v.phase != .nothing {
                Button(action: open) { content(v).accessibilityHidden(true) }
                    .buttonStyle(.plain)
                    // (the search field keeps the keyboard: a click, VoiceOver's press and nothing else reach this button)
                    .focusable(false)
                    .accessibilityLabel(Self.label(v))
                    .accessibilityHint(Self.hint)
                    .help(Self.tip)
            }
        }
    }

    private func content(_ v: CapacityLauncherValue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Printed(text: "Capacity", size: 9)
                Spacer(minLength: 6)
                if v.phase == .loading {
                    // (the line is as tall as the total's, so the block doesn't change its height when the numbers come)
                    ZStack(alignment: .trailing) {
                        Text(verbatim: "0%").font(.system(size: 15, weight: .heavy)).hidden()
                        Text("reading").font(.system(size: 12)).foregroundStyle(face.muted)
                    }
                } else if v.total != nil {
                    headline(v).multilineTextAlignment(.trailing).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(verbatim: v.message).font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
            if v.total != nil {
                if let c = v.chart { CapacityChartView(chart: c, blur: privacy.blur, height: Self.chartHeight) }
                lines(v)
            } else if v.phase == .ready, !v.month.isEmpty {
                // nothing to add up, but the month's money is still said
                month(v)
            } else if v.phase == .loading {
                // (the room the numbers will take, so the panel doesn't change its height when they come in at the usual first opening)
                // (the timeline as the block draws it: with no row of payments, which takes that much less of its height)
                Color.clear.frame(height: Self.chartHeight - (CapacityChartView.axisAndRenewals - CapacityChartView.axisOnly))
                Text(verbatim: " ").font(.system(size: 11))
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WellShape(well: face.win, radius: 12))
        .contentShape(Rectangle())
    }

    /// "188% of an Ultra week · 3 of 5 full": the total large, its words after it.
    private func headline(_ v: CapacityLauncherValue) -> Text {
        let total = Text(verbatim: v.total ?? "").font(.system(size: 15, weight: .heavy)).monospacedDigit()
            .foregroundColor(v.caution ? face.caution : face.text)
        let words = v.words.reduce(Text(verbatim: "")) { acc, r in
            acc + Text(verbatim: CapacityLabel.said([r], blur: privacy.blur)).foregroundColor(r.kind.color(face) ?? face.muted)
        }.font(.system(size: 12))
        return total + Text(verbatim: " ").font(.system(size: 12)) + words
    }

    /// What you use and whether it is covered, and at the right what the month comes to and the next renewal; under each other when the
    /// palette is too narrow for the two.
    @ViewBuilder private func lines(_ v: CapacityLauncherValue) -> some View {
        if !v.use.isEmpty || !v.month.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { use(v); Spacer(minLength: 6); month(v) }
                VStack(alignment: .leading, spacing: 1) { use(v); month(v) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func use(_ v: CapacityLauncherValue) -> some View {
        if !v.use.isEmpty { CapacityRuns(runs: v.use, blur: privacy.blur, size: 11) }
    }

    @ViewBuilder private func month(_ v: CapacityLauncherValue) -> some View {
        if !v.month.isEmpty { CapacityRuns(runs: v.month, blur: privacy.blur, size: 11) }
    }
}
