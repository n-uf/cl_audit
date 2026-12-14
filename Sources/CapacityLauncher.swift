// CapacityLauncher: the app's side of the capacity block on top of the launcher (docs/design/capacity-widget-sketch.html, "The launcher"): the
// model's numbers and the Dashboard card's value turned into the plain value the module's block draws
// (Modules/audit_ui/CapacityLauncherBlock.swift), words included. No view here, no file read and no global state: a model in, a value out, the
// calendar and the locale passed in, and the app's rule for what is an address (`hides`) a seam for the checks.
//
// The block says less than the card and never differently: the total, the count of full accounts and the pace are the card's own words
// (CapacityCardBuilder); only the month's line and the next renewal are worked out here, from the model's lines. A state with no total says
// the card's short words; one still being read says so; no profile, nothing. Nothing is guessed: no pace is "Pace not known yet", never
// a number, and an estimated renewal says "est.".
//
// The words go through CapacityWords (the module's: made once, on the main thread), so build a value on the main thread, from a model
// worked out anywhere.

import audit_ui
import Foundation

enum CapacityLauncherBuilder {
    /// The block's value for a model and the card's value made from it.
    static func value(_ m: Capacity.Model, card: CapacityCardValue, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent,
                      hides: (String) -> Bool = { AddressSettings.hides($0) }) -> CapacityLauncherValue {
        switch card.phase {
        case .loading: return CapacityLauncherValue(phase: .loading)
        case .nothing: return CapacityLauncherValue(phase: .nothing)
        case .ready: break
        }
        // nothing to add up: the card's short words (the top panel's), no timeline
        // (the month's money stays: it is the same whatever is counted)
        guard let total = card.total else {
            let s = m.spend
            var month: [CapacityRun] = []
            if s.total > 0 {
                let mid = s.month.start.addingTimeInterval(s.month.duration / 2)
                month.append(CapacityRun(CapacityWords.monthShort(mid, calendar: calendar, locale: locale) + " " + CapacityWords.money(s.total), .strong))
            }
            return CapacityLauncherValue(phase: .ready, message: card.panel.message, month: month, spoken: card.panel.spoken)
        }
        let now = m.at, t = m.totals, unit = CapacityWords.week(of: m.compared.title)
        func moment(_ d: Date) -> String { CapacityWords.moment(d, calendar: calendar, locale: locale) }
        func day(_ d: Date) -> String { CapacityWords.day(d, now: now, calendar: calendar, locale: locale) }

        // "of an Ultra week · 3 of 5 full": one account says "full" when it is, none when it isn't; what isn't counted and how old
        // the numbers are follow (the card's header line and its note, in one)
        var words = [CapacityRun("of " + unit)]
        var spokenFull = ""
        if t.counted > 1 { words.append(CapacityRun(" · \(t.full) of \(t.counted) full")); spokenFull = ", \(t.full) of \(t.counted) full" }
        else if t.counted == 1, t.full == 1 { words.append(CapacityRun(" · full")); spokenFull = ", full" }
        let missing = t.accounts - t.counted
        if missing > 0 { words.append(CapacityRun(" · \(missing) not counted")); spokenFull += ", \(missing) not counted" }
        var old = ""
        if t.anyStale, let at = t.oldestRead {
            old = "read " + CapacityWords.ago(at, now: now)
            words.append(CapacityRun(" · " + old, .caution)); old = ", " + old
        }

        // what you use, and whether it covers it
        var use: [CapacityRun] = []
        var spokenUse = ""
        if let p = m.pace {
            let n = CapacityWords.percent(p.perWeek)
            use += [CapacityRun("You use "), CapacityRun(n, .strong), CapacityRun(" a week")]
            spokenUse = "You use \(n) a week"
        } else {
            use.append(CapacityRun("Pace not known yet", .muted))
            spokenUse = "Pace not known yet"
        }
        switch m.timeline.cover {
        case .covered:
            use += [CapacityRun(" · "), CapacityRun("covered", .good)]; spokenUse += ", covered"
        case .short(let from):
            let said = from.timeIntervalSince(now) <= 60 ? "nothing left now" : "runs out " + moment(from)
            use += [CapacityRun(" · "), CapacityRun(said, .caution)]; spokenUse += ", " + said
        case .unknown: break
        }

        // what the month comes to (the card's number: plans and credits), and the next renewal
        var month: [CapacityRun] = []
        var spokenMonth = ""
        let s = m.spend
        if s.total > 0 {
            let mid = s.month.start.addingTimeInterval(s.month.duration / 2)
            month.append(CapacityRun(CapacityWords.monthShort(mid, calendar: calendar, locale: locale) + " " + CapacityWords.money(s.total), .strong))
            spokenMonth = CapacityWords.month(mid, calendar: calendar, locale: locale) + " " + CapacityWords.money(s.total)
        }
        // a plan with no price isn't in the total: said, so the total isn't taken for all of it (as the card's note says)
        if !s.unpriced.isEmpty {
            let n = "\(s.unpriced.count) not priced"
            month.append(CapacityRun((month.isEmpty ? "" : " · ") + n, .muted))
            spokenMonth += (spokenMonth.isEmpty ? "" : ", ") + n
        }
        if let next = nextRenewal(m) {
            if !month.isEmpty { month.append(CapacityRun(" · ")) }
            month += [CapacityRun(next.label, .name(hides: hides(next.label))), CapacityRun(" renews " + day(next.date))]
            if next.estimated { month.append(CapacityRun(" est.", .muted)) }
            spokenMonth += (spokenMonth.isEmpty ? "" : ". ") + "Next renewal " + day(next.date) + (next.estimated ? ", estimated" : "")
        }

        // the timeline as the card has it, without its row of payments (the line says the next one)
        var chart = card.chart
        chart?.renewals = []
        chart?.nextPay = nil

        let spoken = "Capacity: \(total) of \(unit) left" + spokenFull + old + ". " + spokenUse + "." + (spokenMonth.isEmpty ? "" : " " + spokenMonth + ".")
        return CapacityLauncherValue(phase: .ready, total: total, words: words, chart: chart, use: use, month: month, caution: t.anyStale, spoken: spoken)
    }

    /// The renewal that comes first: an account that renews (not a cancelled one, nor one whose plan ended), whether or not it counts in the
    /// total (it is paid all the same).
    static func nextRenewal(_ m: Capacity.Model) -> (label: String, date: Date, estimated: Bool)? {
        m.lines.compactMap { l -> (label: String, date: Date, estimated: Bool)? in
            if case .endPassed? = l.excluded { return nil }
            guard l.payment.kind == .renews, let d = l.payment.date, d > m.at else { return nil }
            return (l.label, d, l.payment.estimated)
        }.min { $0.date < $1.date }
    }
}
