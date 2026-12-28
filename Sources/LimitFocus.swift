// LimitFocus: "show this jump in the usage history". The card's jump line asks (`open`); the history's Limit card (StatsSection)
// shows that profile's week at that jump, and LimitStepsModel reads what it needs. No view here.

import audit_ui
import Foundation

@preconcurrency @MainActor
final class LimitFocus: ObservableObject {
    static let shared = LimitFocus()
    /// Where the dashboard scrolls to: the Limit card's id.
    static let anchor = "limit-history"

    struct Request: Equatable {
        let profile: String
        let from: Date          // the jump's start (its run's first reading)
        let id = UUID()         // asking again for the same jump is a new request
    }

    /// The jump asked for and not shown yet: the Limit card takes it once (`consume`), so it never comes back by itself.
    @Published private(set) var request: Request?

    /// Asks for the usage history at a profile's jump, and turns the Limit card on. Nothing with Usage history off: there is
    /// no history to open (the card's line shows the drivers beside itself then).
    func open(profile: String, from: Date) {
        guard DashboardPrefs.shared.history else { return }
        DashboardPrefs.shared.showLimit = true
        request = Request(profile: profile, from: from)
    }

    /// The card has shown the request: it is done.
    func consume(_ id: UUID) { if request?.id == id { request = nil } }
}

/// The week's jumps of one profile, newest first, each with its likely drivers (LimitHistory.drivers over the session files):
/// read off the main thread, only while the Limit card is shown. Only the profile's current window of the week is shown (the
/// readings of its newest reset window and account, as the card's own line and the paces see them).
@preconcurrency @MainActor
final class LimitStepsModel: ObservableObject {
    @Published private(set) var rows: [LimitStepRow] = []
    /// Reading, or no profile to read for yet (the accounts aren't loaded): the card says "Reading…".
    @Published private(set) var loading = true
    @Published private(set) var profile = ""
    @Published private(set) var profileID: String?
    @Published private(set) var choices: [LimitProfileChoice] = []
    @Published var selected: String?
    /// A request was shown: the history scrolls to the card (set once the card has its rows).
    @Published private(set) var reveal: UUID?
    private var generation = 0
    private var inflight: String?

    /// Jumps of at least this many points, at most this many rows.
    nonisolated static let minRise = 5.0
    nonisolated static let cap = 12

    /// Reads again for the profile the request names (else the one it showed, else the first of `entries`); a request also
    /// selects the jump nearest the one it names, scrolls to the card and is consumed. A read of the same profile and request
    /// already under way is not started twice. `accountsLoaded`: the history knows its profiles (until then there is "Reading…").
    func reload(entries: [AccountEntry], accountsLoaded: Bool, request: LimitFocus.Request?) {
        choices = entries.map { LimitProfileChoice(id: $0.id, name: $0.name) }
        guard !entries.isEmpty else {
            generation += 1; inflight = nil
            rows = []; profile = ""; profileID = nil; selected = nil
            loading = !accountsLoaded
            return
        }
        // (a request for a profile that isn't shown can't be shown: it is let go)
        if let r = request, !entries.contains(where: { $0.id == r.profile }) { LimitFocus.shared.consume(r.id) }
        let want = request.flatMap { r in entries.contains { $0.id == r.profile } ? r : nil }
        if let want { profileID = want.profile }
        let entry = entries.first { $0.id == profileID } ?? entries[0]
        read(entry, want: want)
    }

    /// The card's profile key.
    func choose(_ id: String, entries: [AccountEntry], accountsLoaded: Bool) {
        profileID = id
        reload(entries: entries, accountsLoaded: accountsLoaded, request: nil)
    }

    private func read(_ entry: AccountEntry, want: LimitFocus.Request?) {
        let key = "\(entry.id)|\(want?.id.uuidString ?? "")"
        guard key != inflight else { return }
        inflight = key
        profileID = entry.id; profile = entry.name
        generation += 1
        let gen = generation
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let now = Date()
            let list = LimitHistory.load(entry.id, now: now)
            let runs = Array(LimitHistory.bursts(LimitHistory.sameWindow(list, .week), limit: .week, minRise: Self.minRise).suffix(Self.cap).reversed())
            let replies = runs.last.map { LimitHistory.repliesSource(entry, $0.from) } ?? []
            let pairs = runs.compactMap { run -> (row: LimitStepRow, from: Date)? in
                LimitJumpWords.row(LimitHistory.drivers(limit: .week, from: run.from, to: run.to, snapshots: list, replies: replies, account: entry.id),
                                   run: run, now: now).map { ($0, run.from) }
            }
            let rows = pairs.map(\.row), ids = pairs.map { ($0.row.id, $0.from) }
            DispatchQueue.main.async {
                guard gen == self.generation else { return }
                self.inflight = nil
                self.rows = rows
                self.loading = false
                if let want {
                    // the jump nearest the one the line named (its run's start, as the card's line saw it)
                    self.selected = ids.min { abs($0.1.timeIntervalSince(want.from)) < abs($1.1.timeIntervalSince(want.from)) }?.0
                    self.reveal = want.id
                    LimitFocus.shared.consume(want.id)
                } else if self.selected == nil || !rows.contains(where: { $0.id == self.selected }) {
                    self.selected = rows.first?.id
                }
            }
        }
    }
}
