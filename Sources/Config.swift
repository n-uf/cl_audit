// Config: the account list every icon reads and the status each icon reports back. (What a profile is: AccountTypes.swift; the icon app per
// profile in /Applications: Installer.swift.)
//
//   ~/Library/Application Support/usage-n-uf/accounts.json   the accounts (edited by the settings window)
//   ~/Library/Application Support/usage-n-uf/status/<id>.json what each icon last saw (no secrets)
//   ~/Library/Application Support/usage-n-uf/public-summaries/ what the widget may read of them (PublicSummaries.swift)

import Darwin
import Foundation
import os
import ProfileCore
import SafeFS

// (the status record and its codec: cl_kit's ProfileCore, StatusRecord and StatusCodec)

enum Store {
    // (the places and notices are AppPlaces', which the Dock tile plug-in compiles too: one spelling of each)
    static var folder: URL { AppPlaces.folder }
    static var configURL: URL { AppPlaces.configURL }
    static var statusFolder: URL { AppPlaces.statusFolder }
    static let changed = AppPlaces.configChanged
    /// Posted by the agent after it saved a profile's status (object: the profile id).
    static let statusChanged = AppPlaces.statusChanged

    static var exists: Bool { FileManager.default.fileExists(atPath: configURL.path) }

    /// The data folder, made owner only (0700), and set so when it is there already: a process started under a umask of 002 would
    /// otherwise leave it group-writable. The mode is set through a descriptor that follows no link. A link in its place is refused
    /// (ELOOP) before anything is made, and a folder that can't be opened throws, so no caller writes on past it.
    static func makeFolder(at folder: URL = folder) throws {
        var st = Darwin.stat()
        if Darwin.lstat(folder.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK { throw POSIXError(.ELOOP) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        _ = Darwin.fchmod(fd, 0o700)
        _ = Darwin.close(fd)
    }

    static func load() -> [AccountEntry] { loadChecked() ?? [] }

    /// The profiles, or nil when the file is missing or can't be read (so a reader never takes a bad read for
    /// "every profile was removed").
    static func loadChecked() -> [AccountEntry]? {
        guard let raw = loadRaw() else { return nil }
        // the standby lists tidied (one entry per seat, an account and organisation): saved once, the first time a list needs it (StandbyTidy)
        let t = StandbyTidy.apply(raw, recordOrgs: { AccountList.recordOrgs(raw) })
        guard t.changed else { return raw }
        let busy = tidying.withLock { let was = $0; $0 = true; return was }
        if !busy {
            defer { tidying.withLock { $0 = false } }
            _ = try? edit { $0 }                               // edit tidies what it reads, and saves it (with its pre-copy)
        }
        return t.accounts
    }

    /// A tidy-up is being saved now. The lock guards only the flag; the save runs outside it.
    private static let tidying = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// The profiles exactly as the file has them (nothing tidied), or nil when it can't be read.
    static func loadRaw() -> [AccountEntry]? { loadFile()?.accounts }

    /// The file at `url` (the profiles file) decoded, or nil when it's missing or can't be read. Decoded once for each written state of
    /// it: while a `stat` of it says nothing changed, the last answer is given again, with the file not even opened. `fresh`: read and
    /// decoded whatever is held, for whoever writes the file back. A file that can't be read is never held.
    static func loadFile(fresh: Bool = false, at url: URL = configURL) -> ConfigFile? {
        let path = url.path
        if !fresh {
            var st = stat()
            guard stat(path, &st) == 0 else { forget(path); return nil }      // (unqualified: `Darwin.stat` names the struct)
            let now = Generation(path: path, st)
            if let file = cache.withLock({ $0.held?.generation == now ? $0.held?.file : nil }) { return file }
        }
        return decodeFile(path)
    }

    /// How many times `loadFile` has decoded a file: for the checks.
    static var decodeCount: Int { cache.withLock { $0.decodes } }

    /// One written state of a file: another file put in its place has another inode, a write in place other times or another size.
    private struct Generation: Equatable, Sendable {
        let path: String
        let device: dev_t
        let inode: ino_t
        let mtimeSec: Int, mtimeNsec: Int
        let ctimeSec: Int, ctimeNsec: Int
        let size: off_t

        init(path: String, _ st: Darwin.stat) {
            self.path = path
            device = st.st_dev
            inode = st.st_ino
            mtimeSec = st.st_mtimespec.tv_sec
            mtimeNsec = st.st_mtimespec.tv_nsec
            ctimeSec = st.st_ctimespec.tv_sec
            ctimeNsec = st.st_ctimespec.tv_nsec
            size = st.st_size
        }
    }

    private struct Held: Sendable {
        let generation: Generation
        let file: ConfigFile
    }

    private struct CacheState: Sendable {
        var held: Held?
        var decodes = 0
        /// Moves on each time something is held or forgotten: a read that began before then doesn't hold what it read.
        var epoch: UInt64 = 0
    }

    /// The lock guards only this: a file is looked at, read and decoded outside it, and what is replaced is let go of outside it.
    private static let cache = OSAllocatedUnfairLock<CacheState>(initialState: CacheState())

    /// The file read and decoded through one descriptor, so the state it is held under is that of the very bytes decoded (one
    /// written over it meanwhile is another state: the next look reads that). Bytes read while the file changed are given but not
    /// held, and neither are those of a read that another store or `forget` overtook. Opened non-blocking: a FIFO in its place
    /// says nothing, it doesn't hang the reader.
    private static func decodeFile(_ path: String) -> ConfigFile? {
        let startEpoch = cache.withLock { $0.epoch }
        let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { forget(path); return nil }
        defer { _ = Darwin.close(fd) }
        var st = Darwin.stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              let data = readAll(fd),
              let file = try? JSONDecoder().decode(ConfigFile.self, from: data) else { forget(path); return nil }
        let generation = Generation(path: path, st)
        var after = Darwin.stat()
        let stable = Darwin.fstat(fd, &after) == 0 && Generation(path: path, after) == generation
            && st.st_size >= 0 && Int64(data.count) == st.st_size
        let next = Held(generation: generation, file: file)
        let old = cache.withLock { now -> Held? in
            now.decodes += 1
            guard now.epoch == startEpoch, stable else { return nil }
            let was = now.held
            now.held = next
            now.epoch &+= 1
            return was
        }
        withExtendedLifetime((old, next)) {}
        return file
    }

    /// Everything from `fd` to its end, or nil when it can't be read. Only an interrupted call is tried again: any other error,
    /// "would block" among them, gives up, so this never spins.
    private static func readAll(_ fd: Int32) -> Data? {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 32 * 1024)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n == 0 { return data }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            data.append(contentsOf: chunk[..<n])
        }
    }

    /// Lets go of what is held of the file at `path`.
    private static func forget(_ path: String) {
        let old = cache.withLock { now -> Held? in
            now.epoch &+= 1
            guard let was = now.held, was.generation.path == path else { return nil }
            now.held = nil
            return was
        }
        withExtendedLifetime(old) {}
    }

    /// The profiles, only when every entry of the file could be read; nil otherwise. For whoever takes away what belongs to no profile: a
    /// profile that can't be read (ConfigFile.unread) isn't a removed one.
    static func loadWhole() -> [AccountEntry]? { loadFile().flatMap { $0.unread.isEmpty ? $0.accounts : nil } }

    /// The file says that there is no such profile (any more): every entry in it was read, and none is `id`'s; or there is no file.
    static func isGone(_ id: String) -> Bool { !exists || loadWhole().map { all in !all.contains { $0.id == id } } ?? false }

    /// The ids of the entries that couldn't be read: taken, for a new profile.
    static func unreadIDs() -> [String] { loadFile()?.unread.compactMap(\.id) ?? [] }

    // MARK: a copy before a new shape

    /// The version written into a pre-copy's name: the app's own, else "dev" (checks).
    static var version: String {
        get { ownVersion.withLock { $0 } }
        set { ownVersion.replace(with: newValue) }
    }
    private static let ownVersion = OSAllocatedUnfairLock<String>(
        initialState: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")

    /// The file was written by an older shape: kept folders, standby folders or the old sessions setting still in it.
    static func oldShape(_ data: Data) -> Bool {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = j["accounts"] as? [[String: Any]] else { return false }
        return list.contains { a in
            a["keptFolder"] != nil || a["sessionsFollow"] != nil
                || ((a["standby"] as? [[String: Any]]) ?? []).contains { $0["configDir"] != nil }
        }
    }

    /// Before the profiles file is rewritten in a new shape (the one-time migration of old fields, the standby tidy-up):
    /// the file as it was, kept as accounts.json.pre-<version> beside it, owner only, once per version. A copy counts as
    /// done only when it's a plain file of the source's size. The name taken by anything else (a link, a cut-off copy,
    /// another file) is never touched: the copy goes under the next name (…-2, …-3), and a failed write is tried once more
    /// there. True when a complete copy is kept. Never blocks the write it comes before. Under the profiles file's lock.
    @discardableResult
    static func preCopy(_ old: Data) -> Bool {
        let base = "accounts.json.pre-\(version.filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" })"
        var tries = 0
        for i in 1...20 {
            let path = folder.appendingPathComponent(i == 1 ? base : "\(base)-\(i)").path
            var st = stat()
            if lstat(path, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFREG, Int(st.st_size) == old.count { return true }     // kept already
                continue                                                                              // a link or a cut-off copy: left as it is
            }
            tries += 1
            if writeCopy(old, to: path) { return true }
            if tries >= 2 { return false }
        }
        return false
    }

    /// The copy written to a private temporary name in the same folder (never through a link, owner only), flushed to disk,
    /// then put in place only if `path` still doesn't exist (link: never over anything), and checked by its size.
    private static func writeCopy(_ data: Data, to path: String) -> Bool {
        guard let temp = try? CreateOnly.Temp(folder.appendingPathComponent(".accounts.json.pre-\(UUID().uuidString).tmp").path) else { return false }
        defer { temp.discard() }
        let whole = CreateOnly.writeAll(temp.fd, data)
        let synced = fsync(temp.fd) == 0
        guard whole, synced, temp.place(as: path) == .created else { return false }
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG && Int(st.st_size) == data.count
    }

    /// How long a change waits for another cl_audit's to end, in seconds. A check's seam.
    static var lockWait: TimeInterval {
        get { waiting.withLock { $0 } }
        set { waiting.withLock { $0 = newValue } }
    }
    private static let waiting = OSAllocatedUnfairLock<TimeInterval>(initialState: 10)

    /// A change that isn't made, in words.
    enum Refused: Error, Equatable, CustomStringConvertible {
        /// A new profile's id is that of an entry this version can't read: two profiles would have one id.
        case idTaken(String)
        var description: String {
            switch self { case .idTaken(let id): return "a profile this version of cl_audit can't read has the id “\(id)”, so nothing was written" }
        }
    }

    /// The one way the profiles file is written: under a lock shared by every cl_audit process, the file read fresh,
    /// `change` applied to it, and saved, so no process writes an older copy over another one's change. Without the lock (its file
    /// can't be opened, or another held it for `lockWait`) nothing is read, changed or written: it throws (FileLock.Refused).
    @discardableResult
    static func edit(_ change: ([AccountEntry]) -> [AccountEntry]) throws -> [AccountEntry] {
        try makeFolder()
        let lock: FileLock
        do { lock = try FileLock(folder.appendingPathComponent("accounts.lock"), wait: lockWait, every: 0.02) }
        catch {
            agentLog.error("the profiles file wasn't changed: \(PlainWords.why(error), privacy: .public)")
            throw error
        }
        defer { lock.release() }
        // a file that's there but can't be read is never written over (that would lose every profile in it)
        guard let file = exists ? loadFile(fresh: true) : ConfigFile(accounts: []) else { throw CocoaError(.fileReadCorruptFile) }
        let before = file.accounts
        // the standby lists tidied before any change (one entry per seat)
        let tidy = StandbyTidy.apply(before, recordOrgs: { AccountList.recordOrgs(before) })
        var after = change(tidy.accounts)
        guard after != before || !exists else { return after }
        let known = Set(before.map(\.id)), unread = Set(file.unread.compactMap(\.id))
        if let id = after.map(\.id).first(where: { !known.contains($0) && unread.contains($0) }) { throw Refused.idTaken(id) }
        // a new shape (the old fields go, or the lists were tidied): the file as it was, copied first. A copy that can't be
        // kept never stops the write: each Accounts card then says so, once
        if exists, let old = try? Data(contentsOf: configURL), tidy.changed || oldShape(old), !preCopy(old) {
            for i in after.indices { after[i].accountNote = AccountNote(kind: .noCopy, email: "", profile: after[i].name, at: Date()) }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(ConfigFile(accounts: after, unread: file.unread)).write(to: configURL, options: .atomic)
        forget(configURL.path)
        PublicSummariesWriter.sync()                                 // (the widget's side of it, there before anyone is told)
        announce()
        return after
    }

    /// Tells every cl_audit process the profiles file changed. A check's seam: a suite in a throwaway home sets it to do nothing,
    /// so the cl_audit and agent running on the Mac (which read the real file) aren't woken by a file they never see.
    /// The lock guards only which post is used; the posting itself runs outside it, and one replaced is let go of outside it too.
    static var announce: () -> Void {
        get { announcing.withLockUnchecked { $0 } }
        set {
            let old = announcing.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}
        }
    }

    /// Tells every cl_audit process a profile's saved numbers changed (object: its id). A check's seam, as `announce`.
    static var announceStatus: (String) -> Void {
        get { announcingStatus.withLockUnchecked { $0 } }
        set {
            let old = announcingStatus.withLockUnchecked { now in let was = now; now = newValue; return was }
            withExtendedLifetime(old) {}
        }
    }

#if CL_AUDIT_CHECKS
    // a check build (Checks/run.sh's compile): a distributed notice isn't scoped to a home, so the real one would reach the
    // operator's running cl_audit and agent from a suite's throwaway home. Left unsilenced, the first post stops the suite here.
    private static let announcing = OSAllocatedUnfairLock<() -> Void>(uncheckedState: {
        fatalError("a check would post the real \(Store.changed.rawValue) notice: set Store.announce in the suite")
    })
    private static let announcingStatus = OSAllocatedUnfairLock<(String) -> Void>(uncheckedState: { _ in
        fatalError("a check would post the real \(Store.statusChanged.rawValue) notice: set Store.announceStatus in the suite")
    })
#else
    private static let announcing = OSAllocatedUnfairLock<() -> Void>(uncheckedState: {
        DistributedNotificationCenter.default().postNotificationName(Store.changed, object: nil, userInfo: nil, deliverImmediately: true)
    })
    private static let announcingStatus = OSAllocatedUnfairLock<(String) -> Void>(uncheckedState: { id in
        DistributedNotificationCenter.default().postNotificationName(Store.statusChanged, object: id, userInfo: nil, deliverImmediately: true)
    })
#endif

    /// Replaces the whole list (the cl_audit window, after merging its changes into the file as it is).
    static func save(_ accounts: [AccountEntry]) throws { try edit { _ in accounts } }

    /// Change one entry, keeping the others as they are on disk. False: the file couldn't be changed and is as it was.
    @discardableResult
    static func update(_ id: String, _ change: @escaping (inout AccountEntry) -> Void) -> Bool {
        (try? edit { all in
            var all = all
            if let i = all.firstIndex(where: { $0.id == id }) { change(&all[i]) }
            return all
        }) != nil
    }

    /// A profile's (or a standby account's) record, as it may be shown now (StatusRecord.current): every screen reads it here.
    /// With this process's own account answer for it while that waits for the agent (`hold`), the answer in place of the
    /// record's.
    static func status(_ id: String) -> StatusRecord? {
        let url = statusFolder.appendingPathComponent("\(id).json")
        SafeFiles.ownerOnly(url.path)
        var s = (try? Data(contentsOf: url)).flatMap(StatusCodec.decode)
        if let answer = held(id, file: url) {
            var r = s ?? StatusRecord(state: "idle")
            r.resolved = answer
            s = r
        }
        return s?.current()
    }

    // MARK: the window's own answer, in memory only

    /// The cl_audit window's own account answer for a profile (SettingsModel.resolveNow, resolveWithoutAgent), kept in this
    /// process only while it waits for the agent: the agent alone writes status/<id>.json (Reader.save). `status(_:)` shows it
    /// in place of the record's answer until the agent's next record lands (the file written again, even with the same
    /// bytes: its stamp changes, a removal included), or until it expires (a lost refresh, a hung agent); then the record
    /// wins. The lock guards only this table: a record's stamp is read outside it, and an entry taken out is let go of outside it.
    private static let heldAnswers = OSAllocatedUnfairLock<[String: (answer: ResolvedAccount, file: FileStamp?, until: Date)]>(uncheckedState: [:])

    /// How long the window's answer for a profile is held at most: two of its read intervals (10 minutes by default).
    static func heldLifetime(_ e: AccountEntry) -> TimeInterval { 2 * TimeInterval(max(e.pollMinutes, 1)) * 60 }

    /// A record file as written: the agent writes it whole (a new file each time), so a write always changes this.
    struct FileStamp: Equatable {
        let number: Int
        let modified: Date
        static func of(_ file: URL) -> FileStamp? {
            guard let a = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let n = a[.systemFileNumber] as? Int, let m = a[.modificationDate] as? Date else { return nil }
            return FileStamp(number: n, modified: m)
        }
    }

    /// The stamp of profile `id`'s record file now (nil: none). Taken before the record is read for an answer, so a write
    /// that lands while the answer is worked out counts as the agent's newer record.
    static func stamp(_ id: String) -> FileStamp? { FileStamp.of(statusFolder.appendingPathComponent("\(id).json")) }

    /// Keeps `answer` for profile `id` in memory until the record changes from `file` (its stamp when the record was read
    /// for the answer, `stamp(_:)`) or `lifetime` seconds have passed.
    static func hold(_ id: String, _ answer: ResolvedAccount, file: FileStamp?, lifetime: TimeInterval, now: Date = Date()) {
        let until = now.addingTimeInterval(lifetime)
        let old = heldAnswers.withLockUnchecked { $0.updateValue((answer: answer, file: file, until: until), forKey: id) }
        withExtendedLifetime(old) {}
    }

    /// Lets go of the answer held for `id`: its record was removed (a removed profile's id may be given to a new one).
    static func release(_ id: String) {
        let old = heldAnswers.withLockUnchecked { $0.removeValue(forKey: id) }
        withExtendedLifetime(old) {}
    }

    /// The answer held for `id`, while the record at `file` hasn't been written or removed since and it hasn't expired;
    /// else nil, and it is let go (unless another answer has been held for `id` meanwhile: that one stays).
    private static func held(_ id: String, file: URL, now: Date = Date()) -> ResolvedAccount? {
        guard let h = heldAnswers.withLockUnchecked({ $0[id] }) else { return nil }
        if now < h.until, FileStamp.of(file) == h.file { return h.answer }
        let old = heldAnswers.withLockUnchecked { all -> (answer: ResolvedAccount, file: FileStamp?, until: Date)? in
            guard let still = all[id], still.file == h.file, still.until == h.until else { return nil }
            return all.removeValue(forKey: id)
        }
        withExtendedLifetime(old) {}
        return nil
    }

    /// An answer is held for `id` at `now` (the agent hasn't written since, and it hasn't expired): for the checks.
    static func isHeld(_ id: String, now: Date = Date()) -> Bool {
        held(id, file: statusFolder.appendingPathComponent("\(id).json"), now: now) != nil
    }

    /// The profile's record as the agent wrote it: its numbers carry the account they were read for (resolved.numbersFor),
    /// so nothing here compares them with a stored account.
    /// Numbers read for another account than the one the record says they belong to (a switch, before the new read) are
    /// dropped: another account's numbers never show, not even for a moment. Only when the sign-in's own address is known:
    /// numbers from the status line (usage.json) carry none, so those are kept.
    ///
    /// Then (B8), what the profile's headline surfaces may show: the card, the Dock icon and its panel, the menu bar, the
    /// tile. In the split (the Claude app on one account, Terminal on another: SplitUsage) these surfaces name Terminal's
    /// account ("· Terminal"), so its numbers show under that name (Store.ages), and the record's one line says the split;
    /// none show while a switch waits for the Claude app, or when the record doesn't say whose they are. And numbers older than the
    /// profile's read interval (5 minutes by default) plus a minute are only last known: a limit they read as full is left
    /// out, so they never show "full", a countdown or a switch offer.
    /// `headline` false: Claude Code's own numbers in the split, for the card's labelled line and Settings' Claude Code row
    /// (the other rules still apply).
    static func status(for e: AccountEntry, now: Date = Date(), headline: Bool = true) -> StatusRecord? {
        status(e.id).map { shown($0, for: e, now: now, headline: headline) }
    }

    /// `status(for:)` over a record already read (`status(_:)`): what the profile's headline surfaces may show of it.
    static func shown(_ s: StatusRecord, for e: AccountEntry, now: Date = Date(), headline: Bool = true) -> StatusRecord {
        // ProfileCore's Headline decides: a reading that is the folder's account no more, or whose label isn't the account
        // it was read for, shows nowhere (nor when, nor the plan); the split's numbers and plan are Terminal's account's,
        // shown under its name (ages); numbers whose account couldn't be confirmed, or older than the profile's read
        // interval, are never full
        let a = s.headline(now: now, ages: ages(e, resolved: s.resolved))
        var out = s.shown(a, split: headline, now: now)
        // (the fact only: the sentence names accounts, so it is built when a surface draws it, AccountView.lineText)
        if headline, SplitUsage.words(s, a.split) != nil { out.resolved?.line = nil; out.resolved?.splitLine = true }
        // the numbers' account couldn't be confirmed: as read, with their age, but never full (no panel, countdown, red
        // or offer), and said so
        if a.unconfirmed { out.resolved?.line = Self.unconfirmedWords; out.resolved?.splitLine = nil }
        return out
    }

    /// The line for numbers whose account couldn't be confirmed.
    static let unconfirmedWords = "Usage: account not confirmed"

    /// cl_audit's thresholds for the headline and the display (StatusAges, Core/README.md): fresh for the read interval
    /// plus a minute (6 minutes by default), grey after three missed reads (30 minutes at least), never hidden by age; a
    /// last-known full limit is left out.
    /// The card, the menu bar, the Dock panel, the agent's alert gate and its full-limit offer name Terminal's account in the
    /// split ("· Terminal"), so its numbers show and act there (cl_kit 26.11.8's opt-in; the widget names no account and
    /// leaves it off). `resolved`: the record's account answer. The opt-in holds only while it names whose the numbers are
    /// (numbersFor) and no switch waits for the Claude app (the line then names the app's account, with no numbers under it).
    static func ages(_ e: AccountEntry, resolved r: ResolvedAccount? = nil) -> Headline.Ages {
        StatusAges.of(pollMinutes: e.pollMinutes, splitShowsNumbersOwner: r.map(namesNumbersOwner) ?? true)
    }

    /// The account answer says whose the numbers are and no switch waits: in the split, they show under Terminal's name.
    static func namesNumbersOwner(_ r: ResolvedAccount) -> Bool { r.namesNumbersOwner }     // (PluginProfile.swift: the plug-in's too)

    /// Writes a profile's record. The agent's alone (Reader.save): the cl_audit window never writes it, it holds its own
    /// answer in memory (`hold`) and asks the agent to read.
    /// Owner only (0600), as is the copy beside it: a record holds the accounts' addresses. (The bytes are as ever, for a script
    /// of this user that reads them: docs/contract/usage-file.md.)
    static func writeStatus(_ id: String, _ s: StatusRecord) -> Data? {
        guard let data = StatusCodec.encode(s), (try? makeFolder()) != nil else { return nil }
        try? FileManager.default.createDirectory(at: statusFolder, withIntermediateDirectories: true)
        // the numbers of the account the profile was on, kept once when another account's take their place, so a switch
        // can still remember its last week (FolderRules.noteAccounts)
        if let old = status(id), let was = old.readFor, was != s.readFor, s.readFor != nil,
           let bytes = try? Data(contentsOf: statusFolder.appendingPathComponent("\(id).json")) {
            SafeFiles.replace(statusFolder.appendingPathComponent("\(id).prev").path, with: bytes)
        }
        SafeFiles.replace(statusFolder.appendingPathComponent("\(id).json").path, with: data)
        PublicSummariesWriter.sync()
        announceStatus(id)
        return data
    }

    /// Every saved record and copy there (`<id>.json`, `<id>.prev`) made owner only: once when the agent starts, for the ones an
    /// earlier version wrote readable by others and nobody has read or written since (`status(_:)` and `writeStatus` do their own).
    static func tightenStatus() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: statusFolder.path)) ?? []
        where name.hasSuffix(".json") || name.hasSuffix(".prev") {
            SafeFiles.ownerOnly(statusFolder.appendingPathComponent(name).path)
        }
    }

    /// The last numbers saved for the account a profile is linked to (`e.seat`), read before or after another account's
    /// took their place (status/<id>.json, else the copy kept then, status/<id>.prev), or nil. Only numbers read for that
    /// very account count.
    static func lastStatus(of e: AccountEntry) -> StatusRecord? {
        guard let want = e.seat?.email?.lowercased(), !want.isEmpty else { return nil }
        let copy = statusFolder.appendingPathComponent("\(e.id).prev")
        SafeFiles.ownerOnly(copy.path)
        let prev = (try? Data(contentsOf: copy)).flatMap(StatusCodec.decode)
        return [status(e.id), prev].compactMap { $0 }.first { $0.readFor == want }
    }

    static func removeStatus(_ id: String) {
        try? FileManager.default.removeItem(at: statusFolder.appendingPathComponent("\(id).prev"))
        try? FileManager.default.removeItem(at: statusFolder.appendingPathComponent("\(id).json"))
        release(id)
        PublicSummariesWriter.sync()
    }

    /// A short id for a new account, unique among `taken`.
    static func newID(from name: String, taken: [String]) -> String {
        let base = String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
            .split(separator: "-").joined(separator: "-")
        let root = base.isEmpty ? "account" : base
        var id = root, n = 2
        while taken.contains(id) { id = "\(root)-\(n)"; n += 1 }
        return id
    }
}

extension Store {
    /// The enabled profiles, for every place that shows or reads them. ([] with none enabled as with no file: where the two are
    /// told apart, ActiveProfiles.allDisabled asks the whole list.)
    static func active() -> [AccountEntry] { ActiveProfiles.enabled(load()) }
}
