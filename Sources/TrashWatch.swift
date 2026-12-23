// TrashWatch: where cl_audit.app has its place, for the wait that comes before anything asks what to do with what belongs to it
// (Uninstall.swift, and in a Dock icon app IconHost/Goodbye.swift). The wait itself is cl_kit's (AppLifecycle: TrashWatch, TrashWatcher):
// 5 seconds of awake time, given up by itself the moment the app is back, so an update or Put Back never brings the question up.
//
// "In its place" is /Applications and ~/Applications, by the bundle identifier in the copy's own Info.plist. LaunchServices is never
// asked: it knows copies in the Trash, in Downloads and on other disks. (Compiled into the Dock icon host too: scripts/dock-programs.sh.)

import AppLifecycle
import Foundation

extension TrashWatch {
    static var places: [URL] { [ManagerOpen.appsFolder] + ManagerOpen.oldAppsFolders }

    /// The bundle identifier in an app's own Info.plist; nil: there is none to read.
    static func identifier(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")).map { $0["CFBundleIdentifier"] as? String ?? "" }
    }

    /// A cl_audit.app stands in one of `folders`: a copy with its bundle identifier under any name, or one of its name that can't be read
    /// yet (being copied there now).
    static func installed(in folders: [URL] = places, bundleID: String = ManagerOpen.appID) -> Bool {
        let fm = FileManager.default
        for folder in folders {
            let usual = folder.appendingPathComponent("cl_audit.app")
            if fm.fileExists(atPath: usual.path), identifier(of: usual).map({ $0 == bundleID }) ?? true { return true }
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            if names.contains(where: { $0.hasSuffix(".app") && identifier(of: folder.appendingPathComponent($0)) == bundleID }) { return true }
        }
        return false
    }
}
