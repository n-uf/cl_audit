// NewToolProfile: the app's side of ＋ Add profile's switch and of a Codex or Antigravity profile's page there. Nothing is
// started and no sign-in file is opened while it is filled in: folders and `agy` are only looked at. The views are
// audit_ui's (NewToolProfileView.swift), the rules NewToolDraft's (ToolCatalog.swift). No view here.

import AppKit
import audit_ui

extension NewProfileView {
    init(model: SettingsModel) {
        self.init(live: LiveValue([model]) { NewProfileValue(provider: model.newProvider.rawValue, locked: model.draft?.locked == true) },
                  pick: { model.pickNewProvider(ProviderKind(rawValue: $0)) },
                  claudePage: { NewAccountView(model: model) },
                  toolPage: { NewToolProfileView(model: model, provider: ProviderKind(rawValue: $0)) })
    }
}

extension NewToolProfileView {
    init(model: SettingsModel, provider: ProviderKind) {
        self.init(live: LiveValue([model]) { model.newToolValue(provider) }, actions: model.newToolActions(provider))
    }
}

extension SettingsModel {
    /// The switch at the top of ＋ Add profile. A Claude setup that has made a folder is finished or cancelled first.
    func pickNewProvider(_ provider: ProviderKind) {
        guard draft?.locked != true else { return }
        if !provider.isClaude, toolDrafts[provider] == nil { toolDrafts[provider] = freshToolDraft(provider) }
        newProvider = provider
    }

    private func freshToolDraft(_ provider: ProviderKind) -> NewToolDraft {
        NewToolDraft.make(provider, takenNames: profileNames(), usedAccents: accounts.map { $0.accentColor.rawValue } + tools.map(\.accent),
                          tools: tools, home: toolHome)
    }

    func toolDraft(_ provider: ProviderKind) -> NewToolDraft { toolDrafts[provider] ?? freshToolDraft(provider) }

    func editToolDraft(_ provider: ProviderKind, _ change: (inout NewToolDraft) -> Void) {
        var d = toolDraft(provider)
        change(&d)
        toolDrafts[provider] = d
    }

    /// Cancel on a tool's page: the page goes, and with it a Claude setup nothing was typed or made in.
    func cancelNewTool() {
        toolDrafts = [:]
        newProvider = .claude
        if let d = draft, d.name.isEmpty, !d.started { cancelNew() } else { selection = homeSelection }
    }

    func addNewTool(_ provider: ProviderKind) {
        let d = toolDraft(provider)
        guard d.wait(takenNames: profileNames(), tools: tools) == nil else { return }
        do { addToolProfile(try d.entry(tools: tools)) }
        catch { editToolDraft(provider) { $0.problem = PlainWords.why(error) } }
    }

    func pickToolFolder(_ provider: ProviderKind, _ path: String) {
        switch ToolFolderRules.check(provider: provider, folder: path, among: tools) {
        case .success(let kept): editToolDraft(provider) { $0.folder = kept; $0.problem = nil }
        case .failure(let why): editToolDraft(provider) { $0.problem = why.words }
        }
    }

    /// The `agy` picked for the profile being added (nil: found by itself). Looked at, never run.
    func pickToolDraftProgram(_ provider: ProviderKind, _ path: String?) {
        guard let path else { editToolDraft(provider) { $0.agyPath = nil; $0.problem = nil }; return }
        guard let usable = ToolMigrationPlanner.probeExecutableBinary(at: path) else { editToolDraft(provider) { $0.problem = Self.notAProgram }; return }
        editToolDraft(provider) { $0.agyPath = usable; $0.problem = nil }
    }

    func newToolValue(_ provider: ProviderKind) -> NewToolProfileValue {
        let d = toolDraft(provider)
        var v = NewToolProfileValue()
        v.antigravity = provider == .antigravity
        v.name = d.name; v.label = d.customLabel ?? NewToolDraft.defaultLabel(provider)
        v.colour = d.accent; v.colours = TileColor.accents.map { ColourOption($0) }
        v.folder = d.folder.map { tildeNoIds($0) }
        v.folderNote = folderNote(d)
        if v.antigravity {
            v.program = toolProgram(d.agyPath).map { tildeNoIds($0) }
            v.programPicked = d.agyPath != nil
            v.consent = d.consent
        }
        v.problem = d.problem
        let wait = d.wait(takenNames: profileNames(), tools: tools)
        v.ready = wait == nil
        v.hint = wait ?? (!v.antigravity ? "Its session logs are read once it is added."
            : d.consent ? "The agent reads it with agy once it is added." : "Added without running agy; you can allow it later.")
        return v
    }

    private func folderNote(_ d: NewToolDraft) -> String? {
        if let folder = d.folder {
            return d.provider == .codex && !ToolFolderRules.hasSessions(folder)
                ? "No sessions here yet: limits appear once Codex has run with this folder." : nil
        }
        let usual = NewToolDraft.usualFolder(d.provider, home: toolHome)
        if let holder = ToolFolderRules.holder(provider: d.provider, folder: usual, among: tools) {
            return "\(tildeNoIds(usual)) is the profile “\(holder.name)” already."
        }
        return ToolFolderRules.real(usual) == nil ? "\(tildeNoIds(usual)) isn't there." : nil
    }

    func newToolActions(_ provider: ProviderKind) -> NewToolProfileActions {
        var a = NewToolProfileActions()
        a.setName = { [self] name in editToolDraft(provider) { $0.name = name } }
        a.setLabel = { [self] label in editToolDraft(provider) { $0.customLabel = label } }
        a.setColour = { [self] colour in editToolDraft(provider) { $0.accent = colour } }
        a.chooseFolder = { [self] in if let picked = pickFolder() { pickToolFolder(provider, expand(picked)) } }
        a.chooseProgram = { [self] in if let picked = pickProgram() { pickToolDraftProgram(provider, picked) } }
        a.autoProgram = { [self] in pickToolDraftProgram(provider, nil) }
        a.setConsent = { [self] on in editToolDraft(provider) { $0.consent = on } }
        a.cancel = { [self] in cancelNewTool() }
        a.add = { [self] in addNewTool(provider) }
        return a
    }
}
