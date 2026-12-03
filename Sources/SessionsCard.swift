// SessionsCard: Settings ▸ a profile ▸ Sessions (after the Claude Code card). What is kept here (Claude Code's
// transcripts, the Claude window's entries), how long Claude Code keeps its own, and the backups of the profile's
// sessions (SessionsBackup.swift): made by Back up now (up to 26.11.13 also by each switch that moved them), listed here,
// deleted here. A switch of 26.11.13 or earlier that stopped half way is said once, with where it left the sessions.
// Restore… opens the Restore page (RestorePage.swift): a preview first, nothing written until the key is pressed. Where
// backups go and how many are kept: General. Export… (ExportPage.swift) makes the sessions one file for another Mac or for
// keeping; Import… (ImportPage.swift) restores such a file, and Undo last import takes back what the last one added.

import AddressPrivacy
import AppKit
import cl_ui
import SwiftUI

struct SessionsCard: View {
    let entry: AccountEntry
    @ObservedObject var model: SettingsModel
    @ObservedObject private var prefs = BackupPrefs.shared
    @ObservedObject private var privacy = AddressPrivacy.shared    // (a backup's title names the account its switch went to: drawn again when Show emails changes)
    @Environment(\.face) private var face

    @State private var kept: SessionsBackup.Kept?                  // nil: still counting
    /// One row: a backup, and where it is when a receipt names it in another place than General ▸ Backups' (nil: there). A
    /// backup id can be in both places, so the row's identity is both.
    struct Listed: Identifiable, Equatable {
        var m: SessionsBackup.Manifest
        var place: String?
        var id: String { m.id + "@" + (place ?? "") }
    }
    @State private var backups: [Listed] = []
    @State private var boxHeights: [String: CGFloat] = [:]         // each backup box's measured height, by row id (the scroller's)
    @FocusState private var focusedBackup: String?                 // "<row id> restore" / "<row id> more": scrolled into view
    @State private var targets: [String: String] = [:]             // backup id → the account its switch went to, by address (shortened when drawn: `title`)
    /// A switch that stopped half way, not dismissed yet: said, with where its sessions are and Undo it.
    @State private var oldSwitch: SwitchReceipt?
    @State private var retention = Retention()                     // what Claude Code's clean-up does
    private var days: Int? { retention.menuDays }                  // nil: settings.json's own value can't be told (counted as 30)
    @State private var keepProblem: String?
    @State private var working = false
    @State private var problem: String?
    @State private var deleting: Listed?                           // Delete… asks first
    @State private var lastImport: SessionsRestore.Receipt?        // the last import that wasn't undone: Undo last import
    @State private var carriedImport = false                       // an import the default-profile move carried to the usual app
    @State private var exportWords = "Never exported. A file for another Mac or for keeping."
    /// Imported sessions whose folder isn't on this Mac, and the last re-point (Pick folder…, Undo).
    @StateObject private var repoint = RepointRunner()

    private var name: String { entry.name.isEmpty ? "This profile" : entry.name }
    private var source: SessionsBackup.Source { SessionsBackup.Source(entry) }
    /// The profile's Claude window is open: it rewrites its entries from memory, so a copy now could be half way.
    private var windowOpen: Bool { _ = model.tick; return ClaudeWindow.isOpen(Account(entry)) }
    private var switching: Bool { _ = model.tick; return SwitchMarker.blocks(Account(entry)) }

    /// A switch that stopped half way, to offer Undo it and Leave it as it is: never while that switch itself is still
    /// running (the window closing, the move, the sign-in waited for): its receipt is open then, but nothing has stopped.
    /// A sign-in again running meanwhile moves nothing: the stopped switch and its Undo stay.
    private var stoppedSwitch: SwitchReceipt? {
        _ = model.tick; _ = runnerPhase
        let r = model.runner(of: entry.id)
        return Self.showsStopped(oldSwitch, running: r.isRunning, again: r.goal?.again == true)
    }
    @State private var runnerPhase: SwitchRunner.Phase?
    static func showsStopped(_ s: SwitchReceipt?, running: Bool, again: Bool) -> SwitchReceipt? { running && !again ? nil : s }

    var body: some View {
        SCard(title: "Sessions", info: "\(name)'s sessions: Claude Code's transcripts (claude --resume) and the Claude window's Code-tab list. A switch of account moves the window's Code-tab list and scheduled tasks to the new account, inside this profile's folder; the transcripts stay where they are. Backups are quick copies on this Mac, made by each switch that moves sessions and by Back up now; Restore… puts back what is missing, merged, and is built not to overwrite anything. Chats and Projects on claude.ai belong to each account and aren't here.") {
            if let s = stoppedSwitch {
                SRow(label: "A switch stopped", first: true, stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        note(Self.oldSwitchWords(s, for: entry))
                        HStack(spacing: 8) {
                            Button("Undo it") { undoSwitch(s) }
                                .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize().disabled(windowOpen || working)
                            // closes it as it stands: nothing moves, and the next switch is no longer held up
                            Button("Leave it as it is") {
                                if let words = try? SwitchEngine.leaveAsIs(s.id) { oldSwitch = nil; problem = words }
                            }
                            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(working)
                            // (one that keeps the window closed stays in view: the window waits for it)
                            if s.closedWindow != true {
                                Button("Not now") { Self.dismissOldSwitch(s.id); oldSwitch = nil }
                                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                            }
                        }
                        if windowOpen { note("Quit \(name)'s Claude window first: Undo puts its sessions back while it's closed.") }
                    }
                }
            }
            SRow(label: "Kept here", info: "What \(name) has on this Mac now: " + Retention.keptHereInfo, first: stoppedSwitch == nil, stacked: true) {
                text(keptWords)
            }
            SRow(label: "Keep for", info: Retention.keepForInfo(file: tilde(CodeCleanup.file(entry.configDir))), stacked: true) {
                VStack(alignment: .leading, spacing: 4) {
                    if retention.managed, let d = retention.days { text("\(d) days, set by your organisation") } else { keepForMenu }
                    if let keepProblem { note(keepProblem, color: face.danger) }
                    if let n = retention.keepForNote { note(n) }
                }
            }
            SRow(label: "Backups", info: "Quick copies of \(name)'s sessions: the window's Code-tab list with its scheduled tasks and sidebar records, cl_audit's records and, usually, Claude Code's transcripts. Clones, so they take seconds and share space with the originals. Never a sign-in. Kept in \(prefs.placeWords).", stacked: true) {
                backupsList
            }
            SRow(label: "Export", info: "\(name)'s sessions as one file, for another Mac or for keeping: a zip (Finder opens it), or an encrypted disk image when it keeps transcripts that hold keys. Made from a fresh copy or from a backup, with accounts as fingerprints only (never an address, an id or a sign-in). The same format as a backup, so Import restores it by the same rules.", stacked: true) {
                exportRow
            }
            SRow(label: "Import", info: "Puts an export's sessions into \(name): the file is checked and unpacked as a backup first, then restored from: the same rules as Restore. It only adds what is missing and is built not to overwrite anything. An export of \(name), of another profile or of another Mac. Undo last import is meant to take back what it added; it may not bring everything back.", stacked: true) {
                importRow
            }
            if !repoint.sessions.isEmpty || repoint.last != nil {
                SRow(label: "Folder not here", info: "Imported sessions whose folder isn't on this Mac: Claude Code lists a session only where its folder is, and the Code tab won't run it. Clone or copy the code first, then use Pick folder…. Its saved chat moves to the folder named for the new place, the folder paths inside it and in its Code-tab entry are updated (nothing else changes), and a worktree that isn't here is dropped so it runs in the project folder. The window closes for a moment when an entry changes. A moved session's prompt history and trust that waited for its folder are added then. Undo takes back the last change, those included (a session you have resumed since stays where it is, and Undo says so).", stacked: true) {
                    MissingFoldersRow(entry: entry, runner: repoint)
                }
            }
        }
        .task(id: entry.id + prefs.place + "\(model.switchChanges)") { await load() }
        // the profile's switch ends (or starts): the stopped-switch row follows it, and the receipts are looked at again
        .onReceive(model.runner(of: entry.id).$phase.removeDuplicates()) { p in
            guard runnerPhase != p else { return }
            let first = runnerPhase == nil
            runnerPhase = p
            if !first { Task { await load() } }
        }
        .alert("Delete this backup?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let l = deleting { delete(l) } }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text(deleting.map { l in
                "\(Self.title(l.m, held: targets[l.m.id])): \(SessionsBackup.summary(l.m)). The sessions it was made from are not touched."
                    + (SessionsRestore.finishedRestores(of: l.m.id, profile: entry.id, place: placeOf(l).path) > 0
                       ? " A restore from it is finished: its receipt, which Undo this restore needs, goes with the backup, so that restore can't be undone afterwards." : "")
                    + (SessionsRestore.halfUndoneRestores(of: l.m.id, profile: entry.id, place: placeOf(l).path) > 0
                       ? " A restore from it is only partly undone (a running session held some of its transcripts): its receipt stays, and Undo can be tried again; it doesn't need the backup." : "")
            } ?? "")
        }
    }

    // MARK: Kept here, Keep for

    private var keptWords: String {
        guard let k = kept else { return "counting…" }
        func n(_ v: Int, _ one: String, _ many: String) -> String { "\(v) \(v == 1 ? one : many)" }
        var parts = ["\(k.transcripts) in Claude Code", "\(k.entries) in the Claude window" + (k.sidebar > 0 ? " (\(k.sidebar) in the sidebar)" : ""),
                     SessionsBackup.sizeWords(k.bytes)]
        if let o = k.oldest { parts.append(SessionsBackup.tight("since " + Self.since(o))) }
        return parts.joined(separator: " · ") + ". " + retention.keptHereWords
    }

    private static func since(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.component(.year, from: d) == Calendar.current.component(.year, from: Date()) ? "d MMM" : "d MMM yyyy"
        return f.string(from: d)
    }

    private var keepForMenu: some View {
        var options = CodeCleanup.choices.map(\.days)
        if let days, !options.contains(days) { options.insert(days, at: 0) }          // set by hand in the file
        return Menu {
            ForEach(options, id: \.self) { d in
                if d == days { Toggle(CodeCleanup.words(d), isOn: .constant(true)) }       // drawn with the menu's own tick
                else { Button(CodeCleanup.words(d)) { setDays(d) } }
            }
        } label: { MenuWell(text: CodeCleanup.words(days), fill: true) }
        .faceMenuFill()
        .disabled(working)
    }

    private func setDays(_ d: Int) {
        let dir = entry.configDir
        keepProblem = nil
        Task {
            do {
                // read again: the number, and a skip note that the new value may have ended
                retention = try await Task.detached(priority: .utility) { try CodeCleanup.set(d, codeDir: dir); return Retention.read(codeDir: dir) }.value
            } catch { keepProblem = PlainWords.why(error) }               // the file was left as it was: the menu keeps what it showed
        }
    }

    // MARK: Export, Import

    private var exportRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button("Export") { model.showExport(entry.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                .help("Preview what an export would hold. Nothing is written until you press Export and the Save panel says where")
            Text(exportWords).font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var importRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button("Import") { model.showImport(entry.id) }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                    .help("Choose an export (a .zip or .dmg) and preview what it would add. Nothing is written until you press Close and import, and it is built not to overwrite anything")
                text("From an export of this profile, another profile or another Mac.")
            }
            if lastImport == nil, carriedImport {
                // an import into the old window's data, carried to the usual app by the default-profile move
                note(DefaultProfile.importNote)
            }
            if let l = lastImport {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Button("Undo last import") { model.showRestore(RestoreKey(profile: entry.id, backup: l.backup, place: l.backupPlace, resume: l.id)) }
                        .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        .help("Opens the import's page, where Undo this import is meant to take back what it added")
                    text(SessionsBackup.tight("Last import \(SessionsBackup.dateWords(l.started)): ") + ((ImportWords.counts(sessions: l.sessionsAdded, entries: l.entriesAdded) ?? "nothing") + " added") + (l.importedFrom.map { " from \(($0 as NSString).deletingPathExtension)" } ?? ""))
                }
            }
        }
    }

    // MARK: Backups

    private var backupsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if backups.isEmpty {
                text("None yet. Back up now makes one.")
            } else {
                backupsScroller
            }
            HStack(spacing: 8) {
                Button(working ? "Backing up…" : "Back up now") { backUpNow() }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().disabled(working || switching)
            }
            if switching {
                note("A restore of \(entry.name) is under way: back up once it ends.")
            } else if windowOpen {
                note("\(entry.name)'s window is open: close it first, or the Code-tab list and sidebar records are left out.")
            }
            if let problem { note(problem, color: face.danger) }
            closingLine
        }
    }

    /// The boxes, newest on top, in an inset well that shows at most `shownBoxes` of them and scrolls for the rest, so the
    /// card never grows past that; fewer, and it is as tall as they are. Keyboard focus on a box's Restore or ⋯ scrolls it
    /// into view.
    private var backupsScroller: some View {
        let more = backups.count > Self.shownBoxes
        let height = Self.listHeight(backups.prefix(Self.shownBoxes).map { boxHeights[$0.id] ?? Self.boxEstimate }, spacing: 8)
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(backups) { l in
                        row(l)
                            .background(GeometryReader { g in Color.clear.preference(key: BackupBoxHeights.self, value: [l.id: g.size.height]) })
                            .id(l.id)
                    }
                }
                .padding(.trailing, more ? 12 : 0)            // room for the scroller, so it never covers ⋯
                .onPreferenceChange(BackupBoxHeights.self) { boxHeights = $0 }
            }
            .scrollIndicators(more ? .visible : .never)
            .frame(height: height)
            .padding(5)
            .background(WellShape(well: face.win, radius: 9))
            .onChange(of: focusedBackup) { f in
                guard let f, let id = f.split(separator: " ").first.map(String.init) else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    /// How many backup boxes show before the list scrolls, and a box's height before it is measured.
    static let shownBoxes = 3
    static let boxEstimate: CGFloat = 52

    /// The scroller's height: the boxes it shows (at most `shownBoxes`, measured) and the gaps between them.
    static func listHeight(_ heights: [CGFloat], spacing: CGFloat) -> CGFloat {
        let shown = heights.prefix(shownBoxes)
        return shown.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
    }

    private func row(_ l: Listed) -> some View {
        let m = l.m
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(m, held: targets[m.id])).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(SessionsBackup.summary(m) + (l.place.map { " · in \(tilde($0))" } ?? "")).font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Restore") { model.showRestore(RestoreKey(profile: entry.id, backup: m.id, place: placeOf(l).path)) }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                .help("Preview what a restore would do. Nothing is written until you press Close and restore, and it is built not to overwrite anything")
                .focused($focusedBackup, equals: l.id + " restore")
            Menu {
                Button("Show in Finder") { reveal(l) }
                Divider()
                Button("Delete…") { deleting = l }
            } label: {
                KeyLook(height: 22, radius: 3, hPad: 0) { Image(systemName: "ellipsis").font(.system(size: 10, weight: .semibold)).frame(width: 24) }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Show in Finder, Delete…")
            .focused($focusedBackup, equals: l.id + " more")
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(face.text.opacity(0.05)))
    }

    /// "The last 3 are kept, and any under 30 days; where they go and how many: General."
    private var closingLine: some View {
        var a = AttributedString("The last \(prefs.last) are kept, and any under \(prefs.days) days; where they go and how many: ")
        var g = AttributedString("General")
        g.link = URL(string: "cl-audit-settings://general")
        a += g + AttributedString(".")
        return Text(a).font(.system(size: 10.5)).foregroundStyle(face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                guard url.absoluteString == "cl-audit-settings://general" else { return .systemAction }
                model.selection = SettingsModel.dashboardID
                return .handled
            })
    }

    private func text(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ s: String, color: Color? = nil) -> some View {
        Text(s).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: doing things, off the main thread

    private func load() async {
        let e = entry, place = BackupPrefs.placeURL
        let src = SessionsBackup.Source(e)
        kept = SessionsBackup.KeptCache.get(e.id)
        lastImport = await Task.detached(priority: .utility) { SessionsRestore.lastImport(of: e.id) }.value
        carriedImport = await Task.detached(priority: .utility) {
            SessionsRestore.headers().contains { $0.profile == e.id && $0.importedFrom != nil && $0.finished != nil && $0.undone == nil && SessionsRestore.carriedOver($0) }
        }.value
        exportWords = ExportPrefs.words(profile: e.id)
        repoint.load(e)
        let (list, tg, d) = await Task.detached(priority: .utility) { () -> ([Listed], [String: String], Retention) in
            SessionsImport.sweep(place: place)                 // unpacking and export folders a stopped run left (a day old)
            SessionsRestore.prune(profile: e.id)               // old receipts of finished restores
            let here = SessionsBackup.list(profile: e.id, place: place).map { Listed(m: $0, place: nil) }
            // backups a receipt names in another place (General ▸ Backups was changed since): listed too, with their place
            let more = SessionsBackup.elsewhere(profile: e.id, place: place).map { Listed(m: $0.manifest, place: $0.place) }
            let list = (here + more).sorted { $0.m.created != $1.m.created ? $0.m.created > $1.m.created : $0.id > $1.id }
            return (list, Self.targets(list.map(\.m), for: e), Retention.read(codeDir: e.configDir))
        }.value
        backups = list; targets = tg; retention = d; keepProblem = d.problem
        let unfinished = await Task.detached(priority: .utility) { SwitchEngine.unfinished(profile: e.id) }.value
        oldSwitch = unfinished.first { !Self.oldSwitchDismissed($0.id) }
        let k = await Task.detached(priority: .utility) { SessionsBackup.kept(src) }.value
        SessionsBackup.KeptCache.set(e.id, k)
        kept = k
    }

    /// A switch that moved sessions and stopped before Claude Code signed in as the new account (or a switch of 26.11.13 and
    /// earlier that stopped half way): some of the window's sessions sit under the account it went to (they show while
    /// the window is signed in to it), their originals set aside in cl_audit's own folder (switches/<id>/parked). Undo it
    /// puts them back from its receipt; the backup made before it is kept from pruning meanwhile.
    static func oldSwitchWords(_ r: SwitchReceipt, for e: AccountEntry) -> String {
        let to = ([e.seat] + e.standby.map(\.seat)).compactMap { $0 }.first { r.to.same($0) }?.email.map(AccountNames.short) ?? "the other account"
        let n = r.moved
        if r.partlyUndone != nil, r.left?.isEmpty == false { return SwitchRunner.partlyWords(r) }
        // a switch that closed the window keeps it closed until it is settled: the Claude app must not run on sessions that aren't linked
        let shows = r.closedWindow == true
            ? "the Claude window stays closed until you Undo it or Leave it as it is (or Claude Code signs in as \(to)). "
            : "\(n == 1 ? "it shows" : "they show") only while the window is signed in to \(to). "
        return "A switch on \(SessionsBackup.dateWords(r.started)) moved \(n) of the Claude window's \(n == 1 ? "sessions" : "sessions") to \(to) and stopped before Claude Code signed in as \(to): " + shows
            + "Undo it puts \(n == 1 ? "it" : "them") back under the account in use"
            + (r.backup != nil ? "; the backup made before it (in the list below) holds them as they were too." : ".")
    }

    /// Undo it: the receipt's own Undo, off the main thread, with the window closed.
    private func undoSwitch(_ r: SwitchReceipt) {
        let e = entry
        working = true; problem = nil
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try SwitchEngine.undoHolding(r.id, account: Account(e), windowClosed: { !ClaudeWindow.isOpen(Account(e)) }) }
            }.value
            working = false
            switch result {
            case .success(let done):
                // only partly undone: it stays on the card, saying what was left (Undo it again)
                oldSwitch = done.undone == nil ? done : nil
                if !done.problems.isEmpty { problem = PlainWords.stored(done.problems) }
            case .failure(let err): problem = PlainWords.why(err)
            }
        }
    }

    private static let dismissedKey = "oldSwitchSeen"
    static func oldSwitchDismissed(_ id: String) -> Bool { (UserDefaults.standard.stringArray(forKey: dismissedKey) ?? []).contains(id) }
    static func dismissOldSwitch(_ id: String) {
        let d = UserDefaults.standard
        d.set(Array(Set((d.stringArray(forKey: dismissedKey) ?? []) + [id])), forKey: dismissedKey)
    }

    /// A backup's title as the setting names the account its switch went to now ("Before switch to ultra-2", or "… hidden
    /// address"): the address is kept in `targets` and shortened here, when a title is drawn.
    static func title(_ m: SessionsBackup.Manifest, held: String?) -> String {
        SessionsBackup.title(m, target: held.map(AccountNames.short))
    }

    /// For each switch's backup, the account that switch went to (the receipt names it by id; this profile knows both
    /// accounts' addresses): its address, "ultra-2@example.com". Not shortened here: this runs off the main thread, and the
    /// words follow Show emails as it is when they are drawn.
    nonisolated static func targets(_ list: [SessionsBackup.Manifest], for e: AccountEntry) -> [String: String] {
        var out: [String: String] = [:]
        let seats = [e.seat] + e.standby.map(\.seat)
        let emails = [e.seat?.email] + e.standby.map { $0.seat?.email ?? $0.email }
        for m in list {
            guard case .beforeSwitch(let rid) = m.kind, let r = SwitchEngine.store.load(rid),
                  let i = seats.firstIndex(where: { r.to.same($0) }), let email = emails[i] else { continue }
            out[m.id] = email
        }
        return out
    }

    private func backUpNow() {
        let src = source, open = windowOpen, e = entry
        working = true; problem = nil
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try SessionsBackup.manual(src, window: !open, windowClosed: { !ClaudeWindow.isOpen(Account(e)) }) }
            }.value
            if case .failure(let err) = result {
                var why = PlainWords.why(err)
                while why.hasSuffix(".") { why.removeLast() }
                problem = why.hasPrefix("The ") ? why : "The backup couldn't be made: " + why.prefix(1).lowercased() + why.dropFirst() + "."
            }
            working = false
            await load()
        }
    }

    private func delete(_ l: Listed) {
        let id = l.m.id, profile = entry.id, place = placeOf(l)
        deleting = nil; problem = nil
        Task {
            let result = await Task.detached(priority: .utility) { Result { try SessionsBackup.delete(profile: profile, id: id, place: place) } }.value
            if case .failure(let err) = result { problem = PlainWords.why(err) }
            await load()
        }
    }

    private func reveal(_ l: Listed) {
        NSWorkspace.shared.activateFileViewerSelecting([SessionsBackup.folder(profile: l.m.profile, place: placeOf(l)).appendingPathComponent(l.m.id)])
    }

    /// Where a listed backup is: General ▸ Backups' folder, or the place a receipt named it in.
    private func placeOf(_ l: Listed) -> URL { l.place.map { URL(fileURLWithPath: $0) } ?? BackupPrefs.placeURL }
}

/// Each backup box's height, by row id: the Backups scroller is as tall as its first boxes (SessionsCard.listHeight).
private struct BackupBoxHeights: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}
