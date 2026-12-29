// DashboardPrefs: the dashboard's settings as they are kept (app-wide, in the settings app's preferences). Read by the cards, the
// history, the import and the Limit card; Settings ▸ General, which edits them, is Dashboard.swift's, so that none of its readers
// depends on that page.

import audit_ui
import CLUITokens
import Combine
import Foundation

@preconcurrency @MainActor
final class DashboardPrefs: ObservableObject {
    static let shared = DashboardPrefs()
    private let d = UserDefaults.standard

    @Published var cardStyle: PanelDesign { didSet { d.set(cardStyle.rawValue, forKey: "dashboardCardStyle") } }
    /// How the cards draw time gone, for the looks that show it (Pace, Segments): Mark unless Bar was picked. Only the picker (and an
    /// import of a picked choice) writes `timeGoneKey`, so a Bar stored by an older version under the key before it ("dashboardTimeGone",
    /// which the older version wrote whatever was picked) counts as not chosen and reads as Mark.
    @Published var timeGone: TimeGone { didSet { d.set(timeGone.rawValue, forKey: Self.timeGoneKey) } }
    nonisolated static let timeGoneKey = "dashboardTimeGoneChoice"
    /// The choice stored in `defaults` (nothing stored: Mark).
    nonisolated static func storedTimeGone(_ defaults: UserDefaults) -> TimeGone { TimeGone(rawValue: defaults.string(forKey: timeGoneKey) ?? "") ?? .mark }
    /// Settings ▸ General ▸ Dashboard cards ▸ Profile icons: how a profile's badge looks on its card and in the launcher.
    @Published var profileBadgeStyle: IdentityBadgeStyle { didSet { d.set(profileBadgeStyle.rawValue, forKey: Self.profileBadgeStyleKey) } }
    nonisolated static let profileBadgeStyleKey = "dashboardProfileBadgeStyle"
    /// The style stored in `defaults` (nothing stored, or one this version doesn't know: Monogram).
    nonisolated static func storedProfileBadgeStyle(_ defaults: UserDefaults) -> IdentityBadgeStyle {
        IdentityBadgeStyle(rawValue: defaults.string(forKey: profileBadgeStyleKey) ?? "") ?? .standard
    }
    @Published var range: StatsRange { didSet { d.set(range.rawValue, forKey: "dashboardRange") } }
    @Published var showOverview: Bool { didSet { d.set(showOverview, forKey: "dashboardShowOverview") } }
    @Published var showHeatmap: Bool { didSet { d.set(showHeatmap, forKey: "dashboardShowHeatmap") } }
    @Published var showTokens: Bool { didSet { d.set(showTokens, forKey: "dashboardShowTokens") } }
    @Published var showShares: Bool { didSet { d.set(showShares, forKey: "dashboardShowShares") } }
    /// The Limit card (the week's jumps and what likely ran): off until a card's jump line asks for it, or its key is pressed.
    @Published var showLimit: Bool { didSet { d.set(showLimit, forKey: "dashboardShowLimit") } }
    /// Settings ▸ General ▸ Privacy ▸ Usage history: whether cl_audit reads Claude Code's session files at all (on by
    /// default). Off, what was read is let go (StatsScanner.forget).
    @Published var history: Bool {
        didSet { d.set(history, forKey: Self.historyKey); if !history { StatsScanner.forget() } }
    }
    nonisolated static let historyKey = HistoryPrefs.historyKey

    private init() {
        cardStyle = PanelDesign(rawValue: d.string(forKey: "dashboardCardStyle") ?? "") ?? .segments
        timeGone = Self.storedTimeGone(d)
        profileBadgeStyle = Self.storedProfileBadgeStyle(d)
        range = StatsRange(rawValue: d.string(forKey: "dashboardRange") ?? "") ?? .week
        showOverview = d.object(forKey: "dashboardShowOverview") as? Bool ?? true
        showHeatmap = d.object(forKey: "dashboardShowHeatmap") as? Bool ?? true
        showTokens = d.object(forKey: "dashboardShowTokens") as? Bool ?? true
        showShares = d.object(forKey: "dashboardShowShares") as? Bool ?? true
        showLimit = d.object(forKey: "dashboardShowLimit") as? Bool ?? false
        history = d.object(forKey: Self.historyKey) as? Bool ?? true
    }
}
