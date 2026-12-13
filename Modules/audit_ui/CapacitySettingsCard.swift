// audit_ui · Settings ▸ General ▸ Capacity (docs/design/capacity-widget-sketch.html, "Settings · display only"): which plan to compare
// with, where capacity shows on the Dashboard, when the menu bar item shows and below what level it lights up, the launcher's block,
// and the plan sizes in a line. Choices only: what you pay lives in Billing. The app hands in the choices as a feed and says what a
// change does; the Dashboard's card, the launcher's block and the menu bar item (with the line in each profile's menu) follow them.
import AppKit
import cl_ui
import SwiftUI

/// One choice in a pop-up: an id the app knows, and the words.
public struct ChoiceOption: Hashable, Identifiable {
    public var id: String
    public var title: String
    public init(id: String, title: String) { self.id = id; self.title = title }
}

/// What the Capacity card shows and edits. The three choices are ids of the options handed to the card.
public struct CapacityChoices: Equatable {
    public var compared: String
    public var placement: String
    public var menuBar: String
    /// The level the menu bar item lights up below, in percent.
    public var menuBarBelow: Int
    public var launcher: Bool
    /// "Ultra = 100% · Max = 50% · Pro = 10%"
    public var planSizes: String

    public init(compared: String, placement: String, menuBar: String, menuBarBelow: Int, launcher: Bool, planSizes: String) {
        self.compared = compared; self.placement = placement; self.menuBar = menuBar; self.menuBarBelow = menuBarBelow
        self.launcher = launcher; self.planSizes = planSizes
    }
}

/// The lists the pop-ups offer, and the id that means "off" for the menu bar item (it has no level then).
public struct CapacityOptions {
    public var compare: [ChoiceOption]
    public var placement: [ChoiceOption]
    public var menuBar: [ChoiceOption]
    public var menuBarOff: String
    /// The levels a menu bar item can be lit below.
    public var levels: ClosedRange<Int>

    public init(compare: [ChoiceOption], placement: [ChoiceOption], menuBar: [ChoiceOption], menuBarOff: String, levels: ClosedRange<Int> = 1...999) {
        self.compare = compare; self.placement = placement; self.menuBar = menuBar; self.menuBarOff = menuBarOff; self.levels = levels
    }
}

/// A pop-up in a settings row's value column.
struct ChoiceMenu: View {
    let options: [ChoiceOption]
    let selection: String
    let choose: (String) -> Void

    var body: some View {
        Menu {
            ForEach(options) { o in
                Toggle(o.title, isOn: Binding(get: { o.id == selection }, set: { _ in choose(o.id) }))       // the menu's own tick
            }
        } label: {
            MenuWell(text: options.first { $0.id == selection }?.title ?? "", fill: true)
        }
        .faceMenuFill()
        .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
    }
}

public struct CapacitySettingsCard: View {
    @ObservedObject var feed: Feed<CapacityChoices>
    let options: CapacityOptions
    let change: (CapacityChoices) -> Void
    let appear: () -> Void
    @Environment(\.face) private var face

    public init(feed: Feed<CapacityChoices>, options: CapacityOptions, change: @escaping (CapacityChoices) -> Void, appear: @escaping () -> Void = {}) {
        self.feed = feed; self.options = options; self.change = change; self.appear = appear
    }

    private func set(_ edit: (inout CapacityChoices) -> Void) {
        var c = feed.value
        edit(&c)
        change(c)
    }

    public var body: some View {
        InSettingsColumn { width in card(stacked: width < SRow<EmptyView>.stackBelow) }
            .onAppear(perform: appear)
    }

    private func card(stacked: Bool) -> some View {
        let c = feed.value
        return SCard(title: "Capacity", info: "Capacity across accounts: how much is left now across every account, what comes back at each weekly reset, and whether that covers what you use. These are the display choices; what you pay is in Billing.") {
            SRow(label: "Compare with", info: "100% is one full week of this plan. A full week of a smaller plan adds its share of it.", first: true, stacked: stacked) {
                ChoiceMenu(options: options.compare, selection: c.compared) { v in set { $0.compared = v } }
            }
            SRow(label: "On the Dashboard", info: "Where the capacity card sits: top of the Dashboard, first card, above usage history, in the top panel, or off.", stacked: stacked) {
                ChoiceMenu(options: options.placement, selection: c.placement) { v in set { $0.placement = v } }
            }
            SRow(label: "Menu bar item", info: "The total and the next reset, in the menu bar: always, only when little is left, or off. It lights up below the level you set.", stacked: stacked) {
                HStack(spacing: 8) {
                    ChoiceMenu(options: options.menuBar, selection: c.menuBar) { v in set { $0.menuBar = v } }
                    if c.menuBar != options.menuBarOff {
                        HStack(alignment: .rowLine, spacing: 3) {
                            SField(placeholder: "30", text: .constant(String(c.menuBarBelow)), width: 34,
                                   transform: { String($0.filter(\.isNumber).prefix(3)) },
                                   commit: { text in
                                       guard let n = Int(text), options.levels.contains(n) else {
                                           return "A number from \(options.levels.lowerBound) to \(options.levels.upperBound)"
                                       }
                                       set { $0.menuBarBelow = n }
                                       return nil
                                   })
                            .id(c.menuBarBelow)
                            Text("%").font(.system(size: 12)).foregroundStyle(face.muted).alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
                        }
                        .help("The item lights up when less than this much of the compared plan's week is left, and also less than the same share of what all your accounts hold when full. So one Pro account beside an Ultra comparison lights it up only when that account is nearly spent, not all week.")
                    }
                }
            }
            SRow(label: "In the launcher", info: "The capacity block on top of the launcher, above the search field.", stacked: stacked) {
                SSwitch(isOn: Binding(get: { c.launcher }, set: { v in set { $0.launcher = v } }), on: "shown", off: "hidden")
            }
            // the line is long: it takes the card's width under its label
            SRow(label: "Plan sizes", info: "From each account's usage tier in Claude Code's record, against the plan you compare with.", stacked: true) {
                Text(c.planSizes).font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
            // where the widget is: one plain line (its look is the Widget card's, under General ▸ Widget)
            SRow(label: "Widget", info: "The Capacity widget comes in three sizes. It takes the look chosen under Widget.", stacked: true) {
                Text(Self.widgetLine).font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            }
        }
    }

    /// Where the Capacity widget is added (the same way as the Claude usage widget).
    static let widgetLine = "There is a Capacity widget too: click the date in the menu bar, then Edit Widgets, and add Capacity."
}
