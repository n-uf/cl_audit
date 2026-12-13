// audit_ui · the Capacity widget (docs/design/capacity-widget-sketch.html, "The widget"): what is left, how many accounts are full, the
// timeline, what changes next, whether it covers what you use, and the month, in three sizes. It draws one frame of the file
// (CapacityWidgetValue.swift) at one moment (`now`: the widget's entry), with the timeline of the Dashboard's card
// (CapacityChartView) and the card's own words (CapacityWords). The plate behind it, and the colours the widget takes from the plate, are the
// widget's (`ink`): this draws on whatever it is put on.
//
// With no frame (the file isn't there, isn't ours or is of a version this build doesn't know) it says "Open cl_audit", and nothing else.
import SwiftUI

public struct CapacityWidgetView: View {
    let frame: CapacityWidgetFrame?
    let now: Date
    let size: CapacityWidgetSize
    let ink: CapacityInk
    let calendar: Calendar
    let locale: Locale

    public init(frame: CapacityWidgetFrame?, now: Date, size: CapacityWidgetSize, ink: CapacityInk,
                calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) {
        self.frame = frame; self.now = now; self.size = size; self.ink = ink; self.calendar = calendar; self.locale = locale
    }

    public static let openWords = "Open cl_audit"

    public var body: some View {
        Group {
            if let f = frame, f.kind == .ready { ready(f) } else { message(frame) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let f = frame else { return "Capacity: open cl_audit to see it." }
        return f.spoken(now: now, calendar: calendar, locale: locale) + (size == .large ? " " + (f.chart?.summary ?? "") : "")
    }

    // MARK: the parts

    private var soft: Color { ink.soft }
    private func font(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: s, weight: w) }

    private func head(_ meta: String?, caution: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("CAPACITY").font(font(11.5, .bold)).tracking(1.4).foregroundStyle(ink.text).lineLimit(1)
            Spacer(minLength: 4)
            if let meta { Text(meta).font(font(10.5)).foregroundStyle(caution ? ink.caution : soft).lineLimit(1).minimumScaleFactor(0.85) }
        }
    }

    /// "188" and "%", the sketch's big number; "<1" for what is left but under one half of one percent.
    private func number(_ f: CapacityWidgetFrame, _ points: CGFloat) -> some View {
        let t = CapacityWords.percent(f.total)
        let digits = t.hasSuffix("%") ? String(t.dropLast()) : t
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(digits).font(.system(size: points, weight: .heavy)).monospacedDigit()
            Text("%").font(.system(size: points / 2, weight: .bold))
        }
        .foregroundStyle(ink.text).lineLimit(1).minimumScaleFactor(0.6)
    }

    private func color(_ k: CapacityRun.Kind) -> Color {
        switch k {
        case .plain, .muted, .name: return soft
        case .strong: return ink.text
        case .good: return ink.back
        case .caution: return ink.caution
        }
    }

    private func runs(_ rs: [CapacityRun]) -> Text {
        rs.reduce(Text("")) { acc, r in
            var t = Text(r.text).foregroundColor(color(r.kind))
            if case .strong = r.kind { t = t.fontWeight(.semibold) }
            return acc + t
        }
    }

    /// One counted account's week as a small cell: wide for the compared plan, filled by what is left of its own.
    private func cells(_ f: CapacityWidgetFrame) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(f.cells.enumerated()), id: \.offset) { _, c in
                let w: CGFloat = c.wide ? 24 : 14
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(ink.text.opacity(0.14))
                    if let l = c.level { RoundedRectangle(cornerRadius: 2).fill(ink.text.opacity(0.85)).frame(width: w * CGFloat(min(max(l, 0), 1))) }
                }
                .frame(width: w, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    private func when(_ c: CapacityWidgetFrame.Change) -> String {
        c.end ? CapacityWords.weekdayDay(c.at, calendar: calendar, locale: locale) : CapacityWords.moment(c.at, calendar: calendar, locale: locale)
    }
    private func amount(_ c: CapacityWidgetFrame.Change) -> String { c.end && c.amount == 0 ? "ends" : CapacityWords.change(c.amount) }
    private func changeColor(_ c: CapacityWidgetFrame.Change) -> Color { c.end ? ink.caution : ink.back }

    // MARK: a frame with numbers

    @ViewBuilder private func ready(_ f: CapacityWidgetFrame) -> some View {
        switch size {
        case .large: large(f)
        case .medium: medium(f)
        case .small: small(f)
        }
    }

    private func large(_ f: CapacityWidgetFrame) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            head(f.note(now: now), caution: f.isStale(now: now))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                number(f, 40)
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(f.totalWords, id: \.self) { Text($0).font(font(12)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.8) }
                }
            }
            HStack(spacing: 4) {
                Text(f.fullWords).font(font(11)).foregroundStyle(soft).lineLimit(1)
                Spacer(minLength: 4)
                cells(f)
            }
            if let c = f.chart {
                GeometryReader { g in
                    CapacityChartView(chart: nowAt(c), blur: false, height: CapacityChartView.height(plot: max(g.size.height, 60), for: c), ink: ink)
                }
                .frame(minHeight: 90)
            } else {
                Spacer(minLength: 0)
            }
            runs(f.needs(now: now, calendar: calendar, locale: locale)).font(font(11)).lineLimit(1).minimumScaleFactor(0.8)
            if f.spendWords(calendar: calendar, locale: locale) != nil || f.thenRenews(now: now, calendar: calendar, locale: locale) != nil {
                HStack(spacing: 8) {
                    if let s = f.spendWords(calendar: calendar, locale: locale) { Text(s).lineLimit(1) }
                    Spacer(minLength: 4)
                    if let r = f.thenRenews(now: now, calendar: calendar, locale: locale) {
                        // (two payments when they fit, else one: a long name, "hidden address", never cuts a word in half)
                        ViewThatFits(in: .horizontal) {
                            Text(r).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            Text(f.thenRenews(now: now, limit: 1, calendar: calendar, locale: locale) ?? r).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            Text(f.thenRenews(now: now, limit: 1, calendar: calendar, locale: locale) ?? r).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                }
                .font(font(10.5)).foregroundStyle(soft)
            }
            if !f.notCounted.isEmpty {
                Text(f.notCounted.map { $0.name + ": " + $0.reason }.joined(separator: " · ")).font(font(10)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    /// The chart as of `now`: the moment is where the entry is, between the frame's moments (the line, the resets and the days are the frame's).
    private func nowAt(_ c: CapacityChart) -> CapacityChart {
        var c = c
        c.now = min(max(now, c.now), c.to)
        return c
    }

    private func medium(_ f: CapacityWidgetFrame) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // (an old reading says so, in the caution colour, where the count was; the count moves under the number)
            let old = f.staleWords(now: now)
            head(old ?? f.fullWords, caution: old != nil)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    number(f, 40)
                    Text("\(f.unit) week left").font(font(12)).foregroundStyle(soft).lineLimit(1)
                    if old != nil { Text(f.fullWords).font(font(10.5)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.8) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("COMES BACK").font(font(9.5, .bold)).tracking(1.4).foregroundStyle(soft)
                    let next = f.coming(now: now)
                    if next.isEmpty {
                        Text("Nothing in the next days").font(font(11.5)).foregroundStyle(soft).lineLimit(1)
                    }
                    ForEach(Array(next.enumerated()), id: \.offset) { _, c in
                        HStack(spacing: 6) {
                            Text(when(c)).foregroundStyle(soft).frame(width: 64, alignment: .leading)
                            Text(c.end ? c.name + " ends" : c.name).lineLimit(1).foregroundStyle(ink.text)
                            Spacer(minLength: 2)
                            Text(amount(c)).fontWeight(.semibold).monospacedDigit().foregroundStyle(changeColor(c))
                        }
                        .font(font(11.5)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if let v = f.verdict(now: now, calendar: calendar, locale: locale) {
                    Text(v.words).fontWeight(.semibold).foregroundStyle(v.covered ? ink.back : ink.caution).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let s = f.spendShort(now: now, calendar: calendar, locale: locale) { Text(s).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .font(font(10.5))
        }
    }

    private func small(_ f: CapacityWidgetFrame) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            head(nil)
            VStack(alignment: .leading, spacing: 1) {
                number(f, 34)
                Text("\(f.unit) week left").font(font(11.5)).foregroundStyle(soft).lineLimit(1)
                Text(f.fullWords).font(font(10.5)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.8)
                // an old reading says so in words, not only by colour
                if let old = f.staleWords(now: now) { Text(old).font(font(10.5)).foregroundStyle(ink.caution).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if let c = f.coming(now: now, limit: 1).first {
                HStack(spacing: 4) {
                    Text(when(c)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 2)
                    // (a plan's end says "ends": a loss is not a reset that brings something back)
                    Text(c.end ? (c.amount == 0 ? "ends" : "ends " + CapacityWords.change(c.amount)) : amount(c)).fontWeight(.semibold).monospacedDigit().foregroundStyle(changeColor(c))
                }
                .font(font(11))
            }
            if let v = f.verdict(now: now, calendar: calendar, locale: locale) {
                Text(v.covered ? "Covered" : v.words).font(font(11, .semibold)).foregroundStyle(v.covered ? ink.back : ink.caution).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    // MARK: nothing to add up, or no file

    private func message(_ f: CapacityWidgetFrame?) -> some View {
        let title = f.map { size == .small ? ($0.short.isEmpty ? ($0.message?.title ?? "") : $0.short) : ($0.message?.title ?? $0.short) } ?? Self.openWords
        let detail = f == nil ? "to see what is left across your accounts." : f?.message?.detail
        return VStack(alignment: .leading, spacing: 6) {
            head(nil)
            Spacer(minLength: 0)
            Text(title).font(font(size == .small ? 14 : 17, .semibold)).foregroundStyle(ink.text).lineLimit(2).minimumScaleFactor(0.8)
            if size != .small, let d = detail, !d.isEmpty {
                Text(d).font(font(12)).foregroundStyle(soft).lineLimit(size == .large ? 4 : 3).fixedSize(horizontal: false, vertical: true)
            }
            // nothing to add up, but the month's money is still said
            if let f, f.kind == .message, size != .small, let s = f.spendWords(calendar: calendar, locale: locale) {
                Text(s).font(font(12)).foregroundStyle(soft).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
