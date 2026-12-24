cl_ui: the look of the cl_* apps (cl_audit, cl_quick): tokens, shapes, controls, settings parts and meters, as SwiftUI and AppKit
views. Two libraries: `CLUITokens` (the look as values, no SwiftUI) and `CLUI` over it; the apps write `import cl_ui`. See README.md.

- Look only. `CLUITokens` imports AppKit, CoreGraphics and Foundation; `CLUI` imports SwiftUI, AppKit, Foundation and
  `CLUITokens`; nothing else: no cl_kit module, no app module. It names no app, never logs, and has no preferences (`UserDefaults`,
  `@AppStorage`), no files (`FileManager`), no processes (`Process`, `NSWorkspace`), no notifications (`NotificationCenter`) and no
  `#if` check flags. `scripts/modules.sh` lints this before every build (`ui_lint`), and `scripts/lint.sh` proves the lint on planted
  faults; keep it passing, never weaken it.
- `CLUITokens` never gets SwiftUI, in any form: cl_audit's Dock tile plug-in links it alone. A colour is a `TokenColor` there; CLUI
  adds the `Color`. `scripts/check-package.sh` proves it (sources, symbols, a plug-in linked with it alone).
- Domain-free: a piece that needs to know about accounts, profiles, levels or addresses takes a slot (a generic view) or a
  plain value (`LevelTone`, `UsageMeterValue`, a stand-in view), and the app supplies the rest. A meter never works out a level or a
  pace. What is built only from cl_ui's own tokens and shapes and names no domain belongs here, even if one app uses it today.
- macOS 13 APIs only (the apps' target); which macOS this is, is asked in `CLWindowChrome` and nowhere else (the lint checks).
  Safe for an app extension (`-application-extension`). Swift 6 language mode. Source only: no Xcode project, no third-party
  package, no `unsafeFlags` in `Package.swift` (a package with them can't be a dependency by version), no prebuilt binaries.
- Two recipes build the same sources and both must stay green: `Package.swift` (modules `CLUITokens`, `CLUI`, and `cl_ui`, which
  only re-exports CLUI) and `scripts/modules.sh` (modules `CLUITokens` and `cl_ui`), which the apps' own builds source today.
- No renames, no API redesigns and no behaviour changes in a move. Type names are not prefixed: the module name
  namespaces them. Test seams (a `static var`, a parameter marked "renders only") stay as they are; the apps' checks reach
  internals (`ValueStepper.widest`) with `@testable import cl_ui` on a build with `-enable-testing`. That is `scripts/modules.sh`'s
  `cl_ui`; in a SwiftPM build `cl_ui` only re-exports, so a `@testable` import there must name `CLUI`.
- Increased Contrast: every colour a control is drawn with has a value for it in `FaceTheme.of(_:highContrast:)`. Words reach 4.5:1,
  outlines and lamps 3:1, no plate is brushed. A new ink gets a row in `Audits.pairs` (`Gallery/Audit/Audits.swift`).
- Movement goes through `face.animation(_:reduceMotion:)`, which gives none with Reduce motion. Never a bare `.animation(.easeOut…)`.
- Nothing moves: a control never shifts, grows or shrinks by more than half a point when it, or one beside it, changes state. Keep
  room for the widest words, one font weight for both states, and put news in a place that is already there. A new control with
  states gets a `Change` in `Gallery/Audit/Stability.swift`.
- Every control a person can act on has `clFocusRing`, a name for a screen reader (in a row, the row's: `\.settingsRowLabel`), and says
  when it is chosen. It goes into `Gallery/Audit/Samples.swift`, where the audits look at it.
- A settings label is never cut (operator, 2026-12-13): no `lineLimit(1)` or fixed width on a label (`SRow` wraps it); a value
  with a tooltip may be cut, a label may not. Every label carries a watch: `cutLabelWatch(_:font:)` on one that wraps,
  `cutLineWatch` on one line in a place of its own, `labelEdgeWatch` on one as wide as its words. Checks read them with
  `collectingCutLabels`; the gallery proves the detector.
- `Gallery/main.swift` stays one file over `import cl_ui` alone: the apps' own gallery checks compile it. What needs more goes into
  `Gallery/Audit` (a library, used by the bench and the tests) or `Gallery/Bench`.
- Every change: the lint, the package check and the gallery are green (`scripts/lint.sh`, `scripts/check-package.sh`,
  `scripts/gallery.sh`), the affected apps' touched render prefixes are unchanged (or the change is intended and listed in the
  PR), one CHANGELOG line, and a calver tag. Try a change in an app without a tag first: edit here, then in the app's worktree
  `CL_UI_LOCAL=<this worktree> ./build.sh --no-install` or its render prefixes; the app refuses to install or release while
  `CL_UI_LOCAL` is set.
- Changes are pull requests, each reviewed by someone (or some agent) other than its author; merge with `--rebase`. A release
  is a pull request that sets `VERSION` and adds a CHANGELOG entry (`## <VERSION>`); once merged, `scripts/release.sh`
  checks (the gallery green here and in CI on that commit, the entry there) and tags `v<VERSION>`. Tags are never moved or
  reused.
- Apps vendor a tag (`scripts/vendor.sh ui <tag>` in the app, which also records a content hash) and never edit their
  copy; every app build checks the copy against its tag (`scripts/vendor.sh --check`). Apps may sit on different tags for a
  while, since cl_ui is a leaf: any cl_ui tag works with any cl_kit tag. After a look change, bump both apps within a day.
- Plain meaning: this is the look, not a kit. Logic, rules and state live in cl_kit or in the app; a chat, a model or a
  preference never comes here.
