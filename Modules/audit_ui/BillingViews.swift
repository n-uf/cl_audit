// audit_ui · Billing's views: the one editor (`BillingFields`: renewal or end date, price, Active | Cancelled, for one account), the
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
    /// An item no taller than this is centred in it; a taller one (a field with its hint under it) starts at the top.
    var rowHeight: CGFloat = 26

    struct Line { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    func lines(_ sizes: [CGSize], width: CGFloat) -> [Line] {
        var out: [Line] = []
        var cur = Line()
        for (i, s) in sizes.enumerated() {
            let add = (cur.items.isEmpty ? 0 : spacing) + s.width
            if !cur.items.isEmpty, cur.width + add > width { out.append(cur); cur = Line() }
            cur.width += (cur.items.isEmpty ? 0 : spacing) + s.width
            cur.height = max(cur.height, s.height)
            cur.items.append(i)
        }
        if !cur.items.isEmpty { out.append(cur) }
        return out
    }

    /// Each item's size: its own, or, when it is wider than the width, what it takes at that width (an item that wraps itself).
    func fit(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { v in
            let ideal = v.sizeThatFits(.unspecified)
            return ideal.width > width ? v.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.map { $0.isFinite ? $0 : CGFloat.infinity } ?? .infinity
        let sizes = fit(subviews, width: w)
        let ls = lines(sizes, width: w)
        let content = ls.map(\.width).max() ?? 0
        let height = ls.map(\.height).reduce(0, +) + CGFloat(max(ls.count - 1, 0)) * lineSpacing
        return CGSize(width: lastToEnd && w.isFinite ? max(content, w) : content, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = fit(subviews, width: bounds.width)
        var y = bounds.minY
        for line in lines(sizes, width: bounds.width) {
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

/// The one editor of an account's billing: when it renews (or, cancelled, ends), what it costs a month, and Active | Cancelled.
/// Every edit is written at once, through the source the view tree carries (`.billing(_:)`); the fields follow it, so another place
/// showing the same account changes with them. Draws nothing for an account that has no fields (a team seat, an ended plan, none).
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
        if let a = source.account(key), a.hasFields {
            WrapLayout(spacing: 8, lineSpacing: 6) {
                dateField(a)
                // a plan not billed here has nothing to cancel; a price only while it pays this month (an ended one likewise)
                if a.showsPrice { priceField(a) }
                if a.showsChoice { choice(a) }
            }
        }
    }

    private func dateField(_ a: BillingAccount) -> some View {
        let now = Date()
        return HStack(alignment: .rowLine, spacing: 6) {
            Text(BillingText.verb(a)).font(.system(size: 11.5)).foregroundStyle(a.kind == .ends ? face.caution : face.muted)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            SField(placeholder: a.kind == .notBilled ? "end date" : "date", text: .constant(a.date.map { BillingText.day($0, now: now) } ?? ""), width: 72,
                   commit: { text in
                       switch BillingText.parseDay(text, now: now) {
                       case .invalid: return "Try 22 Dec or 2026-12-22"
                       case .clear: source.edit(key, .date(nil)); return nil
                       case .set(let d): source.edit(key, .date(d)); return nil
                       }
                   })
            .id(a.date)                 // the saved date changed (here or in another place): the field starts from it
            // always there (hidden when the date is the person's), so the fields of the rows line up
            Text("est.").font(.system(size: 10.5)).foregroundStyle(face.muted)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
                .opacity(a.estimated ? 1 : 0)
                .help(a.estimated ? "Estimated: the same day each month as the subscription's start. Type a date to set it yourself." : "")
        }
    }

    private func priceField(_ a: BillingAccount) -> some View {
        HStack(alignment: .rowLine, spacing: 3) {
            Text("$").font(.system(size: 12)).foregroundStyle(face.muted).alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            SField(placeholder: "price", text: .constant(a.price.map(BillingText.amount) ?? ""), width: 52,
                   transform: { String($0.prefix(9)) },
                   commit: { text in
                       switch BillingText.parseMoney(text) {
                       case .invalid: return "A price like 200 or 12.50"
                       case .clear: source.edit(key, .price(nil)); return nil
                       case .set(let v): source.edit(key, .price(v)); return nil
                       }
                   })
            .id(a.price)
        }
        .help(a.priceIsDefault ? "The plan's own price. Type another if yours is different." : "What this plan costs a month.")
    }

    private func choice(_ a: BillingAccount) -> some View {
        PillPicker(options: [false, true], selection: Binding(get: { a.cancelled }, set: { source.edit(key, .cancelled($0)) }),
                   compact: true) { $0 ? "Cancelled" : "Active" }
            .fixedSize()
            .help("Nothing on this Mac says a plan was cancelled: this is your switch. Cancelled, the date is the day it ends, and the account leaves the totals after it.")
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
            WrapLayout(spacing: 12, lineSpacing: 4, lastToEnd: true) {
                name
                if let line = BillingText.plainLine(account, now: Date()) {
                    Text(line).font(.system(size: 11.5)).foregroundStyle(face.muted)
                } else {
                    if let lead = BillingText.lead(account, now: Date()) { Text(lead).font(.system(size: 11.5)).foregroundStyle(face.muted) }
                    BillingFields(key: account.key)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .opacity(account.kind == .ended ? 0.55 : 1)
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
        SCard(title: "Billing", info: "Every paid account on one list, so a renewal date, a price or a cancellation is quick to fix. A renewal date marked est. is worked out from the subscription's start, the same day each month; type a date to correct it. Max and Pro prices are filled in from the plan; Ultra's starts empty until you type it. Nothing cl_audit can read says a plan was cancelled, so that is your switch: Active until you change it. A team seat is paid by its organisation, so it has nothing to set.") {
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
                    if let line = BillingText.plainLine(a, now: Date()) {
                        Text(line).font(.system(size: 11.5)).foregroundStyle(face.muted)
                    } else {
                        if let lead = BillingText.lead(a, now: Date()) { Text(lead).font(.system(size: 11.5)).foregroundStyle(face.muted) }
                        BillingFields(key: key)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Color.clear.frame(width: 0, height: 0).onAppear(perform: appear).onDisappear(perform: disappear)
        }
        .environment(\.billingSource, source)
    }
}
