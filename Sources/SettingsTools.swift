// The Settings model's part for the Codex and Antigravity profiles: the list as tools.json has it, what each change writes,
// and where the tools stand among the Claude profiles. Every change is written as it is made (ToolCatalog.swift), to
// tools.json alone: accounts.json is Claude's. No view here.

import Foundation

extension SettingsModel {
    /// A check's store, home and stand-ins for asking the agent to read and macOS to allow alerts, in place of the Mac's own.
    func useTools(_ store: ToolProfilesStore?, home: String, read: (@MainActor @Sendable (String) -> Void)?,
                  alerts: @escaping @MainActor @Sendable () -> Void = {}) {
        toolStore = store
        toolHome = home
        askRead = read
        askToolAlerts = alerts
        reloadTools()
    }

    // MARK: the list

    /// tools.json as it is now, after a write by the agent or here. A change made here is written as it is made, so there is
    /// nothing unsaved to keep over it. A file that can't be read changes nothing.
    func reloadTools() {
        guard let document = try? toolStore?.load() else { return }
        takeTools(document.profiles)
        loadToolStatus()
    }

    func loadToolStatus() {
        guard let toolStore else { return }
        var found: [String: ToolStatusRecord] = [:]
        for tool in tools { found[tool.id] = try? toolStore.loadStatus(for: tool.id) }
        if found != toolStatus { toolStatus = found }
        // (a new record is the agent's answer)
        for (id, ask) in readAsks where found[id] != ask.before { endReading(id) }
    }

    private func endReading(_ id: String) {
        readAsks[id] = nil
        readingTools.remove(id)
    }

    private func takeTools(_ list: [ToolProfileEntry]) {
        guard list != tools else { return }
        tools = list
        // (nothing is waited for from a profile that can't be read, or is another source now)
        for (id, ask) in readAsks where tool(id).map({ !$0.canProbe || $0.sourceID != ask.source }) ?? true { endReading(id) }
        refreshFirstRun()
        if !isValid(selection) { selection = homeSelection }
    }

    func tool(_ id: String) -> ToolProfileEntry? { tools.first { $0.id == id } }

    /// The tool whose page is open.
    var selectedTool: ToolProfileEntry? { ToolKeys.id(selection).flatMap { tool($0) } }

    // MARK: all profiles, in their one order

    private var claudeSummaries: [ClaudeProfileSummary] { accounts.map(\.catalogSummary) }

    var catalog: [CatalogProfile] { ProfileCatalog.merge(claudeProfiles: claudeSummaries, toolProfiles: tools) }

    /// The tiles' ids, in order: a Claude profile's own, a tool's key (ToolKeys).
    var stripIDs: [String] { catalog.map(\.stripID) }

    /// How many programs the profiles are of: from two on, a badge says which (ProfileBadge).
    var providerCount: Int { Set(catalog.map(\.provider)).count }

    /// Every profile's name but `id`'s own (a Claude profile's id or a tool's key).
    func profileNames(except id: String? = nil) -> [String] {
        catalog.filter { $0.stripID != id }.map(\.name)
    }

    /// The dashboard's move (a card or a profile key dropped): the profiles in the order of `wanted`, saved as the tile bar saves
    /// its own, on the files as they are now. False when that order isn't what's saved.
    func saveDashboardOrder(_ wanted: [String]) -> Bool {
        takeInOutsideChanges()
        reloadTools()
        return setStripOrder(wanted)
    }

    /// The tiles' new order. The Claude profiles' order among themselves goes to accounts.json, only when it changed; where
    /// the tools stand goes to tools.json. False when it couldn't be saved.
    @discardableResult
    func setStripOrder(_ wanted: [String]) -> Bool {
        let current = catalog
        let byStrip = Dictionary(current.map { ($0.stripID, $0.id) }, uniquingKeysWith: { a, _ in a })
        let order = wanted.compactMap { byStrip[$0] }
        guard order != current.map(\.id) else { return true }
        let claude = order.filter { $0.provider == .claude }.map(\.localID)
        // (a Claude order that couldn't be saved leaves the tools where they are; before the first Apply it is only shown)
        if claude != accounts.map(\.id), !setOrder(claude), !saved.isEmpty { return false }
        return placeTools(order)
    }

    /// The tools placed for `wanted`, written only when something of them changes. False when the write failed.
    @discardableResult
    func placeTools(_ wanted: [CatalogProfileID]) -> Bool {
        let claude = claudeSummaries
        guard ToolOrder.placing(wanted, claude: claude, tools: tools) != tools else { return true }
        return writeTools("order") { store in
            try store.edit { $0.profiles = ToolOrder.placing(wanted, claude: claude, tools: $0.profiles) }
        }
    }

    /// A Claude profile taken out of the list: a tool that stood after it keeps its place among the others.
    func removeKeepingToolOrder(_ id: String) {
        let order = catalog.map(\.id).filter { $0 != CatalogProfileID(provider: .claude, localID: id) }
        remove(id)
        placeTools(order)
    }

    // MARK: changes

    /// One write of tools.json, taken in at once and told to the agent. A folder refused for `refused` is said on its
    /// page; any other failure in the message line.
    @discardableResult
    private func writeTools(_ what: String?, refused id: String? = nil, _ write: (ToolProfilesStore) throws -> ToolProfilesDocument) -> Bool {
        guard let toolStore else { return false }
        do {
            let document = try write(toolStore)
            takeTools(document.profiles)
            loadToolStatus()
            ToolService.postChanged()
            if let what { showSaved(what) }
            return true
        } catch {
            if let id, case ToolCatalogError.folder(let why) = error { toolProblems[id] = why.words }
            else { message = "Couldn't save: \(PlainWords.why(error))"; reloadTools() }
            return false
        }
    }

    /// A change made on a tool's page, of the profile as the file has it now.
    func editTool(_ id: String, saved what: String = "settings", _ change: (inout ToolProfileEntry) -> Void) {
        let alerted = tool(id).map { $0.enabled && $0.notify } ?? false
        guard writeTools(what, { try ToolCatalogEditor.edit(id, in: $0, change) }) else { return }
        if !alerted, let now = tool(id), now.enabled, now.notify { askToolAlerts() }
    }

    /// Adds a tool profile and opens its page. The agent is asked to read Codex at once (its own files). Antigravity waits
    /// for Refresh now or the agent's next round: adding starts no program here.
    @discardableResult
    func addToolProfile(_ entry: ToolProfileEntry) -> Bool {
        var added: ToolProfileEntry?
        guard writeTools(nil, { store in
            let made = try ToolCatalogEditor.add(entry, to: store)
            added = made.added
            return made.document
        }), let added else { return false }
        selection = ToolKeys.key(added.id)
        toolDrafts = [:]
        newProvider = .claude
        // (the Claude setup that ＋ opened goes with it, unless something was typed or made there)
        if let d = draft, d.name.isEmpty, !d.started, !d.signInRunning { draft = nil }
        message = "Added \(added.name)"
        if added.enabled && added.notify { askToolAlerts() }
        if added.canProbe && !added.capabilities.requiresOptIn { refreshTool(added.id) }
        return true
    }

    func askRemoveTool(_ id: String) { pendingToolRemoval = tool(id) }

    /// Takes the profile out of cl_audit. The tool's own folder is not touched.
    func removeToolProfile(_ id: String) {
        pendingToolRemoval = nil
        guard let entry = tool(id) else { return }
        let key = ToolKeys.key(id), before = stripIDs, wasOpen = selection == key
        guard writeTools(nil, { try ToolCatalogEditor.remove(id, from: $0) }) else { return }
        if let folder = toolStore?.limitHistoryFolder(for: id) { LimitHistory.forget(id, in: folder) }
        toolProblems[id] = nil
        if wasOpen {
            let rest = stripIDs
            selection = before.firstIndex(of: key).flatMap { i in rest.isEmpty ? nil : rest[min(max(0, i - 1), rest.count - 1)] } ?? homeSelection
        }
        message = "Removed \(entry.name); \(tildeNoIds(entry.folder)) is untouched"
    }

    func setToolEnabled(_ id: String, _ on: Bool) {
        editTool(id, saved: "profile \(on ? "enabled" : "disabled")") { $0.enabled = on }
    }

    func setToolFolder(_ id: String, _ folder: String) {
        toolProblems[id] = nil
        writeTools("folder", refused: id) { try ToolCatalogEditor.setFolder(folder, of: id, in: $0) }
    }

    static let notAProgram = "That isn't a program cl_audit may run: it must be yours or the system's, and nobody else may write to it."

    /// The `agy` picked by hand (nil: found by itself). Looked at, never run.
    func setToolProgram(_ id: String, _ path: String?) {
        toolProblems[id] = nil
        var kept: String?
        if let path {
            guard let usable = ToolMigrationPlanner.probeExecutableBinary(at: path) else { toolProblems[id] = Self.notAProgram; return }
            kept = usable
        }
        editTool(id, saved: "agy") { $0.agyPath = kept }
    }

    /// The `agy` that would be run: the one picked, else where it installs itself. A stat and nothing more.
    func toolProgram(_ picked: String?) -> String? {
        let places = picked.map { [$0] } ?? ToolService.agyPlaces(home: toolHome)
        return places.lazy.compactMap { ToolMigrationPlanner.probeExecutableBinary(at: $0) }.first
    }

    /// Shows or hides one of a tool's limit groups. The last shown one stays shown.
    func setToolGroup(_ id: String, _ group: String, shown: Bool) {
        guard let entry = tool(id) else { return }
        var hidden = entry.hiddenGroups.filter { $0 != group }
        if !shown { hidden.append(group) }
        let effective = ToolAlertEvaluator.effectiveHiddenGroups(requestedHiddenGroups: hidden, presentGroups: [],
                                                                 knownGroups: entry.capabilities.knownGroupIDs)
        guard shown || effective.contains(group) else { return }
        editTool(id, saved: "groups") { $0.hiddenGroups = hidden }
    }

    // MARK: reading

    /// Refresh now: the agent is asked to read this one tool, when its gate lets it be. "Reading…" ends with the record it
    /// writes, or after a while without one.
    func refreshTool(_ id: String) {
        guard let askRead, let entry = tool(id), entry.canProbe, !readingTools.contains(id) else { return }
        loadToolStatus()
        let before = toolStatus[id]
        // (the collector refuses an attempt just after one and writes nothing: that isn't waited out)
        let justRead = before.flatMap { ToolAttemptTimestamp.lastAttempt(in: $0) }
            .map { abs($0.timeIntervalSinceNow) < ToolProfileCollector.defaultMinForcedGap } ?? false
        let patience = justRead ? min(2, readPatience) : readPatience
        readAskCount += 1
        let number = readAskCount
        readAsks[id] = (entry.sourceID, before, number)
        readingTools.insert(id)
        askRead(id)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
            guard let self, self.readAsks[id]?.number == number else { return }
            self.endReading(id)
        }
    }
}
