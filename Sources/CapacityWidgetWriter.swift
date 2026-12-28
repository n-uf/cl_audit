// CapacityWidgetWriter: the agent keeps the Capacity widget's file (usage-n-uf/public-summaries/capacity.json,
// Modules/audit_ui/CapacityWidgetValue.swift) up to date. The widget is a sandboxed program that reads that one file for capacity and nothing
// else, so the agent, which reads usage for every profile and runs with every window closed, works the model out and writes what is drawn
// (CapacityWidgetBuilder).
//
// When: a reading is saved, the profiles change, the capacity or billing choices change (the app keeps them in its own preferences, which
// the agent looks at every beat), Show emails changes (at once: the file never holds an address the setting hides), the machine wakes, and at
// least once an hour (the file holds the model for the minutes and the resets ahead, so it must be made again before they run out, even when
// no record changed). The work is throttled (`minGap`) and done off the main thread; the words are made on the main one, which owns their
// formatters.
//
// What it doesn't do: rewrite the file when nothing that goes into it changed (a signature of what the model uses, never the time and never the
// parts of a record that capacity doesn't read: waiting lines, the next try, Claude's status, the 5-hour limit), or ask macOS for a redraw when
// what the widget draws is the same (a digest of the drawn numbers, dates to the minute). A redraw is asked for at most once in `askGap` (5
// minutes, the widget's own refresh), apart from a change of Show emails, which is asked for at once. It goes through cl_audit's own program
// (`UsageDock --widget-reload`, main.swift), as the alerts do: the agent is a helper app of its own, and the widget belongs to cl_audit.
//
// The menu bar item shares the work: what a run works out (the model now and at the moments ahead) is also handed to a CapacityGathering,
// from which the item takes the model in force at its own moment (CapacityBarItem). Nothing is gathered or worked out twice.
//
// Show emails: a file is never written with a setting that has changed during its making (it is made again, forced). When the file can't be
// written while addresses are hidden, the old one (which may hold them) is removed. With no agent running, the app removes the file itself when
// the setting turns off (`hideWithoutAgent`).
//
// Not done: with no Capacity widget placed on the desktop the agent still keeps the file. Whether one is placed is known only through WidgetKit
// (WidgetCenter.getCurrentConfigurations), which this build has no way to try without running the app and a widget; a wrong "none placed" would
// leave a placed widget on "Open cl_audit" for good, so it isn't guessed at.
//
// Foundation and the app's records only (no view). The widget's draw is the module's.

import audit_ui
import Foundation
import ProfileCore
import Runs

final class CapacityWidgetWriter: Sendable {
    static let fileName = PublicSummaries.capacityName
    /// The widget's kind (Widget/Widget.swift).
    static let kind = CapacityWidgetFile.widgetKind
    /// The file, in cl_audit's own folder's public-summaries, the one place the widget may read.
    static func url(in folder: URL = AppPlaces.folder) -> URL { PublicSummaries.folder(in: folder).appendingPathComponent(fileName) }
    /// The file is made again at least this often, whatever changed.
    static let refreshEvery: TimeInterval = 3600
    /// What of a profile's readings the model uses: its pace looks back a week, its line two days, and a week's end the last one.
    static let historyDays = 8.0

    private let folder: URL
    private let gather: @Sendable () -> [Capacity.ProfileInput]
    private let blur: @Sendable () -> Bool
    private let clock: @Sendable () -> Date
    private let calendar: Calendar
    private let locale: Locale
    private let ask: @Sendable () -> Void
    private let background: Bool
    /// What it works out is handed on to the menu bar item too (CapacityGathering): one gathering, one model, two places that draw it.
    private let share: CapacityGathering?
    private let minGap: TimeInterval
    private let askGap: TimeInterval
    private let queue = DispatchQueue(label: "local.usage-n-uf.capacity-widget", qos: .utility)

    /// What changes: decided and set on the main thread only (the work on `queue` takes what it needs along, and its answer comes back there).
    private struct Fields {
        var defaults: UserDefaults
        var lastSignature: Int?
        var lastFrames: [CapacityWidgetFrame]?
        var lastPrefsData: Data?
        var lastRun = Date.distantPast
        var lastWritten = Date.distantPast
        var running = false, again = false, againForced = false, againRefresh = false
        var trailing: DispatchWorkItem?
        var lastAskedDigest: Int?
        var pendingDigest: Int?
        var lastAsk = Date.distantPast
        var askTrailing: DispatchWorkItem?
        var runs = 0, writes = 0, asks = 0
    }
    private let fields: LockedFields<Fields>
    /// How many times the model was worked out, the file written, a redraw asked for (seams for the checks).
    var runs: Int { fields.runs }
    var writes: Int { fields.writes }
    var asks: Int { fields.asks }

    /// `folder`: the agent's (a check passes its own); `defaults`: the app's preferences (the capacity and billing choices);
    /// `gather`, `blur`, `clock`, `calendar`, `locale` and `ask` are seams; `background`: off the main thread (the agent), or at once (a check).
    /// (`blur`, `clock` and `ask` are called on the main thread, `gather` where the work is done.)
    @preconcurrency
    init(folder: URL = AppPlaces.folder, defaults: UserDefaults = CapacityPrefsStore.defaults,
         gather: @escaping @Sendable () -> [Capacity.ProfileInput] = { Capacity.inputs(Store.load()) },
         blur: @escaping @Sendable () -> Bool, clock: @escaping @Sendable () -> Date = { Date() },
         calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent,
         ask: @escaping @Sendable () -> Void = { CapacityWidgetWriter.askMacOS() }, background: Bool = true, share: CapacityGathering? = nil,
         minGap: TimeInterval = 20, askGap: TimeInterval = 300) {
        fields = LockedFields(Fields(defaults: defaults))
        self.folder = folder; self.gather = gather; self.blur = blur; self.clock = clock
        self.calendar = calendar; self.locale = locale; self.ask = ask; self.background = background; self.share = share
        self.minGap = minGap; self.askGap = askGap
    }

    // MARK: what asks for a run

    /// The agent starts: what is there is looked at once, and the file made whatever its age (it may be from an older run).
    func start() {
        fields.lastPrefsData = fields.defaults.data(forKey: CapacityPrefsStore.key)
        request(force: false, refresh: true)
    }

    /// A reading was saved, or the profiles changed.
    func changed() { request(force: false, refresh: false) }

    /// Show emails changed: the file is made again at once, and the widget asked to redraw at once.
    func privacyChanged() { request(force: true, refresh: true) }

    /// The Mac woke: what the file holds for the time that passed is old.
    func wake() { request(force: false, refresh: true) }

    /// Every beat of the agent: the app's choices, kept in its own preferences, are looked at (a change made there is no note to this
    /// process), the file is made again once an hour whatever changed, and a quiet quarter of an hour still looks once (a note missed is not
    /// a number left old for long).
    func beat() {
        let data = fields.defaults.data(forKey: CapacityPrefsStore.key)
        if data != fields.lastPrefsData { fields.lastPrefsData = data; request(force: false, refresh: false); return }
        let now = clock(), written = now.timeIntervalSince(fields.lastWritten)
        if written >= Self.refreshEvery || written < -60 { request(force: false, refresh: true); return }
        if now.timeIntervalSince(fields.lastRun) > 15 * 60 { request(force: false, refresh: false) }
    }

    private func request(force: Bool, refresh: Bool) {
        if fields.running {
            fields.again = true; fields.againForced = fields.againForced || force; fields.againRefresh = fields.againRefresh || refresh
            return
        }
        let since = clock().timeIntervalSince(fields.lastRun)
        let wait = force ? 0 : minGap - since
        if wait > 0 && since >= 0 {
            // (what was asked for isn't dropped: one more look when the gap is over)
            fields.againRefresh = fields.againRefresh || refresh
            guard fields.trailing == nil else { return }
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.fields.trailing = nil
                let r = self.fields.againRefresh; self.fields.againRefresh = false
                self.request(force: false, refresh: r)
            }
            fields.trailing = item
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, wait), execute: item)
            return
        }
        fields.trailing?.cancel(); fields.trailing = nil
        run(force: force, refresh: refresh || fields.againRefresh)
        fields.againRefresh = false
    }

    // MARK: what goes into the file

    /// What the model reads of each profile's readings: the last `historyDays` days, and the newest before them when there is none in them (a
    /// week's end is told from the last reading kept).
    static func trimmed(_ inputs: [Capacity.ProfileInput], now: Date) -> [Capacity.ProfileInput] {
        let from = now.addingTimeInterval(-historyDays * 86400)
        return inputs.map { i in
            var j = i
            let recent = i.history.filter { $0.at >= from }
            j.history = recent.isEmpty ? Array(i.history.suffix(1)) : recent
            return j
        }
    }

    /// A status record with what capacity doesn't read taken out (so a change of those is no change).
    static func capacityView(_ s: StatusRecord) -> StatusRecord {
        var s = s
        s.waiting = nil; s.nextTry = nil; s.claudeStatus = nil; s.limitMarks = nil
        s.fiveHour = nil; s.fiveHourResets = nil; s.noFiveHour = nil
        s.renewNote = nil; s.renewing = nil; s.problem = nil; s.source = nil; s.scoped = nil; s.offersWeekResets = nil
        s.limitTimes = nil
        return s
    }

    /// The signature of what goes into the file, never the time. Two runs with the same signature give the same file but for its moments.
    static func signature(_ inputs: [Capacity.ProfileInput], prefs: CapacityPrefs, blur: Bool, calendar: Calendar, locale: Locale) -> Int {
        var h = Hasher()
        // Foundation's Data.hash(into:) only hashes the first 80 bytes on macOS <= 26, missing fields later in JSON
        // (such as "weekly" after "credits" or later accounts in prefs). Feed every byte into the hasher directly.
        func combineBytes(_ data: Data) {
            h.combine(data.count)
            data.withUnsafeBytes { h.combine(bytes: $0) }
        }
        h.combine(blur); h.combine(calendar.timeZone.identifier); h.combine("\(calendar.identifier)"); h.combine(locale.identifier)
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.sortedKeys]
        var p = prefs                                // (what the menu bar and the launcher do with it isn't drawn)
        p.placement = .top; p.launcherBlock = true; p.menuBar = .always; p.menuBarBelow = CapacityPrefs.defaultMenuBarBelow
        combineBytes((try? e.encode(p)) ?? Data())
        for i in inputs {
            h.combine(i.id); h.combine(i.name); h.combine(i.enabled); h.combine(i.seat?.account); h.combine(i.seat?.organization)
            h.combine(String(describing: i.plan))
            combineBytes(i.status.map(capacityView).flatMap { StatusCodec.encode($0) } ?? Data())
            // (the history is long: its length, its ends and its newest reading say that it grew)
            h.combine(i.history.count); h.combine(i.history.first?.at); h.combine(i.history.last?.at); h.combine(i.history.last?.week)
        }
        return h.finalize()
    }

    /// What the widget draws at the first moment, without how old it is: when it is the same, no redraw is asked for. Dates to the minute (a
    /// reset's time wobbles by a fraction of a second from one reading to the next), the moment of "short" to a quarter of an hour, numbers to
    /// half a percent.
    static func digest(_ f: CapacityWidgetFrame) -> Int {
        var h = Hasher()
        func r(_ v: Double) -> Double { (v * 2).rounded() / 2 }
        func minute(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / 60).rounded()) }
        func quarter(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / 900).rounded()) }
        h.combine(f.kind.rawValue); h.combine(f.message?.title); h.combine(f.message?.detail); h.combine(f.short); h.combine(f.unit)
        h.combine(r(f.total)); h.combine(r(f.ceiling)); h.combine(f.full); h.combine(f.counted); h.combine(f.accounts)
        for c in f.cells { h.combine(c.level.map(r)); h.combine(c.wide) }
        for n in f.notCounted { h.combine(n.name); h.combine(n.reason) }
        h.combine(f.paceWeek.map(r)); h.combine(f.paceWhy); h.combine(f.cover.rawValue); h.combine(f.shortFrom.map(quarter))
        // (the next three: the medium and small sizes' own. The seven days' window slides, so what enters it later is no change. Not their
        // amounts: what comes back at a reset falls by what you'd use meanwhile, hour by hour with no new reading, and the file's frames
        // already say that; a new reading changes the numbers above)
        for c in f.changes.prefix(3) { h.combine(minute(c.at)); h.combine(c.name); h.combine(c.end) }
        h.combine(f.spend?.plans); h.combine(f.spend?.credits); h.combine(f.spend?.unpriced)
        for n in f.renewals { h.combine(minute(n.at)); h.combine(n.name); h.combine(n.price); h.combine(n.estimated) }
        return h.finalize()
    }

    // MARK: one run

    private func run(force: Bool, refresh: Bool) {
        fields.running = true; fields.runs += 1
        let now = clock(), prefsBlur = blur()
        fields.lastRun = now
        let known = fields.lastSignature
        let cal = calendar, loc = locale, gather = self.gather, fields = self.fields
        let work: @Sendable () -> (Int, [Capacity.Model], CapacityPrefs)? = {
            let ins = Self.trimmed(gather(), now: now)
            let prefs = CapacityPrefsStore.load(fields.defaults)
            let sig = Self.signature(ins, prefs: prefs, blur: prefsBlur, calendar: cal, locale: loc)
            if !force && !refresh && sig == known { return nil }
            return (sig, CapacityWidgetBuilder.models(ins, prefs: prefs, now: now, calendar: cal), prefs)
        }
        if background {
            queue.async { [weak self] in
                let out = work()
                DispatchQueue.main.async { self?.finish(out, now: now, blur: prefsBlur, force: force, refresh: refresh) }
            }
        } else {
            finish(work(), now: now, blur: prefsBlur, force: force, refresh: refresh)
        }
    }

    private func finish(_ out: (Int, [Capacity.Model], CapacityPrefs)?, now: Date, blur: Bool, force: Bool, refresh: Bool) {
        defer {
            fields.running = false
            if fields.again {
                let f = fields.againForced, r = fields.againRefresh
                fields.again = false; fields.againForced = false; fields.againRefresh = false
                request(force: f, refresh: r)
            }
        }
        guard let (sig, models, prefs) = out else { return }
        // (the models hold names as they are; whoever draws them says a name by the setting it sees then)
        if let share { MainActor.assumeIsolated { share.publish(models) } }
        // Show emails turned off (or on) while this was made: a file made with the old setting is never written; it is made again
        if blur != self.blur() { fields.again = true; fields.againForced = true; return }
        let file = CapacityWidgetBuilder.file(models, prefs: prefs, blur: blur, calendar: calendar, locale: locale, written: now)
        // (the same moments' words as the last file, and nothing that makes it due: nothing to say again)
        if !force && !refresh, let last = fields.lastFrames, last == file.frames { fields.lastSignature = sig; return }
        guard let data = file.encoded() else { fail("the file couldn't be encoded"); return }
        do {
            try Self.write(data, folder: folder)
        } catch {
            fail("the file couldn't be written: \(PlainWords.why(error))")
            return                                   // (the signature stays: the next look tries again)
        }
        fields.writes += 1
        fields.lastWritten = now; fields.lastSignature = sig; fields.lastFrames = file.frames
        if let first = file.frames.first { maybeAsk(Self.digest(first), now: now, forced: force) }
    }

    /// A file that can't be made: said in the log, and, while addresses are hidden, the old file (which may hold them) removed.
    private func fail(_ why: String) {
        agentLog.error("capacity widget: \(why, privacy: .public)")
        if blur() { Self.removeFile(in: folder) }
    }

    /// The bytes in the file's place whole, readable by the owner only (PublicSummariesWriter.write). An earlier version's file goes then.
    static func write(_ data: Data, folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PublicSummariesWriter.write(data, as: fileName, base: folder)
        removeEarlier(in: folder)
    }

    /// The file removed, and an earlier version's (nothing to do when neither is there).
    static func removeFile(in folder: URL) {
        PublicSummariesWriter.remove(fileName, base: folder)
        removeEarlier(in: folder)
    }

    /// Where the file was before public-summaries, beside the profiles file: nothing reads it there any more, and it may hold addresses.
    private static func earlier(in folder: URL) -> String { folder.appendingPathComponent(fileName).path }
    /// Only a plain file of that name counts as an earlier version's.
    private static func hasEarlier(in folder: URL) -> Bool { var st = stat(); return lstat(earlier(in: folder), &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG }
    private static func removeEarlier(in folder: URL) { if hasEarlier(in: folder) { unlink(earlier(in: folder)) } }

    /// The app's side of Show emails turning off while no agent runs (nothing else would take the addresses out of the file): the file is
    /// removed and macOS asked to draw the widget again (it says "Open cl_audit" until the agent is back). With the agent running, it does
    /// this itself, at once (`privacyChanged`).
    static func hideWithoutAgent(hidden: Bool, agentRuns: Bool, folder: URL = AppPlaces.folder, reload: () -> Void) {
        guard hidden, !agentRuns, FileManager.default.fileExists(atPath: url(in: folder).path) || hasEarlier(in: folder) else { return }
        removeFile(in: folder)
        reload()
    }

    // MARK: asking macOS to redraw

    private func maybeAsk(_ digest: Int, now: Date, forced: Bool) {
        // (a change of Show emails asks whatever the digest says: a hidden name may be nowhere in what is drawn, and the widget still
        // draws from a file that was made again)
        guard forced || digest != fields.lastAskedDigest else { return }
        fields.pendingDigest = digest
        let since = now.timeIntervalSince(fields.lastAsk)
        if forced || since >= askGap || since < 0 { doAsk(now: now); return }
        guard fields.askTrailing == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fields.askTrailing = nil
            if self.fields.pendingDigest != self.fields.lastAskedDigest { self.doAsk(now: self.clock()) }
        }
        fields.askTrailing = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, askGap - since), execute: item)
    }

    private func doAsk(now: Date) {
        fields.askTrailing?.cancel(); fields.askTrailing = nil
        fields.lastAsk = now; fields.lastAskedDigest = fields.pendingDigest; fields.asks += 1
        ask()
    }

    /// cl_audit's own program asks macOS (UsageDock --widget-reload): the agent is a helper app of its own, and the widget is cl_audit's.
    static func askMacOS() {
        DispatchQueue.global(qos: .utility).async {
            guard let app = LegacyCleanup.agentParentApp() else { return }
            _ = Runs.Runner.run(Runs.Program(app.appendingPathComponent("Contents/MacOS/UsageDock").path, ["--widget-reload", kind], folder: .inherited,
                                             timeout: 20, grace: 0, killAfterGrace: false))
        }
    }
}
