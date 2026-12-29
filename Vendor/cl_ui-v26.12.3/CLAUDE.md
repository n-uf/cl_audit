cl_ui: Tier 3 pure UI library for the `cl_*` apps (`cl_audit`, `cl_quick`, and future apps): tokens, shapes, controls,
settings parts, badges, and meters, as SwiftUI and AppKit/CoreGraphics views and painters. Two libraries: `CLUITokens`
(the look as values and CoreGraphics painters, zero SwiftUI) and `CLUI` over it; apps write `import cl_ui`. See
`README.md`.

- **Look only:** `CLUITokens` imports AppKit, CoreGraphics, CoreText, and Foundation; `CLUI` imports SwiftUI, AppKit,
  Foundation, and `CLUITokens`; nothing else — zero `cl_kit` imports, zero app or provider names, zero logging, no
  preferences (`UserDefaults`, `@AppStorage`), no files (`FileManager`), no processes (`Process`, `NSWorkspace`), no
  notifications (`NotificationCenter`), and no `#if` check flags. `scripts/modules.sh` lints this before every build
  (`ui_lint`), and `scripts/lint.sh` proves the lint on planted faults; keep it passing, never weaken it.
- **`CLUITokens` stays SwiftUI-free:** Dock tile plug-ins, widgets, and AppKit renderers link `CLUITokens` alone.
  Colours are `TokenColor` values there (`CLUI` adds SwiftUI `Color`). `FaceTheme` is a reference-boxed flyweight held to
  `<= 16` bytes (`TokenTests`). `scripts/check-package.sh` proves zero SwiftUI symbols and standalone plug-in linking.
- **Identity badges & CoreGraphics painters:** `CLUITokens` owns the 3-channel `IdentityBadge` value model
  (`IdentityBadgeSpec`, `IdentityBadgeLayout`, `IdentityBadgeSymbols`, `IdentityMonogram`, `IdentityProviderPip`),
  CoreGraphics `IdentityBadgePainter` and `MeterPainter` (zero SwiftUI), and dynamic `#000000`/`#FFFFFF` WCAG AA ink
  selection (`TokenColor.solidInk(on:)`, >= 4.5:1 on any fill; planned: OKLCH `IdentityPalette` in `CLUITokens`). `CLUI`
  adds `IdentityBadgeView`.
- **Domain-free admission:** A piece that needs to know about accounts, profiles, levels, or addresses takes a slot (a
  generic view) or a plain value (`LevelTone`, `UsageMeterValue`, `IdentityBadgeSpec`, a stand-in view), and the app
  supplies the rest. A meter never computes a level or pace. Anything built only from `cl_ui`'s own tokens and shapes
  with zero domain policy belongs here on first creation, even if one app uses it today.
- **Platform & build recipes:** macOS 13 APIs only (`CLWindowChrome` is the only place allowed to check macOS version,
  enforced by lint). Safe for app extensions (`-application-extension`). Swift 6 language mode. Source only: no Xcode
  project, no third-party package, no `unsafeFlags` in `Package.swift`, no prebuilt binaries. Two recipes build the same
  sources and both must stay green: `Package.swift` (`CLUITokens`, `CLUI`, `cl_ui` re-export) and `scripts/modules.sh`
  (`CLUITokens`, `cl_ui`).
- **Stability of names & test seams:** No renames, API redesigns, or behaviour changes in a move. Type names are not
  prefixed (the module namespaces them). Test seams (`static var`, "renders only" parameters) stay intact; `@testable`
  imports name `cl_ui` under `scripts/modules.sh` and `CLUI` under SwiftPM.
- **Contrast & Increased Contrast:** Words reach 4.5:1 on every face, with Increased Contrast and without; a new text ink
  gets a row in `Audits.words` (`Gallery/Audit/Audits.swift`). Every drawn control colour has an Increased Contrast value
  in `FaceTheme.of(_:highContrast:)`; outlines and lamps reach 3:1, no plate is brushed (`Audits.pairs`).
- **Reduce Motion:** Movement goes through `face.animation(_:reduceMotion:)`, which returns `nil` with Reduce Motion.
  Never use a bare `.animation(.easeOut…)`.
- **Layout & paint stability (nothing moves):** A control never shifts, grows, or shrinks by more than `0.5 pt` when it
  or a neighbour changes state (room for widest words, one font weight across states, fixed slot for status/errors).
  `Gallery/Audit/Stability.swift` (`Change`, `LiveSwitch`) gates layout stability across states (including `TileKey` and
  `SSwitch`), and `Tests/CLUITests/RenderTests.swift` enforces the offscreen rendered bitmap alpha-bounds gate (`0 px`
  paint shift on `SSwitch`/`RaisedShape` across idle, pressed, on/off, changing, and failing states). Every new stateful
  control gets a `Change` in `Gallery/Audit/Stability.swift`.
- **Keyboard, screen reader, & cut-label watch:** Every interactive control has `clFocusRing`, an accessibility name (in
  an `SRow`, `\.settingsRowLabel`), and reports its selected state (`Gallery/Audit/Samples.swift`). A settings label is
  never cut: no `lineLimit(1)` or fixed width on a label (`SRow` wraps it). Every label carries a watch
  (`cutLabelWatch(_:font:)`, `cutLineWatch`, `labelEdgeWatch`) verified via `collectingCutLabels`.
- **`Gallery/main.swift`:** Stays one file over `import cl_ui` alone so apps' gallery checks can compile it directly;
  shared audit/bench code lives in `Gallery/Audit` and `Gallery/Bench`.
- **Checks & `$0` offload:**
  - Local Mac checks run serially via `~/.claude/bin/heavy.sh`: `scripts/lint.sh`, `scripts/check-package.sh`, and
    `scripts/gallery.sh`. To try an unreleased change in an app: `CL_UI_LOCAL=<this worktree> ./build.sh --no-install`
    (the app refuses to install or release while `CL_UI_LOCAL` is set).
  - Remote `$0` offload (`nuf.yaml`): Linux lint (`quick`, `full`) via `~/.claude/bin/nuf-run --by <stream> full`, and
    macOS sets (`mac-package`, `mac-gallery`) via `~/.claude/bin/nuf-run --macos --by <stream> <set>`.
- **PRs, `## Unreleased`, & boundary releases:** Changes are pull requests with CI green and an independent review; merge
  with `--rebase`. Each PR adds one bullet under `## Unreleased` in `CHANGELOG.md` and never bumps `VERSION` or tags
  mid-wave. Releases are cut cleanly at wave boundaries via a release PR that sets `VERSION` and moves `## Unreleased`
  under `## <VERSION>`, after which `scripts/release.sh` verifies CI/gallery and tags `v<VERSION>`. Tags are never moved
  or reused.
- **Vendoring:** Apps vendor a tag (`scripts/vendor.sh ui <tag>`, recording a content hash) and never edit their copy
  (`scripts/vendor.sh --check`). Because `cl_ui` is a leaf, any `cl_ui` tag works with any `cl_kit` tag.
- **Plain meaning:** This is the look, not a kit. Logic, rules, and state live in `cl_kit` or in the app.
