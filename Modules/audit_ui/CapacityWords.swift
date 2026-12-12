// audit_ui · the words of the capacity card, in one place so the checks can read them: a percent of the compared plan's week, a signed
// change, a moment ("Sat 09:00"), a day ("22 Dec"), how long ago, a month, an amount. Pure; the dates follow the Mac's calendar,
// language and region (OverviewFormat's formatters: made once, on the main thread, where the app builds the card's value).
import Foundation

public enum CapacityWords {
    /// A percent of the compared plan's week, to the whole percent; "<1%" for what is left but under one half of one, never "0%" for
    /// something that is there.
    public static func percent(_ v: Double) -> String {
        guard v.isFinite else { return "–" }
        let r = v.rounded()
        if r <= 0 { return v > 0 ? "<1%" : "0%" }
        return "\(Int(min(r, 99_999)))%"
    }

    /// "+95%", "−50%" (a true minus sign), "±0%" for nothing.
    public static func change(_ v: Double) -> String {
        guard v.isFinite else { return "–" }
        let r = Int(min(abs(v.rounded()), 99_999))
        if r == 0 { return v == 0 ? "±0%" : (v > 0 ? "+<1%" : "−<1%") }
        return (v > 0 ? "+" : "−") + "\(r)%"
    }

    /// What the Billing card says before the names of priced plans with no renewal day yet ("Not in the total, no renewal day yet: Work.").
    public static var noRenewalDayLead: String { BillingText.noRenewalDayLead }

    /// "$200", "$12.50": whole amounts have no cents (the Billing card's way).
    public static func money(_ v: Double) -> String { BillingText.money(v) }

    /// "Sat 09:00": the weekday and the time, in the Mac's own clock.
    public static func moment(_ d: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        OverviewFormat.formatter("EEEjmm", calendar: calendar, locale: locale).string(from: d)
    }

    /// "Sat": the weekday.
    public static func weekday(_ d: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        OverviewFormat.formatter("EEE", calendar: calendar, locale: locale).string(from: d)
    }

    /// "22 Dec" (the Mac's own order), with the year when it is another year and not near.
    public static func day(_ d: Date, now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        BillingText.day(d, now: now, calendar: calendar, locale: locale)
    }

    /// "December".
    public static func month(_ d: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        OverviewFormat.formatter("MMMM", calendar: calendar, locale: locale).string(from: d)
    }

    /// "Dec" (the launcher's block and the widget are short of room).
    public static func monthShort(_ d: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        OverviewFormat.formatter("MMM", calendar: calendar, locale: locale).string(from: d)
    }

    /// "Tue 15": the weekday and the day of the month.
    public static func weekdayDate(_ d: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        OverviewFormat.formatter("EEEd", calendar: calendar, locale: locale).string(from: d)
    }

    /// "Fri 18 Dec": the weekday, the day and the month (a plan's end, which is a day, not a time).
    public static func weekdayDay(_ d: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        OverviewFormat.formatter("EEEdMMM", calendar: calendar, locale: locale).string(from: d)
    }

    /// How long ago: "just now", "2 min ago", "3 h ago", "2 days ago". Never in the future.
    public static func ago(_ d: Date, now: Date) -> String {
        let m = Int(max(0, now.timeIntervalSince(d)) / 60)
        if m < 1 { return "just now" }
        if m < 60 { return "\(m) min ago" }
        if m < 48 * 60 { return "\(m / 60) h ago" }
        return "\(m / 1440) days ago"
    }

    /// "an Ultra week", "a Max week", "a Pro week".
    public static func week(of plan: String) -> String {
        let a = plan.first.map { "AEIOUaeiou".contains($0) } ?? false
        return (a ? "an " : "a ") + plan + " week"
    }
}
