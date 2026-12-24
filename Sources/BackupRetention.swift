// BackupRetention: which backups may go, what that would give back, and whose profile is gone. Over BackupCAS (Sources/BackupCAS.swift) and
// the first format's folders.
//
// What never goes by itself, whatever the policy says:
//   - a backup of a profile that isn't in the list (an orphan), and any backup while the list can't be read;
//   - a pinned one, and one the person made (manual, imported);
//   - one an unfinished switch or restore names (`held`), and one whose first-format original still waits in .retired;
//   - the last `keepLast` (at least 3) of a profile and those under `keepDays` days old;
//   - the two newest good ones of a profile: good is read from the disk and compared, not taken from a list.
// What is left may go. With `.ask` (the default) it is only counted, exactly, and the person decides; with `.auto` the oldest of it goes,
// and only while the backups take more than the budget.
//
// Sizes are the disk's: the blocks a file shares with no other (ATTR_CMNEXT_PRIVATESIZE), so a clone of a transcript that is still
// there counts nothing. For several clones that share blocks with each other alone that is less than deleting all of them gives back.

import Foundation
import SafeFS

enum BackupRetention {
    struct Policy: Codable, Equatable {
        enum Mode: String, Codable { case ask, auto }
        var mode = Mode.ask
        var budgetBytes: Int64 = 10 << 30
        var keepLast = 5
        var keepDays = 30

        static let goodOnes = 2
        /// Whatever a file says, never fewer than 3, and no day count below 0. No most: what the person asked to keep is kept.
        var last: Int { max(keepLast, 3) }
        var days: Int { max(keepDays, 0) }
    }

    /// The policy is kept with the backups, so the app and its agent read the same one. One that can't be read is the default: ask.
    static func policy(_ store: BackupCAS) -> Policy { policy(place: store.place) }

    /// …of a backups place, whether or not it has a store: nothing is made.
    static func policy(place: URL) -> Policy {
        (try? Folder(place.path + "/" + BackupCAS.folderName).read("policy.json", max: 4096)).flatMap { try? JSONDecoder().decode(Policy.self, from: $0) } ?? Policy()
    }

    static func setPolicy(_ p: Policy, _ store: BackupCAS) throws {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Folder(store.root.path).replace("policy.json", try e.encode(p))
    }

    // MARK: whose profile is gone

    struct Orphan: Equatable {
        var profile: String
        /// Backups in the new store, and folders of the first format.
        var snapshots = 0, legacy = 0
        var newest: Date?
        /// What its files are long, and the blocks only they have: what its going would give back at least.
        var logicalBytes: Int64 = 0, physicalBytes: Int64 = 0
        /// Its first-format folder is there, with whatever is in it.
        var hasFolder = false
    }

    /// The profiles with backups that aren't in the list, by name. nil: the list couldn't be read, so nobody can say. Nothing is changed.
    static func orphans(place: URL, profiles: Set<String>?) throws -> [Orphan]? {
        guard let known = profiles.map({ Set($0.map(BackupCAS.key)) }) else { return nil }
        var out: [String: Orphan] = [:]
        let store = try BackupCAS.existing(place)
        for p in BackupCAS.names(place.path) where !known.contains(BackupCAS.key(p)) && !(store != nil && p == BackupCAS.folderName) {
            var st = stat()
            let dir = place.path + "/" + p
            guard lstat(dir, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            let old = BackupCAS.names(dir).compactMap { LegacyBackup(profile: p, id: $0, place: place) }
            // (in a folder of the person's own choice lie other folders too: only one that holds backups counts)
            guard !old.isEmpty else { continue }
            let size = DiskSize.measure(old.map(\.folder)) ?? DiskSize()
            out[BackupCAS.key(p)] = Orphan(profile: p, legacy: old.count, newest: old.map(\.createdAt).max(), logicalBytes: size.logical, physicalBytes: size.exclusive, hasFolder: true)
        }
        if let store {
            let all = store.list(), sizes = try store.blobSizes()
            if let e = all.failure { throw e }
            var users: [String: Set<String>] = [:]
            for m in all.snapshots { for b in m.blobs { users[b, default: []].insert(BackupCAS.key(m.profile)) } }
            for m in all.snapshots where !known.contains(BackupCAS.key(m.profile)) {
                let k = BackupCAS.key(m.profile)
                var o = out[k] ?? Orphan(profile: m.profile)
                o.snapshots += 1; o.logicalBytes += m.logicalBytes
                o.newest = max(o.newest ?? m.createdAt, m.createdAt)
                out[k] = o
            }
            for u in all.unreadable where !known.contains(BackupCAS.key(u.profile)) {
                out[BackupCAS.key(u.profile), default: Orphan(profile: u.profile)].snapshots += 1
            }
            for (b, who) in users where who.count == 1 { out[who.first!]?.physicalBytes += sizes[b] ?? 0 }
        }
        return out.values.sorted { $0.profile < $1.profile }
    }

    /// Moves a gone profile's backups to the Trash, after the person said so. Those of the new store go as a store of their own, which
    /// opens again like any other; its manifests leave the list only once that is in the Trash. A pinned backup stops it, and so does one, in
    /// either format, that an unfinished switch or restore names (`held`): then all of them stay.
    static func trashOrphan(_ profile: String, place: URL, profiles: Set<String>?, held: Set<String> = [], confirmed: Bool,
                            trash: (URL) throws -> Void = BackupCAS.toTrash) throws {
        guard confirmed else { throw CASError.refused("only after the person said so") }
        guard let orphan = try orphans(place: place, profiles: profiles)?.first(where: { BackupCAS.key($0.profile) == BackupCAS.key(profile) }) else {
            throw CASError.refused("the profile is in the list, or the list can't be read")
        }
        let store = try BackupCAS.existing(place), kept = store?.list(profile: profile)
        // (a folder of them that can't be listed: which backups lie in it isn't known, so nor is whether one of them is held)
        if let e = kept?.failure { throw e }
        let ids = Set((kept?.snapshots.map(\.id) ?? []) + (kept?.unreadable.map(\.id) ?? [])
                      + (orphan.hasFolder ? try BackupCAS.entries(place.path + "/" + orphan.profile) : []))
        guard ids.isDisjoint(with: held) else { throw CASError.refused("a switch or a restore that stopped half way names one of these backups") }
        if let store, let kept, orphan.snapshots > 0 {
            guard !kept.snapshots.contains(where: \.pinned) else { throw CASError.refused("a pinned backup stays until it is unpinned") }
            // (an original in .retired is proved by the copy that would go: it could never go after it)
            guard !store.retired().contains(where: { BackupCAS.key($0.profile) == BackupCAS.key(profile) }) else {
                throw CASError.refused("the originals of these backups are still kept: they go to the Trash first")
            }
            let l = try store.lease()
            defer { l.end() }
            let aside = URL(fileURLWithPath: l.path + "/cl_audit backups of \(orphan.profile)")
            let copy = try store.bundle(profile, in: aside).list()
            guard copy.unreadable.isEmpty, Set(copy.snapshots.map(\.id)) == Set(kept.snapshots.map(\.id)) else { throw CASError.damaged("the backups put aside") }
            try trash(aside)
            for m in kept.snapshots { try store.delete(m.profile, m.id) }
            try store.gc()
        }
        if orphan.hasFolder {
            let dir = place.path + "/" + orphan.profile
            let ids = BackupCAS.names(dir).filter { LegacyBackup(profile: orphan.profile, id: $0, place: place) != nil }
            let others = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [""]).subtracting(ids).subtracting([".DS_Store"])
            // the folder whole when backups are all it holds, else each backup
            for p in others.isEmpty ? [dir] : ids.map({ dir + "/" + $0 }) { try trash(URL(fileURLWithPath: p)) }
        }
    }

    // MARK: what may go

    struct Candidate: Equatable { var profile: String; var id: String; var createdAt: Date; var logicalBytes: Int64 }

    /// How the list of what may go begins on the page, the one note that is true only as long as that list is.
    static let mayGo = "May go: "
    /// What of the page's note a new look leaves: all of it, but for the list of what may go once other backups may.
    static func carried(_ note: String?, was: [Candidate], now: [Candidate]) -> String? {
        note.flatMap { $0.hasPrefix(mayGo) && was != now ? nil : $0 }
    }

    struct Plan: Equatable {
        var mode = Policy.Mode.ask
        var budgetBytes: Int64 = 0
        /// What the backups take: the store, the first format's folders and those that wait in .retired.
        var physicalBytes: Int64 = 0
        /// Oldest first.
        var candidates: [Candidate] = []
        /// What deleting all the candidates gives back: the blobs nothing else names.
        var reclaimableBytes: Int64 = 0
        /// Backups whose manifest can't be read (a folder of them that can't be listed is one): with any, nothing can be cleared away and
        /// nothing is a candidate.
        var unreadable = 0
        var overBudget: Bool { physicalBytes > budgetBytes }
    }

    /// What may go, and what it would give back. Looks only. `profiles`: the ids in the list, nil when it couldn't be read. `held`: backups
    /// an unfinished switch or restore names.
    static func plan(_ store: BackupCAS, profiles: Set<String>?, held: Set<String> = [], policy: Policy, now: Date = Date()) throws -> Plan {
        try look(store, profiles: profiles, held: held, policy: policy, now: now).plan
    }

    private struct Look {
        var plan: Plan
        var sizes: [String: Int64] = [:]
        var blobs: [String: Set<String>] = [:]          // a candidate's (profile/id), those nothing but candidates names
        var users: [String: Int] = [:]                  // how many candidates name each of those

        /// The candidates to delete, oldest first, until the budget holds.
        func untilWithin() -> [Candidate] {
            var left = users, now = plan.physicalBytes, out: [Candidate] = []
            for c in plan.candidates {
                guard now > plan.budgetBytes else { break }
                for b in blobs[c.profile + "/" + c.id] ?? [] {
                    left[b]! -= 1
                    if left[b] == 0 { now -= sizes[b] ?? 0 }
                }
                out.append(c)
            }
            return out
        }
    }

    private static func look(_ store: BackupCAS, profiles: Set<String>?, held: Set<String>, policy: Policy, now: Date) throws -> Look {
        let all = store.list()
        var out = Look(plan: Plan(mode: policy.mode, budgetBytes: policy.budgetBytes, unreadable: all.unreadable.count + (all.failure == nil ? 0 : 1)))
        out.sizes = try store.blobSizes()
        let old = LegacyBackup.all(store.place).map(\.folder) + store.retired().map { store.retiredPath + "/" + $0.name }
        out.plan.physicalBytes = out.sizes.values.reduce(0, +) + (DiskSize.measure(old)?.exclusive ?? 0)
        guard let known = profiles.map({ Set($0.map(BackupCAS.key)) }), all.whole else { return out }
        let waiting = Set(store.retired().map { BackupCAS.key($0.profile) + "/" + $0.id })
        var gone = Set<String>()
        for (key, mine) in Dictionary(grouping: all.snapshots, by: { BackupCAS.key($0.profile) }) where known.contains(key) {
            let old = mine.enumerated().filter { i, m in         // (`mine` is newest first, as the list is)
                i >= policy.last && now.timeIntervalSince(m.createdAt) >= Double(policy.days) * 86400 && !m.pinned && m.kind != .manual
                    && !held.contains(m.id) && !waiting.contains(key + "/" + m.id)
            }.map(\.element)
            guard !old.isEmpty else { continue }
            var good = Set<String>()
            for m in mine where good.count < Policy.goodOnes {
                if (try? store.holding(m.profile, m.id, { now, _ in try store.verify(now) })) != nil { good.insert(m.id) }
            }
            // (fewer than two good ones: all of them stay, as the damaged ones may be all there is)
            guard good.count == Policy.goodOnes else { continue }
            for m in old where !good.contains(m.id) {
                out.plan.candidates.append(Candidate(profile: m.profile, id: m.id, createdAt: m.createdAt, logicalBytes: m.logicalBytes))
                gone.insert(m.profile + "/" + m.id)
            }
        }
        out.plan.candidates.sort { ($0.createdAt, $0.id, $0.profile) < ($1.createdAt, $1.id, $1.profile) }
        var staying = Set<String>()
        for m in all.snapshots where !gone.contains(m.profile + "/" + m.id) { staying.formUnion(m.blobs) }
        for m in all.snapshots where gone.contains(m.profile + "/" + m.id) {
            let own = m.blobs.subtracting(staying)
            out.blobs[m.profile + "/" + m.id] = own
            for b in own { out.users[b, default: 0] += 1 }
        }
        out.plan.reclaimableBytes = out.users.keys.reduce(0) { $0 + (out.sizes[$1] ?? 0) }
        return out
    }

    // MARK: doing it

    struct Report: Equatable {
        /// As it was before anything went.
        var plan: Plan
        var deleted: [Candidate] = []
        var freedBytes: Int64 = 0
        var compacted = 0
        /// Older backups that couldn't be made cold (damaged, or the disk is full): they stay as they are.
        var notCompacted: [String] = []
    }

    /// The person's answer to `.ask`: deletes those of `chosen` that may still go now, whatever they were when the question was put.
    static func apply(_ chosen: [Candidate], _ store: BackupCAS, profiles: Set<String>?, held: Set<String> = [], policy: Policy, confirmed: Bool, now: Date = Date()) throws -> Report {
        guard confirmed else { throw CASError.refused("only after the person said so") }
        let plan = try plan(store, profiles: profiles, held: held, policy: policy, now: now)
        return try delete(plan.candidates.filter(chosen.contains), store, Report(plan: plan))
    }

    /// One look over the backups: older ones made cold, what nothing names cleared away, then what may go counted, and with `.auto`
    /// deleted while the budget is exceeded. `stop`: asked between two backups made cold.
    static func sweep(_ store: BackupCAS, profiles: Set<String>?, held: Set<String> = [], policy: Policy, now: Date = Date(), stop: () -> Bool = { false }) throws -> Report {
        // (with a manifest that can't be read nothing is cleared away, so nothing is made cold either: both would only take more room)
        let whole = store.list().whole
        let cold = whole ? try store.compactOlder(active: profiles, stop: stop) : (compacted: 0, failed: [])
        if whole { try store.gc() }
        let l = try look(store, profiles: profiles, held: held, policy: policy, now: now)
        var r = Report(plan: l.plan, compacted: cold.compacted, notCompacted: cold.failed)
        if policy.mode == .auto { r = try delete(l.untilWithin(), store, r) }
        return r
    }

    private static func delete(_ which: [Candidate], _ store: BackupCAS, _ report: Report) throws -> Report {
        var r = report
        for c in which {
            // (pinned since: it stays)
            do { try store.delete(c.profile, c.id); r.deleted.append(c) } catch CASError.refused { } catch CASError.missing { }
        }
        if !r.deleted.isEmpty { r.freedBytes = try store.gc().bytes }
        return r
    }

    /// `sweep`, at most once a day: nil when the last one is less than a day ago. A date ahead of the clock counts as none. `policy`: the
    /// one to go by; nil: the one kept with the backups.
    static func daily(_ store: BackupCAS, profiles: Set<String>?, held: Set<String> = [], policy: Policy? = nil, now: Date = Date(), stop: () -> Bool = { false }) throws -> Report? {
        let folder = try Folder(store.root.path)
        if let said = try? folder.read("sweep.json", max: 4096), let last = (try? JSONDecoder().decode([String: Double].self, from: said))?["last"],
           (0..<86400).contains(now.timeIntervalSince1970 - last) { return nil }
        let r = try sweep(store, profiles: profiles, held: held, policy: policy ?? Self.policy(store), now: now, stop: stop)
        if stop() { return r }                              // (cut short: the next look goes on with it, today)
        try folder.replace("sweep.json", try JSONEncoder().encode(["last": now.timeIntervalSince1970]))
        return r
    }
}
