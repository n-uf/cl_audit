// audit_ui · Billing's views: the one editor (`BillingFields`: renewal or end date, price, the billing and capacity switches, for one account), the
// Billing card of Settings ▸ General (one row per paid account, a total under them) and the same fields on an account's own page.
// All read and write the one `BillingSource` (BillingValues.swift), so an edit in one place shows in the others at once.
import AppKit
import cl_ui
import SwiftUI

/// Items one after the other, wrapping to the next line when the width runs out. The items keep their identity when the line breaks
/// differ (a field being typed in isn't remade when the card gets narrower). `lastToEnd`: on a line of two or more, the last item
/// sits at the line's far end.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6
    var lastToEnd = false
    /// The first item has the line to itself, the whole width (what is in it can sit at the far end), and the rest start under it.
    var firstOwnLine = false
    /// An item no taller than this is centred in it; a taller one (a field with its hint under it) starts at the top.
    var rowHeight: CGFloat = 26

    /// `reach`: how far the line draws, spills included (what the layout has to be given again, or the line would break elsewhere).
    struct Line { var items: [Int] = []; var width: CGFloat = 0; var reach: CGFloat = 0; var height: CGFloat = 0 }

    /// How far an item draws past its right edge while it needs to (a field's hint, under the field): it is part of the item's place, so
    /// the item starts a new line when it would not fit with it, but it does not widen the item or move what follows.
    struct Spill: LayoutValueKey { static let defaultValue: CGFloat = 0 }

    func spills(_ subviews: Subviews) -> [CGFloat] { subviews.map { $0[Spill.self] } }

    func lines(_ sizes: [CGSize], spills: [CGFloat] = [], width: CGFloat) -> [Line] {
        var out: [Line] = []
        var cur = Line()
        for (i, s) in sizes.enumerated() {
            let add = (cur.items.isEmpty ? 0 : spacing) + s.width
            let spill = i < spills.count ? spills[i] : 0
            if !cur.items.isEmpty, cur.width + add + spill > width || (firstOwnLine && i == 1) { out.append(cur); cur = Line() }
            cur.width += (cur.items.isEmpty ? 0 : spacing) + s.width
            cur.reach = max(cur.reach, cur.width + spill)
            cur.height = max(cur.height, s.height)
            cur.items.append(i)
        }
        if !cur.items.isEmpty { out.append(cur) }
        return out
    }

    /// Each item's size: its own, or, when it is wider than the width, what it takes at that width (an item that wraps itself).
    func fit(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.indices.map { i in
            let v = subviews[i]
            let ideal = v.sizeThatFits(.unspecified)
            if firstOwnLine, i == 0, width.isFinite {
                return CGSize(width: width, height: v.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
            }
            return ideal.width > width ? v.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.map { $0.isFinite ? $0 : CGFloat.infinity } ?? .infinity
        let sizes = fit(subviews, width: w)
        let ls = lines(sizes, spills: spills(subviews), width: w)
        let content = ls.map(\.reach).max() ?? 0
        let height = ls.map(\.height).reduce(0, +) + CGFloat(max(ls.count - 1, 0)) * lineSpacing
        return CGSize(width: lastToEnd && w.isFinite ? max(content, w) : content, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = fit(subviews, width: bounds.width)
        var y = bounds.minY
        for line in lines(sizes, spills: spills(subviews), width: bounds.width) {
            var x = bounds.minX
            for (n, i) in line.items.enumerated() {
                let s = sizes[i]
                let dy = s.height <= rowHeight ? (min(line.height, rowHeight) - s.height) / 2 : 0
                let atEnd = lastToEnd && line.items.count > 1 && n == line.items.count - 1
                let px = atEnd ? max(x, bounds.maxX - s.width) : x
                subviews[i].place(at: CGPoint(x: px, y: y + dy), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
                x += s.width + spacing
            }
            y += line.height + lineSpacing
        }
    }
}

/// The one editor of an account's billing: when it renews (or, cancelled, ends), what it costs a month, and two switches: billing
/// (lit: Active, off: Cancelled) and capacity (whether it counts in Capacity).
/// Every edit is written at once, through the source the view tree carries (`.billing(_:)`); the fields follow it, so another place
/// showing the same account changes with them. What it draws is the account's own (BillingAccount): the date and price fields where it
/// has them (`hasFields`, `showsPrice`), the billing switch on a plan that is billed (`showsChoice`), the capacity switch on every
/// account that is in Capacity (`showsCapacity`); a team seat has its one line and the capacity switch; an ended plan with nothing
/// typed and an account with no plan have one line of words, and no control.
public struct BillingFields: View {
    let key: String
    @Environment(\.billingSource) private var source

    public init(key: String) { self.key = key }

    public var body: some View {
        if let source { BillingFieldsBody(source: source, key: key) }
    }
}

private struct BillingFieldsBody: View {
    @ObservedObject var source: BillingSource
    let key: String
    @Environment(\.face) private var face

    var body: some View {
        if let a = source.account(key) {
            let parts = BillingParts(a)
            if !parts.plainOnly {
                // Columns of fixed widths, so dates, prices and switches line up from row to row. What a field's hint ("Return saves ·
                // Esc undoes": under the field, as wide as it is) needs beyond its column is a `Spill`: the layout keeps room for it
                // (an item that would not have it starts the next line) and draws nothing there, so typing moves nothing. A column a
                // row doesn't have is left empty, not closed up.
                // Three items: the date, the price, the two switches; in a narrow card the price (with its hint) goes under the
                // date, and the switches after it, each in its own column.
                WrapLayout(spacing: BillingColumns.gap, lineSpacing: 6) {
                    if parts.date {
                        column(dateField(a), BillingColumns.date, spill: BillingColumns.dateSpill)
                        if parts.price { column(priceField(a), BillingColumns.price, spill: BillingColumns.priceSpill) }
                        else if parts.switches { column(gapColumn(BillingColumns.price), BillingColumns.price, spill: BillingColumns.priceSpill) }
                    } else if parts.seatLine, let line = BillingText.plainLine(a, now: Date()) {
                        // a team seat: its one line takes the room of the date and the price
                        Text(line).font(.system(size: 11.5)).foregroundStyle(face.muted).lineLimit(1)
                            .frame(width: BillingColumns.date + BillingColumns.gap + BillingColumns.price, alignment: .leading)
                    }
                    if parts.switches {
                        HStack(alignment: .rowLine, spacing: BillingColumns.gap) {
                            // (an ended plan says "Ended": no billing switch on it, it would only sit dimmed)
                            // (a switch is as wide as its column and no wider: while it changes it says "turning off…", which the column
                            // cuts short, not into the next switch)
                            if parts.billing { choice(a) } else { gapColumn(BillingColumns.billing) }
                            if parts.capacity { capacity(a) } else { gapColumn(BillingColumns.capacity) }
                        }
                    }
                }
            } else if let line = BillingText.plainLine(a, now: Date()) {
                Text(line).font(.system(size: 11.5)).foregroundStyle(face.muted)
            }
        }
    }

    /// A field's column: its width whatever the field holds (the hint under it runs on to the right: its `spill`), and at least a row's
    /// height with the field at the same place in it, hint or none, so a field never moves when its hint comes.
    private func column(_ v: some View, _ width: CGFloat, spill: CGFloat) -> some View {
        v.frame(width: width, alignment: .leading)
            .padding(.top, BillingColumns.fieldTop).frame(minHeight: BillingColumns.rowHeight, alignment: .top)
            .layoutValue(key: WrapLayout.Spill.self, value: spill)
    }

    /// A column this row doesn't have: its room, left empty, so what follows keeps its place.
    private func gapColumn(_ width: CGFloat) -> some View {
        Color.clear.frame(width: width, height: 1).alignmentGuide(.rowLine) { _ in 0 }
    }

    private func dateField(_ a: BillingAccount) -> some View {
        let now = Date()
        return HStack(alignment: .rowLine, spacing: 6) {
            // a column of its own, wide enough for the longest verb, so the date field starts at the same place in every row
            Text(BillingText.verb(a)).font(.system(size: 11.5)).foregroundStyle(a.kind == .ends ? face.caution : face.muted)
                .frame(width: BillingColumns.verb, alignment: .leading)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            SField(placeholder: a.kind == .notBilled ? "end date" : "date", text: .constant(a.date.map { BillingText.day($0, now: now) } ?? ""), width: BillingColumns.dateField,
                   commit: { text in
                       switch BillingText.parseDay(text, now: now) {
                       case .invalid: return BillingText.dateProblem
                       case .clear: source.edit(key, .date(nil)); return nil
                       case .set(let d): source.edit(key, .date(d)); return nil
                       }
                   })
            .id(a.date)                 // the saved date changed (here or in another place): the field starts from it
            // (the field is its own width, whatever its hint under it: the hint runs on to the right, past the column)
            .frame(width: BillingColumns.dateField, alignment: .leading)
            // always there (hidden when the date is the person's), so the fields of the rows line up
            Text("est.").font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize()
                .frame(width: BillingColumns.est, alignment: .leading)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
                .opacity(a.estimated ? 1 : 0)
                .help(a.estimated ? "Estimated: the same day each month as the subscription's start. Type a date to set it yourself." : "")
        }
    }

    /// The price field holds text that isn't saved yet.
    @State private var draft = false

    private func priceField(_ a: BillingAccount) -> some View {
        HStack(alignment: .rowLine, spacing: 3) {
            Text("$").font(.system(size: 12)).foregroundStyle(face.muted).fixedSize()
                .frame(width: BillingColumns.dollar, alignment: .leading)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            // the plan's list price is the field's hint, never its text: only a typed price is text; clearing the field returns to the list price
            SField(placeholder: BillingText.pricePlaceholder(a), text: .constant(BillingText.priceText(a)), width: BillingColumns.priceField,
                   // (`draft`: the field holds text not saved yet: the "list" mark steps aside, so a long price never runs under it)
                   transform: { let t = String($0.prefix(9)); draft = !t.isEmpty; return t },
                   commit: { text in
                       switch BillingText.parseMoney(text) {
                       case .invalid: return "A price like 200 or 12.50"
                       case .clear: draft = false; source.edit(key, .price(nil)); return nil
                       case .set(let v): draft = false; source.edit(key, .price(v)); return nil
                       }
                   },
                   cancel: { draft = false })
            .id(BillingText.priceText(a) + (a.priceIsDefault ? "·list" : ""))
            .frame(width: BillingColumns.priceField, alignment: .leading)
            // the list price is marked as the date's estimate is ("est."): a muted word at the field's far end, inside its own width (the field's
            // hint is the system's, which draws as typed text on this skin, so the word is what tells the two apart)
            .overlay(alignment: .topTrailing) {
                Text(BillingText.listMark).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize()
                    .padding(.top, 5).padding(.trailing, 2).allowsHitTesting(false).accessibilityHidden(true)
                    .opacity(a.priceIsDefault && !draft ? 1 : 0)
            }
        }
        .help(a.priceIsDefault ? BillingText.listPriceHelp : "What this plan costs a month.")
    }

    /// The billing switch: lit, the plan is billed (Active); off, it is Cancelled.
    private func choice(_ a: BillingAccount) -> some View {
        BillingSwitch(isOn: Binding(get: { !a.cancelled }, set: { source.edit(key, .cancelled(!$0)) }), word: BillingText.billingSwitch, width: BillingColumns.billing)
            .help("Nothing on this Mac says a plan was cancelled: this is your switch. Off, the plan is cancelled: the date is the day it ends, and the account leaves the totals after it.")
    }

    /// The capacity switch: lit, the account counts in Capacity; off, it is left out of every total there. Money is not touched.
    private func capacity(_ a: BillingAccount) -> some View {
        BillingSwitch(isOn: Binding(get: { a.counted }, set: { source.edit(key, .counted($0)) }), word: BillingText.capacitySwitch, width: BillingColumns.capacity)
            .help("Whether this account counts in Capacity: its total, the timeline, the widget, the menu bar item and the launcher block. Off, it is left out of all of them. This list's month total still counts what it pays.")
    }
}

/// A switch in its column: as wide as the column and no wider. While it changes it says "turning off…" (66 pt, more than the column
/// holds beside the key): the column cuts that short, so it never runs onto the next switch. `moment`: a picture of a change under way.
struct BillingSwitch: View {
    @Binding var isOn: Bool
    let word: String
    let width: CGFloat
    var moment: SSwitch.Moment? = nil

    var body: some View {
        SSwitch(isOn: $isOn, on: word, off: word, moment: moment).frame(width: width, alignment: .leading)
    }
}

/// The widths of the columns of an account's fields. The same in every row, so what is in a column lines up from row to row; an item
/// is as wide as its column, whatever it holds. What a field's hint draws past its column (to the right, under the field) is its spill:
/// the layout keeps that room (WrapLayout.Spill), and nothing else moves for it.
public enum BillingColumns {
    static let gap: CGFloat = 8
    /// "Renews" is the longest verb (Renews, Ends, Ended) at 11.5 pt.
    static let verb: CGFloat = 44
    public static let est: CGFloat = 20
    static let dateField: CGFloat = 72
    /// verb, 6, the date field, 6, "est."
    static let date: CGFloat = verb + 6 + dateField + 6 + est
    static let dollar: CGFloat = 8
    static let priceField: CGFloat = 52
    /// "$", 3, the price field
    static let price: CGFloat = dollar + 3 + priceField
    /// The lamp key (30), its gap (8) and the word ("billing", 33 pt).
    static let billing: CGFloat = 72
    /// …and "capacity" (46 pt).
    static let capacity: CGFloat = 86
    /// A row's height, and where a field sits in it (centred): the same with a hint under it or none.
    static let rowHeight: CGFloat = 26
    static let fieldTop: CGFloat = 2.5
    /// How far a field's hint reaches from the field's left edge: "Return saves · Esc undoes" or a problem's words, whole (measured
    /// in the pictures: Checks/render).
    public static let hint: CGFloat = 156
    static let dateSpill: CGFloat = verb + 6 + hint - date
    static let priceSpill: CGFloat = dollar + 3 + hint - price
}

/// What is recorded about the plan and needs a look: one amber sentence under the fields, so it moves none of them. Nothing without one.
struct BillingReview: View {
    let text: String?
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            if let text { SRowLine(text: text, color: face.caution).padding(.bottom, 2).transition(.opacity) }
        }
        .animation(still ? nil : .easeInOut(duration: 0.2), value: text)
    }
}

/// One account's row: its name and plan, then its fields, or, for a team seat or a plan that ended, one line and no choice.
struct BillingRow: View {
    let account: BillingAccount
    var first = false
    @Environment(\.face) private var face

    var body: some View {
        VStack(spacing: 0) {
            if !first { EngravedRule() }
            // the name on its own line at every width (its lead at the line's far end), the fields under it from the left edge: in
            // a narrow card too, so a field's hint has the whole width to run in
            WrapLayout(spacing: 12, lineSpacing: 4, firstOwnLine: true) {
                HStack(spacing: 12) {
                    name
                    Spacer(minLength: 0)
                    if let lead = BillingText.lead(account, now: Date()) { Text(lead).font(.system(size: 11.5)).foregroundStyle(face.muted) }
                }
                BillingFields(key: account.key)         // (a row with no fields says its one line there)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .opacity(account.kind == .ended ? 0.55 : 1)
            BillingReview(text: account.review)
        }
    }

    private var name: some View {
        HStack(spacing: 5) {
            Text(account.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text).lineLimit(1)
            if !account.plan.isEmpty { Text(account.plan).font(.system(size: 11)).foregroundStyle(face.muted).lineLimit(1) }
        }
    }
}

/// Settings ▸ General ▸ Billing: every paid account on one list, so a renewal date, a price or a cancellation is quick to fix. One row
/// per account, not per profile; the month's total under them. `appear`: the app reads the accounts again when the card shows.
public struct BillingCard: View {
    @ObservedObject var source: BillingSource
    let appear: () -> Void
    let disappear: () -> Void
    @Environment(\.face) private var face

    public init(source: BillingSource, appear: @escaping () -> Void = {}, disappear: @escaping () -> Void = {}) {
        self.source = source; self.appear = appear; self.disappear = disappear
    }

    public var body: some View {
        SCard(title: "Billing", info: "Every paid account on one list, so a renewal date, a price or a cancellation is quick to fix. A renewal date marked est. is worked out from the subscription's start, the same day each month; type a date to correct it. A price marked list is the plan's list price (Ultra 200, Max 100, Pro 20 a month), counted until you type your own; clear the field to go back to it. Nothing cl_audit can read says a plan was cancelled, so billing is your switch: lit until you switch it off. The capacity switch leaves an account out of Capacity's totals; this list's month total still counts what it pays. A team seat is paid by its organisation, so it has only the capacity switch.") {
            if source.accounts.isEmpty {
                SRowLine(text: "No paid account yet. A plan shows here once a profile is signed in to it.")
            }
            ForEach(Array(source.accounts.enumerated()), id: \.element.key) { n, a in
                BillingRow(account: a, first: n == 0)
            }
            if let t = source.total, !source.accounts.isEmpty {
                let (month, amounts) = BillingText.total(t)
                VStack(spacing: 0) {
                    EngravedRule()
                    WrapLayout(spacing: 12, lineSpacing: 2, lastToEnd: true) {
                        Text(month).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
                        Text(amounts).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text).monospacedDigit()
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let note = BillingText.unpriced(t.unpriced) { SRowLine(text: note) }
                if let note = BillingText.noRenewalDay(t.noRenewalDay) { SRowLine(text: note) }
                if let note = BillingText.creditsUnknown(t.creditsUnknown) { SRowLine(text: note) }
            }
        }
        .environment(\.billingSource, source)
        .onAppear(perform: appear)
        .onDisappear(perform: disappear)
    }
}

/// The account's own page (Settings ▸ a profile ▸ Accounts): the same fields under the account in use. Draws nothing for an account
/// that isn't a paid plan of yours (no billing, or none known).
public struct AccountBilling: View {
    let profile: String
    @ObservedObject var source: BillingSource
    let appear: () -> Void
    let disappear: () -> Void
    @Environment(\.face) private var face

    /// `profile`: the profile whose page it is; its account is found by it (the rows arrive once the app has read them).
    /// `appear` / `disappear`: the app counts the places showing billing (it reads the accounts again only while one is shown).
    public init(profile: String, source: BillingSource, appear: @escaping () -> Void = {}, disappear: @escaping () -> Void = {}) {
        self.profile = profile; self.source = source; self.appear = appear; self.disappear = disappear
    }

    public var body: some View {
        // (a container that is always there, with a zero-size marker in it: with no account yet the `if` draws nothing, and a view
        // that draws nothing never appears, so on a fresh launch the rows would never be asked for)
        VStack(spacing: 0) {
            if let a = source.account(profile: profile) {
                let key = a.key
                WrapLayout(spacing: 10, lineSpacing: 4) {
                    Text("Billing").font(.system(size: 12.5)).foregroundStyle(face.soft)
                    if let lead = BillingText.lead(a, now: Date()) { Text(lead).font(.system(size: 11.5)).foregroundStyle(face.muted) }
                    BillingFields(key: key)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                BillingReview(text: a.review)
            }
            Color.clear.frame(width: 0, height: 0).onAppear(perform: appear).onDisappear(perform: disappear)
        }
        .environment(\.billingSource, source)
    }
}
