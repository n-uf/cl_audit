// audit_ui · one switch of a profile to another of its accounts, from before anything happens to the outcome. A switch signs Claude Code in
// again on the profile's own folder, as the other account: the page says what that changes (Claude Code on that folder, sessions running
// now included) and what doesn't. The run is the app's (Sources/SwitchRunner.swift, SwitchPage.swift).
//
//   Ready        the account in use (lit) and the one picked; Switch to ultra-2
//   Waiting      Terminal shows Claude Code's sign-in; the folder is looked at every 2 s, for 10 minutes
//   Reached      Main works on ultra-2 · ultra-1 on standby
//   Other        signed in as ultra-3, not ultra-2: the profile is on ultra-3 now (another profile's too: shared seats)
//   Timed out    no sign-in in 10 minutes: nothing changed
//
// Display colours, one meaning each: green = in use; mint = switching and the account switched to; amber = waiting for
// you, or a warning; red = something failed. Only the account in use is lit.
import AddressPrivacy
import CLUI
import ProfileCore
import SwiftUI

/// A switch of a profile to another of its accounts: what the page shows of it.
public struct SwitchValue {
    public enum Phase: Equatable { case ready, closing, moving, waiting, reached, other(String), timedOut, failed, undone }

    /// The account in use, as the profile's card draws it.
    public struct InUse {
        public var address = "", detail = ""
        /// Its lamp: its numbers read fine.
        public var lit = false
        public var line: String?
        public var limits: [Limit] = []
        public var credits: Credits?
        public var creditsOld = false
        public var design: PanelDesign = .segments
        public var timeGone: TimeGoneLook = .mark
        /// In place of the numbers while there are none.
        public var none = ""
        public init() {}
    }

    public struct Standby: Identifiable, Equatable {
        public let id: String, address: String, plan: String?
        /// When it was last used, and what the switch still needs.
        public let words: String, missing: String?
        /// Its account is known: it can be picked.
        public let known: Bool
        public init(id: String, address: String, plan: String?, words: String, missing: String?, known: Bool) {
            self.id = id; self.address = address; self.plan = plan; self.words = words; self.missing = missing; self.known = known
        }
    }

    public var phase: Phase = .ready
    /// A sign-in again on the account in use (no standby account picked).
    public var again = false
    public var title = ""
    /// The line at the top; nil: none.
    public var top: DisplayWords?
    public var name = ""
    /// The account it goes to (or went to) and the one it came from, short; the one wanted, as a sentence names it.
    public var to = "", from = "", wanted = ""
    /// Claude Code is on the account wanted and the Claude app still on this one.
    public var appStillOn: String?
    public var folder = "", windowWords = "", hasWindow = true
    public var inUse = InUse()
    /// The accounts to pick from, the one picked, and the one it was on before (never the one in use).
    public var picks: [Standby] = [], picked = ""
    public var before: Standby?
    /// The one it was on before, to switch back to, as a sentence names it.
    public var cameFrom: String?
    public var canUndo = false
    /// It was refused before anything started; it stopped in the backup or the move.
    public var notStarted = false, partWay = false
    /// The switch moves sessions; a receipt says what it wrote down; Claude Code is on the account already.
    public var moves = false, hasReceipt = false, finishLine = false
    /// The picked account's sign-in is known, or its address at least.
    public var known = true, canStart = true
    /// "3 Code-tab sessions and 1 scheduled task": what the plan moves, what was written down as moved, and what is still moved.
    public var planned = "", moved = "", movedShown = "", plansTasks = false
    /// What changes for Claude Code, before it starts.
    public var codeWords = ""
    /// The lines under what changes: the plan's, once done, with nothing changed; and what the window does.
    public var planNote: String?, doneNote: String?, nothingNote: String?, windowNote: String?
    public var staysLine = ""
    /// How far each step got, first to last.
    public var steps: [FlowStepState] = []
    public var check: DisplayWords?
    /// The account picked is another profile's too.
    public var sharedNote: String?
    public var status: String?
    public init() {}
}

public struct SwitchActions {
    public var start: () -> Void = {}, retry: () -> Void = {}, cancel: () -> Void = {}, undo: () -> Void = {}
    /// Another account picked; back to the account before.
    public var pick: (_ standby: String) -> Void = { _ in }, switchBack: () -> Void = {}
    /// To the profile's settings.
    public var leave: () -> Void = {}
    public var showTerminal: () -> Void = {}
    public init() {}
}

public struct SwitchPage: View {
    @ObservedObject var live: LiveValue<SwitchValue>
    let actions: SwitchActions
    let claudeMissing: () -> ClaudeMissingLine
    let privacy: AddressPrivacy
    let consent: ConsentApp
    let width: CGFloat

    public init(live: LiveValue<SwitchValue>, actions: SwitchActions, claudeMissing: @escaping () -> ClaudeMissingLine, privacy: AddressPrivacy,
                consent: ConsentApp, width: CGFloat) {
        self.live = live; self.actions = actions; self.claudeMissing = claudeMissing; self.privacy = privacy; self.consent = consent; self.width = width
    }

    /// The tone of the note about an account another profile has too: a fact, never a fault (muted, never amber).
    public static let sharedNoteTone: BoxNote.Tone = .muted

    public var body: some View {
        SwitchPageBody(v: live.value, actions: actions, claudeMissing: claudeMissing, privacy: privacy, consentApp: consent, width: width)
    }
}

private struct SwitchPageBody: View {
    let v: SwitchValue
    let actions: SwitchActions
    let claudeMissing: () -> ClaudeMissingLine
    let privacy: AddressPrivacy
    let consentApp: ConsentApp
    let width: CGFloat
    @Environment(\.face) private var face
    /// A switch (or its retry) waiting for consent (Experimental.swift): it starts only from the sheet's Continue.
    @State private var consent: ConsentRequest?

    private var name: String { v.name }
    private var again: Bool { v.again }
    private var to: String { v.to }
    private var from: String { v.from }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ExperimentalPanel(flow: "Account switching")
            Text(v.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(face.text)
            if let t = v.top { FlowTop(words: t, width: width) { topKeys } }
            // once undone, no steps: ticked steps would read as if the move had happened
            SettingsColumns(width: width, groups: [[AnyView(accountsCard)],
                                                   v.phase == .undone ? [AnyView(changesCard)] : [AnyView(changesCard), AnyView(stepsCard)]])
        }
        .experimentalConsent($consent, app: consentApp)
    }

    @ViewBuilder private var topKeys: some View {
        switch v.phase {
        case .waiting:
            Button("Cancel") { actions.cancel() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .reached:
            if !again, let back = v.cameFrom {
                Button("Switch back") { actions.switchBack() }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true))
                    .help("Switch back to \(back)")
            }
            Button("‹ Back") { actions.leave() }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).help("Back to \(name)'s settings")
        case .other(let e):
            Button(again ? "Sign in" : "Sign in as \(to) again") { if again { actions.retry() } else { consent = ConsentRequest(flow: "Account switching") { actions.retry() } } }
                .buttonStyle(.pill(FaceTheme.ledOn, compact: true))
            if v.canUndo { undoKey }
            if !v.canUndo {
                Button("Keep \(e)") { actions.leave() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            }
        case .timedOut, .failed:
            // (an earlier switch that stopped half way: Undo and Leave it as it is are what moves it on, not another try)
            if !(v.notStarted && v.canUndo) {
                Button("Try again") { if again { actions.retry() } else { consent = ConsentRequest(flow: "Account switching") { actions.retry() } } }
                    .buttonStyle(.pill(FaceTheme.ledOn, compact: true))
            }
            if v.canUndo { undoKey }
            Button("‹ Back") { actions.leave() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).help("Back to \(name)'s settings")
        case .closing:
            Button("Cancel") { actions.cancel() }.buttonStyle(.pill(FaceTheme.ledRed, compact: true))
        case .undone:
            Button("‹ Back") { actions.leave() }.buttonStyle(.pill(FaceTheme.ledOn, compact: true)).help("Back to \(name)'s settings")
        case .ready, .moving:
            EmptyView()
        }
    }

    /// Undo the move: the sessions back under the account in use (the window must be closed; it is, until the sign-in ends).
    private var undoKey: some View {
        Button("Undo the move") { actions.undo() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
            .help("Puts \(name)'s sessions and scheduled tasks back under \(from), from the switch's receipt. Quit \(name)'s Claude window first if it's open.")
    }

    // MARK: accounts: NOW lit, TO picked (in mint)

    private var accountsCard: some View {
        SCard(title: "Accounts", info: "The account \(name) works on now, with its limits, and the one it switches to. A standby account isn't read, so it shows no limits: only when it was last used here.") {
            VStack(alignment: .leading, spacing: 12) {
                labelled("Now") { inUseBox }
                if v.phase == .reached, !again {
                    if let was = v.before { labelled("Before") { standbyBox(was, selected: false) } }
                } else if !again {
                    let list = v.picks
                    labelled(v.phase == .ready ? "To" : v.phase == .waiting ? "Next" : "Wanted") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(list) { s in standbyBox(s, selected: s.id == v.picked) }
                            if v.phase == .ready, list.count > 1 {
                                Text("The one offered first is on top. Click another to switch to it instead.")
                                    .font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func labelled<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(1.4).textCase(.uppercase)
                .foregroundStyle(face.muted).lineLimit(1).fixedSize().frame(width: 56, alignment: .leading).padding(.top, 12)
            content()
        }
    }

    private var inUseBox: some View {
        // the account in use, its lamp, the one line and the numbers: the profile's one value, as the card draws it
        let u = v.inUse
        // the in-use well, as in Settings ▸ Accounts; resting (the unlit shade) while a standby box below is the selected one,
        // so only one box is dark
        return AccountBox(lamp: u.lit ? FaceTheme.ledOn : nil, badge: "In use", badgeTone: u.lit ? .ok : .warn, detail: u.detail,
                          inUse: true, rest: !again && v.phase != .reached) {
            BoxText(text: u.address, role: .title, privacy: privacy)
        } content: {
            if let n = u.line { BoxText(text: n, role: .note, privacy: privacy) }
            if u.limits.contains(where: { $0.p != nil }) {
                CardLimits(limits: u.limits, design: u.design, credits: u.credits, fullBox: false, creditsOld: u.creditsOld, look: u.timeGone)
            } else {
                BoxText(text: u.none, role: .note, privacy: privacy)
            }
        }
    }

    /// Text in an account box, coloured by the face the box sets for its content (a selected box is dark glass on every
    /// face): read here from the environment, never taken from the page's own.
    private struct BoxText: View {
        enum Role { case title, softTitle, note }
        let text: String
        let role: Role
        let privacy: AddressPrivacy
        @Environment(\.face) private var face
        /// A title is the REAL address (or an account id's label): while addresses are hidden it is drawn as AddressPrivacy's
        /// stand-in and read as "hidden address", never as a mask of itself (a title that is no address is plain).
        @ViewBuilder private func title(_ color: Color) -> some View {
            AccountValue(text: text, size: 13, privacy: privacy)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(color).lineLimit(1).truncationMode(.tail)
        }
        var body: some View {
            switch role {
            case .title: title(face.text)
            case .softTitle: title(face.soft)
            case .note: Text(text).font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A standby account: its address, plan and when it was last in use. No limits: it isn't read.
    private func standbyBox(_ s: SwitchValue.Standby, selected: Bool) -> some View {
        let pickable = v.phase == .ready && !selected && s.known
        func box(_ lit: String?) -> some View {
            AccountBox(lamp: nil, badge: "Standby", detail: s.plan,
                       unlit: !selected, selected: selected, litBadge: lit) {
                BoxText(text: s.address, role: selected ? .title : .softTitle, privacy: privacy)
            } content: {
                BoxText(text: s.words, role: .note, privacy: privacy)
                // Terminal's account, always offered: what the switch still needs, before it is pressed
                if let why = s.missing { BoxText(text: why, role: .note, privacy: privacy) }
            }
        }
        // the lit badge while it's going: "Switching to" when the address fits beside it in the box's own width, else the
        // short "To"; once it has ended the account wanted is still a standby account, and says so
        let going = selected && (v.phase == .ready || v.phase == .waiting)
        return Group {
            if going {
                ViewThatFits(in: .horizontal) { box("Switching to"); box("To") }
            } else {
                box(nil)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard pickable else { return }
            actions.pick(s.id)
        }
    }

    // MARK: what changes, and what doesn't

    @ViewBuilder private var changesCard: some View {
        if again { againCard } else { switchChanges }
    }

    /// A sign-in again on the account in use: the same account, so nothing moves to anything.
    private var againCard: some View {
        SCard(title: "What changes", info: "Sign in: Claude Code's own sign-in on \(name)'s folder, as the account in use, in Terminal, finished in the browser. It moves nothing.") {
            SRow(label: "Claude Code", first: true, stacked: true) {
                FlowValue("Claude Code on \(v.folder) logs in as \(to). Sessions and the Claude window are not touched.")
            }
        }
    }

    @ViewBuilder private var switchChanges: some View {
        switch v.phase {
        case .ready, .closing, .moving, .waiting: switchPlan
        case .reached: switchDone
        case .other(let e): switchOther(e)
        case .timedOut, .failed, .undone: switchNothing
        }
    }

    private var changesInfo: String { "A switch moves \(name)'s Claude window sessions and scheduled tasks from the account in use to the other one, inside \(name)'s folder (claude-transplant's way: with a backup first, a receipt and Undo), then signs Claude Code in again on that folder as the other account, in Terminal, finished in the browser. The Claude app's own sign-in is yours to change: cl_audit never signs anything in or out." }

    /// Once it reached the account: what is true now, in the past tense.
    private var switchDone: some View {
        SCard(title: "What changed", info: changesInfo) {
            SRow(label: "Claude Code", first: true, stacked: true) {
                FlowValue("Terminal and editors on \(v.folder) work on \(to) now, sessions that were running included.")
            }
            SRow(label: "Sessions", stacked: true) {
                let w = v.moved
                FlowValue(!v.hasReceipt ? "Nothing moved: none of the Claude window's sessions were on \(from)."
                      : w.isEmpty ? "Nothing moved to \(to); a backup was made first."
                      : "\(w.prefix(1).uppercased() + w.dropFirst()) moved to \(to), with a backup made first. Claude Code's transcripts stayed in \(v.folder).")
            }
            if let appShort = v.appStillOn {
                SRow(label: "Claude window", stacked: true) {
                    FlowValue("Claude Code is on \(to). The Claude app is still on \(appShort): sign it in to \(to) there to finish (\(v.windowWords)). Until then \(appShort) is the account in use.")
                }
            } else if v.hasWindow {
                SRow(label: "Claude window", stacked: true) {
                    FlowValue("Sign it in to \(to) yourself there (\(v.windowWords)): its sessions show on that account.")
                }
            }
            SRow(label: "Stayed", stacked: true) { FlowValue("\(name)'s name, Dock icon, look, folder and settings") }
            if v.appStillOn == nil { SRowLine(text: "\(from) stands by on \(name) now: nothing read, switch back any time.") }
            if let n = v.doneNote { SRowLine(text: n) }
            if let w = v.windowNote { SRowLine(text: w) }
        }
    }

    /// Another account signed in: what the folder is on now, and where the moved sessions are.
    private func switchOther(_ e: String) -> some View {
        SCard(title: "What changed", info: changesInfo) {
            SRow(label: "Claude Code", first: true, stacked: true) {
                FlowValue("Terminal and editors on \(v.folder) signed in as \(e), not \(to).")
            }
            if v.canUndo {
                SRow(label: "Sessions", stacked: true) {
                    let w = v.moved
                    FlowValue((w.isEmpty ? "Part of the move" : w.prefix(1).uppercased() + w.dropFirst()) + " moved to \(to) already. Sign in as \(to) again, or Undo the move to put them back under \(from).")
                }
            }
            if let w = v.windowNote { SRowLine(text: w) }
        }
    }

    /// No sign-in, stopped, or undone: what is where now.
    private var switchNothing: some View {
        SCard(title: "What changed", info: changesInfo) {
            if v.canUndo {
                SRow(label: "Sessions", first: true, stacked: true) {
                    // what the receipt really has moved now (the same numbers as the tile), not the whole plan
                    let w = v.movedShown
                    FlowValue((w.isEmpty ? "Part of the move" : w.prefix(1).uppercased() + w.dropFirst()) + " moved to \(to); Claude Code on \(v.folder) is still on \(from). Try again, or Undo the move to put them back.")
                }
            } else {
                SRow(label: "Nothing", first: true, stacked: true) {
                    FlowValue(v.phase == .undone
                          ? "The move is undone: \(name)'s sessions and scheduled tasks are back under \(from), and Claude Code is still on \(from)."
                          : "\(name) is still on \(from): Claude Code on \(v.folder), its sessions, the Claude window and \(name)'s settings are as they were.")
                }
            }
            // (stopped before the move: nothing was left behind, so the note says nothing of it)
            if let n = v.nothingNote { SRowLine(text: n) }
            if let w = v.windowNote { SRowLine(text: w) }
        }
    }

    private var switchPlan: some View {
        SCard(title: "What changes", info: changesInfo) {
            SRow(label: "Claude Code", first: true, stacked: true) {
                FlowValue(v.codeWords)
            }
            SRow(label: "Sessions", stacked: true) {
                FlowValue(v.moves
                      ? "\(v.planned.prefix(1).uppercased() + v.planned.dropFirst()) move from \(from) to \(to), inside \(name)'s folder, with a backup made first. A session Claude Code is running stays with \(from) until a later switch. Transcripts stay in \(v.folder)."
                      : !v.known ? "Nothing moves now: \(to) hasn't been signed in on this Mac, so its sessions' folder isn't known yet."
                      : "Nothing moves: \(v.planned).")
            }
            if v.hasWindow {
                SRow(label: "Claude window", stacked: true) {
                    FlowValue(v.moves ? "It closes for the move (\(v.windowWords)) and opens again when the switch is done. Sign it in to \(to) yourself there: cl_audit never signs it in or out."
                                : "Its own sign-in stays as it is (\(v.windowWords)): sign it in to \(to) yourself if you like.")
                }
            }
            SRow(label: "Stays", stacked: true) { FlowValue("\(name)'s name, Dock icon, look, folder and settings") }
            SRowLine(text: v.staysLine)
            if let n = v.planNote { SRowLine(text: n) }
            if let w = v.windowNote { SRowLine(text: w) }               // (a Cancel's late-close watch, said here too)
        }
    }

    private var stepsCard: some View {
        let k = v.moves ? 2 : 0
        // stopped part way through the backup or the move (or undone): the plan's counts aren't what was done, so none is shown;
        // once a receipt exists, what it wrote down (tasks that stayed at the move aren't named); the plan's words before
        let moved = v.partWay || v.phase == .undone ? (v.plansTasks ? "the sessions and scheduled tasks" : "the sessions") : v.hasReceipt && !v.moved.isEmpty ? v.moved : v.planned
        return SCard(title: "Steps", info: "When the switch moves sessions: the profile's Claude window closes, a backup is made, the sessions and scheduled tasks move (with a receipt, for Undo). Then Claude Code's own sign-in, and a check of the account it signed in. cl_audit never sees a password or a token. cl_audit itself never reads or writes Keychain items during a switch; Claude Code's own sign-in updates its own item.") {
            claudeMissing()
            VStack(alignment: .leading, spacing: 0) {
                let finishLine = v.finishLine
                if v.moves {
                    step(1, "\(name)'s Claude window closes", finishLine ? "Only that window, by its own quit; it opens again once the sessions have moved."
                                                                        : "Only that window, by its own quit; it stays closed until the sign-in ends.")
                    step(2, "Its sessions move to \(to)", finishLine
                         ? "A backup first, then \(moved), each checked. Undo only if the move stops part way: Claude Code is on \(to) already, so a finished move stays (the backup keeps a copy)."
                         : "A backup first, then \(moved), each checked; a receipt keeps Undo possible.")
                }
                if finishLine {
                    // the finish line: Claude Code signed in to it elsewhere; only the Claude app's sign-in is left
                    step(k + 1, "Claude Code is on \(to) already", "It signed in elsewhere, so no sign-in opens for \(v.folder).")
                    step(k + 2, "Sign the Claude app in to \(to)", "In \(name)'s Claude window, once it opens again: its sessions are there.")
                } else {
                    step(k + 1, "Claude Code's sign-in opens in Terminal", "For \(v.folder), with \(v.wanted) filled in.")
                    step(k + 2, "Finish it in the browser as \(to)", "If the browser is signed in to claude.ai as someone else, switch its account there first.")
                }
                step(k + 3, again ? "cl_audit checks Claude Code's sign-in ended well" : "cl_audit checks the account",
                     finishLine ? "At once: Claude Code is on it already." : "The folder is looked at every 2 seconds, for up to 10 minutes.", check: v.check)
            }
            // the keys, then the line under them: one under the other, never side by side
            VStack(alignment: .leading, spacing: 8) {
                // the account picked is another profile's too (shared seats): said before the switch runs, muted, never a block
                if v.phase == .ready, let note = v.sharedNote {
                    BoxNote(text: note, size: 10.5, tone: SwitchPage.sharedNoteTone)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                keys
                if let line = v.status {
                    Text(line).font(.system(size: 10.5)).foregroundStyle(v.phase == .failed ? face.danger : face.muted)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var keys: some View {
        HStack(spacing: 10) {
            Button("Back") { actions.leave() }.buttonStyle(.plain).foregroundStyle(face.muted)
            Spacer(minLength: 6)
            switch v.phase {
            case .ready:
                Button("Switch to \(to)") { consent = ConsentRequest(flow: "Account switching") { actions.start() } }
                    .buttonStyle(.pill(FaceTheme.ledOn, compact: true))
                    .disabled(!v.canStart)
            case .waiting:
                Button("Show Terminal") { actions.showTerminal() }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true))
            default:
                EmptyView()
            }
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String, check: DisplayWords? = nil) -> some View {
        FlowStep(number: n, state: v.steps.indices.contains(n - 1) ? v.steps[n - 1] : .pending, title: title, detail: detail, check: check)
    }
}
