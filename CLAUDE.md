cl_audit: a macOS app (settings window, menu bar, Dock icons) in Swift, AppKit and SwiftUI, built with plain `swiftc`
(`build.sh`); no Xcode project, no SwiftPM. The shared kit is vendored in `Vendor/cl_kit-<tag>/` and never edited.

## UI: all new UI goes in the UI module (operator's standing rule, 2026-12-02)

- New UI goes in `Modules/audit_ui/`, a Swift module named `audit_ui` (internal modules take plain names; only a library is
  `cl_*`, as `cl_ui`). Never a new view, panel, window, button style or AppKit view in `Sources/`, and no new file there that
  imports SwiftUI. The name is the one variable `ui_module_name` in `scripts/ui-module.sh`.
- A view in the module takes values and closures, never a singleton and never a whole app model: the app passes in what it
  shows and what to do (`Feed<Value>` carries a live value, `Modules/audit_ui/Feed.swift`). The module may import SwiftUI,
  AppKit, Foundation, Charts and the kit's ProfileCore, AddressPrivacy and MenuRows only; no Runs, ClaudeAuth,
  UserDefaults, FileManager, Process, NSWorkspace, open/save panels, `DispatchQueue.global`, `.shared`;
  `module_rules` in `scripts/modules.sh` is the lint, and it fails the build before the module compiles.
- To add a type: put it in `Modules/audit_ui/<File>.swift`, mark what the app uses `public` (the type, its `init`, `body`,
  static members), put `import audit_ui` in each Sources/ or Checks/ file that uses it. Keep names and pixels: moving is not
  redesigning. A type already in `Sources/` that you touch for UI reasons moves in first, in its own commit.
- The guard enforces it: `scripts/ui-guard.sh` (run by `build.sh`) fails the build for a view type or a SwiftUI-importing file
  in `Sources/` that is not in `scripts/ui-legacy.txt` (a subclass of a view type, a `*Style`, a `Layout`, a CALayer count
  too). That baseline only shrinks: never add a line (`Checks/uiguard.sh` fails when it has a line main's copy lacks). It
  always equals the tree: when a type leaves `Sources/`, the guard fails on the stale entry until
  `scripts/ui-guard.sh --update-baseline` drops it. `Checks/run.sh uiguard` proves the guard, with no compile.
- The shared look files (`Faces.swift`, `Style.swift`, `Settings.swift`, `SettingsLayout.swift`) are being cut down for the
  shared UI library (cl_ui): check with the hub before editing them.

## Building and checking

- Build only through the heavy queue: `~/.claude/bin/heavy.sh -- ./build.sh --no-install` (`--clean` removes the built
  modules; a module whose sources, flags and imports are unchanged is skipped). Never plain `./build.sh`.
- Suites: `~/.claude/bin/heavy.sh -- Checks/run.sh <suite>`, one at a time; never a full render run (`RENDER_ONLY=<prefix>`
  for pictures). `Checks/run.sh audit_ui` checks the UI module on its own, `uiguard` the guard.
- Edit tracked files with the editor tool, not sed or scripted rewrites.
