// The one writer of public-summaries/ (PublicSummaries.swift says what is in it and who reads it). The app's and the agent's only: the widget
// doesn't compile this file.
//
// When: a saved profile list and a saved or removed record bring the summaries up to date before anyone is told of the change (Store), and
// the app, the agent and `--sync` do so as they start. Each time everything is worked out again from the files as they are, under a lock of
// its own, so whichever process comes last has seen what the others wrote; a file whose bytes are the same isn't written again.
//
// It only ever writes and removes inside public-summaries/, and the summaries are made only in a data folder that is there (after an
// uninstall a late call makes nothing; a look or the Capacity frames being saved make it). The folders are never links: one in their place
// is refused, and the widget then has nothing to show. What is in them is reached through their open descriptors, never by a path again.

import AddressPrivacy
import audit_ui
import CryptoKit
import Foundation
import ProfileCore
import SafeFS

enum PublicSummariesWriter {
    // MARK: a profile's key

    /// The key of the profile with `profileID`, always the same: "p-" and the first 32 hex digits of the id's SHA-256. (Here and not beside
    /// `validSurfaceKey`: the widget makes no key, so it needs no CryptoKit.)
    static func surfaceKey(for profileID: String) -> String {
        "p-" + SHA256.hash(data: Data(profileID.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// An id that can name a record (status/<id>.json): one plain component, never hidden, never a way out of its folder.
    static func validID(_ id: String) -> Bool { plainName(id) && id.utf8.count <= 200 && !id.hasPrefix(".") && !id.contains("..") }

    // MARK: a profile's summary

    /// What may be shown of profile `e`, by the rules the widget always went by: the headline's (Headline), with no numbers in the split, as
    /// the widget names no account. No clock is asked, the headline's neither (it judges the record as at its own reading): the answers
    /// that age are the reader's.
    static func surface(_ e: AccountEntry, record: StatusRecord?) -> PublicSummaries.Surface {
        // (a name that is an address stays out whatever Show emails says: the file never holds one)
        let name = e.name.contains("@") || AddressRule.hides(e.name) ? AddressText.hidden : e.name
        var out = PublicSummaries.Surface(id: surfaceKey(for: e.id), name: String(name.prefix(200)), accent: e.accent?.rawValue ?? "orange",
                          pollMinutes: e.pollMinutes, showFable: e.showFable)
        guard let r = record else { return out }
        let answer = r.headline(now: r.updatedAt ?? .distantPast, ages: StatusAges.of(pollMinutes: e.pollMinutes))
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
        let base = AppPlaces.folder, had = PublicSummaries.index(in: PublicSummaries.folder(in: base)) != nil
        migrateLook(base: base)
        sync()
        return !had && PublicSummaries.index(in: PublicSummaries.folder(in: base)) != nil
    }

    /// The summaries as the profiles file and the records are now: one for each enabled profile, then the index, then the files of every
    /// other profile go. A profiles file that is there and can't be read changes nothing (it isn't "no profiles").
    static func sync() {
        let base = AppPlaces.folder
        guard isFolder(base.path) else { return }
        do {
            let lock = try FileLock(base.appendingPathComponent("\(PublicSummaries.folderName).lock"), wait: lockWait, every: 0.01)
            defer { lock.release() }
            guard let list = profiles() else {
                agentLog.error("the widget's summaries: the profiles file can't be read, so they stay as they are")
                return
            }
            let summaries = try made(PublicSummaries.folder(in: base).path)
            summaries.sweepTemporaries()
            let surfaces = try made(PublicSummaries.surfacesName, in: summaries)
            var order: [String] = []
            for e in ActiveProfiles.enabled(list).prefix(PublicSummaries.maxProfiles) {
                let key = surfaceKey(for: e.id)
                guard !order.contains(key) else { continue }
                guard validID(e.id), let name = PublicSummaries.surfaceName(key) else { agentLog.error("the widget's summaries: a profile's id can't name a record, left out"); continue }
                let record = SafeFiles.readPlain(AppPlaces.statusURL(e.id).path, max: SafeRead.recordMax).flatMap(StatusCodec.decode)
                do {
                    try put(encoded(surface(e, record: record)), as: name, in: surfaces)
                    order.append(key)
                } catch { agentLog.error("the widget's summary \(key, privacy: .public) wasn't written: \(PlainWords.why(error), privacy: .public)") }
            }
            try put(encoded(PublicSummaries.Index(allDisabled: ActiveProfiles.allDisabled(list), order: order)), as: PublicSummaries.indexName, in: surfaces)
            prune(surfaces, keeping: order.compactMap(PublicSummaries.surfaceName) + [PublicSummaries.indexName])
        } catch {
            agentLog.error("the widget's summaries weren't written: \(PlainWords.why(error), privacy: .public)")
        }
    }

    /// The profiles exactly as the profiles file has them (nothing tidied, nothing written); none when there is no file, nil when it can't be
    /// read. Read here and not asked of whoever saves the file, which calls this writer.
    private static func profiles() -> [AccountEntry]? {
        guard FileManager.default.fileExists(atPath: AppPlaces.configURL.path) else { return [] }
        return (try? Data(contentsOf: AppPlaces.configURL)).flatMap { try? JSONDecoder().decode(ConfigFile.self, from: $0) }?.accounts
    }

    /// The summaries of profiles that are gone or disabled, removed: plain files called <something>.json only.
    private static func prune(_ surfaces: Folder, keeping: [String]) {
        // (the names kept are all lower case, and the disk may take either case for one name)
        for name in names(in: surfaces) where name.hasSuffix(".json") && !keeping.contains(name.lowercased()) { removeFile(name, in: surfaces) }
        surfaces.sweepTemporaries()
    }

    // MARK: files

    /// `data` as the file `name` of public-summaries/ in `base`: whole, 0600, over whatever had the name (a link is replaced, never followed).
    static func write(_ data: Data, as name: String, base: URL) throws { try PublicSummariesFolder.write(data, as: name, base: base) }

    /// The plain file `name` of public-summaries/ in `base` removed. Nothing is done when the folder is a link or isn't there, when the name
    /// isn't one of a file in it, or when a link or a folder has the name (neither was written here, and the widget reads neither).
    static func remove(_ name: String, base: URL) {
        guard let summaries = try? Folder(PublicSummaries.folder(in: base).path) else { return }
        removeFile(name, in: summaries)
    }

    private static func removeFile(_ name: String, in folder: Folder) {
        var st = stat()
        guard plainName(name), fstatat(folder.descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return }
        unlinkat(folder.descriptor, name, 0)
    }

    /// One component that stays in its folder.
    private static func plainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(0x2F) && !name.utf8.contains(0)
    }

    /// The names in the open folder itself, wherever its path leads by now.
    private static func names(in folder: Folder) -> [String] {
        let fd = openat(folder.descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        guard let list = fdopendir(fd) else { close(fd); return [] }
        defer { closedir(list) }
        var out: [String] = []
        while let entry = readdir(list) {
            out.append(withUnsafePointer(to: &entry.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: entry.pointee.d_name)) { String(cString: $0) }
            })
        }
        return out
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

    private static func made(_ path: String) throws -> Folder { try PublicSummariesFolder.made(path) }

    /// The folder `name` in the open folder `parent`, as `PublicSummariesFolder.made` does: made and opened there, whatever the parent's path leads to by now.
    private static func made(_ name: String, in parent: Folder) throws -> Folder {
        guard plainName(name) else { throw FSError(.name, name, EINVAL) }
        if mkdirat(parent.descriptor, name, 0o700) != 0, errno != EEXIST { throw FSError(.make, name) }
        let fd = openat(parent.descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw FSError(.openFolder, name) }
        defer { close(fd) }
        // (SafeFS opens a folder by its path alone: what it opened must be the very folder opened here, which `fd` keeps from being another's)
        let f = try Folder(parent.path + "/" + name)
        var here = stat(), there = stat()
        guard fstat(fd, &here) == 0, fstat(f.descriptor, &there) == 0, here.st_dev == there.st_dev, here.st_ino == there.st_ino else {
            throw FSError(.openFolder, name, ESTALE)
        }
        guard fchmod(f.descriptor, 0o700) == 0 else { throw FSError(.make, name) }
        return f
    }

    private static func isFolder(_ path: String) -> Bool {
        var st = stat()
        return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    // MARK: the look

    /// The look an earlier version kept beside the profiles file, taken over while there is none in its new place. The old file stays as it
    /// is (an older cl_audit put back finds it); a link there, or something that is no look, is left alone.
    static func migrateLook(base: URL = AppPlaces.folder) {
        var st = stat()
        guard lstat(PublicSummaries.folder(in: base).appendingPathComponent(PublicSummaries.lookName).path, &st) != 0, errno == ENOENT,
              let old = SafeFiles.readPlain(base.appendingPathComponent(PublicSummaries.lookName).path, max: PublicSummaries.maxLook),
              let look = try? JSONDecoder().decode(WidgetLook.self, from: old) else { return }
        // (made only while the name is free: a look saved meanwhile wins)
        do { try made(PublicSummaries.folder(in: base).path).create(PublicSummaries.lookName, encoded(look)) }
        catch { agentLog.error("the widget's look wasn't taken over: \(PlainWords.why(error), privacy: .public)") }
    }
}

extension WidgetLook {
    /// Saved where the widget reads it, in cl_audit's own folder (`base`), which is made when there is none yet.
    func save(base: URL = AppPlaces.folder) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try PublicSummariesFolder.write(enc.encode(self), as: PublicSummaries.lookName, base: base)
    }
}

/// The folder itself: made when there is none, never through a link, and one file put in it whole. What the writer and the look's own save
/// both stand on.
enum PublicSummariesFolder {
    /// `data` as the file `name` of public-summaries/ in `base`: whole, 0600, over whatever had the name (a link is replaced, never followed).
    static func write(_ data: Data, as name: String, base: URL) throws { try made(PublicSummaries.folder(in: base).path).replace(name, data) }

    /// The folder at `path`, made when there is none, its owner's only; a link in its place is refused.
    static func made(_ path: String) throws -> Folder {
        if mkdir(path, 0o700) != 0, errno != EEXIST { throw FSError(.make, (path as NSString).lastPathComponent) }
        let f = try Folder(path)
        guard fchmod(f.descriptor, 0o700) == 0 else { throw FSError(.make, (path as NSString).lastPathComponent) }
        return f
    }
}
