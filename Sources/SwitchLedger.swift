// SwitchLedger: the read-only switch receipts, stateless entry/hash helpers and the switches/ folder layout shared by
// SwitchEngine, SessionTransfer, SessionsBackup, SessionsRestore, SessionsExport, SessionsRepoint, SessionsSide,
// DefaultProfile, Flows, Reader, ClaudeWindow, Removal and Launcher. Pure leaf: no dependency on SwitchEngine, Store,
// Config, backup/restore runners or UI models.
//
// Adapted from claude-transplant, Copyright (c) 2026 Vitaliy Hayda, under the MIT License:
//   Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
//   documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
//   rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
//   permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright
//   notice and this permission notice shall be included in all copies or substantial portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
//   WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
//   COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
//   OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

import CryptoKit
import Foundation
import os
import ProfileCore

// (SeatID, an account and organisation by their ids only, is ProfileCore's: Core/Identity.swift)

/// The record of one switch, in cl_audit's folder (switches/<id>/receipt.json), saved before and after every step.
struct SwitchReceipt: StoredReceipt, Equatable {
    var id: String
    var profile: String
    var standby: String
    var dataDir: String
    var from: SeatID
    var to: SeatID
    var started: Date
    var finished: Date?                 // every step done
    var linked: Date?                   // the profile worked on the new account: from then on, the way back was a switch
    var undone: Date?
    var steps: [Step] = []
    var problems: [String] = []
    /// The moved sessions' groups and pins on the old account, noted before the move (SwitchSidebar.swift).
    var sidebar: SidebarPlan?
    /// The backup made right before anything moved (SessionsBackup.swift), by its id; the backup names this switch too.
    /// nil: none (the sessions weren't moved, or the receipt is from before backups).
    var backup: String?
    /// The folder that backup is in (General ▸ Backups at the time): a later change of that folder doesn't lose it.
    var backupPlace: String?
    /// The receipt of the switch this one switched back ("Undo this switch", 26.11.13 and earlier).
    var undoes: String?
    /// The entries a running Claude Code owned, left where they were ("local_<id>.json").
    var held: [String]?
    /// Undo ran but left these as they were (outside the switch's places, changed since, or couldn't be taken away): only
    /// partly undone, and still open for another Undo.
    var left: [String]?
    var partlyUndone: Date?
    /// How many scheduled tasks the tasks' step moved (written down with the step; nil for older receipts).
    var tasksMoved: Int?
    /// How many names shaped like an entry, but not one, were left in place (SessionTransfer.odd; nil: none, or older).
    var leftInPlace: Int?
    /// The switch closed the profile's Claude window for its move (nil: it was closed already, or an older receipt). It stays
    /// closed while the moved sessions aren't linked, and opens again once the switch is settled (SwitchEngine.settled).
    var closedWindow: Bool?
    /// A finish line (SwitchPlan.finishLine): the folder was on `to` before the move, so the folder being on it says nothing
    /// about the move; linkReached never links one that hasn't finished (a stop keeps Undo), the run's own end links it.
    var finishLine: Bool?

    /// What this switch still has moved now: its placed session entries still where it put them, unchanged, and its
    /// scheduled tasks while the new account's task file is still as it wrote it. (Undo takes them back; after a partial
    /// Undo, only what's left counts.)
    func stillMoved() -> (sessions: Int, tasks: Int) {
        let fm = FileManager.default
        let sessions = steps.filter { $0.kind == .entry && $0.done && fm.fileExists(atPath: $0.path) }.count
        // each task file still as this switch wrote it: the tasks are out of the old account (and, once the second is
        // written, in the new one); a stop between the two leaves them in neither, which Undo puts back too
        let asWritten = steps.contains { $0.kind == .tasks && $0.done && SafeRead.whole($0.path).map(SwitchLedger.sha) == $0.sha }
        return (sessions, asWritten ? (tasksMoved ?? 1) : 0)
    }

    /// Something was moved, and the switch was neither linked nor undone: Undo still applies.
    var unfinished: Bool { undone == nil && linked == nil && leftAsIs == nil && !steps.isEmpty }
    /// Linked within the last day (nil: not linked): how long a switch's finish line lasts (AccountSettings.switchTarget,
    /// the resolver's split). A link dated ahead of `now` (the clock was set back) counts only within five minutes of it,
    /// so it never keeps the finish line until the clock catches up.
    func linkedLately(now: Date) -> Bool? { linked.map { (-300 ... 24 * 3600).contains(now.timeIntervalSince($0)) } }
    /// "Leave it as it is": the person closed it as it stands (Undo no longer applies; nothing is moved).
    var leftAsIs: Date?
    var moved: Int { steps.filter { $0.kind == .entry && $0.done }.count }

    struct Step: Codable, Equatable {
        enum Kind: String, Codable { case entry, tasks, pointer }
        var kind: Kind
        var path: String                // entry: where it's placed; tasks: the task file; pointer: the transcript
        var sha: String?                // SHA-256 of what this step leaves there (pointer: of the bytes appended)
        var parked: String?             // entry: where its original goes; tasks: the backup of the file before
        var original: String?           // entry: where the original was
        var existed = true              // tasks: the file was there before
        var offset: UInt64? = nil       // pointer: where the appended bytes start (nil once unknown)
        var bytes: String? = nil        // pointer: the appended bytes, base64
        var dev: UInt64? = nil          // pointer: the transcript's identity
        var ino: UInt64? = nil
        var done = false                // written down before acting, marked done after
        var refused: Bool? = nil        // tasks: the write was refused (the file had changed) or put back: nothing to undo
    }
}

enum SwitchError: Error, Equatable, CustomStringConvertible {
    case notReady(String), busy(String), windowOpen, failed(String)
    /// The backup before the move couldn't be made (or the window opened while it was): nothing moved.
    case backup(String)
    var description: String {
        switch self {
        case .notReady(let s), .busy(let s), .failed(let s), .backup(let s): return s
        case .windowOpen: return "The profile's Claude window opened during the switch; stopped. Undo puts back what moved."
        }
    }
}

enum SwitchLedger {
    /// Where the old switches' receipts are, and the window marks and the lock.
    static var root: URL { AppPlaces.folder.appendingPathComponent("switches") }

    /// The window's folder of sessions for one account and organisation.
    static func scopeDir(_ dataDir: String, _ s: SeatID) -> String {
        ((dataDir as NSString).expandingTildeInPath as NSString).appendingPathComponent("claude-code-sessions/\(s.account)/\(s.organization)")
    }

    // MARK: a session entry in another account's folder

    /// The old account's error keys go; its Remote Control ids are cleared. An entry with neither is kept byte for byte.
    static let accountErrorKeys = ["error", "errorAt", "priorErrorMark"]

    static func placed(_ original: Data) throws -> Data {
        guard var j = try JSONSerialization.jsonObject(with: original) as? [String: Any] else { throw SwitchError.failed("not a session entry") }
        let errors = accountErrorKeys.filter { j[$0] != nil }
        let bridges = (j["bridgeSessionIds"] as? [Any]).map { !$0.isEmpty } ?? false
        guard !errors.isEmpty || bridges else { return original }
        for k in errors { j.removeValue(forKey: k) }
        if bridges { j["bridgeSessionIds"] = [String]() }
        return try JSONSerialization.data(withJSONObject: j, options: [.withoutEscapingSlashes])
    }

    /// A new file, never over an existing one: written to a private temp file beside it, then linked into place (CreateOnly).
    static func writeNew(_ path: String, _ data: Data) throws {
        let dir = (path as NSString).deletingLastPathComponent, leaf = (path as NSString).lastPathComponent
        let tmp = (dir as NSString).appendingPathComponent(".\(leaf).\(UUID().uuidString).tmp")
        switch CreateOnly.write(data, as: path, temp: tmp, sync: false) {
        case .created: return
        case .exists: throw SwitchError.failed("\(leaf) is already there")
        // (never the folder's path: it holds the account's and the organisation's ids, which nothing shown may name)
        case .notMade, .notWhole: throw SwitchError.failed("couldn't write in the account's sessions folder")
        case .failed: throw SwitchError.failed("couldn't place \(leaf)")
        }
    }

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    // MARK: receipts

    /// "20261105-153012-a3f9-main": when, a short random part (two runs in one second never share a folder), whose. Restore
    /// receipts are named the same way.
    static func receiptID(_ d: Date, _ profile: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        return "\(f.string(from: d))-\(UUID().uuidString.prefix(4).lowercased())-\(profile)"
    }

    /// The switches' receipts: switches/<id>/receipt.json (the folder also holds the window marks and the lock).
    static var store: ReceiptStore<SwitchReceipt> { ReceiptStore(root: root, layout: .folders(file: "receipt.json")) }

    /// A profile's switches, newest first.
    static func receipts(profile: String) -> [SwitchReceipt] {
        cachedList { $0.hasSuffix("-\(profile)") }.filter { $0.profile == profile }
    }

    /// Every profile's switches, newest first.
    static func receipts() -> [SwitchReceipt] {
        cachedList { !$0.hasPrefix(".") && !$0.hasSuffix(".json") }
    }

    /// A receipt file as last read: its inode, size and modification time (a save replaces the file whole, so any change
    /// shows here), and what it decoded to.
    private struct Cached { let ino: UInt64; let size: Int64; let mtime: timespec; let receipt: ReceiptStore<SwitchReceipt>.Ordered? }
    private static let cache = OSAllocatedUnfairLock(initialState: [String: Cached]())
    #if CL_AUDIT_TESTING
    /// A check's seam: the receipt ids the cache holds now. Only a test build (compiled with -D CL_AUDIT_TESTING) has it.
    static var cachedIDs: Set<String> { cache.withLock { Set($0.keys) } }
    #endif

    /// The store's receipts `include` takes, newest first, each decoded again only when its file changed: the agent's and
    /// the pages' ticks ask every few seconds, and most of the time nothing has. An id `include` takes that is no longer
    /// there leaves the cache, on a profile's read as on the whole list's.
    private static func cachedList(_ include: @escaping (String) -> Bool) -> [SwitchReceipt] {
        let s = store
        let ids = s.ids(include)
        return cache.withLock { cache in
            cache = cache.filter { ids.contains($0.key) || !include($0.key) }
            var out: [ReceiptStore<SwitchReceipt>.Ordered] = []
            for id in ids {
                var st = stat()
                guard Darwin.lstat(s.url(id).path, &st) == 0 else { cache[id] = nil; continue }
                if let c = cache[id], c.ino == st.st_ino, c.size == st.st_size,
                   c.mtime.tv_sec == st.st_mtimespec.tv_sec, c.mtime.tv_nsec == st.st_mtimespec.tv_nsec {
                    if let r = c.receipt { out.append(r) }
                    continue
                }
                let r = s.loadOrdered(id)
                cache[id] = Cached(ino: st.st_ino, size: st.st_size, mtime: st.st_mtimespec, receipt: r)
                if let r { out.append(r) }
            }
            // (the store's own order: two switches started in one second in the order they were made)
            return out.sorted(by: ReceiptStore<SwitchReceipt>.newestFirst).map(\.receipt)
        }
    }

    /// A profile's switches that moved something and were neither linked nor undone, newest first.
    static func unfinished(profile: String) -> [SwitchReceipt] { receipts(profile: profile).filter(\.unfinished) }

    /// The first process to open a settled switch's window again (the app or the agent, both told): true once per switch, by
    /// a file made create-only in the switch's own folder (taken away with it).
    static func claimReopen(_ id: String) -> Bool {
        guard !id.isEmpty, !id.contains("/"), id != "..", id != "." else { return false }
        let path = root.appendingPathComponent(id).appendingPathComponent("reopened").path
        let fd = Darwin.open(path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        Darwin.close(fd)
        return true
    }

    /// The unsettled switch that closed a matching window, if any: it moved sessions that aren't linked yet, so the Claude
    /// app must not run on them; the window stays closed until the switch is settled.
    static func keepsClosed(matchingDataDir matches: (String) -> Bool) -> SwitchReceipt? {
        receipts().first { $0.unfinished && $0.closedWindow == true && matches($0.dataDir) }
    }

    /// Marks an open switch receipt as linked and saves it, returning the saved receipt when it transitioned (nil otherwise).
    @discardableResult
    static func markLinked(_ id: String, now: Date = Date()) -> SwitchReceipt? {
        guard var r = store.load(id), r.linked == nil, r.undone == nil, r.leftAsIs == nil else { return nil }
        r.linked = now
        guard (try? store.save(r)) != nil else { return nil }
        return r
    }
}
