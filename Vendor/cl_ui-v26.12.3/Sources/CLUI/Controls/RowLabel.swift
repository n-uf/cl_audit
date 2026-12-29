// What a settings row is called, for the control in it: a screen reader names the switch or the field by its row.

import SwiftUI

private struct SettingsRowLabelKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// The label of the settings row a control is in (SRow sets it); nil outside one.
    public var settingsRowLabel: String? {
        get { self[SettingsRowLabelKey.self] }
        set { self[SettingsRowLabelKey.self] = newValue }
    }
}
