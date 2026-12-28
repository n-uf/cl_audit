// The removal sheets' side: what a sheet that takes profiles away watches while it is open (RemovalWatch, Uninstall's too), and Remove an
// account's own sheet. What a removal does is AccountRemoval's (Removal.swift).

import AppKit
import audit_ui
import Combine

/// What a removal sheet (this one, Uninstall's) watches while it is open: which Claude runs, the click-time look, the folders' sizes.
@preconcurrency @MainActor
final class RemovalWatch: ObservableObject {
    let monitor = RunsMonitor()
    let gate = ClickGate()                         // the click-time look; Cancel, Esc and closing call it off
    @Published private(set) var sizes: [String: Int64] = [:]
    /// What Uninstall is doing now.
    @Published var working: String?
    private var changes: [AnyCancellable] = []

    init() {
        changes = [monitor.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() },
                   gate.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }]
    }

    /// What RunsMonitor saw: nil when it couldn't check which Claude runs.
    var seen: [ClaudeRun]? { monitor.failed ? nil : monitor.runs }

    func open(_ accounts: [AccountEntry], folders list: [String]) {
        monitor.start(folders: accounts.map(\.configDir))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let s = Dictionary(list.map { ($0, AccountRemoval.size($0)) }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async { self?.sizes = s }
        }
    }

    func close() { gate.cancel(); monitor.stop() }

    /// " (632 MB)", or nothing until it is measured.
    func size(_ path: String) -> String { sizes[path].map { " (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))" } ?? "" }
}

/// Remove an account: audit_ui's sheet (RemovalSheets.swift) for a profile.
extension RemoveAccountSheet {
    init(entry: AccountEntry, model: SettingsModel) {
        func watch(_ o: LiveOwner) -> RemovalWatch { o.object as! RemovalWatch }
        self.init(owner: LiveOwner(RemovalWatch()), value: { Self.value(watch($0), entry, among: model.accounts, deleteFolders: $1) }, actions: { o in
            let w = watch(o)
            return RemoveAccountActions(
                opened: { w.open(model.accounts, folders: AccountRemoval.folders(entry)) }, closed: { w.close() },
                checkAgain: { w.monitor.refresh() },
                quitWindow: {
                    ClaudeWindow.quit(Account(entry))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { w.monitor.refresh() }
                },
                remove: { deleteFolders, stillDeleting, dismiss in
                    guard !w.gate.busy else { return }
                    guard deleteFolders else { dismiss(); model.removeAccount(entry, deleteFolders: false); return }
                    // the folders go only on a look made now: couldn't check, or Claude using them, keeps them (the box says
                    // why); a cancel or closing meanwhile drops the look, and nothing is deleted
                    w.gate.look(w.monitor) { fresh in
                        guard stillDeleting(), AccountRemoval.runsBlock(entry, runs: fresh) == nil else { return }
                        dismiss()
                        model.removeAccount(entry, deleteFolders: true)
                    }
                })
        })
    }

    private static func value(_ w: RemovalWatch, _ entry: AccountEntry, among accounts: [AccountEntry], deleteFolders: Bool) -> RemoveAccountValue {
        let folders = AccountRemoval.folders(entry), block = AccountRemoval.folderBlock(entry, among: accounts)
        let running = deleteFolders ? AccountRemoval.runsUsing(entry, w.monitor.runs) : []
        /// "~/.claude-work (632 MB)", or "its Claude window's data (455 MB)" for the window's data folder.
        func describe(_ path: String) -> String { (path == entry.configDir ? path : "its Claude window's data") + w.size(path) }
        let can = !deleteFolders || (block == nil && w.monitor.checked && AccountRemoval.runsBlock(entry, runs: w.seen) == nil)
        return RemoveAccountValue(
            name: entry.name,
            always: ["Its Dock icon “cl_audit \(entry.name)”, and its pin in the Dock",
                     "Its saved usage, the alert marks cl_audit keeps for it, preferences and caches",
                     "Its place on the dashboard"]
                + (entry.waiting != nil ? ["Waiting on you: cl_audit's helper in its Claude Code settings, and its list"] : []),
            keepDetail: "\(entry.configDir) and its sign-in stay; you can add it again later",
            deleteDetail: block ?? (folders.isEmpty ? "Nothing to delete" : "Signs out, then deletes " + folders.map(describe).joined(separator: " and ") + ", with its history"),
            canDelete: block == nil && !folders.isEmpty, unchecked: w.monitor.failed ? AccountRemoval.runsBlock(entry, runs: nil) ?? "" : nil,
            running: running.map(\.words), itsWindow: running.contains { $0.kind == .desktop }, ready: can && !w.gate.busy)
    }
}
