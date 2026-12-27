// LegacyCleanup: what older versions left behind, cleared once by the agent, and which cl_audit.app this process belongs to.

import Foundation

/// Before the agent, each Dock icon app read its own usage and was its own login item. The agent clears these once
/// (the apps kept for profiles with Usage in the Dock off go in Rules.swift: they aren't kept any more).
enum LegacyCleanup {
    static func run(_ accounts: [AccountEntry], defaults: UserDefaults) {
        forgetLoginItems(defaults: defaults)
        forgetBackOffers(defaults: defaults)
    }

    /// "The other account is back" (26.11.13 and earlier) is gone with the standby accounts' numbers: its offers
    /// (switches/back/<profile>~<id>.json, cl_audit's own files) and the agent's "was full" marks (sbfull.<key>) go once.
    static func forgetBackOffers(defaults: UserDefaults, root: URL = SwitchLedger.root) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("back"))
        for k in defaults.dictionaryRepresentation().keys where k.hasPrefix("sbfull.") { defaults.removeObject(forKey: k) }
    }

    /// The cl_audit.app this process belongs to (the agent's parent, or cl_audit itself).
    static var thisApp: URL? { Bundle.main.bundleIdentifier == ManagerOpen.agentID ? agentParentApp() : Bundle.main.bundleURL }

    /// The login item each Dock icon copy registered for itself. macOS lets only an app remove its own, so each copy's
    /// program does it (--forget-login-item); only copies of this build know how, so older ones wait for cl_audit to
    /// update them. So does one that isn't as cl_audit made it, or has no fingerprint (an earlier version's): none of these is run, and
    /// each sync makes them again. Once per copy.
    static func forgetLoginItems(defaults: UserDefaults) {
        guard let app = agentParentApp() else { return }
        let stamp = Installer.iconStamp(app)
        for (url, id) in Installer.installed() {
            let key = "loginItemForgotten.\(id)"
            guard Installer.info(url)?["UsageBuild"] as? String == stamp, defaults.string(forKey: key) == nil,
                  Installer.isAsMade(url, id: id) else { continue }
            let ok = Installer.run(url.appendingPathComponent("Contents/MacOS/\(Installer.iconProgram)").path, ["--forget-login-item"]) == 0
            if ok { defaults.set(stamp, forKey: key) }
            agentLog.log("agent: \(id, privacy: .public): old login item \(ok ? "removed" : "not removed", privacy: .public)")
        }
    }

    /// The cl_audit.app the agent runs from (…/cl_audit.app/Contents/Library/LoginItems/cl_audit Agent.app).
    static func agentParentApp() -> URL? {
        let u = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return u.pathExtension == "app" ? u : nil
    }
}
