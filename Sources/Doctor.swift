// Doctor: cl_audit's look at itself, behind Settings ▸ General ▸ About ▸ Diagnostics…: what it found on this Mac, each with whether it is
// fine, and that as a text or JSON file that can be sent to someone else. The sheet is audit_ui's (DoctorView.swift), the report's shape
// and its redaction cl_kit's (AppLifecycle's Doctor and Redactor).
//
// Every look only reads. It makes no folder or file and changes none, starts no program, asks no network, and never opens the Keychain, a
// .credentials.json or a sign-in: of a Claude Code folder it reads the account record (.claude.json) and the settings that say which
// helpers run. So it goes by the plain readers, never by the ones that tidy as they read (Store.load, Store.status, BackupCAS's store).
//
// The report names profiles as the person does and never holds an address, an account's id, a key or a path. What leaves with it goes
// through the redactor all the same, which also takes the profiles' names out (`redactor`): a name may be anything, an address too.

import AddressPrivacy
import AgentUsageExchange
import AppKit
import AppLifecycle
import audit_ui
import ClaudeAuth
import Combine
import Foundation
import ProfileCore
import ServiceManagement
import UniformTypeIdentifiers

/// (`@unchecked`: all of it is values, set once and only read; the profiles' own type just doesn't say so)
struct Diagnostics: @unchecked Sendable {
    /// What lies outside cl_audit's folder and the profiles' own, handed in so that a check can have a Mac of its own.
    struct Mac: Sendable {
        var version = DashboardSettings.bundleVersion.version, build = DashboardSettings.bundleVersion.build
        /// The app this runs in.
        var app = Bundle.main.bundleURL
        var loginItem: @Sendable () -> SMAppService.Status = { Agent.service.status }
        var iconApps: @Sendable () -> [(url: URL, id: String)] = { Installer.installed() }
        /// Who shares readings, by the name the report gives them; the first is cl_audit itself.
        var readers: [(name: String, folder: URL)] = Mac.readers()
        var home = NSHomeDirectory()
        /// Show emails is off: an address that is a profile's name isn't shown on the sheet either.
        var hidesAddresses: Bool
        var gate = AppGate.writers
        var clock: @Sendable () -> Date = { Date() }

        /// (Made on the main thread, where Show emails is; read on any.)
        @preconcurrency @MainActor init() { hidesAddresses = AddressPrivacy.shared.blur }

        static func readers() -> [(name: String, folder: URL)] {
            Array(zip(["cl_audit", "cl_quick", "agent-usage's command"], [Store.folder] + SharedReadings.peerRoots())).map { ($0.0, $0.1) }
        }
    }

    typealias Found = (Doctor.Status, String)
    let mac: Mac
    /// The profile list as its file has it, nothing tidied; nil: it isn't there or can't be read.
    let profiles: [AccountEntry]?
    private var list: [AccountEntry] { profiles ?? [] }

    /// Reads the profile list: off the main thread.
    init(_ mac: Mac) { self.mac = mac; profiles = Store.loadRaw() }

    static func examine(_ mac: Mac) async -> (report: Doctor.Report, redactor: Redactor) {
        let d = await offMain { Diagnostics(mac) }
        let report = await Doctor.examine(app: "cl_audit", version: mac.version, d.checks)
        // (given up: nobody is left to send it to, and the redactor reads every profile's record)
        if Task.isCancelled { return (report, Redactor(home: mac.home, names: [])) }
        return (report, await offMain { d.redactor })
    }

    /// What a look that was given up finds: nothing, and it reads nothing.
    private static let givenUp: Found = (.note, "")

    /// One look, on a queue for blocking work. (Asked before it goes there: the queue knows no task.)
    private func look(_ section: String, _ name: String, _ body: @escaping @Sendable (Diagnostics) -> Found) -> Doctor.Check {
        Doctor.Check(section, name) {
            guard !Task.isCancelled else { return Self.givenUp }
            return await offMain { body(self) }
        }
    }

    var checks: [Doctor.Check] {
        let app = "This cl_audit", agent = "Background agent", profiles = "Profiles", shared = "Shared readings", backups = "Backups", dock = "Dock icons"
        return [look(app, "Version") { $0.version }, look(app, "macOS") { _ in (.ok, ProcessInfo.processInfo.operatingSystemVersionString) },
                look(app, "Data folder") { $0.dataFolder }, Doctor.Check(app, "Writing") { await writing() },
                look(agent, "Reading") { $0.reading }, look(agent, "Last sign of life") { $0.lastMark }, look(agent, "Login item") { $0.loginItem },
                look(profiles, "Profile list") { $0.profileList }, look(profiles, "Claude Code folders") { $0.folders },
                look(profiles, "Account records") { $0.records }, look(profiles, "Kept apart") { $0.apart },
                look(shared, "Library") { _ in (.ok, "agent-usage \(UsageExchange.libraryVersion)") }]
            + mac.readers.enumerated().map { i, r in Doctor.Check(shared, r.name) { await readings(r.folder, own: i == 0) } }
            + [look("Waiting on you", "Helper") { $0.helper },
               look(backups, "Folder") { $0.backupsFolder }, look(backups, "Storage") { $0.storage }, look(backups, "Originals kept for now") { $0.originals },
               look(backups, "Room") { $0.room },
               look(dock, "Icon programs") { $0.iconPrograms }, look(dock, "Icon apps") { $0.iconApps }, look(dock, "Drawn by the Dock") { $0.drawn },
               look("Other tools", "Codex and Antigravity") { $0.toolProfiles }]
    }

    // MARK: this cl_audit

    private var version: Found {
        ReleaseVersion.parse(mac.version) == nil ? (.note, "not known: this isn't a built cl_audit") : (.ok, "\(mac.version), build \(mac.build)")
    }

    private var dataFolder: Found {
        var st = stat()
        let path = Store.folder.path
        guard lstat(path, &st) == 0 else { return errno == ENOENT ? (.note, "not made yet: the first profile makes it") : (.failed, "can't be looked at") }
        switch st.st_mode & S_IFMT {
        case S_IFLNK: return (.warning, "a link to another place")
        case S_IFDIR: return access(path, R_OK | W_OK | X_OK) == 0 ? (.ok, "in its place") : (.failed, "cl_audit may not read and write in it")
        default: return (.failed, "something that is no folder is in its place")
        }
    }

    /// AppGate: closed for good once an uninstall has begun.
    private func writing() async -> Found {
        await mac.gate.phase == .open ? (.ok, "open") : (.warning, "stopped: an uninstall began. Quit cl_audit and open it again")
    }

    // MARK: the agent

    private var reading: Found {
        switch Agent.health() {
        case .reading(let n, let lo, let hi): return (.ok, "reads \(Self.count(n, "profile")), every \(lo == hi ? "\(lo)" : "\(lo) to \(hi)") min")
        case .failing(let n): return (.warning, "reads, but Anthropic didn't answer for \(Self.count(n, "profile"))")
        case .paused(let until): return (.warning, "paused until \(StripState.time(until)): it crashed several times in a row")
        case .stopped: return list.isEmpty ? (.note, "not running: there is no profile to read") : (.failed, "not running: no usage is read and no alert sent")
        }
    }

    private var lastMark: Found {
        guard let m = Agent.readMark() else { return (list.isEmpty ? .note : .warning, "none yet") }
        let now = mac.clock(), age = "\(AccountBook.ago(m.beat, now: now)), by build \(m.build)"
        if now.timeIntervalSince(m.beat) >= Agent.beatSeconds * 3 { return (list.isEmpty ? .note : .warning, age) }
        return m.build == mac.build || ReleaseVersion.parse(mac.version) == nil ? (.ok, age) : (.warning, age + ", and this is build \(mac.build)")
    }

    private var loginItem: Found {
        switch mac.loginItem() {
        case .enabled: return (.ok, "macOS starts the agent when you sign in")
        case .requiresApproval: return (.warning, "macOS waits for you: System Settings ▸ General ▸ Login Items & Extensions ▸ cl_audit")
        case let s: return (list.isEmpty ? .note : .warning, "\(Agent.statusText(s)): macOS won't start the agent by itself")
        }
    }

    // MARK: the profiles

    private var profileList: Found {
        if profiles != nil { return list.isEmpty ? (.note, "no profile yet") : (.ok, Self.count(list.count, "profile")) }
        return Store.exists ? (.failed, "it is there and can't be read: nothing is written over it") : (.note, "no profile yet")
    }

    private var folders: Found {
        said(list.filter { !FolderGuard.isFolder($0.configDir) }.map { (.warning, "\(quoted($0)) has none here") }, fine: "every profile has its own", none: "no profile yet")
    }

    /// `.claude.json`: whether it is there, can be read and names an account. Never which.
    private var records: Found {
        let here = list.filter { FolderGuard.isFolder($0.configDir) }
        guard !here.isEmpty else { return (.note, "no profile with a folder yet") }
        return said(here.compactMap { e in
            let path = Account(e).authFolder.recordPath, who = quoted(e)
            guard FileManager.default.fileExists(atPath: path) else { return (.warning, "\(who) has no account record: nobody has signed in there") }
            if ClaudeFiles.tooLarge(path) { return (.failed, "the account record of \(who) is too large to read") }
            if let r = ClaudeFiles.record(at: path) { return r.seat == nil ? (.warning, "the account record of \(who) names no account") : nil }
            return SafeRead.jsonObject(path, max: ClaudeFiles.recordMax) == nil ? (.failed, "the account record of \(who) can't be read") : (.warning, "\(who) is signed out")
        }, fine: "each names its account", none: "")
    }

    private var apart: Found {
        var bad: [Found] = []
        for (i, a) in list.enumerated() {
            for b in list[(i + 1)...] {
                if !a.configDir.isEmpty, !b.configDir.isEmpty, FolderKey.overlaps(a.configDir, b.configDir) { bad.append((.warning, "\(quoted(a)) and \(quoted(b)) share a Claude Code folder")) }
                if a.claudeWindow, b.claudeWindow, let k = FolderRules.windowKey(a.desktop, a.desktopDataDir), k == FolderRules.windowKey(b.desktop, b.desktopDataDir) {
                    bad.append((.warning, "\(quoted(a)) and \(quoted(b)) open the same Claude window"))
                }
            }
        }
        return said(bad, fine: "no two share a folder or a window", none: "no profile yet")
    }

    // MARK: shared readings

    /// One program's records: how many files, how old the newest, and how many accounts the library reads from them.
    private func readings(_ folder: URL, own: Bool) async -> Found {
        guard !Task.isCancelled else { return Self.givenUp }
        let files = await offMain { Self.records(in: folder) }
        guard let newest = files.max() else { return (.note, own ? "nothing shared yet" : "none: it isn't here, or has shared nothing") }
        let detail = "\(Self.count(files.count, "reading")), the newest \(AccountBook.ago(newest, now: mac.clock()))"
        // (looked at as a peer's, its own too: an owner's folder is left out of the peers. The owner here is a folder nobody can write in)
        let exchange = UsageExchange(.init(owner: URL(fileURLWithPath: "/var/empty"), peers: [folder], home: mac.home, notificationPrefix: SharedReadings.notificationPrefix,
                                           isReadOnly: true, records: Account.records, clock: mac.clock))
        do {
            let seats = Set(try await exchange.peerSeats().seats.map(\.seatKey)).count
            return (.ok, detail + ", of \(Self.count(seats, "account"))")
        } catch { return (.failed, detail + ", and they can't be read (\(error.kind.rawValue))") }
    }

    /// When each of a program's records (readings/v2/<product>/<vendor>/<key>.json) was written. Names alone, never opened.
    private static func records(in folder: URL) -> [Date] {
        let fm = FileManager.default, top = folder.appendingPathComponent("readings/v2").path
        func names(_ dir: String) -> [String] { (try? fm.contentsOfDirectory(atPath: dir)) ?? [] }
        return names(top).flatMap { product in
            names("\(top)/\(product)").flatMap { vendor in
                names("\(top)/\(product)/\(vendor)").filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.compactMap {
                    (try? fm.attributesOfItem(atPath: "\(top)/\(product)/\(vendor)/\($0)"))?[.modificationDate] as? Date
                }
            }
        }
    }

    // MARK: Waiting on you

    private var helper: Found {
        let app = mac.app.path
        var bad: [Found] = [], on = 0
        for e in list where FolderGuard.isFolder(e.configDir) {
            let who = quoted(e)
            switch (e.waiting != nil, WaitingOnYou.state(e.id, folder: WaitingOnYou.folder(e), app: app)) {
            case (true, .on): on += 1
            case (true, .off): bad.append((.warning, "\(who) has it on, but Claude Code's settings there don't run it"))
            case (true, .blocked): bad.append((.warning, "\(who) has it on, but Claude Code's settings switch such helpers off"))
            case (false, .on): bad.append((.note, "\(who) has it off, and Claude Code's settings there still run it"))
            case (false, _): break
            }
        }
        if bad.isEmpty, on == 0 { return (.note, "off for every profile") }
        return said(bad, fine: "in place for \(Self.count(on, "profile"))", none: "off for every profile")
    }

    // MARK: backups

    private var place: URL { BackupPrefs.placeURL }
    private var isPicked: Bool { place.path != BackupPrefs.defaultPlace.path }

    private var backupsFolder: Found {
        var isFolder: ObjCBool = false
        let there = FileManager.default.fileExists(atPath: place.path, isDirectory: &isFolder)
        if there, !isFolder.boolValue { return (.failed, "something that is no folder is in its place") }
        guard isPicked else { return there ? (.ok, "in cl_audit's own folder") : (.note, "none made yet") }
        return there ? (.ok, "a folder you picked") : (.warning, "the folder you picked isn't here now. Is its disk connected?")
    }

    private var storage: Found {
        let folders = LegacyBackup.all(place).count, asFolders = folders == 0 ? nil : "\(Self.count(folders, "backup")) as folders"
        guard let version = BackupCAS.storeVersion(place) else { return folders == 0 ? (.note, "no backup yet") : (.ok, asFolders!) }
        guard version == BackupCAS.version else { return (.warning, "written by a newer cl_audit, which this one can't read") }
        let snapshots = place.path + "/\(BackupCAS.folderName)/snapshots"
        guard let profiles = try? BackupCAS.entries(snapshots) else { return (.failed, "the list of compact backups can't be read") }
        let all = profiles.flatMap { p in BackupCAS.names("\(snapshots)/\(p)").filter(BackupCAS.validID).map { "\(snapshots)/\(p)/\($0)/manifest.json" } }
        let broken = all.filter { !FileManager.default.isReadableFile(atPath: $0) }.count
        let words = [Self.count(all.count, "compact backup"), asFolders].compactMap { $0 }.joined(separator: ", ")
        return broken == 0 ? (.ok, words) : (.failed, words + "; \(broken) can't be read")
    }

    private var originals: Found {
        let kept = BackupCAS.retired(place), proved = kept.filter(\.eligible).count
        if kept.isEmpty { return (.ok, "none") }
        return proved == 0 ? (.note, "\(kept.count), until later starts have proved their copies") : (.note, "\(kept.count), \(proved) of which may go to the Trash")
    }

    /// What is kept, and the room the backups take, by the policy the page shows.
    private var room: Found {
        let p = BackupRetention.policy(place: place), compact = BackupCAS.isStore(place)
        let last = max(p.last, BackupPrefs.keepLast), days = max(p.days, BackupPrefs.keepDays)
        let kinds: [StorageMeasure.Category] = [.backupsActive, .backupsOrphaned, .backupsUnclassified, .backupsCompact, .backupsRetired]
        // (in a folder the person picked, only cl_audit's own are looked at)
        var also: [(folder: String, as: StorageMeasure.Category)] = []
        if isPicked {
            also = LegacyBackup.all(place).map { ($0.folder, .backupsActive) }
            if compact { also.append(("\(place.path)/\(BackupCAS.folderName)", .backupsCompact)) }
            also += BackupCAS.retired(place).map { ("\(place.path)/\(BackupCAS.retiredName)/\($0.name)", .backupsRetired) }
        }
        let r = StorageMeasure.measure(folder: isPicked ? URL(fileURLWithPath: "/var/empty") : Store.folder, profiles: profiles.map { Set($0.map(\.id)) }, also: also)
        let used = kinds.reduce(Int64(0)) { $0 + r[$1].uniquePrivateBytes }
        let words = "\(SessionsBackup.sizeWords(used)) on the disk, the last \(last) of a profile and any under \(Self.count(days, "day")) kept"
        guard compact, used > p.budgetBytes else { return (.ok, words) }
        return (.note, words + "; over \(SessionsBackup.sizeWords(p.budgetBytes)), so cl_audit offers what may go")
    }

    // MARK: Dock icons

    private var iconPrograms: Found {
        let fm = FileManager.default
        guard mac.app.pathExtension == "app" else { return (.note, "not looked for: this isn't a built cl_audit") }
        let missing = [fm.isExecutableFile(atPath: Installer.iconHost(in: mac.app).path) ? nil : "the icon apps' program",
                       fm.fileExists(atPath: mac.app.appendingPathComponent("Contents/PlugIns/\(DockTile.bundleName)").path) ? nil : "the Dock tile plug-in"].compactMap { $0 }
        return missing.isEmpty ? (.ok, "both in cl_audit.app") : (.failed, "cl_audit.app lacks \(missing.joined(separator: " and ")): install it again")
    }

    private var iconApps: Found {
        let there = Set(mac.iconApps().map(\.id)), wanted = list.filter(\.runs.dockIcon)
        var bad: [Found] = wanted.filter { !there.contains($0.id) }.map { (.warning, "\(quoted($0)) has none: cl_audit makes it at its next start") }
        let extra = there.subtracting(wanted.map(\.id)).count
        if extra > 0 { bad.append((.note, "\(extra) that no profile wants")) }
        if bad.isEmpty, wanted.isEmpty { return (.note, "no profile has one") }
        return said(bad, fine: "\(Self.count(wanted.count, "profile")), each with its own", none: "no profile has one")
    }

    private var drawn: Found {
        let wanted = list.filter(\.runs.dockIcon), now = mac.clock(), n = wanted.filter { DockTile.drawn($0.id, now: now) }.count
        return wanted.isEmpty ? (.note, "no profile has one") : (.ok, "\(n) of \(wanted.count) now")
    }

    // MARK: other tools

    /// The Codex and Antigravity profiles from what is kept (tools.json, tool-status): no program is run and nothing is asked. A profile
    /// is named by its program alone, its folder only by where it is: no name, path, id or reading's own words leave with it.
    private var toolProfiles: Found {
        let store = ToolProfilesStore(baseFolder: Store.folder)
        let document: ToolProfilesDocument
        do { document = try store.load() } catch { return (.failed, "tools.json is there and can't be read") }
        guard !document.profiles.isEmpty else { return (.note, "no profile of another program") }
        var seen: [String: Int] = [:]
        let found: [Found] = document.profiles.map { t in
            let program = t.provider.isKnown ? t.provider.displayName : "A program this version doesn't know"
            seen[program, default: 0] += 1
            let who = seen[program] == 1 ? program : "\(program) \(seen[program] ?? 0)"
            var said = [t.enabled ? "on" : "off", toolFolder(t)], status = Doctor.Status.ok
            if !t.capabilities.supportsProbing { return (.note, "\(who): \(said.joined(separator: ", ")), not read by this version") }
            if t.capabilities.requiresOptIn { said.append(t.probeConsent ? "agy allowed" : "agy not allowed") }
            let record: ToolStatusRecord?
            do { record = try store.loadStatus(for: t.id) } catch { return (.warning, "\(who): \(said.joined(separator: ", ")), its reading can't be read") }
            if let at = record?.updatedAt { said.append("last read \(AccountBook.ago(at, now: mac.clock()))") }
            else { said.append("never read") }
            if !t.canProbe { status = .note }
            else if record?.state == "error" { said.append("the last try failed"); status = .warning }
            else if record?.updatedAt == nil { status = .note }
            return (status, "\(who): \(said.joined(separator: ", "))")
        }
        let worst = Doctor.Status.allCases.last { s in found.contains { $0.0 == s } } ?? .ok
        return (worst, found.map(\.1).joined(separator: "; "))
    }

    private func toolFolder(_ t: ToolProfileEntry) -> String {
        let folder = t.provider == .antigravity ? ToolMigrationPlanner.antigravityHome(t.folder) : t.folder
        if folder.isEmpty { return "no folder" }
        if folder == NewToolDraft.usualFolder(t.provider, home: mac.home) { return "its usual folder" }
        return folder.hasPrefix(mac.home + "/") ? "another folder in your home" : "a folder outside your home"
    }

    // MARK: words

    static func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }

    /// The findings of several profiles as one: the worst, and each said. None: `fine`, or `none` with no profile at all.
    private func said(_ bad: [Found], fine: String, none: String) -> Found {
        guard !bad.isEmpty else { return list.isEmpty ? (.note, none) : (.ok, fine) }
        return (Doctor.Status.allCases.last { s in bad.contains { $0.0 == s } } ?? .ok, bad.map(\.1).joined(separator: "; "))
    }

    /// A profile's name in a sentence: on one line, and an address in it hidden like any other.
    private func quoted(_ e: AccountEntry) -> String { "“\(Self.plain(AddressSettings.words(e.name, blur: mac.hidesAddresses)))”" }
    private static func plain(_ s: String) -> String { s.components(separatedBy: .controlCharacters.union(.newlines)).filter { !$0.isEmpty }.joined(separator: " ") }

    // MARK: what leaves with it

    /// Takes out what the kit's redactor does (addresses, ids, keys, home folders, the user's short name), and everything that names a person or
    /// a profile here: the profiles' names, ids and labels, their accounts' addresses and ids, the organisations, the person's full name.
    var redactor: Redactor {
        var names = [NSFullUserName()]
        for e in list {
            names += [e.name, e.id, e.label]
            for s in ([e.seat] + e.standby.map(\.seat)).compactMap({ $0 }) { names += [s.account, s.organization, s.email, s.email.map(Self.local)].compactMap { $0 } }
            for s in e.standby { names += [s.email, Self.local(s.email)] }
            if let r = ClaudeFiles.record(at: Account(e).authFolder.recordPath) { names += [r.accountUuid, r.organizationUuid, r.organizationName, r.emailAddress, r.emailAddress.map(Self.local)].compactMap { $0 } }
        }
        return Self.redactor(home: mac.home, names: names)
    }

    /// "ann.lee" of "ann.lee@example.com".
    private static func local(_ address: String) -> String { String(address.prefix { $0 != "@" }) }

    static func redactor(home: String, user: String = NSUserName(), names: [String]) -> Redactor {
        // The kit takes keys, addresses and ids out before it looks for names, and a name of one letter it leaves alone. So each name is
        // given as it is, in the quotes the report puts it in, and as both read once such a thing in them was taken out ("Ann <address>").
        let first = Redactor(home: home, user: "", names: [])
        let forms = names.map(plain).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .flatMap { [$0, "“\($0)”"] }.flatMap { [$0, first.redact($0)] }
        // (what is nothing but a placeholder names nobody)
        let bare: Set<String> = ["<key>", "<address>", "<id>", "<name>", "~", "“<key>”", "“<address>”", "“<id>”", "“~”"]
        return Redactor(home: home, user: user, names: Array(Set(forms).subtracting(bare)))
    }
}

// MARK: - the sheet

/// Shows the sheet over the Settings page.
@preconcurrency @MainActor
final class DiagnosticsUI: ObservableObject {
    static let shared = DiagnosticsUI()
    @Published var show = false
}

/// What the sheet shows, for as long as it is open.
@preconcurrency @MainActor
final class DiagnosticsRun: ObservableObject {
    @Published private(set) var report: Doctor.Report?
    @Published private(set) var running = false
    /// Why the file wasn't saved.
    @Published private(set) var problem: String?
    private var redactor: Redactor?
    private let mac: @MainActor () -> Diagnostics.Mac

    /// The last look begun, cancelled when the sheet is let go of.
    private(set) var looking: Task<Void, Never>?

    init(mac: @escaping @MainActor () -> Diagnostics.Mac = { Diagnostics.Mac() }) { self.mac = mac }
    deinit { looking?.cancel() }

    func start() {
        guard !running else { return }
        running = true; problem = nil
        let mac = mac()
        looking = Task { [weak self] in
            let found = await Diagnostics.examine(mac)
            guard let self else { return }
            report = found.report; redactor = found.redactor; running = false
        }
    }

    /// The report as it may be sent; nil before there is one.
    var text: String? { report.flatMap { r in redactor.map { r.export($0) } } }
    func json() throws -> Data? { try report.flatMap { r in try redactor.map { try r.exportJSON($0) } } }

    func copy(to board: NSPasteboard = .general) -> Bool {
        guard let text else { return false }
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    /// Asks where, then writes the JSON there.
    func export() {
        guard report != nil else { return }
        let day = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "cl_audit-diagnostics-\(day).json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.title = "Export diagnostics"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        save(to: url)
    }

    func save(to url: URL) {
        do { try json()?.write(to: url, options: .atomic); problem = nil } catch { problem = "The file couldn't be saved: \(PlainWords.why(error))." }
    }
}

extension DoctorView {
    init(run: @autoclosure @escaping () -> DiagnosticsRun = DiagnosticsRun()) {
        func of(_ o: LiveOwner) -> DiagnosticsRun { o.object as! DiagnosticsRun }
        self.init(owner: LiveOwner(run()), value: { DoctorValue(of($0)) }, actions: { o in
            DoctorActions(run: { of(o).start() }, copy: { of(o).copy() }, export: { of(o).export() }, close: { DiagnosticsUI.shared.show = false })
        }, face: FacePrefs.shared.face)
    }
}

extension DoctorValue {
    @preconcurrency @MainActor init(_ run: DiagnosticsRun) {
        self.init(sections: (run.report?.sections ?? []).map { s in
            Section(title: s.title, findings: s.findings.map { Finding(name: $0.name, status: DoctorStatus($0.status), detail: $0.detail) })
        }, checked: run.report.map { StripState.time($0.madeAt) }, running: run.running, problem: run.problem)
    }
}

extension DoctorStatus {
    init(_ s: Doctor.Status) {
        switch s {
        case .ok: self = .ok
        case .note: self = .note
        case .warning: self = .warning
        case .failed: self = .failed
        }
    }
}
