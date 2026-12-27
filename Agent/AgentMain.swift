// The program of the cl_audit agent (what the agent is: Sources/Agent.swift; what it does: Sources/AgentDelegate.swift). Built on its own from
// the sources the agent needs and no other (scripts/agent-program.sh), so nothing that moves, backs up or restores sessions, no settings
// page and no chart is in it. It has no command-line modes: those are cl_audit's own program's (Sources/main.swift), which the agent runs.

import AppKit

@main
enum AgentMain {
    static func main() {
        // no reply or request is kept in a URL cache (DirectTransport), and what earlier versions left there goes
        DirectTransport.disableSharedURLCache()
        DirectTransport.purgeLegacyURLCaches()
        // before anything shows an address: hidden unless "Show emails" says shown
        AddressSettings.start()
        let app = NSApplication.shared, agent = AgentDelegate()
        app.delegate = agent
        withExtendedLifetime(agent) { app.run() }           // (the application doesn't keep its delegate)
    }
}
