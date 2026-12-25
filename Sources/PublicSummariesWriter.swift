// The one writer of public-summaries/ (PublicSummaries.swift says what is in it and who reads it). The app's and the agent's only: the widget
// doesn't compile this file.
//
// When: a saved profile list and a saved or removed record bring the summaries up to date before anyone is told of the change (Store), and
// the app, the agent and `--sync` do so as they start. Each time everything is worked out again from the files as they are, under a lock of
// its own, so whichever process comes last has seen what the others wrote; a file whose bytes are the same isn't written again.
//
// It only ever writes and removes inside public-summaries/, and makes it only in a data folder that is there (after an uninstall a late
// call makes nothing). The folders are never links: one in their place is refused, and the widget then has nothing to show.

import Foundation
import ProfileCore
import SafeFS

extension PublicSummaries {
    // MARK: a profile's summary

    /// What may be shown of profile `e`, by the rules the widget always went by: the headline's (Headline), with no numbers in the split, as
    /// the widget names no account. No clock is asked: the answers that age are the reader's.
    static func surface(_ e: AccountEntry, record: StatusRecord?) -> Surface {
        // (a name that is an address stays out whatever Show emails says: the file never holds one)
        var out = Surface(id: e.id, name: String(CapacityWidgetBuilder.said(e.name, blur: true).prefix(200)), accent: e.accent?.rawValue ?? "orange",
                          pollMinutes: e.pollMinutes, showFable: e.showFable)
        guard let r = record else { return out }
        let answer = r.headline(ages: StatusAges.of(pollMinutes: e.pollMinutes))
        if answer.readTime { out.updatedAt = r.updatedAt }
        // (the plan is gone: its name and its shape are the old one's, and it has no limits)
        guard !r.noPlan else { out.ended = true; return out }
        out.noFiveHour = r.noFiveHour
        if answer.plan() { out.plan = r.plan }
        guard answer.numbers() else { return out }
        /// A limit as read; none that is full while its account isn't confirmed.
        func limit(_ percent: Double?, _ resets: Date?) -> (Double?, Date?) {
            answer.unconfirmed && AtLimit.isFull(percent) ? (nil, nil) : (percent, resets)
        }
        (out.fiveHour, out.fiveHourResets) = limit(r.fiveHour, r.fiveHourResets)
        (out.weekly, out.weeklyResets) = limit(r.weekly, r.weeklyResets)
        if e.showFable, let f = r.scoped?.first(where: { $0.name == "Fable" }) { (out.fable, out.fableResets) = limit(f.percent, f.resets) }
        return out
    }

    // MARK: keeping them

    /// How long one writer waits for another's to end, in seconds: past it the next change makes up for this one.
    private static let lockWait: TimeInterval = 2

    /// A process starts: the look taken over from where it was before, and the summaries made up to date. True: there were none before.
    @discardableResult
    static func start() -> Bool {
        let base = Store.folder, had = index(in: folder(in: base)) != nil
        migrateLook(base: base)
        sync()
        return !had && index(in: folder(in: base)) != nil
    }

    /// The summaries as the profiles file and the records are now: one for each enabled profile, then the index, then the files of every
    /// other profile go. A profiles file that is there and can't be read changes nothing (it isn't "no profiles").
    static func sync() {
        let base = Store.folder
        guard isFolder(base.path) else { return }
        do {
            let lock = try FileLock(base.appendingPathComponent("\(folderName).lock"), wait: lockWait, every: 0.01)
            defer { lock.release() }
            guard let list = Store.exists ? Store.loadRaw() : [] else {
                agentLog.error("the widget's summaries: the profiles file can't be read, so they stay as they are")
                return
            }
            try made(folder(in: base).path).sweepTemporaries()
            let surfaces = try made(folder(in: base).appendingPathComponent(surfacesName).path)
            var order: [String] = []
            for e in ActiveProfiles.enabled(list).prefix(maxProfiles) where !order.contains(e.id) {
                guard let name = surfaceName(e.id) else { agentLog.error("the widget's summaries: a profile's id can't name a file, left out"); continue }
                let record = SafeFiles.readPlain(AppPlaces.statusURL(e.id).path, max: SafeRead.recordMax).flatMap(StatusCodec.decode)
                do {
                    try put(encoded(surface(e, record: record)), as: name, in: surfaces)
                    order.append(e.id)
                } catch { agentLog.error("the widget's summary of \(e.id, privacy: .public) wasn't written: \(PlainWords.why(error), privacy: .public)") }
            }
            try put(encoded(Index(allDisabled: ActiveProfiles.allDisabled(list), order: order)), as: indexName, in: surfaces)
            prune(surfaces, keeping: order.compactMap(surfaceName) + [indexName])
        } catch {
            agentLog.error("the widget's summaries weren't written: \(PlainWords.why(error), privacy: .public)")
        }
    }

    /// The summaries of profiles that are gone or disabled, removed: plain files called <something>.json only.
    private static func prune(_ surfaces: Folder, keeping: [String]) {
        // (the disk takes two spellings of an accent, and either case, for one name)
        func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
        let kept = Set(keeping.map(key))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: surfaces.path)) ?? [] where name.hasSuffix(".json") && !kept.contains(key(name)) {
            var st = stat()
            guard fstatat(surfaces.descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            try? surfaces.remove(name)
        }
        surfaces.sweepTemporaries()
    }

    // MARK: files

    /// `data` as the file `name` of public-summaries/ in `base`: whole, 0600, over whatever had the name (a link is replaced, never followed).
    static func write(_ data: Data, as name: String, base: URL) throws { try made(folder(in: base).path).replace(name, data) }

    /// The file `name` of public-summaries/ in `base` (or what stands in its place) removed; nothing when the folder is a link or isn't there.
    static func remove(_ name: String, base: URL) {
        guard isFolder(folder(in: base).path, followingLink: false) else { return }
        try? FileManager.default.removeItem(at: folder(in: base).appendingPathComponent(name))
    }

    private static func encoded<T: Encodable>(_ value: T) throws -> Data {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.sortedKeys]
        return try enc.encode(value)
    }

    /// Written only when its bytes, or its mode, aren't these already.
    private static func put(_ data: Data, as name: String, in folder: Folder) throws {
        var st = stat()
        if fstatat(folder.descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_mode & 0o7777 == 0o600,
           (try? folder.read(name, max: data.count)) == data { return }
        try folder.replace(name, data)
    }

    /// The folder at `path`, made when there is none, its owner's only; a link in its place is refused.
    private static func made(_ path: String) throws -> Folder {
        if mkdir(path, 0o700) != 0, errno != EEXIST { throw FSError(.make, (path as NSString).lastPathComponent) }
        let f = try Folder(path)
        guard fchmod(f.descriptor, 0o700) == 0 else { throw FSError(.make, (path as NSString).lastPathComponent) }
        return f
    }

    private static func isFolder(_ path: String, followingLink: Bool = true) -> Bool {
        var st = stat()
        return (followingLink ? stat(path, &st) : lstat(path, &st)) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    // MARK: the look

    /// The look an earlier version kept beside the profiles file, taken over while there is none in its new place. The old file stays as it
    /// is (an older cl_audit put back finds it); a link there, or something that is no look, is left alone.
    static func migrateLook(base: URL = Store.folder) {
        var st = stat()
        guard lstat(folder(in: base).appendingPathComponent(lookName).path, &st) != 0, errno == ENOENT,
              let old = SafeFiles.readPlain(base.appendingPathComponent(lookName).path, max: maxLook),
              let look = try? JSONDecoder().decode(WidgetLook.self, from: old) else { return }
        // (made only while the name is free: a look saved meanwhile wins)
        do { try made(folder(in: base).path).create(lookName, encoded(look)) }
        catch { agentLog.error("the widget's look wasn't taken over: \(PlainWords.why(error), privacy: .public)") }
    }
}

extension WidgetLook {
    /// Saved where the widget reads it, in cl_audit's own folder (`base`).
    func save(base: URL = Store.folder) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try PublicSummaries.write(enc.encode(self), as: PublicSummaries.lookName, base: base)
    }
}
