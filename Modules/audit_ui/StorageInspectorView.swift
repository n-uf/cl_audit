// audit_ui · what cl_audit keeps on the disk and what to do about it: the budget, each kind of data by the disk space it really takes
// beside what its files add up to, the backups of profiles that are gone, and the move to compact storage.
//
// The app hands in one value and says what the keys do; nothing here looks at a file. Nothing is deleted at one click: a key that takes
// something away asks first, in its own place, and the answer that keeps everything is the one under the pointer.
import CLUI
import ProfileCore
import SwiftUI

/// Everything the page shows.
public struct StorageInspectorState: Equatable, Sendable {
    public struct Category: Equatable, Identifiable, Sendable {
        public let id: String
        /// "Backups", "Billing journal".
        public var name: String
        /// The disk space only these files take, and what the files add up to.
        public var physicalBytes: Int64, logicalBytes: Int64
        public init(id: String, name: String, physicalBytes: Int64, logicalBytes: Int64) {
            self.id = id; self.name = name; self.physicalBytes = physicalBytes; self.logicalBytes = logicalBytes
        }
    }

    /// A profile that isn't in the list any more and still has backups.
    public struct Orphan: Equatable, Identifiable, Sendable {
        public let id: String
        public var name: String
        public var backups: Int
        /// "2 Dec 2026", or empty.
        public var newest: String
        public var physicalBytes: Int64, logicalBytes: Int64
        /// One of its backups is pinned: it can't go before that is unpinned.
        public var pinned: Bool
        public init(id: String, name: String, backups: Int, newest: String = "", physicalBytes: Int64, logicalBytes: Int64, pinned: Bool = false) {
            self.id = id; self.name = name; self.backups = backups; self.newest = newest
            self.physicalBytes = physicalBytes; self.logicalBytes = logicalBytes; self.pinned = pinned
        }
    }

    public struct Budget: Equatable, Sendable {
        public enum Mode: Equatable, Sendable { case ask, auto }
        public var mode: Mode
        public var usedBytes: Int64, limitBytes: Int64
        /// Backups that may go, and what that gives back.
        public var candidates: Int
        public var reclaimableBytes: Int64
        public var keepLast: Int, keepDays: Int
        /// Backups that can't be read: nothing is cleared away while there are any.
        public var unreadable: Int
        /// Compact storage is in use: the rules here are its own. Backups that are folders go by the Backups card's.
        public var compact: Bool
        public init(mode: Mode = .ask, usedBytes: Int64, limitBytes: Int64 = 10 << 30, candidates: Int = 0, reclaimableBytes: Int64 = 0,
                    keepLast: Int = 5, keepDays: Int = 30, unreadable: Int = 0, compact: Bool = true) {
            self.mode = mode; self.usedBytes = usedBytes; self.limitBytes = limitBytes; self.candidates = candidates
            self.reclaimableBytes = reclaimableBytes; self.keepLast = keepLast; self.keepDays = keepDays; self.unreadable = unreadable
            self.compact = compact
        }
        var over: Bool { usedBytes > limitBytes }
        /// The person is asked: something may go, and it is theirs to say.
        var asks: Bool { mode == .ask && over && candidates > 0 && unreadable == 0 }
    }

    /// Where the move of the older backups to compact storage stands.
    public enum Compaction: Equatable, Sendable {
        case none
        /// Older backups are still whole copies.
        case offered(backups: Int, bytes: Int64)
        case running(done: Int, total: Int)
        /// Moved, the originals kept until enough starts have proved the copies.
        case proving(backups: Int, starts: Int, needed: Int)
        /// Proved: the originals may go.
        case ready(backups: Int, bytes: Int64)
        /// Stopped, in the app's words. Nothing was lost.
        case stopped(String)
    }

    public var budget: Budget
    public var categories: [Category]
    public var orphans: [Orphan]
    public var compaction: Compaction
    /// "measured 14:02", or empty.
    public var measured: String
    /// What came of the last thing asked for, or why it couldn't be done; empty: nothing to say.
    public var note: String
    /// Whose numbers these are: the backups folder that was measured. Another folder's page is a page of its own, so a question asked about
    /// one is never answered about the other.
    public var place: String

    public init(budget: Budget, categories: [Category] = [], orphans: [Orphan] = [], compaction: Compaction = .none, measured: String = "", note: String = "",
                place: String = "") {
        self.budget = budget; self.categories = categories; self.orphans = orphans; self.compaction = compaction; self.measured = measured
        self.note = note; self.place = place
    }
}

/// What the page's keys do.
public struct StorageInspectorActions {
    /// Shows the backups that may go.
    public var showCandidates: () -> Void
    /// Deletes them: asked and answered on the page.
    public var deleteCandidates: () -> Void
    public var inspectOrphan: (String) -> Void
    /// Moves a gone profile's backups to the Trash: asked and answered on the page.
    public var trashOrphan: (String) -> Void
    /// Starts, or starts again, the move to compact storage.
    public var compact: () -> Void
    /// Moves the proved originals to the Trash: asked and answered on the page.
    public var trashOriginals: () -> Void

    public init(showCandidates: @escaping () -> Void = {}, deleteCandidates: @escaping () -> Void = {}, inspectOrphan: @escaping (String) -> Void = { _ in },
                trashOrphan: @escaping (String) -> Void = { _ in }, compact: @escaping () -> Void = {}, trashOriginals: @escaping () -> Void = {}) {
        self.showCandidates = showCandidates; self.deleteCandidates = deleteCandidates; self.inspectOrphan = inspectOrphan
        self.trashOrphan = trashOrphan; self.compact = compact; self.trashOriginals = trashOriginals
    }
}

/// The page's words.
enum StorageText {
    /// 1 GB is 1024 MB here, as the budget is set, so a budget of 10 GB reads 10 GB. The number and its unit stay on one line.
    static func size(_ bytes: Int64) -> String {
        let f = ByteCountFormatter(); f.countStyle = .memory; f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: max(0, bytes)).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    static func count(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }

    /// 0…1 of a whole; none of nothing.
    static func share(_ part: Int64, of whole: Int64) -> Double { whole > 0 ? min(max(Double(part) / Double(whole), 0), 1) : 0 }

    static func budget(_ b: StorageInspectorState.Budget) -> (title: String, detail: String) {
        let title = b.over ? "Backups take \(size(b.usedBytes)), over the budget of \(size(b.limitBytes))" : "Backups take \(size(b.usedBytes)) of \(size(b.limitBytes))"
        let kept = "The last \(b.keepLast), those under \(b.keepDays) days old, pinned ones and your own always stay."
        if !b.compact { return (title, "These are kept as Backups above says. Once they are compact, none is deleted before you say so.") }
        if b.unreadable > 0 { return (title, "\(count(b.unreadable, "backup")) can't be read, so nothing is deleted.") }
        if b.asks { return (title, "\(count(b.candidates, "older backup")) may go, which frees \(size(b.reclaimableBytes)). \(kept)") }
        if b.over && b.mode == .ask { return (title, "Nothing old enough to delete. \(kept)") }
        if b.over { return (title, "Older backups go at the next daily look, as far as that is allowed. \(kept)") }
        return (title, b.mode == .ask ? "Over that, cl_audit asks before it deletes anything. \(kept)" : "Over that, the oldest go by themselves. \(kept)")
    }

    static func orphan(_ o: StorageInspectorState.Orphan) -> String {
        [count(o.backups, "backup"), o.newest.isEmpty ? nil : "newest \(o.newest)", o.pinned ? (o.backups == 1 ? "pinned" : "one is pinned") : nil].compactMap { $0 }.joined(separator: " · ")
    }

    static func compaction(_ c: StorageInspectorState.Compaction) -> (title: String, detail: String) {
        switch c {
        case .none: return ("All older backups are compact", "What several backups hold is kept once, compressed.")
        case .offered(let n, let bytes):
            return ("\(count(n, "older backup")) can be made compact", "They take \(size(bytes)) now. Each is compared byte by byte before its original is set aside.")
        case .running(let done, let total): return ("Making backups compact", "\(done) of \(total) done. You can go on working.")
        case .proving(let n, let starts, let needed):
            return ("\(count(n, "backup")) moved, originals kept", "Checked at \(starts) of \(needed) starts of cl_audit. The originals can go after that.")
        case .ready(let n, let bytes): return ("Compact copies proved", "The \(n == 1 ? "original" : "\(n) originals") can go to the Trash, which frees \(size(bytes)).")
        case .stopped(let why): return ("Stopped, nothing was lost", why)
        }
    }
}

/// The inspector on a page of its app: the app's value as it changes, and one quiet card until there is one. It is looked for when the cards
/// show (`appear`), as measuring reads the disk.
public struct StorageInspectorCards: View {
    @ObservedObject var feed: Feed<StorageInspectorState?>
    let actions: StorageInspectorActions
    let appear: () -> Void
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    /// `feed`: the app's one, kept by it: a page made again every few seconds goes on watching the same.
    public init(feed: Feed<StorageInspectorState?>, actions: StorageInspectorActions, appear: @escaping () -> Void) {
        self.feed = feed; self.actions = actions; self.appear = appear
    }

    public var body: some View {
        let state = feed.value
        VStack(alignment: .leading, spacing: 0) {
            if let state { StorageInspectorView(state: state, actions: actions).id(state.place).transition(.opacity) }
            else {
                SCard(title: "Backup space") {
                    StorageWords(title: "Measuring…", detail: "What cl_audit keeps on this Mac, by the disk space it really takes.").padding(.vertical, 4)
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(face.animation(.slow, reduceMotion: still), value: state == nil)
        .onAppear(perform: appear)
    }
}

struct StorageInspectorView: View {
    let state: StorageInspectorState
    let actions: StorageInspectorActions
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    init(state: StorageInspectorState, actions: StorageInspectorActions) { self.state = state; self.actions = actions }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsColumns.spacing) {
            StorageBudgetCard(budget: state.budget, actions: actions)
            // (under the first card, so no key above it moves)
            if !state.note.isEmpty {
                SCard(title: "") {
                    Text(state.note).font(.system(size: 11.5)).foregroundStyle(face.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            }
            if !state.categories.isEmpty {
                StorageBreakdownCard(categories: state.categories, measured: state.measured).transition(.opacity)
            }
            if !state.orphans.isEmpty {
                SCard(title: "Removed profiles", line: "Their backups stay until you move them to the Trash.") {
                    ForEach(Array(state.orphans.enumerated()), id: \.element.id) { i, o in
                        if i > 0 { StorageRule() }
                        StorageOrphanRow(orphan: o, inspect: { actions.inspectOrphan(o.id) }, trash: { actions.trashOrphan(o.id) }).transition(.opacity)
                    }
                }
                .transition(.opacity)
            }
            StorageCompactCard(compaction: state.compaction, actions: actions)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(face.animation(.slow, reduceMotion: still), value: state)
    }
}

/// How full the budget is, and the question when something may go.
private struct StorageBudgetCard: View {
    let budget: StorageInspectorState.Budget
    let actions: StorageInspectorActions
    @Environment(\.face) private var face

    var body: some View {
        let words = StorageText.budget(budget)
        SCard(title: "Backup space") {
            VStack(alignment: .leading, spacing: 8) {
                StorageWords(title: words.title, detail: words.detail, tone: budget.unreadable > 0 ? face.danger : budget.over ? face.caution : nil)
                StorageBar(share: StorageText.share(budget.usedBytes, of: budget.limitBytes), tone: budget.over ? face.caution : face.soft, height: 6)
                if budget.asks {
                    StorageAsk(plain: "Show them", ask: "Delete…", yes: "Delete now", question: "Delete \(StorageText.count(budget.candidates, "backup"))? This can't be undone.",
                               width: 92, first: actions.showCandidates, confirmed: actions.deleteCandidates).transition(.opacity)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// Every kind of data: the disk space it has to itself, and what a listing adds up.
private struct StorageBreakdownCard: View {
    let categories: [StorageInspectorState.Category]
    let measured: String
    @Environment(\.face) private var face
    static let column: CGFloat = 78

    var body: some View {
        let total = categories.reduce(Int64(0)) { $0 + $1.physicalBytes }, listed = categories.reduce(Int64(0)) { $0 + $1.logicalBytes }
        SCard(title: "On this Mac") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(measured).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                    Text("On disk").frame(width: Self.column, alignment: .trailing)
                    Text("Listed").frame(width: Self.column, alignment: .trailing)
                        .help("What the files add up to. Copies share their space with the originals, so they take less.")
                }
                .font(.system(size: 10.5)).foregroundStyle(face.muted)
                ForEach(categories) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        line(c.name, c.physicalBytes, c.logicalBytes, bold: false)
                        StorageBar(share: StorageText.share(c.physicalBytes, of: total), tone: face.soft, height: 3)
                    }
                }
                StorageRule()
                line("Together", total, listed, bold: true)
            }
            .padding(.vertical, 4)
        }
    }

    private func line(_ name: String, _ physical: Int64, _ logical: Int64, bold: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).font(.system(size: 12, weight: bold ? .semibold : .regular)).foregroundStyle(face.text).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(StorageText.size(physical)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(face.text).lineLimit(1)
                .frame(width: Self.column, alignment: .trailing)
            Text(StorageText.size(logical)).font(.system(size: 12)).monospacedDigit().foregroundStyle(face.muted).lineLimit(1)
                .frame(width: Self.column, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(StorageText.size(physical)) on the disk, files of \(StorageText.size(logical))")
    }
}

private struct StorageOrphanRow: View {
    let orphan: StorageInspectorState.Orphan
    let inspect: () -> Void
    let trash: () -> Void
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(orphan.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(face.text).lineLimit(1).truncationMode(.middle)
                    Text(StorageText.orphan(orphan)).font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(StorageText.size(orphan.physicalBytes)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(face.text)
                    Text("\(StorageText.size(orphan.logicalBytes)) listed").font(.system(size: 11)).monospacedDigit().foregroundStyle(face.muted)
                }
                .lineLimit(1).fixedSize()
            }
            .accessibilityElement(children: .combine)
            StorageAsk(plain: "Inspect", ask: "Move to Trash…", yes: "Move now", question: "Move \(StorageText.count(orphan.backups, "backup")) of \(orphan.name) to the Trash?",
                       width: 116, locked: orphan.pinned ? "Unpin its backup first" : nil, first: inspect, confirmed: trash)
        }
        .padding(.vertical, 8)
    }
}

private struct StorageCompactCard: View {
    let compaction: StorageInspectorState.Compaction
    let actions: StorageInspectorActions
    @Environment(\.face) private var face

    private var tone: Color? {
        switch compaction {
        case .stopped: return face.caution
        case .ready, .none: return face.ok
        default: return nil
        }
    }

    var body: some View {
        let words = StorageText.compaction(compaction)
        SCard(title: "Compact storage") {
            VStack(alignment: .leading, spacing: 8) {
                StorageWords(title: words.title, detail: words.detail, tone: tone)
                switch compaction {
                case .none: EmptyView()
                case .offered: key("Make compact", actions.compact)
                case .stopped: key("Try again", actions.compact)
                case .running(let done, let total): StorageBar(share: StorageText.share(Int64(done), of: Int64(total)), tone: face.ok, height: 6).transition(.opacity)
                case .proving(_, let starts, let needed): StorageBar(share: StorageText.share(Int64(starts), of: Int64(needed)), tone: face.ok, height: 6).transition(.opacity)
                case .ready(let n, _):
                    StorageAsk(plain: nil, ask: "Move to Trash…", yes: "Move now", question: "Move the \(n == 1 ? "original" : "\(n) originals") to the Trash?", width: 116,
                               first: {}, confirmed: actions.trashOriginals).transition(.opacity)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func key(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).frame(width: 92) }.buttonStyle(.sentenceKey(next: true)).transition(.opacity)
    }
}

// MARK: parts

/// A key that asks before it does anything, beside a plain one. At the first press it becomes Keep, where the pointer is, and the other
/// place the answer that goes on, so a double click changes nothing. No key moves or changes its size; the question comes under them.
struct StorageAsk: View {
    /// The first key while nothing is asked; nil: there is none, and the answer comes in the place after the asking key.
    let plain: String?
    let ask: String, yes: String, question: String
    let width: CGFloat
    /// Why the second key can't be pressed, or nil.
    var locked: String? = nil
    let first: () -> Void
    let confirmed: () -> Void
    @State var asking = false
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if plain != nil { answer }
                Button(action: { turn(!asking) }) { label(asking ? "Keep" : ask) }
                    .buttonStyle(.sentenceKey())
                    .disabled(locked != nil).help(locked ?? "")
                if plain == nil { answer.opacity(asking ? 1 : 0).disabled(!asking).accessibilityHidden(!asking) }
            }
            if asking {
                Text(question).font(.system(size: 11.5, weight: .medium)).foregroundStyle(face.text).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // (what is asked about changed: the question is void)
        .onChange(of: question) { _ in turn(false) }
        .onChange(of: locked) { _ in turn(false) }
    }

    private var answer: some View {
        Button(action: { if asking { turn(false); confirmed() } else { first() } }) { label(asking ? yes : plain ?? "") }.buttonStyle(.sentenceKey(next: asking))
    }

    private func turn(_ on: Bool) { withAnimation(face.animation(.standard, reduceMotion: still)) { asking = on } }
    private func label(_ s: String) -> some View { Text(s).lineLimit(1).frame(width: width) }
}

/// What is so, and one line on it; a tone is a dot before it, never the colour of the words alone.
private struct StorageWords: View {
    let title: String, detail: String
    var tone: Color? = nil
    @Environment(\.face) private var face

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let tone { Circle().fill(tone).frame(width: 7, height: 7).offset(y: -1).accessibilityHidden(true) }
                Text(title).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(face.text).fixedSize(horizontal: false, vertical: true)
            }
            Text(detail).font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct StorageBar: View {
    let share: Double
    let tone: Color
    let height: CGFloat
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(face.muted.opacity(0.25))
                Capsule().fill(tone).frame(width: g.size.width * share)
            }
        }
        .frame(height: height)
        .animation(face.animation(.slow, reduceMotion: still), value: share)
        .accessibilityHidden(true)
    }
}

private struct StorageRule: View {
    @Environment(\.face) private var face
    var body: some View { Rectangle().fill(face.hairline).frame(height: 1) }
}
