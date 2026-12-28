// StatsFacts: the stats card's numbers for the app: when they are worked out, and for which profiles. What the numbers are, and
// how they are worked out from the days of the session files, is StatsFactsCompute.swift's; the files are read by
// StatsFactsScanner. No view here (new UI goes in Modules/audit_ui); the card gets `StatsFacts` values.
//
// Owner: the usage history's view (StatsSection) holds the StatsFactsModel and asks for the facts only while the Overview is
// shown; the always-running agent never does.

import Combine
import Foundation

/// The card's facts for the app: reads the session files through StatsFactsScanner (a file is read again only from where it
/// stopped, and only when it changed), works the facts out there, and publishes them on the main thread. Owned by the usage
/// history's view; `reload` is its to call, while the Overview is shown.
@preconcurrency @MainActor
final class StatsFactsModel: ObservableObject {
    @Published private(set) var facts = StatsFacts.empty
    /// The first scan has finished: until then the numbers are empty because nothing was read yet.
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    /// The names of the profiles the facts are for, and how many profiles there are (as of the last read): what the card says
    /// whose numbers they are.
    @Published private(set) var shown: [String] = []
    @Published private(set) var existing = 0
    private var generation = 0
    private var scanning = false
    private var again = false
    private var hiddenNow: Set<String> = []

    /// Reads again (call it when the card is shown and each minute while it can be seen). `hidden`: profiles to leave out.
    func reload(hidden: Set<String> = []) {
        hiddenNow = hidden
        generation += 1
        guard StatsScanner.enabled else { again = false; loading = false; loaded = false; facts = .empty; return }   // Usage history off
        loading = true
        if scanning { again = true; return }
        scanning = true
        let all = Store.load()
        let active = ActiveProfiles.enabled(all), entries = active.filter { !hidden.contains($0.id) }
        // (a disabled profile exists: what was read of its sessions is kept for when it is on again)
        let existingIDs = Set(all.map(\.id))
        let gen = generation
        DispatchQueue.global(qos: .utility).async {
            let cal = Calendar.current
            let roots = entries.map { (id: $0.id, projects: URL(fileURLWithPath: Account($0).configDir).appendingPathComponent("projects")) }
            let days = StatsFactsScanner.days(for: roots, calendar: cal, existing: existingIDs)
            let retention = entries.compactMap { CodeCleanup.read(codeDir: Account($0).configDir).days }.min()
            let result = StatsFactsCompute.facts(days: days, accounts: entries.map(\.id), now: Date(), calendar: cal, retentionDays: retention)
            DispatchQueue.main.async {
                self.scanning = false
                if self.again { self.again = false; self.reload(hidden: self.hiddenNow); return }   // asked again meanwhile
                guard gen == self.generation else { return }
                self.facts = result
                self.shown = entries.map(\.name)
                self.existing = active.count
                self.loading = false
                self.loaded = true
            }
        }
    }
}
