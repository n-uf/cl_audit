// Settings ▸ General ▸ Widget, the app's side: the widget's look (saved to usage-n-uf/public-summaries/widget.json, which the widget
// reads; macOS redraws the widgets on the desktop straight away) and the profiles its preview shows. The card is audit_ui's (WidgetCard.swift);
// the widget in it is the real one, Widget/WidgetViews.swift.

import audit_ui
import Combine
import Foundation
import WidgetKit
import os

final class WidgetPrefs: ObservableObject {
    static let shared = WidgetPrefs()
    @Published private(set) var look: WidgetLook

    private init() {
        PublicSummariesWriter.migrateLook()          // (a look saved by an earlier version, before the first one saved here would hide it)
        look = WidgetLook.load()
    }

    func set(_ l: WidgetLook) {
        look = l
        do { try l.save() } catch { Logger(subsystem: "local.usage-n-uf", category: "widget").error("widget look not saved: \(error.localizedDescription, privacy: .public)") }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// The profiles as the widget reads them, again whenever they change.
private final class WidgetProfiles: ObservableObject {
    @Published private(set) var list = AgentFiles.load()
    var allDisabled: Bool { list.isEmpty && AgentFiles.allDisabled() }
    private var observer: NSObjectProtocol?

    init() {
        observer = DistributedNotificationCenter.default().addObserver(forName: Store.changed, object: nil, queue: .main) { [weak self] _ in
            self?.list = AgentFiles.load()
        }
    }
    deinit { if let o = observer { DistributedNotificationCenter.default().removeObserver(o) } }
}

extension WidgetLook.Design {
    /// The widget's looks that draw time gone: Pace and Segments.
    var drawsTimeGone: Bool { self == .pace || self == .segments }
}

extension WidgetCard where Content == WidgetContent, Plate == WidgetPlate {
    init() {
        let prefs = WidgetPrefs.shared
        // (made once per card, not on every redraw of the dashboard)
        self.init(owner: LiveOwner(WidgetProfiles()), live: LiveValue([prefs]) {
            let l = prefs.look
            return WidgetLookValue(designs: WidgetLook.Design.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) }, design: l.design.rawValue,
                                   timeGone: l.design.drawsTimeGone ? l.timeGone.rawValue : nil,
                                   timeGones: WidgetLook.TimeGone.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
                                   plates: WidgetLook.Plate.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) }, plate: l.plate.rawValue,
                                   system: l.plate == .system, light: l.plate == .silver)
        }, pick: { picked in
            var l = prefs.look
            switch picked {
            case .design(let id): l.design = WidgetLook.Design(rawValue: id) ?? l.design
            // (the one place that records a choice: WidgetLook.pickTimeGone)
            case .timeGone(let id): if let t = WidgetLook.TimeGone(rawValue: id) { l.pickTimeGone(t) }
            case .plate(let id): l.plate = WidgetLook.Plate(rawValue: id) ?? l.plate
            }
            prefs.set(l)
        }, content: { o in
            let p = o.object as! WidgetProfiles
            return WidgetContent(profiles: p.list, look: prefs.look, size: .medium, allDisabled: p.allDisabled)
        },
        plate: { WidgetPlate(plate: prefs.look.plate) })
    }
}
