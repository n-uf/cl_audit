// The cl_audit widget: every profile's 5-hour and weekly limits on the desktop or in Notification Center.
//
// A separate, sandboxed program (an app extension inside cl_audit.app, built by build.sh, not part of Sources/). It only
// reads what cl_audit writes for it in usage-n-uf/public-summaries/ (Sources/PublicSummaries.swift): surfaces/ for the profiles'
// names and numbers, capacity.json for the Capacity widget (the second widget, below) and widget.json for the look of both,
// through one read-only sandbox exception for that folder. The profiles file, the records, the backups and the transcripts are
// closed to it. No Keychain, no network, no writing. What the first draws is
// WidgetViews.swift, which cl_audit's Settings use as the widget's preview too; what the second draws is the UI module's
// (Modules/audit_ui/CapacityWidgetViews.swift), linked in.

import SwiftUI
import WidgetKit
import audit_ui

struct UsageEntry: TimelineEntry {
    let date: Date
    let profiles: [WidgetProfile]
    let look: WidgetLook
    /// Every profile is disabled in cl_audit.
    var allDisabled = false
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { UsageEntry(date: Date(), profiles: AgentFiles.demo, look: WidgetLook()) }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        let real = AgentFiles.load()
        completion(UsageEntry(date: Date(), profiles: context.isPreview && real.isEmpty ? AgentFiles.demo : real, look: WidgetLook.load(), allDisabled: AgentFiles.allDisabled()))
    }

    /// The files as they are now; macOS asks again in about five minutes (more rarely when it saves power), and at once
    /// when cl_audit changes the look.
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let now = Date()
        completion(Timeline(entries: [UsageEntry(date: now, profiles: AgentFiles.load(), look: WidgetLook.load(), allDisabled: AgentFiles.allDisabled())],
                            policy: .after(now.addingTimeInterval(5 * 60))))
    }
}

struct UsageWidgetView: View {
    let entry: UsageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        WidgetContent(profiles: entry.profiles, look: entry.look,
                      size: family == .systemSmall ? .small : family == .systemLarge ? .large : .medium, now: entry.date, allDisabled: entry.allDisabled)
            .containerBackground(for: .widget) {
                if entry.look.plate == .system { Rectangle().fill(.background) } else { WidgetPlate(plate: entry.look.plate) }
            }
            .environment(\.colorScheme, entry.look.plate == .silver ? .light : entry.look.plate == .system ? colorSchemeOfSystem : .dark)
    }

    @Environment(\.colorScheme) private var colorSchemeOfSystem
}

struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "local.usage-n-uf.limits", provider: UsageProvider()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName("Claude usage")
            .description("Every cl_audit profile's 5-hour and weekly limits, and when a full one is back. Its look is in cl_audit ▸ Settings ▸ General ▸ Widget.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: Capacity
//
// The second widget: what is left across every account, what comes back at each reset and whether it covers what you use (the sketch:
// docs/design/capacity-widget-sketch.html, "The widget"). It reads one file for it, capacity.json, which the agent writes: frames of what is
// drawn, each true from a moment (CapacityWidgetFeed). Its timeline holds an entry for each of the next two hours' quarters and for each
// frame's moment, so how long ago a reading was, a reset that has passed and the moment's place on the timeline stay true while cl_audit
// isn't looking. The plate is the one setting both widgets share. A click opens cl_audit's Dashboard.

struct CapacityEntry: TimelineEntry {
    let date: Date
    let frame: CapacityWidgetFrame?
    let look: WidgetLook
}

struct CapacityProvider: TimelineProvider {
    func placeholder(in context: Context) -> CapacityEntry { CapacityEntry(date: Date(), frame: CapacityWidgetFeed.demo(), look: WidgetLook()) }

    func getSnapshot(in context: Context, completion: @escaping (CapacityEntry) -> Void) {
        let now = Date()
        let real = CapacityWidgetFeed.load().flatMap { $0.frame(at: now) }
        completion(CapacityEntry(date: now, frame: context.isPreview && real == nil ? CapacityWidgetFeed.demo(now: now) : real, look: WidgetLook.load()))
    }

    /// The entries from now; macOS asks again in about five minutes (more rarely when it saves power), and at once when cl_audit asks.
    func getTimeline(in context: Context, completion: @escaping (Timeline<CapacityEntry>) -> Void) {
        let now = Date(), look = WidgetLook.load()
        let entries = CapacityWidgetFeed.entries(CapacityWidgetFeed.load(), from: now).map { CapacityEntry(date: $0.date, frame: $0.frame, look: look) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(5 * 60))))
    }
}

struct CapacityEntryView: View {
    let entry: CapacityEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorSchemeOfSystem

    var body: some View {
        CapacityWidgetContent(frame: entry.frame, look: entry.look, size: family == .systemSmall ? .small : family == .systemLarge ? .large : .medium,
                              now: entry.date)
            .widgetURL(CapacityWidgetFeed.clickURL)
            .containerBackground(for: .widget) {
                if entry.look.plate == .system { Rectangle().fill(.background) } else { WidgetPlate(plate: entry.look.plate) }
            }
            .environment(\.colorScheme, entry.look.plate == .silver ? .light : entry.look.plate == .system ? colorSchemeOfSystem : .dark)
    }
}

struct CapacityWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CapacityWidgetFeed.kind, provider: CapacityProvider()) { CapacityEntryView(entry: $0) }
            .configurationDisplayName("Capacity")
            .description("What is left across all your Claude accounts, what comes back at each reset, and whether it covers what you use. Its look is in cl_audit ▸ Settings ▸ General ▸ Widget.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct UsageWidgets: WidgetBundle {
    var body: some Widget {
        UsageWidget()
        CapacityWidget()
    }
}
