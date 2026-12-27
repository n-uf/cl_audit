// ExportPage: Settings ▸ a profile ▸ Sessions ▸ Export… A profile's sessions as one file, for another Mac or for keeping
// (SessionsExport.swift makes it). A sibling of the Restore page, with the same line at the top and the same keys.
//
//   Preview      nothing written yet: What (from, Claude Code, Claude window), Keys found (and what to do with them, and the
//                password), Preview (per project folder), the file's name, Cancel and "Export 305 sessions · ≈ 5.5 GB"
//   Exporting    what it is doing and how far; Stop
//   Exported     the file's name and size, Show in Finder, Back to Main's settings
//
// The Save panel asks where; the password is typed into a secure field here, handed to hdiutil on its stdin and cleared
// the moment the export starts. It is never stored or shown again.

import AppKit
import Combine
import UniformTypeIdentifiers

/// What an export asks of the window it runs in, and tells it (SettingsModel).
protocol ExportHost: AnyObject {
    var accounts: [AccountEntry] { get }
    /// What the profiles' backups and restores show is looked at again.
    func forgetRestore()
}

/// One Export page's state. Counting (what there is, which sessions hold keys) happens off the main thread when the page opens
/// and when "From" changes; nothing is written until the key is pressed and the Save panel says where.
final class ExportRunner: ObservableObject {
    enum Source: Hashable {
        case now
        case backup(id: String, place: String?)         // a backup of the profile (place: where a receipt names it, nil: General ▸ Backups')
        case all                                        // every profile, as it is now
    }
    enum Container: Equatable { case zip, image }
    enum Phase: Equatable {
        case preview
        case working(String, Double)
        case done(SessionsExport.Outcome)
        case failed(String)
    }

    let profile: String
    private weak var model: (any ExportHost)?
    @Published var source: Source = .now { didSet { if source != oldValue { refresh() } } }
    @Published var keys: SessionsExport.Keys = .leaveOut { didSet { if keys != oldValue { refreshSide() } } }
    /// Claude Code's setup (CLAUDE.md, skills, agents, commands …) goes in: on by default.
    @Published var setup = true
    /// cl_audit's own profiles and settings go in (SessionsMove.swift; the encrypted image only): off by default, on in the Move preset.
    @Published var profiles = false
    /// A move to another Mac: the real account ids and addresses stay (no fingerprints), so the new Mac puts the Code-tab entries and
    /// tasks back in each account's folder. Only ever the encrypted image: the zip choice is off while it is on.
    @Published var move = false { didSet { if move { container = .image }; if move != oldValue { refreshCode(); refreshSide() } } }
    /// A move's side files (SessionsSide.swift): task lists, plans, prompt history, trust go in; Rewind's backups only when included
    /// (they can be hundreds of MB).
    @Published var rewind = false { didSet { if rewind != oldValue { refreshSide() } } }
    var sideKinds: SideFiles.Kinds { var k = SideFiles.Kinds.movePreset; k.rewind = rewind; return k }
    /// What they come to now (read-only), with the keys found in them; nil while counting or outside a move.
    @Published private(set) var side: SideFiles.Preview?
    @Published private(set) var sideCounting = false
    private var sideGeneration = 0
    /// A move's code checklist as read now (CodeChecklist.swift): the page warns from it before the export; the export reads it again.
    @Published private(set) var code: CodeChecklist.File?
    @Published private(set) var codeCounting = false
    private var codeGeneration = 0
    @Published var container: Container = .zip
    @Published var password = ""
    @Published var again = ""
    @Published private(set) var phase: Phase = .preview
    /// One per profile exported: nil while counting.
    @Published private(set) var previews: [SessionsExport.Preview]?
    @Published private(set) var scanned: Int64 = 0
    @Published private(set) var backups: [(m: SessionsBackup.Manifest, place: String?)] = []
    @Published private(set) var note: String?
    private var generation = 0
    private let lock = NSLock()
    private var stopFlag = false
    private var frozen = false

    init(profile: String, model: any ExportHost) {
        self.profile = profile; self.model = model
        reloadBackups()
    }

    var entry: AccountEntry? { model?.accounts.first { $0.id == profile } }

    // MARK: what is exported from

    func reloadBackups() {
        guard let e = entry else { return }
        let here = SessionsBackup.list(profile: e.id).map { (m: $0, place: String?.none) }
        let more = SessionsBackup.elsewhere(profile: e.id).map { (m: $0.manifest, place: String?.some($0.place)) }
        backups = (here + more).sorted { $0.m.created > $1.m.created }
    }

    private func part(of e: AccountEntry) -> SessionsExport.Part {
        let emails = ([e.seat?.email] + e.standby.map { $0.seat?.email ?? $0.email }).compactMap { $0 }.filter { !$0.isEmpty }
        return SessionsExport.Part(profile: e.id, name: e.name.isEmpty ? e.id : e.name, source: SessionsBackup.Source(e), emails: emails,
                                   windowOpen: e.claudeWindow && ClaudeWindow.isOpen(Account(e)), windowClosed: { !ClaudeWindow.isOpen(Account(e)) })
    }

    /// The profiles and where each is exported from, for the current choice.
    func parts() -> [SessionsExport.Part] {
        guard let m = model, let e = entry else { return [] }
        switch source {
        case .now: return [part(of: e)]
        case .all: return m.accounts.map(part(of:))
        case .backup(let id, let place):
            var p = part(of: e)
            p.source = nil
            p.backup = SessionsRestore.Backup(profile: e.id, id: id, place: place.map { URL(fileURLWithPath: $0) } ?? BackupPrefs.placeURL)
            p.windowOpen = false
            return [p]
        }
    }

    // MARK: counting (read-only), off the main thread

    func refresh() {
        guard !frozen else { return }
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        previews = nil; scanned = 0; note = nil
        let list = parts()
        let current: () -> Bool = { [weak self] in
            guard let self else { return true }
            self.lock.lock(); defer { self.lock.unlock() }
            return self.generation != mine
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var out: [SessionsExport.Preview] = []
            var bytes: Int64 = 0
            var lastTell = Date.distantPast
            for p in list {
                guard let pv = SessionsExport.preview(p, cancel: current, progress: { n in
                    bytes += n
                    if Date().timeIntervalSince(lastTell) > 0.3 { lastTell = Date(); let b = bytes; DispatchQueue.main.async { self?.scanned = b } }
                }) else { return }
                out.append(pv)
            }
            DispatchQueue.main.async {
                guard let self, !current() else { return }
                self.previews = out
                self.refreshCode()
                self.refreshSide()
            }
        }
    }

    /// The session folders of what is exported (absolute) and how many sessions ran in each, from the preview.
    var codeFolders: [String: Int] {
        var out: [String: Int] = [:]
        for pv in previews ?? [] { for p in pv.projects { if let c = p.cwd { out[c, default: 0] += p.sessions } } }
        return out
    }

    /// A move: the code checklist read now with read-only git, off the main thread (nothing for an export that isn't a move).
    func refreshCode() {
        guard !frozen else { return }
        // (each call, and leaving the page, stops a reading under way)
        lock.lock(); codeGeneration += 1; let mine = codeGeneration; lock.unlock()
        guard move, previews != nil else { code = nil; codeCounting = false; return }
        let folders = codeFolders
        codeCounting = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // (stopped as soon as the page counts again, the move is turned off or the page is left)
            let f = CodeChecklist.gather(folders, git: CodeChecklist.gitPath(), cancel: { [weak self] in
                guard let self else { return true }
                self.lock.lock(); defer { self.lock.unlock() }
                return self.codeGeneration != mine
            })
            DispatchQueue.main.async {
                guard let self else { return }
                self.lock.lock(); let same = self.codeGeneration == mine; self.lock.unlock()
                guard same, self.move else { return }
                self.code = f; self.codeCounting = false
            }
        }
    }

    /// A move: the side files counted and key-scanned now, off the main thread (each profile exported as it is now; a backup keeps none).
    func refreshSide() {
        guard !frozen else { return }
        lock.lock(); sideGeneration += 1; let mine = sideGeneration; lock.unlock()
        guard move else { side = nil; sideCounting = false; return }
        let sources = parts().compactMap(\.source)
        let kinds = sideKinds, keys = keys
        sideCounting = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let current: () -> Bool = { [weak self] in
                guard let self else { return true }
                self.lock.lock(); defer { self.lock.unlock() }
                return self.sideGeneration != mine
            }
            var total = SideFiles.Preview()
            total.rewindCarried = kinds.rewind
            for (i, s) in sources.enumerated() {
                var refs = SideFiles.sessions(codeDir: s.codeDir)
                let titles = s.dataDir.isEmpty ? [:] : SideFiles.titles(windowDir: (s.dataDir as NSString).appendingPathComponent("claude-code-sessions"))
                for k in refs.indices { refs[k].title = titles[refs[k].id] }
                guard let g = SideFiles.gather(codeDir: s.codeDir, sessions: refs, kinds: kinds, keys: keys, dir: "p\(i + 1)", out: nil, cancel: current) else { return }
                total.add(g.preview)
            }
            DispatchQueue.main.async {
                guard let self, !current(), self.move else { return }
                self.side = total; self.sideCounting = false
            }
        }
    }

    /// The page is left: nothing is counted for it any more (an export under way goes on).
    func leave() {
        password = ""; again = ""                       // no password stays in a runner that is kept for later
        lock.lock(); generation += 1; codeGeneration += 1; sideGeneration += 1; lock.unlock()
    }

    // MARK: numbers for the words

    var total: SessionsExport.Preview? {
        guard let p = previews, !p.isEmpty else { return nil }
        if p.count == 1 { return p[0] }
        var t = SessionsExport.Preview(profile: "all", name: "All profiles")
        for x in p {
            t.sessions += x.sessions; t.transcriptBytes += x.transcriptBytes; t.entries += x.entries; t.tasks += x.tasks; t.windowBytes += x.windowBytes
            t.keyedSessions += x.keyedSessions; t.keyedBytes += x.keyedBytes; t.keyedFiles += x.keyedFiles; t.imageKeyedFiles += x.imageKeyedFiles; t.imageKeyedBytes += x.imageKeyedBytes; t.inUse += x.inUse; t.connections += x.connections; t.unreadable += x.unreadable; t.tooBig += x.tooBig; t.notEntries += x.notEntries; t.markersOrphan += x.markersOrphan; t.markersKeyed += x.markersKeyed
            t.windowLeftOut = t.windowLeftOut || x.windowLeftOut
            for (k, v) in x.keyKinds { t.keyKinds[k, default: 0] += v }
            t.setup.add(x.setup)
            t.config.add(x.config); t.tasksWithPrompt += x.tasksWithPrompt
        }
        return t
    }

    /// Keeping keys needs the encrypted image. (Setup's sensitive part, settings.json and its scripts, doesn't force it: a zip leaves it out.)
    var imageNeeded: Bool { keys == .keep && (total?.keyed ?? 0) > 0 }
    var usesImage: Bool { container == .image || imageNeeded }
    var passwordProblem: String? {
        guard usesImage else { return nil }
        if password.count < SessionsExport.minPasswordLength { return password.isEmpty ? "A password is needed." : "At least \(SessionsExport.minPasswordLength) characters." }
        if password != again { return "The two don't match." }
        return nil
    }
    var canExport: Bool {
        phase == .preview && previews != nil && passwordProblem == nil && (!move || usesImage)
            && (total?.sessionsIn(keys) ?? 0) + (total?.entries ?? 0) + (setup ? (total?.setup.units.count ?? 0) : 0) + (profiles && usesImage ? 1 : 0) > 0
    }

    /// Move to another Mac, in one click: every profile (when there are more than one), the encrypted image, Claude Code's setup, the
    /// window's MCP settings and scheduled tasks (an image carries them), cl_audit's profiles and settings, the real account ids. The
    /// keys choice stays as it is. Each row can still be changed afterwards (the zip only by turning the move off); a row the person had
    /// set otherwise and the preset changed is said on the page (`presetChanged`).
    func movePreset() {
        guard phase == .preview else { return }
        var changed: [String] = []
        let from: Source = (model?.accounts.count ?? 0) > 1 ? .all : { if case .backup = source { return .now }; return source }()
        if from != source { changed.append("From to \(from == .all ? "All profiles" : "the profile as it is now")") }
        if !setup { changed.append("Claude Code setup to Include them") }
        source = from
        move = true; container = .image; setup = true; profiles = true
        presetChanged = changed
    }
    /// The rows the Move preset set differently from what the person had chosen (said once, under the Move row).
    @Published var presetChanged: [String] = []

    /// The profiles exported (cl_audit's records of them), for cl_audit.json: those of the parts.
    func exportedEntries() -> [AccountEntry] {
        let ids = parts().map(\.profile)
        return (model?.accounts ?? []).filter { ids.contains($0.id) }
    }

    /// "cl_audit Main 2026-11-05"
    func rootName(now: Date = Date()) -> String {
        SessionsExport.rootName(for: source == .all ? (model?.accounts.map(\.name) ?? []) : [entry?.name ?? profile], now: now)
    }
    func fileName(now: Date = Date()) -> String { rootName(now: now) + (usesImage ? ".dmg" : ".zip") }

    var isWorking: Bool { if case .working = phase { return true }; return false }

    // MARK: going

    func stop() { lock.lock(); stopFlag = true; lock.unlock() }
    private var stopped: Bool { lock.lock(); defer { lock.unlock() }; return stopFlag }

    /// The Save panel, then the export.
    func start() {
        guard canExport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName()
        panel.allowedContentTypes = usesImage ? [UTType(filenameExtension: "dmg") ?? .diskImage] : [.zip]
        panel.canCreateDirectories = true
        panel.title = "Export sessions"
        panel.prompt = "Export"
        if let last = ExportPrefs.folder, FileManager.default.fileExists(atPath: last) { panel.directoryURL = URL(fileURLWithPath: last) }
        else { panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ExportPrefs.folder = url.deletingLastPathComponent().path
        run(to: url)
    }

    /// Makes the file at `url` (the panel has already asked about replacing one).
    func run(to url: URL) {
        let list = parts()
        guard !list.isEmpty else { return }
        let image = usesImage
        let pw = image ? password : nil
        var plan = SessionsExport.Job(parts: list, keys: keys, password: pw, destination: url, rootName: rootName())
        plan.setup = setup
        let everyProfile = model?.accounts ?? []
        plan.move = move && image
        if plan.move { plan.side = sideKinds }
        if profiles {
            // (each profile's part folder is p1, p2 … in the order of the parts, as the engine names them)
            let dirs = Dictionary(list.enumerated().map { ($1.profile, "p\($0 + 1)") }, uniquingKeysWith: { a, _ in a })
            plan.profiles = SessionsMove.make(exportedEntries(), parts: dirs, all: everyProfile, move: plan.move)
        }
        password = ""; again = ""                     // the secure fields are emptied the moment it starts; the job holds it until hdiutil has it
        lock.lock(); stopFlag = false; lock.unlock()
        phase = .working("starting", 0); note = nil
        let profiles = list.map(\.profile)
        let folders = plan.move ? codeFolders : [:]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var job = plan
            job.known = Identities.of(accounts: everyProfile)         // every profile's accounts, whichever are exported
            // a move: the code checklist read again now (read-only git), into the encrypted image only
            if job.move {
                // (Stop stops the reading too)
                let list = CodeChecklist.gather(folders, git: CodeChecklist.gitPath(), cancel: { self?.stopped ?? true })
                job.checklist = CodeChecklist.encode(list)
            }
            let result = Result { try SessionsExport.run(job, cancel: { self?.stopped ?? true }, progress: { what, f in
                DispatchQueue.main.async { if self?.isWorking == true { self?.phase = .working(what, f) } }
            }) }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let o):
                    for p in profiles { ExportPrefs.remember(profile: p, date: Date(), bytes: o.bytes) }
                    self.phase = .done(o)
                    self.model?.forgetRestore()
                case .failure(let err):
                    var why = PlainWords.why(err)
                    while why.hasSuffix(".") { why.removeLast() }
                    self.phase = why == "Stopped" ? .preview : .failed(why + ". Nothing was left behind.")
                    if why == "Stopped" { self.note = "Stopped. Nothing was left behind." }
                }
            }
        }
    }

    func tryAgain() { phase = .preview; note = nil; refresh() }

    /// Renders only: the page as it looks at a step.
    func preview(_ p: Phase, previews pv: [SessionsExport.Preview], code c: CodeChecklist.File? = nil, side sd: SideFiles.Preview? = nil) {
        if let sd { side = sd }
        frozen = true
        phase = p; previews = pv
        if let c { code = c }
    }
}
