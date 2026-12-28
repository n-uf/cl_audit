// SwitchLedger: the read-only switch receipts and the switches/ folder layout shared by SwitchEngine, SessionTransfer,
// SessionsBackup, SessionsRestore, SessionsExport, SessionsRepoint, SessionsSide, DefaultProfile, Flows, Reader,
// ClaudeWindow, Removal and Launcher. It stands on SwitchReceipt.swift (a receipt) and SwitchFiles.swift (the stateless
// entry and hash helpers) alone: no dependency on SwitchEngine, Store, Config, backup/restore runners or UI models.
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

import Foundation
import os
import ProfileCore

enum SwitchLedger {
    /// Where the old switches' receipts are, and the window marks and the lock.
    static var root: URL { AppPlaces.folder.appendingPathComponent("switches") }

    // (a session entry's bytes and places are SwitchFiles', under the names the callers know)
    static func scopeDir(_ dataDir: String, _ s: SeatID) -> String { SwitchFiles.scopeDir(dataDir, s) }
    static var accountErrorKeys: [String] { SwitchFiles.accountErrorKeys }
    static func placed(_ original: Data) throws -> Data { try SwitchFiles.placed(original) }
    static func writeNew(_ path: String, _ data: Data) throws { try SwitchFiles.writeNew(path, data) }
    static func sha(_ d: Data) -> String { SwitchFiles.sha(d) }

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
    private struct Cached: Sendable { let ino: UInt64; let size: Int64; let mtime: timespec; let receipt: ReceiptStore<SwitchReceipt>.Ordered? }
    private static let cache = OSAllocatedUnfairLock(initialState: [String: Cached]())
    #if CL_AUDIT_TESTING
    /// A check's seam: the receipt ids the cache holds now. Only a test build (compiled with -D CL_AUDIT_TESTING) has it.
    static var cachedIDs: Set<String> { cache.withLock { Set($0.keys) } }
    #endif

    /// The store's receipts `include` takes, newest first, each decoded again only when its file changed: the agent's and
    /// the pages' ticks ask every few seconds, and most of the time nothing has. An id `include` takes that is no longer
    /// there leaves the cache, on a profile's read as on the whole list's. The files are looked at with no lock held: of two askers at
    /// once each reads for itself, and what the slower one keeps is told by the file again at the next ask.
    private static func cachedList(_ include: @escaping @Sendable (String) -> Bool) -> [SwitchReceipt] {
        let s = store, known = cache.withLock { $0 }
        var there: [String: Cached] = [:]
        for id in s.ids(include) {
            var st = stat()
            guard Darwin.lstat(s.url(id).path, &st) == 0 else { continue }
            if let c = known[id], c.ino == st.st_ino, c.size == st.st_size,
               c.mtime.tv_sec == st.st_mtimespec.tv_sec, c.mtime.tv_nsec == st.st_mtimespec.tv_nsec {
                there[id] = c
            } else {
                there[id] = Cached(ino: st.st_ino, size: st.st_size, mtime: st.st_mtimespec, receipt: s.loadOrdered(id))
            }
        }
        let kept = there
        let old = cache.withLock { cache -> [String: Cached] in
            let was = cache
            cache = was.filter { !include($0.key) }.merging(kept) { _, new in new }
            return was
        }
        withExtendedLifetime(old) {}            // (let go of once the lock is free)
        // (the store's own order: two switches started in one second in the order they were made)
        return kept.values.compactMap(\.receipt).sorted(by: ReceiptStore<SwitchReceipt>.newestFirst).map(\.receipt)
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
