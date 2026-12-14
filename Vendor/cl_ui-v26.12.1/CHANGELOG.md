# Changelog

All notable changes to cl_ui are listed here, newest first, one line per change. Calendar versions, `YY.M.R`, tagged
`vYY.M.R` (see README ▸ Versions and release).

## 26.12.1

A settings label is never cut (operator's rule, 2026-12-13). `SRow`'s label column is now as wide as the card's widest label with
its (i) (146 pt at least, half the row at most), a longer label wraps with the (i) beside it, and a row under 250 pt, or a control that
can't get as narrow as the room beside the label (segments, a fixed field), puts the control under its label; `SRow.labelWidth` is the least width, not the fixed one. `ColumnHead` wraps instead of shrinking. New for checks:
`View.cutLabelWatch(_:font:reserve:)` (on a view as wide as the label was offered), `View.collectingCutLabels`, `CutLabelsKey`, `CutLabel` and `EnvironmentValues.reportsCutLabels` find a label
that can't be read; the gallery proves them.

## 26.12.0

First release: the look that cl_audit kept in an internal module (`Modules/cl_ui`), moved out unchanged into its own
repository so that cl_audit and cl_quick can share it. No type was renamed and no behaviour changed in the move; cl_audit
uses this tag and deletes its own copy.

- **Tokens and environment (`Faces.swift`).** `Face` (Std, Black, Silver), `FaceTheme` with `Finish`, `Well`, `Surface` and
  `GrainSpec`, `\.face` and `View.face(_:)`, `SplitAmber`, and `LevelInk` with `LevelTone` (the level colours as tokens:
  `FaceTheme.levelColor(_ tone: LevelTone)`; an app maps its own level type to a tone).
- **Shapes, lights, keys and displays (`Faces.swift`).** `RaisedShape`, `WellShape`, `SurfaceShape`, `LampStrip`, `LED`,
  `PulsingSymbol`, `KeyKind`, `KeyLook`, `PressableKey`, `PageKeys`, `KeyPicker`, `LEDSwitchStyle`, `LEDRadio`,
  `FacePicker`, `Printed`, `EngravedRule`, `StripDivider`, `ChassisBackground`, `DisplayWindow`, `LitDisplay`,
  `DisplayGlass`, `MenuWell` and `WellField` (an app's hidden-address stand-in goes in a slot; cl_ui imports no
  AddressPrivacy).
- **Buttons and pickers (`Style.swift`).** `PillButtonStyle` (with `sentence`), `PillPicker` (with `size`,
  `segmentWidth`, `animates`, `equalWidth`), `KeySegments`, `SegTabs` with `SegTabsLook`.
- **Settings parts (`SettingsParts.swift`).** `SCard` (`line:` and `top:`), `SRow`, `SRowLine`, `SSwitch` with
  `SwitchProgress`, `SSegments`, `SField`, `InfoDot`, `ValueStepper`, `InSettingsColumn`, `SettingsColumns`, `ColumnHead`,
  `TileKey` and `TileText` (an app's profile lamp goes in its `lamp` slot).
- **The gallery (`Gallery/main.swift`, `scripts/gallery.sh`).** Every main control in each face, drawn without an app in
  seconds; the release check with the apps' render prefixes.
