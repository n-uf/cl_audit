cl_audit: a macOS app (settings window, menu bar, Dock icons) in Swift, AppKit and SwiftUI, built with plain `swiftc`
(`build.sh`); no Xcode project. `Package.swift` is for editors and quick typechecks only and ships nothing. The shared kit is vendored in `Vendor/cl_kit-<tag>/` and never edited.

## UI: all UI is in the UI module, none in `Sources/` (operator's standing rule, 2026-12-02; empty since 2026-12-23)

- All UI is in `Modules/audit_ui/`, a Swift module named `audit_ui` (internal modules take plain names; only a library is
  `cl_*`, as `cl_ui`). `Sources/` has no view, panel, window, menu, button style, layer or AppKit view class, and no file there
  imports SwiftUI, with no exceptions. The name is the one variable `ui_module_name` in `scripts/ui-module.sh`.
- A view in the module takes values and closures, never a singleton and never a whole app model: the app passes in what it
  shows and what to do (`Feed<Value>`, ProfileCore's, carries a live value the app sets; `LiveValue` one it works out from its own
  objects when the view asks; `LiveOwner` keeps an object of the app's as long as the view). The app's side is an `extension` of the
  view in the `Sources/` file of the same subject, with an `init` that takes the app's types: that file imports `audit_ui`, not
  SwiftUI, so it names no `Binding`, `Color` or `AnyView`: a choice goes back by a closure, a colour as an `NSColor`, a part of a
  page as a closure that returns the module's own type. A window's content is the module's too (`controller()` in
  `MainWindow.swift`): the app only puts it in a plain `NSWindow` or `NSPanel`. The module may import SwiftUI,
  AppKit, Foundation, Charts, cl_ui's CLUI and CLUITokens, and the kit's ProfileCore, AddressPrivacy and MenuRows only; no Runs, ClaudeAuth,
  UserDefaults, FileManager, Process, NSWorkspace, open/save panels, `DispatchQueue.global`, `.shared`;
  `module_rules` in `scripts/modules.sh` is the lint, and it fails the build before the module compiles.
- To add a type: put it in `Modules/audit_ui/<File>.swift`, mark what the app uses `public` (the type, its `init`, `body`,
  static members) and nothing else (a suite reaches the rest with `@testable import`), put `import audit_ui` in each Sources/ or Checks/ file that uses it.
- The guard enforces it: `scripts/ui-guard.sh` (run by `build.sh`) fails the build for any view type in `Sources/` (a subclass of a
  view type, a conformance given in an extension, a `*Style`, a `Layout`, an `NSMenu`, a CALayer count too) and any file there that
  imports SwiftUI. There is no list of allowed ones and no key that makes one: the old list, `scripts/ui-legacy.txt`, fails the
  build if it comes back. It judges the tree alone, whatever main holds. `Checks/run.sh uiguard` proves the guard, with no
  compile; `scripts/ui-guard.sh --list` prints what `Sources/` holds (nothing).
- What the guard can't see: UI put together in `Sources/` from plain AppKit objects, with no class of its own (labels added to a
  view by hand). Review catches it, not the build. It still belongs in `audit_ui`.
- Not scanned, exempt: `Widget/WidgetViews.swift`, `DockTile/Plugin.swift` and `DockTile/TileView.swift` (the AppKit view a tile is
  drawn in, the plug-in's and the Dock icon apps'). They are separate targets (the widget extension, the Dock tile plug-in that runs in
  the Dock's process) and can't take `audit_ui` views.
- `DockTile/` (the plug-in) and `IconHost/` (the program of every profile's Dock icon app) take no SwiftUI at all, and nothing that
  reads a sign-in, runs a program or asks the network. Their sources are the short lists in `scripts/dock-programs.sh`; what they
  hold is checked on the built files (`scripts/isolation.sh`, by `scripts/app-report.sh` and `Checks/run.sh docktile`).
- A control cl_ui has (swatches, tiles, the preview strip, wrapping chips) is cl_ui's: never a copy here.
- The suites and renders make a page with a binding, or reach a card of it, through `Checks/support/Pages.swift`, never through code
  in the app.

## Building and checking

- Build only through the heavy queue: `~/.claude/bin/heavy.sh -- ./build.sh --no-install` (`--clean` removes the built
  modules; a module whose sources, flags and imports are unchanged is skipped). Never plain `./build.sh`.
- Suites: `~/.claude/bin/heavy.sh -- Checks/run.sh <suite>`, one at a time; never a full render run (`RENDER_ONLY=<prefix>`
  for pictures). `Checks/run.sh audit_ui` checks the UI module on its own, `uiguard` the guard.
- `Modules/audit_ui/`, `DockTile/`, `IconHost/` and `Widget/` are built in the Swift 6 mode, with no warning of it and no new
  `nonisolated(unsafe)`; `Sources/` is still in the Swift 5 mode. So what they share with the app must compile in both, and what the app calls on
  the main actor is `@preconcurrency @MainActor`. Quick typecheck of those four: `~/.claude/bin/heavy.sh -- scripts/package.sh`
  (`Package.swift`; a file added to the tile's or the widget's list goes there too, with a link in `SwiftPM/`:
  `scripts/static-gates.sh package` says what is missing).
- cl_kit, cl_ui and agent-usage can each be a local checkout for a try: `CL_KIT_LOCAL`, `CL_UI_LOCAL`, `AGENT_USAGE_LOCAL`
  (`scripts/modules.sh`, `scripts/agent-usage.sh`). Such a build is never installed or released.
- Edit tracked files with the editor tool, not sed or scripted rewrites.
