// LimitFocus: "show this jump in the usage history". The card's jump line asks (`open`); the history's Limit card (StatsSection)
// shows that profile's week at that jump, and LimitStepsModel reads what it needs. No view here.

import audit_ui
import Foundation

final class LimitFocus: ObservableObject {
    static let shared = LimitFocus()
    /// Where the dashboard scrolls to: the Limit card's id.
    static let anchor = "limit-history"

    struct Request: Equatable {
        let profile: String
        let from: Date          // the jump's start (its run's first reading)
        let id = UUID()         // asking again for the same jump scrolls again
    }

    @Published var request: Request?

    /// Asks for the usage history at a profile's jump, and turns the Limit card on.
    func open(profile: String, from: Date) {
        DashboardPrefs.shared.showLimit = true
        request = Request(profile: profile, from: from)
    }
}

/// The week's jumps of one profile, newest first, each with its likely drivers (LimitHistory.drivers over the session files):
/// read off the main thread, only while the Limit card is shown.
final class LimitStepsModel: ObservableObject {
    @Published private(set) var rows: [LimitStepRow] = []
    @Published private(set) var loading = false
    @Published private(set) var profile = ""
    @Published var selected: String?
    private var profileID: String?
    private var generation = 0

    /// Jumps of at least this many points, at most this many rows.
    static let minRise = 5.0
    static let cap = 12

    /// Reads again for the profile the request names (else the one it showed, else the first of `entries`); a request also
    /// selects the jump it names (the run that began then).
    func reload(entries: [AccountEntry], request: LimitFocus.Request?) {
        if let r = request, entries.contains(where: { $0.id == r.profile }) { profileID = r.profile }
        guard let entry = entries.first(where: { $0.id == profileID }) ?? entries.first else { rows = []; profile = ""; return }
        profileID = entry.id
        profile = entry.name
        generation += 1
        let gen = generation, want = request.map { String(Int($0.from.timeIntervalSince1970)) }
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let now = Date()
            let list = LimitHistory.load(entry.id, now: now)
            let runs = Array(LimitHistory.bursts(list, limit: .week, minRise: Self.minRise).suffix(Self.cap).reversed())
            let replies = runs.last.map { LimitHistory.repliesSource(entry, $0.from) } ?? []
            let rows = runs.compactMap { run in
                LimitJumpWords.row(LimitHistory.drivers(limit: .week, from: run.from, to: run.to, snapshots: list, replies: replies, account: entry.id),
                                   run: run, now: now)
            }
            DispatchQueue.main.async {
                guard gen == self.generation else { return }
                self.rows = rows
                self.loading = false
                if let want, rows.contains(where: { $0.id == want }) { self.selected = want }
                else if self.selected == nil || !rows.contains(where: { $0.id == self.selected }) { self.selected = rows.first?.id }
            }
        }
    }
}
