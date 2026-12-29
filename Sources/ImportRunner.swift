// ImportPage: Settings ▸ a profile ▸ Sessions ▸ Import… An export (SessionsExport.swift) read back in, as a restore
// (SessionsImport.swift checks and unpacks it; SessionsRestore.swift writes). The page is a sibling of the Restore page:
//
//   Choose       no file yet: Choose… (an Open panel for a .zip or .dmg), Into
//   Password     an encrypted disk image asks for its password (typed into a secure field, handed to hdiutil on stdin)
//   Reading      the file is checked and unpacked (nothing is written into a profile)
//   Refused      the whole import is refused, and says why: nothing written
//   Preview      nothing written yet · nothing is ever overwritten: From, What happens, Stays as it is; "Close and import N"
//   then         the Restore page's own steps take over (Importing ●, Imported, Undo this import)
//
// The file is unpacked as a backup of the target profile first (kind "imported", in General ▸ Backups' place), then
// restored from: the same rules as Restore, the same receipt, the same Undo.

import AppKit
import audit_ui
import CLUI
import Combine
import os
import UniformTypeIdentifiers

/// After an import took (or Undo put back) cl_audit's settings: the window's own copies read them again, so the page shows them at once.
/// Only cl_audit's own preferences (a check keeps its settings in memory, and nothing here runs then).
enum MoveLive {
    @preconcurrency @MainActor static func reload() {
        guard let d = SessionsMove.prefs as? UserDefaults, d === UserDefaults.standard else { return }
        FacePrefs.shared.face = Face(rawValue: d.string(forKey: "face") ?? "") ?? .std
        AddressSettings.takeStored()        // the setting as stored now, also after Undo took its key away (through the store: it tells the other processes)
        let dash = DashboardPrefs.shared
        dash.cardStyle = PanelDesign(rawValue: d.string(forKey: "dashboardCardStyle") ?? "") ?? .segments
        dash.timeGone = DashboardPrefs.storedTimeGone(d)
        dash.profileBadgeStyle = DashboardPrefs.storedProfileBadgeStyle(d)
        dash.range = StatsRange(rawValue: d.string(forKey: "dashboardRange") ?? "") ?? .week
        dash.showHeatmap = d.object(forKey: "dashboardShowHeatmap") as? Bool ?? true
        dash.showTokens = d.object(forKey: "dashboardShowTokens") as? Bool ?? true
        dash.showShares = d.object(forKey: "dashboardShowShares") as? Bool ?? true
        if dash.history != (d.object(forKey: DashboardPrefs.historyKey) as? Bool ?? true) { dash.history = d.object(forKey: DashboardPrefs.historyKey) as? Bool ?? true }
        let icon = AppIconPrefs.shared
        icon.style = AppIconStyle(rawValue: d.string(forKey: "appIconStyle") ?? "") ?? .standard
        icon.look = PanelLook(plate: PanelPlate(rawValue: d.string(forKey: "appIconPanelPlate") ?? "") ?? .grey, display: PanelDisplay(rawValue: d.string(forKey: "appIconPanelDisplay") ?? "") ?? .cyan,
                              keys: PanelKeys(rawValue: d.string(forKey: "appIconPanelKeys") ?? "") ?? .classic, slot: PanelSlot(rawValue: d.string(forKey: "appIconPanelSlot") ?? "") ?? .lit)
        BackupPrefs.shared.reload()
    }
}

/// What an import asks of the window it runs in, and tells it (SettingsModel): a restore's, and the Restore page that takes over.
@preconcurrency @MainActor
protocol ImportHost: RestoreHost {
    /// The profiles file changed: the window's list takes it in.
    func takeInOutsideChanges()
    /// Which backup the Restore page is about.
    var restoring: RestoreKey? { get set }
    func restoreRunner(_ k: RestoreKey) -> RestoreRunner
}

/// (On the main actor: the work runs on queues of its own with values alone, and asks only `cancelled` back from there.)
@preconcurrency @MainActor
final class ImportRunner: ObservableObject {
    enum Phase: Equatable {
        case choose
        case password(String?)                  // asks for the image's password (and why again)
        case opening(String)
        case refused(String)
        case ready
        case running(RestoreKey)                // closed and importing: the Restore page's steps
    }

    let profile: String
    private weak var model: (any ImportHost)?
    @Published private(set) var phase: Phase = .choose
    @Published private(set) var file: URL?
    /// Counts the files chosen, the same one chosen again too: what was typed for the one before is no longer about this one.
    @Published private(set) var selection = 0
    @Published var password = ""
    @Published private(set) var into: String
    @Published private(set) var partIndex = 0
    @Published private(set) var opened: SessionsImport.Opened?
    @Published private(set) var staged: SessionsImport.Staged?
    /// Counts the staged backup against the target (a RestoreRunner that is only looked at; it never starts).
    @Published private(set) var counting: RestoreRunner? {
        // (the page shows its counts too: told when they come in)
        didSet { countingChanges = counting?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() } }
    }
    private var countingChanges: AnyCancellable?
    @Published private(set) var note: String?
    @Published private(set) var addMemory = false
    @Published private(set) var addSetup = false
    @Published private(set) var addConfig = false
    @Published private(set) var addTasks = false
    /// cl_audit's own profiles and settings in the file (SessionsMove.swift): what making them would do here; nil: none in the file.
    @Published private(set) var movePlan: SessionsMove.Plan?
    /// The profiles that aren't here are made (the default: nothing that is here changes, nothing runs, Undo takes them back) …
    @Published var makeProfiles = true
    /// … and this Mac's settings stay unless the person takes the file's.
    @Published var takeSettings = false
    /// What making them did (its receipt), for the page and the done page's steps.
    @Published private(set) var moved: SessionsMove.Receipt?
    @Published private(set) var moveNote: String?
    /// The folders picked on this Mac for sessions whose folder isn't here (session id → folder): re-pointed right after the import.
    @Published private(set) var picks: [String: String] = [:]
    /// A move's code checklist (code.json): what to clone, and what the old Mac hadn't pushed or committed. Kept for the page after the
    /// import starts; nil: none in the file.
    @Published private(set) var checklist: CodeChecklist.File?
    private var frozen = false
    /// Stop reading the file: set here, asked by the reading's thread.
    private nonisolated let cancelFlag = OSAllocatedUnfairLock(initialState: false)
    private var generation = 0

    init(profile: String, model: any ImportHost) {
        self.profile = profile; into = profile; self.model = model
    }

    var intoEntry: AccountEntry? { model?.accounts.first { $0.id == into } }
    var profiles: [AccountEntry] { model?.accounts ?? [] }
    var isRunning: Bool { if case .running = phase { return true }; return false }
    var isOpening: Bool { if case .opening = phase { return true }; return false }

    /// "cl_audit Work 2026-10-30.zip · made on another Mac · 30 Oct 18:40"
    var fileWords: String? {
        guard let f = file else { return nil }
        guard let o = opened else { return f.lastPathComponent }
        return f.lastPathComponent + " · made " + (o.sameMac ? "on this Mac" : "on another Mac") + " · " + SessionsBackup.dateWords(o.export.created)
    }

    private nonisolated func cancelled() -> Bool { cancelFlag.withLock { $0 } }
    private func isCurrent(_ g: Int) -> Bool { generation == g }

    // MARK: choosing the file

    func chooseFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.zip, UTType(filenameExtension: "dmg") ?? .diskImage]
        p.canChooseDirectories = false; p.allowsMultipleSelection = false
        p.title = "Import sessions"; p.prompt = "Choose"
        if let last = ExportPrefs.folder, FileManager.default.fileExists(atPath: last) { p.directoryURL = URL(fileURLWithPath: last) }
        guard p.runModal() == .OK, let url = p.url else { return }
        setFile(url)
    }

    func setFile(_ url: URL) {
        discardWork()
        selection += 1
        file = url; password = ""; note = nil
        if url.pathExtension.lowercased() == "dmg" { phase = .password(nil) } else { open() }
    }

    /// Reads, checks and unpacks the file; the first part is made a backup of the target and counted.
    func open() {
        defer { password = "" }                         // emptied however this ends: handed over, or no file to open
        guard let url = file else { return }
        let pw = password.isEmpty ? nil : password
        cancelFlag.withLock { $0 = false }
        generation += 1
        let g = generation
        phase = .opening("reading the file")
        let target = into
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try SessionsImport.open(url, password: pw, cancel: { self?.cancelled() ?? true },
                                                          progress: { s in DispatchQueue.main.async { if self?.isOpening == true { self?.phase = .opening(s) } } }) }
            switch result {
            case .failure(let err):
                DispatchQueue.main.async { self?.failed(PlainWords.why(err), g) }
            case .success(let o):
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(g) else { SessionsImport.discard(o.work); return }
                    // the part the target's name matches, else the first
                    let name = self.intoEntry?.name
                    self.opened = o; self.partIndex = o.parts.firstIndex { $0.profile == target } ?? o.parts.firstIndex { $0.name == name } ?? 0
                    self.checklist = o.checklist
                    // a move's project memory belongs to the sessions it carries: its row starts on (Add them); every other file keeps it off
                    if o.move { self.addMemory = true }
                    // cl_audit's own profiles in the file (a move): what an import would make here. Into stays the person's choice (the page
                    // only suggests the part's own profile); a file whose accounts are fingerprints starts with its profiles left out
                    if let f = o.app {
                        let plan = SessionsMove.plan(f, accounts: self.profiles)
                        self.movePlan = plan
                        self.makeProfiles = !plan.fingerprinted
                    }
                    self.stage()
                }
            }
        }
    }

    private func failed(_ why: String, _ g: Int) {
        guard isCurrent(g) else { return }
        if why == "password needed" { phase = .password(nil); return }
        if why.contains("password isn't right") { phase = .password(why); return }
        if why == "Stopped." { phase = file?.pathExtension.lowercased() == "dmg" ? .password(nil) : .choose; file = nil; return }
        phase = .refused(why)
    }

    func cancelOpening() { cancelFlag.withLock { $0 = true } }

    // MARK: the staged backup, counted

    /// The opened file's chosen part becomes a backup of `into`, and is counted against it.
    private func stage() {
        guard let o = opened, partIndex < o.parts.count, let e = intoEntry else { return }
        phase = .opening("making it a backup of \(e.name)")
        let part = o.parts[partIndex], target = into, g = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try SessionsImport.materialize(o, part: part, target: target, cancel: { self?.cancelled() ?? true }) }
            DispatchQueue.main.async {
                guard let self, self.isCurrent(g) else { return }
                switch result {
                case .failure(let err): self.phase = .refused(PlainWords.why(err))
                case .success(let s): self.staged = s; self.recount()
                }
            }
        }
    }

    private func recount() {
        // (only for the profile Into shows: while a retarget to another one runs, its own recount comes when it lands)
        guard let s = staged, s.target == into, let model else { return }
        let key = RestoreKey(profile: s.target, backup: s.id, place: s.stage.path, addMemory: addMemory, addSetup: addSetup, addConfig: addConfig, addTasks: addTasks,
                             repoint: picks, side: sideKinds)
        let r = RestoreRunner(key: key, model: model)
        r.onPick = { [weak self] session, folder in
            if let folder { self?.picks[session] = folder } else { self?.picks.removeValue(forKey: session) }
        }
        counting = r
        phase = .ready
        r.refresh()
    }

    /// Memory files of a file from another Mac or profile: left out, or added (the preview is counted again).
    func setMemory(_ on: Bool) {
        guard on != addMemory else { return }
        addMemory = on
        recount()
    }

    /// Claude Code's setup in the file (CLAUDE.md, skills …): left out, or the missing ones added (the preview is counted again).
    func setSetup(_ on: Bool) {
        guard on != addSetup else { return }
        addSetup = on
        recount()
    }

    /// The window's MCP settings in the file: left out, or added where the profile has none (the preview is counted again).
    func setConfig(_ on: Bool) {
        guard on != addConfig else { return }
        addConfig = on
        recount()
    }

    /// The file's scheduled tasks: left out, or added paused (the preview is counted again).
    func setTasks(_ on: Bool) {
        guard on != addTasks else { return }
        addTasks = on
        recount()
    }

    /// A move's side files (task lists, plans, prompt history, trust, MCP servers, Rewind): which kinds go in (the preview is counted again).
    /// nil: as a move starts (every kind the file carries, the MCP servers left out).
    @Published private(set) var sideKinds: SideFiles.Kinds?
    func setSide(_ k: SideFiles.Kinds) {
        guard k != (counting?.sideKinds ?? sideKinds) else { return }
        sideKinds = k
        recount()
    }

    /// Into another profile: the staged backup becomes that profile's.
    func setInto(_ id: String) {
        guard id != into else { return }
        into = id
        guard let s = staged else { return }
        counting = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try SessionsImport.retarget(s, to: id) }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let err): self.phase = .refused(PlainWords.why(err))
                case .success(let n): self.staged = n; self.recount()
                }
            }
        }
    }

    /// Another profile in the file (an export of all profiles).
    func setPart(_ i: Int) {
        guard let o = opened, i != partIndex, i < o.parts.count else { return }
        if let s = staged { try? FileManager.default.removeItem(at: s.stage.appendingPathComponent(s.target)) }
        staged = nil; counting = nil; partIndex = i
        generation += 1                                       // what the old part's staging was still doing is no longer current
        stage()
    }

    // MARK: cl_audit's own profiles and settings (a move)

    /// Makes the profiles that aren't here (and takes the file's settings, when chosen): a step of its own, before the sessions, so the
    /// part's own profile is there to count them against. Writes only cl_audit's profiles file, the made profiles' empty folders and the
    /// settings; never the Dock, never an app, never a sign-in. Its receipt lets Undo take exactly that back.
    func applyMove() {
        guard !moveBusy, let o = opened, let plan = movePlan, !plan.isEmpty, moved == nil || moved?.undone != nil else { return }
        let create = makeProfiles, take = takeSettings
        var p = plan
        if !create { p.create = [] }
        guard !p.create.isEmpty || (take && !p.takeable.isEmpty) else { return }
        moveNote = nil
        moveBusy = true                                       // a second press while this runs does nothing: one run, one receipt
        let file = o.fileName
        DispatchQueue.global(qos: .userInitiated).async { [weak self, p] in
            let result = Result { try SessionsMove.apply(p, takeSettings: take, file: file) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.moveBusy = false
                switch result {
                case .failure(let err): self.moveNote = PlainWords.why(err)
                case .success(let r):
                    self.moved = r
                    if !r.problems.isEmpty { self.moveNote = PlainWords.stored(r.problems.prefix(3)) }
                    if !r.settings.isEmpty { MoveLive.reload() }
                    self.followMove()
                }
            }
        }
    }

    /// Undo for the profiles and settings: the profiles it made (unchanged since, their sessions' import undone first) and their empty
    /// folders go, the settings it took are put back.
    func undoMove() {
        guard !moveBusy, let r = moved, r.undone == nil else { return }
        moveNote = nil
        moveBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try SessionsMove.undo(r.id) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.moveBusy = false
                switch result {
                case .failure(let err): self.moveNote = PlainWords.why(err)
                case .success(let u):
                    self.moved = u
                    if !u.left.isEmpty { self.moveNote = "Left as it is: " + u.left.prefix(3).joined(separator: "; ") + "." }
                    if !u.settings.isEmpty { MoveLive.reload() }
                    self.followMove()
                    // the profile it imported into was one it made, and is gone now: the page starts over
                    if self.intoEntry == nil { self.phase = .choose; self.into = self.profile; self.file = nil }
                }
            }
        }
    }

    /// The profiles file changed: the window's list takes it in and the plan is counted again. Into stays as the person chose it (unless
    /// that profile was taken back); the part's own profile is only suggested (`suggestedInto`).
    private func followMove() {
        model?.takeInOutsideChanges()
        guard let f = opened?.app else { return }
        movePlan = SessionsMove.plan(f, accounts: profiles)
        if !profiles.contains(where: { $0.id == into }) { setInto(profile) } else { recount() }
    }

    /// Make or take back is running: its key does nothing until it ends.
    @Published private(set) var moveBusy = false

    /// The file's own profile for the part chosen, when it is here and isn't Into: the page offers it ("Into Studio"), never sets it.
    var suggestedInto: AccountEntry? {
        guard let o = opened, partIndex < o.parts.count, let id = movePlan?.profile(forPart: o.parts[partIndex].dir), id != into else { return nil }
        return profiles.first { $0.id == id }
    }

    /// A move file whose profiles aren't made yet (and are to be): Close and import waits, or the part would go into a profile that isn't
    /// its own. Making them, or picking Leave them out, lets it go.
    var waitsForProfiles: Bool {
        guard let p = movePlan, !p.create.isEmpty, makeProfiles else { return false }
        return moved == nil || moved?.undone != nil
    }

    /// The made profiles (still made), for the done page.
    var madeProfiles: [SessionsMove.Made] { moved.map { r in r.undone == nil ? r.made.filter(\.written) : [] } ?? [] }

    func refresh() { counting?.refresh() }

    // MARK: Close and import

    var plan: SessionsRestore.Plan? { counting?.plan }
    var notYet: RestoreRunner.NotYet? { counting?.notYet }
    var sessionCount: Int { plan?.transcripts.count ?? 0 }
    var entryCount: Int { plan?.entries.count ?? 0 }
    /// "25 sessions · 12 entries" (the noun that is not zero): sessions and entries are never counted together as "sessions".
    var countWords: String? { ImportWords.counts(sessions: sessionCount, entries: entryCount) }
    var canImport: Bool {
        // (the staged backup, and the plan counted from it, must be for the profile Into shows: never the one before a retarget)
        guard phase == .ready, let s = staged, s.target == into, counting?.key.profile == into, let p = counting?.plan, p.refusal == nil, counting?.notYet == nil,
              !waitsForProfiles else { return false }
        return p.count > 0
    }

    /// The staged backup moves into the backups place and the Restore page's steps take over, starting at once.
    func commit() {
        guard canImport, let s = staged, let model else { return }
        do {
            let b = try SessionsImport.commit(s)
            // (only the picks for sessions this import adds: the preview let go of the others)
            let keep = counting?.picks ?? picks
            let key = RestoreKey(profile: b.profile, backup: b.id, place: b.place.path, addMemory: addMemory, addSetup: addSetup, addConfig: addConfig, addTasks: addTasks,
                                 repoint: keep, side: counting?.sidePlan == nil ? nil : (counting?.sideKinds ?? sideKinds))
            if let o = opened { SessionsImport.discard(o.work) }
            opened = nil; staged = nil; counting = nil
            phase = .running(key)
            model.restoring = key
            model.restoreRunner(key).importNow()
        } catch {
            note = PlainWords.why(error)
        }
    }

    // MARK: letting go

    private func discardWork() {
        if let o = opened { SessionsImport.discard(o.work) }
        opened = nil; staged = nil; counting = nil
        addMemory = false                               // "Add them" was a choice about that file; the next one starts with them left out
        addSetup = false
        addConfig = false; addTasks = false
        movePlan = nil; makeProfiles = true; takeSettings = false; moved = nil; moveNote = nil; moveBusy = false
        picks = [:]; checklist = nil
        sideKinds = nil
    }

    /// cl_audit is quitting: the password goes and what is being opened is told to stop. Nothing is removed here (a big tree on the
    /// main thread would hold the quit): SessionsImport.shutDown takes the work folders away off the main thread, for two seconds
    /// at most, and the next launch's sweep takes what is left.
    func quit() {
        password = ""
        if isRunning { return }
        cancelOpening()
    }

    /// The page is left: what was unpacked for the preview goes (an import under way goes on).
    func leave() {
        password = ""                                   // no password stays in a runner that is kept for later
        if isRunning { return }
        cancelOpening()
        generation += 1
        discardWork()
        if phase != .choose { phase = .choose }
        file = nil; note = nil
    }

    /// Renders only: the page as it looks at a step.
    func preview(_ p: Phase, file f: URL? = nil, opened o: SessionsImport.Opened? = nil, staged s: SessionsImport.Staged? = nil, counting c: RestoreRunner? = nil,
                 moved m: SessionsMove.Receipt? = nil, checklist cl: CodeChecklist.File? = nil) {
        if let m { moved = m }
        if let cl { checklist = cl } else if let o, o.checklist != nil { checklist = o.checklist }
        frozen = true
        phase = p; file = f ?? file; opened = o ?? opened; staged = s ?? staged; counting = c ?? counting
    }
}
