cl_audit: a macOS app (settings window, menu bar, Dock icons) in Swift, AppKit and SwiftUI, built with plain `swiftc`
(`build.sh`); no Xcode project. `Package.swift` is for editors and quick typechecks only and ships nothing. The shared kit is vendored in `Vendor/cl_kit-<tag>/` and never edited.

## UI: all UI is in the UI module, none in `Sources/` or `Agent/` (operator's standing rule, 2026-12-02; empty since 2026-12-23)

- All UI is in `Modules/audit_ui/`, a Swift module named `audit_ui` (internal modules take plain names; only a library is
  `cl_*`, as `cl_ui`). `Sources/` and `Agent/` have no view, panel, window, menu, button style, layer or AppKit view class, and no file
  in them imports SwiftUI, with no exceptions. The name is the one variable `ui_module_name` in `scripts/ui-module.sh`.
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
- The guard enforces it: `scripts/ui-guard.sh` (run by `build.sh`) fails the build for any view type in `Sources/` or `Agent/` (a subclass of a
  view type, a conformance given in an extension, a `*Style`, a `Layout`, an `NSMenu`, a CALayer count too) and any file there that
  imports SwiftUI. There is no list of allowed ones and no key that makes one: the old list, `scripts/ui-legacy.txt`, fails the
  build if it comes back. It judges the tree alone, whatever main holds. `Checks/run.sh uiguard` proves the guard, with no
  compile; `scripts/ui-guard.sh --list` prints what `Sources/` and `Agent/` hold (nothing).
- What the guard can't see: UI put together in `Sources/` or `Agent/` from plain AppKit objects, with no class of its own (labels added to a
  view by hand). Review catches it, not the build. It still belongs in `audit_ui`.
- Not scanned, exempt: `Widget/WidgetViews.swift`, `DockTile/Plugin.swift` and `DockTile/TileView.swift` (the AppKit view a tile is
  drawn in, the plug-in's and the Dock icon apps'). They are separate targets (the widget extension, the Dock tile plug-in that runs in
  the Dock's process) and can't take `audit_ui` views.
- `DockTile/` (the plug-in) and `IconHost/` (the program of every profile's Dock icon app) take no SwiftUI at all, and nothing that
  reads a sign-in, runs a program or asks the network. Their sources are the short lists in `scripts/dock-programs.sh`; what they
  hold is checked on the built files (`scripts/isolation.sh`, by `scripts/app-report.sh` and `Checks/run.sh docktile`).
- `Agent/AgentMain.swift` is the agent's own program: the list in `scripts/agent-program.sh` is what it is compiled from (what
  `Sources/AgentDelegate.swift` reaches), so a new file the agent needs goes there. Nothing that moves, backs up or restores sessions, no
  settings model, no Charts and no WidgetKit: `scripts/app-report.sh` fails the build. What only the app's program can do, the agent
  runs it for (the modes in `Sources/main.swift`).
- A control cl_ui has (swatches, tiles, the preview strip, wrapping chips) is cl_ui's: never a copy here.
- The suites and renders make a page with a binding, or reach a card of it, through `Checks/support/Pages.swift`, never through code
  in the app.

## Network and credential safety

- All requests that carry a sign-in token go through `DirectTransport` (`Sources/DirectTransport.swift`): an ephemeral `URLSessionConfiguration` per request (`urlCache = nil`, `urlCredentialStorage = nil`, `httpCookieStorage = nil`, `httpShouldSetCookies = false`), a bounded response body (`DirectTransport.maxBytes`), and strict HTTPS same-host/port redirect validation (`shouldFollowRedirect`).
- `URLSession.shared` and `URLSessionConfiguration.default` are statically banned across `Sources/`, `Modules/`, `DockTile/`, `IconHost/`, `Widget/`, and `Agent/` (`scripts/static-gates.sh net`). Legacy `Cache.db*` files (`Cache.db`, `Cache.db-journal`, `Cache.db-wal`, `Cache.db-shm`) are purged on startup.

## Fail-closed dual persistence and projection

- `accounts.json` and `status/<id>.json` (`0600`) are **strictly Claude-only**, preserving external tooling compatibility, move receipts, and older installs.
- Non-Claude profiles live in the sibling sidecar store `tools.json` and `tool-status/<id>.json` (`0600`), managed via `ToolProfiles`, `ProviderCapabilities`, and `ProfileCatalog` (unknown providers and fields round-trip losslessly). Compact 2-slot (`5-hour`, `Week`) limit projection follows the `PrimaryLimits` convention alongside `FreshnessPolicy` (legacy `ProfileCore` calculators and `ClaudeAsk` are deprecated; add no new rules there).
- File writes and locks are fail-closed: `O_NOFOLLOW`, `0600` files, `0700` directories, `F_FULLFSYNC`, atomic temp-and-rename, and `flock` locks that throw on timeout or symlink (never proceed unlocked).
- Always normalize paths with **pure UTF-8 lexical normalization** before `O_NOFOLLOW` — **never** call `URL.standardizedFileURL` or `standardized`, which on macOS delegates to `NSString.standardizingPath` and resolves symlinks when `..` is present and the target exists.
- Never hash `Data` (`Data.hashValue` has an 80-byte truncation bug on macOS `<= 26`): use `CryptoKit.SHA256` or exact byte/hex helpers.
- **Extension projection (planned — pending merge on `main`):** `public-summaries/surfaces/` (`index.json` plus opaque per-profile files) is the target read-only, PII-free projection boundary for `Widget`. Future shared tiers `cl_shell` (opt-in UI bridge) and `cl_devkit` (shared gates/toolchain) are likewise planned and not yet active on `main`.

## Building and checking

- Build only through the heavy queue: `~/.claude/bin/heavy.sh --local-only-why="Mac only swift build" -- ./build.sh --no-install` (`--clean` removes the built
  modules; a module whose sources, flags and imports are unchanged is skipped). Never plain `./build.sh`.
- Suites: `~/.claude/bin/heavy.sh --local-only-why="Mac only swift build" -- Checks/run.sh <suite>`, one at a time; never a full render run (`RENDER_ONLY=<prefix>`
  for pictures). `Checks/run.sh audit_ui` checks the UI module on its own, `uiguard` the guard.
- Static gates: `./scripts/static-gates.sh` (`ui`, `leaks`, `launcher`, `package`, `net`, `ci`, `dag`) reads the repository only (seconds, no compiler, same on Linux and macOS; `nuf.yaml` declares it for free Linux runners). For `$0` macOS offload via `nuf-run --macos`, `nuf.yaml` on `main` declares `mac-build`, `mac-package`, `mac-fast-suites` and `mac-suites-1a`, `1b`, `2a`, `2b`, `3a`, `3b`, `4a`, `4b`.
- Everything that ships is built in the Swift 6 mode, with no warning of it and no `nonisolated(unsafe)`: the app (`UsageDock`, all of
  `Sources/`: `build.sh`), the agent (`UsageDockAgent`, `Agent/AgentMain.swift` and the list in `scripts/agent-program.sh`),
  `Modules/audit_ui/`, `DockTile/`, `IconHost/` and `Widget/`. The check suites link `Sources/` as one module built in the Swift 6 mode
  too (`UsageDockChecks`, compiled once: `Checks/README.md`); the own files of the suites that link it (`compile()` in `Checks/run.sh`)
  are in the Swift 5 mode, so a main-actor type or entry point they call is `@preconcurrency @MainActor`. The standalone suites that
  compile a few sources of their own (`storage`, `storagecas`, `toolprofiles`, `auditipc`, `auditstore`, `dockbatcher`,
  `iconhostintegrity`, `toolcollector`) are built in the Swift 6 mode, suite files and all. `audit_ui` and `gallery` neither link
  `UsageDockChecks` nor use `compile()`: their suite programs (`Checks/audit_ui/main.swift`, cl_ui's `Gallery/main.swift`) are built
  in the Swift 5 mode, against modules built in the Swift 6 mode.
  - Models, runners and preferences of the pages are on the main actor; the engines (sessions, backups, scans, the switch, Uninstall, Doctor)
    stay off it, and never `DispatchQueue.main.sync`. What the work asks back of a page's object is one `nonisolated` value behind a lock.
  - Shared state: `OSAllocatedUnfairLock`, `LockedFields`, an `actor` or `@MainActor`; no new `@unchecked Sendable`. What a change replaces is
    returned out of the lock and let go of after it (`replace(with:)`, or `withExtendedLifetime(old) {}`: the optimiser may release it inside
    otherwise). No closure is called and no file read inside one.
  - `MainActor.assumeIsolated` only where the main thread is certain: a timer of the main run loop, a notice asked for on `queue: .main`,
    the main queue. The program stops there otherwise, and so does a main-actor `@objc` method or delegate macOS calls on another thread:
    such a one is `nonisolated` (the notifications' answers, `Sources/IconApp.swift`). A suite that gets there stops the same way.
  - Quick typecheck of the four targets of `Package.swift`: `~/.claude/bin/heavy.sh --local-only-why="Mac only swift build" -- scripts/package.sh`
  (`Package.swift`; a file added to the tile's or the widget's list goes there too, with a link in `SwiftPM/`:
  `scripts/static-gates.sh package` says what is missing).
- **Always qualify `Darwin.` on POSIX syscalls (`Darwin.poll`, `Darwin.read`, `Darwin.mkdir`, etc.) in `Sources/*.swift`:** the suites that compile a few sources into their own module (`storage`, `storagecas`) declare top-level names there, and one like `let read` would shadow a bare C call.
- cl_kit, cl_ui and agent-usage can each be a local checkout for a try: `CL_KIT_LOCAL`, `CL_UI_LOCAL`, `AGENT_USAGE_LOCAL`
  (`scripts/modules.sh`, `scripts/agent-usage.sh`). Such a build is never installed or released.
- Edit tracked files with the editor tool, not sed or scripted rewrites.
