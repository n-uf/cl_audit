// Waiting on you's views, the app's side (WaitingOnYou.swift has the logic, over cl_kit's Waiting): the record's lines
// (StatusRecord.waiting) as audit_ui's rows, what is remembered of a profile's list, and Settings ▸ the profile's card with its approval:
// what it shows of the profile's choice and does to it. The views are audit_ui's (WaitingList.swift, WaitingCard.swift).

import AppKit
import audit_ui
import ClaudeAuth
import ClaudeHooks
import Combine

extension WaitingLine: WaitingEntry {}

extension WaitingRow {
    init(_ l: WaitingLine) {
        self.init(id: l.key, folder: l.folderWords, words: l.words, needsYou: l.needsYou, ended: l.ended, since: l.since)
    }
    /// The one spelling of an age (WaitingLine.age).
    static let age: @Sendable (Date, Date) -> String = { since, now in WaitingLine(session: "", folder: "", reason: "", since: since).age(now: now) }
}

extension WaitingFilter {
    /// The filter shows: with Notify when ▸ Finished too, whatever its counts (a 0 too); never with Needs you or Off.
    static func shown(_ notify: WaitingNotify?) -> Bool { notify == .finished }
}

/// What is remembered of each profile's list on its card: open or not (closed to begin with), and the filter picked.
@preconcurrency @MainActor
final class WaitingListMemory: ObservableObject {
    static let shared = WaitingListMemory()
    private let d = UserDefaults.standard
    private nonisolated static func openKey(_ profile: String) -> String { "waitingOpen.\(profile)" }
    private nonisolated static func filterKey(_ profile: String) -> String { "waitingFilter.\(profile)" }

    func kept(_ profile: String) -> WaitingCardList.Kept {
        .init(open: d.bool(forKey: Self.openKey(profile)), filter: WaitingFilter(rawValue: d.string(forKey: Self.filterKey(profile)) ?? "") ?? .all)
    }

    func keep(_ k: WaitingCardList.Kept, _ profile: String) {
        let was = kept(profile)
        objectWillChange.send()
        if k.open != was.open { d.set(k.open, forKey: Self.openKey(profile)) }
        if k.filter != was.filter { d.set(k.filter.rawValue, forKey: Self.filterKey(profile)) }
    }

    nonisolated static func forget(_ profile: String, in d: UserDefaults) {
        d.removeObject(forKey: openKey(profile))
        d.removeObject(forKey: filterKey(profile))
    }
}

extension WaitingCardList {
    /// `notify`: the profile's Notify when: the filter shows with Finished too only. The `forced` ones and `top`: renders only.
    init(lines: [WaitingLine], profile: String, now: Date, notify: WaitingNotify? = nil, forcedOpen: Bool? = nil,
         forcedFilter: WaitingFilter? = nil, top: Int = 0) {
        let memory = WaitingListMemory.shared
        self.init(lines: lines.map { WaitingRow($0) }, now: now, age: WaitingRow.age, filterShown: WaitingFilter.shown(notify),
                  kept: LiveValue([memory]) { memory.kept(profile) }, keep: { memory.keep($0, profile) }, forcedOpen: forcedOpen, forcedFilter: forcedFilter, top: top)
    }

    /// A removed profile's list: whether it was open, and its filter.
    static func forget(_ profile: String, in d: UserDefaults = .standard) { WaitingListMemory.forget(profile, in: d) }
}

extension WaitingMenu {
    static func add(_ lines: [WaitingLine], to menu: NSMenu, now: Date = Date()) {
        add(lines.map { WaitingRow($0) }, to: menu, now: now, age: WaitingRow.age)
    }
}

// MARK: Settings ▸ the profile

extension WaitingApproval.Change {
    init(_ d: WaitingDetails) {
        switch d {
        case .refused(let why): self = .refused(why)
        case .diff(let d):
            self = .diff(file: d.path + (d.newFile ? " (a new file)" : ""), lines: d.lines.map { l in
                .init(text: l.text, kind: l.kind == .hunk ? .hunk : l.kind == .added ? .added : .removed)
            })
        }
    }
}

extension WaitingApproval {
    init(ask: Ask, profile: String, details: WaitingDetails?, answer: @escaping (Bool) -> Void, detailsOpen: Bool = false) {
        self.init(ask: ask, profile: profile, blockedWords: WaitingOnYou.Problem.blocked.words, change: details.map { Change($0) }, answer: answer, detailsOpen: detailsOpen)
    }
}

/// What the card is doing, while it shows.
@preconcurrency @MainActor
final class WaitingCardState: ObservableObject {
    /// Renders only: the settings' state as given (never read from a folder).
    let given: WaitingOnYou.State?
    @Published var asking: WaitingApproval.Ask?
    @Published var problem: String?
    @Published var working = false               // turning it on or off (Claude Code's version is asked first)
    @Published var read: WaitingOnYou.State?     // the settings' state, read off the main thread
    @Published var stamp = 0                     // bumped after a change: the state is read again
    @Published var offFailed = false             // turning off couldn't change the settings: "Turn off anyway" offered
    @Published var left: String?                 // what "Turn off anyway" left, said once
    @Published var denied: Bool                  // notifications for cl_audit are off in System Settings
    @Published var planned: WaitingDetails?      // the approval's Details: the change to the settings file, read first
    private var version: String?                 // Claude Code's version, asked before the approval shows
    private var planRun = 0                      // bumped by each flip: a plan read for an earlier one is dropped

    init(given: WaitingOnYou.State?, denied: Bool) { self.given = given; self.denied = denied }

    func helper(on: Bool) -> WaitingOnYou.State { given ?? read ?? (on ? .on : .off) }

    func look(_ entry: AccountEntry) async {
        guard given == nil else { return }
        let id = entry.id, f = WaitingOnYou.folder(entry)
        read = await Task.detached { WaitingOnYou.state(id, folder: f) }.value
        denied = await WaitingOnYou.notificationsDenied()
    }

    func flip(_ want: Bool, _ entry: AccountEntry) {
        problem = nil; left = nil; offFailed = false
        let on = entry.waiting != nil
        guard want != on else { return }
        let id = entry.id, f = WaitingOnYou.folder(entry)
        planned = nil
        planRun += 1
        let run = planRun
        guard want else {
            // the sheet shows at once; its Details (the removal, as a diff) follows when read, unless the sheet was
            // answered and another flip started meanwhile
            asking = .turnOff
            Task {
                let p = await Task.detached { WaitingOnYou.planned(id, folder: f, on: false, claudeVersion: nil) }.value
                if run == planRun, asking == .turnOff { planned = p }
            }
            return
        }
        if helper(on: on) == .blocked { asking = .blocked; return }
        // Claude Code's version first (read only): an older one is told so plainly, with no Allow to press; then the change
        // it would make, for Details
        working = true
        Task {
            let v = await Task.detached { WaitingOnYou.claudeVersion(f) }.value
            guard Waiting.versionOK(v) else { working = false; problem = WaitingOnYou.Problem.claudeTooOld(found: v).words; return }
            let p = await Task.detached { WaitingOnYou.planned(id, folder: f, on: true, claudeVersion: v) }.value
            guard run == planRun else { return }
            planned = p
            working = false
            version = v
            asking = .turnOn
        }
    }

    /// Allow (or Turn off): done off the main thread, then the switch follows.
    func answer(_ ask: WaitingApproval.Ask, _ yes: Bool, _ entry: AccountEntry, set: @escaping (WaitingChoice?) -> Void) {
        asking = nil
        guard yes, ask != .blocked else { return }
        let id = entry.id, f = WaitingOnYou.folder(entry), app = WaitingOnYou.app, v = version, on = ask == .turnOn
        working = true
        Task {
            let result: Result<Void, WaitingOnYou.Problem> = await Task.detached {
                on ?WaitingOnYou.turnOn(id, folder: f, app: app, claudeVersion: v) : WaitingOnYou.turnOff(id, folder: f)
            }.value
            working = false
            switch result {
            case .success where ask == .turnOn:
                set(WaitingChoice())
                WaitingOnYou.askNotifications()          // macOS asks now, if cl_audit hasn't been answered yet
            case .success:
                set(nil)
            case .failure(.blocked):
                asking = .blocked
            case .failure(let p) where ask == .turnOn:
                problem = p.words
            case .failure(let p):
                problem = "cl_audit's helper couldn't be taken out of this profile's Claude Code settings. \(p.words)"
                offFailed = true
            }
            stamp += 1
        }
    }

    /// The settings couldn't be changed: cl_audit stops listing the profile's sessions and says what's left.
    func turnOffAnyway(_ id: String, set: (WaitingChoice?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { WaitingOnYou.forget(id) }
        set(nil)
        offFailed = false; problem = nil
        left = WaitingOnYou.leftWords
        stamp += 1
    }
}

extension WaitingCard {
    /// `set`: the profile's choice as it changes (nil: off). `renderState`, `renderDenied`: renders only.
    init(entry: AccountEntry, set: @escaping (WaitingChoice?) -> Void, renderState: WaitingOnYou.State?, renderDenied: Bool) {
        func state(_ o: LiveOwner) -> WaitingCardState { o.object as! WaitingCardState }
        self.init(owner: LiveOwner(WaitingCardState(given: renderState, denied: renderDenied)), value: { Self.value(state($0), entry) }, actions: { o in
            let s = state(o)
            return WaitingActions(
                read: { await s.look(entry) }, flip: { s.flip($0, entry) }, answer: { s.answer($0, $1, entry, set: set) }, putAway: { s.asking = nil },
                turnOffAnyway: { s.turnOffAnyway(entry.id, set: set) },
                setNotify: { id in
                    guard var choice = entry.waiting, let n = WaitingNotify(rawValue: id) else { return }
                    // set from Off: macOS asks whether cl_audit may notify, if it hasn't been answered
                    if choice.notify == .off, n != .off { WaitingOnYou.askNotifications() }
                    choice.notify = n
                    set(choice)
                },
                setSound: { on in
                    guard var choice = entry.waiting else { return }
                    choice.sound = on
                    set(choice)
                })
        })
    }

    private static func value(_ s: WaitingCardState, _ entry: AccountEntry) -> WaitingValue {
        let on = entry.waiting != nil, helper = s.helper(on: on), blocked = WaitingOnYou.Problem.blocked.words
        return WaitingValue(
            profile: entry.name, on: on, working: s.working, helper: helper == .blocked ? .blocked(blocked) : on && helper != .on ? .missing : .fine,
            problem: s.problem, offFailed: s.offFailed, left: s.left, notifies: WaitingNotify.allCases.map { ChoiceOption(id: $0.rawValue, title: $0.title) },
            notify: entry.waiting?.notify.rawValue, silent: entry.waiting?.notify == .off, sound: entry.waiting?.sound == true,
            denied: s.denied ? WaitingOnYou.deniedWords : nil, asking: s.asking, change: s.planned.map { WaitingApproval.Change($0) }, blockedWords: blocked,
            readKey: "\(s.stamp) \(entry.configDir) \(on) \(entry.waiting?.notify.rawValue ?? "")")
    }
}
