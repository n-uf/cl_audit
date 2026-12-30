// What the dashboard, the launcher and their keys know of the profiles: the model that reads them again and follows a change under way, what
// their keys do (LauncherActions), and the strip's one line. A profile as they draw it (AccountRow) and the start of the agent are in
// LauncherTypes.swift.
// The views are audit_ui's (AccountCard.swift, LauncherPalette.swift, MainWindow.swift); Launcher.swift gives them these.

import AppKit
import audit_ui
import CLUI
import Combine
import ProfileCore

@preconcurrency @MainActor
final class LauncherModel: ObservableObject {
    /// The enabled Claude profiles (ActiveProfiles).
    @Published var rows: [AccountRow] = []
    /// The enabled Codex and Antigravity profiles, with their last readings (ToolRows.swift).
    @Published var tools: [ToolRow] = []
    /// How many programs the profiles are of, the disabled ones too: from two on a badge says which.
    @Published var providers = 1
    /// There are profiles, and every one is disabled: said as that, with the way to Settings. The first one's id (a tool's key for a
    /// tool), whose page has the switch.
    @Published private(set) var allDisabled: String?
    /// Every profile's id in order (a tool's: its key), the disabled ones too: a move among the shown ones keeps the others' places
    /// (ProfileOrder.moving).
    var order: [String] = []
    @Published var refreshing = false
    @Published var query = ""
    @Published var selected = 0
    /// Profiles left out of the dashboard (cards and history); kept between launches.
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "dashboardHidden") ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "dashboardHidden"); onHiddenChange?() }
    }
    var onHiddenChange: (() -> Void)?
    var shownRows: [AccountRow] { rows.filter { !hidden.contains($0.id) } }

    /// Every enabled profile, Claude's and the tools', in the one order: the cards, the keys, the launcher's rows and their ⌘1…9.
    var listed: [ListedProfile] { ListedProfile.ordered(rows, tools, by: order) }
    var shown: [ListedProfile] { listed.filter { !hidden.contains($0.id) } }

    /// Where the tools' profiles are kept.
    var toolStore = ToolService.shared.store
    /// Says tools.json was written here, so the agent takes it in at once.
    var toolsWritten: () -> Void = { ToolService.postChanged() }
    /// As tools.json last read: one that can't be read for a moment changes nothing shown.
    private var lastTools: [ToolProfileEntry] = []

    /// A tool's card: Enable reading. Written to tools.json alone; the agent reads it, nothing is run here. Why it wasn't saved, or nil.
    @discardableResult
    func allowReading(_ id: String) -> String? { editTool(id) { $0.probeConsent = true } }

    /// A tool's card: Disable. Why it wasn't saved, or nil.
    @discardableResult
    func disableTool(_ id: String) -> String? { editTool(id) { $0.enabled = false } }

    private func editTool(_ id: String, _ change: (inout ToolProfileEntry) -> Void) -> String? {
        defer { reload() }
        do {
            _ = try ToolCatalogEditor.edit(id, in: toolStore, change)
            toolsWritten()
            return nil
        } catch { return PlainWords.why(error) }
    }

    func toggle(_ id: String) {
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
    }

    /// The agent's mark, read with the rows: what it's doing (Opening and closing) and whether it's reading at all.
    @Published var agent: AgentMark?

    func reload() {
        let list = Store.load(), entries = ActiveProfiles.enabled(list)
        let chosen = filtered.indices.contains(selected) ? filtered[selected].id : nil
        lastTools = (try? toolStore.load().profiles) ?? lastTools
        let catalog = ProfileCatalog.merge(claudeProfiles: list.map(\.catalogSummary), toolProfiles: lastTools)
        order = catalog.map(\.stripID)
        let off = ProfileCatalog.allDisabled(catalog) ? order.first : nil
        if allDisabled != off { allDisabled = off }
        let kinds = max(1, Set(catalog.map(\.provider)).count)
        if providers != kinds { providers = kinds }
        let found: [ToolRow] = catalog.compactMap {
            guard case .tool(let t) = $0, t.enabled else { return nil }
            return ToolRow(entry: t, status: ToolRow.reading(of: t, in: toolStore))
        }
        if tools != found { tools = found }
        let acts = Launcher.activity(for: entries.map(Account.init))
        let now = Date()
        agent = Agent.readMark()
        let doing = Agent.isAlive(agent) ? agent?.actions ?? [:] : [:]
        rows = entries.map {
            var r = AccountRow(entry: $0, show: ProfileShow.load($0, now: now), activity: acts[Account($0).configDir] ?? .init(),
                               usageIcon: UsageIconState.of($0))
            settle(&r, now, doing[$0.id])
            return r
        }
        // the chosen profile stays chosen wherever it stands now; disabled, the next enabled one is (one removed: whichever took its place)
        var at = min(selected, max(filtered.count - 1, 0))
        if let chosen, let from = order.firstIndex(of: chosen) {
            let on = Set(listed.map(\.id))
            if let next = (order[from...] + order[..<from]).first(where: on.contains),
               let i = filtered.firstIndex(where: { $0.id == next }) { at = i }
        }
        if selected != at { selected = at }
        if !doing.isEmpty { startFast() }
        else if pending.isEmpty && windowFollow.isEmpty { fastTimer?.invalidate(); fastTimer = nil }
    }

    // MARK: Changes in progress

    private struct Pending {
        let change: CardChange
        var started = Date()
    }
    private var pending: [String: Pending] = [:]
    private var windowFollow: [String: Pending] = [:]   // the agent opening or quitting the window with its Dock icon
    private var seenAction: [String: Date] = [:]
    private var notices: [String: CardNotice] = [:]
    private var fastTimer: Timer?

    /// A card switch was flipped: show the change at once and look every 0.5 s until it is done or out of time.
    /// What the agent does next (a window following its Dock icon) shows as it starts.
    func begin(_ id: String, _ change: CardChange) {
        notices[id] = nil
        pending[id] = Pending(change: change)
        reload()
        startFast()
    }

    func startFast() {
        guard fastTimer == nil else { return }
        fastTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated { self.reload() }
        }
    }

    private func settle(_ r: inout AccountRow, _ now: Date, _ doing: AgentAction?) {
        let id = r.id
        let open = r.activity.desktopOpen
        let running = r.usageIcon != .notRunning && r.usageIcon != .missing && r.usageIcon != .off

        // what the agent is doing for this profile: a window following its Dock icon is tracked like a flipped switch
        if let a = doing, a.kind == .windowOpens || a.kind == .windowQuits, seenAction[id] != a.at {
            seenAction[id] = a.at
            windowFollow[id] = Pending(change: a.kind == .windowOpens ? .opening : .quitting, started: a.at)
        }
        if doing?.kind == .dockQuits, let at = doing?.at, running, !open { r.followQuitIn = max(0, at.timeIntervalSince(now)) }
        if doing?.kind == .dockStarts, !running { r.followStarting = true }

        if let p = pending[id] {
            let done: Bool
            switch p.change {
            case .opening: done = open
            case .quitting: done = !open
            case .starting: done = running
            case .stopping: done = !running
            }
            if !done && now.timeIntervalSince(p.started) > p.change.limit {
                if p.change == .opening { notices[id] = .openFailed }
                if p.change == .quitting { notices[id] = .claudeAsking }
                pending[id] = nil
            } else if done { pending[id] = nil } else { r.busy = p.change }
        }
        if let f = windowFollow[id] {
            // the Dock icon opens its window as it starts, or quits it as it quits; Claude may ask first
            let done = f.change == .opening ? open : !open
            if !done && now.timeIntervalSince(f.started) > (f.change == .opening ? 30 : 8) {
                notices[id] = f.change == .opening ? .openFailed : .claudeAsking
                windowFollow[id] = nil
            } else if done { windowFollow[id] = nil } else { r.windowFollowing = f.change }
        }

        if notices[id] == .openFailed && open { notices[id] = nil }
        if notices[id] == .claudeAsking && !open { notices[id] = nil }
        r.notice = notices[id]
    }

    var filtered: [ListedProfile] {
        query.isEmpty ? listed : listed.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// Start on the profile with the most room left.
    func selectMostRoom() {
        let list = filtered
        if let i = list.indices.min(by: { (list[$0].worst ?? 101) < (list[$1].worst ?? 101) }) { selected = i }
    }
}

struct LauncherActions {
    var open: (AccountRow) -> Void
    var terminal: (AccountRow) -> Void
    var logIn: (AccountRow) -> Void
    var mainScreen: () -> Void
    /// The capacity block on top of the launcher was clicked: the Dashboard, at its capacity card.
    var capacityCard: () -> Void = {}
    /// A click on the palette's clear rest (the panel is taller than its box, after a filter): outside the palette, so it closes.
    var dismiss: () -> Void = {}
    var settings: () -> Void
    var refresh: () -> Void = {}
    var refreshAll: @MainActor @Sendable () -> Void = {}   // (also asked for once the agent has started, a moment later: AgentStarter)
    var quitWindow: (AccountRow) -> Void = { _ in }
    var showClaude: (AccountRow) -> Void = { _ in }       // bring the running window forward, no change tracked
    var startUsage: (AccountRow) -> Void = { _ in }       // start, or reinstall when the app is missing
    var quitUsage: (AccountRow) -> Void = { _ in }
    var profileSettings: (AccountRow) -> Void = { _ in }
    /// A link to a section of a profile's settings (SettingsLink): Profile settings…'s path, scrolled to the section.
    var settingsLink: (SettingsLink) -> Void = { _ in }
    var moveProfile: ([String]) -> Void = { _ in }         // a card or profile key dropped: the profiles in this order (saved)
    var toolTerminal: (ToolRow) -> Void = { _ in }         // a Codex card's Terminal key: Codex on the profile's folder
    var toolAllow: (ToolRow) -> Void = { _ in }            // Enable reading, on a tool's card
    var toolDisable: (ToolRow) -> Void = { _ in }          // Disable, on a tool's card
    var switchAccount: (String) -> Void = { _ in }         // the Switch page for "<profile>~<standby account>" (Switch.swift)
    var newAccount: (AccountRow) -> Void = { _ in }        // Claude Code's sign-in on the profile's folder, no address filled in
    var weekReset: (AccountRow) -> Void = { _ in }         // Use reset: Claude Code's /limit-reset weekly in Terminal (WeekReset)
}

extension LauncherActions {
    /// A tool's profile is opened in Settings, at its own page.
    func toolSettings(_ row: ToolRow) { settingsLink(SettingsLink(profile: row.id)) }

    /// The launcher's row chosen (a click, ↩, ⌘1…9), or with ⌘↩ (`terminal`). A Claude profile opens Claude; a tool opens its
    /// Settings page, or, with ⌘↩ and a program that has a Terminal key, that.
    func activate(_ profile: ListedProfile, terminal asTerminal: Bool = false) {
        switch profile {
        case .claude(let row): asTerminal ? terminal(row) : open(row)
        case .tool(let row):
            if asTerminal && row.entry.capabilities.supportsTerminalLaunch { toolTerminal(row) } else { toolSettings(row) }
        }
    }
}

/// What the dashboard's one display says: one thing at a time, most important first.
enum StripState: Equatable {
    case wontStart(age: String)                       // red: three starts didn't bring the agent up
    case starting(age: String)                        // amber: cl_audit is starting it
    case paused(until: Date, age: String)             // amber: it crashed several times in a row
    case updating
    case noAnswer(ago: String, names: [String], tip: String)   // amber: Anthropic didn't answer for these
    case updated(ago: String?, tip: String)
    case nothingToRead(tip: String)                   // every profile's plan has ended: no numbers to wait for, no words
    case allDisabled                                  // every profile is disabled: nothing is read, by choice

    @preconcurrency @MainActor static func of(_ model: LauncherModel, _ starter: AgentStarter) -> StripState {
        if model.allDisabled != nil { return .allDisabled }
        let toolRead = model.tools.compactMap { $0.mayShow ? $0.status?.updatedAt : nil }
        let newest = (model.rows.compactMap { $0.status?.updatedAt } + toolRead).max()
        let age = newest.map(Self.age) ?? "no numbers yet"
        let health = Agent.health(model.agent)
        if case .stopped = health {
            return starter.failures >= 3 && !starter.starting ? .wontStart(age: age) : .starting(age: age)
        }
        if starter.starting { return .starting(age: age) }
        if case let .paused(until) = health { return .paused(until: until, age: age) }
        if model.refreshing { return .updating }
        let ago = newest.map { DetailsFormat.ago($0) }
        let failing = Set(model.agent?.failing ?? [])
        let bad = model.rows.filter { failing.contains($0.id) }
        if let first = bad.first, let ago {
            return .noAnswer(ago: ago, names: bad.map(\.entry.name),
                             tip: "The last request for \(bad.map(\.entry.name).joined(separator: " and "))'s usage failed; the agent tries again in \(max(first.entry.pollMinutes, 1)) min")
        }
        var tip = "Reading usage in the background"
        // (the agent's count is of Claude profiles; with none, the line above says it)
        if case let .reading(n, lo, hi) = health, n > 0 {
            tip = "Reading usage for \(n) profile\(n == 1 ? "" : "s"), every \(lo == hi ? "\(lo)" : "\(lo)–\(hi)") min, in the background"
        }
        // every profile's plan ended, and no tool may be read: nothing will have numbers, and "Reading usage…" would wait for ones that
        // never come
        if ago == nil, !model.listed.isEmpty, model.rows.allSatisfy({ $0.show.planEnded }), !model.tools.contains(where: { $0.entry.canProbe }) {
            return .nothingToRead(tip: model.rows.isEmpty ? "No profile can be read yet: a tool's card says why" : tip)
        }
        return .updated(ago: ago, tip: tip)
    }

    /// "numbers 7 min old"
    static func age(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "numbers just read" : "numbers \(OldNumbers.span(m)) old"
    }

    static func time(_ d: Date) -> String { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f.string(from: d) }

    /// The display's words: (text, the dimmer part, tone, hover).
    var words: (text: String, dim: String?, tone: StripWords.Tone, help: String) {
        switch self {
        case .wontStart(let age):
            return ("Not updating", "· agent won't start · \(age)", .red, "cl_audit couldn't start its background agent three times; click for Settings ▸ General, where the reason is")
        case .starting(let age):
            return ("Starting the agent…", "· \(age)", .amber, "cl_audit noticed its background agent wasn't running and is starting it")
        case let .paused(until, age):
            return ("Not updating", "· agent paused until \(Self.time(until)) · \(age)", .amber, "The agent crashed several times in a row, so it waits before reading again")
        case .updating:
            return ("Updating…", nil, .normal, "Reading every profile's usage now")
        case let .noAnswer(ago, names, tip):
            return ("Updated", "· \(ago) · " + (names.count == 1 ? "\(names[0]): no answer" : "\(names.count) profiles: no answer"), .amber, tip)
        case let .updated(ago, tip):
            return (ago == nil ? "Reading usage…" : "Updated", ago.map { "· \($0)" }, .normal, tip)
        case let .nothingToRead(tip):
            return ("", nil, .normal, tip)
        case .allDisabled:
            return (ActiveProfiles.allDisabledTitle, nil, .normal, ActiveProfiles.allDisabledDetail)
        }
    }
}
