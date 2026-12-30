// The audit_ui suite: the screens module (Modules/audit_ui/) compiled against alone, without the app's sources. A screen that
// takes only values is checked and rendered here, which is the quick loop for screens as they move into the module. First the two
// things its screens lean on from the libraries: ProfileCore's Feed (assigning an equal value publishes nothing) and CLUI's pace tick.
//   Checks/run.sh audit_ui
import AddressPrivacy
import AppKit
import Combine
import Foundation
import ProfileCore
import SwiftUI
@testable import CLUI
@testable import audit_ui

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "PASS " : "FAIL ") + what)
    if !ok { failures += 1 }
}

struct Sample: Equatable { var name: String; var percent: Int }

MainActor.assumeIsolated {
    let feed = Feed(Sample(name: "a", percent: 10))
    var published = 0
    let sub = feed.objectWillChange.sink { _ in published += 1 }

    check(feed.value == Sample(name: "a", percent: 10), "a feed holds the value it was made with")
    feed.value = Sample(name: "a", percent: 10)
    check(published == 0, "assigning an equal value publishes nothing")
    feed.value = Sample(name: "a", percent: 11)
    check(published == 1 && feed.value.percent == 11, "assigning a different value publishes once and keeps it")
    feed.value = Sample(name: "a", percent: 11)
    check(published == 1, "assigning the same value again publishes nothing more")
    sub.cancel()
}

// a value the app works out (LiveValue): read when asked, and its change is its sources'; an app object a view keeps (LiveOwner) likewise
MainActor.assumeIsolated {
    final class Counter: ObservableObject { @Published var n = 0 }
    let one = Counter(), two = Counter()
    var reads = 0, changes = 0
    var live: LiveValue<Int>? = LiveValue([one, two]) { reads += 1; return one.n + two.n }
    let sub = live!.objectWillChange.sink { _ in changes += 1 }
    check(reads == 0, "a live value isn't worked out before it is asked for")
    one.n = 2; two.n = 3
    check(changes == 2 && live!.value == 5 && reads == 1, "…changes with each of its sources, and reads the value of now (\(changes) changes, \(reads) reads)")
    sub.cancel()
    weak var gone = live
    live = nil
    check(gone == nil, "…and its sources keep nothing of it once it is gone")
    let owner = LiveOwner(one)
    var owned = 0
    let osub = owner.objectWillChange.sink { _ in owned += 1 }
    one.n = 7
    check(owned == 1 && (owner.object as? Counter)?.n == 7, "a kept app object: its change is the view's, and it is the app's own object")
    osub.cancel()
}

// where a limit is heading (LimitForecast): drawn only for the very reset it was worked out for, while that and the time it fills are ahead
do {
    let t = Date(timeIntervalSince1970: 1_800_000_000), reset = t.addingTimeInterval(7200)
    let f = LimitForecast(projected: 120, reaches: t.addingTimeInterval(3600), resets: reset, over: true)
    check(f.holds(percent: 40, resets: reset, at: t) && f.holds(percent: 40, resets: reset.addingTimeInterval(599), at: t), "a forecast holds for its own reset, within ten minutes")
    check(!f.holds(percent: 40, resets: reset.addingTimeInterval(601), at: t) && !f.holds(percent: nil, resets: reset, at: t) && !f.holds(percent: 40, resets: nil, at: t),
          "…not for another window's, nor with no number or no reset time")
    check(!f.holds(percent: 40, resets: reset, at: t.addingTimeInterval(3601)) && !f.holds(percent: 40, resets: reset, at: reset), "…nor past the time it fills, or past the reset")
}

// a chart's colour per profile: its own, or a grey that stays its own whichever profiles are shown
do {
    let all: [(id: String, light: NSColor?)] = [("b", nil), ("own", .systemPink), ("a", nil)]
    let s = ProfileLED.series(all, among: all), only = ProfileLED.series([all[0]], among: all)
    check(s["own"] == .systemPink && s["a"] != nil && s["a"] != s["b"] && only["b"] == s["b"] && only.count == 1, "a profile with no colour has a grey of its own, the same with the others hidden")
}

// the pace tick: where it sits and when it is red
check(PaceTick.position(61) == 0.61 && PaceTick.position(130) == 1 && PaceTick.position(-5) == 0, "the pace tick sits at the projected percent, held inside the bar")
check(PaceTick.position(99.9) < 1 && PaceTick.position(100) == 1, "the pace tick reaches the end of the bar at 100%")

// the jump's drivers: shares as whole percents, never past 0…100
check(LimitDriversView.percent(0.62) == "62%" && LimitDriversView.percent(1.4) == "100%" && LimitDriversView.percent(-1) == "0%", "a driver's share reads as a whole percent")

// ---- the usage history's Overview card (Modules/audit_ui/UsageOverview.swift): its words and the map's maths
let week = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
let gb = Locale(identifier: "en_GB"), us = Locale(identifier: "en_US")
check(OverviewText.peak(hour: 10, weekday: 3, symbols: week, locale: gb) == ("10:00", "· Tue"), "peak hour reads 10:00 · Tue (24-hour clock)")
check(OverviewText.peak(hour: 9, weekday: nil, symbols: week, locale: gb) == ("09:00", nil) && OverviewText.peak(hour: 0, weekday: 1, symbols: week, locale: gb) == ("00:00", "· Sun"),
      "peak hour has two digits, and no weekday is no suffix")
check(OverviewText.peak(hour: nil, weekday: 3, symbols: week, locale: gb) == ("–", nil), "no replies: a dash")
check(OverviewText.peak(hour: 5, weekday: 9, symbols: week, locale: gb) == ("05:00", nil), "a weekday out of range is left out, not a crash")
let pm = OverviewText.peak(hour: 15, weekday: 3, symbols: week, locale: us).0, am = OverviewText.peak(hour: 0, weekday: 3, symbols: week, locale: us).0
check(pm.contains("3:00") && pm.contains("PM") && am.contains("12:00") && am.contains("AM"), "a 12-hour clock reads 3:00 PM and 12:00 AM (\(pm), \(am))")
check(OverviewText.peak(hour: 15, weekday: nil, symbols: week, locale: Locale(identifier: "de_DE")).0 == "15:00", "a 24-hour region reads 15:00")
check(OverviewText.favourite("Opus 5.5", share: 71) == ("Opus 5.5", "· 71%") && OverviewText.favourite(nil, share: 0) == ("–", nil), "favourite model and its share")
check(OverviewText.streak(9, best: 12) == ("9 d", "· best 12") && OverviewText.active(23, of: 30) == ("23", "· of 30") && OverviewText.active(0, of: 0) == ("0", nil),
      "streak and active days")
var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!; utc.locale = Locale(identifier: "en_US_POSIX")
func utcDate(_ y: Int, _ m: Int, _ d: Int) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
let nowD = utcDate(2026, 12, 3)
let sameYear = OverviewText.since(utcDate(2026, 11, 3), now: nowD, calendar: utc), otherYear = OverviewText.since(utcDate(2025, 11, 3), now: nowD, calendar: utc)
check(sameYear.hasPrefix("since ") && sameYear.contains("Nov") && !sameYear.contains("2026"), "since: this year's date has no year (\(sameYear))")
check(otherYear.hasPrefix("since ") && otherYear.contains("2025"), "since: another year's date has its year (\(otherYear))")
let oneDay = OverviewDay(date: utcDate(2026, 12, 1), column: 25, row: 1, replies: 1), manyDay = OverviewDay(date: utcDate(2026, 12, 1), column: 25, row: 1, replies: 1234)
let greyDay = OverviewDay(date: utcDate(2026, 12, 1), column: 0, row: 1, replies: 0, beforeHistory: true)
check(OverviewText.day(oneDay).hasSuffix("· 1 reply") && OverviewText.day(manyDay).hasSuffix(" replies") && OverviewText.day(manyDay).contains("1"),
      "a day reads as its count, singular for one")
check(OverviewText.day(greyDay).hasSuffix("before the oldest session kept here"), "a day before the oldest session says so, not '0 replies'")
// what VoiceOver hears of the map, and the formatters made once and following the locale
let mapDays = [OverviewDay(date: utcDate(2026, 11, 2), column: 0, row: 0, replies: 0, beforeHistory: true),
               OverviewDay(date: utcDate(2026, 11, 3), column: 0, row: 1, replies: 4), OverviewDay(date: utcDate(2026, 11, 4), column: 0, row: 2, replies: 9),
               OverviewDay(date: utcDate(2026, 11, 5), column: 0, row: 3, replies: 1)]
let enUS = OverviewFormat.formatter("EEEdMMM", calendar: utc, locale: Locale(identifier: "en_US_POSIX"))
let said = OverviewText.mapValue(mapDays, formatter: enUS)
check(said.hasPrefix("Busiest day") && said.contains("9 replies") && said.contains("Oldest day kept"), "the map's value names its busiest day and the oldest kept (\(said))")
check(said.contains(enUS.string(from: utcDate(2026, 11, 4))) && said.contains(enUS.string(from: utcDate(2026, 11, 3))) && !said.contains(enUS.string(from: utcDate(2026, 11, 2))),
      "the oldest kept is the first day that isn't greyed, not the greyed one")
check(OverviewText.mapValue([], formatter: enUS) == "No replies in these 26 weeks", "an empty map says so")
check(OverviewText.mapValue([OverviewDay(date: utcDate(2026, 11, 4), column: 0, row: 0, replies: 1)], formatter: enUS).contains("1 reply"), "one reply is singular")
let f1 = OverviewFormat.formatter("dMMM", calendar: utc, locale: gb), f2 = OverviewFormat.formatter("dMMM", calendar: utc, locale: gb)
check(f1 === f2, "a formatter is made once for a template, locale and zone")
check(OverviewFormat.formatter("dMMM", calendar: utc, locale: us) !== f1 && OverviewFormat.formatter("dMMM", calendar: utc, locale: Locale(identifier: "de_DE")).string(from: utcDate(2026, 11, 3)) != f1.string(from: utcDate(2026, 11, 3)),
      "another locale gets its own formatter, so a change of language is followed")
var tokyo = utc; tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
check(OverviewFormat.formatter("dMMM", calendar: tokyo, locale: gb) !== f1, "another zone too")
// the map's four steps, as the sketch's examples (130 replies in the busiest day)
let steps = [0, 8, 14, 22, 30, 41, 55, 70, 96, 130].map { ActivityMap.level($0, max: 130) }
check(steps == [0, 1, 1, 2, 2, 2, 3, 3, 4, 4], "the four colour steps follow the sketch (\(steps))")
check(ActivityMap.level(1, max: 1000) == 1 && ActivityMap.level(5, max: 0) == 4, "one reply always shows; an empty maximum doesn't divide by zero")
// month names over the map: the columns that start a month
func column(_ c: Int, from start: Date) -> OverviewDay { OverviewDay(date: utc.date(byAdding: .day, value: 7 * c, to: start)!, column: c, row: 0, replies: 0) }
let juneStart = utcDate(2026, 6, 8)
let labels = ActivityMap.monthLabels((0..<26).map { column($0, from: juneStart) }, calendar: utc)
check(labels.map(\.name) == ["Jun", "Jul", "Aug", "Sep", "Oct", "Nov"] && labels.map(\.column) == [0, 4, 8, 13, 17, 21],
      "month names sit over the week that starts them (\(labels.map { "\($0.name)@\($0.column)" }))")
let lateStart = ActivityMap.monthLabels((0..<26).map { column($0, from: utcDate(2026, 6, 29)) }, calendar: utc)
check(lateStart.first?.name == "Jul" && lateStart.first?.column == 1, "a first column one week before a new month gives its label to the new month (\(lateStart.prefix(2).map(\.name)))")
check(ActivityMap.monthLabels([], calendar: utc).isEmpty, "no days: no month names")
// the map keeps its cells square at any width and never grows past its cap
let m520 = ActivityMap.metrics(width: 520), m5000 = ActivityMap.metrics(width: 5000), m10 = ActivityMap.metrics(width: 10)
check(abs(m520.height - (ActivityMap.monthHeight + 7 * m520.cellHeight + 6 * m520.gap)) < 0.001 && m520.cell > 12 && m520.cell < 16 && m520.cellHeight == m520.cell,
      "the map at 520 wide: square cells of \(m520.cell)")
check(m5000.cellHeight == ActivityMap.maxCellHeight && m5000.cell > m5000.cellHeight && m10.cell == 4, "a wide window gets wider cells, not taller ones (\(m5000.cell) × \(m5000.cellHeight)), and the cell has a floor (\(m10.cell))")
for w in [300.0, 520, 940, 5000] {
    let m = ActivityMap.metrics(width: CGFloat(w))
    check(Double(ActivityMap.labelWidth) + 26 * Double(m.cell) + 25 * Double(m.gap) <= w + 0.001 || m.cell == 4, "the 26 weeks fill the width, not past it (at \(w): \(m.cell))")
}
check(OverviewPeriod.allCases.map(\.title) == ["7 d", "30 d", "All"], "the card's periods")

// ---- time gone (Modules/audit_ui/TimeGone.swift): the pace chip's rules, shared with cl_quick, and the words
check(PaceVerdict.of(percent: 38, elapsed: 31) == .onPace && PaceVerdict.of(percent: 22, elapsed: 64) == .spare && PaceVerdict.of(percent: 71, elapsed: 48) == .ahead,
      "the sketch's three limits read on pace, room to spare and ahead of pace")
check(PaceVerdict.of(percent: 51, elapsed: 40) == .ahead && PaceVerdict.of(percent: 50, elapsed: 40) == .onPace && PaceVerdict.of(percent: 30, elapsed: 40) == .onPace
      && PaceVerdict.of(percent: 29.9, elapsed: 40) == .spare, "the thresholds stay ±10 points: more than ten ahead, more than ten behind")
check(PaceVerdict.of(percent: 100, elapsed: 50) == nil && PaceVerdict.of(percent: 99.6, elapsed: 50) == nil && PaceVerdict.of(percent: 99, elapsed: 50) == .ahead,
      "no chip when the limit is 100% used (a 99.6 that reads 100 too)")
check(PaceVerdict.of(percent: 5, elapsed: 0.9) == nil && PaceVerdict.of(percent: 5, elapsed: 0) == nil && PaceVerdict.of(percent: 5, elapsed: 1) == .onPace,
      "no chip while less than 1% of the window has gone")
check(PaceVerdict.of(percent: 38, elapsed: 31, stale: true) == nil, "old numbers show no chip")
check(PaceVerdict.of(percent: nil, elapsed: 31) == nil && PaceVerdict.of(percent: 38, elapsed: nil) == nil, "no number or no reset time: no chip")
check(PaceVerdict.ahead.words == "ahead of pace" && PaceVerdict.onPace.words == "on pace" && PaceVerdict.spare.words == "room to spare", "the chip's words")
check(TimeGoneWords.gone(31.4) == "31% of the window gone" && TimeGoneWords.gone(0.4) == "0% of the window gone", "the window's words are whole percents")
check(TimeGoneWords.spoken(name: "Week", percent: 38, resets: "resets in 4 days", gone: TimeGoneWords.gone(31), verdict: .onPace)
      == "Week 38%, resets in 4 days, 31% of the window gone, on pace", "VoiceOver reads the limit, its reset, the time gone and the pace")
check(TimeGoneWords.spoken(name: "Week", percent: 38, resets: nil, gone: nil, verdict: nil) == "Week 38%"
      && TimeGoneWords.spoken(name: "5-hour session", percent: nil, resets: nil, gone: nil, verdict: nil) == "5-hour session",
      "VoiceOver leaves out what isn't shown: no chip, no time gone, no number")
check(TimeGoneBar.fraction(31) == 0.31 && TimeGoneBar.fraction(140) == 1 && TimeGoneBar.fraction(-3) == 0, "the thin bar's fill is the window gone, held inside its track")
check(TimeGoneBar.height == 3 && TimeGoneBar.gap == 3 && TimeGoneBar.fillStrength == 0.5 && TimeGoneBar.trackStrength == 0.07,
      "the thin bar is 3 pt high with a 3 pt gap, its fill half the ink and its track a fifteenth")

// ---- the time-gone mark on every limit bar (TimeGoneMarkRule): PaceVerdict's rules, one for every bar
check(TimeGoneMarkRule.elapsed(percent: 38, elapsed: 31) == 31 && TimeGoneMarkRule.elapsed(percent: 0, elapsed: 12.5) == 12.5,
      "a limit with a number and a reset time carries the mark, at the share of its window gone")
check(TimeGoneMarkRule.elapsed(percent: 38, elapsed: 31, stale: true) == nil, "old numbers: no mark")
check(TimeGoneMarkRule.elapsed(percent: 100, elapsed: 31) == nil && TimeGoneMarkRule.elapsed(percent: 99.6, elapsed: 31) == nil, "a full limit: no mark")
check(TimeGoneMarkRule.elapsed(percent: 5, elapsed: 0.9) == nil && TimeGoneMarkRule.elapsed(percent: 5, elapsed: 1) == 1, "none in the window's first percent")
check(TimeGoneMarkRule.elapsed(percent: nil, elapsed: 31) == nil && TimeGoneMarkRule.elapsed(percent: 38, elapsed: nil) == nil, "no number or no reset time: no mark")
check(TimeGoneMarkRule.elapsed(percent: 38, elapsed: 99.9) == 99.9 && TimeGoneMarkRule.elapsed(percent: 38, elapsed: 100) == nil, "a window that is over: no mark")
check(TimeGoneMarkRule.elapsed(percent: 99.4, elapsed: 50) == 50 && TimeGoneMarkRule.elapsed(percent: 99.5, elapsed: 50) == nil, "the full limit's edge: 99.4 carries the mark, 99.5 (it reads 100) none")
check(TimeGoneMark.width == 1.5 && TimeGoneMark.x(elapsed: 0, width: 100) == 0.75 && TimeGoneMark.x(elapsed: 100, width: 100) == 99.25 && TimeGoneMark.x(elapsed: 50, width: 100) == 50
      && TimeGoneMark.x(elapsed: 250, width: 100) == 99.25 && TimeGoneMark.x(elapsed: -4, width: 100) == 0.75, "the mark stays inside the bar's ends")
check(TimeGoneMark.height(forBar: 9) == 13 && TimeGoneMark.height(forBar: 7) == 11 && TimeGoneMark.height(forBar: 4) == 8 && TimeGoneMark.height(forBar: 5) == 9
      && TimeGoneMark.height(forBar: 3) == 6 && TimeGoneMark.height(forBar: 2) == 5,
      "the mark is 2 pt proud of a bar above and below (4 pt taller), 3 pt taller over a bar under 4 pt")
check(PaceTick.width == 2 && PaceTick.height(forBar: 7) == 7 && PaceTick.height(forBar: 9) == 9 && PaceTick.height(forBar: 7) < TimeGoneMark.height(forBar: 7),
      "the pace tick stays inside the bar (its own height, 2 pt wide), shorter than time gone's mark")

// ---- Billing (Modules/audit_ui/BillingValues.swift): the words, what a field's text says, and the one source every place reads
let bNow = utcDate(2026, 12, 11)
check(BillingText.money(200) == "$200" && BillingText.money(12.5) == "$12.50" && BillingText.money(0) == "$0" && BillingText.money(19.999) == "$20",
      "money: whole amounts have no cents, the rest two")
check(BillingText.amount(200) == "200" && BillingText.amount(12.5) == "12.50", "a price field holds the number, the $ is printed before it")
check(BillingText.parseMoney("200") == .set(200) && BillingText.parseMoney(" $200 ") == .set(200) && BillingText.parseMoney("12.5") == .set(12.5)
      && BillingText.parseMoney("12,50") == .set(12.5) && BillingText.parseMoney("1,200") == .set(1200) && BillingText.parseMoney("0") == .set(0),
      "a price typed in the usual ways")
check(BillingText.parseMoney("") == .clear && BillingText.parseMoney("  ") == .clear && BillingText.parseMoney("$") == .clear, "an emptied price clears")
check(BillingText.parseMoney("abc") == .invalid && BillingText.parseMoney("-5") == .invalid && BillingText.parseMoney("1.2.3") == .invalid
      && BillingText.parseMoney("200000") == .invalid && BillingText.parseMoney("1e3") == .invalid, "a price that isn't one is refused, never guessed")
func day(_ s: String, _ l: Locale = gb) -> BillingTyped<Date> { BillingText.parseDay(s, now: bNow, calendar: utc, locale: l) }
check(day("22 Dec") == .set(utcDate(2026, 12, 22)) && day("22 dec") == .set(utcDate(2026, 12, 22)) && day("Dec 22") == .set(utcDate(2026, 12, 22))
      && day("22 December") == .set(utcDate(2026, 12, 22)), "a day typed as the sketch writes it, in either order")
check(day("3 Jan") == .set(utcDate(2027, 1, 3)) && day("2 Dec") == .set(utcDate(2026, 12, 2)) && day("22 Dec") == .set(utcDate(2026, 12, 22)),
      "no year: the first such day on or after a month ago (3 Jan is next year, 2 Dec stays this one)")
check(day("30 Jun") == .set(utcDate(2027, 6, 30)) && day("30 Sep") == .set(utcDate(2027, 9, 30)),
      "a day typed in December that has gone by this year is next year's: 30 Jun is next June, not the one just gone")
check(day("10 Nov") == .set(utcDate(2026, 11, 10)) && day("20 Nov") == .set(utcDate(2026, 11, 20)) && day("9 Nov") == .set(utcDate(2027, 11, 9)),
      "a day up to a month back is still this year's (an end a little while ago); beyond that, next year's")
check(day("2026-12-22") == .set(utcDate(2026, 12, 22)) && day("22/12/2026") == .set(utcDate(2026, 12, 22)) && day("22.12") == .set(utcDate(2026, 12, 22))
      && day("22 Dec 27") == .set(utcDate(2027, 12, 22)) && day("22 Dec 2027") == .set(utcDate(2027, 12, 22)), "numeric days and years")
check(day("5/1") == .set(utcDate(2027, 1, 5)) && day("5/1", us) == .set(utcDate(2027, 5, 1)) && day("12/25", us) == .set(utcDate(2026, 12, 25)),
      "an ambiguous 5/1 follows the Mac's order; a 25 can only be the day")
check(day("") == .clear && day("  ") == .clear, "an emptied date clears")
check(day("30 Feb") == .invalid && day("31 Apr") == .invalid && day("29 Feb 2027") == .invalid && day("soon") == .invalid && day("22") == .invalid
      && day("32 Dec") == .invalid && day("22 Foo") == .invalid && day("22 Dec 3000") == .invalid && day("1 2 3 4") == .invalid, "a date that isn't one is refused")
check(day("29 Feb 2028") == .set(utcDate(2028, 2, 29)), "a leap day is a day")
check(BillingText.day(utcDate(2026, 12, 22), now: bNow, calendar: utc, locale: gb) == "22 Dec" && BillingText.day(utcDate(2027, 1, 3), now: bNow, calendar: utc, locale: gb) == "3 Jan",
      "a near day has no year, even across New Year")
check(BillingText.day(utcDate(2027, 12, 22), now: bNow, calendar: utc, locale: gb).contains("2027"), "a far day in another year has its year")
let bAcc = BillingAccount(key: "k1", name: "Work", plan: "Ultra", kind: .renews, date: utcDate(2026, 12, 22), estimated: true, price: 200, profiles: ["p1"])
func acct(_ kind: BillingKind, cancelled: Bool = false, typed: Bool = false, pays: Bool = false) -> BillingAccount {
    BillingAccount(key: "x", name: "Work", plan: "Ultra", kind: kind, date: utcDate(2026, 12, 2), cancelled: cancelled, typed: typed, paysThisMonth: pays)
}
check(BillingText.verb(acct(.renews)) == "Renews" && BillingText.verb(acct(.ends, cancelled: true)) == "Ends" && BillingText.verb(acct(.unknown)) == "Renews", "Renews, or Ends once cancelled")
check(BillingText.verb(acct(.renews, cancelled: true)) == "Ends" && BillingText.verb(acct(.unknown, cancelled: true)) == "Ends" && BillingText.verb(acct(.ended)) == "Ended",
      "a cancelled row says Ends, never Renews, whatever the kind says; an ended one says Ended")
check(acct(.renews).hasFields && acct(.ends).hasFields && acct(.unknown).hasFields && !acct(.organisation).hasFields, "a team seat has no fields")
check(!acct(.ended).hasFields && acct(.ended, typed: true).hasFields,
      "an ended plan whose end was worked out or read from the record is one line; one whose end was typed keeps its date field, so the end can be changed or cleared")
check(BillingText.plainLine(acct(.ended, typed: true), now: bNow, calendar: utc, locale: gb) == nil && BillingText.plainLine(acct(.ended), now: bNow, calendar: utc, locale: gb) == "Ended 2 Dec",
      "a typed end has no plain line, an estimated one does")
check(acct(.renews).showsPrice && acct(.ends).showsPrice && acct(.unknown).showsPrice && !acct(.organisation).showsPrice
      && !acct(.ended).showsPrice && acct(.ended, pays: true).showsPrice && !acct(.notBilled).showsPrice && acct(.notBilled, pays: true).showsPrice,
      "an ended or not-billed plan has a price field only while it pays this month (then it is in the total)")
check(acct(.renews).showsChoice && acct(.ends).showsChoice && acct(.unknown).showsChoice && acct(.renews, cancelled: true).showsChoice
      && !acct(.ended).showsChoice && !acct(.ended, cancelled: true).showsChoice && !acct(.ended, typed: true).showsChoice
      && !acct(.notBilled).showsChoice && !acct(.organisation).showsChoice,
      "the billing switch (lit Active, off Cancelled): on a plan that renews or ends, cancelled or not; never on an ended plan (the row says Ended) nor on one not billed")
check(acct(.renews).showsCapacity && acct(.ends).showsCapacity && acct(.unknown).showsCapacity && acct(.notBilled).showsCapacity && acct(.organisation).showsCapacity
      && !acct(.ended).showsCapacity && !acct(.ended, cancelled: true).showsCapacity && !acct(.ended, typed: true).showsCapacity,
      "the capacity switch: on every plan that is an account in Capacity, a team seat and a plan not billed too; never on an ended one")
check(acct(.organisation).hasFields == false && BillingAccount(key: "k", name: "Work", plan: "Ultra", kind: .renews).counted
      && !BillingAccount(key: "k", name: "Work", plan: "Ultra", kind: .renews, counted: false).counted, "an account counts in Capacity unless it is switched off")
check(BillingText.billingSwitch == "billing" && BillingText.capacitySwitch == "capacity", "the two switches' words are the same in both states")
// the verb column is wide enough for the longest verb a row can say (Renews, Ends, Ended): measured at the row's font
let verbs = [BillingKind.renews, .ends, .ended, .unknown, .notBilled, .organisation].flatMap { k in [BillingText.verb(acct(k)), BillingText.verb(acct(k, cancelled: true))] }
let verbWidths = verbs.map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width }
check(Set(verbs) == ["Renews", "Ends", "Ended"] && verbWidths.max().map { $0 <= 44 } == true, "every verb a row can say fits the 44 pt verb column (\(verbWidths.max() ?? 0) pt)")
check(BillingText.plainLine(BillingAccount(key: "o", name: "Org", plan: "Team", kind: .organisation), now: bNow, calendar: utc, locale: gb) == "paid by the organisation"
      && BillingText.plainLine(BillingAccount(key: "e", name: "Old", plan: "Pro", kind: .ended, date: utcDate(2026, 12, 2)), now: bNow, calendar: utc, locale: gb) == "Ended 2 Dec"
      && BillingText.plainLine(BillingAccount(key: "e", name: "Old", plan: "", kind: .ended), now: bNow, calendar: utc, locale: gb) == "Ended"
      && BillingText.plainLine(bAcc, now: bNow, calendar: utc, locale: gb) == nil, "the one-line rows say it in words; a row with fields says nothing")
let tot = BillingText.total(BillingTotal(month: utcDate(2026, 12, 11), plans: 540, credits: 12), calendar: utc, locale: gb)
check(tot.0 == "December" && tot.1 == "$540 plans + $12 extra credits", "the total line: month, plans and extra credits (\(tot))")
check(BillingText.total(BillingTotal(month: utcDate(2026, 12, 11), plans: 0, credits: 0), calendar: utc, locale: gb).1 == "$0 plans + $0 extra credits", "an empty month says $0")
check(BillingText.total(BillingTotal(month: utcDate(2026, 12, 11), plans: 540, credits: 0, creditsUnknown: ["Work"]), calendar: utc, locale: gb).1 == "$540 plans + credits unknown"
      && BillingText.total(BillingTotal(month: utcDate(2026, 12, 11), plans: 540, credits: 12, creditsUnknown: ["Work"]), calendar: utc, locale: gb).1 == "$540 plans + $12 extra credits",
      "credits nobody knows are said so, never $0; the known ones are summed and the unknown named below")
check(BillingText.creditsUnknown([]) == nil && BillingText.creditsUnknown(["Work"]) == "Credits unknown this month: Work.", "the note under the total")
check(BillingText.unpriced([]) == nil && BillingText.unpriced(["Work", "Main"]) == "Not in the total, no price yet: Work, Main.", "a plan with no price is named under the total")

// the price field: a typed price is its text; a list price is only its muted hint, so typed and default read apart; no price at all says "price"
let bTyped = BillingAccount(key: "t", name: "Work", plan: "Ultra", kind: .renews, price: 250)
let bList = BillingAccount(key: "l", name: "Main", plan: "Ultra", kind: .renews, price: 200, priceIsDefault: true)
let bNone = BillingAccount(key: "n", name: "Odd", plan: "Max · size unknown", kind: .renews)
check(BillingText.priceText(bTyped) == "250" && BillingText.pricePlaceholder(bTyped) == "price"
      && BillingText.priceText(bList) == "" && BillingText.pricePlaceholder(bList) == "200"
      && BillingText.priceText(bNone) == "" && BillingText.pricePlaceholder(bNone) == "price",
      "a typed price is the field's text; the list price is its hint (200), marked 'list' beside it; an unknown plan keeps 'price'")
check(BillingText.listMark == "list", "the list price's mark")
check(BillingText.listPriceHelp.contains("List price") && BillingText.listPriceHelp.contains("Clear the field"), "the hint's tooltip says it is the list price and how to go back to it")

// a plan not billed here: its own line, its end field only, no price and no choice
let bGift = BillingAccount(key: "g", name: "Spare", plan: "Ultra", kind: .notBilled, date: nil, price: nil, since: utcDate(2026, 11, 10))
check(bGift.hasFields && !bGift.showsPrice && !bGift.showsChoice && BillingText.verb(bGift) == "Ends", "a plan not billed has one field, its end")
check(BillingText.noRenewalDay([]) == nil && BillingText.noRenewalDay(["Bare"]) == "Not in the total, no renewal day yet: Bare.", "a priced plan with no renewal day is named under the total")
check(BillingText.lead(bGift, now: bNow, calendar: utc, locale: gb) == "Not billed here · since 10 Nov", "its lead says Not billed here and since when")
check(BillingText.lead(BillingAccount(key: "g", name: "Spare", plan: "Ultra", kind: .notBilled), now: bNow, calendar: utc, locale: gb) == "Not billed here"
      && BillingText.lead(bAcc, now: bNow, calendar: utc, locale: gb) == nil, "no start: just Not billed here; a billed plan has no lead")
check(BillingText.plainLine(bGift, now: bNow, calendar: utc, locale: gb) == nil, "a plan not billed has a field, so no plain line")

// the one source: rows set equal publish nothing, an edit goes to the app, a profile finds its account
var bEdits: [String] = []
let bSrc = BillingSource(edit: { k, e in bEdits.append("\(k) \(e)") })
var bPub = 0
let bSub = bSrc.objectWillChange.sink { _ in bPub += 1 }
bSrc.set(accounts: [bAcc], total: BillingTotal(month: bNow, plans: 200, credits: 0))
check(bPub == 2 && bSrc.account("k1") == bAcc && bSrc.account(profile: "p1")?.key == "k1" && bSrc.account(profile: "zz") == nil && bSrc.account("zz") == nil,
      "rows set: published, found by key and by a profile on the account")
bSrc.set(accounts: [bAcc], total: BillingTotal(month: bNow, plans: 200, credits: 0))
check(bPub == 2, "the same rows again publish nothing")
var bAcc2 = bAcc; bAcc2.price = 210
bSrc.set(accounts: [bAcc2], total: BillingTotal(month: bNow, plans: 200, credits: 0))
check(bPub == 3 && bSrc.account("k1")?.price == 210, "a changed row publishes once")
bSrc.edit("k1", .price(300)); bSrc.edit("k1", .cancelled(true)); bSrc.edit("k1", .date(nil))
check(bEdits == ["k1 price(Optional(300.0))", "k1 cancelled(true)", "k1 date(nil)"], "an edit reaches the app: \(bEdits)")
bSrc.edit("k1", .counted(false)); bSrc.edit("k1", .counted(true))
check(bEdits.suffix(2) == ["k1 counted(false)", "k1 counted(true)"], "the capacity switch reaches the app: \(bEdits.suffix(2))")
bSub.cancel()

// ---- what the Billing fields draw, part by part: BillingFieldsBody takes its conditions from BillingParts, so these are the view's own
do {
    let r = BillingParts(acct(.renews)), c = BillingParts(acct(.renews, cancelled: true)), e = BillingParts(acct(.ended)), et = BillingParts(acct(.ended, typed: true))
    let o = BillingParts(acct(.organisation)), g = BillingParts(acct(.notBilled)), u = BillingParts(acct(.unknown))
    check(r.date && r.price && r.switches && r.billing && r.capacity && !r.seatLine && !r.plainOnly && c == r && u == r,
          "a plan that renews, ends or is not known yet: date, price and both switches (cancelled or not)")
    check(e.plainOnly && !e.date && !e.price && !e.switches && !e.billing && !e.capacity && !e.seatLine,
          "an ended plan with nothing typed: one line of words, no field and no switch")
    check(et.date && !et.switches && !et.billing && !et.capacity && !et.plainOnly && BillingParts(acct(.ended, cancelled: true, typed: true)) == et,
          "an ended plan whose end was typed: its date field, and no switch (cancelled or not)")
    check(o.seatLine && !o.date && o.switches && !o.billing && o.capacity && !o.plainOnly, "a team seat: its one line and the capacity switch, not the billing one")
    check(g.date && !g.price && g.switches && !g.billing && g.capacity, "a plan not billed here: its end field and the capacity switch, not the billing one")
}

// ---- the layout: a field's hint takes room without taking width (WrapLayout.Spill), and a switch stays in its column
do {
    let w = WrapLayout(spacing: BillingColumns.gap, lineSpacing: 6)
    let item = { (width: CGFloat) in CGSize(width: width, height: 26) }
    let sizes = [item(BillingColumns.date), item(BillingColumns.price), item(BillingColumns.billing + BillingColumns.gap + BillingColumns.capacity)]
    let spills: [CGFloat] = [BillingColumns.dateSpill, BillingColumns.priceSpill, 0]
    func shape(_ width: CGFloat) -> [[Int]] { w.lines(sizes, spills: spills, width: width).map(\.items) }
    check(shape(460) == [[0, 1, 2]] && shape(1000) == [[0, 1, 2]], "wide: the date, the price and the switches share a line")
    check(shape(300) == [[0], [1, 2]] && shape(272) == [[0], [1, 2]],
          "narrow (the popover's 272, a Settings card of 300): the price, with the room its hint needs, goes under the date, the switches after it")
    check(shape(BillingColumns.date + BillingColumns.gap + BillingColumns.price + BillingColumns.priceSpill) == [[0, 1], [2]],
          "the price stays by the date when its hint fits to its right: the hint's room is counted, the switches then go under")
    check(w.lines(sizes, spills: spills, width: 272).allSatisfy { $0.reach <= 272 } && w.lines(sizes, width: 272).map(\.items) == [[0, 1], [2]],
          "no line's reach (the hint's room included) is past the width; without spills the price would stay by the date, its hint cut off")
    // the date's problem line stays after the field loses the focus; in a wide row the price field's hint starts under the price field, so
    // the date's words must end before it (a price typed then must not draw over them)
    let room = BillingColumns.date + BillingColumns.gap + BillingColumns.dollar + 3 - (BillingColumns.verb + 6)
    let problemWidth = (BillingText.dateProblem as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10.5)]).width
    check(problemWidth < room, "the date's problem line (\(Int(problemWidth)) pt) ends before the price field's hint, \(Int(room)) pt from the date field")
    check(BillingText.parseDay("22 Dec", now: Date()) != .invalid && BillingText.parseDay("22.12", now: Date()) != .invalid, "both formats the problem line names are read")
    // the lines are the same when the layout is given what it reported (a parent that asked for the width first)
    let first = w.lines(sizes, spills: spills, width: 330)
    let reach = first.map(\.reach).max() ?? 0
    check(w.lines(sizes, spills: spills, width: reach).map(\.items) == first.map(\.items), "given back the width it reported, the layout breaks its lines the same way")
}

// ---- what is drawn, as pixels: the switches' columns have ink exactly where the parts say, and a switch never runs past its column
do {
    _ = NSApplication.shared
    let bg = NSColor(white: 0.1, alpha: 1)
    /// A picture of `v` at `width` x `height` points over `bg`, as a bitmap.
    func picture<V: View>(_ v: V, _ width: CGFloat, _ height: CGFloat) -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: AnyView(v.frame(width: width, height: height, alignment: .topLeading).background(Color(nsColor: bg))
                                                    .environment(\.colorScheme, .dark)))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        win.contentView = nil
        return rep
    }
    /// Whether any pixel of `rep` in the point rectangle differs from the background.
    func ink(_ rep: NSBitmapImageRep, _ width: CGFloat, x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat> = 0...26) -> Bool {
        let s = CGFloat(rep.pixelsWide) / width
        let ref = bg.usingColorSpace(.sRGB)!
        for py in Int(y.lowerBound * s)...min(Int(y.upperBound * s), rep.pixelsHigh - 1) {
            for px in Int(x.lowerBound * s)...min(Int(x.upperBound * s), rep.pixelsWide - 1) {
                guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { continue }
                if abs(c.redComponent - ref.redComponent) + abs(c.greenComponent - ref.greenComponent) + abs(c.blueComponent - ref.blueComponent) > 0.12 { return true }
            }
        }
        return false
    }
    /// The right edge (in points) of the ink in the first `y` rows, 0 for none.
    func inkRight(_ rep: NSBitmapImageRep, _ width: CGFloat) -> CGFloat {
        var x = Int(width * CGFloat(rep.pixelsWide) / width) - 1
        let s = CGFloat(rep.pixelsWide) / width
        while x > 0 { if ink(rep, width, x: CGFloat(x) / s...CGFloat(x) / s) { return CGFloat(x) / s }; x -= 1 }
        return 0
    }
    let cols = BillingColumns.self
    let billingX = cols.date + cols.gap + cols.price + cols.gap, capacityX = billingX + cols.billing + cols.gap
    for (what, a) in [("renews", acct(.renews)), ("ends, cancelled", acct(.renews, cancelled: true)), ("ended", acct(.ended)), ("ended, end typed", acct(.ended, typed: true)),
                      ("a team seat", acct(.organisation)), ("not billed", acct(.notBilled))] {
        let src = BillingSource(edit: { _, _ in })
        src.set(accounts: [a], total: nil)
        guard let rep = picture(BillingFields(key: a.key).billing(src), 600, 60) else { check(false, "\(what): no picture"); continue }
        let p = BillingParts(a)
        let billingInk = ink(rep, 600, x: billingX...(billingX + cols.billing)), capacityInk = ink(rep, 600, x: capacityX...(capacityX + cols.capacity))
        check(billingInk == p.billing && capacityInk == p.capacity, "\(what): the billing switch is drawn (\(billingInk)) as the parts say (\(p.billing)), the capacity switch (\(capacityInk)) as they say (\(p.capacity))")
    }
    // a switch while it changes says "turning off…" (66 pt, more than its column holds beside the key): cut short in the column, never past it
    for (word, width) in [(BillingText.billingSwitch, cols.billing), (BillingText.capacitySwitch, cols.capacity)] {
        func lamp(_ moment: SSwitch.Moment?, _ col: CGFloat) -> NSBitmapImageRep? {
            picture(BillingSwitch(isOn: .constant(true), word: word, width: col, moment: moment), 240, 30)
        }
        guard let changing = lamp(.changing(to: false), width), let idle = lamp(nil, width), let idleWide = lamp(nil, 200) else { check(false, "\(word): no picture"); continue }
        let right = inkRight(changing, 240), idleRight = inkRight(idle, 240), wideRight = inkRight(idleWide, 240)
        check(right > 0 && right <= width + 1, "the \(word) switch while it changes ends at \(right) pt, inside its \(width) pt column")
        check(abs(idleRight - wideRight) < 1 && idleRight <= width, "the \(word) switch at rest says its whole word in its \(width) pt column (ends at \(idleRight), unconstrained \(wideRight))")
    }
}

// ---- the capacity card (Modules/audit_ui/Capacity*.swift): names, the timeline's scale, the top panel's shrinking order
let cpAnn = "ann@example.com"
check(CapacityLabel.name(cpAnn, hides: true, blur: true) == "hidden address" && CapacityLabel.name(cpAnn, hides: true, blur: false) == cpAnn
      && CapacityLabel.name("Work", hides: false, blur: true) == "Work", "a name is said as 'hidden address' only while it is an address and addresses are hidden")
let cpSentence = [CapacityRun("No price set for "), CapacityRun(cpAnn, .name(hides: true)), CapacityRun(": its plan isn't in the total.")]
check(CapacityLabel.said(cpSentence, blur: true) == "No price set for hidden address: its plan isn't in the total."
      && CapacityLabel.said(cpSentence, blur: false).contains(cpAnn) && !CapacityLabel.said(cpSentence, blur: true).contains("example"),
      "a sentence with an address in it says hidden address, nothing of the address")
let cpNow = utcDate(2026, 12, 11)
func cpPt(_ h: Double, _ v: Double) -> CapacityPoint { CapacityPoint(at: cpNow.addingTimeInterval(h * 3600), value: v) }
let cpChart = CapacityChart(from: cpNow.addingTimeInterval(-48 * 3600), to: cpNow.addingTimeInterval(168 * 3600), now: cpNow,
                            past: [cpPt(-48, 150), cpPt(0, 188)], future: [cpPt(0, 188), cpPt(30, 140), cpPt(30, 235), cpPt(168, 60)], ceiling: [cpPt(0, 310), cpPt(168, 310)],
                            ticks: [CapacityTick(at: cpNow.addingTimeInterval(30 * 3600), kind: .back, name: "Work", nameHides: false, amount: "+95%")], days: [], renewals: [],
                            unitLabel: "100% · 1 Ultra", ceilingLabel: "310% all full", summary: "")
let cpScale = CapacityScale(cpChart, left: 0, right: 900, top: 30, base: 130)
check(cpScale.x(cpNow) == 200 && cpScale.x(cpChart.from) == 0 && cpScale.x(cpChart.to) == 900 && cpScale.x(cpNow.addingTimeInterval(-1e6)) == 0 && cpScale.x(cpNow.addingTimeInterval(1e6)) == 900,
      "the timeline's scale: two days of past before now, nine in all, held inside the box")
check(cpScale.y(0) == 130 && cpScale.y(100) > cpScale.y(188) && cpScale.y(310) > 30 && cpScale.y(310) < 40 && cpScale.y(5000) == cpScale.y(cpScale.yMax),
      "the scale: 0 on the axis, the whole ceiling just under the top, never past it")
check(cpScale.value(cpChart.future, at: cpNow.addingTimeInterval(30 * 3600)) == 235 && abs((cpScale.value(cpChart.future, at: cpNow.addingTimeInterval(15 * 3600)) ?? 0) - 164) < 1e-9
      && cpScale.value(cpChart.future, at: cpNow.addingTimeInterval(200 * 3600)) == nil, "a reset's dot sits after the jump, a moment between points is on the line, past the end is none")
// the top panel gives parts up in order: the line gets shorter, then the two lines go, then the line, then the label; the total stays
let vs = CapacityTopPanel.variants
var ordered = true
for (a, b) in zip(vs, vs.dropFirst()) {
    if b.label && !a.label { ordered = false }
    if b.lines && !a.lines { ordered = false }
    if b.lines == a.lines, let wb = b.spark { if a.spark == nil || wb > a.spark! { ordered = false } }     // (with the lines gone the line has the room back)
}
check(ordered && vs.first.map { $0.label && $0.lines && $0.spark == 220 } == true && vs.last.map { !$0.label && !$0.lines && $0.spark == nil } == true,
      "the top panel: each step keeps no more than the one before, from everything to the total alone")
check(vs.firstIndex { $0.spark == 60 && $0.lines }! < vs.firstIndex { !$0.lines }! && vs.filter { $0.lines }.map { $0.spark! } == [220, 120, 60]
      && vs.firstIndex { $0.spark == nil }! > vs.firstIndex { $0.spark == 60 && !$0.lines }!, "the line shortens (220, 120, 60) before the two lines go, and goes after them")
check(CapacityTopPanel.widest == 560 && CapacityTopPanel.height <= 40, "the panel is no wider than the sketch's and no taller than the header's row")

// ---- the launcher's capacity block (Modules/audit_ui/CapacityLauncherBlock.swift): what it says to VoiceOver and in its tooltip, never a name
MainActor.assumeIsolated {
    check(CapacityLauncherValue().phase == .loading && CapacityLauncherValue().isShown && CapacityLauncherValue(phase: .ready).isShown
          && !CapacityLauncherValue(phase: .nothing).isShown, "the launcher's block: not read yet it says so, with no profile it takes no place")
    check(CapacityLauncherBlock.label(CapacityLauncherValue()) == "Capacity: reading", "VoiceOver: the block not read yet says 'Capacity: reading'")
    let said = "Capacity: 188% of an Ultra week left, 3 of 5 full. You use 175% a week, covered. December $552. Next renewal 15 Dec."
    check(CapacityLauncherBlock.label(CapacityLauncherValue(phase: .ready, total: "188%", spoken: said)) == said, "VoiceOver: a block with numbers says its spoken words, one button")
    check(CapacityLauncherBlock.hint == "Opens the Dashboard at its capacity card" && !CapacityLauncherBlock.tip.contains("@")
          && CapacityLauncherBlock.tip == CapacityLauncherBlock.hint, "the hint and the tooltip are one fixed sentence (read once by VoiceOver): no name of an account can be in it")
    // the account that renews next is a name run: said as "hidden address" while emails are hidden, as itself when they are shown
    let month = [CapacityRun("Dec $552", .strong), CapacityRun(" · "), CapacityRun(cpAnn, .name(hides: true)), CapacityRun(" renews 15 Dec")]
    check(CapacityLabel.said(month, blur: true) == "Dec $552 · hidden address renews 15 Dec" && !CapacityLabel.said(month, blur: true).contains("example")
          && CapacityLabel.said(month, blur: false).contains(cpAnn), "the month's line says hidden address for the account that renews next while emails are hidden")
    var gbCal = Calendar(identifier: .gregorian); gbCal.timeZone = TimeZone(identifier: "UTC")!
    check(CapacityWords.monthShort(cpNow, calendar: gbCal, locale: Locale(identifier: "en_GB")) == "Dec" && CapacityWords.month(cpNow, calendar: gbCal, locale: Locale(identifier: "en_GB")) == "December",
          "the month in the block is the short name (Dec), the card's is whole")
    let feed = Feed(CapacityLauncherValue())
    var n = 0
    let sub = feed.objectWillChange.sink { n += 1 }
    feed.value = CapacityLauncherValue(); feed.value = CapacityLauncherValue(phase: .ready, total: "40%", spoken: "x"); feed.value = CapacityLauncherValue(phase: .ready, total: "40%", spoken: "x")
    check(n == 1, "the block's feed publishes a change once and an equal value never (\(n))")
    sub.cancel()
}

// ---- the chart's labels: where they sit is checked as geometry (no line through a label), not by eye
do {
    let wide: (String) -> CGFloat = { CGFloat($0.count) * 6 }
    let full = "100% · 1 Ultra", short = "100%"
    let y: CGFloat = 80
    typealias Fit = CapacityLabelFit
    // free: over its line, at the left
    let free = Fit.place([full, short], lineY: y, width: 300, top: 30, base: 130, measure: wide, avoid: Fit.Obstacles())
    check(free?.text == full && free?.rect.maxY ?? 0 < y && free?.trailing == false, "a label with nothing near it sits over its line, at the left, with its whole words")
    // the path runs through its box: it goes to the other side of its line
    var crossed = Fit.Obstacles(); crossed.segments = [(CGPoint(x: 0, y: y - 8), CGPoint(x: 120, y: y - 6))]
    let under = Fit.place([full, short], lineY: y, width: 300, top: 30, base: 130, measure: wide, avoid: crossed)
    check(under?.text == full && under.map { $0.rect.minY > y && !Fit.hits($0.rect, crossed) } == true,
          "a path through a label's box moves the label to the other side of its line, clear of it (\(under?.rect ?? .zero))")
    // the "now" line through the long words: "100%" alone, clear of the line
    var nowLine = Fit.Obstacles(); nowLine.verticals = [60]
    let alone = Fit.place([full, short], lineY: y, width: 300, top: 30, base: 130, measure: wide, avoid: nowLine)
    check(alone?.text == short && alone.map { !Fit.hits($0.rect, nowLine) } == true, "a narrow chart: the 'now' line cuts the whole words, so '100%' alone is drawn (\(alone?.text ?? "-"))")
    // nothing fits: dropped, never printed over a line
    var packed = Fit.Obstacles(); packed.verticals = [5, 20, 40, 60, 90]; packed.segments = [(CGPoint(x: 0, y: y - 7), CGPoint(x: 300, y: y - 7)), (CGPoint(x: 0, y: y + 7), CGPoint(x: 300, y: y + 7))]
    check(Fit.place(["200%"], lineY: y, width: 300, top: 30, base: 130, measure: wide, avoid: packed) == nil, "no free place: the label is dropped, not overprinted")
    // the plot's edge: a label is never put outside it
    check(Fit.place(["200%"], lineY: 4, width: 300, top: 30, base: 130, measure: wide, avoid: Fit.Obstacles()).map { $0.rect.minY >= 0 } ?? true,
          "a label near the top stays inside the picture")
    // other labels count as obstacles: a second label does not print over the first
    var boxed = Fit.Obstacles(); boxed.boxes = [free!.rect]
    let second = Fit.place(["200%"], lineY: y, width: 300, top: 30, base: 130, measure: wide, avoid: boxed)
    check(second.map { !$0.rect.intersects(free!.rect) } ?? true, "a label does not overprint another")
    // the segment test itself
    let r = CGRect(x: 10, y: 10, width: 20, height: 10)
    check(Fit.segment(CGPoint(x: 0, y: 15), CGPoint(x: 50, y: 15), meets: r) && !Fit.segment(CGPoint(x: 0, y: 30), CGPoint(x: 50, y: 30), meets: r)
          && Fit.segment(CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 30), meets: r) && !Fit.segment(CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 40), meets: r),
          "a segment meets a box when a point of it is in it")
    // many layouts: whatever is placed is clear of everything it was told about
    var clear = true
    for k in 0..<60 {
        var o = Fit.Obstacles()
        o.segments = (0..<3).map { j in (CGPoint(x: 0, y: 40 + CGFloat((k * 7 + j * 23) % 80)), CGPoint(x: 300, y: 40 + CGFloat((k * 11 + j * 37) % 80))) }
        o.verticals = [CGFloat((k * 13) % 300)]
        if let s = Fit.place([full, short], lineY: 40 + CGFloat((k * 5) % 80), width: 300, top: 30, base: 130, measure: wide, avoid: o), Fit.hits(s.rect, o) { clear = false }
    }
    check(clear, "in sixty layouts, a placed label never touches a line it was to avoid")

    // the two rows of reset words: two full accounts' grey labels and a reset that brings capacity back within a few hours (Lab full,
    // Test full, Work +95%): the green one is placed, and the grey ones take what is left, never the other way round
    let lab = (x: CGFloat(100), width: CGFloat(54), full: true), test = (x: CGFloat(106), width: CGFloat(60), full: true), work = (x: CGFloat(112), width: CGFloat(78), full: false)
    let rows = CapacityTickRows.place([lab, test, work], width: 600)
    check(rows[2] != nil && rows[2]?.row == 0, "Lab full, Test full and Work +95% within hours: Work's label is placed, on the top row (\(rows))")
    let placed = rows.compactMap { $0 }
    var rowsClear = true
    for i in placed.indices { for j in placed.indices where i < j && placed[i].row == placed[j].row {
        let wi = [54, 60, 78][rows.firstIndex { $0 == placed[i] }!], wj = [54, 60, 78][rows.firstIndex { $0 == placed[j] }!]
        if placed[i].left < placed[j].left + CGFloat(wj) && placed[j].left < placed[i].left + CGFloat(wi) { rowsClear = false }
    } }
    check(rowsClear && rows[0] != nil && rows[1] == nil, "...no two labels on a row overlap, and the grey one that has no room is dropped (\(rows))")
    let calm = CapacityTickRows.place([(x: 100, width: 50, full: false), (x: 300, width: 50, full: true), (x: 480, width: 80, full: false)], width: 600)
    check(calm.allSatisfy { $0 != nil } && calm[0]?.row == 0 && calm[1]?.row == 1 && calm[2]?.row == 0, "with room, every label is placed: resets on the top row, a full account's on the second")

    // the payments under the axis: each at its tick, merged when they would touch, never dropped, never over each other or the "Renews" word
    typealias Pay = CapacityPaymentRow
    let ch: (String) -> CGFloat = { CGFloat($0.count) * 5.5 }              // (a stand-in for the text's width: 5.5 pt a character)
    let apart = Pay.place([.init(x: 100, name: "Work", amount: 200), .init(x: 400, name: "Main", amount: 100)], reserved: 46, width: 500, measure: ch)
    check(apart.map(\.text) == ["Work $200", "Main $100"] && apart[0].ticks == [100] && abs(apart[0].left + apart[0].width / 2 - 100) < 0.01,
          "payments far apart: one label each, centred on its tick (\(apart.map(\.text)))")
    let sameDay = Pay.place([.init(x: 200, name: "Work", amount: 200), .init(x: 200, name: "Main", amount: 200)], reserved: 46, width: 500, measure: ch)
    check(sameDay.count == 1 && sameDay[0].text == "Work, Main $400" && sameDay[0].ticks == [200, 200], "two on one day: one label, both names, the sum (\(sameDay.map(\.text)))")
    let closeBy = Pay.place([.init(x: 200, name: "Work", amount: 200), .init(x: 230, name: "Main", amount: 100), .init(x: 420, name: "Lab", amount: 20)], reserved: 46, width: 500, measure: ch)
    check(closeBy.map(\.text) == ["Work, Main $300", "Lab $20"] && closeBy[0].ticks == [200, 230], "two ticks too close to read apart are said together, the third stands alone (\(closeBy.map(\.text)))")
    let noPrice = Pay.place([.init(x: 200, name: "Work", amount: nil)], reserved: 46, width: 500, measure: ch)
    check(noPrice.map(\.text) == ["Work renews"], "no price: it only says it renews")
    // a chain of merges, and the edges: the first label never starts before the reserved room, the last never ends past the width
    var crowd: [Pay.Item] = []
    for i in 0..<6 { crowd.append(.init(x: 30 + CGFloat(i) * 40, name: ["Work", "Main", "Lab", "Side", "Test", "Old"][i], amount: 100)) }
    let many = Pay.place(crowd, reserved: 46, width: 270, measure: ch)
    var clearRow = many.allSatisfy { $0.left >= 46 && $0.left + $0.width <= 270 }
    for (a, b) in zip(many, many.dropFirst()) where a.left + a.width + 8 > b.left { clearRow = false }
    check(clearRow && many.flatMap(\.ticks).count == 6 && many.map(\.text).allSatisfy { $0.contains("$") },
          "six payments in 270 pt: every tick has a label, none touches another or the Renews word, none leaves the chart (\(many.map(\.text)))")
    let tight = Pay.place([.init(x: 250, name: "Work, Main, Lab, Side", amount: 700), .init(x: 255, name: "Test", amount: 20)], reserved: 46, width: 150, measure: ch)
    check(tight.count == 1 && tight[0].text == "$720" && tight[0].left >= 46, "too many names for the room: the sum alone (\(tight.map(\.text)))")
    // the pointer to the next payment beyond the window, in the longest form that fits
    let next = CapacityNextPay(at: Date(), day: "23 Dec", payments: [CapacityMark(at: Date(), text: "$200", name: "Work", amount: 200)])
    check(Pay.pointer(next, names: ["Work"], width: 400, measure: ch) == "Work renews 23 Dec · $200 ›"
          && Pay.pointer(next, names: ["Work"], width: 125, measure: ch) == "renews 23 Dec · $200 ›"
          && Pay.pointer(next, names: ["Work"], width: 90, measure: ch) == "23 Dec · $200 ›"
          && Pay.pointer(next, names: ["Work"], width: 40, measure: ch) == "23 Dec ›", "the pointer shortens as the room does: names, then 'renews', then the price")
    let two = CapacityNextPay(at: Date(), day: "23 Dec", payments: [CapacityMark(at: Date(), text: "$200", name: "Work", amount: 200), CapacityMark(at: Date(), text: "$100", name: "Main", amount: 100)])
    check(Pay.pointer(two, names: ["Work", "Main"], width: 400, measure: ch) == "Work, Main renews 23 Dec · $300 ›", "two payments on the next day are one pointer with the sum")
    // a payment with no price never takes the known sum away: it is counted beside it
    let withOdd = CapacityNextPay(at: Date(), day: "23 Dec", payments: [CapacityMark(at: Date(), text: "$200", name: "Work", amount: 200), CapacityMark(at: Date(), text: "renews", name: "Odd")])
    check(Pay.words(names: ["Work", "Odd"], amounts: [200, nil]) == "Work, Odd $200 + 1 unpriced" && Pay.words(names: ["Work", "Odd"], amounts: [200, nil], withNames: false) == "$200 + 1 unpriced"
          && Pay.words(names: ["Odd"], amounts: [nil]) == "Odd renews" && Pay.words(names: ["Odd", "Old"], amounts: [nil, nil], withNames: false) == "2 renewals",
          "merged payments with one unpriced: the known sum and '+ 1 unpriced'; all unpriced: just that they renew")
    check(Pay.pointer(withOdd, names: ["Work", "Odd"], width: 300, measure: ch) == "Work, Odd renews 23 Dec · $200 + 1 unpriced ›"
          && Pay.pointer(withOdd, names: ["Work", "Odd"], width: 160, measure: ch) == "23 Dec · $200 + 1 unpriced ›"
          && Pay.pointer(withOdd, names: ["Work", "Odd"], width: 120, measure: ch) == "23 Dec ›",
          "the pointer keeps the known sum with the unpriced one counted (\(Pay.pointer(withOdd, names: ["Work", "Odd"], width: 300, measure: ch)))")
    let mixedRow = Pay.place([.init(x: 200, name: "Work", amount: 200), .init(x: 200, name: "Odd", amount: nil)], reserved: 46, width: 340, measure: ch)
    check(mixedRow.map(\.text) == ["Work, Odd $200 + 1 unpriced"], "two on one day, one unpriced: one label that keeps Work's $200 (\(mixedRow.map(\.text)))")
    check(BillingText.parseMoney("0") == .set(0) && BillingText.parseMoney("$0.00") == .set(0), "a typed 0 is a price, not an empty field")
    check(CapacityMark(at: Date(), text: "$20", name: "Test").cost == 20 && CapacityMark(at: Date(), text: "renews").cost == nil, "a payment from a file with no amount reads it from its text")
    // the row has room only when it has something to say
    let bare = CapacityChart(from: Date(), to: Date(), now: Date(), past: [], future: [], ceiling: [], ticks: [], days: [], renewals: [], unitLabel: "", ceilingLabel: "", summary: "")
    var pointed = bare; pointed.nextPay = next
    var inside = bare; inside.renewals = [CapacityMark(at: Date(), text: "$20", name: "Test")]
    check(!bare.hasPayRow && pointed.hasPayRow && inside.hasPayRow && CapacityChartView.height(plot: 100, for: pointed) == 100 && CapacityChartView.height(plot: 100, for: bare) == 112,
          "the chart has its payments row only with a payment or a pointer")
}

// ---- Capacity in the menu bar (Modules/audit_ui/CapacityBar*.swift): a name in the menu, and what the menu row says to VoiceOver
do {
    _ = NSApplication.shared
    // a long name is cut in the middle to the stand-in's room; a shorter one is left as it is
    let room = CapacityMenuName.room, longAddress = String(repeating: "verylongname", count: 6) + "@example.com"
    let cut = CapacityMenuName.fit(longAddress)
    check(room == AddressText.standIn.count && CapacityMenuName.fit("ann@example.com") == "ann@example.com" && CapacityMenuName.fit("Work") == "Work",
          "a name that fits is left as it is (\(room) characters is the room)")
    check(cut.count == room && cut.contains("…") && cut.hasPrefix("verylongname") && cut.hasSuffix(".com") && !cut.contains(String(repeating: "verylongname", count: 3)),
          "a long address is cut in the middle to the room, its two ends kept (\(cut))")
    check(CapacityMenuName.fit(String(repeating: "x", count: room)).count == room && CapacityMenuName.fit(String(repeating: "x", count: room + 1)).count == room, "...at the room's edge: whole, then cut by one")
    check(CapacityLabel.drawn(longAddress, hides: true, blur: true) == "hidden address" && CapacityLabel.drawn(longAddress, hides: true, blur: false) == cut
          && CapacityLabel.drawn("Work", hides: false, blur: true) == "Work" && CapacityLabel.name(longAddress, hides: true, blur: false) == longAddress,
          "a chart label is cut the same way (a hidden one is still 'hidden address'); the spoken words keep the whole address")
    // one line at a fixed height, and no wider than the stand-in's room however long the name is, with the setting on or off
    func measured(_ name: String, hides: Bool) -> CGSize {
        NSHostingView(rootView: CapacityMenuName(name: name, hides: hides, size: 11).font(.system(size: 11))).fittingSize
    }
    let saved = AddressPrivacy.shared.blur
    var heights = Set<CGFloat>(), widthsHidden = Set<CGFloat>()
    for blur in [true, false] {
        AddressPrivacy.shared.apply(blur: blur)
        for n in ["a@b.test", "ann@example.com", longAddress] {
            let s = measured(n, hides: true); heights.insert(s.height); if blur { widthsHidden.insert(s.width) }
        }
        heights.insert(measured("Work", hides: false).height); heights.insert(measured(String(repeating: "W", count: 80), hides: false).height)
    }
    check(heights.count == 1 && widthsHidden.count == 1, "a hidden address and a revealed one, short or very long: one height (\(heights)), one width while hidden (\(widthsHidden))")
    AddressPrivacy.shared.apply(blur: true)
    let standInWidth = NSHostingView(rootView: Text(verbatim: AddressText.standIn).font(.system(size: 11))).fittingSize.width
    let widest = NSHostingView(rootView: Text(verbatim: String(repeating: "W", count: CapacityMenuName.room)).font(.system(size: 11))).fittingSize.width
    let wHidden = measured(longAddress, hides: true).width, wPlain = measured(String(repeating: "W", count: 80), hides: false).width
    check(wHidden <= standInWidth + 8 && wPlain <= widest + 8,
          "no name is wider than its room, so nothing clips or wraps out of its row (hidden \(Int(wHidden)) of \(Int(standInWidth)) pt, 80 wide letters \(Int(wPlain)) of \(Int(widest)) pt)")
    AddressPrivacy.shared.apply(blur: saved)

    // what the menu row says to VoiceOver: the bar's sentence and who brings the reset; a name as its words while addresses are hidden, now
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    func reset(_ name: String, hides: Bool) -> CapacityBarReset { CapacityBarReset(at: at.addingTimeInterval(30 * 3600), moment: "Sat 09:00", amount: "+95%", back: "95%", name: name, nameHides: hides) }
    func value(_ r: CapacityBarReset, state: CapacityBarValue.State = .quiet) -> CapacityBarValue {
        CapacityBarValue(state: state, total: "188%", counted: 5, full: 3, accounts: 5, fill: 0.6, tick: 0.32, unit: "an Ultra week", level: 30, next: r)
    }
    let hiddenOn = AddressPrivacy(blur: true), hiddenOff = AddressPrivacy(blur: false)
    let named = value(reset("Work", hides: false)), addr = value(reset("ann@example.com", hides: true))
    check(CapacityBarSpoken.menu(named, privacy: hiddenOn, now: at).hasSuffix("brings back 95% from Work.") && !named.spoken(now: at).contains("Work"),
          "the menu row names an account that isn't an address; the bar's own sentence never names one (\(CapacityBarSpoken.menu(named, privacy: hiddenOn, now: at)))")
    let spokenHidden = CapacityBarSpoken.menu(addr, privacy: hiddenOn, now: at)
    check(spokenHidden.hasSuffix("from hidden address.") && !spokenHidden.contains("ann") && !spokenHidden.contains("example") && !addr.spoken(now: at).contains("ann")
          && CapacityBarSpoken.menu(addr, privacy: hiddenOff, now: at).contains("from ann@example.com"),
          "an address is said as 'hidden address' while the setting hides, and as itself when it doesn't (\(spokenHidden))")
    // (the item was told the name is no address, but it is one, and the setting turned on since: still not said)
    let late = value(reset("bob@example.com", hides: false))
    check(!CapacityBarSpoken.menu(late, privacy: hiddenOn, now: at).contains("bob") && CapacityBarSpoken.menu(value(reset("Work", hides: false), state: .lit), privacy: hiddenOn, now: at).contains("Next reset in 1 day 6 hours brings back 95% from Work"),
          "an address the item thought was a name is still hidden when the setting says so; lit says the countdown")
    check(CapacityBarValue.reading.spoken(now: at) == "Capacity: Reading usage." && CapacityBarValue.reading.state == .nothing && CapacityBarValue.reading.total == "–" && !CapacityBarValue.reading.silent,
          "before the first model: 'Reading usage', the dash, not silent")
    // the account rows (two lines: name, bar, number; plan, reset, payment): VoiceOver reads one sentence per row, as the three-line row did,
    // and a name is cut only past the column (110 pt, or two fifths of a wider list)
    func sampleRow(_ name: String, hides: Bool = false, plan: String = "Max", tag: String? = nil) -> CapacityRow {
        CapacityRow(id: name, name: name, nameHides: hides, plan: plan, level: 0.28, adds: "28%", line: [CapacityRun("Resets Wed 03:00")], tag: tag,
                    money: [CapacityRun("ends 18 Dec")], dim: false)
    }
    let privacyOff = false
    check(CapacityRowView(row: sampleRow("Side", tag: "cancelled"), blur: privacyOff, odd: false).spoken == "Side, Max, adds 28%, Resets Wed 03:00, cancelled, ends 18 Dec",
          "a row says its name, plan, what it adds, its reset, its tag and its payment, in one sentence (\(CapacityRowView(row: sampleRow("Side", tag: "cancelled"), blur: privacyOff, odd: false).spoken))")
    check(!CapacityRowView(row: sampleRow("ann@example.com", hides: true), blur: true, odd: false).spoken.contains("ann"),
          "a row with a hidden address says 'hidden address', never the address")
    // the list's (i): VoiceOver says what it is, not the kit's "About this setting"; the text it carries is the caption
    check(CapacityInfoMark.label == "What the bar and the number mean" && !CapacityInfoMark.label.lowercased().contains("setting"),
          "the list's (i) is called '\(CapacityInfoMark.label)' for VoiceOver, not 'About this setting'")
    // (the names' column in the real layout, the bars starting at one x and a name cut at its column, is measured in the pictures:
    // Checks/render, capacity-wide-*: checkListBars)
    check(CapacityRows.nameCap(listWidth: 340) == 136 && CapacityRows.nameCap(listWidth: 200) == 110 && CapacityRows.nameCap(listWidth: 0) == 110 && CapacityRows.nameCap(listWidth: 700) == 280,
          "the names' column takes 110 pt at the least and two fifths of a wide list at the most (\(CapacityRows.nameCap(listWidth: 340)), \(CapacityRows.nameCap(listWidth: 700)))")
}

// ---- a billing row that needs a look (BillingReview): pictures at a regular and a narrow width into Checks/.work/audit_ui/out
MainActor.assumeIsolated {
    /// The size a view takes and its picture, in one face.
    func draw(_ v: some View, _ name: String?, face: FaceTheme, width: CGFloat) -> CGSize {
        let host = NSHostingView(rootView: v.frame(width: width).padding(name == nil ? 0 : 16).background(name == nil ? Color.clear : (face.light ? Color.hex(0xd9dbe0) : Color.hex(0x17181b)))
            .environment(\.face, face).environment(\.colorScheme, face.light ? .light : .dark))
        host.appearance = NSAppearance(named: face.light ? .aqua : .darkAqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        if let name, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            let out = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent().appendingPathComponent("out")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        return host.fittingSize
    }
    let billing = BillingSource(edit: { _, _ in })
    let row = BillingAccount(key: "a", name: "Work", plan: "Ultra", kind: .renews, date: Date(timeIntervalSince1970: 1_800_000_000), price: 200, typed: true, paysThisMonth: true)
    var asks = row
    asks.key = "b"; asks.name = "Lab"; asks.review = "Billing is on, but a cancellation was recorded on 3 Dec 2026: check the switch."
    billing.set(accounts: [row, asks], total: nil)
    for (n, face) in [("std", FaceTheme.of(.std)), ("silver", FaceTheme.of(.silver))] {
        for (w, width) in [("wide", CGFloat(720)), ("narrow", 440)] {
            _ = draw(BillingCard(source: billing), "billing-review-\(n)-\(w)", face: face, width: width)
        }
    }
    // the line under a row moves nothing above it
    func height(_ a: BillingAccount) -> CGFloat { let s = BillingSource(edit: { _, _ in }); s.set(accounts: [a], total: nil); return draw(BillingRow(account: a, first: true).environment(\.billingSource, s), nil, face: .std, width: 640).height }
    var plain = asks; plain.review = nil
    check(height(asks) > height(plain) + 10 && height(asks) < height(plain) + 40, "a row that needs a look is one line taller, and no other")
}

// the Import page's password field: typed in a real field of a window nobody sees, and empty again once it isn't about this file any more
MainActor.assumeIsolated {
    final class Box: ObservableObject { @Published var v = ImportValue() }
    let box = Box()
    box.v.phase = .password(why: nil); box.v.file = "a.dmg"; box.v.selection = 1
    var opened: [String] = [], actions = ImportActions()
    actions.open = { opened.append($0) }
    let page = ImportPage(live: LiveValue([box]) { box.v }, id: "p", actions: actions, happens: { nil }, running: { nil }, steps: { fatalError("no steps here") },
                          consent: ConsentApp(face: { .std }, readLicense: {}, note: { _ in }), width: 700)
    let host = NSHostingView(rootView: page.frame(width: 700, height: 1400).environment(\.face, FaceTheme.of(.std)))
    host.frame = CGRect(x: 0, y: 0, width: 700, height: 1400)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = host
    func settle() { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15)); host.layoutSubtreeIfNeeded() }
    func field(_ v: NSView) -> NSSecureTextField? { (v as? NSSecureTextField) ?? v.subviews.lazy.compactMap(field).first }
    func type(_ s: String) {
        guard let f = field(host) else { return }
        window.makeFirstResponder(f)
        (f.currentEditor() as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0))
        settle()
    }
    func typed() -> String? { window.makeFirstResponder(nil); settle(); return field(host)?.stringValue }
    settle()
    type("for the first")
    box.v.note = "something else on the page changes"; settle()
    check(typed() == "for the first", "a password stays typed while the page is about the same file (\(typed() ?? "no field"))")
    box.v.selection = 2; settle()
    check(typed() == "", "the same file chosen again: the field is empty (\(typed()?.count ?? -1))")
    type("for the second")
    let second = typed()
    box.v.phase = .opening("reading the file"); settle()
    let away = field(host) == nil
    box.v.phase = .password(why: nil); settle()
    check(second == "for the second" && away && typed() == "", "the page asks for no password any more: what was typed is gone when it asks again")
    box.v.phase = .password(why: "That password isn't right."); settle()
    type("once more"); box.v.phase = .password(why: nil); settle()
    check(typed() == "once more", "…while it still asks, only the reason changing takes nothing away")
    check(opened.isEmpty, "none of it was handed over")
}

// the storage cards on Settings ▸ General: one quiet card until the app has looked, then the inspector, with what came of the last thing asked
MainActor.assumeIsolated {
    let feed = Feed<StorageInspectorState?>(nil)
    var asked = 0
    let cards = StorageInspectorCards(feed: feed, actions: StorageInspectorActions(), appear: { asked += 1 })
    let host = NSHostingView(rootView: cards.frame(width: 420).environment(\.face, FaceTheme.of(.std)))
    func height() -> CGFloat { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); return host.fittingSize.height }
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 900), styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = host
    let waiting = height()
    check(asked == 1 && waiting > 40, "the app is asked to look when the cards show, once (\(asked))")
    feed.value = StorageInspectorState(budget: .init(usedBytes: 1 << 30))
    let found = height()
    feed.value?.note = "Deleted 2 backups, which freed 1.2 GB."
    let noted = height()
    check(found > waiting && noted > found + 20 && noted < found + 70, "the inspector takes its place, and a note is one strip more (\(waiting), \(found), \(noted))")
    feed.value?.note = ""
    check(height() == found, "…which leaves no gap when it goes")
}

// ---- Diagnostics and the word on a newer release: no key moves or changes its size, whatever is found, pressed or under way
MainActor.assumeIsolated {
    // (SwiftUI builds what a screen reader sees only once one has asked for it: this is how VoiceOver asks, as in cl_ui's own audit)
    _ = NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
    func read(_ o: NSObject, _ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
    /// The keys and switches in a view, as a screen reader finds them.
    func elements(_ host: NSView) -> [(name: String, object: NSObject, frame: CGRect)] {
        var out: [(name: String, object: NSObject, frame: CGRect)] = []
        func walk(_ e: Any) {
            guard let o = e as? NSObject else { return }
            if ["AXButton", "AXCheckBox"].contains(read(o, "accessibilityRole") as? String ?? "") {
                let words = ["accessibilityLabel", "accessibilityTitle"].compactMap { read(o, $0) as? String }.first { !$0.isEmpty }
                out.append((words ?? "?", o, (read(o, "accessibilityFrame") as? NSValue)?.rectValue ?? .null))
            }
            for c in (read(o, "accessibilityChildren") as? [Any]) ?? [] { walk(c) }
        }
        walk(host)
        return out
    }
    func controls(_ host: NSView) -> [String: CGRect] { Dictionary(elements(host).map { ($0.name, $0.frame) }, uniquingKeysWith: { a, _ in a }) }
    func same(_ a: CGRect?, _ b: CGRect?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5 && abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5
    }
    func window(_ v: some View, _ size: CGSize) -> (NSWindow, NSView) {
        let host = NSHostingView(rootView: v)
        host.frame = CGRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.contentView = host
        return (w, host)
    }
    func settle(_ host: NSView) { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); host.layoutSubtreeIfNeeded() }

    // the sheet: before the first look, with everything found, looking again, a copy made, a file that couldn't be saved
    final class Box: ObservableObject { @Published var v = DoctorValue(sections: [], checked: nil, running: true, problem: nil) }
    let box = Box()
    var runs = 0, copies = 0, exports = 0
    let long = "“A profile with quite a long name that goes on” has it on, but Claude Code's settings there don't run it; “Another one” has it on, but Claude Code's settings switch such helpers off"
    let found: [DoctorValue.Section] = [
        .init(title: "This cl_audit", findings: [.init(name: "Version", status: .ok, detail: "26.12.1, build 512"), .init(name: "Data folder", status: .ok, detail: "in its place")]),
        .init(title: "Background agent", findings: [.init(name: "Reading", status: .failed, detail: "not running: no usage is read and no alert sent"), .init(name: "Login item", status: .warning, detail: "macOS waits for you: System Settings ▸ General ▸ Login Items & Extensions ▸ cl_audit")]),
        .init(title: "Waiting on you", findings: [.init(name: "Helper", status: .warning, detail: long)]),
        .init(title: "Backups", findings: [.init(name: "Folder", status: .note, detail: "none made yet"), .init(name: "Originals kept for now", status: .ok, detail: "none")])]
    func sheet(_ face: Face) -> DoctorView {
        DoctorView(owner: LiveOwner(box), value: { ($0.object as! Box).v }, actions: { _ in DoctorActions(run: { runs += 1 }, copy: { copies += 1; return true }, export: { exports += 1 }, close: {}) }, face: face)
    }
    let (w, host) = window(sheet(.std), CGSize(width: DoctorView.width, height: 620))
    settle(host)
    let size = host.fittingSize, first = controls(host)
    check(runs == 1 && first.count == 4 && size.width == DoctorView.width, "Diagnostics looks once when it opens; its four keys are there from the start (\(first.keys.sorted()), \(size))")
    func stays(_ what: String) {
        settle(host)
        let now = controls(host)
        // (two keys change their words; each is found again where it was. The list's own scroller is one more)
        check(now.count >= 4 && first.values.allSatisfy { f in now.values.contains { same($0, f) } } && host.fittingSize == size, "…\(what): no key moves or changes its size, nor does the sheet (\(now.values.map(\.minX).sorted()) \(host.fittingSize))")
    }
    box.v = DoctorValue(sections: found, checked: "14:02", running: false, problem: nil); stays("everything found")
    box.v.running = true; stays("looking again")
    box.v.running = false; box.v.problem = "The file couldn't be saved: you don't have permission to write in that folder, which is on a disk that is read only, and this goes on for longer than a line."
    stays("a file that couldn't be saved")
    box.v.problem = nil
    settle(host)
    _ = elements(host).first { $0.name.hasPrefix("Copy") }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
    stays("copied")
    check(copies == 1 && exports == 0, "…Copy copies once (\(copies))")
    w.contentView = nil
    check(DoctorValue(sections: found, checked: nil, running: false, problem: nil).summary.words == "1 failed, 2 to check" && DoctorValue(sections: [found[0]], checked: nil, running: false, problem: nil).summary.words == "Nothing wrong"
          && DoctorValue(sections: [found[3]], checked: nil, running: false, problem: nil).summary.status == .ok, "the outcome at a glance: the worst first; a note is nothing wrong")

    // the badge in its row: none, one out, off
    final class Newer: ObservableObject { @Published var v = NewerRelease(asks: true, version: nil) }
    struct About: View {
        @ObservedObject var newer: Newer
        let open: () -> Void
        var body: some View {
            SCard(title: "About") {
                SRow(label: "Updates", first: true) { SSwitch(isOn: Binding(get: { newer.v.asks }, set: { _ in }), on: "checked daily", off: "not checked") }
                SRow(label: "Newer version") { NewerBadge(newer: newer.v, open: open) }
                SRow(label: "Something wrong?") { Button("Diagnostics…") {}.buttonStyle(PillButtonStyle(compact: true)) }
            }.frame(width: 340).environment(\.face, FaceTheme.of(.std)).environment(\.settingsColumnWidth, 340)
        }
    }
    var opened = 0
    let newer = Newer(), (aw, ahost) = window(About(newer: newer, open: { opened += 1 }), CGSize(width: 340, height: 200))
    var frames: [[String: CGRect]] = [], heights: [CGFloat] = []
    for n in [NewerRelease(asks: true, version: nil), .init(asks: true, version: "26.12.10"), .init(asks: false, version: nil)] {
        newer.v = n; settle(ahost); frames.append(controls(ahost)); heights.append(ahost.fittingSize.height)
        _ = elements(ahost).first { $0.name.contains("is out") }?.object.perform(NSSelectorFromString("accessibilityPerformPress"))
    }
    aw.contentView = nil
    let key = "Diagnostics…"
    // (cl_ui's switch is drawn a point deeper while it is off: its place is its top left corner and its width)
    let ways = frames.compactMap { $0["Updates"] }.map { [$0.minX, $0.maxY, $0.width] }
    check(frames[0][key] != nil && same(frames[0][key], frames[1][key]) && same(frames[0][key], frames[2][key]) && ways.count == 3 && Set(ways).count == 1 && Set(heights).count == 1,
          "a newer release coming out, and the switch above it, move nothing in About (\(heights), \(frames))")
    check(frames[1].keys.contains { $0.contains("26.12.10 is out") } && !frames[0].keys.contains { $0.contains("is out") } && opened == 1, "…and it is a key only while there is one, which opens its page (\(opened))")

    // pictures of the sheet in each face, for a person to look at
    for face in [Face.std, .black, .silver] {
        box.v = DoctorValue(sections: found, checked: "14:02", running: false, problem: nil)
        let (w, host) = window(sheet(face), size)
        host.appearance = NSAppearance(named: FaceTheme.of(face).light ? .aqua : .darkAqua)
        settle(host)
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            let out = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent().appendingPathComponent("out")
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("doctor-\(face.rawValue).png"))
        }
        w.contentView = nil
    }

    // ---- a profile turned off: the Profile card's Enabled switch, the tiles and the note, in every face and width
    final class Turned: ObservableObject { @Published var on = true }
    let turned = Turned()
    let tileIcon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true }
    /// The tile bar's two tiles (the second beside the one that is turned off) and the Profile card, as Settings has them.
    struct Profiled: View {
        @ObservedObject var turned: Turned
        let width: CGFloat, icon: NSImage
        private var value: AccountSettingsValue {
            var v = AccountSettingsValue()
            v.name = "Work"; v.label = "WORK"; v.shownName = "Work"; v.choices.enabled = turned.on
            v.accents = ["a", "b", "c"].map { ColourOption(id: $0, title: $0, colors: [.systemPink]) }; v.accent = "a"
            return v
        }
        private func tile(_ id: String) -> AccountTile {
            AccountTile(live: LiveValue([turned]) { .init(icon: icon, name: id, sub: id == "Work" ? "~/.c" : "~/.claude", light: .systemPink, selected: id == "Work", disabled: id == "Work" && !turned.on) },
                        choose: {}, remove: {}, display: { SwitchTileDisplay(live: LiveValue { nil }, open: {}) })
        }
        var body: some View {
            var actions = AccountSettingsActions()
            actions.choose = { now, _ in turned.on = now.enabled }
            let parts = AccountSettingsParts(waiting: { fatalError() }, sessions: { fatalError() }, menuBar: { fatalError() }, claudeMissing: { fatalError() }, strip: { fatalError() },
                                             ended: { fatalError() }, billing: { fatalError() }, folders: { [] }, runsWords: { "" })
            return VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { tile("Work"); tile("Side") }.fixedSize()
                AccountSettingsPage(v: value, actions: actions, parts: parts, privacy: AddressPrivacy.shared, width: width, picked: nil).accountCard
                    .environment(\.settingsColumnWidth, width)
                SCard(title: "Alerts") { SRow(label: "Refresh every", first: true) { SSwitch(isOn: .constant(true), on: "on", off: "off") } }.resting(!turned.on)
                DisabledNote(words: .init(title: "All profiles disabled", detail: "Nothing is read. Turn a profile on in Settings: everything set for it is kept."), open: {})
            }
            .frame(width: width, alignment: .topLeading)
            .background(ChassisBackground())
        }
    }
    let presses = NSSelectorFromString("accessibilityPerformPress")
    for face in [Face.std, .black, .silver] {
        for contrast in [false, true] {
            for width in stride(from: CGFloat(320), through: 460, by: 20) {
                let name = "\(face.rawValue)\(contrast ? ", high contrast" : ""), \(Int(width)) pt"
                var cut: [CutLabel] = []
                turned.on = true
                let (w, host) = window(Profiled(turned: turned, width: width, icon: tileIcon).face(face, highContrast: contrast).collectingCutLabels(edges: true) { cut = $0 },
                                       CGSize(width: width, height: 620))
                settle(host)
                let on = elements(host), height = host.fittingSize.height, whole = cut
                let sw = on.first { $0.name == "Enabled" }
                check(whole.isEmpty, "\(name), enabled: no label is cut (\(whole))")
                check(sw != nil && (read(sw!.object, "accessibilityValue") as? String).map { ["on", "1"].contains($0) } ?? ((read(sw!.object, "accessibilityValue") as? NSNumber)?.intValue == 1),
                      "\(name): the switch is read as Enabled, on (\(sw.map { "\(read($0.object, "accessibilityValue") ?? "nil")" } ?? "none"))")
                _ = sw?.object.perform(presses)
                settle(host); settle(host)
                let off = elements(host)
                check(!turned.on && cut.isEmpty, "\(name), disabled: no label is cut (\(cut))")
                let said = off.first { $0.name == "Enabled" }.flatMap { read($0.object, "accessibilityValue") }.map { "\($0)" }
                check(said == "off" || said == "0", "\(name): …and off once pressed (\(said ?? "none"))")
                // every control where it was: its left and top edges and its width to half a point, its height too but for the switch itself,
                // which cl_ui draws a point deeper while it is off. The tile's own name says Disabled now
                let moved = zip(on, off).filter { a, b in
                    abs(a.frame.minX - b.frame.minX) > 0.5 || abs(a.frame.maxY - b.frame.maxY) > 0.5 || abs(a.frame.width - b.frame.width) > 0.5
                        || (a.name != "Enabled" && abs(a.frame.height - b.frame.height) > 0.5)
                }
                check(on.count == off.count && moved.isEmpty && abs(host.fittingSize.height - height) <= 0.5, "\(name): turned off, no control moves or changes its size (\(moved.map { "\($0.0.name) \($0.0.frame) \($0.1.frame)" }))")
                let tiles = off.filter { $0.name.uppercased().hasPrefix("WORK") || $0.name.uppercased().hasPrefix("SIDE") }.map(\.name)
                check(tiles.contains { $0.contains("Disabled") } && !on.contains { $0.name.contains("Disabled") } && !tiles.contains { $0.uppercased().hasPrefix("SIDE") && $0.contains("Disabled") },
                      "\(name): its tile says Disabled, and only its (\(tiles))")
                if width == 320 || width == 460 {
                    host.appearance = NSAppearance(named: FaceTheme.of(face).light ? .aqua : .darkAqua)
                    settle(host)
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        let out = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent().appendingPathComponent("out")
                        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("disabled-\(face.rawValue)\(contrast ? "-hc" : "")-\(Int(width)).png"))
                    }
                }
                w.contentView = nil
            }
        }
    }
    check(FaceTheme.of(.std).animation(.standard, reduceMotion: true) == nil && FaceTheme.of(.std).animation(.standard, reduceMotion: false) != nil, "the dimming is animated, and at once with Reduce motion")

    // ---- the profile badge: the style for all (General) and the symbol of one (its page). A press moves no control
    final class Picked: ObservableObject { @Published var style = IdentityBadgeStyle.monogram; @Published var symbol: String? }
    let picked = Picked()
    let tiles = (0..<3).map { _ in tileIcon }
    struct Badges: View {
        @ObservedObject var picked: Picked
        let width: CGFloat, tiles: [NSImage]
        private var value: AccountSettingsValue {
            var v = AccountSettingsValue()
            v.name = "Work"; v.label = "WORK"; v.shownName = "Work"
            v.accents = ["a", "b", "c"].map { ColourOption(id: $0, title: $0, colors: [.systemPink]) }; v.accent = "a"
            v.badgeSymbol = picked.symbol
            // (Dock tile for all wins over a profile's symbol, as in the app: ProfileBadge.spec)
            let style: IdentityBadgeStyle = picked.style == .usageTile ? .usageTile : (picked.symbol != nil ? .emblem : picked.style)
            v.badgePreview = IdentityBadgeSpec(name: "Work", style: style, tint: .hex(0x3b82f6), symbol: picked.symbol, size: .large)
            v.badgeTile = picked.style == .usageTile ? tiles[0] : nil
            return v
        }
        var body: some View {
            var actions = AccountSettingsActions()
            actions.pickBadgeSymbol = { picked.symbol = $0 }
            let parts = AccountSettingsParts(waiting: { fatalError() }, sessions: { fatalError() }, menuBar: { fatalError() }, claudeMissing: { fatalError() }, strip: { fatalError() },
                                             ended: { fatalError() }, billing: { fatalError() }, folders: { [] }, runsWords: { "" })
            return VStack(alignment: .leading, spacing: 10) {
                SCard(title: "Dashboard cards") {
                    SRow(label: "Profile icons", first: true, stacked: true) {
                        ProfileIconsChoice(style: picked.style, tiles: picked.style == .usageTile ? tiles : [], pick: { picked.style = $0 })
                    }
                }
                AccountSettingsPage(v: value, actions: actions, parts: parts, privacy: AddressPrivacy.shared, width: width, picked: nil).accountCard
                    .environment(\.settingsColumnWidth, width)
            }
            .frame(width: width, alignment: .topLeading)
            .background(ChassisBackground())
        }
    }
    let symbolKeys = [BadgeSymbolPicker.title(nil)] + IdentityBadgeSymbols.all.map { BadgeSymbolPicker.title($0) }
    check(Set(symbolKeys).count == 17 && IdentityBadgeSymbols.all.allSatisfy { BadgeSymbolPicker.titles[$0] != nil }, "every curated symbol has a name of its own")
    for face in [Face.std, .silver] {
        for width in [CGFloat(340), 460, 708] {
            let name = "badge, \(face.rawValue), \(Int(width)) pt"
            picked.style = .monogram; picked.symbol = nil
            var cut: [CutLabel] = []
            let (w, host) = window(Badges(picked: picked, width: width, tiles: tiles).face(face).collectingCutLabels(edges: true) { cut = $0 }, CGSize(width: width, height: 900))
            settle(host)
            let first = elements(host), height = host.fittingSize.height
            let found = symbolKeys.filter { title in first.contains { $0.name == "Badge icon \(title)" } }
            check(found.count == 17, "\(name): Auto and the sixteen symbols are keys a screen reader finds (\(found.count))")
            func press(_ control: String, _ done: () -> Bool) {
                _ = elements(host).first { $0.name.caseInsensitiveCompare(control) == .orderedSame }?.object.perform(presses)
                settle(host)
                let now = elements(host)
                let moved = zip(first, now).filter { a, b in !same(a.frame, b.frame) }
                check(done() && cut.isEmpty && first.count == now.count && moved.isEmpty && abs(host.fittingSize.height - height) <= 0.5,
                      "\(name): after \(control), no control moves and nothing is cut (done \(done()), \(cut), \(moved.map { "\($0.0.name) \($0.0.frame) \($0.1.frame)" }))")
            }
            func shot(_ state: String) {
                guard width != 460 else { return }
                host.appearance = NSAppearance(named: FaceTheme.of(face).light ? .aqua : .darkAqua)
                settle(host)
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let out = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent().appendingPathComponent("out")
                    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("badge-\(face.rawValue)-\(Int(width))-\(state).png"))
                }
            }
            shot("monogram")
            press("Ring") { picked.style == .ring }
            shot("ring")
            press("Symbol") { picked.style == .emblem }
            shot("symbol")
            press("Dock tile") { picked.style == .usageTile }
            shot("tile")
            press("Monogram") { picked.style == .monogram }
            press("Badge icon Leaf") { picked.symbol == "leaf" }
            shot("leaf")
            press("Badge icon Paper plane") { picked.symbol == "paperplane" }
            press("Badge icon Auto") { picked.symbol == nil }
            w.contentView = nil
        }
    }

    // ---- a Codex or Antigravity profile's page, and ＋ Add profile's switch between Claude and a tool's page
    let out = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent().appendingPathComponent("out")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func picture(_ host: NSView, _ face: Face, _ name: String) {
        host.appearance = NSAppearance(named: FaceTheme.of(face).light ? .aqua : .darkAqua)
        settle(host)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
    }
    final class Tool: ObservableObject {
        let kind: ToolProfileSettingsValue.Source.Kind
        @Published var consent = false
        @Published var enabled = true
        @Published var notify = true
        init(_ kind: ToolProfileSettingsValue.Source.Kind) { self.kind = kind }
        var value: ToolProfileSettingsValue {
            var v = ToolProfileSettingsValue()
            v.name = "Work"; v.label = "WRK"; v.shownName = "Work"; v.enabled = enabled
            v.accents = ["a", "b", "c"].map { ColourOption(id: $0, title: $0, colors: [.systemTeal]) }; v.accent = "a"
            let pip = IdentityProviderPip(label: "Codex", tint: .hex(0x10a37f), glyph: "terminal")
            v.badge = IdentityBadgeSpec(name: "Work", tint: .hex(0x14b8a6), size: .large, providerPip: pip, enabled: enabled)
            var s = ToolProfileSettingsValue.Source(kind: kind)
            let antigravity = kind == .antigravity
            s.title = antigravity ? "Antigravity" : "Codex"; s.provider = s.title
            s.folder = antigravity ? "~" : "~/.codex"
            s.canRefresh = enabled && (!antigravity || consent)
            s.status = !enabled ? "Disabled: not read." : s.canRefresh ? "Last reading 11:38" : "Not read until you allow agy."
            if antigravity {
                s.consent = consent; s.program = "~/.local/bin/agy"
                s.groups = [.init(id: "group:gemini", title: "Gemini", shown: true), .init(id: "group:claude-gpt", title: "Claude and GPT", shown: true)]
            }
            v.source = s
            var a = ToolProfileSettingsValue.Alerts()
            a.pollMinutes = antigravity ? 15 : 5; a.pollChoices = antigravity ? [5, 10, 15] : [1, 5, 10]; a.notify = notify; a.resting = !s.canRefresh
            v.alerts = a
            var f = ToolProfileSettingsValue.Surfaces()
            if antigravity { f.compact = ""; f.compactChoices = [ChoiceOption(id: "", title: "Worst across visible groups")] }
            v.surfaces = f
            v.menuBar = true
            return v
        }
        @Published var icon = false
        var iconCard: MenuBarCard {
            MenuBarCard(owner: LiveOwner(self),
                        value: MenuBarCardValue(on: icon, look: MenuBarChoices(style: "bars", colours: "levels", whenFull: "countdown", label: false),
                                                styles: [LookOption(id: "bars", title: "Two bars"), LookOption(id: "ring", title: "Ring")],
                                                colours: [LookOption(id: "levels", title: "Levels"), LookOption(id: "system", title: "System")],
                                                whenFulls: [LookOption(id: "countdown", title: "Countdown"), LookOption(id: "red", title: "Crimson only")],
                                                countdownOnly: nil, info: "An icon for this profile in the menu bar."),
                        dark: { _ in true }, glyph: { _, _, _, _, _ in NSImage(size: NSSize(width: 20, height: 14)) },
                        setOn: { self.icon = $0 }, progress: { _, _ in .done }, choose: { _ in })
        }
    }
    struct ToolPage: View {
        @ObservedObject var tool: Tool
        let width: CGFloat
        var body: some View {
            var actions = ToolProfileSettingsActions()
            actions.setConsent = { tool.consent = $0 }
            actions.setEnabled = { tool.enabled = $0 }
            actions.setNotify = { tool.notify = $0 }
            return ToolProfileSettings(live: LiveValue([tool]) { tool.value }, actions: actions, width: width, menuBar: { tool.iconCard })
                .padding(8).frame(width: width + 16, alignment: .topLeading).background(ChassisBackground())
        }
    }
    let claudeCards = ["Claude Code", "Claude window", "Waiting on you", "Sessions", "Fable", "Capacity/Billing", "Stats"]
    check(Tool(.codex).value.cardTitles == ["Profile", "Codex", "Alerts", "Surfaces", "Menu bar"]
          && Tool(.antigravity).value.cardTitles == ["Profile", "Antigravity", "Alerts", "Compact display", "Menu bar"]
          && claudeCards.allSatisfy { card in !Tool(.codex).value.cardTitles.contains(card) && !Tool(.antigravity).value.cardTitles.contains(card) },
          "a tool's page has its own cards and none of Claude's")
    func on(_ host: NSView, _ name: String) -> (name: String, object: NSObject, frame: CGRect)? { elements(host).first { $0.name == name } }
    for face in [Face.std, .black, .silver] {
        for contrast in [false, true] {
            for width in [CGFloat(340), 460, 708, 1100] {
                for state in ["codex", "antigravity-off", "antigravity-on", "disabled"] {
                    let name = "tool page, \(state), \(face.rawValue)\(contrast ? ", high contrast" : ""), \(Int(width)) pt"
                    let tool = Tool(state == "codex" ? .codex : .antigravity)
                    tool.consent = state == "antigravity-on" || state == "disabled"
                    tool.enabled = state != "disabled"
                    var cut: [CutLabel] = []
                    let (w, host) = window(ToolPage(tool: tool, width: width).face(face, highContrast: contrast).collectingCutLabels(edges: true) { cut = $0 },
                                           CGSize(width: width + 16, height: width < 700 ? 1900 : 1200))
                    settle(host)
                    check(cut.isEmpty, "\(name): no label is cut (\(cut))")
                    check(elements(host).contains { $0.name == "Refresh now" } && elements(host).contains { $0.name == "Remove profile" }, "\(name): its keys are there")
                    if (width == 340 || width == 1100 || width == 708) && face != .black {
                        picture(host, face, "tool-\(state)-\(face.rawValue)\(contrast ? "-hc" : "")-\(Int(width))")
                    }
                    w.contentView = nil
                }
            }
        }
    }
    for width in [CGFloat(340), 460, 1100] {
        let tool = Tool(.antigravity)
        let (w, host) = window(ToolPage(tool: tool, width: width).face(.std), CGSize(width: width + 16, height: 1900))
        settle(host)
        let first = elements(host), height = host.fittingSize.height
        for (control, done) in [("Allow reading via agy", { tool.consent }), ("Enabled", { !tool.enabled }), ("Enabled", { tool.enabled }),
                                ("Alert", { !tool.notify }), ("Alert", { tool.notify })] {
            _ = on(host, control)?.object.perform(presses)
            settle(host); settle(host)          // (a switch takes no second press while it pulses)
            let now = elements(host)
            // (a switch is drawn a point deeper while off)
            func places(_ l: [(name: String, object: NSObject, frame: CGRect)]) -> [String: [CGRect]] { Dictionary(grouping: l, by: \.name).mapValues { $0.map(\.frame) } }
            let was = places(first), here = places(now)
            let moved = was.filter { name, frames in
                guard let same = here[name], same.count == frames.count else { return true }
                return zip(frames, same).contains { a, b in abs(a.minX - b.minX) > 0.5 || abs(a.maxY - b.maxY) > 0.5 || abs(a.width - b.width) > 0.5 }
            }
            check(done() && moved.isEmpty && abs(host.fittingSize.height - height) <= 0.5,
                  "tool page, \(Int(width)) pt: after \(control), no control moves (done \(done()), \(moved.prefix(4)), \(height) → \(host.fittingSize.height))")
        }
        w.contentView = nil
    }
    // the Menu bar card, the page's last: switched on it unfolds below its switch, and nothing above moves
    for width in [CGFloat(340), 460, 1100] {
        let tool = Tool(.antigravity)
        tool.consent = true
        var cut: [CutLabel] = []
        // (held at the top of its window: centred, it would all move by half of what unfolds)
        let (w, host) = window(ToolPage(tool: tool, width: width).face(.std).collectingCutLabels(edges: true) { cut = $0 }
                                   .frame(height: 2600, alignment: .top), CGSize(width: width + 16, height: 2600))
        settle(host)
        let first = elements(host)
        _ = on(host, "In the menu bar")?.object.perform(presses)
        settle(host); settle(host)
        let now = elements(host)
        func places(_ l: [(name: String, object: NSObject, frame: CGRect)]) -> [String: [CGRect]] { Dictionary(grouping: l, by: \.name).mapValues { $0.map(\.frame) } }
        let was = places(first), here = places(now)
        let moved = was.filter { name, frames in
            guard name != "In the menu bar", let same = here[name], same.count == frames.count else { return name != "In the menu bar" }
            return zip(frames, same).contains { a, b in abs(a.minX - b.minX) > 0.5 || abs(a.maxY - b.maxY) > 0.5 || abs(a.width - b.width) > 0.5 }
        }
        let switched = (was["In the menu bar"]?.first, here["In the menu bar"]?.first)
        check(tool.icon && moved.isEmpty && now.count > first.count && switched.0 != nil
              && abs((switched.0?.minX ?? 0) - (switched.1?.minX ?? 9)) <= 0.5 && abs((switched.0?.maxY ?? 0) - (switched.1?.maxY ?? 9)) <= 0.5,
              "tool page, \(Int(width)) pt: the menu bar switched on unfolds below, no control above moves (on \(tool.icon), \(moved.prefix(4)), \(switched))")
        check(cut.isEmpty, "tool page, \(Int(width)) pt, with its menu bar card open: no label is cut (\(cut))")
        picture(host, .std, "tool-menubar-card-\(Int(width))")
        w.contentView = nil
    }
    // the row at the top of a tool's menu in the menu bar, light and dark
    do {
        let now = Date()
        func line(_ name: String, _ id: String, _ p: Double, _ window: TimeInterval, _ resets: String, stale: Bool = false) -> ToolMenuRowValue.Line {
            .init(limit: Limit(id: id, title: name, name: name, p: p, resets: now.addingTimeInterval(window / 2), window: window, stale: stale), resets: resets)
        }
        var codex = ToolMenuRowValue()
        codex.title = "Codex"; codex.light = .systemTeal; codex.readAt = "Updated 14:02 · 12 min ago"; codex.credits = "4 left"
        codex.groups = [.init(id: "all", title: nil, lines: [line("5-hour", "5h", 38, 5 * 3600, "in 2h 5m"), line("Week", "wk", 71, 7 * 86400, "in 2d 2h")])]
        var agy = ToolMenuRowValue()
        agy.title = "Antigravity Workstation Laptop"; agy.light = .systemBlue; agy.full = "Week full · 5-hour too · in 6d 23h"
        agy.groups = [.init(id: "group:gemini", title: "Gemini", lines: [line("5-hour", "5h", 100, 5 * 3600, "back at 15:28"), line("Week", "wk", 100, 7 * 86400, "back Thu 09:40")]),
                      .init(id: "group:claude-gpt", title: "Claude and GPT", lines: [line("5-hour", "5h", 40, 5 * 3600, "in 4h 59m"), line("Week", "wk", 96, 7 * 86400, "in 6d 23h")])]
        var old = codex
        old.title = "Codex Work"; old.readAt = nil; old.oldAge = "2 h 10 min old"; old.problem = "Last refresh failed: Codex gave no reading (unreadable)"
        old.groups = [.init(id: "all", title: nil, lines: [line("30-day", "window_43200m", 12, 30 * 86400, "in 21d 4h", stale: true)])]
        var asks = ToolMenuRowValue()
        asks.title = "Antigravity"; asks.note = "Consent needed in Settings"
        var empty = ToolMenuRowValue()
        empty.title = "Codex"; empty.light = .systemTeal; empty.note = "No sessions yet"
        for (name, v) in [("codex", codex), ("antigravity-full", agy), ("old", old), ("consent", asks), ("empty", empty)] {
            for face in [Face.silver, .std] {
                var cut: [CutLabel] = []
                let back = face == .silver ? Color(white: 0.93) : Color(white: 0.17)
                let row = ToolMenuRow(value: v).background(back).environment(\.colorScheme, face == .silver ? .light : .dark).collectingCutLabels(edges: true) { cut = $0 }
                let (w, host) = window(row, CGSize(width: 330, height: 400))
                host.appearance = NSAppearance(named: face == .silver ? .aqua : .darkAqua)
                host.setFrameSize(host.fittingSize)
                settle(host)
                check(cut.isEmpty && abs(host.fittingSize.width - 330) <= 0.5, "tool menu row, \(name), \(face.rawValue): 330 pt wide, no label cut (\(cut), \(host.fittingSize))")
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("toolmenu-\(name)-\(face == .silver ? "light" : "dark").png"))
                }
                w.contentView = nil
            }
        }
    }

    final class Adding: ObservableObject {
        @Published var provider = NewProfileView.claude
        @Published var consent = false
        @Published var noFolder = false
        var locked = false
    }
    struct AddPage: View {
        @ObservedObject var adding: Adding
        var body: some View {
            let claude = {
                NewAccountView(owner: LiveOwner(Adding()), live: LiveValue {}, value: { _ in NewAccountValue() }, actions: { _ in NewAccountActions() },
                               folders: { _ in [] }, shareSources: { [] }, claudeMissing: { ClaudeMissingLine(live: LiveValue { nil }, install: {}, shown: {}, gone: {}) },
                               privacy: AddressPrivacy.shared)
            }
            let tool = { (provider: String) in
                var actions = NewToolProfileActions()
                actions.setConsent = { adding.consent = $0 }
                return NewToolProfileView(live: LiveValue([adding]) {
                    var v = NewToolProfileValue()
                    v.antigravity = provider == NewProfileView.antigravity
                    v.name = v.antigravity ? "Antigravity" : "Codex"; v.label = v.antigravity ? "AGY" : "CDX"
                    v.colours = TileSamples.colours; v.colour = "a"
                    v.folder = adding.noFolder ? nil : v.antigravity ? "~" : "~/.codex"
                    v.folderNote = v.antigravity ? nil : "No sessions here yet: limits appear once Codex has run with this folder."
                    v.program = "~/.local/bin/agy"; v.consent = adding.consent
                    v.hint = v.antigravity && !adding.consent ? "Added without running agy; you can allow it later." : "Its session logs are read once it is added."
                    v.ready = true
                    return v
                }, actions: actions)
            }
            return NewProfileView(live: LiveValue([adding]) { NewProfileValue(provider: adding.provider, locked: adding.locked) }, pick: { adding.provider = $0 },
                                  claudePage: claude, toolPage: tool)
                .background(ChassisBackground())
        }
    }
    for face in [Face.std, .black, .silver] {
        for contrast in [false, true] {
            for size in [CGSize(width: 360, height: 520), CGSize(width: 876, height: 700), CGSize(width: 1180, height: 760)] {
                for provider in [NewProfileView.codex, NewProfileView.antigravity] {
                    let name = "add \(provider), \(face.rawValue)\(contrast ? ", high contrast" : ""), \(Int(size.width))×\(Int(size.height))"
                    let adding = Adding(); adding.provider = provider
                    var cut: [CutLabel] = []
                    let (w, host) = window(AddPage(adding: adding).frame(width: size.width, height: size.height).face(face, highContrast: contrast)
                        .collectingCutLabels(edges: true) { cut = $0 }, size)
                    settle(host)
                    check(cut.isEmpty, "\(name): no label is cut (\(cut))")
                    check(elements(host).contains { $0.name == "Add profile" } && elements(host).contains { $0.name == "Cancel" }, "\(name): Add and Cancel are there")
                    if face != .black { picture(host, face, "add-\(provider)-\(face.rawValue)\(contrast ? "-hc" : "")-\(Int(size.width))") }
                    w.contentView = nil
                }
            }
        }
    }
    do {
        let adding = Adding()
        let (w, host) = window(AddPage(adding: adding).frame(width: 876, height: 700).face(.std), CGSize(width: 876, height: 700))
        settle(host)
        func key(_ title: String) -> (name: String, object: NSObject, frame: CGRect)? { elements(host).first { $0.name.caseInsensitiveCompare(title) == .orderedSame } }
        let keys = ["Claude", "Codex", "Antigravity"]
        let first = keys.compactMap { key($0)?.frame }
        check(first.count == 3, "the switch has Claude, Codex and Antigravity (\(first.count))")
        for title in ["Codex", "Antigravity", "Claude"] {
            _ = key(title)?.object.perform(presses)
            settle(host); settle(host)
            let now = keys.compactMap { key($0)?.frame }
            check(adding.provider == title.lowercased() && now.count == 3 && zip(first, now).allSatisfy { same($0, $1) },
                  "after \(title) the switch's keys stay where they are (\(adding.provider), \(now))")
        }
        w.contentView = nil
        adding.locked = true
        let (lockedWindow, locked) = window(AddPage(adding: adding).frame(width: 876, height: 700).face(.std), CGSize(width: 876, height: 700))
        settle(locked)
        _ = elements(locked).first { $0.name.caseInsensitiveCompare("Codex") == .orderedSame }?.object.perform(presses)
        settle(locked)
        check(adding.provider == NewProfileView.claude, "a Claude setup with a folder made holds the switch")
        lockedWindow.contentView = nil
    }
    // the folder button, before and after a folder is chosen
    for provider in [NewProfileView.codex, NewProfileView.antigravity] {
        for width in [CGFloat(360), 876] {
            let adding = Adding(); adding.provider = provider; adding.noFolder = true
            let (w, host) = window(AddPage(adding: adding).frame(width: width, height: 700).face(.std), CGSize(width: width, height: 700))
            settle(host)
            func button(_ title: String) -> CGRect? { elements(host).first { $0.name == title }?.frame }
            let was = button("Choose folder…")
            adding.noFolder = false
            settle(host); settle(host)
            let now = button("Change…")
            check(was != nil && same(was, now), "add \(provider), \(Int(width)) pt: the folder button keeps its frame once a folder is chosen (\(String(describing: was)) → \(String(describing: now)))")
            w.contentView = nil
        }
    }
    check(FaceTheme.of(.std).animation(.standard, reduceMotion: true) == nil, "the switch between pages is at once with Reduce motion")

    // ---- a Codex or Antigravity profile's card on the dashboard: every state at narrow widths, in every face and contrast, with its
    // own keys and none of Claude's, and each key doing its own thing
    let soon = Date()
    func pair(_ five: Double, _ week: Double) -> [Limit] {
        [Limit(id: "5h", title: "5-hour session", name: "5-hour", p: five, resets: soon.addingTimeInterval(2.2 * 3600), window: 5 * 3600),
         Limit(id: "wk", title: "Week", name: "Week", p: week, resets: soon.addingTimeInterval(90 * 3600), window: 7 * 86400)]
    }
    let unread = "This version of cl_audit can't read future-ai. The profile is kept as it is."
    func toolCard(_ state: String) -> ToolCardValue {
        let codex = state.hasPrefix("codex"), unknown = state == "unsupported"
        var v = ToolCardValue(id: "tool:" + state, kind: codex ? .codex : unknown ? .unsupported : .antigravity)
        v.name = codex ? "Codex" : unknown ? "Later" : "Antigravity"
        v.provider = codex ? "Codex" : unknown ? "future-ai" : "Antigravity"
        v.folder = codex ? "~/.codex" : "~"
        v.badge = IdentityBadgeSpec(name: v.name, tint: .hex(0x14b8a6), size: .large,
                                    providerPip: IdentityProviderPip(label: v.provider, tint: .hex(0x4285f4), glyph: "paperplane"))
        v.terminal = codex
        switch state {
        case "codex": v.measured = "Measured Thu 09:00"; v.groups = [.init(id: "all", title: nil, limits: pair(38, 86))]; v.credits = "12.5 left"
        case "codex-empty": v.note = "No Codex sessions found yet"
        case "antigravity":
            v.measured = "Measured 14:02"
            v.groups = [.init(id: "group:gemini", title: "Gemini", limits: pair(5, 100)), .init(id: "group:claude-gpt", title: "Claude and GPT", limits: pair(97, 40))]
        case "antigravity-asks": v.asksConsent = true
        default: v.note = unread
        }
        return v
    }
    let claudeKeys = ["Open window", "Show window", "Sign in", "Switch account", "Refresh now"]
    for face in [Face.std, .black, .silver] {
        for contrast in [false, true] {
            for width in [CGFloat(320), 340, 460] {
                for state in ["codex", "codex-empty", "antigravity", "antigravity-asks", "unsupported"] {
                    let name = "tool card, \(state), \(face.rawValue)\(contrast ? ", high contrast" : ""), \(Int(width)) pt"
                    var cut: [CutLabel] = []
                    let shown = toolCard(state)
                    let (w, host) = window(ToolProfileCard(live: LiveValue { shown }, actions: ToolCardActions())
                        .frame(width: width).padding(8).background(ChassisBackground())
                        .face(face, highContrast: contrast).collectingCutLabels(edges: true) { cut = $0 },
                                           CGSize(width: width + 16, height: 640))
                    settle(host)
                    check(cut.isEmpty, "\(name): no label is cut (\(cut))")
                    let keys = elements(host).map(\.name)
                    let asks = state == "antigravity-asks"
                    check(keys.contains("Settings") && keys.contains("Terminal") == state.hasPrefix("codex")
                          && keys.contains("Enable reading") == asks && keys.contains("Disable") == asks && claudeKeys.allSatisfy { !keys.contains($0) },
                          "\(name): its own keys and none of Claude's (\(keys))")
                    if width != 340 && (face != .black || !contrast) { picture(host, face, "toolcard-\(state)-\(face.rawValue)\(contrast ? "-hc" : "")-\(Int(width))") }
                    w.contentView = nil
                }
            }
        }
    }
    do {
        final class Card: ObservableObject { @Published var v: ToolCardValue; init(_ v: ToolCardValue) { self.v = v } }
        let card = Card(toolCard("antigravity-asks"))
        var pressed: [String] = []
        var actions = ToolCardActions()
        actions.enable = { pressed.append("enable"); card.v = toolCard("antigravity") }
        actions.disable = { pressed.append("disable") }
        actions.settings = { pressed.append("settings") }
        actions.terminal = { pressed.append("terminal") }
        let (w, host) = window(ToolProfileCard(live: LiveValue([card]) { card.v }, actions: actions).frame(width: 340).face(.std), CGSize(width: 340, height: 640))
        settle(host)
        func press(_ title: String) { _ = elements(host).first { $0.name == title }?.object.perform(presses); settle(host) }
        press("Disable"); press("Settings"); press("Enable reading")
        check(pressed == ["disable", "settings", "enable"] && !elements(host).contains { $0.name == "Enable reading" },
              "tool card: each key does its own, and the prompt gives way to the bars (\(pressed))")
        card.v = toolCard("codex"); settle(host); press("Terminal")
        check(pressed.last == "terminal", "tool card: Terminal on a Codex card (\(pressed))")
        w.contentView = nil
    }
}

/// Colours for the pictures of a tool's page.
enum TileSamples { static let colours = ["a", "b", "c", "d", "e"].map { ColourOption(id: $0, title: $0, colors: [.systemTeal]) } }

print(failures == 0 ? "audit_ui: all passed" : "audit_ui: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
