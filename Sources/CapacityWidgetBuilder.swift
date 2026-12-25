// CapacityWidgetBuilder: the agent's side of the Capacity widget (docs/design/capacity-widget-sketch.html, "The widget"): the model
// (Capacity.Model) turned into the frames of the file the widget draws (Modules/audit_ui/CapacityWidgetValue.swift). No view, no file
// read and no global state: values in, values out, the time, the calendar, the locale and the app's word on Show emails passed in.
//
// The widget is sandboxed and reads only that file, so everything it draws is worked out here, once, with the app's own arithmetic
// (Capacity.model, CapacityCardBuilder: the card's totals, words, pace, cover, ticks and timeline), never a second implementation:
//   - `moments` says for which moments the model is worked out: now, a few moments after, each time a reading turns old, each reset
//     (a week that has reset, with no new reading, is the card's "not counted", never a made-up number), each plan's end and the
//     month's end;
//   - `models` works the model out at each of them (any thread);
//   - `file` turns them into frames (the words go through CapacityWords, whose formatters are the main thread's: build it there).
//
// What goes in the file is what is drawn. A name that is an address is said as "hidden address" while Show emails is off, and an
// account id never goes in at all (said as "hidden address" too); no key, no profile id, no organisation, nothing from a sign-in.

import AddressPrivacy
import audit_ui
import Foundation

enum CapacityWidgetBuilder {
    /// How many frames at most, and how far ahead a reset, an end or the month's end still gets one.
    static let maxFrames = 24
    static let eventHorizon: TimeInterval = 8 * 86400

    // MARK: names

    /// A name as the file keeps it: an address (it holds an @) as "hidden address" while Show emails is off (`blur`), as it is when it
    /// is on; an account id, or the label of an account whose address isn't known ("account 1a2b3c4d"), never as itself.
    static func said(_ name: String, blur: Bool) -> String {
        if name.contains("@") { return AddressText.sentence(address: name, blur: blur) }
        return AddressSettings.hides(name) ? AddressText.hidden : name
    }

    // MARK: which moments

    /// The moments after `now` the widget gets a frame for, oldest first, at most `maxFrames - 1`: the events first (they change what is
    /// true), then the quiet ones in between (so how long ago a reading was, and the timeline's window, stay close to the moment).
    static func moments(_ m: Capacity.Model, now: Date) -> [Date] {
        let far = now.addingTimeInterval(eventHorizon)
        var events: [Date] = []
        for l in m.lines {
            if let r = l.weekResets, r > now, r < far { events.append(r.addingTimeInterval(1)) }
            if let at = l.readAt, l.counted {
                let old = at.addingTimeInterval(Capacity.staleAfter + 1)
                if old > now, old < far { events.append(old) }
            }
            // the moment the account's use stops counting toward the pace (its newest reading is a day old): "covered" is no longer said
            if l.counted, let newest = l.history.last(where: { $0.week != nil })?.at {
                let turn = newest.addingTimeInterval(Capacity.paceStale + 1)
                if turn > now, turn < far { events.append(turn) }
            }
            if [.ends, .notBilled].contains(l.payment.kind), let d = l.payment.date, d > now, d < far { events.append(d.addingTimeInterval(1)) }
        }
        let monthEnd = m.spend.month.end.addingTimeInterval(1)
        if monthEnd > now, monthEnd < far { events.append(monthEnd) }
        let quiet = [5, 15, 60, 120, 180].map { now.addingTimeInterval(Double($0) * 60) }
        // (a moment within a minute of another is the same moment)
        var all: [(at: Date, event: Bool)] = (events.map { (at: $0, event: true) } + quiet.map { (at: $0, event: false) }).sorted { $0.at < $1.at }
        var kept: [(at: Date, event: Bool)] = []
        for item in all {
            if let last = kept.last, item.at.timeIntervalSince(last.at) < 60 {
                if item.event && !last.event { kept[kept.count - 1] = item }
                continue
            }
            kept.append(item)
        }
        all = kept
        while all.count > maxFrames - 1, let i = all.lastIndex(where: { !$0.event }) { all.remove(at: i) }
        return Array(all.prefix(maxFrames - 1)).map(\.at)
    }

    /// The model at now and at each of its moments (any thread).
    static func models(_ inputs: [Capacity.ProfileInput], prefs: CapacityPrefs, now: Date, calendar: Calendar) -> [Capacity.Model] {
        let first = Capacity.model(inputs, prefs: prefs, now: now, calendar: calendar)
        return [first] + moments(first, now: now).map { Capacity.model(inputs, prefs: prefs, now: $0, calendar: calendar) }
    }

    // MARK: the file

    /// The file for these models (the first is now's). Main thread: the words' formatters are.
    static func file(_ models: [Capacity.Model], prefs: CapacityPrefs, blur: Bool, calendar: Calendar = .autoupdatingCurrent,
                     locale: Locale = .autoupdatingCurrent, written: Date) -> CapacityWidgetFile {
        CapacityWidgetFile(written: written, frames: models.map { frame($0, prefs: prefs, blur: blur, calendar: calendar, locale: locale) })
    }

    /// One moment's frame.
    static func frame(_ m: Capacity.Model, prefs: CapacityPrefs, blur: Bool, calendar: Calendar, locale: Locale) -> CapacityWidgetFrame {
        var f = CapacityWidgetFrame(at: m.at)
        let t = m.totals, now = m.at, unit = m.compared.title
        f.unit = unit; f.accounts = t.accounts; f.counted = t.counted
        guard !m.lines.isEmpty else {
            f.kind = .message
            if m.allDisabled {
                f.message = CapacityMessage(title: ActiveProfiles.allDisabledTitle, detail: "Turn a profile on in cl_audit's Settings and its week is added up here.")
                f.short = ActiveProfiles.allDisabledTitle
                return f
            }
            f.message = CapacityMessage(title: "No profiles yet", detail: "Add a profile in cl_audit and its week is added up here.")
            f.short = "No profiles yet"
            return f
        }
        guard t.counted > 0 else {
            let e = CapacityCardBuilder.empty(m.lines)
            f.kind = .message; f.message = e.message; f.short = e.short
            // (the month's money stays: it is the same whatever is counted; plans with no price are not said here, as the card's and
            // the launcher's message forms don't say them: with nothing priced there is no money line at all)
            let s = m.spend
            f.spend = .init(month: s.month.start.addingTimeInterval(s.month.duration / 2), plans: s.plans, credits: s.credits, unpriced: 0)
            return f
        }
        func moment(_ d: Date) -> String { CapacityWords.moment(d, calendar: calendar, locale: locale) }
        func day(_ d: Date) -> String { CapacityWords.day(d, now: now, calendar: calendar, locale: locale) }
        f.total = t.left; f.ceiling = t.ceiling; f.full = t.full
        f.cells = m.counted.map { l in
            CapacityWidgetFrame.Cell(level: l.weekUsed.map { (100 - $0) / 100 }, wide: (l.size ?? 0) >= 1)
        }
        f.readAt = t.oldestRead
        f.staleAfter = Capacity.staleAfter
        // an account left out says why in the card's own words (its row's line)
        f.notCounted = m.lines.filter { !$0.counted }.map { l in
            let row = CapacityCardBuilder.row(l, now: now, unit: unit, moment: moment, day: day, hides: { _ in false })
            return CapacityWidgetFrame.NotCounted(name: said(l.label, blur: blur), reason: row.line.map(\.text).joined().trimmingCharacters(in: .whitespaces))
        }
        if let p = m.pace {
            f.paceWeek = p.perWeek; f.paceFrom = p.accounts; f.paceOf = p.of
        } else {
            f.paceWhy = CapacityCardBuilder.paceWhy(m)
        }
        switch m.timeline.cover {
        case .covered: f.cover = m.timeline.nextBack == nil ? .sevenDays : .toEveryReset
        case .short(let from): f.cover = .short; f.shortFrom = from
        case .unknown: f.cover = .unknown
        }
        // what changes next: a reset that brings capacity back, a plan's end (a full account's reset brings nothing: it is on the chart only)
        f.changes = m.timeline.events.compactMap { e -> CapacityWidgetFrame.Change? in
            switch e.kind {
            case .reset where e.change > 0: return .init(at: e.at, name: said(e.label, blur: blur), amount: e.change, end: false)
            case .end: return .init(at: e.at, name: said(e.label, blur: blur), amount: e.change, end: true)
            default: return nil
            }
        }
        if f.changes.count > 6 { f.changes = Array(f.changes.prefix(6)) }
        f.chart = CapacityCardBuilder.chart(m, unit: unit, total: CapacityWords.percent(t.left), calendar: calendar, locale: locale, hides: { _ in false })
            .map { drawn($0, blur: blur) }
        let s = m.spend
        f.spend = .init(month: s.month.start.addingTimeInterval(s.month.duration / 2), plans: s.plans, credits: s.credits, unpriced: s.unpriced.count)
        f.renewals = m.lines.compactMap { l -> CapacityWidgetFrame.Renewal? in
            // (as the launcher block's next renewal: an account that renews, not a cancelled one nor one whose plan ended)
            if case .endPassed? = l.excluded { return nil }
            guard l.payment.kind == .renews, let d = l.payment.date, d > now else { return nil }
            return .init(at: d, name: said(l.label, blur: blur), price: l.payment.price, estimated: l.payment.estimated)
        }.sorted { $0.at < $1.at }.prefix(6).map { $0 }
        return f
    }

    // MARK: the picture

    /// The chart as the file keeps it: names said (never an address while Show emails is off), the line's points few (a straight run is
    /// one segment: 30-minute steps over two days are many points for 330 points of width) and their values to a tenth.
    static func drawn(_ c: CapacityChart, blur: Bool) -> CapacityChart {
        var c = c
        func tenth(_ p: CapacityPoint) -> CapacityPoint { CapacityPoint(at: p.at, value: (p.value * 10).rounded() / 10) }
        let yMax = max((c.ceiling + c.future + c.past).map(\.value).max() ?? 100, 100)
        c.past = simplified(c.past.map(tenth), from: c.from, to: c.to, yMax: yMax)
        c.future = c.future.map(tenth)
        c.ceiling = c.ceiling.map(tenth)
        c.ticks = c.ticks.map { t in var t = t; t.name = said(t.name, blur: blur); t.nameHides = false; return t }
        c.renewals = c.renewals.map { r in var r = r; r.name = r.name.map { said($0, blur: blur) }; r.nameHides = false; return r }
        if var next = c.nextPay {
            next.payments = next.payments.map { p in var p = p; p.name = p.name.map { said($0, blur: blur) }; p.nameHides = false; return p }
            c.nextPay = next
        }
        return c
    }

    /// Douglas-Peucker in the picture's own scale (330 points across, 120 up), a quarter of a point of tolerance.
    static func simplified(_ pts: [CapacityPoint], from: Date, to: Date, yMax: Double) -> [CapacityPoint] {
        guard pts.count > 2 else { return pts }
        let sx = 330 / max(to.timeIntervalSince(from), 1), sy = 120 / max(yMax, 1)
        func xy(_ p: CapacityPoint) -> (Double, Double) { (p.at.timeIntervalSince(from) * sx, p.value * sy) }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        func walk(_ a: Int, _ b: Int) {
            guard b > a + 1 else { return }
            let (x1, y1) = xy(pts[a]), (x2, y2) = xy(pts[b])
            let dx = x2 - x1, dy = y2 - y1, len = max((dx * dx + dy * dy).squareRoot(), 1e-9)
            var far = -1.0, at = a
            for i in (a + 1)..<b {
                let (x, y) = xy(pts[i])
                let d = abs(dy * (x - x1) - dx * (y - y1)) / len
                if d > far { far = d; at = i }
            }
            if far > 0.25 { keep[at] = true; walk(a, at); walk(at, b) }
        }
        walk(0, pts.count - 1)
        return pts.enumerated().filter { keep[$0.offset] }.map(\.element)
    }
}
