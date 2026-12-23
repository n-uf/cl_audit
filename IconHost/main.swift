// AuditIconHost: the program of a profile's Dock icon app. cl_audit makes the app around a copy of it (Installer.install), its Info.plist
// naming the profile (UsageAccountID).
//   --forget-login-item   (run by the agent, once per copy) remove the login item older versions registered for it, then exit

import AppKit

if CommandLine.arguments.dropFirst().first == "--forget-login-item" { IconHost.forgetLoginItem(); exit(0) }

guard let id = (Bundle.main.infoDictionary?["UsageAccountID"] as? String).flatMap(DockTile.plainID) else {
    fputs("AuditIconHost: this copy names no profile\n", stderr)
    exit(64)
}
let host = IconHost(id)
NSApplication.shared.delegate = host
NSApplication.shared.run()
