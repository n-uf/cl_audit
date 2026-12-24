// audit_ui · the page of "Make the default profile the one Claude opens directly", and the card that offers it. A sibling of the Switch
// and Restore pages with the same blocks: the line at the top says how far it got, every card stays while it runs, and each step shows
// like a switch's. The app works the move (DefaultProfile.swift, DefaultProfileRunner.swift) and says how far it is.
//
//   Offer      nothing is changed yet · Why, What moves, What each setting becomes, Steps; Make the default profile, Not now
//   Running    step 2 of 4 · the sign-in, the windows closing, the backup, the restore (its numbers, and its page)
//   Done       moved · nothing overwritten · what the old profile becomes (a standby account, or removed) · Undo this move
//
// The card: on Settings ▸ General (the first card, until "Not now"; then one quiet line there) and a line under the profile's
// Claude window switch (Settings ▸ the profile ▸ Claude window).

import AppKit
import CLUI
import SwiftUI

// MARK: - The card

/// What the card has to say; nil: nothing.
public enum DefaultProfileOffer: Equatable {
    /// The offer: the profile's name, the move's title and why.
    case offer(name: String, title: String, why: String)
    /// "Not now" folded it: one quiet line.
    case quiet(name: String)
    /// A move that stopped part way; `back`: files its restore wrote already (nil: nothing was moved).
    case unfinished(back: Int?)
}

public struct DefaultProfileCard: View {
    public struct Actions {
        let show: () -> Void
        let notNow: () -> Void
        let openRestore: () -> Void
        let putBack: () -> Void
        /// Closes the move as it stands, as a stopped restore's and a stopped switch's: nothing is written or undone, and the
        /// profiles are no longer held up (for when Finish, Undo and Put it back can't complete).
        let leave: () -> Void
        public init(show: @escaping () -> Void, notNow: @escaping () -> Void, openRestore: @escaping () -> Void, putBack: @escaping () -> Void,
                    leave: @escaping () -> Void) {
            self.show = show; self.notNow = notNow; self.openRestore = openRestore; self.putBack = putBack; self.leave = leave
        }
    }
    @ObservedObject var live: LiveValue<DefaultProfileOffer?>
    let actions: Actions
    @Environment(\.face) private var face

    public init(live: LiveValue<DefaultProfileOffer?>, actions: Actions) { self.live = live; self.actions = actions }

    public var body: some View {
        switch live.value {
        // a move that stopped part way comes first: its files are written, and only its restore can finish or undo them
        case .unfinished(let back)?: unfinished(back)
        case .quiet(let name)?: quiet(name)
        case .offer(let name, let title, let why)?: offer(name, title, why)
        case nil: EmptyView()
        }
    }

    private func offer(_ name: String, _ title: String, _ why: String) -> some View {
        SCard(title: "Make the default profile", info: "One time, and never automatic. \(title). It moves \(name)'s sessions to the usual Claude app, with a backup first and nothing overwritten, and has an Undo. \"Not now\" folds this card to one line; the button also stays on the profile's Claude window card.") {
            VStack(alignment: .leading, spacing: 8) {
                Text(why).font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Default profile", action: actions.show).buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize()
                        .help("Make the default profile")
                    Button("Not now", action: actions.notNow)
                        .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func quiet(_ name: String) -> some View {
        SCard(title: "Default profile", info: "The profile on ~/.claude with the usual Claude app is what Claude shows when opened directly. \(name) uses its own window.") {
            // the key under the words, so the card never outgrows a 340 pt column
            SRow(label: "Opens directly", first: true, stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Not \(name)'s window").font(.system(size: 12)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Default profile", action: actions.show).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                        .help("Make the default profile")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A move that changed the profile and wasn't finished or undone. With files written, only that restore's page can finish
    /// or undo them (never "Put it back": the window kind stays with the files).
    private func unfinished(_ back: Int?) -> some View {
        SCard(title: "The move stopped", info: "The move to the default profile stopped: cl_audit stopped part way through it. Its restore keeps a receipt of every file it wrote, so it can be finished or undone, though Undo may not bring everything back; the profile's window kind goes back only with an Undo.") {
            VStack(alignment: .leading, spacing: 8) {
                if let back {
                    Text("\(back) \(back == 1 ? "file is" : "files are") already in the usual app's data. Open the restore to finish the move or undo it.")
                        .font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Open the restore", action: actions.openRestore).buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize()
                        leave
                    }
                } else {
                    Text("Nothing was moved. Put the profile back as it was, then start again if you like.")
                        .font(.system(size: 12)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Put it back", action: actions.putBack).buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize()
                        leave
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var leave: some View {
        Button("Leave it as it is", action: actions.leave).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
    }
}

// MARK: - The page's values

/// What would move, counted.
public struct DefaultMoveCounts: Equatable {
    public var entries: Int, tasks: Int, groups: Int
    /// In the usual app now, and of the old window's: there unchanged, there and different.
    public var inUsual: Int, same: Int, clash: Int
    public var transcripts: Int
    /// What Claude Code would delete once it is there, and its (i); nil: nothing.
    public var wouldDelete: String?
    public var wouldDeleteInfo: String

    public init(entries: Int, tasks: Int, groups: Int, inUsual: Int, same: Int, clash: Int, transcripts: Int, wouldDelete: String?, wouldDeleteInfo: String) {
        self.entries = entries; self.tasks = tasks; self.groups = groups; self.inUsual = inUsual; self.same = same; self.clash = clash
        self.transcripts = transcripts; self.wouldDelete = wouldDelete; self.wouldDeleteInfo = wouldDeleteInfo
    }
}

/// How far the move is.
public struct DefaultMoveValue: Equatable {
    public enum Phase: Equatable { case ready, signingIn, closing, backingUp, moving, done, failed(String), undone }
    /// At .moving, its restore stopped part way, being undone or left as it is.
    public enum Halt: Equatable { case stopped, undoing, left }
    /// What the restore wrote, by its receipt.
    public struct Written: Equatable {
        public var back: Int, changed: Int, inUse: Int
        public init(back: Int, changed: Int, inUse: Int) { self.back = back; self.changed = changed; self.inUse = inUse }
    }

    public var phase: Phase
    public var halt: Halt?
    /// The profile is on ~/.claude already: only its window's data moves.
    public var windowOnly: Bool
    /// The profile the offer is about ("the profile" without a name), and the default one's (nil: not made yet; may be empty).
    public var name: String
    public var target: String?
    public var title: String
    public var why: String
    public var steps: [String]
    public var settings: [String]
    public var filesDone: Int
    public var filesTotal: Int
    /// The restore's receipt; nil: none yet.
    public var written: Written?
    public var note: String?
    /// Why the move can't be undone any more; nil: it can.
    public var undoRefused: String?
    public var nothingToMove: Bool
    /// The restore has a page to show.
    public var hasRestore: Bool
    /// The old profile was kept as a standby account or removed; and whether it can be kept.
    public var oldDone: Bool
    public var canKeepOld: Bool
    /// What is said when an earlier import into the old window was carried over.
    public var importNote: String

    public init(phase: Phase, halt: Halt?, windowOnly: Bool, name: String, target: String?, title: String, why: String, steps: [String], settings: [String],
                filesDone: Int, filesTotal: Int, written: Written?, note: String?, undoRefused: String?, nothingToMove: Bool, hasRestore: Bool,
                oldDone: Bool, canKeepOld: Bool, importNote: String) {
        self.phase = phase; self.halt = halt; self.windowOnly = windowOnly; self.name = name; self.target = target; self.title = title
        self.why = why; self.steps = steps; self.settings = settings; self.filesDone = filesDone; self.filesTotal = filesTotal
        self.written = written; self.note = note; self.undoRefused = undoRefused; self.nothingToMove = nothingToMove
        self.hasRestore = hasRestore; self.oldDone = oldDone; self.canKeepOld = canKeepOld; self.importNote = importNote
    }
}

public struct DefaultMoveActions {
    let start: () -> Void
    let notNow: () -> Void
    let showTerminal: () -> Void
    let cancel: () -> Void
    let showRestore: () -> Void
    let undo: () -> Void
    /// Back to the settings: the default profile's page once done, General otherwise.
    let back: () -> Void
    let keepOld: () -> Void
    let removeOld: () -> Void
    /// Counts what would move; whether an earlier import was carried over.
    let count: () async -> DefaultMoveCounts
    let carried: () async -> Bool

    public init(start: @escaping () -> Void, notNow: @escaping () -> Void, showTerminal: @escaping () -> Void, cancel: @escaping () -> Void,
                showRestore: @escaping () -> Void, undo: @escaping () -> Void, back: @escaping () -> Void, keepOld: @escaping () -> Void,
                removeOld: @escaping () -> Void, count: @escaping () async -> DefaultMoveCounts, carried: @escaping () async -> Bool) {
        self.start = start; self.notNow = notNow; self.showTerminal = showTerminal; self.cancel = cancel; self.showRestore = showRestore
        self.undo = undo; self.back = back; self.keepOld = keepOld; self.removeOld = removeOld; self.count = count; self.carried = carried
    }
}

// MARK: - The page

public struct DefaultProfilePage: View {
    @ObservedObject var live: LiveValue<DefaultMoveValue>
    let actions: DefaultMoveActions
    let consentApp: ConsentApp
    var width: CGFloat = 980
    var counts: DefaultMoveCounts? = nil                 // renders only
    @State private var preview: DefaultMoveCounts?
    var importCarried: Bool? = nil                       // renders only
    /// An import made earlier into the old window's data was carried over by this move (said only then).
    @State private var carried = false
    @Environment(\.face) private var face
    /// Making the default profile waiting for consent (Experimental.swift): it starts only from the sheet's Continue.
    @State private var consent: ConsentRequest?

    public init(live: LiveValue<DefaultMoveValue>, actions: DefaultMoveActions, consent: ConsentApp, width: CGFloat = 980,
                counts: DefaultMoveCounts? = nil, importCarried: Bool? = nil) {
        self.live = live; self.actions = actions; self.consentApp = consent; self.width = width; self.counts = counts; self.importCarried = importCarried
    }

    private var v: DefaultMoveValue { live.value }

    public var body: some View {
        let v = v
        return VStack(alignment: .leading, spacing: 12) {
            ExperimentalPanel(flow: "Making the default profile")
            Text(title(v)).font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
            topBar(v)
            SettingsColumns(width: width, groups: [[AnyView(whyCard(v)), AnyView(movesCard(v)), AnyView(settingsCard(v))],
                                                  [AnyView(stepsCard(v)), AnyView(resultCard(v))]])
        }
        .experimentalConsent($consent, app: consentApp)
        .task { if counts == nil { preview = await actions.count() }; carried = await actions.carried() }
    }

    private func title(_ v: DefaultMoveValue) -> String {
        switch v.phase {
        case .done: return "\(v.target ?? v.name) is the default profile"
        case .undone: return "Undid the move to the default profile"
        default: return v.title
        }
    }

    // MARK: the line at the top

    private func topLine(_ v: DefaultMoveValue) -> DisplayWords {
        let count = stepCount(v), second = v.windowOnly ? 1 : 2
        switch v.phase {
        case .ready: return DisplayWords(text: "Offer", dim: "· nothing changed yet · built not to overwrite", tone: .normal)
        case .signingIn: return DisplayWords(text: "Signing in ●", dim: "· step 1 of \(count) · Claude Code in Terminal", tone: .mint)
        case .closing: return DisplayWords(text: "Moving ●", dim: "· step \(second) of \(count) · the windows close", tone: .mint)
        case .backingUp: return DisplayWords(text: "Moving ●", dim: "· step \(second) of \(count) · the backups", tone: .mint)
        case .moving:
            // (the page stays at .moving when its restore stopped, is being undone or was left as it is: say that, not
            // "Moving"; never "nothing undone": a partial Undo (transcripts held by a running session) also lands here)
            switch v.halt {
            case .left?: return DisplayWords(text: "Left as it is", dim: "· what the move did stays as it is", tone: .normal)
            case .stopped?: return DisplayWords(text: "Stopped", dim: "· part way · what came back is kept", tone: .warn)
            case .undoing?: return DisplayWords(text: "Undoing ●", dim: "· taking back what came back", tone: .mint)
            case nil: return DisplayWords(text: "Moving ●", dim: "· step 3 of \(count) · \(v.filesDone) of \(v.filesTotal) files", tone: .mint)
            }
        case .done:
            let added = v.written.map { "\($0.back) files added" } ?? "the window kind changed"
            let changed = v.written?.changed ?? 0
            return DisplayWords(text: "Moved", dim: "· \(added) · nothing overwritten" + (changed > 0 ? " · \(changed) listed" : ""), tone: .ok)
        case .failed: return DisplayWords(text: "Stopped", dim: "· nothing moved", tone: .warn)
        case .undone: return DisplayWords(text: "Undone", dim: "· the window kind is as it was", tone: .normal)
        }
    }

    private func stepCount(_ v: DefaultMoveValue) -> Int { v.windowOnly ? 3 : 4 }

    private func topBar(_ v: DefaultMoveValue) -> some View {
        let t = topLine(v)
        let display = DisplayWindow(text: t.text, dim: DisplayWindow.narrowed(t.dim, width: width), tone: t.tone, height: 24, size: 10)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { display; Spacer(minLength: 6); topKeys(v) }
            VStack(alignment: .leading, spacing: 8) { display; HStack(spacing: 10) { topKeys(v) } }
            VStack(alignment: .leading, spacing: 8) { display; VStack(alignment: .leading, spacing: 8) { topKeys(v) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func topKeys(_ v: DefaultMoveValue) -> some View {
        switch v.phase {
        case .ready, .failed:
            Button("Make default") { consent = ConsentRequest(flow: "Making the default profile") { actions.start() } }.buttonStyle(.pill(FaceTheme.ledOn, compact: true))
                .help("Make the default profile")
                .disabled(preview == nil && counts == nil)
            Button("Not now", action: actions.notNow)
                .buttonStyle(PillButtonStyle(tint: nil, compact: true))
        case .signingIn:
            Button("Show Terminal", action: actions.showTerminal).buttonStyle(PillButtonStyle(tint: nil, compact: true))
            Button("Cancel", action: actions.cancel).buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .closing:
            Button("Cancel", action: actions.cancel).buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .backingUp:
            EmptyView()
        case .moving:
            if v.hasRestore { Button("Show the restore", action: actions.showRestore).buttonStyle(PillButtonStyle(tint: nil, compact: true)) }
        case .done:
            if v.undoRefused == nil { Button("Undo this move", action: actions.undo).buttonStyle(PillButtonStyle(tint: nil, compact: true)) }
            Button("‹ Back", action: actions.back).buttonStyle(.pill(FaceTheme.ledOn, compact: true))
                .help("Back to the settings")
        case .undone:
            Button("‹ Back", action: actions.back).buttonStyle(.pill(FaceTheme.ledOn, compact: true))
                .help("Back to the settings")
        }
    }

    // MARK: cards

    private func value(_ t: String) -> some View {
        Text(t).font(.system(size: 12.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func whyCard(_ v: DefaultMoveValue) -> some View {
        SCard(title: "Why", info: "The default profile is the one on ~/.claude with the usual Claude app: what Claude shows when it is opened from the Dock or Applications, and what the claude command in Terminal uses. Profiles you add later get their own folders and windows.") {
            VStack(alignment: .leading, spacing: 8) {
                // (after the move, what was so is said in the past tense)
                let done = v.phase == .done
                Text(v.why).font(.system(size: 12.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true)
                SRowLine(text: v.windowOnly
                         ? (done ? "\(v.name) was already on ~/.claude, so there was no sign-in step and no transcript to move: only the window's data."
                                 : "\(v.name) is already on ~/.claude, so there is no sign-in step and no transcript to move: only the window's data.")
                         : (done ? "Claude Code was signed into ~/.claude first (its own sign-in, in Terminal). cl_audit never moves or copies a sign-in."
                                 : "Claude Code is signed into ~/.claude first (its own sign-in, in Terminal). cl_audit never moves or copies a sign-in."))
            }
            .padding(.vertical, 4)
        }
    }

    private func movesCard(_ v: DefaultMoveValue) -> some View {
        let p = counts ?? preview, name = v.name
        return SCard(title: "What moves", info: "Counted from \(name)'s own window folder against the usual app's data now, by session id. Every Code-tab entry and the sidebar arrangement move, not only an import's. An entry the usual app has already is meant to stay as it is, and is listed.") {
            if let p {
                SRow(label: "Sessions list", first: true, stacked: true) {
                    value("\(n(p.entries, "entry", "entries")) in \(name)'s window\(p.tasks > 0 ? " · \(n(p.tasks, "scheduled task", "scheduled tasks"))" : "")\(p.groups > 0 ? " · \(n(p.groups, "sidebar group", "sidebar groups"))" : "")")
                }
                SRow(label: "Already in the usual app", stacked: true) {
                    value(p.inUsual == 0 ? "none" : "\(n(p.inUsual, "entry", "entries")) there now, \(p.same) of them \(name)'s, unchanged (nothing to do)\(p.clash > 0 ? " · \(p.clash) of \(name)'s differ from what is there: what is there stays, listed" : "")")
                }
                if !v.windowOnly {
                    SRow(label: "Transcripts", stacked: true) { value("\(n(p.transcripts, "transcript", "transcripts")) go into ~/.claude/projects (never over one that is there)") }
                    if let deleted = p.wouldDelete {
                        SRow(label: "Would be deleted", info: p.wouldDeleteInfo, stacked: true) { value(deleted) }
                    }
                }
                SRowLine(text: "Both windows close first, and a backup of each is made. Nothing is deleted from \(name)'s window folder. When the move is done, the usual Claude window opens again if it was open (or to arrange the sidebar); \(name)'s own window stays closed.")
            } else {
                SRow(label: "What moves", first: true, stacked: true) { value("counting…") }
            }
        }
    }

    private func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }

    private func settingsCard(_ v: DefaultMoveValue) -> some View {
        SCard(title: "What each setting becomes", info: "Settings that depend on the kind of Claude window. After the move \(v.name) opens the usual Claude app; the rest of the profile (name, look, Dock icon, alerts) is as it was.") {
            VStack(alignment: .leading, spacing: 5) {
                // from the profile as the offer saw it: its switches are the ones that stay, and its old window folder is named
                ForEach(Array(v.settings.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 11.5)).foregroundStyle(face.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !v.windowOnly {
                    // before the move the ~/.claude profile may not exist yet; after it, it does
                    let after = v.phase == .done
                    SRowLine(text: after ? "The default profile is \(v.target ?? "the ~/.claude profile"), on ~/.claude, with the usual Claude app."
                             : v.target != nil ? "The default profile is \(v.target ?? ""), on ~/.claude, with the usual Claude app."
                             : "The default profile is a new profile on ~/.claude, made in step 1, with the usual Claude app.")
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: steps

    private enum StepState { case pending, current, done, stopped, left }

    /// At .moving, its restore stopped part way, being undone or left as it is (the top line says which): what step 3 and the
    /// Result say then, in the top line's words, never a spinner or "working…" while nothing runs. nil: it moves, or another phase.
    private struct Halted { var step: String; var result: String; var state: StepState }

    private func halted(_ v: DefaultMoveValue) -> Halted? {
        guard v.phase == .moving else { return nil }
        switch v.halt {
        case .stopped?: return Halted(step: "Stopped part way · what came back is kept", result: "Stopped part way: what came back is kept. Finish or Undo it on the restore's page.", state: .stopped)
        case .undoing?: return Halted(step: "Undoing · taking back what came back", result: "Undoing: taking back what came back.", state: .current)
        case .left?: return Halted(step: "Left as it is · what the move did stays as it is", result: "Left as it is: what the move did stays as it is.", state: .left)
        case nil: return nil
        }
    }

    private func states(_ v: DefaultMoveValue) -> [StepState] {
        let count = stepCount(v)
        var out = [StepState](repeating: .pending, count: count)
        func upTo(_ done: Int, current: Int?) { for i in 0..<count { out[i] = i < done ? .done : i == current ? .current : .pending } }
        let w = v.windowOnly
        switch v.phase {
        case .ready, .failed, .undone: break
        case .signingIn: upTo(0, current: 0)
        case .closing, .backingUp: upTo(w ? 0 : 1, current: w ? 0 : 1)
        // windowOnly: the backups, the profile switched to the usual app (saved before the restore), then the restore
        case .moving: upTo(2, current: 2); if let h = halted(v) { out[2] = h.state }
        case .done: upTo(3, current: w ? nil : (v.oldDone ? nil : 3)); if !w, v.oldDone { out[3] = .done }
        }
        return out
    }

    private func stepsCard(_ v: DefaultMoveValue) -> some View {
        let st = states(v)
        let h = halted(v)
        return SCard(title: "Steps", info: "Cancel works until the first file is written; a stopped move keeps what is back (Finish or Undo on the restore's page). Undo this move is meant to take back what it added and put the window kind back; it may not bring everything back.") {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(v.steps.enumerated()), id: \.offset) { i, text in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(st[i])
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(i + 1) · \(text)").font(.system(size: 12)).foregroundStyle(st[i] == .pending ? face.muted : face.text)
                                .fixedSize(horizontal: false, vertical: true)
                            if i == 2, let h {
                                Text(h.step).font(.system(size: 11)).foregroundStyle(h.state == .stopped ? face.caution : face.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if let note = v.note { Text(note).font(.system(size: 11)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true) }
                if v.phase == .done, let why = v.undoRefused {
                    Text(why).font(.system(size: 11)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                }
                if case .failed(let why) = v.phase { Text(why).font(.system(size: 11)).foregroundStyle(face.danger).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder private func marker(_ s: StepState) -> some View {
        switch s {
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(FaceTheme.ledOn)
        case .current: ProgressView().controlSize(.mini)
        case .pending: Image(systemName: "circle").font(.system(size: 12)).foregroundStyle(face.muted)
        case .stopped: Image(systemName: "exclamationmark.circle.fill").font(.system(size: 12)).foregroundStyle(face.caution)
        case .left: Image(systemName: "minus.circle").font(.system(size: 12)).foregroundStyle(face.muted)
        }
    }

    // MARK: the result

    @ViewBuilder private func resultCard(_ v: DefaultMoveValue) -> some View {
        if v.phase == .done || v.phase == .moving {
            SCard(title: "Result", info: "What the restore wrote (its receipt is in cl_audit's folder, restores/): what is back, what stayed as it was, and what Undo takes back.") {
                VStack(alignment: .leading, spacing: 8) {
                    // by the receipt: what the restore wrote, not what the preview counted. Stopped, undoing or left: the top
                    // line's words first (and, where nothing runs, what it wrote so far)
                    if let h = halted(v) {
                        value(h.result)
                        if h.state != .current, let r = v.written { value("What it wrote: " + Self.resultWords(r)) }
                    } else if let r = v.written {
                        value(Self.resultWords(r))
                    } else if v.phase == .moving {
                        value("working…")
                    } else if v.nothingToMove {
                        value("There was nothing in \(v.name)'s window folder to move; only the window kind changed.")
                    } else {
                        value("Done.")
                    }
                    if importCarried ?? carried { SRowLine(text: v.importNote) }
                    if v.phase == .done, !v.windowOnly { oldProfile(v) }
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// What the restore wrote, by its receipt; a part that is zero says nothing.
    static func resultWords(_ r: DefaultMoveValue.Written) -> String {
        var parts = ["\(r.back) \(r.back == 1 ? "file" : "files") added"]
        if r.changed > 0 { parts.append("\(r.changed) already in the usual app and different: left as \(r.changed == 1 ? "it is" : "they are"), listed on the restore's page") }
        if r.inUse > 0 { parts.append("\(r.inUse) held by a running session: left alone") }
        return parts.joined(separator: " · ")
    }

    private func oldProfile(_ v: DefaultMoveValue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(v.name) now").font(.system(size: 11, weight: .semibold)).foregroundStyle(face.muted)
            if v.oldDone {
                value("Done.")
            } else {
                if v.canKeepOld {
                    HStack(spacing: 8) {
                        Button("Keep as standby", action: actions.keepOld).buttonStyle(.pill(FaceTheme.ledOn, compact: true)).fixedSize()
                            .help("Keep \(v.name) as a standby account")
                    }
                    SRowLine(text: "Its account is remembered on the default profile, signed out: switching to it signs it in on the default profile's folder. Its own folder is meant to stay as it is, with its sessions and settings.")
                }
                HStack(spacing: 8) {
                    Button("Remove \(v.name)", action: actions.removeOld).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                }
                SRowLine(text: v.canKeepOld ? "Removing signs its folder out of Claude Code, and asks about deleting it. After either choice this move can't be undone."
                         : "The default profile already has this account, so it can't stand by. Removing signs its folder out of Claude Code, and asks about deleting it. After that this move can't be undone.")
            }
        }
    }
}

// MARK: - Shared with the other pages

/// The small mark of a profile on its own Claude window, on its dashboard card (the usual Claude app's profile has none), so two
/// profiles are told apart at a glance.
public struct OwnWindowMark: View {
    let words: String
    @Environment(\.face) private var face

    public init(words: String) { self.words = words }

    public var body: some View {
        Text(words).font(.system(size: 9, weight: .semibold)).textCase(.uppercase).tracking(0.6)
            .foregroundStyle(face.muted).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(face.text.opacity(0.08)))
            .help("This profile opens its own Claude window, with its own sessions. Claude opened from the Dock or Applications is another window.")
    }
}

extension DisplayWindow {
    /// The display never wraps, so on a narrow page its second half keeps only its first part ("· nothing written yet ·
    /// nothing is ever overwritten" becomes "· nothing written yet"), which always fits a 340 pt column.
    public static func narrowed(_ dim: String?, width: CGFloat) -> String? {
        guard width < 460, let dim else { return dim }
        let bare = dim.hasPrefix("· ") ? String(dim.dropFirst(2)) : dim
        guard let first = bare.components(separatedBy: " · ").first else { return dim }
        return "· " + first
    }
}
