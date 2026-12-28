// SwitchPage: the app's side of one switch of a profile to another of its accounts: what the page shows of the run (SwitchRunner.swift
// runs it) and of the account in use, the words that name the accounts, and what its keys do. The page is audit_ui's (SwitchPage.swift).
//
// Display colours, one meaning each: green = in use; mint = switching and the account switched to; amber = waiting for
// you, or a warning; red = something failed. Only the account in use is lit.

import AddressPrivacy
import audit_ui
import CLUI
import Foundation
import ProfileCore

extension SwitchPage {
    init(entry: AccountEntry, standby: StandbyAccount, model: SettingsModel, runner: SwitchRunner, width: CGFloat = 980) {
        let page = SwitchFacts(entry: entry, standby: standby, model: model, runner: runner)
        var actions = SwitchActions()
        actions.start = { runner.start(standby) }
        actions.retry = { runner.retry() }
        actions.cancel = { runner.cancel() }
        actions.undo = { runner.undo() }
        actions.pick = { model.showSwitch(AccountEntry.switchKey(entry.id, $0)) }
        actions.switchBack = { if let back = page.cameFrom { model.showSwitch(AccountEntry.switchKey(entry.id, back.id)) } }
        actions.leave = {
            // while the sign-in is waited for, Back only leaves the page: the watch goes on (the tile and the alert say so); else the page
            // starts over the next time it opens
            if !runner.isRunning { runner.reset() }
            model.selection = entry.id
        }
        actions.showTerminal = { _ = Installer.run("/usr/bin/open", ["-a", "Terminal"]) }
        // (its sentences and help name the accounts by the setting: drawn again when it changes)
        self.init(live: LiveValue([model, runner, AddressPrivacy.shared]) { page.value }, actions: actions,
                  claudeMissing: { ClaudeMissingLine(model: model) }, privacy: AddressPrivacy.shared, consent: .audit, width: width)
    }
}

/// What the page is about, read when it is drawn: the profile, the account picked, and the run.
@preconcurrency @MainActor
struct SwitchFacts {
    let entry: AccountEntry
    let standby: StandbyAccount
    let model: SettingsModel
    let runner: SwitchRunner

    private var name: String { entry.name.isEmpty ? "this profile" : entry.name }
    /// A sign-in again on the account in use (no standby account picked).
    private var again: Bool { runner.goal?.again == true }
    /// The account it goes to (or went to), short.
    private var to: String { AccountNames.short(runner.goal.map { $0.wantedEmail.isEmpty ? standby.label : $0.wantedEmail } ?? standby.label) }
    /// The profile's one value (ProfileShow): the in-use box draws it.
    var show: ProfileShow { ProfileShow.load(entry) }
    /// The profile's account as its record says it (AccountResolver).
    var view: AccountView { show.view }
    /// The in-use box's profile as the card has it (the lamp, the line, the numbers): the box draws this.
    var inUseRow: AccountRow { AccountRow(entry: entry, show: show) }

    /// The account it was on before, now on standby (by its ids).
    var cameFrom: StandbyAccount? {
        guard let from = runner.goal?.from else { return nil }
        return entry.standby.first { from.same($0.seat) }
    }

    /// Before it starts, every standby account, the one a full limit offers first on top; once it runs, only the one it
    /// switches to.
    /// Never the account in use (the record's): the same list as every other screen's (`listed(by:)`).
    var pickList: [StandbyAccount] { pickList(view) }
    private func pickList(_ view: AccountView) -> [StandbyAccount] {
        guard runner.phase == .ready else { return [standby] }
        let all = AccountBook.offerOrder(entry.listed(by: view).standby)
        if view.isActive(standby) { return all }
        return all.contains { $0.id == standby.id } ? all : [standby] + all
    }

    /// What this switch moves: the plan it ran with, or (before it starts) one read now. Sessions a running Claude Code
    /// owns are counted when it starts.
    private var plan: SwitchPlan? {
        if let p = runner.planned { return p }
        guard runner.phase == .ready, !again, standby.seat != nil,
              case .success(let p) = SwitchEngine.plan(entry, standby: standby, owned: []) else { return nil }
        return p
    }

    var value: SwitchValue {
        let row = inUseRow, view = row.view, plan = plan, moves = plan?.moves == true || runner.receipt != nil
        // the account it came from, short: the one in use when it began
        let from = AccountNames.short(runner.goal?.from?.email ?? view.numbersOwner ?? "its account")
        let behind = appBehind(view), appShort = AccountNames.short(view.label ?? "another account")
        let wanted = AddressSettings.words(runner.goal?.wantedEmail ?? standby.email)

        var v = SwitchValue()
        v.phase = phase; v.again = again
        v.title = behind ? "Switched Claude Code of \(name) to \(to)"
            : again ? (runner.phase == .reached ? "Signed Claude \(name) in" : "Sign Claude \(name) in") : SwitchPage.phaseTitle(runner.phase, name: name, to: to)
        v.top = topLine(from: from, appBehind: behind ? appShort : nil)
        v.name = name; v.to = to; v.from = from; v.wanted = wanted
        v.appStillOn = behind ? appShort : nil
        v.folder = entry.configDir; v.windowWords = entry.windowWords; v.hasWindow = entry.claudeWindow
        v.inUse = inUse(row)
        v.picks = pickList(view).map { box($0, view) }; v.picked = standby.id
        // never the account in use on standby too: the Claude app may still be on it (not signed in to the new account yet), and then
        // it's in use, not "before"
        v.before = cameFrom.flatMap { view.isActive($0) ? nil : box($0, view) }
        v.cameFrom = cameFrom.map { AddressSettings.words($0.email) }
        v.canUndo = runner.canUndo
        v.notStarted = runner.failedStep == .notStarted
        if case .failed = runner.phase { v.partWay = runner.failedStep == .backup || runner.failedStep == .move }
        v.moves = moves; v.hasReceipt = runner.receipt != nil; v.finishLine = plan?.finishLine == true
        v.known = standby.seat != nil; v.canStart = standby.seat != nil || !standby.email.isEmpty
        v.planned = sessionWords(plan, from: from); v.plansTasks = (plan?.tasks ?? 0) > 0
        v.moved = runner.receipt.map(SwitchPage.receiptWords) ?? ""; v.movedShown = runner.movedShown       // (counted when the receipt changed)
        v.codeWords = AccountBook.switchWords(folder: entry.configDir, email: wanted, isDefault: Account(entry).isDefaultDir)
        v.planNote = SwitchPage.noteLine(runner.moveText, SwitchPage.leftInPlan(left: runner.leftText, moved: SwitchPage.movedForPlanLine(receipt: runner.receipt, phase: runner.phase), plan: plan))
        v.doneNote = SwitchPage.noteLine(runner.moveText, runner.leftText)
        v.nothingNote = SwitchPage.noteLine(runner.moveText, SwitchPage.leftShown(runner.leftText, movedNothing: runner.receipt == nil && runner.phase != .undone))
        v.windowNote = runner.windowText
        v.staysLine = SwitchPage.staysLine(from: from, name: name)
        v.steps = (1...(moves ? 5 : 3)).map { SwitchPage.stepState($0, phase: runner.phase, failedAt: runner.failedStep, moves: moves) }
        v.check = check
        v.sharedNote = SwitchPage.sharedNote(entry: entry, standby: standby, among: model.accounts)
        v.status = status(from: from)
        return v
    }

    private var phase: SwitchValue.Phase {
        switch runner.phase {
        case .ready: return .ready
        case .closing: return .closing
        case .moving: return .moving
        case .waiting: return .waiting
        case .reached: return .reached
        case .other(let e): return .other(AccountNames.short(e))
        case .timedOut: return .timedOut
        case .failed: return .failed
        case .undone: return .undone
        }
    }

    /// After a switch: Claude Code is on the account wanted, but the Claude app (the record's account in use, A's rule) is
    /// still on another one until it's signed in there. Then the page says both, never only "Now on …".
    private func appBehind(_ view: AccountView) -> Bool {
        guard runner.phase == .reached, !again, let a = view.label?.lowercased(),
              let w = runner.goal?.wantedEmail.lowercased(), !w.isEmpty else { return false }
        return a != w && view.numbersOwner?.lowercased() == w
    }

    private func topLine(from: String, appBehind: String?) -> DisplayWords? {
        if let s = SwitchPage.strip(runner.phase, again: again, canUndo: runner.canUndo, started: runner.goal?.started) {
            return DisplayWords(text: s.text, dim: s.dim, tone: s.tone)
        }
        switch runner.phase {
        case .ready: return nil
        case .waiting, .closing, .moving, .failed: return nil       // said by `strip` above
        case .reached:
            if again { return DisplayWords(text: "Signed in", dim: "· \(to)", tone: .ok) }
            if let appBehind { return DisplayWords(text: "Claude Code on \(to)", dim: "· the Claude app still on \(appBehind)", tone: .amber) }
            return DisplayWords(text: "Now on \(to)", dim: "· \(from) on standby", tone: .ok)
        case .other(let e):
            return DisplayWords(text: "Signed in as \(AccountNames.short(e))", dim: "· not \(to)", tone: .amber)
        case .timedOut:
            if runner.canUndo { return DisplayWords(text: "No sign-in", dim: "· sessions on \(to)", tone: .amber) }
            return DisplayWords(text: "No sign-in", dim: "· nothing changed", tone: .amber)
        case .undone: return DisplayWords(text: "Undone", dim: "· still on \(from)", tone: .ok)
        }
    }

    /// The account in use, its lamp, the one line and the numbers: the profile's one value, as the card draws it.
    private func inUse(_ row: AccountRow) -> SwitchValue.InUse {
        var u = SwitchValue.InUse()
        u.address = SwitchPage.inUseName(row.show, expected: row.status?.expectedEmail)
        u.detail = SwitchPage.inUseDetail(plan: row.show.plan)
        u.lit = row.lit; u.line = row.line
        u.limits = row.limits; u.credits = row.usage?.credits; u.creditsOld = row.show.creditsOld()
        u.design = DashboardPrefs.shared.cardStyle; u.timeGone = DashboardPrefs.shared.timeGone.look
        // (in the split the line above says why: here, what gives the numbers; numbers not read yet say so instead)
        u.none = row.show.planEnded ? NoPlanWords.limitsLine(row.show.planEndedSince)
            : row.show.display.none == .notRead ? SwitchPage.notReadYet : row.show.numbersHint ?? SwitchPage.notReadYet
        return u
    }

    private func box(_ s: StandbyAccount, _ view: AccountView) -> SwitchValue.Standby {
        SwitchValue.Standby(id: s.id, address: s.label, plan: s.plan.map(Account.planWords), words: SwitchPage.boxWords(s, name: name),
                            missing: s.id == AccountEntry.codeStandbyID ? SwitchOffer.codeTargetMissing(of: entry, view: view) : nil, known: s.seat != nil)
    }

    private func sessionWords(_ p: SwitchPlan?, from: String) -> String {
        guard let p, p.moves else { return "none of the Claude window's sessions are on \(from), so nothing moves" }
        func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }
        var parts: [String] = []
        if !p.move.isEmpty { parts.append(n(p.move.count, "Code-tab session", "Code-tab sessions")) }
        if p.tasks > 0 { parts.append(n(p.tasks, "scheduled task", "scheduled tasks")) }
        return parts.joined(separator: " and ")
    }

    /// What the folder says now: ✓ on the account wanted, amber on another (by its ids).
    private var check: DisplayWords? {
        guard runner.phase != .ready, let s = runner.seen else { return nil }
        let short = AccountNames.short(s.email ?? "another account")
        if case .other = runner.phase { return DisplayWords(text: "Claude Code · \(short) · not \(to)", tone: .amber) }
        if runner.phase == .reached { return DisplayWords(text: "Claude Code · \(to) ✓", tone: .ok) }
        return DisplayWords(text: "Claude Code · \(short) now", tone: .normal)
    }

    private func status(from: String) -> String? {
        switch runner.phase {
        case .ready:
            return standby.seat == nil ? "Remembered by its address: the sign-in tells which account it is." : nil
        case .closing:
            return "Waiting for \(name)'s Claude window to quit (it may ask about work under way). Nothing has moved yet."
        case .moving:
            return runner.receipt == nil ? "Making the backup, then moving the sessions. The window stays closed." : "Putting the sessions back."
        case .waiting:
            if again { return "Nothing else changes: \(name) stays on \(from). cl_audit waits for Claude Code's sign-in to end. Back keeps waiting." }
            if runner.receipt != nil { return "The sessions are under \(to) now; Claude Code stays on \(from) until Claude Code is signed in as another account. Back keeps waiting." }
            return "Nothing has changed yet: \(name) stays on \(from) until Claude Code is signed in as another account. Back keeps waiting."
        case .reached:
            if again { return "Claude Code's sign-in on \(entry.configDir) works again." }
            return entry.claudeWindow ? "Open \(name)'s Claude window and sign it in to \(to): cl_audit doesn't sign the app in or out." : nil
        case .other(let e):
            // (another profile's account too: taken all the same, shared seats)
            return "\(name) works on \(AccountNames.short(e)) now, and \(from) is on standby. To get \(to), switch the browser's claude.ai account first, then sign in again."
        case .timedOut:
            return runner.canUndo ? "No sign-in came in 10 minutes: Claude Code is still on \(from)." : "Nothing changed: \(name) is still on \(from)."
        case .failed(let why):
            return runner.said(why)                       // (a stopped switch names its account by a marker, filled now)
        case .undone:
            return runner.moveText
        }
    }
}

// MARK: - The words

extension SwitchPage {
    typealias StepState = FlowStepState

    /// The page's title before anything starts, and the key's.
    static func readyTitle(name: String, to: String) -> String { "Switch Claude \(name) to \(to)" }

    /// The title for a switch's phase (a sign-in again and a Claude app left behind have their own: SwitchFacts.value).
    static func phaseTitle(_ phase: SwitchRunner.Phase, name: String, to: String) -> String {
        switch phase {
        case .closing, .moving, .waiting: return "Switching Claude \(name) to \(to)"
        case .reached: return "Switched Claude \(name) to \(to)"
        case .other(let e): return "Claude \(name) signed in as \(AccountNames.short(e))"
        case .ready, .timedOut, .failed, .undone: return readyTitle(name: name, to: to)
        }
    }

    /// The strip's words for a switch running or stopped (waiting, closing, moving, failed); nil for the other phases, whose
    /// words need the page's accounts. Settings ▸ Accounts says the same words (`settingsStrip`).
    static func strip(_ phase: SwitchRunner.Phase, again: Bool, canUndo: Bool, started: Date?) -> (text: String, dim: String?, tone: DisplayWindow.Tone)? {
        switch phase {
        case .waiting:
            let until = (started ?? Date()).addingTimeInterval(SwitchRunner.giveUp)
            // short words: the display never gets wider than the page (it is one line)
            return (again ? "Signing in" : "Switching", "· waiting · until \(until.formatted(date: .omitted, time: .shortened))", .mint)
        case .failed:
            if canUndo { return ("Stopped", "· Undo puts it back", .warn) }
            return ("Not started", "· nothing changed", .warn)
        case .closing: return ("Switching", "· closing the window", .mint)
        case .moving: return ("Switching", "· moving sessions", .mint)
        default: return nil
        }
    }

    /// The one line Settings ▸ Accounts shows about a switch of the profile (B5): while it runs (closing, moving, the
    /// sign-in waited for), and when it was refused before anything (a gone folder); in the Switch page's strip words. Its
    /// rows stay as they are meanwhile. nil otherwise (and for a sign-in again, which its in-use box says itself).
    static func settingsStrip(_ phase: SwitchRunner.Phase, again: Bool, canUndo: Bool, failedAt: SwitchRunner.FailedStep?,
                              started: Date?) -> (text: String, dim: String?, tone: DisplayWindow.Tone)? {
        guard !again else { return nil }
        switch phase {
        case .closing, .moving, .waiting: return strip(phase, again: false, canUndo: canUndo, started: started)
        case .failed where failedAt == .notStarted && !canUndo: return strip(phase, again: false, canUndo: false, started: started)
        default: return nil
        }
    }

    /// The in-use box's note when no numbers were read yet (in the split too: Terminal's, not read yet).
    static let notReadYet = "No numbers yet. The agent reads them within a few minutes."

    /// The in-use box's name: the account in use as every surface names it (AccountView.label); for an old record with none
    /// worked out, the folder's own address; else "its account".
    static func inUseName(_ s: ProfileShow, expected: String?) -> String {
        s.view.label ?? expected ?? "its account"
    }

    /// The in-use box's plan (ProfileShow.plan).
    static func inUseDetail(plan: String?) -> String { plan.map(Account.planWords) ?? "" }

    /// A standby box's line: when it was last used.
    static func boxWords(_ s: StandbyAccount, name: String, now: Date = Date()) -> String {
        (s.lastInUse.map { "Last used " + AccountBook.ago($0, now: now) } ?? "Not used on \(name) yet") + "."
    }

    /// Before Switch is pressed: the files in the old account's folder named like a Code-tab session that aren't one, from
    /// the plan read now (SwitchEngine's `odd`, the receipt's leftInPlace), in the runner's words (leftWords) in the future
    /// tense ("Will stay with ann: …"). Once it started, the runner's leftNote says it ("Left with ann: …"), so nil then.
    static func leftBefore(_ p: SwitchPlan?, started: Bool) -> String? {
        guard !started, let p else { return nil }
        return SwitchRunner.leftWords(p.odd, old: p.from.email.map(AccountNames.short) ?? "the old account", before: true)
    }

    /// The runner's leftNote as the page shows it: after a switch that moved nothing (it stopped before the move), none
    /// (nothing moved, so nothing was left behind).
    static func leftShown(_ left: String?, movedNothing: Bool) -> String? { movedNothing ? nil : left }

    /// The left-behind line on the plan card: "Left with …" (the runner's leftNote) only once something moved (a receipt);
    /// until then, also while it closes or moves, and after a Cancel back to Ready, "Will stay with …" from the plan.
    static func leftInPlan(left: String?, moved: Bool, plan: SwitchPlan?) -> String? {
        moved ? left : leftBefore(plan, started: false)
    }

    /// Whether the plan card's line is past tense: a receipt, while it isn't back at Ready. At Ready the card shows the plan
    /// of the next switch ("Will stay with"), also when a reset kept an unfinished receipt (whose leftNote went with it).
    static func movedForPlanLine(receipt: SwitchReceipt?, phase: SwitchRunner.Phase) -> Bool { receipt != nil && phase != .ready }

    /// The one note line: what the move said (moveNote), then what stayed (the runner's leftNote, or before Switch leftBefore); nil when none.
    static func noteLine(_ note: String?, _ left: String?) -> String? {
        let parts = [note, left].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// What a switch moved, in the plan's words, from its receipt (what was written down, not the plan: tasks that stayed at the move, and
    /// their sessions, aren't counted); "" when nothing moved.
    static func receiptWords(_ r: SwitchReceipt) -> String {
        func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }
        let s = r.moved, t = r.steps.contains { $0.kind == .tasks && $0.done } ? (r.tasksMoved ?? 1) : 0
        return [s > 0 ? n(s, "Code-tab session", "Code-tab sessions") : nil, t > 0 ? n(t, "scheduled task", "scheduled tasks") : nil]
            .compactMap { $0 }.joined(separator: " and ")
    }

    /// What happens to the account Claude Code leaves: it stays on the profile as a standby account.
    static func staysLine(from: String, name: String) -> String {
        return "\(from) stays on \(name) as a standby account: nothing read, switch back any time."
    }

    /// The sign-in's three steps, after the window's close and the move when the switch moves sessions (steps 1 and 2).
    /// A failure marks the step where it stopped (`failedAt`, from the runner), the ones before it done: the window that
    /// didn't close is step 1; the backup or the move, step 2; Claude Code's sign-in, the first of its steps; refused before
    /// anything started, no step at all (the line under them says why).
    static func stepState(_ n: Int, phase: SwitchRunner.Phase, failedAt at: SwitchRunner.FailedStep?, moves: Bool) -> StepState {
        let k = moves ? 2 : 0                                  // the sign-in's steps start after the move's
        let failedAt: Int? = {
            switch at {
            case .notStarted: return nil
            case .closing: return moves ? 1 : nil
            case .backup, .move: return moves ? 2 : nil
            case .signIn, nil: return k + 1
            }
        }()
        switch phase {
        case .ready: return .pending
        case .closing: return n == 1 ? .now : .pending
        case .moving: return n == 1 ? .done : n == 2 ? .now : .pending
        case .waiting: return n <= k + 1 ? .done : n == k + 2 ? .waiting : .now
        case .reached: return .done
        case .other: return n < k + 3 ? .done : .failed
        case .timedOut: return n <= k + 1 ? .done : n == k + 2 ? .failed : .pending
        case .failed:
            guard let f = failedAt else { return .pending }
            return n < f ? .done : n == f ? .failed : .pending
        case .undone: return n <= k ? .done : .pending
        }
    }

    /// Before a switch to an account another profile has (shared seats): FolderRules.sharedNote, and when both profiles have a
    /// Claude window and the other one is on it, that claude.ai keeps one sidebar per account, so its window shows the
    /// sessions moved here too. nil: no other profile has it.
    static func sharedNote(entry: AccountEntry, standby: StandbyAccount, among accounts: [AccountEntry]) -> String? {
        let owners = FolderRules.seatSharers(standby.identity, among: accounts, except: entry.id)
        guard let note = FolderRules.sharedNote(owners) else { return nil }
        let windows = owners.filter { !$0.standby && $0.profile.claudeWindow }
        guard entry.claudeWindow, !windows.isEmpty else { return note }
        let them = FolderRules.names(windows)
        return note + "\n" + (windows.count == 1
            ? "The Claude window of \(them) is on this account too." + "\n" + "It shows the same sidebar, so these sessions show there as well."
            : "The Claude windows of \(them) are on this account too." + "\n" + "They show the same sidebar, so these sessions show there as well.")
    }
}
