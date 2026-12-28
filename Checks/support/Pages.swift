// The app's pages as the suites and the renders make them: on a profile or a draft held by a binding, and the parts of a page a check reads.
import AddressPrivacy
@testable import audit_ui
import SwiftUI
@testable import UsageDockChecks

/// A saved profile as Settings shows it, never edited.
func savedProfile(_ e: AccountEntry, _ model: SettingsModel) -> SavedProfile { SavedProfile(entry: e, edit: { _ in }, model: model) }

private func editing(_ entry: Binding<AccountEntry>) -> EntryEdit {
    { change in var e = entry.wrappedValue; change(&e); entry.wrappedValue = e }
}

extension AccountSettings {
    init(entry: Binding<AccountEntry>, model: SettingsModel, width: CGFloat = 1280, picked: String? = nil) {
        self.init(entry: entry.wrappedValue, edit: editing(entry), model: model, width: width, picked: picked)
    }
    // (as built: a view's own state is what it starts with)
    var accountCard: some View { page.accountCard }
    var codeCard: some View { page.codeCard }
    var windowCard: some View { page.windowCard }
    var updatesCard: some View { page.updatesCard }
    var dockIconCard: some View { page.dockIconCard }
    var inUseBox: some View { page.inUseBox(live.value.accounts) }
    var accountRows: some View { page.accountRows(live.value.accounts) }
    /// The two rows of a split by hand, while there is one.
    var splitTerminalBox: Any? { live.value.accounts.band.map { page.splitTerminalBox($0) } }
    var splitAppBox: Any? { live.value.accounts.band.map { page.splitAppBox($0) } }
    /// Claude Code's own row, while there is one.
    var codeBox: Any? { live.value.accounts.code.map { page.codeBox($0) } }
}

extension MenuBarCard {
    init(entry: Binding<AccountEntry>) { self.init(entry: entry.wrappedValue, edit: editing(entry)) }
}

extension WaitingCard {
    /// `renderState`, `renderDenied`: renders only.
    init(entry: Binding<AccountEntry>, renderState: WaitingOnYou.State? = nil, renderDenied: Bool = false) {
        self.init(entry: entry.wrappedValue, set: { entry.wrappedValue.waiting = $0 }, renderState: renderState, renderDenied: renderDenied)
    }
}

extension NewAccountView {
    init(draft: Binding<NewAccountDraft>, model: SettingsModel) {
        self.init(draft: { draft.wrappedValue }, set: { draft.wrappedValue = $0 }, model: model)
    }
}

extension ProfileCards {
    init(model: LauncherModel, actions: LauncherActions, lead: AnyView?) { self = ProfileCards(model: model, actions: actions).leading(lead) }
}

extension ProfileControls {
    init(row: AccountRow, actions: LauncherActions) { self.init(value: ProfileControlsValue(row), act: { _ in }) }
}

extension AccountBoxTitle {
    init(text: String, arrows: Bool = true, clickable: Bool = true) { self.init(text: text, arrows: arrows, clickable: clickable, privacy: AddressPrivacy.shared) }
}
