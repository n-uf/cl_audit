// The audit_ui suite: the screens module (Modules/audit_ui/) compiled against alone, without the app's sources. A screen that
// takes only values is checked and rendered here, which is the quick loop for screens as they move into the module; for now
// the module holds Feed, so this checks its rule (assigning an equal value publishes nothing).
//   Checks/run.sh audit_ui
import Combine
import Foundation
@testable import audit_ui

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "PASS " : "FAIL ") + what)
    if !ok { failures += 1 }
}

struct Sample: Equatable { var name: String; var percent: Int }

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

print(failures == 0 ? "audit_ui: all passed" : "audit_ui: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
