// HistoryPrefs: whether cl_audit reads Claude Code's session files at all (Settings ▸ General ▸ Privacy ▸ Usage history), as it is kept.
// The switch itself is DashboardPrefs.history; what reads the files (StatsScanner.swift) asks here and doesn't reach the dashboard.

import Foundation

enum HistoryPrefs {
    static let historyKey = "usageHistory"
    /// On by default. Off: no session file is opened.
    static var enabled: Bool { UserDefaults.standard.object(forKey: historyKey) as? Bool ?? true }
}
