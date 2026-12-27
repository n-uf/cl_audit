// CapacityCard: the app's side of the Dashboard's capacity card (docs/design/capacity-widget-sketch.html, "The Dashboard"): the model's numbers
// (Capacity.Model) turned into the plain values the module's views draw (Modules/audit_ui/CapacityValues.swift), words included. No view
// here, no file read and no global state: a model in, a value out, the calendar and the locale passed in, and the app's rule for what is an
// address (`hides`) a seam for the checks. Nothing the model leaves out is guessed: an account it excludes says why in its row, and with no
// account to add up the card says so in words and shows no number.
//
// The words go through CapacityWords (the module's: made once, on the main thread), so build a value on the main thread, from a model
// worked out anywhere.

import audit_ui
import Foundation

enum CapacityCardBuilder {
    /// The card's value for a model.
    /// `prefs`: what the person typed (Billing's rows say from it which accounts have fields to edit: a typed end keeps an ended plan's).
    static func value(_ m: Capacity.Model, prefs: CapacityPrefs = CapacityPrefs(), calendar: Calendar = .autoupdatingCurrent,
                      locale: Locale = .autoupdatingCurrent, hides: (String) -> Bool = { AddressSettings.hides($0) }) -> CapacityCardValue {
        guard !m.lines.isEmpty else { return CapacityCardValue(phase: .nothing) }
        let now = m.at, unit = m.compared.title, t = m.totals
        func moment(_ d: Date) -> String { CapacityWords.moment(d, calendar: calendar, locale: locale) }
        func day(_ d: Date) -> String { CapacityWords.day(d, now: now, calendar: calendar, locale: locale) }
        func name(_ s: String) -> CapacityRun { CapacityRun(s, .name(hides: hides(s))) }
        func names(_ labels: [String]) -> [CapacityRun] {
            labels.enumerated().flatMap { i, s in (i == 0 ? [] : [CapacityRun(", ")]) + [name(s)] }
        }

        // (the one rule of what can be edited is Billing's own: an account has fields where its Billing row has)
        let editable = Set(CapacityBillingRows.rows(m, prefs: prefs).filter(\.hasFields).map(\.key))
        let rows = m.lines.map { row($0, now: now, unit: unit, moment: moment, day: day, hides: hides, editable: editable.contains($0.key)) }
        let accounts = t.accounts == 1 ? "1 account" : "\(t.accounts) accounts"
        let readNote: String = t.oldestRead.map { (t.anyStale ? "oldest read " : "read ") + CapacityWords.ago($0, now: now) } ?? "no reading yet"
        let caption = "Each bar is the account's own week; the number beside it is what it adds, against \(unit). "
            + "A full week of each plan: \(Capacity.planSizesLine(compared: m.compared))."
        let hint = "what each adds, against \(unit)"

        // nothing to add up: said in words, never as a number (the month's money is not capacity's: it stays, as with any total)
        guard t.counted > 0 else {
            let msg = empty(m.lines)
            let money = monthMoney(m, calendar: calendar, locale: locale)
            return CapacityCardValue(phase: .ready, note: accounts + (t.oldestRead == nil ? "" : " · " + readNote), message: msg.message,
                                     needs: money.isEmpty ? [] : [CapacityRun(money)], rows: rows,
                                     rowsHint: hint, caption: caption, panel: CapacityPanel(message: msg.short, spoken: "Capacity: " + msg.message.title + "."),
                                     spoken: msg.message.title + ". " + msg.message.detail + (money.isEmpty ? "" : " " + money + "."))
        }

        let total = CapacityWords.percent(t.left)
        let allFull = t.full == t.counted
        let missing = t.accounts - t.counted
        var words = ["of \(CapacityWords.week(of: unit)) left" + (t.counted == 1 ? " · 1 account" + (allFull ? " · full" : "")
                                                                  : allFull ? " · all \(t.counted) full" : " · \(t.full) of \(t.counted) full")
                     + (missing > 0 ? " · \(missing) not counted" : "")]
        // (full is what the accounts counted say: with one missing, nothing is said of "this week" as a whole)
        words.append(allFull ? (missing > 0 ? "nothing used in the counted \(t.counted == 1 ? "account" : "accounts")" : "nothing used yet this week")
                             : "of \(CapacityWords.percent(t.ceiling)) when \(t.counted == 1 ? "it is" : "all are") full")

        // what you use, whether it covers it, and what the month costs
        var needs: [CapacityRun] = []
        if let p = m.pace {
            needs += [CapacityRun("You use "), CapacityRun(CapacityWords.percent(p.perWeek), .strong), CapacityRun(" a week")]
            if p.accounts < p.of { needs.append(CapacityRun(" (from \(p.accounts) of \(p.of) accounts)", .muted)) }
        } else {
            needs.append(CapacityRun(Self.paceWhy(m), .muted))
        }
        switch m.timeline.cover {
        case .covered:
            needs += [CapacityRun(" · "), CapacityRun(m.timeline.nextBack == nil ? "covered for 7 days" : "covered to every reset", .good)]
        case .short(let from):
            // nothing left at this minute is said as it is, not as a moment it "runs out" at
            needs += [CapacityRun(" · "), CapacityRun(from.timeIntervalSince(now) <= 60 ? "nothing left now" : "runs out " + moment(from), .caution)]
        case .unknown: break
        }
        let s = m.spend
        let money = monthMoney(m, calendar: calendar, locale: locale)
        if !money.isEmpty { needs += [CapacityRun(" · "), CapacityRun(money)] }

        // what the numbers leave out or hold back
        var notes: [[CapacityRun]] = []
        if t.counted < t.accounts {
            let n = t.accounts - t.counted
            notes.append([CapacityRun("\(n) of \(t.accounts) accounts \(n == 1 ? "isn't" : "aren't") counted: the list says why.", .muted)])
        }
        if t.anyStale, let old = t.oldestRead {
            notes.append([CapacityRun("Some numbers are old: the oldest was read \(CapacityWords.ago(old, now: now)). They still count.", .caution)])
        }
        let label: (String) -> String? = { k in m.lines.first { $0.key == k }?.label }
        let unpriced = s.unpriced.compactMap(label)
        if !unpriced.isEmpty {
            notes.append([CapacityRun("No price set for ", .muted)] + names(unpriced) + [CapacityRun(": \(unpriced.count == 1 ? "its plan isn't" : "their plans aren't") in the month's total.", .muted)])
        }
        // a priced plan with no renewal day pays nothing this month (nothing to go by): said as Settings ▸ Billing says it, never left silent
        let noDay = m.lines.filter { $0.payment.kind == .unknown && $0.plan?.isShown == true && $0.payment.price != nil }.map(\.label)
        if !noDay.isEmpty { notes.append([CapacityRun(CapacityWords.noRenewalDayLead, .muted)] + names(noDay) + [CapacityRun(".", .muted)]) }
        let unknownCredits = s.creditsUnknown.compactMap(label)
        if !unknownCredits.isEmpty {
            notes.append([CapacityRun("This month's credits aren't known for ", .muted)] + names(unknownCredits) + [CapacityRun(": the last reading with them is older.", .muted)])
        }

        let chart = Self.chart(m, unit: unit, total: total, calendar: calendar, locale: locale, hides: hides)
        let next = m.timeline.nextBack
        let nextWords = next.map { CapacityWords.change($0.change) + " " + moment($0.at) }
        let second: String? = t.anyStale ? t.oldestRead.map { "read " + CapacityWords.ago($0, now: now) } : t.counted > 1 ? "\(t.full) of \(t.counted) full" : nil
        let cover: String = { switch m.timeline.cover {
            case .covered: return " Your pace is covered."
            case .short(let d): return d.timeIntervalSince(now) <= 60 ? " Nothing is left now." : " At your pace it runs out \(moment(d))."
            case .unknown: return "" } }()
        // (the first words start with "of an Ultra week left": the total goes before them, once)
        let spoken = ([total + " " + words[0]] + words.dropFirst()).map { $0.replacingOccurrences(of: " · ", with: ", ") }.joined(separator: ". ") + "." + cover
        let panelSpoken = "Capacity: \(total) of \(CapacityWords.week(of: unit)) left" + (second.map { ", " + $0 } ?? "")
            + (nextWords.map { ". Next to bring capacity back: " + $0 } ?? "") + "."
        return CapacityCardValue(phase: .ready, note: accounts + " · " + readNote, total: total, totalWords: words, chart: chart, needs: needs, notes: notes,
                                 rows: rows, rowsHint: hint, caption: caption,
                                 panel: CapacityPanel(total: total, next: nextWords, second: second, caution: t.anyStale, spoken: panelSpoken), spoken: spoken)
    }

    /// "December $540 plans + $12 credits": what the month comes to; empty when nothing is spent. Money is not capacity's: it is the same
    /// whatever is counted, so the card says it with a total and without one.
    static func monthMoney(_ m: Capacity.Model, calendar: Calendar, locale: Locale) -> String {
        let s = m.spend
        guard s.plans > 0 || s.credits > 0 else { return "" }
        var money = CapacityWords.month(s.month.start.addingTimeInterval(s.month.duration / 2), calendar: calendar, locale: locale)
        if s.plans > 0 { money += " " + CapacityWords.money(s.plans) + " plans" }
        if s.credits > 0 { money += (s.plans > 0 ? " +" : "") + " " + CapacityWords.money(s.credits) + " credits" }
        return money
    }

    /// Why the pace isn't known: readings that cover three days but whose newest is over a day old, else too little history (the card's
    /// words, and the Capacity widget's).
    static func paceWhy(_ m: Capacity.Model) -> String {
        let counted = m.lines.filter { $0.counted && $0.size != nil }
        let newest = counted.compactMap { $0.history.last(where: { $0.week != nil })?.at }
        let allOld = !newest.isEmpty && newest.allSatisfy { m.at.timeIntervalSince($0) > Capacity.paceStale }
        return allOld ? "Pace not known: the newest readings are more than a day old" : "Pace not known yet: it needs about 3 days of readings"
    }

    // MARK: no account to add up

    /// Why there is no total, in the card's words and, shorter, the top panel's.
    static func empty(_ lines: [Capacity.Line]) -> (message: CapacityMessage, short: String) {
        func all(_ f: (Capacity.Line) -> Bool) -> Bool { lines.allSatisfy(f) }
        // Every account the reader found no plan on (the record may lag and still show the old one)
        if all({ $0.noPlan }) {
            return (CapacityMessage(title: "No account with a plan", detail: "Claude shows no plan on any of these accounts now. An account counts again as soon as it has one."),
                    "No account with a plan")
        }
        // Nothing says there is a plan: none shown, no reading, not even a sign-in that was lost. (A live reading is evidence: its plan's
        // size may be what is missing, not the plan.)
        if all({ !$0.noPlan && $0.plan?.isShown != true && $0.weekUsed == nil && !$0.weekReset && !$0.signedOut }) {
            return (CapacityMessage(title: "No account with a plan", detail: "None of your profiles is signed in to a Claude plan that cl_audit can see. Sign one in and its week is added up here."),
                    "No account with a plan")
        }
        if all({ if case .endPassed? = $0.excluded { return true } else { return false } }) {
            return (CapacityMessage(title: "Every plan has ended", detail: "There is nothing left to add up. An account counts again as soon as it has a plan."), "Plans ended")
        }
        if all({ $0.excluded == .byYou }) {
            return (CapacityMessage(title: "Every account is switched off", detail: "Each one's capacity switch is off in Settings ▸ General ▸ Billing. Switch one on and its week is added up here."),
                    "All switched off")
        }
        if all({ $0.excluded == .noReading }) {
            if all({ $0.signedOut }) {
                return (CapacityMessage(title: "Every account is signed out", detail: "Sign in again and the week is added up here."), "Signed out")
            }
            // (a mix of signed out and no plan has more than one thing to say: the rows say each)
            if all({ !$0.signedOut && !$0.noPlan }) {
                return all({ $0.weekReset })
                    ? (CapacityMessage(title: "No weekly reading yet", detail: "The week has reset. The next read brings the new numbers."), "No reading yet")
                    : (CapacityMessage(title: "No weekly reading yet", detail: "cl_audit adds an account's week up once it has read it. The next read brings it."), "No reading yet")
            }
        }
        if all({ $0.excluded == .unknownSize && !$0.noPlan && !$0.signedOut }) {
            return (CapacityMessage(title: "No plan size known", detail: "Claude's record of these accounts doesn't say how big their plans are, so they can't be added up. Each is listed with its plan."),
                    "Plan size unknown")
        }
        return (CapacityMessage(title: "Nothing to add up yet", detail: "Each account below says why it isn't counted."), "Nothing to add up")
    }

    // MARK: one account's row

    /// An account whose week has reset since its last reading: the numbers were dropped, not zero.
    static let weekResetWords = "Week has reset · waiting for the next read"

    static func row(_ l: Capacity.Line, now: Date, unit: String, moment: (Date) -> String, day: (Date) -> String, hides: (String) -> Bool,
                    editable: Bool = false) -> CapacityRow {
        let plan = l.plan?.isTeam == true ? "Team" : (l.plan?.name?.trimmingCharacters(in: .whitespaces) ?? "")
        var line: [CapacityRun] = []
        var tag: String?
        var money: [CapacityRun] = []
        let pay = l.payment
        if let ex = l.excluded {
            switch ex {
            case .noAccount: line = [CapacityRun("No account known for this profile", .muted)]
            case .unknownSize:
                // the reason the records give comes first; then what is known: a reading or a plan shown without its size, else no plan seen
                line = l.signedOut ? [CapacityRun("Signed out", .caution)]
                    : [CapacityRun(l.noPlan ? "No plan on this account" : l.weekReset ? Self.weekResetWords
                                   : l.plan?.isShown == true || l.weekUsed != nil ? "Plan size not known" : "No plan seen on this account yet", .muted)]
            case .otherAccountsNumbers: line = [CapacityRun("Its numbers were read for another account", .muted)]
            case .noReading:
                line = l.signedOut ? [CapacityRun("Signed out", .caution)]
                    : [CapacityRun(l.noPlan ? "No plan on this account" : l.weekReset ? Self.weekResetWords : "No weekly reading yet", .muted)]
            case .endPassed(let d): line = [CapacityRun("Ended " + day(d), .muted)]; tag = "ended"
            case .byYou: line = [CapacityRun(ex.words, .muted)]
            }
        } else {
            if l.isFull { line.append(CapacityRun("Full")) }
            if let r = l.weekResets { line.append(CapacityRun((l.isFull ? " · resets " : "Resets ") + moment(r))) }
            if l.stale, let at = l.readAt { line.append(CapacityRun((line.isEmpty ? "Read " : " · read ") + CapacityWords.ago(at, now: now), .caution)) }
            if l.unconfirmed { line.append(CapacityRun((line.isEmpty ? "" : " · ") + "account not confirmed", .muted)) }
        }
        // what it pays: a renewal and its price, a cancelled plan's end, an organisation's seat, a plan not billed here
        func price() -> String { pay.price.map { " · " + CapacityWords.money($0) } ?? "" }
        switch pay.kind {
        case .renews:
            if let d = pay.date { money = [CapacityRun("Renews " + day(d)), CapacityRun(pay.estimated ? " est." : "", .muted), CapacityRun(price())] }
        case .ends:
            if tag == nil { tag = "cancelled" }
            if let d = pay.date { money = [CapacityRun((d <= now ? "ended " : "ends ") + day(d))] }
        case .ended:
            tag = "ended"
            if let d = pay.date { money = [CapacityRun(day(d))] }
        case .notBilled:
            money = [CapacityRun("Not billed here" + (pay.date.map { " · ends " + day($0) } ?? ""))]
        case .organisation: money = [CapacityRun("Paid by your organisation", .muted)]
        case .unknown:
            // a plan shown whose renewal day isn't known (Billing lists it, the date waits to be typed): the click needs a text to land on
            if l.plan?.isShown == true { money = [CapacityRun("No renewal day yet", .muted)] }
        case .noBilling: break
        }
        // an end already shown in the line says it once
        if case .endPassed? = l.excluded { money = [] }
        money = money.filter { !$0.text.isEmpty }
        // (an account on several profiles: the row names them all, "Work, Side")
        let others = l.profileNames.dropFirst().map { CapacityRow.Who(name: $0, hides: hides($0)) }
        return CapacityRow(id: l.key, name: l.label, nameHides: hides(l.label), others: others, plan: plan, level: l.counted ? l.weekUsed.map { (100 - $0) / 100 } : nil,
                           adds: l.counted ? (l.left.map(CapacityWords.percent) ?? "–") : "–", line: line, tag: tag, money: money, dim: !l.counted,
                           key: l.key, editable: editable)
    }

    // MARK: the timeline

    static func chart(_ m: Capacity.Model, unit: String, total: String, calendar: Calendar, locale: Locale, hides: (String) -> Bool) -> CapacityChart? {
        let tl = m.timeline
        guard tl.future.count >= 1 else { return nil }
        func points(_ p: [Capacity.Point]) -> [CapacityPoint] { p.map { CapacityPoint(at: $0.at, value: $0.value) } }
        // the solid line is what was, so only where every counted account has readings (Timeline.pastComplete): an account with none, or
        // one that starts late, is held at its value now before that, which isn't what was. It starts where the readings are complete,
        // and is not drawn when no stretch of two points is.
        let past: [CapacityPoint] = {
            let pts = points(tl.past)
            if tl.pastComplete { return pts }
            let counted = m.lines.filter { $0.counted && $0.weekUsed != nil }
            // (a reading with no weekly number is no reading of the week: an account whose history has none is missing, as the model counts it)
            let firsts = counted.map { $0.history.first(where: { $0.week != nil })?.at }
            guard !counted.isEmpty, firsts.allSatisfy({ $0 != nil }), let from = firsts.compactMap({ $0 }).max() else { return [] }
            let kept = pts.filter { $0.at >= from }
            return kept.count > 1 ? kept : []
        }()
        let ticks: [CapacityTick] = tl.events.compactMap { e in
            switch e.kind {
            case .reset:
                // by what the reset brings back, as the panel and the line say it: an account that is full now can still bring capacity back
                // (the pace has used it by then); only a reset that brings nothing is "full"
                let back = e.change > 0
                return CapacityTick(at: e.at, kind: back ? .back : .full, name: e.label, nameHides: hides(e.label), amount: back ? CapacityWords.change(e.change) : "full")
            case .end:
                return CapacityTick(at: e.at, kind: .end, name: e.label, nameHides: hides(e.label), amount: e.change == 0 ? "ends" : "ends " + CapacityWords.change(e.change))
            case .renewal: return nil
            }
        }
        let renewals: [CapacityMark] = tl.events.filter { $0.kind == .renewal }.map {
            CapacityMark(at: $0.at, text: $0.price.map(CapacityWords.money) ?? "renews", name: $0.label, nameHides: hides($0.label), amount: $0.price)
        }
        // none inside the window: the next one beyond it (an account that renews, not a cancelled one nor one whose plan ended; the payments
        // that fall on that day, one per account), which the row under the axis points to
        let nextPay: CapacityNextPay? = {
            guard renewals.isEmpty else { return nil }
            let later = m.lines.compactMap { l -> (line: Capacity.Line, at: Date)? in
                if case .endPassed? = l.excluded { return nil }
                guard l.payment.kind == .renews, let d = l.payment.date, d > tl.to else { return nil }
                return (l, d)
            }
            guard let first = later.map(\.at).min() else { return nil }
            let sameDay = later.filter { calendar.isDate($0.at, inSameDayAs: first) }
            return CapacityNextPay(at: first, day: CapacityWords.day(first, now: tl.from, calendar: calendar, locale: locale),
                                   payments: sameDay.map { p in
                CapacityMark(at: p.at, text: p.line.payment.price.map(CapacityWords.money) ?? "renews", name: p.line.label, nameHides: hides(p.line.label),
                             amount: p.line.payment.price)
            })
        }()
        // the days' starts inside the picture
        let from = past.first?.at ?? tl.from
        var days: [CapacityMark] = []
        var cursor = from
        while days.count < 14, let d = calendar.nextDate(after: cursor, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime), d < tl.to {
            days.append(CapacityMark(at: d, text: CapacityWords.weekday(d, calendar: calendar, locale: locale)))
            cursor = d
        }
        let ceilingTop = tl.ceiling.map(\.value).max() ?? 0
        let backs = ticks.filter { $0.kind == .back }.count
        // how far back the solid line really goes: "two days" only when it does, else the hours (or the day) it covers
        let back: String = {
            guard past.count > 1, let f = past.first else { return "" }
            let span = tl.from.timeIntervalSince(f.at)
            if span >= 44 * 3600 { return "last two days and the " }
            if span >= 20 * 3600 { return "last day and the " }
            let hours = max(1, Int((span / 3600).rounded()))
            return hours == 1 ? "last hour and the " : "last \(hours) hours and the "
        }()
        // (the total and whether the pace is covered are the card's words, said once there; the picture says what only it shows)
        let summary = "Capacity over the " + back + "next \(max(1, Int((tl.to.timeIntervalSince(tl.from) / 86400).rounded()))) days: "
            + "up to \(CapacityWords.percent(ceilingTop)) of \(CapacityWords.week(of: unit)) when every account is full. "
            + (backs == 1 ? "1 reset brings capacity back." : "\(backs) resets bring capacity back.")
        return CapacityChart(from: from, to: tl.to, now: tl.from, past: past, future: points(tl.future), ceiling: points(tl.ceiling), ticks: ticks,
                             days: days, renewals: renewals, unitLabel: "100% · 1 \(unit)", ceilingLabel: CapacityWords.percent(ceilingTop) + " all full", summary: summary, nextPay: nextPay)
    }
}
