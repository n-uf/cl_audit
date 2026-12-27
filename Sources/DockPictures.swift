// The Dock as Settings ▸ Dashboard ▸ Dock draws it: the card's side here, with the pictures of the pins. Apart from Dock.swift, which changes
// the Dock itself, so that whoever only pins (the agent) has none of the settings' pictures.

import AppKit
import audit_ui

extension DockManager {
    /// What the Dock shows for a pinned app: a cl_audit icon app's live tile (its account's numbers), otherwise
    /// the app's icon.
    static func tileImage(_ url: URL) -> NSImage {
        if let e = Store.load().first(where: { key(Installer.appURL($0)) == key(url) }) {
            return preview(e, status: Store.status(for: e), sample: false)       // the Dock never shows invented numbers
        }
        return icon(url)
    }

    /// Running apps the Dock shows after its divider: apps that aren't pinned, and extra windows of a pinned app
    /// (each Claude window is its own app), in launch order.
    static func running(besides tiles: [[String: Any]]) -> [(image: NSImage, name: String)] {
        var pinned = Dictionary(tiles.compactMap(path).map { ($0, 1) }, uniquingKeysWith: +)
        pinned[key(finderURL)] = 1
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleURL != nil }
            .sorted { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }
            .compactMap { app in
                let k = key(app.bundleURL!)
                if let n = pinned[k], n > 0 { pinned[k] = n - 1; return nil }
                let image = Store.load().contains { key(Installer.appURL($0)) == k } ? tileImage(app.bundleURL!) : (app.icon ?? icon(app.bundleURL!))
                return (image, app.localizedName ?? app.bundleURL!.deletingPathExtension().lastPathComponent)
            }
    }
}

/// Settings ▸ Dashboard ▸ Dock: audit_ui's card (DockCard.swift) on the app's choices and the Dock as it is.
extension DockCard {
    init() {
        let prefs = DockPrefs.shared
        func tidy() { DockManager.tidy(accounts: Store.load()) }
        self.init(live: LiveValue([prefs]) { Self.value(prefs) }, actions: DockActions(
            manage: { on in prefs.manage = on; if on { tidy() } },
            progress: { on, since in
                guard on else { return .done }
                if DockManager.status(accounts: Store.load(), prefs: DockPrefs.shared).tidy { return .done }
                return Date().timeIntervalSince(since) < 45 ? .working : .failed("The Dock didn't match in 45 s")
            },
            arrange: { tidy() },
            pickClaudePin: { id in if let v = DockPrefs.ClaudePins(rawValue: id) { prefs.claude = v; tidy() } },
            pickIcons: { id in if let v = DockPrefs.Icons(rawValue: id) { prefs.icons = v; tidy() } },
            restore: { DockManager.restore() }))
    }

    private static func value(_ prefs: DockPrefs) -> DockValue {
        let accounts = Store.load()
        let st = DockManager.status(accounts: accounts, prefs: prefs)
        // (the pictures of the Dock only while the card shows them)
        let list = prefs.manage ? DockManager.pins() : nil, now = list ?? []
        let after = list != nil && !st.tidy ? DockManager.plan(now, accounts: accounts, prefs: prefs) : []
        let none = DockValue.Strip(pinned: [], running: [])
        return DockValue(
            manage: prefs.manage, tidy: st.tidy, differs: st.text,
            now: list == nil ? none : strip(now, marks: st.tidy ? DockManager.managedMarks(now, accounts: accounts) : DockManager.removedMarks(now, after)),
            after: list == nil || st.tidy ? nil : strip(after, marks: DockManager.changedMarks(now, after)),
            claudePins: [
                .init(id: DockPrefs.ClaudePins.one.rawValue, title: "One Claude pin, just before the profile icons", note: "It opens the standard Claude window"),
                .init(id: DockPrefs.ClaudePins.none.rawValue, title: "No Claude pin", note: "Open each Claude window from its cl_audit icon"),
                .init(id: DockPrefs.ClaudePins.leave.rawValue, title: "Don't touch Claude pins", note: "Leave them as you placed them")],
            claudePin: prefs.claude.rawValue,
            icons: [
                .init(id: DockPrefs.Icons.together.rawValue, title: "Side by side, in profile order", note: "The cl_audit app last"),
                .init(id: DockPrefs.Icons.leave.rawValue, title: "Don't move them", note: "Leave them as you placed them")],
            icon: prefs.icons.rawValue,
            saved: prefs.backupDate.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) })
    }

    /// The Dock with these pins, as it shows them, with their real icons.
    private static func strip(_ tiles: [[String: Any]], marks: Set<Int>) -> DockValue.Strip {
        let finder = DockValue.Tile(image: DockManager.icon(DockManager.finderURL), name: "Finder")
        return DockValue.Strip(pinned: [finder] + tiles.indices.map { i in
            let url = DockManager.fileURL(tiles[i])
            return .init(image: url.map { DockManager.tileImage($0) } ?? NSImage(), name: url?.deletingPathExtension().lastPathComponent ?? "", marked: marks.contains(i))
        }, running: DockManager.running(besides: tiles).map { .init(image: $0.image, name: $0.name + " (running)") })
    }
}
