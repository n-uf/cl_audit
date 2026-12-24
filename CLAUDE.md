cl_audit: a macOS app (settings window, menu bar, Dock icons) in Swift, AppKit and SwiftUI, built with plain `swiftc`
(`build.sh`); no Xcode project, no SwiftPM. The shared kit is vendored in `Vendor/cl_kit-<tag>/` and never edited.

## UI: all new UI goes in the UI module (operator's standing rule, 2026-12-02)

- New UI goes in `Modules/audit_ui/`, a Swift module named `audit_ui` (internal modules take plain names; only a library is
  `cl_*`, as `cl_ui`). Never a new view, panel, window, button style or AppKit view in `Sources/`, and no new file there that
  imports SwiftUI. The name is the one variable `ui_module_name` in `scripts/ui-module.sh`.
- A view in the module takes values and closures, never a singleton and never a whole app model: the app passes in what it
  shows and what to do (`Feed<Value>`, ProfileCore's, carries a live value the app sets; `LiveValue` one it works out from its own
  objects when the view asks; `LiveOwner` keeps an object of the app's as long as the view). The app's side is an `extension` of the
  view in the `Sources/` file of the same subject, with an `init` that takes the app's types: that file imports `audit_ui`, not
  SwiftUI (one that has to name a `Binding`, a `Color` or an `AnyView` sits in a page that still has it). The module may import SwiftUI,
  AppKit, Foundation, Charts, cl_ui's CLUI and CLUITokens, and the kit's ProfileCore, AddressPrivacy and MenuRows only; no Runs, ClaudeAuth,
  UserDefaults, FileManager, Process, NSWorkspace, open/save panels, `DispatchQueue.global`, `.shared`;
  `module_rules` in `scripts/modules.sh` is the lint, and it fails the build before the module compiles.
- To add a type: put it in `Modules/audit_ui/<File>.swift`, mark what the app uses `public` (the type, its `init`, `body`,
  static members), put `import audit_ui` in each Sources/ or Checks/ file that uses it. Keep names and pixels: moving is not
  redesigning. A type already in `Sources/` that you touch for UI reasons moves in first, in its own commit.
- The guard enforces it: `scripts/ui-guard.sh` (run by `build.sh`) fails the build for a view type or a SwiftUI-importing file
  in `Sources/` that is not in `scripts/ui-legacy.txt` (a subclass of a view type, a `*Style`, a `Layout`, a CALayer count
  too). That baseline only shrinks: never add a line (the guard itself fails the build, in a git checkout, on a line the
  copy at the merge-base with main lacks). It always equals the tree: when a type leaves `Sources/`, the guard fails on the
  stale entry until `scripts/ui-guard.sh --update-baseline` drops it. `Checks/run.sh uiguard` proves the guard, with no
  compile. `scripts/ui-guard.sh --list` prints what the tree holds, without the prefixes, so it can't be pasted in as a baseline.
- Moving or splitting a legacy type inside `Sources/` fails the build on purpose (the new place is a new baseline line): move
  it into `Modules/audit_ui/` instead.
- What the guard can't see: new UI added as an extension, a computed property or a `some View` function on a legacy view
  is not counted; review catches it, not the build. It still belongs in `audit_ui`.
- Not scanned, exempt: `Widget/WidgetViews.swift` and `DockTile/Plugin.swift`. They are separate targets (the widget
  extension, the Dock tile plug-in that runs in the Dock's process) and can't take `audit_ui` views.
- `DockTile/` (the plug-in) and `IconHost/` (the program of every profile's Dock icon app) take no SwiftUI at all, and nothing that
  reads a sign-in, runs a program or asks the network. Their sources are the short lists in `scripts/dock-programs.sh`; what they
  hold is checked on the built files (`scripts/isolation.sh`, by `scripts/app-report.sh` and `Checks/run.sh docktile`).
- What is left of the UI in `Sources/` is eight pages (`Settings.swift`, `Launcher.swift`, `NewAccount.swift`, `ImportPage.swift`,
  `ExportPage.swift`, `MenuBar.swift`, `SwitchPage.swift`, `RestorePage.swift`), which move next; every other file there has no
  SwiftUI. A control cl_ui has (swatches, tiles, the preview strip, wrapping chips) is cl_ui's: never a copy here.

## Building and checking

- Build only through the heavy queue: `~/.claude/bin/heavy.sh -- ./build.sh --no-install` (`--clean` removes the built
  modules; a module whose sources, flags and imports are unchanged is skipped). Never plain `./build.sh`.
- Suites: `~/.claude/bin/heavy.sh -- Checks/run.sh <suite>`, one at a time; never a full render run (`RENDER_ONLY=<prefix>`
  for pictures). `Checks/run.sh audit_ui` checks the UI module on its own, `uiguard` the guard.
- cl_kit, cl_ui and agent-usage can each be a local checkout for a try: `CL_KIT_LOCAL`, `CL_UI_LOCAL`, `AGENT_USAGE_LOCAL`
  (`scripts/modules.sh`, `scripts/agent-usage.sh`). Such a build is never installed or released.
- Edit tracked files with the editor tool, not sed or scripted rewrites.
