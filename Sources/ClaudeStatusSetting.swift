// Settings ▸ General ▸ Privacy ▸ "Claude's status": whether cl_audit looks at Claude's own status page and says when Claude has
// a problem (ClaudeStatus.swift). On by default, one switch for every profile. Off: the agent doesn't fetch, nothing is
// written into the records, and no screen shows a mark or a line (the failed-read reason keeps its usage-service words).
//
// The setting lives in the `local.usage-n-uf` domain like "Show emails": the settings app is the domain's own process and
// reads its standard defaults; the agent reads the suite, each time it asks (nothing to reload).

import AppKit
import Foundation
import os

enum ClaudeStatusSetting {
    static let key = "showClaudeStatus"

    /// A click on the mark's line: Claude's own status page, in the person's browser.
    static func openPage() { NSWorkspace.shared.open(URL(string: "https://status.claude.com")!) }

    #if CL_AUDIT_CHECKS
    /// A check build keeps it in memory: no suite reads or writes the operator's own setting.
    private static let memory = OSAllocatedUnfairLock(initialState: true)
    static var on: Bool { memory.withLock { $0 } }
    static func set(_ on: Bool) { memory.withLock { $0 = on } }
    #else
    private static let defaults: UserDefaults = {
        Bundle.main.bundleIdentifier == ManagerOpen.appID ? .standard : (UserDefaults(suiteName: ManagerOpen.appID) ?? .standard)
    }()
    static var on: Bool { defaults.object(forKey: key) as? Bool ?? true }
    static func set(_ on: Bool) { defaults.set(on, forKey: key) }
    #endif
}
