// A profile's accounts in Settings ▸ a profile ▸ Claude Code ▸ Accounts, the app's side of audit_ui's AccountsView.swift: what the lines
// about a running switch say.

import audit_ui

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
