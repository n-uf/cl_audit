// A profile's accounts in Settings ▸ a profile ▸ Claude Code ▸ Accounts, the app's side of audit_ui's AccountsView.swift: what a
// click does to the standby selection, and what the lines about a running switch say.

import AddressPrivacy
import audit_ui

/// The standby selection in Settings ▸ Accounts: what a click does to it. A standby row's click selects it, or deselects
/// it when it is the one selected; a click on the in-use box clears it, and does nothing while nothing is selected.
enum StandbyPick {
    static let clearName = "Clear selection"
    static let clearHelp = "Click to clear the selection"

    /// The selection after a click on the standby row `row`.
    static func afterRowClick(_ picked: String?, row: String) -> String? { picked == row ? nil : row }

    /// Whether the in-use box takes a click: only while a standby is selected (the click then clears it).
    static func inUseTakesClick(_ picked: String?) -> Bool { picked != nil }

    /// The in-use box's click (the normal one, and both split boxes): `clear` while a standby is selected, else none.
    static func inUseTap(_ picked: String?, clear: @escaping () -> Void) -> (() -> Void)? { inUseTakesClick(picked) ? clear : nil }
}

extension AgainEndedLine {
    /// The runner's line once its Sign in again ended (SwitchRunner.againLine).
    init(runner: SwitchRunner) {
        self.init(live: LiveValue([runner]) { runner.againLine.map { Words(text: $0.text, tone: $0.tone) } })
    }
}

extension SwitchStripLine {
    /// The runner's one line for Settings ▸ Accounts (SwitchPage.settingsStrip).
    init(runner: SwitchRunner) {
        self.init(live: LiveValue([runner]) {
            SwitchPage.settingsStrip(runner.phase, again: runner.goal?.again == true, canUndo: runner.canUndo,
                                     failedAt: runner.failedStep, started: runner.goal?.started)
                .map { DisplayWords(text: $0.text, dim: $0.dim, tone: $0.tone) }
        })
    }
}
