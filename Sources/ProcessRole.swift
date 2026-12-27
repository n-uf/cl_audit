// ProcessRole: which of cl_audit's programs this process is. On its own, so that what only asks that (LimitHistory) doesn't reach the
// agent's code (Agent.swift).

import Foundation

enum ProcessRole {
    /// This process is the agent.
    static var isAgent: Bool { Bundle.main.bundleIdentifier == ManagerOpen.agentID }
}
