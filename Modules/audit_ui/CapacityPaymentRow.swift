// audit_ui · the row of payments under the capacity timeline's axis: where money goes out. A payment inside the chart's window is a tick on the
// axis and a label under it ("Work $200", the money as the card says it); when the next one is beyond the window the row says so at the
// chart's right edge ("Work renews 23 Dec · $200 ›"), so the chart always tells when money next goes out.
//
// Pure: the geometry is numbers, checked in Checks/audit_ui. Names reach it already said (`CapacityLabel.drawn`: a hidden address is "hidden
// address", never drawn).
import Foundation

/// The payment due soonest beyond the chart's window: the day, and the payments that fall on it (one per account; several when they share the day).
public struct CapacityNextPay: Equatable, Codable, Sendable {
    public var at: Date
    /// "23 Dec", as the card says a day.
    public var day: String
    public var payments: [CapacityMark]
    public init(at: Date, day: String, payments: [CapacityMark]) { self.at = at; self.day = day; self.payments = payments }
}

enum CapacityPaymentRow {
    /// One payment on the axis: where its tick is, the (drawn) name, what it costs (nil: no price).
    struct Item: Equatable {
        var x: CGFloat
        var name: String?
        var amount: Double?
    }
    /// One label under the axis: its words, where it starts and how wide it is, and where the ticks it stands for are.
    struct Label: Equatable {
        var text: String
        var left: CGFloat
        var width: CGFloat
        var ticks: [CGFloat]
    }

    /// What payments cost together, in words: the sum of the known prices, and what is left out of it ("$200 + 1 unpriced"), so a payment with
    /// no price never takes a known sum away; nil when none has a price.
    static func moneyWords(_ amounts: [Double?]) -> String? {
        let known = amounts.compactMap { $0 }
        guard !known.isEmpty else { return nil }
        let missing = amounts.count - known.count
        return CapacityWords.money(known.reduce(0, +)) + (missing > 0 ? " + \(missing) unpriced" : "")
    }

    /// The words of one or more payments: "Work $200", "Work, Main $400", "Work, Odd $200 + 1 unpriced"; with no price "Work renews"; with no
    /// name "$200".
    static func words(names: [String], amounts: [Double?], withNames: Bool = true) -> String {
        let money = moneyWords(amounts)
        let who = names.joined(separator: ", ")
        if !withNames || who.isEmpty { return money ?? (amounts.count == 1 ? "renews" : "\(amounts.count) renewals") }
        return who + " " + (money ?? "renews")
    }

    /// The labels of the row, left to right: each at its tick (centred, kept inside `reserved…w`), and any two that would touch (a `gap` between)
    /// merged into one that says both ("Work, Main $400") at their middle. Nothing is dropped and no two labels overlap; a label that does not
    /// fit the room gives up its names, then says only the sum.
    static func place(_ items: [Item], reserved: CGFloat, width w: CGFloat, gap: CGFloat = 8, measure: (String) -> CGFloat) -> [Label] {
        struct Group { var items: [Item] }
        // (left to right; two on one x keep the order they came in, so "Work, Main" is never "Main, Work")
        var groups = items.enumerated().sorted { $0.element.x != $1.element.x ? $0.element.x < $1.element.x : $0.offset < $1.offset }
            .map { Group(items: [$0.element]) }
        func text(_ g: Group) -> String {
            let names = g.items.compactMap(\.name), amounts = g.items.map(\.amount)
            let room = max(w - reserved, 0)
            for with in [true, false] {
                let s = words(names: names, amounts: amounts, withNames: with)
                if measure(s) <= room || !with { return s }
            }
            return ""
        }
        func label(_ g: Group) -> Label {
            let s = text(g), wd = measure(s)
            let x = g.items.map(\.x).reduce(0, +) / CGFloat(g.items.count)
            let left = min(max(x - wd / 2, reserved), max(w - wd, reserved))
            return Label(text: s, left: left, width: wd, ticks: g.items.map(\.x))
        }
        var labels = groups.map(label)
        var i = 1
        while i < groups.count {
            if labels[i - 1].left + labels[i - 1].width + gap > labels[i].left {
                groups[i - 1].items += groups[i].items
                groups.remove(at: i); labels.remove(at: i)
                labels[i - 1] = label(groups[i - 1])
                i = max(i - 1, 1)
            } else { i += 1 }
        }
        return labels
    }

    /// The pointer to the next payment beyond the window, in the longest of its forms that fits `width` (each one shorter than the last):
    /// "Work renews 23 Dec · $200 ›", "renews 23 Dec · $200 ›", "23 Dec · $200 ›", "23 Dec ›".
    static func pointer(_ next: CapacityNextPay, names: [String], width w: CGFloat, measure: (String) -> CGFloat) -> String {
        let amounts = next.payments.map { $0.cost }
        let money = moneyWords(amounts).map { " · " + $0 } ?? ""
        let who = names.joined(separator: ", ")
        let forms = [(who.isEmpty ? "" : who + " ") + "renews " + next.day + money + " ›",
                     "renews " + next.day + money + " ›",
                     next.day + money + " ›",
                     next.day + " ›"]
        return forms.first { measure($0) <= w } ?? forms[forms.count - 1]
    }
}
