# Changelog

All notable changes to cl_ui are listed here, newest first, one line per change. Calendar versions, `YY.M.R`, tagged
`vYY.M.R` (see README ▸ Versions and release).

## 26.12.3

- **`UsageMeterBar` (`ElapsedTick`):** clipped the elapsed-time tick horizontally to the bar's `[0, width]` bounds (matching
  `MeterPainter`) while preserving its vertical overhang, stroke, and shadow.
- **Docs:** updated `CLAUDE.md` with `IdentityBadge`/`IdentityBadgePainter`/`MeterPainter`, `TokenColor.solidInk(on:)`,
  `FaceTheme` flyweights, `TileKey` and offscreen bitmap paint-stability gates, `nuf-run --macos` check sets, and
  `## Unreleased` vs boundary-release rules.
- **`MeterPainter`, `IdentityBadgePainter`, and `UsageMeterValue`:** standardized finite-rect guards in both painters, horizontal end
  clipping of `MeterPainter`'s elapsed-time tick (preserving its vertical overhang), and `UsageMeterValue.lit(of:)` guards for
  zero/negative segment counts and `share >= 1`.
- **`IdentityBadgePainter` and `MeterPainter`:** the identity badge and the usage meter drawn into a `CGContext` without SwiftUI, for a Dock
  tile, a menu item, a menu bar item or a widget; `IdentityBadgePainter.image(_:theme:)` is the badge as an `NSImage`. `UsageMeterValue`
  is in `CLUITokens` now, still seen through `import cl_ui`.
- **A tile's second line at 4.5:1** on every face (`TileText.subInk(_:)`), at full strength on Std and Black.
- **A latched key's glow stays on the key,** as a tile's does: `PageKeys`, `KeyPicker`, `WrapChips` and `.primary` keys too.
- With Reduce motion the light under the pointer and the focus ring of a switch's key and of a tile change at once as well.
- A badge says no comma after its name where the provider's label is blank; its letters are measured by CoreText, on any thread.
- **Keys and switches stay put.** A key or switch paints the same pixels up, held and pressed: its outline, hard edge and shadow no
  longer move or shrink, only its face changes, and the change fades (not with Reduce motion). A latched Silver key now keeps its shadow.
- **Words at 4.5:1 without Increase contrast too.** Lighter `faint`, level grey, red and crimson, key legend and menu prompt on Std and
  Black; darker `faint`, `print`, `link`, `caution`, `danger`, `ok`, level colours and stale amber on Silver; a display's second part is
  stronger on every face. `levelColor` gives the face's ink on Std and Black too. `LevelPalette`'s fills are as they were.
- **`TokenColor.solidInk(on:)`:** black or white for words on a fill, whichever reads best.
- **`IdentityBadgeView`:** whose something is, in 18 to 22 pt: one to three letters (`.monogram`), letters in a ring (`.ring`), one of
  sixteen symbols (`.emblem`, `IdentityBadgeSymbols`) or the app's own picture (`.usageTile`), with a provider's marker in the corner
  (`IdentityProviderPip`) and a muted look. `IdentityBadgeSpec` and `IdentityBadgeLayout` are values in `CLUITokens`, for an AppKit drawing.
- `TokenColor` is `Codable`.
- **A profile tile stays put.** A `TileKey` paints the same pixels chosen or not, and the change fades (not with Reduce motion).
- **Silver, and dimmed tones, at 4.5:1.** `ColumnHead` is burnt orange on Silver; `SegTabs` has dark print on a light track there
  (`SegTabsLook.colours(_:)`); a display's second part keeps more of its colour in the tones (`Tone.dimInk(_:)`).
- With Reduce motion an on/off key changes at once even inside the app's own `withAnimation`.
- A `FaceTheme` is held to 16 bytes, a reference and three small fields.
- CI never cancels a run on main; the lint refuses key-shaped strings and personal paths, in a file whose name starts with a dash too,
  and fails where there is nothing to scan; the bench's slow switch waits out a busy machine.

## 26.12.2

Two libraries, Swift 6, and a face for Increase contrast. `import cl_ui` stays; what an app may have to change is under
"Compatibility".

- **Libraries.** `CLUITokens` is the look as values, without SwiftUI, for a Dock tile plug-in; `CLUI` is the views over it (and
  re-exports it); `cl_ui` is `CLUI` under the apps' name. `Package.swift` builds them with SwiftPM; `scripts/modules.sh` still builds
  them with `swiftc` (now two static libraries, `libCLUITokens.a` beside `libcl_ui.a`; `ui_link` names both; `ui_tokens_build` and
  `ui_tokens_link` are for a plug-in). Swift 6 language mode, macOS 13, safe for an app extension.
- **Tokens.** `TokenColor` (with `contrast(on:)`), `FaceInk` (`theme.ink`), `LampInk`, `LevelPalette` (`.panel` and `.tile`), `HatchSpec`,
  `SpaceScale`, `RadiusScale`, `TypeScale`, `MotionScale`, and hex helpers on `NSColor` and `CGColor`.
- **Increase contrast.** `FaceTheme.of(_:highContrast:)`: outlines at 32% or more, plain plates, words at 4.5:1 or more, outlines and
  lamps at 3:1 or more. `.face(_:)` follows the person's setting; `.face(_:highContrast:)` sets it for a picture or a check.
- **Reduce motion.** `PillPicker` and `PulsingSymbol` keep still. Movement comes from `FaceTheme.animation(_:reduceMotion:)`.
- **Keyboard and screen reader.** `CLFocusRing` (`clFocusRing(radius:)`) on every control, `SField` and a `TileKey` in a plain button
  among them; a control in an `SRow` is named by the row (`\.settingsRowLabel`); pickers say which choice is chosen; card titles and
  column heads are headings.
- **New surfaces and primitives.** `StaleHatch`, `StatusBanner`, `KbdBadge`, `CLWindowChrome` (`clWindowChrome(_:)`), `Printed(wraps:)`.
- **New controls.** `WrapFlowLayout`, `TileGrid`, `SwatchRow`, `DotChoice`, `PreviewStrip`, `WrapChips`. `WellField` takes `width`,
  `size`, `weight`, `secure`, `look`, `takesFocus` and `cursor` (a still for a picture, also `\.fieldCursor`), and has an
  `onCommit` form for settings pages.
- **New meters**, plain values in: `UsageMeterBar` (`UsageMeterValue`), `PaceBar`, `PaceTick`, `PaceBadge`, `StaleIcon`, `StaleAgeBadge`,
  `ProviderChip`, `EmptyStateView`, `DoctorRow`. A number that isn't one (NaN, infinite) reads as "no number". `StaleIcon.image` takes
  the colour of its exclamation mark.
- **Labels.** Card titles, column heads, segments, tabs, tiles and keys are watched too: `cutLineWatch`, `labelEdgeWatch`,
  `cutLabelWatch(…tracking:uppercase:)`, `collectingCutLabels(edges:)`, `collectingLabelFrames`. A card's title that is too long for
  the card goes on to a second line.
- **Nothing moves.** `SSwitch` keeps room for its widest words, and says why a change failed in their place, not on a line under it; a
  switch that is on stays level with one that is off; a pressed key goes down half a point, not one.
- **Checks.** `scripts/check-package.sh`, `scripts/lint.sh`, and the bench (`Gallery/Bench`, `Gallery/Audit`): every control in 120
  looks, judged for cut labels, movement, names and contrast. `controlState(_:)` draws a control in a state. `nuf.yaml`.

Compatibility with 26.12.1. Every public type, initialiser and environment value is still there under its name.

- `Finish`, `Well` and `GrainSpec` hold token values: a field read as a SwiftUI colour needs `.color` (`theme.module.hi.color`), and
  `stops` needs `.gradient`. Built from literals (`.hex(…)`, `.white(0.1)`, `.black`) they read as before.
- The colours of `FaceTheme` are computed from `theme.ink`: they read and set as before.
- An app module that has its own public `PaceTick`, `SwatchRow`, `DotChoice`, `PreviewStrip` or `WrapChips` in a module of its own
  makes that name ambiguous where both are imported: delete the app's copy.
- A row whose control is a `WrapFlowLayout` with an item wider than the room beside the label puts it under the label, as it does any
  control that can't get that narrow.
- The sources are in folders: a script that reads `Sources/*.swift` finds nothing; use `ui_sources`.
- `SSwitch` with words for both states is as wide as its widest words.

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
